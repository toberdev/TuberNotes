import EventKit
import Foundation
import TNEditor
import TNModel
import UIKit

/// One of the iPad's calendars.
struct CalendarInfo: Identifiable, Sendable, Equatable {
    let id: String
    let name: String
    /// Whose it is, for two of one name.
    let account: String
    let color: RGBA8
    /// The person's, and not one somebody publishes or a list of birthdays:
    /// those are there to be turned on, and the person's own are on already.
    var isOwn = true
}

enum CalendarAccess: Sendable, Equatable {
    /// Nobody has asked, and nothing is asked until the person turns
    /// calendars on.
    case unasked
    case allowed
    /// Refused, now or in the iPad's Settings, which is where it is changed.
    case refused
}

/// Where a planner page's events come from: the iPad's calendars, or a script.
/// There is no way here to change one, and there is to be none
/// (`Docs/Contract.md`, *A planner page knows its date*).
protocol CalendarSource: Sendable {
    func access() async -> CalendarAccess
    /// The system's own question. False once it was refused.
    func ask() async -> Bool
    func calendars() async -> [CalendarInfo]
    func events(of calendars: Set<String>, on spans: [Range<PlannerDay>]) async -> [PlannerEvent]
    /// Has `act` called when anything in them changes.
    func onChange(_ act: @escaping @Sendable () -> Void) async
}

/// The iPad's own, by EventKit, which this file alone imports.
actor SystemCalendars: CalendarSource {
    /// Made when it is first needed, so a notebook without a planner page asks
    /// nothing of EventKit.
    private lazy var store = EKEventStore()

    func access() -> CalendarAccess {
        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess: .allowed
        case .notDetermined: .unasked
        case .denied, .restricted, .writeOnly: .refused
        @unknown default: .refused
        }
    }

    func ask() async -> Bool {
        let store = store
        let isAllowed = await withCheckedContinuation { answer in
            store.requestFullAccessToEvents { isAllowed, _ in answer.resume(returning: isAllowed) }
        }
        // What it held was read before there was anything to see.
        store.reset()
        return isAllowed
    }

    func calendars() -> [CalendarInfo] {
        store.calendars(for: .event).map { calendar in
            CalendarInfo(
                id: calendar.calendarIdentifier, name: calendar.title, account: calendar.source?.title ?? "", color: Self.color(of: calendar),
                isOwn: calendar.type != .subscription && calendar.type != .birthday
            )
        }
    }

    func events(of ids: Set<String>, on spans: [Range<PlannerDay>]) -> [PlannerEvent] {
        let calendars = store.calendars(for: .event).filter { ids.contains($0.calendarIdentifier) }
        // To EventKit, none is all of them.
        guard !calendars.isEmpty else { return [] }
        let colors = Dictionary(calendars.map { ($0.calendarIdentifier, Self.color(of: $0)) }) { first, _ in first }
        return spans.flatMap { span in
            store.events(matching: store.predicateForEvents(withStart: span.lowerBound.start(), end: span.upperBound.start(), calendars: calendars)).flatMap { event -> [PlannerEvent] in
                guard let start = event.startDate, let end = event.endDate, let calendar = event.calendar, event.status != .canceled, !Self.isDeclined(event) else { return [] }
                return PlannerEvent.pieces(
                    event.title.flatMap { $0.isEmpty ? nil : $0 } ?? "Event", place: event.location.flatMap { $0.split(whereSeparator: \.isNewline).first.map(String.init) },
                    color: colors[calendar.calendarIdentifier] ?? .white, from: start, to: end, isAllDay: event.isAllDay, on: span
                )
            }
        }
    }

    func onChange(_ act: @escaping @Sendable () -> Void) {
        NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: nil, queue: nil) { _ in act() }
    }

    private static func color(of calendar: EKCalendar) -> RGBA8 {
        var parts: (red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat) = (0.5, 0.5, 0.5, 1)
        // One that has no such parts stays gray.
        if let color = calendar.cgColor { _ = UIColor(cgColor: color).getRed(&parts.red, green: &parts.green, blue: &parts.blue, alpha: &parts.alpha) }
        func byte(_ part: CGFloat) -> UInt8 { UInt8((min(max(part, 0), 1) * 255).rounded()) }
        return RGBA8(red: byte(parts.red), green: byte(parts.green), blue: byte(parts.blue), alpha: 0xFF)
    }

    /// An invitation the person said no to.
    private static func isDeclined(_ event: EKEvent) -> Bool {
        event.attendees?.contains { $0.isCurrentUser && $0.participantStatus == .declined } ?? false
    }
}

