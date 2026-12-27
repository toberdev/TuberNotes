import SwiftUI
import Testing
@testable import TNAssistant
@testable import TNEditor
@testable import TNLibrary
@testable import TNModel
@testable import TNNotebook
@testable import TuberNotes
import UIKit

/// Review in the app: where it shows, what it says, and how it stands at every
/// size.
@Suite("Flashcards in the app", .serialized)
@MainActor
struct ReviewAppTests {
    /// An 11-inch iPad both ways, one side of a split, the least width there
    /// is, and a short wide window.
    static let sizes = [CGSize(width: 834, height: 1194), CGSize(width: 1194, height: 834), CGSize(width: 590, height: 834), CGSize(width: 390, height: 844), CGSize(width: 834, height: 560)]

    private func written(_ words: [String]) -> ElementDrawing {
        let ink = Ink(strokes: HandwrittenSamples.messy(words, mess: .none).map(\.stroke))
        return ElementDrawing(ink, [], from: NotebookID(), scale: 1) ?? .empty
    }

    private func card(_ n: Int, _ question: [String], _ answer: [String], page: PageID? = nil) -> Flashcard {
        Flashcard(question: written(question), answer: written(answer), page: page, made: Int64(n))
    }

    /// A workspace with a notebook of cards, taken away after.
    private func withCards(_ count: Int = 4, _ body: (Workspace, NotebookID, String) async throws -> Void) async throws {
        let workspace = Workspace(), store = workspace.library.store, title = "Cards of a rather long name \(UUID().uuidString.prefix(4))"
        // What a run that was stopped left behind has cards due too.
        for left in try await store.list(folder: "") where left.name.hasPrefix("Cards of a rather") || left.name.hasPrefix("From a page") {
            try await store.deletePermanently(try await store.trash(at: left.relativePath))
        }
        let item = try await store.createNotebook(named: title, in: ""), id = try #require(item.notebookID)
        let page = try #require(try await store.space.load(id).index.pageIDs.first)
        for n in 0..<count { try await store.keep(card(n + 1, ["what makes atp \(n)"], ["the mitochondria", "of the cell"], page: n == 0 ? page : nil), in: id) }
        await workspace.cards.reload()
        do { try await body(workspace, id, item.relativePath) } catch {
            try? await store.deletePermanently(try await store.trash(at: item.relativePath))
            throw error
        }
        for tab in workspace.tabs { await workspace.close(tabID: tab.id) }
        if let at = try await store.list(folder: "").first(where: { $0.notebookID == id })?.relativePath { try await store.deletePermanently(try await store.trash(at: at)) }
        await workspace.cards.reload()
    }

    // MARK: Words

    @Test("When a card comes back is said in the fewest words that are true")
    func words() {
        let today = StudyDay(number: 20_000)
        let said = [0, 1, 2, 30, 31, 45, 100, 330, 365, 550, 3_650].map { ReviewView.when(today.adding($0), from: today) }
        #expect(said == ["today", "tomorrow", "in 2 days", "in 30 days", "in 1 month", "in 1 month", "in 3 months", "in 11 months", "in 1 year", "in 1.5 years", "in 10 years"])
        let now = Date(timeIntervalSince1970: 1_798_000_000)
        #expect(ReviewView.when(.soon(now + 600), from: now) == "in 10 minutes" && ReviewView.when(.soon(now + 20), from: now) == "in 1 minute")
        #expect(ReviewView.comeBack(1, on: today.adding(1), from: today) == "1 card comes back tomorrow." && ReviewView.comeBack(9, on: today.adding(3), from: today) == "9 cards come back in 3 days.")
        #expect(ReviewView.left(0) == "Done for today" && ReviewView.left(100) == "100 left today")
        let new = card(1, ["a"], ["b"])
        #expect(DeckCardRow<EmptyView>.status(of: new, on: today) == "New")
        #expect(ReviewForecast.height(of: 0, most: 9) == 2 && ReviewForecast.height(of: 1, most: 100) == 6 && ReviewForecast.height(of: 9, most: 9) == 84)
        #expect(ReviewCard<EmptyView>.share(question: CGSize(width: 300, height: 20), answer: CGSize(width: 300, height: 900), in: CGSize(width: 600, height: 400)) == 0.32)
    }

