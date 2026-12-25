import CoreGraphics
import Foundation
import Testing
@testable import TNAssistant
@testable import TNEditor
@testable import TNFormat
@testable import TNLibrary
@testable import TNModel
@testable import TNNotebook

private typealias Item = TNLibrary.LibraryItem

/// When a card comes back. The numbers are the ones FSRS's authors test their
/// own scheduler by.
@Suite("Flashcards: when they come back")
struct CardScheduleTests {
    private static let zone = TimeZone(identifier: "America/New_York")!
    private static func calendar(_ zone: TimeZone = zone) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return calendar
    }
    private static func date(_ day: Int, _ hour: Int, _ minute: Int = 0, month: Int = 12, in zone: TimeZone = zone) -> Date {
        calendar(zone).date(from: DateComponents(year: 2026, month: month, day: day, hour: hour, minute: minute))!
    }

    @Test("The memory after a run of answers is FSRS-6's own, and so are the days between them")
    func reference() {
        var memory = CardMemory(.again)
        for (answer, days) in zip([CardAnswer.good, .good, .good, .good, .good], [0, 1, 3, 8, 21]) { memory = memory.answered(answer, after: days) }
        #expect(abs(memory.stability - 53.62691) < 1e-4 && abs(memory.difficulty - 6.3574867) < 1e-6)

        let answers: [CardAnswer] = [.good, .good, .good, .good, .good, .good, .again, .again, .good, .good, .good, .good, .good]
        // Nothing where their scheduler has a step of minutes, as this has for
        // Again.
        let expected = [0, 2, 11, 46, 163, 498, 0, 0, 2, 4, 7, 12, 21]
        var held = CardMemory(answers[0])
        for n in 1..<answers.count {
            held = held.answered(answers[n], after: expected[n - 1])
            if expected[n] > 0 { #expect(held.interval == expected[n], "answer \(n + 1)") }
        }
        #expect(CardAnswer.allCases.map { CardMemory($0).interval } == [1, 1, 2, 8])
        // Known nine times in ten when it comes back, and less the longer it
        // is left.
        #expect(abs(memory.recall(after: Int(memory.stability.rounded())) - 0.9) < 0.002)
        #expect(memory.recall(after: 0) == 1 && memory.recall(after: 400) < memory.recall(after: 100))
    }

    @Test("Whatever is answered, however late or often, the numbers stay in their bounds, Easy is never sooner than Good nor Good than Hard")
    func abuse() {
        var dice = SeededRandom(seed: 8)
        for _ in 0..<400 {
            var memory = CardMemory(CardAnswer.allCases.randomElement(using: &dice)!)
            for _ in 0..<40 {
                let days = [0, 0, 1, 2, 9, 60, 900, 20_000].randomElement(using: &dice)!
                let next = CardAnswer.allCases.map { memory.answered($0, after: days) }
                #expect(next.allSatisfy { $0.stability.isFinite && $0.stability > 0 && (1...10).contains($0.difficulty) && (1...3_650).contains($0.interval) })
                #expect(next[1].interval <= next[2].interval && next[2].interval <= next[3].interval)
                #expect(next[0].stability <= memory.stability)
                memory = next.randomElement(using: &dice)!
            }
        }
    }

    @Test("A day goes on until four in the morning where the person is, over a change of clocks too, and is one number everywhere")
    func days() {
        let calendar = Self.calendar(), day = StudyDay(Self.date(23, 20), in: calendar)
        #expect(StudyDay(Self.date(24, 3, 59), in: calendar) == day && StudyDay(Self.date(24, 4), in: calendar) == day.adding(1))
        #expect(StudyDay(Self.date(1, 0, 30, month: 1), in: calendar).number == StudyDay(Self.date(1, 12, 0, month: 1), in: calendar).number - 1)
        for number in stride(from: day.number, to: day.number + 400, by: 1) {
            let one = StudyDay(number: number)
            #expect(StudyDay(one.start(in: calendar), in: calendar) == one && StudyDay(one.start(in: calendar).addingTimeInterval(-60), in: calendar) == one.adding(-1))
        }
        // The same evening in New York and in Tokyo's is two days, and each
        // review says its own.
        let tokyo = Self.calendar(TimeZone(identifier: "Asia/Tokyo")!)
        #expect(StudyDay(Self.date(23, 20), in: tokyo) == day.adding(1))
        #expect(StudyDay(Date(timeIntervalSince1970: 4 * 3_600), in: Self.calendar(.gmt)).number == 0)
    }

    private static func review(_ answer: CardAnswer, _ day: Int, _ minute: Int = 0) -> CardReview {
        CardReview(answer, at: date(day, 9, minute), in: calendar())
    }

    @Test("What a card comes to is worked out from its answers, in whatever order they came in, and two iPads' meet as one run")
    func standing() {
        let a = [Self.review(.good, 1), Self.review(.good, 3), Self.review(.hard, 14)], b = [Self.review(.again, 5), Self.review(.good, 5, 12)]
        let whole = CardStanding(a + b)
        #expect(whole == CardStanding(b + a) && whole == CardStanding((a + b).reversed()) && whole != CardStanding(a))
        #expect(whole.last == a[2])
        var memory = CardMemory(.good)
        for (answer, days) in [(CardAnswer.good, 2), (.again, 2), (.good, 0), (.hard, 9)] { memory = memory.answered(answer, after: days) }
        #expect(whole.memory == memory)
        #expect(whole.next == .on(a[2].day.adding(memory.interval)))
        // One answered on an iPad whose day is behind goes back no days.
        let behind = CardReview(at: a[2].at + 1, day: a[2].day.adding(-3), answer: .good)
        #expect(CardStanding(a + [behind]).memory?.stability.isFinite == true)
        #expect(CardStanding([]).next == nil && CardStanding([]).recall(on: StudyDay(number: 1)) == 1)
    }

    @Test("Each answer says when it brings the card back, and that is when it does")
    func promises() {
        let calendar = Self.calendar(), now = Self.date(20, 9)
        for before in [[], [Self.review(.good, 10)], [Self.review(.good, 10), Self.review(.easy, 13)], [Self.review(.again, 20, -20)]] {
            for answer in CardAnswer.allCases {
                let review = CardReview(answer, at: now, in: calendar)
                #expect(CardStanding(before).next(after: answer, at: now, in: calendar) == CardStanding(before + [review]).next, "\(answer) after \(before.count)")
            }
        }
        #expect(CardStanding([]).next(after: .again, at: now, in: calendar) == .soon(now.addingTimeInterval(600)))
    }

    private static func card(_ made: Int, _ reviews: [CardReview] = [], isPaused: Bool = false) -> Flashcard {
        let words = ElementDrawing(ink: Ink(), layers: [textLayer("card \(made)")])
        return Flashcard(question: words, answer: words, page: nil, made: Int64(made), isPaused: isPaused, reviews: reviews)
    }

    @Test("What is nearest forgotten is asked first, then what is new in the order it was made, and what was just answered Again last; what is paused, never")
    func queue() {
        let calendar = Self.calendar(), now = Self.date(23, 9)
        let shaky = Self.card(1, [Self.review(.hard, 1)]), firm = Self.card(2, [Self.review(.easy, 14)]), later = Self.card(3, [Self.review(.easy, 22)])
        let new = [Self.card(4), Self.card(5)], waited = Self.card(6, [CardReview(.again, at: now.addingTimeInterval(-700), in: calendar)])
        let waiting = Self.card(7, [CardReview(.again, at: now.addingTimeInterval(-60), in: calendar)]), paused = Self.card(8, isPaused: true)
        let deck = FlashcardDeck(id: NotebookID(), name: "Bio", cards: [new[1], paused, waiting, later, firm, waited, new[0], shaky])
        #expect(deck.queue(at: now, in: calendar).map(\.made) == [6, 1, 2, 4, 5, 7])
        let today = StudyDay(now, in: calendar)
        #expect(deck.forecast(days: 7, from: today) == [6, 0, 0, 0, 0, 0, 0] && deck.forecast(days: 9, from: today)[7] == 1)
        #expect(deck.nextUp(after: today)?.day == today.adding(7) && deck.nextUp(after: today)?.count == 1)
        // A card that was due days ago is today's, and one answered Again
        // yesterday evening is due from the morning.
        let left = Self.card(9, [CardReview(.again, at: Self.date(22, 23, 55), in: calendar)])
        #expect(FlashcardDeck(id: NotebookID(), name: "", cards: [left]).queue(at: now, in: calendar).count == 1)
    }

    @Test("A hundred due are a hundred to go through, each once")
    func hundred() {
        let calendar = Self.calendar(), now = Self.date(23, 9)
        var deck = FlashcardDeck(id: NotebookID(), name: "Bio", cards: (0..<100).map { n in Self.card(n, n.isMultiple(of: 2) ? [Self.review(.hard, 1 + n % 7)] : []) })
        var asked: Set<CardID> = []
        for left in stride(from: 100, to: 0, by: -1) {
            let queue = deck.queue(at: now, in: calendar)
            #expect(queue.count == left && asked.insert(queue[0].id).inserted)
            let at = deck.cards.firstIndex { $0.id == queue[0].id }!
            deck.cards[at].reviews.append(CardReview(.good, at: now, in: calendar))
        }
        #expect(deck.queue(at: now, in: calendar).isEmpty && deck.forecast(days: 60, from: StudyDay(now, in: calendar)).reduce(0, +) == 100)
    }
}

