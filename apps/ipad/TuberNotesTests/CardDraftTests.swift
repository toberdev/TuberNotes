import CoreGraphics
import Foundation
import Testing
@testable import TNEditor
@testable import TNLibrary
@testable import TNModel
@testable import TNNotebook
@testable import TuberNotes

/// What a selection, or a strip of tape, comes apart into on its way to being
/// a card.
@Suite("Flashcards: from what is selected")
@MainActor
struct CardDraftTests {
    private typealias Samples = HandwrittenSamples

    private struct Page {
        var pieces: [HandwrittenSamples.Piece]
        var ink: Ink { Ink(strokes: pieces.map(\.stroke)) }
        func line(_ n: Int) -> Set<StrokeID> { Set(pieces.filter { $0.line == n }.map(\.stroke.id)) }
        func words(_ n: Int, _ words: PartialRangeFrom<Int>) -> Set<StrokeID> {
            Set(pieces.filter { $0.line == n && words.contains($0.word ?? -1) }.map(\.stroke.id))
        }
        func box(_ strokes: Set<StrokeID>) -> CGRect { pieces.filter { strokes.contains($0.stroke.id) }.reduce(CGRect.null) { $0.union($1.stroke.bounds) } }
    }

    private static func page(_ lines: [String], mess: HandwrittenSamples.Mess = .none, seed: UInt64 = 1, gap: Double = 3.4) -> Page {
        Page(pieces: Samples.messy(lines, mess: mess, seed: seed, gap: gap))
    }

    private static func strip(over box: CGRect, raised: Int64 = 9_000_000_000_000) -> Layer {
        Layer(
            id: LayerID(), transform: .unitSquare(to: PageRect(x: box.minX, y: box.minY, width: box.width, height: box.height)),
            payload: .tape(TapeLayer(color: TapeLayer.papers[0].color)), raised: raised
        )
    }

    private static func draft(_ ink: Ink, _ layers: [Layer] = []) throws -> CardDraft {
        try #require(CardDraft(ElementDrawing(ink: ink, layers: layers), from: NotebookID(), page: PageID()))
    }

    private static func strokes(_ draft: CardDraft, _ side: CardDraft.Side) -> Set<StrokeID> { Set(draft.written(on: side).ink.strokes.map(\.id)) }

