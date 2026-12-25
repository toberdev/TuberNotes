import CoreGraphics
import Foundation
import TNCore

/// A date: neither an hour nor a zone. What is written on a page of the 21st is
/// the 21st's wherever it is read.
package struct PlannerDay: Hashable, Comparable, Sendable {
    /// Counted from 1 January 1970.
    package let number: Int

    package init(number: Int) { self.number = number }

    /// The date `time` falls on by the clock of `calendar`.
    package init(_ time: Date, in calendar: Calendar = .current) {
        let parts = Self.gregorian(calendar.timeZone).dateComponents([.year, .month, .day], from: time)
        number = Int(((Self.fixed.date(from: parts) ?? time).timeIntervalSince1970 / 86_400).rounded(.down))
    }

    /// When it begins where `calendar` is.
    package func start(in calendar: Calendar = .current) -> Date {
        let local = Self.gregorian(calendar.timeZone)
        let noon = local.date(from: DateComponents(year: parts.year, month: parts.month, day: parts.day, hour: 12)) ?? utc
        return local.startOfDay(for: noon)
    }

    package func adding(_ days: Int) -> PlannerDay { PlannerDay(number: number + days) }
    package static func < (a: PlannerDay, b: PlannerDay) -> Bool { a.number < b.number }

    package var parts: (year: Int, month: Int, day: Int) {
        let parts = Self.fixed.dateComponents([.year, .month, .day], from: utc)
        return (parts.year ?? 1970, parts.month ?? 1, parts.day ?? 1)
    }

    /// As `Calendar` counts them, 1 for Sunday.
    package var weekday: Int { (((number + 4) % 7) + 7) % 7 + 1 }

    /// Midnight there in Greenwich, to be written out by a formatter that is
    /// there too.
    package var utc: Date { Date(timeIntervalSince1970: Double(number) * 86_400) }

    /// The first of the month `months` on from this one's.
    package func firstOfMonth(adding months: Int = 0) -> PlannerDay {
        let parts = parts
        let first = Self.fixed.date(from: DateComponents(year: parts.year, month: parts.month + months, day: 1)) ?? utc
        return PlannerDay(number: Int((first.timeIntervalSince1970 / 86_400).rounded()))
    }

    /// Every page is of the calendar iPads share, whatever a region counts
    /// years by.
    private static func gregorian(_ zone: TimeZone) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return calendar
    }

    private static let fixed = gregorian(.gmt)
}

/// The date a planner page is of (`Docs/Contract.md`, *A planner page knows its
/// date*): one day, one week, or one month, from the day in its first column.
package struct Planner: Sendable, Hashable {
    package enum Span: String, Codable, Sendable, CaseIterable { case day, week, month }

    package let span: Span
    /// The day in the first column. A month's is the Sunday or the Monday its
    /// first row begins with, on or before the first: which day a week begins
    /// on is the page's own, or on an iPad of another region what is written
    /// would be on another day.
    package let first: PlannerDay

    package init(_ span: Span, from first: PlannerDay) {
        self.span = span
        self.first = first
        if let fault { TNPrecondition.fail(fault) }
    }

    /// The page of `span` that `day` is on, its weeks beginning on
    /// `firstWeekday`, 1 for Sunday.
    package init(_ span: Span, of day: PlannerDay, firstWeekday: Int = Calendar.current.firstWeekday) {
        let from = span == .month ? day.firstOfMonth() : day
        let back = span == .day ? 0 : (from.weekday - firstWeekday + 7) % 7
        self.init(span, from: from.adding(-back))
    }

    /// 1970 to 2200. A page past either end is a broken one.
    private static let known = 0..<84_006

    private var fault: String? {
        if !Self.known.contains(first.number) { return "a planner page's date is outside its bounds: \(first.number)" }
        // Six on from it is in the first seven of the month, wherever a week
        // begins.
        if span == .month, first.adding(6).parts.day > 7 { return "a month's first row does not have its first day: \(first.number)" }
        return nil
    }

    /// The days that are its own.
    package var days: Range<PlannerDay> {
        switch span {
        case .day: first..<first.adding(1)
        case .week: first..<first.adding(7)
        case .month: first.adding(6).firstOfMonth()..<first.adding(6).firstOfMonth(adding: 1)
        }
    }

    package func contains(_ day: PlannerDay) -> Bool { days.contains(day) }

    /// The one like it that `day` is on, its weeks beginning on the same day,
    /// or itself for a day outside its bounds.
    package func of(_ day: PlannerDay) -> Planner {
        guard Self.known.lowerBound + 40 <= day.number, day.number < Self.known.upperBound else { return self }
        return Planner(span, of: day, firstWeekday: span == .day ? 1 : first.weekday)
    }

    /// The days there can be a page of, as a date picker takes them.
    package static var dates: ClosedRange<Date> { PlannerDay(number: known.lowerBound + 40).start()...PlannerDay(number: known.upperBound - 1).start() }

    /// The one `count` after it, before it when that is less than nothing, its
    /// weeks beginning on the same day. Itself past the last there can be.
    package func moved(by count: Int) -> Planner {
        let next = switch span {
        case .day: first.adding(count)
        case .week: first.adding(7 * count)
        case .month: Planner.monthStart(first.adding(6).firstOfMonth(adding: count), weeksFrom: first.weekday)
        }
        guard Self.known.contains(next.number) else { return self }
        return Planner(span, from: next)
    }

    private static func monthStart(_ day: PlannerDay, weeksFrom weekday: Int) -> PlannerDay { day.adding(-((day.weekday - weekday + 7) % 7)) }

    /// The nearest after it, or before it, that is none of `taken`: a page
    /// added among the weeks of a term is the next week there is no page of.
    package func next(_ step: Int = 1, without taken: Set<Planner>) -> Planner {
        var next = moved(by: step)
        while taken.contains(next) {
            let further = next.moved(by: step)
            if further == next { break }
            next = further
        }
        return next
    }
}

