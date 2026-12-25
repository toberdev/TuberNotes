/// What a `-TNToBoard` shot shows of the notebook of made-up handwriting: the
/// dialog that turns it into a whiteboard, or the whiteboard made.
enum ToBoardShot: String {
    case ask, row, grid, column
}

/// What a `-TNReview` shot shows: a question or its answer, one made from
/// tape, a deck done for the day, what is beside the card in a narrow window,
/// a deck's cards, one being changed; and over the notebook, one being made
/// from what is selected or from a strip of tape; and the page the assistant
/// is to make some from.
enum ReviewShot: String {
    case question, answer, tape, done, side, list, edit
    case make, makeTape, written

    var isOverTheNotebook: Bool { [.make, .makeTape, .written].contains(self) }
}

/// What a `-TNCalendar` shot shows: a week, a day or a month with its events,
/// a week with the panel beside it, the panel before calendars are turned on or
/// once they were refused, and the template picker.
enum CalendarShot: String {
    case week, day, month, panel, ask, refused, templates

    var access: CalendarAccess {
        switch self {
        case .ask: .unasked
        case .refused: .refused
        default: .allowed
        }
    }
}

#if DEBUG
import Foundation
import TNAssistant
import TNEditor
import TNFormat
import TNLibrary
import TNModel

@MainActor
enum StudyShots {
    static func stage(in workspace: Workspace) async {
        await stageToBoard(in: workspace)
        await stageReview(in: workspace)
        await stageCalendar(in: workspace)
    }

    private static func notebook(in workspace: Workspace) async -> (id: NotebookID, path: String, name: String)? {
        guard let made = try? await workspace.library.store.list(folder: "").first(where: { $0.name == WritingShots.name }), let id = made.notebookID else { return nil }
        return (id, made.relativePath, made.name)
    }

    private static func stageToBoard(in workspace: Workspace) async {
        guard let shot = LaunchScene.current.toBoard, let made = await notebook(in: workspace) else { return }
        if shot != .ask || LaunchScene.current.opensEditor { await workspace.open(path: made.path, name: made.name) }
        await workspace.askForWhiteboard(from: made.id, at: made.path, named: made.name)
        guard let layout = PagesLayout(rawValue: shot.rawValue), let request = workspace.boardRequest else { return }
        workspace.boardRequest = nil
        workspace.makeWhiteboard(from: request, laidOut: layout)
    }

    // MARK: Review

    /// The cards the assistant hands over, when it is a script.
    nonisolated static let writtenCards: [ScriptedProvider.Step] = ScriptedProvider.calls([ToolCall(id: "cards", name: "make", input: .object(["cards": .array([
        ("How many cells does mitosis make?", "2, each with the same DNA"),
        ("What comes after prophase?", "Metaphase, then anaphase and telophase"),
        ("How many cells does meiosis make, and with how much DNA?", "4, with half the DNA"),
        ("What does the sodium pump do?", "Moves 3 Na⁺ out for every 2 K⁺ in"),
    ].map { .object(["question": .string($0.0), "answer": .string($0.1)]) })]))], after: .milliseconds(600))

    private static func stageReview(in workspace: Workspace) async {
        guard let shot = LaunchScene.current.review, let made = await notebook(in: workspace) else { return }
        let store = workspace.library.store
        do {
            if try await store.cards(of: made.id).isEmpty { try await seedCards(in: workspace, of: made.id) }
            if shot == .done {
                for card in try await store.cards(of: made.id) { try await store.answer(card.id, CardReview(.good, at: .now), in: made.id) }
            }
        } catch {
            workspace.banner = "Couldn't make the cards: \(error)"
            return
        }
        guard shot.isOverTheNotebook else { return workspace.openReview(shot == .tape ? nil : made.id) }
        await workspace.open(path: made.path, name: made.name)
        guard let editor = workspace.activeTab?.editor else { return }
        guard await editor.readyToPose() else { return }
        switch shot {
        case .make, .makeTape: editor.poseCard(underTape: shot == .makeTape)
        default: await workspace.askForCards(from: made.id, named: made.name)
        }
    }