/// The cards as the library keeps them, and a sitting.
@Suite("Flashcards: kept, and gone through")
@MainActor
struct CardDeskTests {
    private let scratch: Scratch
    private let library: Library
    private let clock = Clock()

    @MainActor
    final class Clock {
        var now = Date(timeIntervalSince1970: 1_798_030_800)
    }

    init() throws {
        scratch = try Scratch("cards")
        library = Library(store: try LibraryStore(base: scratch.root))
    }

    private var store: LibraryStore { library.store }

    static func line(_ y: Double, _ x: Double = 0) -> ElementDrawing {
        ElementDrawing(ink: Ink(strokes: [TestInk.line(from: CGPoint(x: x, y: y), to: CGPoint(x: x + 90, y: y), width: 2)]), layers: [])
    }

    static func card(_ n: Int = 0, page: PageID? = nil) -> Flashcard {
        Flashcard(question: line(4), answer: ElementDrawing(ink: Ink(), layers: [textLayer("answer \(n)")]), page: page, made: Int64(1_000 + n))
    }

    private func notebook(_ name: String = "Biology", cards: Int = 0) async throws -> (item: Item, id: NotebookID) {
        let item = try await store.createNotebook(named: name, in: ""), id = try #require(item.notebookID)
        for n in 0..<cards { try await store.keep(Self.card(n), in: id) }
        return (item, id)
    }

