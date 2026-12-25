import CoreGraphics
import Foundation

/// Where everything on a planner page is, in its own points
/// (`Docs/Contract.md`, *A planner page knows its date*). It comes from the
/// page's size and its date and from nothing on the iPad, so that what is
/// written beside an hour is beside that hour everywhere.
package struct PlannerLayout: Sendable {
    package let planner: Planner
    package let size: CGSize
    /// The page's unit: 1 on a sheet of letter paper, and the type and the
    /// margins grow and shrink with it.
    package let unit: CGFloat
    /// The dates in words, small, with the rest of the line free to write a
    /// title on.
    package let title: CGRect
    /// The days, one a column; each cell of a month's has its own.
    package let columns: [CGRect]
    /// The line over the first hour, or a month's first row.
    package let top: CGFloat
    package let bottom: CGFloat
    package let left: CGFloat
    package let right: CGFloat
    /// Where what lasts all day stands: rows of bars under the names.
    package let band: CGRect
    /// How tall a line of an event's words is.
    package let line: CGFloat

    /// The hours on a day's page and a week's: from 7 in the morning until 9 in
    /// the evening.
    package static let hours = 7...21
    /// Events that last all day, before they are counted instead.
    package static let bars = 2

    package init(_ planner: Planner, size: CGSize) {
        self.planner = planner
        self.size = size
        let unit = min(max(min(size.width, size.height) / 612, 0.3), 4)
        self.unit = unit
        line = 11.5 * unit
        left = (planner.span == .month ? 24 : 46) * unit
        right = size.width - 24 * unit
        title = CGRect(x: left, y: 26 * unit, width: right - left, height: 14 * unit)
        let names = title.maxY + 26 * unit
        band = CGRect(x: left, y: names + 20 * unit, width: right - left, height: planner.span == .month ? 0 : CGFloat(Self.bars + 1) * line + 4 * unit)
        top = planner.span == .month ? names + 20 * unit : band.maxY
        bottom = size.height - 24 * unit
        let count = planner.span == .day ? 1 : 7, across = (right - left) / CGFloat(count), under = band.minY
        columns = (0..<count).map { [left, bottom] n in CGRect(x: left + CGFloat(n) * across, y: under, width: across, height: bottom - under) }
    }

    /// Where a column's name is.
    package func name(of column: Int) -> CGRect {
        CGRect(x: columns[column].minX, y: band.minY - 20 * unit, width: columns[column].width, height: 20 * unit)
    }

    package var hour: CGFloat { (bottom - top) / CGFloat(Self.hours.upperBound - Self.hours.lowerBound) }

    /// How far down a time of day is, one before the first hour or after the
    /// last at that end.
    package func y(at minute: Int) -> CGFloat {
        let from = Self.hours.lowerBound * 60, to = Self.hours.upperBound * 60
        return top + CGFloat(min(max(minute, from), to) - from) / 60 * hour
    }

    /// The rows of a month: as many as it takes.
    package var rows: Int { planner.span == .month ? (planner.days.upperBound.number - planner.first.number + 6) / 7 : 1 }

    /// The part of the page that is `day`'s, or nil for one that isn't on it.
    package func cell(of day: PlannerDay) -> CGRect? {
        guard planner.contains(day) else { return nil }
        let place = day.number - planner.first.number
        guard planner.span == .month else { return columns[place] }
        let tall = (bottom - top) / CGFloat(rows), column = columns[place % 7]
        return CGRect(x: column.minX, y: top + CGFloat(place / 7) * tall, width: column.width, height: tall)
    }

    // MARK: Events

    /// One thing drawn for the calendars.
    package struct Block: Sendable, Equatable {
        package enum Words: Sendable, Equatable {
            /// Its title, and with room its hours and where.
            case event(PlannerEvent)
            /// So many more that there is no room for.
            case more(Int)
        }

        package let words: Words
        package let rect: CGRect
        /// Whether it is a block in the hours, or one line.
        package let isTimed: Bool
        /// Whether it has an hour and doesn't stand at it, as one before the
        /// page's first hour and any on a month's page, so that a line alone has
        /// to say when it is.
        package let saysWhen: Bool
    }

    /// Every event that is on the page, each day's on that day. What lasts all
    /// day is in the band under the names, one bar over all the days it is on;
    /// what has hours stands at them, side by side where they overlap, cut at
    /// the page's first and last hour; and one wholly before or after those
    /// stands at that end, a line tall, and says when it is.
    package func blocks(_ events: [PlannerEvent]) -> [Block] {
        let own = events.filter { planner.contains($0.day) }
        if planner.span == .month { return monthBlocks(own) }
        return bars(own.filter(\.isAllDay)) + columns.indices.flatMap { column in
            let day = planner.first.adding(column)
            return timed(own.filter { !$0.isAllDay && $0.day == day }, in: column)
        }
    }

    private func bars(_ events: [PlannerEvent]) -> [Block] {
        // The same event on days that follow each other is one bar.
        var runs: [(event: PlannerEvent, days: ClosedRange<Int>)] = []
        for event in events.sorted(by: Self.earlier) {
            let day = event.day.number - planner.first.number
            if let n = runs.firstIndex(where: { $0.days.upperBound == day - 1 && $0.event.title == event.title && $0.event.place == event.place && $0.event.color == event.color }) {
                runs[n].days = runs[n].days.lowerBound...day
            } else {
                runs.append((event, day...day))
            }
        }
        var rows = Array(repeating: -1, count: Self.bars), left = Array(repeating: 0, count: columns.count), blocks: [Block] = []
        for run in runs.sorted(by: { ($0.days.lowerBound, -$0.days.count, $0.event.title) < ($1.days.lowerBound, -$1.days.count, $1.event.title) }) {
            guard let row = rows.firstIndex(where: { $0 < run.days.lowerBound }) else {
                for day in run.days { left[day] += 1 }
                continue
            }
            rows[row] = run.days.upperBound
            let from = columns[run.days.lowerBound], to = columns[run.days.upperBound]
            blocks.append(Block(words: .event(run.event), rect: bar(row, from.minX, to.maxX), isTimed: false, saysWhen: false))
        }
        for (day, count) in left.enumerated() where count > 0 {
            blocks.append(Block(words: .more(count), rect: bar(Self.bars, columns[day].minX, columns[day].maxX), isTimed: false, saysWhen: false))
        }
        return blocks
    }

    private func bar(_ row: Int, _ left: CGFloat, _ right: CGFloat) -> CGRect {
        CGRect(x: left + 2 * unit, y: band.minY + 2 * unit + CGFloat(row) * line, width: right - left - 4 * unit, height: line - unit)
    }

    private func timed(_ events: [PlannerEvent], in column: Int) -> [Block] {
        let from = Self.hours.lowerBound * 60, to = Self.hours.upperBound * 60
        // No shorter than a line of words, or there would be nothing to read.
        let least = min(Int((line / hour * 60).rounded(.up)), to - from)
        let spans = events.sorted(by: Self.earlier).map { event in
            let start = min(max(event.from, from), to - least)
            return (event: event, from: start, to: min(max(event.to, start + least), to))
        }
        // Those that overlap, one way or another, share the width evenly.
        var blocks: [Block] = [], group: [(event: PlannerEvent, from: Int, to: Int, lane: Int)] = [], ends: [Int] = []
        let room = columns[column].insetBy(dx: 2 * unit, dy: 0)
        func lay() {
            let wide = room.width / CGFloat(max(ends.count, 1))
            for one in group {
                let top = y(at: one.from), bottom = y(at: one.to)
                blocks.append(Block(
                    words: .event(one.event),
                    rect: CGRect(x: room.minX + CGFloat(one.lane) * wide, y: top + unit / 2, width: max(wide - unit, 1), height: max(bottom - top - unit, 1)), isTimed: true,
                    saysWhen: one.from != one.event.from
                ))
            }
            (group, ends) = ([], [])
        }
        for one in spans {
            if let last = ends.max(), last <= one.from { lay() }
            let lane = ends.firstIndex { $0 <= one.from } ?? ends.count
            if lane == ends.count { ends.append(one.to) } else { ends[lane] = one.to }
            group.append((one.event, one.from, one.to, lane))
        }
        lay()
        return blocks
    }

    /// A line each under the number, as many as leave the lower half of the day
    /// to write in.
    private func monthBlocks(_ events: [PlannerEvent]) -> [Block] {
        Dictionary(grouping: events, by: \.day).sorted { $0.key < $1.key }.flatMap { day, events -> [Block] in
            guard let cell = cell(of: day) else { return [] }
            let from = cell.minY + 16 * unit, room = max(Int(((cell.height * 0.62 - 16 * unit) / line).rounded(.down)), 1)
            func rect(_ n: Int) -> CGRect { CGRect(x: cell.minX + 2 * unit, y: from + CGFloat(n) * line, width: cell.width - 4 * unit, height: line - unit) }
            let sorted = events.sorted { ($0.isAllDay ? 0 : 1, $0.from, $0.title) < ($1.isAllDay ? 0 : 1, $1.from, $1.title) }
            let shown = sorted.count > room ? room - 1 : sorted.count
            return sorted.prefix(shown).enumerated().map { Block(words: .event($1), rect: rect($0), isTimed: false, saysWhen: !$1.isAllDay) }
                + (sorted.count > shown ? [Block(words: .more(sorted.count - shown), rect: rect(shown), isTimed: false, saysWhen: false)] : [])
        }
    }

    /// In the order of the day; of two that begin together the longer first.
    private static func earlier(_ a: PlannerEvent, _ b: PlannerEvent) -> Bool {
        (a.day.number, a.from, -a.to, a.title, a.place ?? "") < (b.day.number, b.from, -b.to, b.title, b.place ?? "")
    }
}

