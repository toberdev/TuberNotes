import SwiftUI
import Testing
import TNModel
@testable import TNAssistant
@testable import TuberNotes

/// What the Ask pane draws round an answer: its steps in a line, the pages
/// it names, how full the conversation is, and the light round the composer.
@Suite("Ask: steps, citations and context")
@MainActor
struct AskChromeTests {
    private let calculus = NotebookID(), lecture = NotebookID()

    private func source(_ number: Int, _ notebook: NotebookID, _ name: String, _ page: PageID = PageID(), _ pageNumber: Int = 1) -> AskSource {
        AskSource(number: number, notebook: notebook, name: name, page: page, pageNumber: pageNumber)
    }

    private func turn(_ steps: [AskStep], seconds: Double? = 12) -> AskTurn {
        var turn = AskTurn(id: 1, question: "Why?", attachments: [], modelName: "Opus 5.6", provider: .claude, state: .ended(.finished))
        turn.steps = steps
        turn.seconds = seconds
        return turn
    }

    private func step(_ kind: AskStep.Kind, _ did: String = "Did it", _ sources: [AskSource] = [], state: AskStep.State = .done) -> AskStep {
        AskStep(id: UUID().uuidString, kind: kind, doing: "Doing it", did: did, state: state, sources: sources)
    }

    @Test("A turn's steps fold into what it read, counting each page once")
    func summaryOfReading() {
        let twice = PageID()
        let reading = [
            step(.search, "Searched", [source(1, calculus, "Calculus")]),
            step(.read, "Read", [source(2, calculus, "Calculus", twice, 739), source(3, lecture, "Lecture 8", PageID(), 3)]),
            step(.look, "Looked", [source(4, calculus, "Calculus", twice, 739)]),
        ]
        #expect(AskSummary.words(for: turn(reading)) == "Read 2 pages in 2 notebooks, 12 s")
        #expect(AskSummary.words(for: turn([step(.read, "Read", [source(1, calculus, "Calculus", twice, 739)])])) == "Read Calculus, p. 739, 12 s")
        let two = [step(.read, "Read", [source(1, calculus, "Calculus"), source(2, calculus, "Calculus")])]
        #expect(AskSummary.words(for: turn(two, seconds: nil)) == "Read 2 pages in Calculus")
    }

    @Test("A turn that read nothing says what it did, and one with no steps says nothing")
    func summaryOfTheRest() {
        #expect(AskSummary.words(for: turn([])) == nil)
        #expect(AskSummary.words(for: turn([step(.thought)], seconds: 6)) == "Thought for 6 s")
        #expect(AskSummary.words(for: turn([step(.thought), step(.search)], seconds: 0.2)) == "Searched your notes, 1 s")
        #expect(AskSummary.words(for: turn([step(.write, "Added text to page 1")], seconds: 72)) == "Added text to page 1, 1 min 12 s")
        #expect(AskSummary.words(for: turn([step(.note), step(.note)])) == "Wrote 2 notes, 12 s")
        #expect(AskSummary.words(for: turn([step(.write, state: .failed("no"))])) == "1 step, 12 s")
    }

    @Test("A citation is its page's name; a number that names nothing goes, and other brackets stay")
    func citations() {
        let sources = [3: source(3, calculus, "Calculus", PageID(), 739)]
        #expect(AskCitations.plain("It stays under 2 [3].", sources: sources) == "It stays under 2 (Calculus, p. 739).")
        #expect(AskCitations.plain("Your line is right [9]. Go on.", sources: sources) == "Your line is right. Go on.")
        #expect(AskCitations.plain("On [0, 1] and [a], and [", sources: sources) == "On [0, 1] and [a], and [")
        #expect(AskCitations.number(of: AskCitations.url(of: 3)) == 3)
        #expect(AskCitations.number(of: URL(string: "https://example.com/3")!) == nil)
    }

    @Test("A citation still arriving is held back until it closes")
    func arrivingCitations() {
        let words = Array("under 2 [3")
        #expect(AskCitations.parts(of: words, sources: [:], isArriving: true) == [.words(0 ..< 7)])
        #expect(AskCitations.parts(of: words, sources: [:], isArriving: false) == [.words(0 ..< 10)])
    }