    private func desk() async -> CardDesk {
        let desk = CardDesk(store: store) { [clock] in clock.now }
        await desk.reload()
        return desk
    }

    // MARK: Kept

    @Test("A card is kept whole: ink, words, a photo and tape on either side, its page, whether it is paused and every answer, and reads back after a reopen")
    func whole() async throws {
        let (item, id) = try await notebook(), page = try #require(try await store.space.load(id).index.pageIDs.first)
        let photo = AssetRef(id: AssetID(), format: .heic)
        let picture = Layer(id: LayerID(), transform: .unitSquare(to: PageRect(x: 0, y: 0, width: 80, height: 60)), payload: .image(ImageLayer(asset: photo, naturalSize: PixelSize(width: 80, height: 60))))
        let strip = Layer(id: LayerID(), transform: .unitSquare(to: PageRect(x: 10, y: 20, width: 60, height: 20)), payload: .tape(TapeLayer(color: TapeLayer.papers[0].color)), raised: 4_000)
        let taped = Flashcard(question: ElementDrawing(ink: Self.line(4).ink, layers: [picture, strip]), answer: Self.line(30, 12), isTaped: true, page: page, made: 5)
        await #expect(throws: LibraryError.self, "its photo is not there") { try await store.keep(taped, in: id) }
        #expect(try await store.cards(of: id).isEmpty)
        #expect(try await store.keep(taped, files: [photo: Data("photo".utf8)], in: id))
        let other = Self.card(9)
        #expect(try await store.keep(other, in: id))
        let answers = [CardReview(.good, at: clock.now), CardReview(.again, at: clock.now.addingTimeInterval(9_000))]
        for answer in answers { try await store.answer(taped.id, answer, in: id) }
        try await store.pause(other.id, true, in: id)

        let again = try LibraryStore(base: scratch.root), read = try await again.cards(of: id)
        #expect(read.map(\.id) == [taped.id, other.id] && read[0].question.layers == [picture, strip] && read[0].answer == taped.answer)
        #expect(read[0].isTaped && read[0].page == page && read[0].made == 5 && read[0].reviews.count == 2 && Set(read[0].reviews.map(\.id)) == Set(answers.map(\.id)))
        #expect(read[0].standing == CardStanding(answers) && read[1].isPaused && !read[0].isPaused && read[1].words.answer == "answer 9")
        #expect(try await again.space.readAsset(photo, of: id) == Data("photo".utf8))
        #expect(try await again.list(folder: "").map(\.name) == [item.name], "a deck is no notebook")
    }