    /// Two lines at a time, the first to ask and the second to answer.
    private static func pairs(of ink: Ink, most: Int) -> [Ink] {
        guard let found = HandwrittenLines(ink.strokes.map(WritingMark.init)), found.lines.count > 1 else { return [ink] }
        let lines = found.lines.map { Set($0.words.flatMap(\.marks)) }
        return stride(from: 0, to: min(lines.count - 1, 2 * most), by: 2).map { first in
            Ink(strokes: ink.strokes.enumerated().filter { lines[first].contains($0.offset) || lines[first + 1].contains($0.offset) }.map(\.element))
        }
    }

    /// A card from each page there is writing on, some of them answered on
    /// days gone by, and two more decks.
    private static func seedCards(in workspace: Workspace, of notebook: NotebookID) async throws {
        let store = workspace.library.store, kept = NotebookStore(space: store.space, notebookID: notebook)
        let pages = try await kept.load().index.pageIDs
        var order = 0.0
        func keep(_ draft: CardDraft?, answered: [(CardAnswer, daysAgo: Double)] = [], in notebook: NotebookID) async throws {
            order += 1
            guard let card = draft?.made(at: .now.addingTimeInterval(order - 1_000)) else { return }
            try await store.keep(card, in: notebook)
            for (answer, days) in answered { try await store.answer(card.id, CardReview(answer, at: .now.addingTimeInterval(-days * 86_400)), in: notebook) }
        }
        for (number, page) in pages.enumerated() {
            guard let archive = try await kept.loadPage(page).inkArchive, case .success(let ink) = InkEngine.decode(archive), !ink.isEmpty else { continue }
            let past: [(CardAnswer, daysAgo: Double)] = [[], [(.good, 5)], [(.again, 9), (.good, 8)], [(.good, 1)], [(.easy, 2)]][number % 5]
            for (index, two) in pairs(of: ink, most: 3).enumerated() {
                try await keep(CardDraft(ElementDrawing(two, [], from: notebook, scale: 1) ?? .empty, from: notebook, page: page), answered: index == 0 ? past : [], in: notebook)
            }
        }
        let others = try await store.list(folder: "").filter { $0.kind == .notebook && $0.document == .notebook && $0.notebookID != notebook }.prefix(2)
        for (item, cards) in zip(others, [
            [("Ratio test", "Converges when the limit is under 1"), ("Root test", "The same, of the nth root"), ("p-series", "Converges when p > 1")],
            [("hablar, yo", "hablo"), ("comer, ellos", "comen")],
        ]) {
            guard let id = item.notebookID else { continue }
            for (question, answer) in cards { try await keep(CardDraft(question: question, answer: answer, from: id, page: nil), in: id) }
        }
    }

    // MARK: Calendars

    private static func stageCalendar(in workspace: Workspace) async {
        guard let shot = LaunchScene.current.calendar else { return }
        let store = workspace.library.store, span: Planner.Span = shot == .day ? .day : shot == .month ? .month : .week
        let paper = PageTemplate.blank.with(planner: Planner(span, of: PlannerDay(.now)))
        guard let made = try? await store.createNotebook(named: "Planner", in: "", geometry: .letter, paper: paper) else {
            workspace.banner = "Couldn't make the planner."
            return
        }
        await workspace.open(path: made.relativePath, name: made.name)
        guard let editor = workspace.activeTab?.editor else { return }
        guard await editor.readyToPose() else { return }
        switch shot {
        case .panel, .ask, .refused: workspace.ask(.calendars)
        case .templates: workspace.ask(.insert(.addPage))
        case .week, .day, .month: editor.zoomToFit()
        }
    }
}

