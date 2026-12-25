import CoreGraphics
import Foundation
import Testing
@testable import TNCanvas
@testable import TNModel
@testable import TNRender
@testable import TuberNotes

/// The lines and words of made-up handwriting, found, and where straightening
/// puts them. Every stroke is drawn by `HandwrittenSamples`, which knows the
/// line and the word it wrote it in.
@Suite("Straightening writing")
struct StraighteningTests {
    private typealias H = HandwrittenSamples

    private static let page = PageGeometry.letter.rect
    private static let paragraph = [
        "The heart pumps blood to the lungs", "through the pulmonary artery and it", "comes back by the veins", "",
        "Valves keep it from going backwards", "when the pressure drops",
    ]
    private static let list = ["1. Buy milk and eggs", "2. Call the bank", "  - ask about the loan", "  - and the fee", "3. ok", "4. Send the form"]

    private static func marks(_ pieces: [H.Piece]) -> [WritingMark] { pieces.map { WritingMark($0.stroke) } }

    private static func straightened(_ pieces: [H.Piece], rules: (first: Double, spacing: Double)? = nil, _ settings: StraightenSettings = StraightenSettings()) throws
        -> (found: Straightening, places: [(piece: H.Piece, move: CGAffineTransform)])
    {
        let found = try #require(Straightening(marks(pieces), rules: rules, bounds: page))
        let moves = found.moves(settings)
        #expect(moves.count == found.groups.count)
        return (found, zip(found.groups, moves).flatMap { group, move in group.map { (pieces[$0], move.transform) } })
    }

    /// The foot of every word after `move`, by the line it was written in: its
    /// middle's height and its lean in degrees.
    private static func feet(_ places: [(piece: H.Piece, move: CGAffineTransform)]) -> [Int: [(y: Double, lean: Double, left: Double)]] {
        var words: [[Int]: [(y: Double, lean: Double, left: Double)]] = [:]
        for (piece, move) in places {
            guard let line = piece.line, let word = piece.word, let foot = piece.foot else { continue }
            let a = foot.0.applying(move), b = foot.1.applying(move)
            words[[line, word], default: []].append(((a.y + b.y) / 2, atan2(b.y - a.y, b.x - a.x) * 180 / .pi, a.x))
        }
        // Where most of its strokes went.
        return Dictionary(grouping: words, by: { $0.key[0] }).mapValues { lines in
            lines.map { $0.value.sorted { $0.y < $1.y }[$0.value.count / 2] }.sorted { $0.left < $1.left }
        }
    }

    @Test("In five hands and two amounts of mess, a stroke in two hundred at most is put in another line, and the words come out level on their line")
    func lines() throws {
        for hand in H.Hand.all {
            for (mess, wrongShare, leanLeft) in [(H.Mess.usual, 0.004, 1.0), (.bad, 0.005, 1.4)] {
                var strokes = 0, wrong = 0, miscounted = 0
                var before = 0.0, after = 0.0, words = 0.0, off = 0.0
                for seed in UInt64(100)..<112 {
                    let pieces = H.messy(seed.isMultiple(of: 2) ? Self.paragraph : Self.list, by: hand, mess: mess, seed: seed, gap: 3.2)
                    let found = try #require(HandwrittenLines(Self.marks(pieces)), "\(hand.name), seed \(seed)")
                    if found.lines.count != Set(pieces.compactMap(\.line)).count { miscounted += 1 }
                    var lineOf: [Int: Int] = [:]
                    for (n, line) in found.lines.enumerated() { for word in line.words { for mark in word.marks { lineOf[mark] = n } } }
                    for (_, line) in Dictionary(grouping: pieces.indices, by: { pieces[$0].line }) {
                        let places = Dictionary(grouping: line, by: { lineOf[$0] })
                        wrong += line.count - (places.filter { $0.key != nil }.map(\.value.count).max() ?? 0)
                    }
                    strokes += pieces.count
                    let done = try Self.straightened(pieces, StraightenSettings(even: 1))
                    for (was, now) in [(true, Self.feet(done.places.map { ($0.piece, .identity) })), (false, Self.feet(done.places))] {
                        for line in now.values {
                            let level = line.map(\.y).reduce(0, +) / Double(line.count)
                            for word in line {
                                if was { before += abs(word.lean) } else {
                                    after += abs(word.lean)
                                    off += abs(word.y - level) / found.unit
                                    words += 1
                                }
                            }
                        }
                    }
                }
                #expect(Double(wrong) <= wrongShare * Double(strokes), "\(hand.name): \(wrong) of \(strokes)")
                #expect(miscounted == 0, "\(hand.name)")
                #expect(after / words < leanLeft && after < before / 2, "\(hand.name): a word leans \(after / words)°, and did \(before / words)°")
                #expect(off / words < 0.1, "\(hand.name): \(off / words) of an x off its line")
            }
        }
    }