    @Test("A card changed keeps its answers and lets go of what it no longer shows; an answer taken back is as if never given")
    func changed() async throws {
        let (_, id) = try await notebook(cards: 2), first = try await store.cards(of: id)[0]
        let review = CardReview(.easy, at: clock.now)
        try await store.answer(first.id, review, in: id)
        let next = Flashcard(id: first.id, question: ElementDrawing(ink: Ink(), layers: [textLayer("typed")]), answer: Self.line(8), page: nil, made: first.made)
        try await store.keep(next, in: id)
        let read = try await store.cards(of: id)[0]
        #expect(read.question == next.question && read.answer == next.answer && read.reviews == [review])
        let node = try #require(try await store.space.everything(under: id).first { $0.id == first.id.raw })
        #expect(node.fields.keys.filter { $0.hasPrefix("question/") || $0.hasPrefix("answer/") }.count == 2, "\(node.fields.keys.sorted())")
        try await store.takeBack(review.id, in: id)
        #expect(try await store.cards(of: id)[0].reviews.isEmpty)
        try await store.delete(first.id, in: id)
        #expect(try await store.cards(of: id).count == 1)
        // What is gone takes nothing more, and says nothing.
        try await store.answer(first.id, review, in: id)
        try await store.pause(first.id, true, in: id)
        try await store.delete(first.id, in: id)
        #expect(try await store.cards(of: id).count == 1)
    }