extension Planner: Codable {
    private enum CodingKeys: String, CodingKey { case span, first }

    package init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        span = try container.decode(Span.self, forKey: .span)
        first = PlannerDay(number: try container.decode(Int.self, forKey: .first))
        if let fault { throw DecodingError.dataCorrupted(.init(codingPath: container.codingPath, debugDescription: fault)) }
    }

    package func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(span, forKey: .span)
        try container.encode(first.number, forKey: .first)
    }
}

// MARK: - What is on it

/// One day of one event of the iPad's own calendars, as a planner page shows it:
/// one that goes over midnight is one of these for each day.
package struct PlannerEvent: Sendable, Hashable {
    package let title: String
    /// Where, or nil.
    package let place: String?
    /// Its calendar's.
    package let color: RGBA8
    package let day: PlannerDay
    /// In minutes from midnight by the clock on the wall, which on the day the
    /// clocks change is not how many have gone by. All of the day's for one that
    /// has no hours.
    package let from: Int
    package let to: Int
    package let isAllDay: Bool

    package init(title: String, place: String? = nil, color: RGBA8, day: PlannerDay, from: Int, to: Int, isAllDay: Bool = false) {
        self.title = title
        self.place = place
        self.color = color
        self.day = day
        self.from = from
        self.to = to
        self.isAllDay = isAllDay
    }

    package static let wholeDay = 24 * 60

    /// An event from `start` to `end`, on each day of `days` it is on, by the
    /// clock of `calendar`. One a day long or longer has no hours to stand at,
    /// and is as if it were all day.
    package static func pieces(
        _ title: String, place: String?, color: RGBA8, from start: Date, to end: Date, isAllDay: Bool, on days: Range<PlannerDay>, in calendar: Calendar = .current
    ) -> [PlannerEvent] {
        let first = PlannerDay(start, in: calendar)
        // One that ends at midnight is not on the day that begins then.
        let last = max(PlannerDay(end > start ? end.addingTimeInterval(-1) : end, in: calendar), first)
        let isWhole = isAllDay || end.timeIntervalSince(start) >= 86_400
        func minutes(_ time: Date) -> Int {
            let parts = calendar.dateComponents([.hour, .minute], from: time)
            return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        }
        guard max(first, days.lowerBound) <= min(last, days.upperBound.adding(-1)) else { return [] }
        return (max(first, days.lowerBound).number...min(last, days.upperBound.adding(-1)).number).map { number in
            let day = PlannerDay(number: number)
            let from = isWhole || day > first ? 0 : minutes(start)
            let ends = isWhole || day < last ? wholeDay : minutes(end)
            return PlannerEvent(
                title: title, place: place?.isEmpty == false ? place : nil, color: color, day: day, from: from, to: ends <= from ? (ends == 0 ? wholeDay : from) : ends, isAllDay: isWhole
            )
        }
    }
}

/// What this iPad shows on a planner page beside what is printed on it: which
/// day is today, and what is in the calendars that are turned on. It is drawn
/// and never kept.
package struct PlannerMarks: Sendable, Equatable {
    package var today: PlannerDay?
    package var events: [PlannerEvent]

    package init(today: PlannerDay? = nil, events: [PlannerEvent] = []) {
        self.today = today
        self.events = events
    }

    package static let none = PlannerMarks()

    /// What of it is on a page of `planner`.
    package func on(_ planner: Planner) -> PlannerMarks {
        PlannerMarks(today: today.flatMap { planner.contains($0) ? $0 : nil }, events: events.filter { planner.contains($0.day) })
    }
}
