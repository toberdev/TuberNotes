import SwiftUI
import Testing
import TNAssistant
import TNModel
import UIKit
@testable import TuberNotes

/// The cards' own sums: a deck gone through, a quiz answered, where a
/// timeline's dots and a table's columns fall, and what goes on a page.
@Suite("Ask: the cards")
@MainActor
struct AskCardTests {
    @Test("A deck brings back the ones for again, until there are none")
    func deck() {
        var deck = CardDeck(count: 3)
        var seen: [Int?] = []
        for again in [true, false, true, false, true, false] {
            seen.append(deck.top)
            deck.next(again: again)
        }
        #expect(seen == [0, 1, 2, 0, 2, 2])
        #expect(deck.top == nil && deck.round.count == 1)
        deck.next(again: true)
        #expect(deck.top == nil, "nothing on top to put aside")
        deck.startOver()
        #expect(deck == CardDeck(count: 3))
    }

    @Test("A quiz takes the first choice made and goes on only once there is one")
    func quiz() {
        var run = QuizRun(answers: [1, 0])
        run.next()
        #expect(run.current == 0)
        run.choose(2)
        run.choose(1)
        #expect(run.chosen == [2, nil] && run.score == 0)
        run.next()
        run.choose(0)
        run.next()
        #expect(run.current == nil && run.score == 1 && run.right == [false, true])
        run.startOver()
        #expect(run.current == 0 && run.score == 0)
    }

    @Test("A card keeps its use, and a card that takes its place gets one of its own")
    func uses() throws {
        let uses = AskCardUses()
        let turn = CardSamples.turn(CardSamples.all)
        let cards = turn.parts.compactMap { if case .card(let card) = $0 { card } else { nil } }
        #expect(cards.count == 7)
        let quiz = uses.use(of: cards[3], in: turn)
        quiz.quiz.choose(0)
        #expect(uses.use(of: cards[3], in: turn) === quiz)
        #expect(uses.use(of: cards[2], in: turn) !== quiz)
        // Another chat's first turn, with another card in the same place.
        let other = CardSamples.turn([CardSamples.table])
        guard case .card(let table) = other.parts[1] else { return }
        #expect(uses.use(of: table, in: other).card == table)
    }

    @Test("Crowded dates are moved apart and stay in order, inside the line")
    func timeline() {
        let years = [1789.34, 1789.53, 1792.72, 1793.06, 1794.57, 1799.86]
        for width in [120.0, 280, 400] as [CGFloat] {
            let places = TimelineSpread.places(of: years, across: width, inset: 8, apart: 14)
            #expect(places.first == 8 && abs(places.last! - (width - 8)) < 0.001)
            for (a, b) in zip(places, places.dropFirst()) { #expect(b - a >= 14 - 0.001) }
        }
        // More than there is room for: even, and still inside.
        let many = TimelineSpread.places(of: Array(repeating: 1, count: 19) + [2], across: 100, inset: 8, apart: 14)
        #expect(many.allSatisfy { $0 >= 8 - 0.001 && $0 <= 92.001 })
        #expect(zip(many, many.dropFirst()).allSatisfy { $0 < $1 })
        // All at once: together, in the middle.
        #expect(TimelineSpread.places(of: [1, 1], across: 100, inset: 8, apart: 14) == [43, 57])
    }

    @Test("A table's columns fill the card, wrap before they scroll, and never cut a word")
    func columns() {
        typealias Need = TableColumns.Need
        #expect(TableColumns.widths([Need(whole: 50, least: 50), Need(whole: 100, least: 40)], sharing: 200) == [75, 125])
        let wrapped = TableColumns.widths([Need(whole: 60, least: 60), Need(whole: 300, least: 50)], sharing: 200)
        #expect(wrapped == [60, 140])
        #expect(TableColumns.widths([Need(whole: 80, least: 60), Need(whole: 300, least: 40)], sharing: 200) == [80, 120], "one that nearly fits is let fit")
        let wide = TableColumns.widths([Need(whole: 150, least: 150), Need(whole: 400, least: 150)], sharing: 200)
        #expect(wide == [150, TableColumns.widest])
    }

    @Test("A graph's grid is on round numbers, and its numbers say no more than they mean")
    func ticks() {
        #expect(GraphTicks(over: 0...8, about: 6).values == [0, 2, 4, 6, 8])
        #expect(GraphTicks(over: -1...1, about: 5).values.map { GraphTicks(over: -1...1, about: 5).words($0) } == ["-1.0", "-0.5", "0", "0.5", "1.0"])
        let step = GraphStep(across: 2.5)
        #expect(step.words(step.snap(1.234)) == "1.2" && step.words(2) == "2.0")
        #expect(GraphStep(across: 100).words(40) == "40")
        #expect(GraphTicks(over: 0...8, about: 6).reading(1.5) == "1.5")
    }

    @Test("A card is printed for the page at three pixels a point, on white by day")
    func prints() throws {
        for call in [CardSamples.check, CardSamples.graph, CardSamples.table, CardSamples.timeline, CardSamples.plan] {
            let use = AskCardUse(card: try AskCard.make(from: call).get())
            let print = try #require(CardPrint.picture(of: use, sources: CardSources(byNumber: CardSamples.turn([]).sources)))
            #expect(print.size.width == Int(CardPrint.width) * 3, "\(call.name)")
            #expect(print.size.height > 300, "\(call.name)")
            #expect(UIImage(data: print.png) != nil)
            if let folder = ProcessInfo.processInfo.environment["TN_CARD_PRINTS"] {
                try print.png.write(to: URL(fileURLWithPath: folder).appending(path: "print-\(call.name).png"))
            }
        }
    }
}