    @Test("Reviewing is no edit: the notebook's date, its cover's and its place in a library sorted by date stay; the deck goes to the trash with it, comes back with it, and is gone for good with it")
    func withItsNotebook() async throws {
        let (item, id) = try await notebook(cards: 1), desk = await desk()
        let before = try await store.list(folder: "")[0].modifiedAt, cover = try await store.coverSource(of: try #require(item.notebookID)).version
        desk.sit(with: id)
        desk.showAnswer()
        desk.answer(.good)
        await desk.settled()
        #expect(try await store.cards(of: id)[0].reviews.count == 1)
        #expect(try await store.list(folder: "")[0].modifiedAt == before)
        #expect(try await store.coverSource(of: try #require(item.notebookID)).version == cover)

        let entry = try await store.trash(at: item.relativePath)
        await desk.reload()
        #expect(!desk.hasCards && desk.sitting == nil, "its cards are not asked while it is in the trash")
        _ = try await store.recover(entry)
        await desk.reload()
        #expect(desk.decks.map(\.id) == [id])
        try await store.deletePermanently(try await store.trash(at: item.relativePath))
        #expect(try await !store.keep(Self.card(4), in: id))
        #expect(try await store.cards(of: id).isEmpty)
        #expect(await !desk.keep([Self.card(4)], in: id))
        #expect(desk.refusal != nil)
    }

    @Test("A copy of a notebook starts with no cards, and neither does the file one is shared as; a whiteboard has cards as a notebook does")
    func copies() async throws {
        let (item, id) = try await notebook(cards: 2)
        let copy = try #require(try await store.duplicateNotebook(at: item.relativePath).notebookID)
        let copied = try await store.cards(of: copy), own = try await store.cards(of: id)
        #expect(copied.isEmpty && own.count == 2)
        let file = try #require(try await SpudFile.data(of: id, named: "Biology", from: store.space))
        #expect(!file.isEmpty)
        let board = try await store.createWhiteboard(named: "Board", in: ""), there = try #require(board.notebookID)
        try await store.keep(Self.card(), in: there)
        let desk = await desk()
        #expect(desk.deck(there)?.isWhiteboard == true && desk.deck(there)?.pages.count == 1 && desk.deck(id)?.pages.count == 1)
        let boards = try await store.space.loadWhiteboard(there).boards, pages = try await store.space.load(id).index.pages
        #expect(boards.count == 1 && pages.count == 1)
    }

    @Test("A card that does not read is passed over and stays where it is; an answer that doesn't costs that answer; more than one card holds is refused")
    func unreadable() async throws {
        let (_, id) = try await notebook(cards: 3), cards = try await store.cards(of: id)
        try await store.answer(cards[1].id, CardReview(.good, at: clock.now), in: id)
        let review = CardReview(.hard, at: clock.now)
        try await store.answer(cards[1].id, review, in: id)
        try await store.space.setField(cards[0].id.raw, "card", Data("{\"cardID\":\"\(cards[0].id.raw.uuidString)\",\"later\":1}".utf8), in: id)
        try await store.space.setField(review.id.raw, "review", Data("{\"answer\":\"perhaps\"}".utf8), in: id)
        let read = try await store.cards(of: id)
        #expect(read.map(\.id) == [cards[1].id, cards[2].id] && read[0].reviews.count == 1)
        #expect(try await store.space.everything(under: id).contains { $0.id == cards[0].id.raw })
        for bad in [Flashcard(question: .empty, answer: Self.line(1), page: nil, made: 1), Flashcard(question: Self.line(1), answer: .empty, page: nil, made: 1),
                    Flashcard(question: Self.line(1), answer: Self.line(1), isTaped: true, page: nil, made: 1)] {
            await #expect(throws: LibraryError.self) { try await store.keep(bad, in: id) }
        }
        let much = ElementDrawing(ink: Ink(), layers: [textLayer(String(repeating: "word ", count: 1_000_000))])
        let error = await #expect(throws: LibraryError.self) { try await store.keep(Flashcard(question: much, answer: Self.line(1), page: nil, made: 1), in: id) }
        #expect(error == .cardTooLarge)
        #expect(try await store.cards(of: id).count == 2)
    }

    // MARK: A sitting

    @Test("The question, then the answer, then how well it was known, and on to the next until the deck is done; what was answered Again comes round when nothing else is left")
    func sitting() async throws {
        let (_, id) = try await notebook(cards: 3), desk = await desk()
        #expect(desk.dueToday == 3 && desk.forecast(days: 7).map(\.count) == [3, 0, 0, 0, 0, 0, 0])
        desk.sit()
        #expect(desk.sitting?.deck == id && desk.sitting?.card?.made == 1_000 && desk.sitting?.isAnswerShown == false)
        desk.answer(.good)
        clock.now += 5
        #expect(desk.sitting?.card?.made == 1_000 && !desk.canTakeBack, "not before the answer is seen")
        desk.showAnswer()
        desk.answer(.again)
        clock.now += 5
        #expect(desk.sitting?.card?.made == 1_001 && desk.sitting?.isAnswerShown == false && desk.dueToday == 3)
        for _ in 0..<2 {
            desk.showAnswer()
            desk.answer(.good)
            clock.now += 5
        }
        #expect(desk.sitting?.card?.made == 1_000, "the one answered Again, at once, with nothing else to ask")
        desk.showAnswer()
        desk.answer(.good)
        clock.now += 5
        #expect(desk.sitting?.card == nil && desk.sitting?.deck == id && desk.dueToday == 0)
        #expect((desk.nextUp(in: id)?.count ?? 0) > 0 && desk.forecast(days: 7).reduce(0) { $0 + $1.count } == 3)
        desk.takeBack()
        #expect(desk.sitting?.card?.made == 1_000 && desk.sitting?.isAnswerShown == true && desk.dueToday == 1)
        desk.answer(.easy)
        clock.now += 5
        await desk.settled()
        #expect(try await store.cards(of: id).map { $0.reviews.map(\.answer) }.map(Set.init) == [[.again, .easy], [.good], [.good]])
        clock.now += 40 * 86_400
        desk.sit()
        #expect(desk.dueToday == 3 && desk.sitting?.card != nil)
    }

    @Test("Another iPad's answers and a card changed or deleted under a sitting are taken up, and what was not in front stays put")
    func underneath() async throws {
        let (_, id) = try await notebook(cards: 3), desk = await desk(), cards = try await store.cards(of: id)
        desk.sit(with: id)
        desk.showAnswer()
        // The card in front, changed elsewhere, is shown as it is now.
        try await store.keep(Flashcard(id: cards[0].id, question: Self.line(70), answer: cards[0].answer, page: nil, made: 1_000), in: id)
        await desk.reload()
        #expect(desk.sitting?.card?.question == Self.line(70).comparable(to: desk.sitting?.card?.question) && desk.sitting?.isAnswerShown == true)
        // Answered elsewhere, it is not asked here again.
        try await store.answer(cards[0].id, CardReview(.easy, at: clock.now), in: id)
        await desk.reload()
        #expect(desk.sitting?.card?.id == cards[1].id && desk.sitting?.isAnswerShown == false)
        try await store.delete(cards[1].id, in: id)
        await desk.reload()
        #expect(desk.sitting?.card?.id == cards[2].id)
        desk.pause(cards[2], true, in: id)
        #expect(desk.sitting?.card == nil)
        desk.pause(cards[2], false, in: id)
        #expect(desk.sitting?.card?.id == cards[2].id)
        desk.delete(cards[2], in: id)
        desk.delete(cards[0], in: id)
        await desk.settled()
        await desk.reload()
        #expect(!desk.hasCards && desk.sitting == nil && desk.refusal == nil)
    }

    @Test("Pressed at random, in any order and faster than it is written, what is on screen is what is kept")
    func abuse() async throws {
        let ids = [try await notebook("One", cards: 6).id, try await notebook("Two", cards: 5).id]
        let desk = await desk()
        var dice = SeededRandom(seed: 31), made = 100
        for step in 0..<400 {
            switch Int.random(in: 0..<16, using: &dice) {
            case 0: desk.sit(with: ids.randomElement(using: &dice)!)
            case 1: desk.sit()
            case 2: desk.rise()
            case 3...5: desk.showAnswer()
            case 6...9: desk.answer(CardAnswer.allCases.randomElement(using: &dice)!)
            case 10: desk.takeBack()
            case 11:
                if let card = desk.sitting?.card, let deck = desk.sitting?.deck { desk.pause(card, !card.isPaused, in: deck) }
            case 12:
                if let deck = desk.decks.randomElement(using: &dice), let card = deck.cards.randomElement(using: &dice) { desk.pause(card, Bool.random(using: &dice), in: deck.id) }
            case 13:
                if made.isMultiple(of: 3), let deck = desk.decks.randomElement(using: &dice), let card = deck.cards.randomElement(using: &dice) { desk.delete(card, in: deck.id) }
                made += 1
            case 14:
                made += 1
                await desk.keep([Self.card(made)], in: ids.randomElement(using: &dice)!)
            default:
                clock.now += [30, 700, 90_000, 900_000].randomElement(using: &dice)!
                if step.isMultiple(of: 5) { await desk.reload() }
            }
            if let sitting = desk.sitting, let card = sitting.card {
                let held = desk.deck(sitting.deck)?.cards.first { $0.id == card.id }
                #expect(held?.isPaused == false && held?.reviews == card.reviews, "step \(step)")
            }
            #expect(desk.sitting?.card != nil || desk.sitting?.isAnswerShown != true)
        }
        await desk.settled()
        #expect(desk.refusal == nil)
        for deck in desk.decks {
            let kept = try await LibraryStore(base: scratch.root).cards(of: deck.id)
            #expect(kept.map(\.id) == deck.cards.sorted { ($0.made, $0.id.raw.uuidString) < ($1.made, $1.id.raw.uuidString) }.map(\.id))
            #expect(Dictionary(uniqueKeysWithValues: kept.map { ($0.id, Set($0.reviews.map(\.id))) }) == Dictionary(uniqueKeysWithValues: deck.cards.map { ($0.id, Set($0.reviews.map(\.id))) }))
            #expect(Set(kept.filter(\.isPaused).map(\.id)) == Set(deck.cards.filter(\.isPaused).map(\.id)))
        }
    }

    @Test("A card's picture is what is on it, a taped one hides its answer until it is lifted, and by night it is drawn for the dark")
    func pictures() async throws {
        let (_, id) = try await notebook(cards: 1), desk = await desk()
        let strip = Layer(id: LayerID(), transform: .unitSquare(to: PageRect(x: 0, y: 20, width: 90, height: 20)), payload: .tape(TapeLayer(color: TapeLayer.papers[0].color)), raised: .max / 2)
        let card = Flashcard(question: ElementDrawing(ink: Self.line(4).ink, layers: [strip]), answer: Self.line(30), isTaped: true, page: nil, made: 1)
        func face(_ drawing: ElementDrawing, _ name: String, _ appearance: PageAppearance = .light) async throws -> CardDesk.Face {
            try #require(await desk.face(of: drawing, in: id, scale: 2, appearance: appearance, called: name))
        }
        let asked = try await face(card.question, "asked"), told = try await face(card.lifted, "told")
        func at(_ y: Double, _ face: CardDesk.Face) -> (r: UInt8, g: UInt8, b: UInt8, a: UInt8) {
            pixel(face.image, x: Int((45 - face.part.minX) * 2), y: Int((y - face.part.minY) * 2))
        }
        #expect(at(4, asked).r < 0x40 && at(30, asked).r > 0x80 && at(30, asked).a == 0xFF, "the strip is over it")
        #expect(at(30, told).r < 0xA0, "\(at(30, told))")
        let night = try await face(card.question, "asked", .dark)
        #expect(at(4, night).r > 0xA0)
    }
}

private extension ElementDrawing {
    /// Itself with the strokes' own identities, to be compared by where they
    /// lie.
    func comparable(to other: ElementDrawing?) -> ElementDrawing? {
        guard let other, other.ink.strokes.count == ink.strokes.count, abs(other.ink.bounds.midY - ink.bounds.midY) < 0.1 else { return nil }
        return other
    }
}

extension SpaceStore {
    func setField(_ object: UUID, _ field: String, _ value: Data, in document: NotebookID) throws {
        _ = try space.commit(scope: document.raw) { sets in sets.set(object, field, value) }
    }
}

/// Cards the assistant makes: what it is sent, and what is taken from what it
/// says.
@Suite("Flashcards: from a page, by the assistant")
@MainActor
struct CardWriterTests {
    private let page = AskImage(png: Data([1]), width: 10, height: 10, title: "page 2")