/// Which calendars show, kept for this iPad alone: another has its own, under
/// other names.
struct CalendarChoice: Codable, Equatable, Sendable {
    /// Their identifiers, in order.
    private(set) var on: [String]

    init(on: Set<String>) { self.on = on.sorted() }
}

/// The iPad's calendars as the planner's pages and their panel see them. What
/// is read is handed to the page to draw and held nowhere else.
@MainActor @Observable
final class CalendarDesk {
    private(set) var access = CalendarAccess.unasked
    private(set) var calendars: [CalendarInfo] = []
    private(set) var today = PlannerDay(.now)
    /// Goes up whenever what a page shows may be other than was last read: an
    /// event moved, a calendar was turned on, or a day began.
    private(set) var revision = 0
    private var choice: CalendarChoice?

    @ObservationIgnored private let source: any CalendarSource
    @ObservationIgnored private let kept: PreferenceDefaults<CalendarChoice>
    @ObservationIgnored private var isOpen = false
    @ObservationIgnored private var settling: Task<Void, Never>?

    init(source: any CalendarSource, kept: PreferenceDefaults<CalendarChoice>) {
        self.source = source
        self.kept = kept
        choice = kept.load()
    }

    /// The ones that show. Until one is turned on or off, the person's own.
    var shown: Set<String> { choice.map { Set($0.on) } ?? Set(calendars.filter(\.isOwn).map(\.id)) }

    /// Reads what there is, and from then on hears of what changes. Nothing is
    /// asked of the person.
    func refresh() async {
        if !isOpen {
            isOpen = true
            await source.onChange { [weak self] in Task { @MainActor in self?.settle() } }
        }
        let access = await source.access()
        let calendars = access == .allowed ? await source.calendars().sorted(by: Self.inOrder) : []
        guard access != self.access || calendars != self.calendars else { return }
        self.access = access
        self.calendars = calendars
        revision += 1
    }

    /// The person's own first, then by name.
    private static func inOrder(_ a: CalendarInfo, _ b: CalendarInfo) -> Bool {
        if a.isOwn != b.isOwn { return a.isOwn }
        let names = a.name.localizedStandardCompare(b.name)
        return names == .orderedSame ? (a.account, a.id) < (b.account, b.id) : names == .orderedAscending
    }

    /// Turned on for the first time, which is when the iPad asks.
    func turnOn() async {
        _ = await source.ask()
        await refresh()
    }

    func show(_ id: String, _ isOn: Bool) {
        guard shown.contains(id) != isOn else { return }
        choice = CalendarChoice(on: isOn ? shown.union([id]) : shown.subtracting([id]))
        kept.save(choice ?? CalendarChoice(on: []))
        revision += 1
    }

    /// The day or the zone changed, or the app came back from where it could
    /// not hear of it.
    func turn(at now: Date = .now) async {
        let day = PlannerDay(now)
        if day != today { today = day }
        revision += 1
        await refresh()
    }

    /// One sync of an account is many changes, and one reading after them.
    private func settle() {
        settling?.cancel()
        settling = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled, let self else { return }
            await self.refresh()
            self.revision += 1
        }
    }

    /// What this iPad shows on pages of these dates.
    func marks(on planners: Set<Planner>) async -> PlannerMarks {
        guard !planners.isEmpty else { return .none }
        if !isOpen { await refresh() }
        guard access == .allowed, !shown.isEmpty else { return PlannerMarks(today: today) }
        return PlannerMarks(today: today, events: await source.events(of: shown, on: Self.spans(of: planners)))
    }

    /// Their days, with weeks that follow each other in one reading.
    static func spans(of planners: Set<Planner>) -> [Range<PlannerDay>] {
        planners.map(\.days).sorted { ($0.lowerBound, $0.upperBound) < ($1.lowerBound, $1.upperBound) }.reduce(into: []) { spans, days in
            if let last = spans.last, days.lowerBound <= last.upperBound {
                spans[spans.count - 1] = last.lowerBound..<max(last.upperBound, days.upperBound)
            } else {
                spans.append(days)
            }
        }
    }
}