    @Test("What is no writing on a line gives none: a drawing, one long line, writing up the side of the page, nothing")
    func nothingToStraighten() {
        let ring = H.drawing((0...24).map { let a = Double($0) / 24 * 2 * .pi; return CGPoint(x: 200 + 90 * cos(a), y: 200 + 60 * sin(a)) })
        let drawing = [ring, H.drawing([CGPoint(x: 100, y: 300), CGPoint(x: 300, y: 320)]), H.drawing([CGPoint(x: 300, y: 100), CGPoint(x: 320, y: 300), CGPoint(x: 220, y: 280)])]
        let up = CGAffineTransform(translationX: 200, y: 500).rotated(by: -.pi / 2).translatedBy(x: -100, y: -100)
        let sideways = H.messy(["This runs up the page", "beside the drawing"], mess: .none, seed: 6).map { H.Piece(stroke: $0.stroke.transformed(by: up)!) }
        for pieces in [drawing, sideways, [], [drawing[1]]] {
            #expect(Straightening(Self.marks(pieces), rules: nil, bounds: Self.page) == nil)
        }
    }

    @Test("Two columns stay two, each evened out by itself, and a drawing with its labels is left where it is")
    func columnsAndDrawings() throws {
        let left = H.messy(["The left side", "has short lines", "of its own that", "end early"], seed: 2, at: CGPoint(x: 40, y: 100))
        let right = H.messy(["The right side", "is another one", "and goes along", "beside it", "one more down"], seed: 9, at: CGPoint(x: 300, y: 112), firstLine: 10)
        let columns = try Self.straightened(left + right)
        #expect(columns.found.lineCount == 9 && columns.found.alone.isEmpty)
        for (piece, move) in columns.places {
            let was = piece.stroke.bounds, now = was.applying(move)
            #expect((was.midX < 260) == (now.midX < 260), "no word changes columns")
            #expect(Self.page.contains(now))
        }

        let ring = H.drawing((0...24).map { let a = Double($0) / 24 * 2 * .pi; return CGPoint(x: 230 + 100 * cos(a), y: 230 + 70 * sin(a)) })
        let arrow = H.drawing([CGPoint(x: 390, y: 195), CGPoint(x: 330, y: 205), CGPoint(x: 270, y: 222)])
        let label = H.messy(["nuc"], by: H.Hand(name: "small", size: 7), mess: .none, seed: 4, at: CGPoint(x: 210, y: 235))
        let words = H.messy(["The cell has a wall"], seed: 4) + H.messy(["and a nucleus inside it"], seed: 5, at: CGPoint(x: 60, y: 360), firstLine: 1)
        let pieces = words + [ring, arrow] + label
        let found = try #require(Straightening(Self.marks(pieces), rules: nil, bounds: Self.page))
        #expect(found.lineCount == 2)
        #expect(Set(found.alone) == Set(words.count..<pieces.count))
    }