    private func writer(_ steps: [ScriptedProvider.Step], keys: [ProviderID: String] = [.claude: "key"]) -> (CardWriter, ScriptedProvider) {
        let provider = ScriptedProvider { _ in steps }
        return (CardWriter(providers: [.claude: provider], access: AssistantAccess(keys: MemoryKeyStore(keys))), provider)
    }

    private func hands(_ cards: [(String, String)]) -> [ScriptedProvider.Step] {
        ScriptedProvider.calls([ToolCall(id: "1", name: "make", input: .object(["cards": .array(cards.map { .object(["question": .string($0.0), "answer": .string($0.1)]) })]))], after: .zero)
    }

    @Test("It is sent the page and its words and nothing else; what comes back is trimmed, halves are dropped, and no more than twelve are kept")
    func made() async throws {
        let (writer, provider) = writer(hands([(" What? ", "This\n"), ("", "no question"), ("no answer", "  ")] + (0..<20).map { ("q\($0)", "a\($0)") }))
        let cards = try await writer.cards(from: page, reading: "mitosis", by: .claudeHaiku)
        #expect(cards.count == 12 && cards[0].question == "What?" && cards[0].answer == "This" && cards[1].question == "q0")
        let request = try #require(provider.requests.first)
        #expect(provider.requests.count == 1 && request.turns.count == 1 && request.hosted.isEmpty && request.tools.map(\.name) == ["make"])
        guard case .question(let text, let images, let context) = request.turns[0] else { return }
        #expect(text.hasSuffix("mitosis") && images == [page] && context == nil)
    }