/// A planner page's words, in the person's own language and by their own clock.
/// They are the reader's, not the page's: only where things are is the page's.
package struct PlannerWords: Sendable {
    private let locale: Locale
    /// Whether the day has 24 hours or twice 12.
    package let isWholeClock: Bool

    package init(_ locale: Locale = .current) {
        self.locale = locale
        isWholeClock = DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: locale)?.contains("a") == false
    }

    private func written(_ day: PlannerDay, _ template: String) -> String {
        let formatter = DateFormatter()
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        calendar.locale = locale
        formatter.calendar = calendar
        formatter.timeZone = .gmt
        formatter.locale = locale
        formatter.setLocalizedDateFormatFromTemplate(template)
        return formatter.string(from: day.utc)
    }

    /// The page's own dates.
    package func title(_ planner: Planner) -> String {
        switch planner.span {
        case .day: written(planner.first, "EEEEdMMMMy")
        case .week: "\(written(planner.first, "dMMM")) \u{2013} \(written(planner.first.adding(6), "dMMMy"))"
        case .month: written(planner.days.lowerBound, "MMMMy")
        }
    }

    /// A column's name: the day and its number, on a month's page the day alone.
    package func name(_ day: PlannerDay, in span: Planner.Span) -> (day: String, number: String) {
        (written(day, "EEE"), span == .month ? "" : number(day))
    }

    package func number(_ day: PlannerDay) -> String { day.parts.day.formatted(.number.locale(locale)) }

    /// An hour beside its line.
    package func hour(_ hour: Int) -> String {
        (isWholeClock ? hour : (hour + 11) % 12 + 1).formatted(.number.locale(locale))
    }

    package func time(_ minute: Int) -> String {
        "\(hour(minute / 60 % 24)):\((minute % 60).formatted(.number.precision(.integerLength(2)).locale(locale)))"
    }

    /// What is under an event's title: when, and where.
    package func detail(of event: PlannerEvent) -> String {
        guard !event.isAllDay else { return event.place ?? "" }
        let when = event.to - event.from > 60 ? "\(time(event.from)) \u{2013} \(time(event.to))" : time(event.from)
        return event.place.map { "\(when), \($0)" } ?? when
    }
}
