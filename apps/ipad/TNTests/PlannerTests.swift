import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import TNEditor
@testable import TNFormat
@testable import TNModel
@testable import TNNotebook
@testable import TNRender

/// `Docs/Contract.md`, *A planner page knows its date*.
private func calendar(_ zone: String, firstWeekday: Int = 1) throws -> Calendar {
    var calendar = Calendar(identifier: .gregorian)
    let zone = TimeZone(identifier: zone)
    calendar.timeZone = try #require(zone)
    calendar.firstWeekday = firstWeekday
    return calendar
}

private func day(_ year: Int, _ month: Int, _ day: Int) throws -> PlannerDay {
    let greenwich = try calendar("GMT")
    let noon = greenwich.date(from: DateComponents(year: year, month: month, day: day, hour: 12))
    return PlannerDay(try #require(noon), in: greenwich)
}

private let blue = RGBA8(red: 40, green: 90, blue: 220, alpha: 255)

@Suite("Planner dates")
struct PlannerDateTests {
    @Test("A day is the date on the wall wherever it is asked, and begins when that date does, on the days the clocks change too")
    func days() throws {
        var dice = Dice(3)
        for zone in ["GMT", "America/Chicago", "Asia/Kolkata", "Pacific/Apia", "America/Sao_Paulo", "Asia/Beirut", "Pacific/Kiritimati"] {
            let there = try calendar(zone)
            for _ in 0..<400 {
                let time = Date(timeIntervalSince1970: Double.random(in: 1_000_000...4_000_000_000, using: &dice))
                let day = PlannerDay(time, in: there), parts = there.dateComponents([.year, .month, .day, .weekday], from: time)
                #expect(day.parts == (parts.year ?? 0, parts.month ?? 0, parts.day ?? 0))
                #expect(day.weekday == parts.weekday)
                #expect(day.start(in: there) == there.startOfDay(for: time), "\(zone) \(time)")
                #expect(PlannerDay(day.start(in: there), in: there) == day)
                #expect(day.adding(40).number - day.number == 40)
            }
        }
        #expect(try day(2024, 2, 29).adding(1).parts == (2024, 3, 1))
        #expect(try day(2026, 12, 23).weekday == 4)
    }

    @Test("A week begins on the day it is told to, a month's first row holds its first, and the next after the one before is itself")
    func spans() throws {
        var dice = Dice(9)
        for _ in 0..<2_000 {
            let day = PlannerDay(number: Int.random(in: 100...80_000, using: &dice)), weekday = Int.random(in: 1...7, using: &dice)
            for span in Planner.Span.allCases {
                let planner = Planner(span, of: day, firstWeekday: weekday)
                #expect(planner.contains(day) && !planner.contains(planner.days.upperBound) && !planner.contains(planner.days.lowerBound.adding(-1)))
                #expect(span == .day || planner.first.weekday == weekday)
                let count = planner.days.upperBound.number - planner.days.lowerBound.number
                #expect(span == .day ? count == 1 : span == .week ? count == 7 : (28...31).contains(count) && planner.days.lowerBound.parts.day == 1)
                let next = planner.moved(by: 1)
                #expect(next.days.lowerBound == planner.days.upperBound && next.moved(by: -1) == planner)
                #expect(span == .day || next.first.weekday == weekday)
                #expect(planner.of(day.adding(40)).contains(day.adding(40)))
                let read = try JSONDecoder().decode(Planner.self, from: JSONEncoder().encode(planner))
                #expect(read == planner)
            }
        }
    }

    @Test("The nearest there is none of is found past those there are, and the ends of the calendar are ends")
    func next() throws {
        let week = Planner(.week, of: try day(2026, 12, 23), firstWeekday: 2)
        #expect(week.first.parts == (2026, 12, 21))
        #expect(week.next(without: [week, week.moved(by: 1), week.moved(by: 2), week.moved(by: 4)]) == week.moved(by: 3))
        #expect(week.next(-1, without: [week.moved(by: -1)]) == week.moved(by: -2))
        let last = Planner(.day, from: PlannerDay(number: 84_005))
        #expect(last.moved(by: 1) == last && last.next(without: [last]) == last)
        #expect(Planner(.month, of: PlannerDay(number: 84_005)).moved(by: 40).contains(PlannerDay(number: 84_005)))
    }

    @Test("A date that is none is refused, not made into one", arguments: [
        #"{"span":"week","first":-1}"#, #"{"span":"week","first":84006}"#, #"{"span":"year","first":20000}"#, #"{"span":"day"}"#, #"{"span":"month","first":20442}"#,
    ])
    func refused(_ record: String) {
        #expect(throws: (any Error).self) { try JSONDecoder().decode(Planner.self, from: Data(record.utf8)) }
    }

    @Test("A paper with a date is blank paper and stays so, and set out or ruled another way it has none")
    func papers() throws {
        let paper = PageTemplate.blank.with(planner: Planner(.week, of: try day(2026, 12, 23)))
        #expect(paper.with(color: .yellow).planner == paper.planner && paper.with(weight: 2).planner == paper.planner)
        #expect(paper.with(pattern: .lined).planner == nil && paper.with(layout: .cornell).planner == nil)
        let next = paper.with(planner: Planner(.week, of: try day(2027, 3, 1)))
        #expect(next != paper && next.undated == paper.undated)
        #expect(paper.undated != PageTemplate.blank.with(planner: Planner(.day, of: try day(2026, 12, 23))).undated)
        #expect(paper.rules == nil && paper.rows == nil)
        let bytes = try JSONEncoder().encode(paper)
        #expect(try JSONDecoder().decode(PageTemplate.self, from: bytes) == paper)
        // One that says it is lined and has a date is broken.
        let broken = try #require(String(data: bytes, encoding: .utf8)).replacingOccurrences(of: "\"blank\"", with: "\"lined\"")
        #expect(throws: (any Error).self) { try JSONDecoder().decode(PageTemplate.self, from: Data(broken.utf8)) }
    }
}

@Suite("Planner events")
struct PlannerEventTests {
    private func pieces(_ start: Date, _ end: Date, isAllDay: Bool = false, in there: Calendar, on days: Range<PlannerDay>? = nil) -> [PlannerEvent] {
        let first = PlannerDay(start, in: there)
        return PlannerEvent.pieces("Event", place: "", color: blue, from: start, to: end, isAllDay: isAllDay, on: days ?? first.adding(-20)..<first.adding(20), in: there)
    }

    private func time(_ parts: (Int, Int, Int, Int, Int), in there: Calendar) throws -> Date {
        let time = there.date(from: DateComponents(year: parts.0, month: parts.1, day: parts.2, hour: parts.3, minute: parts.4))
        return try #require(time)
    }

    @Test("One over midnight is on both days, one that ends at midnight on one, and one a day long has no hours")
    func overDays() throws {
        let there = try calendar("America/Chicago"), monday = try day(2026, 12, 21)
        let late = pieces(try time((2026, 12, 21, 22, 30), in: there), try time((2026, 12, 22, 1, 15), in: there), in: there)
        #expect(late.map(\.day) == [monday, monday.adding(1)] && late.map(\.from) == [1_350, 0] && late.map(\.to) == [1_440, 75])
        #expect(late.allSatisfy { !$0.isAllDay && $0.place == nil })
        let evening = pieces(try time((2026, 12, 21, 20, 0), in: there), try time((2026, 12, 22, 0, 0), in: there), in: there)
        #expect(evening.map(\.day) == [monday] && evening.map(\.to) == [1_440])
        let trip = pieces(try time((2026, 12, 21, 9, 0), in: there), try time((2026, 12, 23, 9, 0), in: there), in: there)
        #expect(trip.count == 3 && trip.allSatisfy(\.isAllDay))
        let moment = pieces(try time((2026, 12, 21, 9, 0), in: there), try time((2026, 12, 21, 9, 0), in: there), in: there)
        #expect(moment.count == 1 && moment[0].from == 540 && moment[0].to == 540)
        // As EventKit has it, an all-day event ends a second before midnight.
        let whole = pieces(try time((2026, 12, 21, 0, 0), in: there), try time((2026, 12, 22, 0, 0), in: there).addingTimeInterval(-1), isAllDay: true, in: there)
        #expect(whole.map(\.day) == [monday] && whole[0].isAllDay)
        #expect(pieces(try time((2026, 12, 21, 9, 0), in: there), try time((2026, 12, 21, 10, 0), in: there), in: there, on: monday.adding(1)..<monday.adding(8)).isEmpty)
    }

    @Test("It stands at the hour on this iPad's clock, wherever it was made, and on the day the clocks change at the hour on the wall")
    func zones() throws {
        let chicago = try calendar("America/Chicago"), tokyo = try calendar("Asia/Tokyo")
        let start = try time((2026, 12, 21, 18, 0), in: chicago)
        let there = pieces(start, start.addingTimeInterval(3_600), in: tokyo)
        #expect(there.map(\.day) == [try day(2026, 12, 22)] && there[0].from == 9 * 60 && there[0].to == 10 * 60)
        // The clocks go forward at 2 in the morning, and noon is noon.
        let noon = try time((2027, 3, 14, 12, 0), in: chicago)
        #expect(pieces(noon, noon.addingTimeInterval(3_600), in: chicago)[0].from == 12 * 60)
        let back = try time((2026, 11, 1, 9, 30), in: chicago)
        #expect(pieces(back, back.addingTimeInterval(1_800), in: chicago)[0].from == 9 * 60 + 30)
    }

    @Test("Any events at all, on any page: each is drawn on its own day or counted there, none runs into another or off its day, and every hour is where the page says", arguments: Planner.Span.allCases)
    func anyEvents(_ span: Planner.Span) throws {
        var dice = Dice(41)
        let sizes = [CGSize(width: 612, height: 792), CGSize(width: 792, height: 612), CGSize(width: 420, height: 595), CGSize(width: 1_024, height: 1_366), CGSize(width: 600, height: 600), CGSize(width: 2_000, height: 300)]
        for round in 0..<300 {
            let size = sizes[round % sizes.count], first = PlannerDay(number: Int.random(in: 20_000...21_000, using: &dice))
            let planner = Planner(span, of: first, firstWeekday: Int.random(in: 1...7, using: &dice)), layout = PlannerLayout(planner, size: size)
            let page = CGRect(origin: .zero, size: size).insetBy(dx: -0.01, dy: -0.01)
            let events = (0..<Int.random(in: 0...60, using: &dice)).map { n -> PlannerEvent in
                let from = Int.random(in: 0...1_439, using: &dice), isAllDay = Int.random(in: 0..<5, using: &dice) == 0
                return PlannerEvent(
                    title: "Event \(n)", color: blue, day: planner.first.adding(Int.random(in: -3...45, using: &dice)),
                    from: isAllDay ? 0 : from, to: isAllDay ? 1_440 : Int.random(in: from...1_440, using: &dice), isAllDay: isAllDay
                )
            }
            let blocks = layout.blocks(events)
            var shown: [PlannerEvent] = [], counted = 0
            for block in blocks {
                #expect(page.contains(block.rect), "\(block) on \(size)")
                #expect(block.rect.width > 0 && block.rect.height > 0)
                switch block.words {
                case .more(let count): counted += count
                case .event(let event):
                    shown.append(event)
                    let cell = try #require(layout.cell(of: event.day))
                    #expect(cell.insetBy(dx: -0.01, dy: -0.01).contains(block.rect), "an event off its day")
                    if block.isTimed, event.from >= 420, event.from < 1_200 {
                        #expect(abs(block.rect.minY - layout.y(at: event.from)) <= layout.unit)
                    }
                    // What isn't at its hour says when it is, and what is doesn't.
                    let isAtItsHour = block.isTimed && event.from >= 420 && event.from < 1_260 && abs(block.rect.minY - layout.y(at: event.from)) <= layout.unit
                    #expect(event.isAllDay ? !block.saysWhen : block.saysWhen || isAtItsHour, "\(block)")
                    if block.isTimed, event.from >= 420, event.from < 1_200 { #expect(!block.saysWhen) }
                }
            }
            let own = events.filter { planner.contains($0.day) }
            #expect(shown.count + counted == own.count && Set(shown.map(\.title)).count == shown.count)
            #expect(Set(shown.map(\.title)).isSubset(of: Set(own.map(\.title))))
            for (n, a) in blocks.enumerated() {
                for b in blocks.dropFirst(n + 1) { #expect(!a.rect.insetBy(dx: 0.01, dy: 0.01).intersects(b.rect.insetBy(dx: 0.01, dy: 0.01)), "\(a) and \(b)") }
            }
        }
    }

    @Test("What lasts for days is one bar over them, more than there is room for is a number, and what is before the first hour is there at the top")
    func bars() throws {
        let planner = Planner(.week, of: try day(2026, 12, 23), firstWeekday: 2), layout = PlannerLayout(planner, size: CGSize(width: 612, height: 792))
        func whole(_ title: String, _ days: ClosedRange<Int>) -> [PlannerEvent] {
            days.map { PlannerEvent(title: title, color: blue, day: planner.first.adding($0), from: 0, to: 1_440, isAllDay: true) }
        }
        let blocks = layout.blocks(whole("Midterms", 0...4) + whole("Trip", 1...2) + whole("Birthday", 2...2) + whole("Fair", 2...3))
        let bars = blocks.filter { if case .event = $0.words { true } else { false } }
        #expect(bars.count == 2 && bars[0].rect.width > 4.9 * layout.columns[0].width)
        #expect(blocks.contains { $0.words == .more(2) } && blocks.contains { $0.words == .more(1) })
        let early = layout.blocks([PlannerEvent(title: "Train", color: blue, day: planner.first, from: 340, to: 380)])
        #expect(early.count == 1 && early[0].saysWhen && abs(early[0].rect.minY - layout.top) < 1 && early[0].rect.height >= layout.line - 1.1 * layout.unit)
        // Alone it has the whole day, on a page of one day too, and two share it.
        for span in [Planner.Span.day, .week] {
            let page = PlannerLayout(Planner(span, of: planner.first, firstWeekday: 2), size: CGSize(width: 612, height: 792))
            let class1 = PlannerEvent(title: "Calculus II", color: blue, day: planner.first, from: 600, to: 660)
            let class2 = PlannerEvent(title: "Study group", color: blue, day: planner.first, from: 630, to: 690)
            let day = page.columns[0].width, alone = page.blocks([class1]).map(\.rect.width), both = page.blocks([class1, class2]).map(\.rect.width)
            #expect(alone.count == 1 && alone.allSatisfy { $0 > day * 0.9 })
            #expect(both.count == 2 && both.allSatisfy { $0 < day / 2 })
        }
        let night = layout.blocks([PlannerEvent(title: "Party", color: blue, day: planner.first, from: 1_380, to: 1_440)])
        #expect(night.count == 1 && night[0].saysWhen && abs(night[0].rect.maxY - layout.bottom) < 1)
    }

    @Test("A title goes on to another line between words, whatever its width, and loses none")
    func wrapping() {
        let titles = ["Cell biology", "Electrophysiology lab with Dr. Vandersteen", "Multi-variable calculus II", "a", "Donaudampfschifffahrtsgesellschaft", "Office hours\nin the library"]
        func words(_ text: String) -> [String] { text.split { $0.isWhitespace || $0 == "-" }.map(String.init) }
        for title in titles {
            for width in stride(from: 1.0, through: 200, by: 3) {
                for most in 1...4 {
                    let lines = PlannerDrawing.parts(title, .emphasizedSystem, 8.6, width, most: most)
                    #expect(!lines.isEmpty && lines.count <= most && !lines.contains(""), "\(title) at \(width): \(lines)")
                    let kept = lines.flatMap(words)
                    #expect(kept == words(title), "\(title) at \(width): \(lines)")
                }
            }
        }
        #expect(PlannerDrawing.parts("Cell biology", .emphasizedSystem, 8.6, 30, most: 3) == ["Cell", "biology"])
        #expect(PlannerDrawing.parts("\u{7D30}\u{80DE}\u{751F}\u{7269}\u{5B66}", .emphasizedSystem, 8.6, 20, most: 5).count > 1, "a script with no spaces breaks where it does")
    }

    @Test("Hours and dates are written the reader's way: 12 hours or 24, and the names of their language")
    func words() throws {
        let american = PlannerWords(Locale(identifier: "en_US")), german = PlannerWords(Locale(identifier: "de_DE")), arabic = PlannerWords(Locale(identifier: "ar_EG"))
        #expect(!american.isWholeClock && german.isWholeClock)
        #expect([7, 12, 13, 21].map(american.hour) == ["7", "12", "1", "9"] && [7, 12, 13, 21].map(german.hour) == ["7", "12", "13", "21"])
        #expect(american.time(13 * 60 + 5) == "1:05" && german.time(13 * 60 + 5) == "13:05" && american.time(5) == "12:05")
        let week = Planner(.week, of: try day(2026, 12, 29), firstWeekday: 2)
        #expect(american.title(week) == "Dec 28 \u{2013} Jan 3, 2027")
        #expect(american.title(Planner(.month, of: try day(2026, 12, 29))) == "December 2026")
        #expect(german.title(Planner(.day, of: try day(2026, 12, 29))).contains("Dezember"))
        #expect(american.name(try day(2026, 12, 29), in: .week) == ("Tue", "29"))
        #expect(arabic.number(try day(2026, 12, 29)) != "29")
        let long = PlannerEvent(title: "Lab", place: "Room 12", color: blue, day: week.first, from: 600, to: 720), short = PlannerEvent(title: "Lab", color: blue, day: week.first, from: 600, to: 660)
        #expect(american.detail(of: long) == "10:00 \u{2013} 12:00, Room 12" && american.detail(of: short) == "10:00")
    }
}

/// Seeded, so a page that fails is the same page again.
private struct Dice: RandomNumberGenerator {
    var state: UInt64
    init(_ seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

@Suite("Planner pages in a notebook")
@MainActor
struct PlannerPageTests {
    private func editor(_ name: String, on paper: PageTemplate) async throws -> (Scratch, Notebook, EditorViewModel) {
        let scratch = try Scratch(name)
        let book = try await Notebook.create(at: scratch.notebookURL, schedule: fast)
        let editor = EditorViewModel(binding: EditorBinding(notebook: book, surface: RecordingSurface()), palette: ToolPalette(store: MemoryPaletteStore()), theme: .macaron)
        await editor.setTemplate(paper)
        try await ready(book)
        return (scratch, book, editor)
    }

    private func ready(_ book: Notebook) async throws {
        book.windowChanged(to: book.pageIDs)
        try await waitUntil { book.pageIDs.allSatisfy { book.state(of: $0)?.content?.composite != nil && book.state(of: $0)?.content?.compositeInFlight == false } }
    }

    private func planners(_ book: Notebook) -> [Planner?] { book.pageIDs.map { book.paper(of: $0)?.drawn?.planner } }

    private let week = Planner(.week, from: PlannerDay(number: 20_808))
    private func paper(_ planner: Planner) -> PageTemplate { PageTemplate.blank.with(planner: planner) }
    private func event(_ title: String, _ planner: Planner, _ day: Int = 0, from: Int = 600, to: Int = 720) -> PlannerEvent {
        PlannerEvent(title: title, color: blue, day: planner.first.adding(day), from: from, to: to)
    }

    @Test("A page past the end is the next week, one before the first the week before, and one between two the next there is none of")
    func adding() async throws {
        let (scratch, book, editor) = try await editor("planner-add", on: paper(week))
        _ = scratch
        book.appendPage()
        book.appendPage()
        #expect(planners(book) == [week, week.moved(by: 1), week.moved(by: 2)])
        book.prependPage()
        #expect(planners(book).first == week.moved(by: -1))
        book.appendPage(after: book.pageIDs[1])
        #expect(planners(book) == [week.moved(by: -1), week, week.moved(by: 3), week.moved(by: 1), week.moved(by: 2)])
        _ = try await book.duplicatePage(book.pageIDs[1])
        #expect(planners(book)[1...2] == [week, week])
        // On lined paper the page after is lined, as it was.
        try await book.setPaper(.drawn(.lined), on: book.pageIDs[0])
        book.prependPage()
        #expect(planners(book)[0] == nil)
        #expect(editor.dated(.lined, at: .after) == .lined)
    }

    @Test("A template is offered with the date its page would have: today's, the next after a page of its kind, the one before it, and its own for the page being read")
    func dated() async throws {
        let (scratch, book, editor) = try await editor("planner-dated", on: .lined)
        _ = scratch
        let today = PlannerDay(.now), offered = paper(week), now = Planner(.week, of: today)
        #expect(editor.dated(offered, at: .after).planner == now && editor.dated(offered, at: nil).planner == now)
        await editor.addPage(.after, template: editor.dated(offered, at: .after))
        try await ready(book)
        book.currentPageID = book.pageIDs[1]
        #expect(editor.dated(offered, at: .after).planner == now.moved(by: 1) && editor.dated(offered, at: .before).planner == now.moved(by: -1))
        #expect(editor.dated(offered, at: nil).planner == now)
        let day = paper(Planner(.day, of: week.first))
        #expect(editor.dated(day, at: nil).planner == Planner(.day, of: today) && editor.dated(day, at: .last).planner == Planner(.day, of: today))
        #expect(editor.plannersNear == [now] && editor.isOnPlanner)
        #expect(editor.plannerPage(of: today) == book.pageIDs[1] && editor.missingPlanner(of: today) == nil)
    }

    @Test("Today's page is gone to where there is one, and made where its date belongs where there is none")
    func today() async throws {
        let (scratch, book, editor) = try await editor("planner-today", on: paper(week))
        _ = scratch
        let far = week.moved(by: 6)
        await editor.addPage(.after, template: paper(far))
        try await ready(book)
        let wanted = try #require(editor.missingPlanner(of: week.moved(by: 3).first.adding(2)))
        #expect(wanted == week.moved(by: 3))
        await editor.addPlannerPage(wanted)
        #expect(planners(book) == [week, wanted, far])
        await editor.addPlannerPage(week.moved(by: -4))
        #expect(planners(book) == [week.moved(by: -4), week, wanted, far])
        #expect(book.page(of: wanted.first.adding(6)) == book.pageIDs[2] && book.page(of: wanted.first.adding(7)) == nil)
        editor.setReading(true)
        #expect(editor.missingPlanner(of: week.moved(by: 9).first) == nil)
        await editor.addPlannerPage(week.moved(by: 9))
        #expect(book.pageCount == 4, "open to read only, none is made")
    }

    private func color(_ image: CGImage, at point: CGPoint, of size: CGSize) throws -> [Int] {
        let context = try #require(CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let scale = CGFloat(image.width) / size.width
        context.interpolationQuality = .none
        context.draw(image, in: CGRect(x: -point.x * scale, y: -(CGFloat(image.height) - point.y * scale), width: CGFloat(image.width), height: CGFloat(image.height)))
        let bytes = try #require(context.data).assumingMemoryBound(to: UInt8.self)
        return (0..<3).map { Int(bytes[$0]) }
    }

    private func isBlue(_ color: [Int]) -> Bool { color[2] - color[0] > 25 }

    @Test("What the calendars have is drawn on its page and on no other, moves when it moves, and is nowhere in what is saved")
    func shown() async throws {
        let (scratch, book, editor) = try await editor("planner-shown", on: paper(week))
        _ = scratch
        book.appendPage()
        await editor.addPage(.last, template: .lined)
        try await ready(book)
        await book.flush()
        let size = CGSize(width: 612, height: 792), layout = PlannerLayout(week, size: size)
        let ten = CGPoint(x: layout.columns[1].midX, y: layout.y(at: 700)), three = CGPoint(x: layout.columns[1].midX, y: layout.y(at: 940))
        func page(_ n: Int) throws -> CGImage { try #require(book.state(of: book.pageIDs[n])?.content?.composite?.image) }
        #expect(!isBlue(try color(page(0), at: ten, of: size)))
        let second = try page(1), lined = try page(2), versions = book.contentVersions
        await editor.show(PlannerMarks(events: [event("Lab", week, 1)]))
        try await ready(book)
        #expect(try isBlue(color(page(0), at: ten, of: size)) && !isBlue(color(page(0), at: three, of: size)))
        #expect(try page(1) === second && page(2) === lined, "a page with nothing new on it is not drawn again")
        await editor.show(PlannerMarks(events: [event("Lab", week, 1, from: 900, to: 1_000)]))
        try await ready(book)
        #expect(try !isBlue(color(page(0), at: ten, of: size)) && isBlue(color(page(0), at: three, of: size)))
        #expect(!book.isDirty && book.contentVersions == versions)
        let small = try #require(await editor.thumbnail(of: book.pageIDs[0]))
        #expect(!isBlue(try color(small, at: three, of: size)), "a thumbnail is kept, so it has none")
        await editor.show(.none)
        try await ready(book)
        #expect(!isBlue(try color(page(0), at: three, of: size)))
    }

    @Test("A page loaded after the calendars were read has them, and one being drawn as they change is drawn again")
    func late() async throws {
        let (scratch, book, editor) = try await editor("planner-late", on: paper(week))
        _ = scratch
        let size = CGSize(width: 612, height: 792), at = CGPoint(x: PlannerLayout(week, size: size).columns[0].midX, y: PlannerLayout(week, size: size).y(at: 700))
        for step in 1...4 { book.appendPage(); _ = step }
        await book.flush()
        book.windowChanged(to: [book.pageIDs[0]])
        try await waitUntil { book.state(of: book.pageIDs[0])?.content?.composite != nil }
        let events = (0...4).map { event("Lab", week.moved(by: $0)) }
        book.windowChanged(to: book.pageIDs)
        for n in 0..<12 { await editor.show(PlannerMarks(events: n.isMultiple(of: 2) ? events : [])) ; await Task.yield() }
        await editor.show(PlannerMarks(events: events))
        try await ready(book)
        for page in book.pageIDs { #expect(isBlue(try color(try #require(book.state(of: page)?.content?.composite?.image), at: at, of: size))) }
    }

    @Test("An export shows them as this iPad does, not which day is today, and none where they were left out")
    func exported() async throws {
        let (scratch, book, editor) = try await editor("planner-export", on: paper(week))
        _ = scratch
        let size = CGSize(width: 612, height: 792), layout = PlannerLayout(week, size: size), at = CGPoint(x: layout.columns[0].midX, y: layout.y(at: 700))
        var asked: [Set<Planner>] = []
        let events = [event("Lab", week)], monday = week.first
        editor.readCalendars = { asked.append($0); return PlannerMarks(today: monday, events: events) }
        func picture(_ request: EditorViewModel.ExportRequest) async throws -> CGImage {
            editor.export(request)
            try await waitUntil { editor.exportProgress == nil }
            let data = try #require(editor.exportedFiles.first?.data)
            let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
            return try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        }
        #expect(editor.hasPlanners(among: [1]) && !editor.hasPlanners(among: [2]))
        let whole = try await picture(.init(format: .image, pages: [1], name: "Week"))
        #expect(try isBlue(color(whole, at: at, of: size)))
        #expect(asked == [[week]])
        let bare = try await picture(.init(format: .image, pages: [1], name: "Week", includesEvents: false))
        #expect(try !isBlue(color(bare, at: at, of: size)))
        let none = try await picture(.init(format: .image, pages: [1], name: "Week", includesPaper: false))
        #expect(try !isBlue(color(none, at: at, of: size)))
        #expect(asked.count == 1, "asked for only when they are to be shown")
        _ = book
    }

    @Test("Any planner draws on any page, by day and by night, with nothing on it or everything", arguments: Planner.Span.allCases)
    func draws(_ span: Planner.Span) async throws {
        var dice = Dice(5), turn: UInt64 = 0
        let renderer = Renderer(assets: NoAssets())
        for size in [PageGeometry.letter, PageGeometry(width: 792, height: 612), PageGeometry(width: 200, height: 200), PageGeometry(width: 1_024, height: 1_366)] {
            for appearance in [PageAppearance.light, .dark] {
                turn += 1
                let planner = Planner(span, of: PlannerDay(number: Int.random(in: 20_000...22_000, using: &dice)))
                let events = (0..<40).map { n in
                    PlannerEvent(
                        title: n.isMultiple(of: 7) ? "" : String(repeating: "Long name ", count: n % 5 + 1), place: n.isMultiple(of: 3) ? "Somewhere" : nil, color: blue,
                        day: planner.first.adding(n % 35), from: (n * 97) % 1_300, to: (n * 97) % 1_300 + 140, isAllDay: n.isMultiple(of: 5)
                    )
                }
                await renderer.show(PlannerMarks(today: planner.days.lowerBound, events: events), turn: turn)
                let drawn = await renderer.composite(geometry: size, paper: .drawn(paper(planner)), layers: [], scale: 1, appearance: appearance, notes: 1)
                #expect(drawn != nil)
            }
        }
    }
}

private struct NoAssets: AssetReading {
    func readAsset(_ ref: AssetRef) async throws(FormatFault) -> Data { throw .corruptJSON("there is none") }
}