    @Test("Nothing to learn is no cards and no failure; a refusal, a lost connection and a script gone wrong say so")
    func none() async throws {
        #expect(try await writer(hands([])).0.cards(from: page, reading: "", by: .claudeOpus).isEmpty)
        #expect(try await writer(ScriptedProvider.words("I can't see a page.", every: .zero)).0.cards(from: page, reading: "", by: .claudeOpus).isEmpty)
        for failure in [AskFailure.offline, .busy, .keyRefused] {
            await #expect(throws: failure) { try await writer([.fail(failure, after: .zero)]).0.cards(from: page, reading: "", by: .claudeOpus) }
        }
        await #expect(throws: AskFailure.noKey) { try await writer([]).0.cards(from: page, reading: "", by: .gptSol) }
        let odd = ToolCall(id: "1", name: "make", input: .object(["cards": .string("twelve")]))
        #expect(CardWriter.cards(in: odd).isEmpty)
    }

    @Test("It is there only while an assistant is connected, and asks the model that can be asked")
    func connected() {
        #expect(writer([], keys: [:]).0.model(preferring: .claudeOpus) == nil)
        #expect(writer([]).0.model(preferring: .claudeSonnet) == .claudeSonnet)
        #expect(writer([]).0.model(preferring: .gptSol)?.provider == .claude)
    }
}