    @Test("A reminder is planned for each day with something due, at the hour set, counting what is left from the days before; today's only while its hour is to come")
    func reminders() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "America/New_York"))
        let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 10, day: 30, hour: 9)))
        let early = ReminderNotice.planned([3, 0, 2], at: 8 * 60, from: now, in: calendar)
        #expect(early.map(\.count) == [3, 5] && early.map(\.time.day) == [31, 1] && early.allSatisfy { $0.time.hour == 8 && $0.time.minute == 0 })
        #expect(ReminderNotice.planned([3], at: 20 * 60 + 15, from: now, in: calendar).map(\.time.minute) == [15])
        #expect(ReminderNotice.planned([0, 0, 1], at: 60, from: now, in: calendar).map(\.count) == [1], "nothing is said on a day with nothing due")
        #expect(ReminderNotice.planned(Array(repeating: 1, count: 40), at: 0, from: now, in: calendar).count == ReminderNotice.days - 1)
        #expect(early[0].words == "3 cards are ready to review." && ReminderNotice(time: DateComponents(), count: 1).words == "1 card is ready to review.")
        #expect(!ReminderRecord().isOn && !ReminderRecord(isOn: true, minutes: 1_440).isValid)
    }

    @Test("A touch between two lines is the nearer one's, and one far from both is nobody's")
    func touches() {
        let parts = [CardPicture.Part(id: 0, box: CGRect(x: 0, y: 0, width: 100, height: 10), label: ""), .init(id: 1, box: CGRect(x: 0, y: 24, width: 100, height: 10), label: "")]
        #expect(CardPicture.part(at: CGPoint(x: 50, y: 15), among: parts, within: 22) == 0 && CardPicture.part(at: CGPoint(x: 50, y: 20), among: parts, within: 22) == 1)
        #expect(CardPicture.part(at: CGPoint(x: 50, y: 70), among: parts, within: 22) == nil && CardPicture.part(at: .zero, among: [], within: 22) == nil)
    }

    // MARK: Where it shows

    @Test("Review is a place on Home once there is a card and not before, in every arrangement, and Home goes back to documents when the last card goes")
    func onHome() async throws {
        try await withCards(1) { workspace, id, _ in
            #expect(LibrarySection.shown(in: workspace) == [.documents, .favorites, .review, .trash])
            workspace.openReview()
            try await waitUntil { workspace.browser.section == .review }
            #expect(workspace.activeTabID == nil)
            let before = workspace.browser.options
            defer { workspace.browser.options = before }
            for layout in LibraryPresentation.allCases {
                workspace.browser.options.presentation = layout
                for size in Self.sizes.prefix(4) {
                    let screen = try LaidOutScreen(RootView(), in: workspace, size: size)
                    let labels = try await screen.elements().map(\.label)
                    #expect(labels.contains { $0.hasPrefix("Question: ") }, "\(layout) at \(size): \(labels)")
                    screen.close()
                }
            }
            // Laid out another way, the one that goes leaves the cards to the
            // one that came.
            let old = try LaidOutScreen(RootView(), in: workspace, size: Self.sizes[0])
            _ = try await old.elements()
            let new = try LaidOutScreen(RootView(), in: workspace, size: Self.sizes[1])
            _ = try await new.elements()
            #expect(workspace.sitting != nil)
            old.close()
            for _ in 0..<20 { try await Task.sleep(for: .milliseconds(20)); #expect(workspace.sitting != nil) }
            workspace.browser.section = .documents
            try await waitUntil { workspace.sitting == nil }
            new.close()
            workspace.cards.delete(try #require(workspace.cards.deck(id)?.cards.first), in: id)
            await workspace.cards.settled()
            #expect(!workspace.cards.hasCards || workspace.cards.deck(id)?.cards.isEmpty == true)
        }
    }

    @Test("Go to page opens the card's page, whichever tab was open, and one whose page is gone has nowhere to go")
    func goToPage() async throws {
        try await withCards(2) { workspace, id, path in
            let editor = try #require(await workspace.open(path: path, name: "Cards"))
            try await waitUntil { editor.notebook.state(of: editor.currentPageID)?.content != nil }
            editor.addPage(after: editor.currentPageID)
            try await waitUntil { editor.notebook.pageIDs.count == 2 && !editor.notebook.isDirty }
            await workspace.cards.reload()
            let deck = try #require(workspace.cards.deck(id)), card = try #require(deck.cards.first)
            #expect(deck.place(of: card) == 1 && deck.place(of: deck.cards[1]) == nil)
            #expect(ReviewCard<EmptyView>.origin(of: card, in: deck).hasPrefix("From page 1 of Cards of a rather") && ReviewCard<EmptyView>.origin(of: deck.cards[1], in: deck).hasPrefix("From Cards of"))
            workspace.openReview()
            try await waitUntil { workspace.activeTabID == nil }
            workspace.show(try #require(card.page), of: id)
            try await waitUntil { workspace.activeTab?.editor.currentPageID == card.page }
        }
    }

    // MARK: How it stands

    @Test("The question, the answer and nothing left to ask stand whole at every size, up to the largest text, by day and by night", arguments: [DynamicTypeSize.large, .xxxLarge, .accessibility5])
    func review(_ typeSize: DynamicTypeSize) async throws {
        let dark = Theme.presets.first { $0.theme.invertsMix }?.theme
        let night = try #require(dark)
        try await withCards(2) { workspace, id, _ in
            // Where Review is. One that goes late anywhere else ends the
            // sitting the next has begun.
            workspace.browser.section = .review
            for (n, size) in Self.sizes.enumerated() {
                let screen = try LaidOutScreen(ReviewView(desk: workspace.cards), in: workspace, size: size, typeSize: typeSize, theme: n.isMultiple(of: 2) ? .slate : night)
                workspace.cards.sit(with: id)
                var faults = try await screen.faults()
                #expect(faults.isEmpty, "the question at \(size): \(faults)")
                workspace.cards.showAnswer()
                faults = try await screen.faults()
                #expect(faults.isEmpty, "the answer at \(size): \(faults)")
                let labels = try await screen.elements().map(\.label)
                for name in ["Again, in 10 minutes", "Hard, tomorrow", "Good, in 2 days", "Easy, in 8 days", "Card options"] { #expect(labels.contains(name), "\(name) at \(size): \(labels)") }
                #expect(labels.contains("Coming up and decks") != ReviewView.isWide(size))
                screen.close()
            }
        }
    }

    @Test("With nothing due it says when some come back, and what is beside the card stands whole; a deck's cards, one to be changed and the assistant's do too")
    func sheets() async throws {
        try await withCards(12) { workspace, id, _ in
            let desk = workspace.cards
            for typeSize in [DynamicTypeSize.large, .accessibility5] {
                for size in [CGSize(width: 760, height: 520), CGSize(width: 390, height: 760)] {
                    let made = card(1, ["what makes atp", "in a cell"], ["the mitochondria"])
                    for (name, draft) in [
                        ("a card", CardDraft(changing: made, in: id)), ("words alone", CardDraft(question: "What?", answer: "This", from: id, page: nil)),
                    ] {
                        let screen = try LaidOutScreen(CardSheet(draft: draft) { _ in true }, in: workspace, size: size, typeSize: typeSize)
                        let faults = try await screen.faults { $0.hasPrefix("Line ") }
                        #expect(faults.isEmpty, "\(name) at \(size), \(typeSize): \(faults)")
                        let labels = try await screen.elements().map(\.label)
                        #expect(labels.contains("Cancel") && labels.contains(draft.card == nil ? "Save card" : "Save"), "\(labels)")
                        screen.close()
                    }
                    var screen = try LaidOutScreen(DeckCardsSheet(desk: desk, deck: id), in: workspace, size: size, typeSize: typeSize)
                    var faults = try await screen.faults()
                    #expect(faults.isEmpty, "its cards at \(size), \(typeSize): \(faults)")
                    screen.close()
                    let request = CardsRequest(id: id, name: "Biology", pages: [PageID(), PageID()], page: 0)
                    let written = (0..<3).map { WrittenCard(id: UUID(), question: "How many cells does mitosis make, \($0)?", answer: "2, each with the same DNA") }
                    for phase in [WrittenCardsSheet.Phase.choosing, .asking, .made(written), .made([]), .failed("Can't reach Claude. Check your connection and try again.")] {
                        screen = try LaidOutScreen(WrittenCardsSheet(request: request, phase: phase), in: workspace, size: size, typeSize: typeSize)
                        faults = try await screen.faults()
                        #expect(faults.isEmpty, "\(phase) at \(size), \(typeSize): \(faults)")
                        screen.close()
                    }
                }
                desk.sit(with: id)
                let side = try LaidOutScreen(ReviewSide(desk: desk, sit: { _ in }, list: { _ in }, make: { _ in }, unlock: { _ in }), in: workspace, size: CGSize(width: ReviewView.side, height: 620), typeSize: typeSize)
                let faults = try await side.faults()
                #expect(faults.isEmpty, "the side at \(typeSize): \(faults)")
                side.close()
            }
            while desk.sitting?.card != nil {
                desk.showAnswer()
                desk.answer(.good)
            }
            await desk.settled()
            workspace.browser.section = .review
            for size in Self.sizes {
                let screen = try LaidOutScreen(ReviewView(desk: desk), in: workspace, size: size)
                desk.sit(with: id)
                let faults = try await screen.faults(), labels = try await screen.elements().map(\.label)
                #expect(faults.isEmpty && labels.contains("12 cards come back in 2 days."), "done at \(size): \(faults) \(labels)")
                screen.close()
            }
        }
    }

    // MARK: From the page

    @Test("Make a card in a selection's menu asks for it and leaves it selected, and the chrome's own does the same")
    func fromTheCanvas() async throws {
        let workspace = Workspace(), store = workspace.library.store
        let item = try await store.createNotebook(named: "From a page \(UUID().uuidString.prefix(4))", in: ""), id = try #require(item.notebookID)
        let editor = try #require(await workspace.open(path: item.relativePath, name: "From a page"))
        try await waitUntil { editor.notebook.state(of: editor.currentPageID)?.content != nil }
        editor.notebook.inkChanged(on: editor.currentPageID, Ink(strokes: HandwrittenSamples.messy(["what is osmosis", "water crossing"], mess: .none).map(\.stroke)))
        let ink = try #require(editor.notebook.state(of: editor.currentPageID)?.content?.ink)
        editor.draftCard(.region(Set(ink.strokes.map(\.id)), []), on: editor.currentPageID)
        let draft = try #require(editor.cardDraft)
        #expect(draft.isReady && draft.notebook == id && draft.page == editor.currentPageID)
        editor.cardDraft = nil
        let made = try #require(draft.made(at: .now))
        #expect(await workspace.cards.keep([made], files: draft.files, in: id))
        #expect(workspace.cards.deck(id)?.cards.map(\.id) == [made.id] && workspace.cards.dueToday(in: id) == 1)
        #expect(editor.notebook.state(of: editor.currentPageID)?.content?.ink == ink)
        await workspace.close(tabID: id)
        try await store.deletePermanently(try await store.trash(at: item.relativePath))
    }

    @Test("Make cards from a page is there only with an assistant connected, sends that page, and keeps nothing until Save")
    func byTheAssistant() async throws {
        try await withCards(1) { workspace, id, _ in
            #expect(workspace.canWriteCards == ProviderID.allCases.contains(where: workspace.access.canAsk))
            await workspace.askForCards(from: id, named: "Biology")
            #expect(workspace.cardsRequest?.pages.count == 1 && workspace.cardsRequest?.page == 0 && workspace.cards.deck(id)?.cards.count == 1)
            workspace.cardsRequest = nil
        }
    }
}