/// Calendars nobody has, for a shot and for a test. What is in them can be
/// changed while a page is open on them.
actor ScriptedCalendars: CalendarSource {
    private var state: CalendarAccess
    private var answer: CalendarAccess
    private var act: (@Sendable () -> Void)?
    private var infos: [CalendarInfo]
    private var held: [String: [PlannerEvent]]
    /// How often it was asked what is on, and for which days.
    private(set) var reads: [[Range<PlannerDay>]] = []

    init(_ access: CalendarAccess, answering answer: CalendarAccess = .allowed, calendars: [CalendarInfo] = ScriptedCalendars.calendars, events: [String: [PlannerEvent]]? = nil) {
        state = access
        self.answer = answer
        infos = calendars
        held = events ?? Self.events(about: PlannerDay(.now))
    }

    func access() -> CalendarAccess { state }

    func ask() -> Bool {
        if state == .unasked { state = answer }
        return state == .allowed
    }

    func calendars() -> [CalendarInfo] { infos }

    func events(of ids: Set<String>, on spans: [Range<PlannerDay>]) -> [PlannerEvent] {
        reads.append(spans)
        return ids.sorted().flatMap { held[$0] ?? [] }.filter { event in spans.contains { $0.contains(event.day) } }
    }

    func onChange(_ act: @escaping @Sendable () -> Void) { self.act = act }

    func change(_ calendar: String, to events: [PlannerEvent]) {
        held[calendar] = events
        act?()
    }

    func set(_ access: CalendarAccess) { state = access }

    static let calendars = [
        CalendarInfo(id: "classes", name: "Classes", account: "School", color: RGBA8(red: 92, green: 159, blue: 216, alpha: 255)),
        CalendarInfo(id: "labs", name: "Labs", account: "School", color: RGBA8(red: 63, green: 174, blue: 134, alpha: 255)),
        CalendarInfo(id: "personal", name: "Personal", account: "iCloud", color: RGBA8(red: 224, green: 122, blue: 122, alpha: 255)),
        CalendarInfo(id: "group", name: "Study group", account: "iCloud", color: RGBA8(red: 224, green: 178, blue: 60, alpha: 255)),
        CalendarInfo(id: "holidays", name: "Holidays", account: "Subscribed", color: RGBA8(red: 142, green: 121, blue: 216, alpha: 255), isOwn: false),
    ]

    /// A student's week, over the weeks about `day`.
    static func events(about day: PlannerDay) -> [String: [PlannerEvent]] {
        var held: [String: [PlannerEvent]] = [:]
        for week in -5...5 {
            let monday = day.adding(7 * week - (day.weekday + 5) % 7)
            func add(_ calendar: String, _ title: String, _ place: String? = nil, on days: Int..., from: Int = 0, to: Int = 0) {
                guard let color = calendars.first(where: { $0.id == calendar })?.color else { return }
                held[calendar, default: []] += days.map {
                    PlannerEvent(title: title, place: place, color: color, day: monday.adding($0), from: from, to: to == 0 ? PlannerEvent.wholeDay : to, isAllDay: to == 0)
                }
            }
            add("classes", "Calculus II", "Room 214", on: 0, 2, 4, from: 9 * 60, to: 10 * 60)
            add("classes", "Cell biology", "Room 12", on: 1, 3, from: 13 * 60 + 30, to: 14 * 60 + 45)
            add("classes", "Midterm week", on: 0, 1, 2, 3, 4)
            add("labs", "Biology lab", on: 1, from: 10 * 60, to: 12 * 60)
            add("personal", "Dentist", on: 3, from: 11 * 60, to: 12 * 60)
            add("personal", "Early train", on: 4, from: 5 * 60 + 40, to: 6 * 60 + 30)
            add("personal", "Mom's birthday", on: 5)
            add("group", "Study group", "Library", on: 1, from: 13 * 60, to: 14 * 60)
            add("holidays", "Founders' day", on: 2)
        }
        return held
    }
}
#endif