    @Test("A chip cuts a long name after a word, and never the page")
    func chips() {
        #expect(source(1, calculus, "Calculus", PageID(), 739).chip == "Calculus, p. 739")
        #expect(source(1, calculus, "Calculus: Early Transcendentals", PageID(), 739).chip == "Calculus: Early…, p. 739")
    }

    @Test("The context bar gives each kind its share, the most first, and never nothing for what is there")
    func contextBar() {
        let use = ContextUse(window: 1_000_000, parts: [.messages: 100, .instructions: 2_000, .pages: 50_000])
        #expect(use.largest.map(\.kind) == [.pages, .instructions, .messages])
        #expect(AskContextPanel.widths(of: use, across: 300) == [15, 2, 2])
        #expect(AskContextPanel.used(ContextUse(window: 1_000_000, parts: [.pages: 41_300])) == "4% used")
        #expect(AskContextPanel.used(ContextUse(window: 1_000_000, parts: [.pages: 900])) == "<1% used")
        #expect(AskContextPanel.used(ContextUse(window: 1_000, parts: [.pages: 2_000])) == "100% used")
    }

    @Test("The context panel says what is left before the chat compacts, or before it is full")
    func roomLeft() {
        let use = ContextUse(window: 1_000_000, parts: [.pages: 41_300])
        #expect(AskContextPanel.left(use, limit: 800_000, window: 1_000_000) == "758.7K until auto-compact")
        #expect(AskContextPanel.left(use, limit: 40_000, window: 1_000_000) == "0 until auto-compact")
        #expect(AskContextPanel.left(use, limit: nil, window: 1_000_000) == "958.7K left")
    }

    @Test("A web page is a chip by its site, and copied by its address")
    func webLinks() throws {
        let link = AskLink(number: 1_001, title: "Moon", url: try #require(URL(string: "https://www.nasa.gov/moon")))
        #expect(AskCitations.parts(of: Array("Far [1001]."), sources: [:], links: [1_001: link], isArriving: false)
            == [.words(0 ..< 3), .link(link, at: 4), .words(10 ..< 11)])
        #expect(AskCitations.plain("Far [1001].", sources: [:], links: [1_001: link]) == "Far (https://www.nasa.gov/moon).")
    }

    @Test("Counts are short, and a small share is never said to be none")
    func counts() {
        #expect(AskCount.tokens(840) == "840")
        #expect(AskCount.tokens(4_120) == "4.1K")
        #expect(AskCount.tokens(735_000) == "735K")
        #expect(AskCount.tokens(41_300) == "41.3K")
        #expect(AskCount.tokens(999_970) == "1M")
        #expect(AskCount.percent(0, of: 100) == "0%")
        #expect(AskCount.percent(5, of: 1_000_000) == "<0.1%")
        #expect(AskCount.percent(6_000, of: 1_000_000) == "0.6%")
    }

    @Test("The light goes once round the composer's edge, and its colors stay in order along it")
    func beam() {
        let edge = CGRect(x: 0, y: 0, width: 324, height: 130)
        for turn in stride(from: 0.0, to: 1, by: 0.05) {
            let point = AskBeam.point(turn, round: edge, radius: 22)
            #expect(edge.insetBy(dx: -0.01, dy: -0.01).contains(point))
            let onSide = min(point.x, edge.maxX - point.x, point.y, edge.maxY - point.y)
            // No further in than a corner's curve goes.
            #expect(onSide < 22 * (1 - 0.7))
            let light = AskBeam.light(front: turn, round: edge, radius: 22, inks: Theme.slate.lights)
            let places = light.gradient.stops.map(\.location)
            #expect(places == places.sorted() && places.last! < 1)
        }
        #expect(AskBeam.point(0, round: edge, radius: 22) == CGPoint(x: 22, y: 0))
        // Green, blue, violet, red, orange: no step across the wheel.
        #expect(Theme.slate.lights == [3, 1, 5, 2, 4].map { Theme.slate.palette[$0] })
    }

    @Test("Choosing a model keeps the effort only as far as the model goes")
    func effortFollowsTheModel() {
        #expect(AskModel.gptSol.effort(upTo: .max) == .high)
        #expect(AskContextRing.drawn(0) == 0)
        #expect(AskContextRing.drawn(0.001) == 0.03)
    }
}