    @Test("On ruled paper every line stands on a rule, a blank line stays blank, and the spacing goes by whole rules")
    func onRules() throws {
        let rules = (first: 72.0, spacing: 24.0)
        var kept = 0
        for seed in UInt64(11)..<31 {
            let pieces = H.messy(Self.paragraph, seed: seed, at: CGPoint(x: 60, y: 125), gap: 24 / 9)
            /// How many rules down each line's words stand, on the whole.
            func rows(_ settings: StraightenSettings) throws -> [Double] {
                Self.feet(try Self.straightened(pieces, rules: rules, settings).places).sorted { $0.key < $1.key }.map { _, words in
                    words.map { ($0.y - rules.first) / rules.spacing }.reduce(0, +) / Double(words.count)
                }
            }
            func steps(_ rows: [Double]) -> [Int] { zip(rows, rows.dropFirst()).map { Int(($1 - $0).rounded()) } }
            let once = try rows(StraightenSettings()), twice = try rows(StraightenSettings(spacing: 2))
            for row in once + twice { #expect(abs(row - row.rounded()) < 0.2, "seed \(seed): \(row) rules down") }
            #expect(steps(twice) == steps(once).map { 2 * $0 }, "seed \(seed)")
            if steps(once) == [1, 1, 2, 1] { kept += 1 }
        }
        // Lines up to half their distance off their place now and then close a
        // blank one up.
        #expect(kept >= 16, "\(kept) of 20")
        #expect(try Self.straightened(H.messy(Self.paragraph, seed: 11, at: CGPoint(x: 60, y: 125), gap: 24 / 9), rules: rules).found.spacingStep == 1)
    }

    @Test("A line left blank stays a whole one with the sliders where they start, and none is made where there was none")
    func blankLines() throws {
        /// How far apart the lines are once they are straight, in the least of it.
        func gaps(_ text: [String], by hand: H.Hand, mess: H.Mess, seed: UInt64) throws -> [Double] {
            let feet = Self.feet(try Self.straightened(H.messy(text, by: hand, mess: mess, seed: seed, at: CGPoint(x: 80, y: 130))).places)
                .sorted { $0.key < $1.key }.map { _, words in words.map(\.y).reduce(0, +) / Double(words.count) }
            let gaps = zip(feet, feet.dropFirst()).map { $1 - $0 }
            return gaps.map { $0 / gaps.min()! }
        }
        let notes = ["mitosis makes 2 cells", "each has the same dna", "prophase then metaphase", "then anaphase and telophase", "", "meiosis makes 4", "with half the dna"]
        let one = try gaps(notes, by: .everyday, mess: .bad, seed: 5)
        #expect(zip(one, [1.0, 1, 1, 2, 1]).allSatisfy { abs($0 - $1) < 0.15 }, "\(one)")
        for (mess, most, fewest) in [(H.Mess.none, 0.0, 1.0), (.usual, 0.005, 0.95), (.bad, 0.03, 0.85)] {
            var kept = 0, made = 0, pages = 0, others = 0
            for hand in H.Hand.all {
                for seed in UInt64(200)..<220 {
                    let gaps = try gaps(notes, by: hand, mess: mess, seed: seed)
                    guard gaps.count == 5 else { continue }
                    pages += 1
                    if gaps[3] > 1.6 { kept += 1 }
                    made += gaps.enumerated().count { $0.offset != 3 && $0.element > 1.6 }
                    others += 4
                }
            }
            print("TN_MEASURE blank lines: \(kept) of \(pages) kept, \(made) of \(others) made")
            #expect(pages >= 95 && Double(kept) >= fewest * Double(pages) && Double(made) <= most * Double(others), "\(kept) of \(pages) kept, \(made) of \(others) made")
        }
    }

    @Test("A list keeps its indents and starts on two straight edges, a heading its size and a small note too")
    func shapeOfAPage() throws {
        let done = try Self.straightened(H.messy(Self.list, seed: 7))
        let starts = Self.feet(done.places).mapValues { $0[0].left }
        let out = [0, 1, 4, 5].compactMap { starts[$0] }, set = [2, 3].compactMap { starts[$0] }
        #expect((out.max()! - out.min()!) < 3 && set.min()! - out.max()! > 20, "\(starts)")

        let heading = H.messy(["Photosynthesis"], by: H.Hand(name: "big", size: 17), seed: 3, at: CGPoint(x: 60, y: 80))
        let note = H.messy(["see page 41 of the book"], by: H.Hand(name: "small", size: 4.5), seed: 5, at: CGPoint(x: 60, y: 260), firstLine: 5)
        let body = H.messy(["Plants make sugar from light", "and water and carbon dioxide", "in the leaves"], seed: 4, at: CGPoint(x: 60, y: 130), firstLine: 1)
        let mixed = try Self.straightened(heading + body + note, StraightenSettings(even: 0.65))
        for (piece, move) in mixed.places where piece.line == 0 || piece.line == 5 {
            #expect(abs(InkStroke.scale(of: move) - 1) < 0.12, "line \(piece.line ?? -1)")
        }
    }

    @Test("With every slider at what was written nothing moves, and between there and straight a word goes one way")
    func sliders() throws {
        let pieces = H.messy(Self.paragraph, mess: .bad, seed: 5)
        for (piece, move) in try Self.straightened(pieces, StraightenSettings(straight: 0, even: 0)).places {
            let at = piece.stroke.pagePoints[0], now = at.applying(move)
            #expect(hypot(at.x - now.x, at.y - now.y) < 0.01)
        }
        let found = try #require(Straightening(Self.marks(pieces), rules: nil, bounds: Self.page))
        let steps = stride(from: 0.0, through: 1, by: 0.1).map { found.moves(StraightenSettings(straight: $0)) }
        for group in found.groups.indices {
            let turns = steps.map { $0[group].angle }
            #expect(zip(turns, turns.dropFirst()).allSatisfy { ($1 - $0) * (turns.last! - turns[0]) >= -1e-9 })
        }
    }

    @Test("Nothing is put off the page, however far a slider goes and wherever the writing was")
    func onThePage() throws {
        for (seed, at) in [(3, CGPoint(x: 60, y: 100)), (4, CGPoint(x: 300, y: 660)), (5, CGPoint(x: 330, y: 60))] {
            let pieces = H.messy(["The heart pumps blood to", "through the artery and", "comes back"], mess: .bad, seed: UInt64(seed), at: at)
                .filter { Self.page.contains($0.stroke.bounds) }
            let found = try #require(Straightening(Self.marks(pieces), rules: nil, bounds: Self.page))
            for spacing in [found.spacings.lowerBound, 1, found.spacings.upperBound] {
                for even in [0.0, 1] {
                    let places = try Self.straightened(pieces, StraightenSettings(even: even, spacing: spacing)).places
                    for (piece, move) in places {
                        let now = piece.stroke.bounds.applying(move)
                        #expect(Self.page.insetBy(dx: -1, dy: -1).contains(now), "seed \(seed), spacing \(spacing): \(now)")
                    }
                }
            }
        }
    }

    @Test("Square characters and writing from the right come out level too, and the right edge is the one lined up")
    func otherAlphabets() throws {
        let squares = try #require(Straightening(Self.marks(H.squares(12, lines: 4, tilt: 4, seed: 3)), rules: nil, bounds: Self.page))
        #expect(squares.lineCount == 4 && squares.alone.isEmpty)
        let pieces = H.fromTheRight(4, lines: 4, tilt: 3, seed: 3, at: CGPoint(x: 400, y: 100))
        let done = try Self.straightened(pieces)
        #expect(done.found.lineCount == 4 && done.found.alone.isEmpty)
        let rights = Dictionary(grouping: done.places, by: { $0.piece.line }).values.map { $0.map { $0.piece.stroke.bounds.applying($0.move).maxX }.max()! }
        #expect(rights.max()! - rights.min()! < 6, "\(rights)")
    }

    @Test("A word grown or shrunk keeps the line its pen drew, with its pressure, and is a new stroke; one only moved is the same")
    func theLineItWasDrawnWith() throws {
        let stroke = InkStroke.drawn(testPen, through: (0..<20).map { CGPoint(x: 100 + Double($0) * 4, y: 200 + 6 * sin(Double($0))) })
        let moved = try #require(stroke.carried(by: CGAffineTransform(translationX: 10, y: 4).rotated(by: 0.1), on: []))
        #expect(moved.id == stroke.id && moved.pen == stroke.pen)
        for scale in [0.6, 0.8, 1.3, 1.6] {
            let grown = try #require(stroke.carried(by: CGAffineTransform(scaleX: scale, y: scale), on: []))
            #expect(grown.id != stroke.id)
            #expect(grown.samples.map(\.force) == stroke.samples.map(\.force), "how hard it was pressed is as it was")
            func widths(_ stroke: InkStroke) -> [Double] { stroke.drawn.pieces.joined().map { Double($0.r) } }
            let was = widths(stroke), now = widths(grown)
            #expect(was.count == now.count)
            for (a, b) in zip(was, now) { #expect(abs(a - b * scale) < 0.03 * a + 0.02, "\(a) became \(b * scale) at \(scale)") }
        }
    }

    @Test("A thousand strokes: finding their lines is a moment, and a slider's move is a small part of a frame")
    func speed() throws {
        var pieces: [H.Piece] = []
        var seed: UInt64 = 1
        while pieces.count < 1000 {
            pieces += H.messy(Self.paragraph + Self.list, by: H.Hand(name: "small", size: 4), seed: seed, at: CGPoint(x: 40 + 280 * Double(seed % 2), y: 60 + 180 * Double((seed - 1) / 2)))
            seed += 1
        }
        let marks = Self.marks(pieces), clock = ContinuousClock()
        var found: Straightening?
        let finding = clock.measure { found = Straightening(marks, rules: nil, bounds: Self.page) }
        let straightening = try #require(found)
        let moving = clock.measure { for n in 0..<100 { _ = straightening.moves(StraightenSettings(straight: Double(n) / 100)) } } / 100
        print("TN_MEASURE straighten: \(pieces.count) strokes in \(straightening.groups.count) words, found in \(finding), moved in \(moving)")
        #expect(finding < budget(.milliseconds(400)) && moving < budget(.milliseconds(2)))
    }
}