    @Test("A card made of a task has its words and not its circle or its check")
    func noTask() throws {
        let page = Self.page(["what is osmosis", "water crossing a membrane"])
        var ink = try #require(page.ink.makingTasks([Array(page.line(0))], on: .letter, [])).ink
        ink = ink.ticking(try #require(ink.tasks.first).id, true)
        #expect(ink.strokes.count == page.ink.strokes.count + 2)
        let draft = try Self.draft(ink), card = try #require(draft.made(at: Date(timeIntervalSince1970: 5)))
        #expect(Self.strokes(draft, .question) == page.line(0) && Self.strokes(draft, .answer) == page.line(1))
        #expect(!(card.question.ink.strokes + card.answer.ink.strokes).contains { $0.task != nil })
    }

    @Test("The first line asks and the rest answers, however unevenly it is written, and a card of it is the two at their own corners", arguments: 1...6)
    func lines(_ seed: Int) throws {
        let page = Self.page(["what is osmosis", "water crossing a", "membrane"], mess: seed == 1 ? .none : .usual, seed: UInt64(seed))
        var draft = try Self.draft(page.ink)
        #expect(Self.strokes(draft, .question) == page.line(0) && Self.strokes(draft, .answer) == page.line(1).union(page.line(2)))
        #expect(draft.isReady && !draft.isTaped)
        let card = try #require(draft.made(at: Date(timeIntervalSince1970: 5)))
        #expect(card.made == 5_000 && card.page == draft.page && !card.isTaped && card.fault == nil)
        for side in [card.question, card.answer] { #expect(abs(side.box.minX) < 0.5 && abs(side.box.minY) < 0.5) }
        #expect(abs(card.question.box.width - page.box(page.line(0)).width) < 1 && card.question.ink.strokes.count == page.line(0).count)
        // Turned round, and one line put across.
        draft.swap()
        #expect(Self.strokes(draft, .answer) == page.line(0))
        draft.swap()
        let second = try #require(draft.pieces.first { !$0.strokes.isDisjoint(with: page.line(1)) })
        draft.put(second.id, on: .question)
        #expect(Self.strokes(draft, .question) == page.line(0).union(page.line(1)) && Self.strokes(draft, .answer) == page.line(2))
        for piece in draft.pieces { draft.put(piece.id, on: .question) }
        #expect(!draft.isReady && draft.made(at: .now) == nil)
        draft.answerWords = "  \n"
        #expect(!draft.isReady)
        draft.answerWords = " water moving "
        #expect(draft.made(at: .now)?.answer.words == "water moving")
    }

    @Test("Of one line, what comes before its widest gap asks; one word alone asks and waits for an answer")
    func oneLine() throws {
        var page = Self.page(["mitosis"])
        let right = Self.page(["two cells"]).pieces.map { piece in
            var moved = piece
            moved.stroke = (piece.stroke.transformed(by: CGAffineTransform(translationX: 260, y: 0)) ?? piece.stroke).renewed(at: 1_790_100_000_000)
            moved.line = 1
            return moved
        }
        let alone = try Self.draft(page.ink)
        #expect(alone.has(.question) && !alone.has(.answer) && !alone.isReady)
        page.pieces += right
        let draft = try Self.draft(page.ink)
        #expect(Self.strokes(draft, .question) == page.line(0) && Self.strokes(draft, .answer) == page.line(1))
    }

    @Test("What tape hides is the answer and what is beside it asks; a strip alone takes its own line, and one over a whole line the line above")
    func tape() throws {
        let page = Self.page(["the cell divides in mitosis", "", "what makes atp", "the mitochondria do", "", "far below this"])
        let hidden = page.words(0, 4...), strip = Self.strip(over: page.box(hidden).insetBy(dx: -4, dy: -4))
        for ink in [page.ink, CardDraft.round([strip], page.ink, [strip]).ink] {
            let draft = try Self.draft(ink, [strip])
            #expect(Self.strokes(draft, .answer) == hidden && draft.isTaped)
            #expect(Self.strokes(draft, .question).isSuperset(of: page.line(0).subtracting(hidden)))
        }
        #expect(Set(CardDraft.round([strip], page.ink, [strip]).ink.strokes.map(\.id)) == page.line(0), "and nothing of the lines under it")

        let whole = Self.strip(over: page.box(page.line(3)).insetBy(dx: -4, dy: -4)), round = CardDraft.round([whole], page.ink, [strip, whole])
        #expect(Set(round.ink.strokes.map(\.id)) == page.line(3).union(page.line(2)) && round.layers.map(\.id) == [whole.id])
        var draft = try Self.draft(round.ink, round.layers)
        #expect(Self.strokes(draft, .answer) == page.line(3) && Self.strokes(draft, .question) == page.line(2))
        // Swap has nothing to turn round, and the strip stays the question's.
        draft.swap()
        draft.put(try #require(draft.pieces.first { $0.isTape }).id, on: .answer)
        #expect(draft.isTaped && draft.isReady)
        let card = try #require(draft.made(at: .now)), own = page.box(page.line(2).union(page.line(3))).union(ElementDrawing.box(round: Ink(), [whole]))
        #expect(card.isTaped && card.fault == nil && card.question.layers.count == 1 && card.lifted.ink.strokes.count == round.ink.strokes.count)
        // The answer lies where it lay: under the tape.
        let tape = ElementDrawing.box(round: Ink(), card.question.layers), said = card.answer.ink.bounds
        #expect(tape.insetBy(dx: -1, dy: -1).contains(said) && abs(card.lifted.box.width - own.width) < 1.5)
    }

    @Test("A shape and its arrows are one piece, a sticky note goes with what is on it, and a drawing beside a line is not the line")
    func things() throws {
        func box(_ x: Double) -> Layer {
            Layer(id: LayerID(), transform: .unitSquare(to: PageRect(x: x, y: 300, width: 100, height: 60)),
                  payload: .shape(ShapeLayer(width: 100, height: 60, form: .rounded, fill: nil, border: ShapeLayer.lines[0].color)), raised: 5_000)
        }
        let a = box(60), b = box(300)
        let arrow = Layer(id: LayerID(), transform: .identity, payload: .arrow(ArrowLayer(from: ArrowEnd(on: .right, of: a)!, to: ArrowEnd(on: .left, of: b)!, ArrowLook())), raised: 5_001)
        let note = Layer(id: LayerID(), transform: .unitSquare(to: PageRect(x: 60, y: 420, width: 168, height: 156)), payload: .sticky(.new(StickyNote.colors[0])), raised: 5_002)
        let on = try #require(InkStroke.drawn(testPen, through: [CGPoint(x: 80, y: 470), CGPoint(x: 160, y: 470)]).held(by: note))
        let page = Self.page(["krebs cycle"])
        let draft = try Self.draft(Ink(strokes: page.ink.strokes + [on]), [a, b, arrow, note])
        #expect(draft.pieces.count == 3 && draft.pieces[1].layers == [a.id, b.id, arrow.id] && draft.pieces[2].layers == [note.id] && draft.pieces[2].strokes == [on.id])
        let card = try #require(draft.made(at: .now))
        #expect(card.answer.layers.count == 4 && card.answer.ink.strokes.first?.hold?.layer == note.id && card.answer.layers.first { $0.arrow != nil }?.arrow?.held.count == 2)
        #expect(CardDraft(.empty, from: NotebookID(), page: nil) == nil)
    }

    @Test("Opened to be changed, a card is as it was made, and saved unchanged it is the same card with its answers")
    func changing() throws {
        let page = Self.page(["what is osmosis", "water crossing a", "membrane"]), strip = Self.strip(over: page.box(page.line(1)).insetBy(dx: -4, dy: -4))
        for (ink, layers) in [(page.ink, [Layer]()), (page.ink, [strip])] {
            var card = try #require(try Self.draft(ink, layers).made(at: .now))
            card.reviews = [CardReview(.good, at: .now)]
            card.isPaused = true
            let id = NotebookID(), opened = CardDraft(changing: card, in: id)
            #expect(opened.notebook == id && opened.isTaped == card.isTaped && opened.isReady)
            let same = try #require(opened.made(at: .distantFuture))
            #expect(same.id == card.id && same.made == card.made && same.reviews == card.reviews && same.isPaused && same.isTaped == card.isTaped)
            #expect(Set(same.question.ink.strokes.map(\.id)) == Set(card.question.ink.strokes.map(\.id)) && Set(same.answer.ink.strokes.map(\.id)) == Set(card.answer.ink.strokes.map(\.id)))
            #expect(abs(same.question.box.height - card.question.box.height) < 1 && abs(same.answer.box.width - card.answer.box.width) < 1)
            #expect(abs(same.answer.box.minY - card.answer.box.minY) < 1, "what tape hides stays beneath it")
        }
        let words = try #require(CardDraft(question: "What?", answer: "This", from: NotebookID(), page: nil).made(at: .now))
        #expect(words.words.question == "What?" && words.words.answer == "This" && CardDraft(changing: words, in: NotebookID()).pieces.count == 2)
    }

    @Test("Any part of a page, moved about at random, makes a card with all that was kept on it and nothing twice, or none at all")
    func abuse() throws {
        var dice = HandwrittenSamples.Dice(77)
        for round in 0..<60 {
            let page = Self.page(["photosynthesis needs light", "water and co2", "it makes sugar", "", "and oxygen"], mess: .bad, seed: UInt64(round + 1))
            let ink = Ink(strokes: page.ink.strokes.filter { _ in Int.random(in: 0..<4, using: &dice) > 0 })
            let strips = (0..<Int.random(in: 0...2, using: &dice)).map { _ in
                Self.strip(over: CGRect(x: .random(in: 40...300, using: &dice), y: .random(in: 60...300, using: &dice), width: .random(in: 10...200, using: &dice), height: .random(in: 8...50, using: &dice)))
            }
            let near = CardDraft.round(strips, page.ink, strips)
            #expect(Set(near.ink.strokes.map(\.id)).isSubset(of: page.ink.strokes.map(\.id)) && Set(near.layers.map(\.id)) == Set(strips.map(\.id)))
            guard var draft = CardDraft(ElementDrawing(ink: ink, layers: strips), from: NotebookID(), page: nil) else { continue }
            #expect(draft.pieces.map(\.id) == Array(draft.pieces.indices))
            #expect(draft.pieces.reduce(0) { $0 + $1.strokes.count } == ink.strokes.count, "each stroke is in one piece")
            for _ in 0..<12 {
                switch Int.random(in: 0..<4, using: &dice) {
                case 0: draft.swap()
                case 1: draft.questionWords = Bool.random(using: &dice) ? "asked" : ""
                case 2: draft.answerWords = Bool.random(using: &dice) ? "said" : " "
                default: draft.put(Int.random(in: 0..<draft.pieces.count + 2, using: &dice), on: [.question, .answer, nil].randomElement(using: &dice)!)
                }
                guard let card = draft.made(at: .now) else {
                    #expect(!draft.isReady)
                    continue
                }
                let ids = card.question.ink.strokes.map(\.id) + card.answer.ink.strokes.map(\.id)
                #expect(card.fault == nil && Set(ids).count == ids.count && ids.count == draft.pieces.filter { $0.side != nil }.reduce(0) { $0 + $1.strokes.count })
            }
        }
    }
}
