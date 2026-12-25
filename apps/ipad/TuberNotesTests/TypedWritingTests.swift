import CoreGraphics
import CoreText
import Foundation
import Testing
@testable import TNModel
@testable import TuberNotes

/// The text box that takes the place of handwriting: where it is, how large
/// and in what colors, for made-up writing whose words are known.
@Suite("Typed words for writing")
struct TypedWritingTests {
    private typealias H = HandwrittenSamples

    private static let words = ["The heart pumps blood", "to the lungs and it", "comes back again"]
    private static let page = PageGeometry.letter

    /// `pieces` as read without a mistake: each line's words over its strokes.
    private static func read(_ pieces: [H.Piece], as words: [String]) throws -> TypedWriting {
        try #require(TypedWriting(written(pieces, as: words), of: pieces.map(\.stroke)))
    }

    /// The same as a reader has it; a line of `unread` it could not read.
    private static func written(_ pieces: [H.Piece], as words: [String], unread: Set<Int> = []) -> [TypedWriting.Read] {
        var blanks = 0
        return words.enumerated().compactMap { n, text in
            guard !text.isEmpty else { blanks += 1; return nil }
            defer { blanks = 0 }
            let own = pieces.filter { $0.line == n }.map(\.stroke)
            return TypedWriting.Read(unread.contains(n) ? nil : text, in: own.reduce(CGRect.null) { $0.union($1.bounds) }, strokes: own.map(\.id), blanks: blanks)
        }
    }

    @Test("It stands on the first line's foot, as wide and tall as the writing within a third, a line for each line")
    func placeAndSize() throws {
        for (hand, seed) in [(H.Hand.neat, 1), (.everyday, 2), (.hurried, 3), (.small, 4)] {
            let pieces = H.messy(Self.words, by: hand, mess: .none, seed: UInt64(seed), at: CGPoint(x: 80, y: 200))
            let box = try Self.read(pieces, as: Self.words).box(saying: Self.words.joined(separator: "\n"), font: .system, rules: nil, on: Self.page)
            #expect(box.string == Self.words.joined(separator: "\n") && box.hugs && box.isValid)
            let writing = pieces.reduce(CGRect.null) { $0.union($1.stroke.bounds) }
            #expect(abs(box.rect.x - writing.minX) < hand.size, "\(hand.name)")
            let style = box.runs[0].style, baseline = box.rect.y + TextTypesetting.lineHeight(of: style) - TextTypesetting.descent(of: style)
            #expect(abs(baseline - 200) < 0.4 * hand.size, "\(hand.name): \(baseline)")
            #expect((0.65...1.4).contains(box.rect.width / writing.width), "\(hand.name): \(box.rect.width) for \(writing.width)")
            #expect(TextTypesetting.size(of: box, width: box.rect.width).height <= box.rect.height + 0.5, "nothing wraps")
        }
    }

    @Test("Each line keeps the color it was written in, changed words the color of most, and a blank line stays")
    func colors() throws {
        let red = RGBA8(red: 200, green: 30, blue: 30, alpha: 255), words = ["one line here", "", "two lines here", "three in red"]
        var pieces = H.messy(words, mess: .none, seed: 5)
        for n in pieces.indices where pieces[n].line == 3 { pieces[n].stroke = pieces[n].stroke.recolored(red) }
        let found = try Self.read(pieces, as: words)
        #expect(found.words == "one line here\n\ntwo lines here\nthree in red")
        let black = pieces[0].stroke.pen.color
        let kept = found.box(saying: found.words, font: .serif, rules: nil, on: Self.page)
        #expect(kept.runs.map(\.style.color) == [black, red] && kept.runs[0].style.font == .serif)
        #expect(kept.runs[1].string == "three in red")
        let shorter = found.box(saying: "all of it", font: .system, rules: nil, on: Self.page)
        #expect(shorter.runs.map(\.style.color) == [black])
    }

    @Test("On ruled paper the words sit on the rule the writing stood on")
    func onRules() throws {
        let rules = (first: 72.0, spacing: 24.0)
        for seed in UInt64(1)..<6 {
            let pieces = H.messy(Self.words, seed: seed, at: CGPoint(x: 80, y: 168), gap: 24 / 9)
            let box = try Self.read(pieces, as: Self.words).box(saying: Self.words.joined(separator: "\n"), font: .system, rules: rules, on: Self.page)
            #expect(box.spacing == 24, "seed \(seed)")
            let under = (box.rect.y - TextTypesetting.descent(of: box.runs[0].style).rounded(.down) + 24 - 72) / 24
            #expect(abs(under - under.rounded()) < 0.001 && abs(under - 4) <= 1, "seed \(seed): \(under)")
        }
    }

    @Test("It never leaves the page: a line that would is set smaller, and then wraps")
    func onThePage() throws {
        let long = String(repeating: "mitochondria ", count: 9)
        let pieces = H.messy(["at the edge"], mess: .none, seed: 3, at: CGPoint(x: 430, y: 770))
        let found = try Self.read(pieces, as: ["at the edge"])
        for words in ["at the edge", long, long + "\n" + long] {
            let box = found.box(saying: words, font: .system, rules: nil, on: Self.page)
            #expect(box.isValid && Self.page.rect.contains(CGRect(x: box.rect.x, y: box.rect.y, width: box.rect.width, height: box.rect.height)), "\(box.rect)")
        }
    }

    @Test("A drawing, an arrow and a highlight among the words are left on the page, and nothing read is nothing")
    func whatStays() throws {
        let pieces = H.messy(Self.words, mess: .none, seed: 4)
        let ring = H.drawing((0...24).map { let a = Double($0) / 24 * 2 * .pi; return CGPoint(x: 330 + 110 * cos(a), y: 380 + 90 * sin(a)) })
        let wash = InkStroke.drawn(InkEngine.defaults(.highlighter, color: .black), through: [CGPoint(x: 60, y: 96), CGPoint(x: 200, y: 96)])
        let ink = pieces.map(\.stroke) + [ring.stroke, wash]
        let found = try #require(TypedWriting(Self.written(pieces, as: Self.words), of: ink))
        #expect(Set(found.strokes(saying: found.words)) == Set(pieces.map(\.stroke.id)))
        #expect(TypedWriting([], of: ink) == nil && TypedWriting([.init("  ", in: .zero, strokes: [])], of: ink) == nil && TypedWriting([.init("a", in: .zero, strokes: [])], of: [wash]) == nil)
    }

    @Test("Where a line couldn't be read the words leave it its place, on blank paper and on rules, and take it once it is typed in")
    func aGap() throws {
        let papers: [(rules: (first: Double, spacing: Double)?, gap: Double)] = [(nil, 3.4), ((72, 24), 24.0 / 9)]
        for (rules, gap) in papers {
            for unread in 0..<3 {
                let pieces = H.messy(Self.words, mess: .none, seed: 4, at: CGPoint(x: 80, y: 168), gap: gap)
                let found = try #require(TypedWriting(Self.written(pieces, as: Self.words, unread: [unread]), of: pieces.map(\.stroke)))
                var words = Self.words
                words[unread] = ""
                #expect(found.unread == 1 && found.words == words.joined(separator: "\n"))
                let left = pieces.filter { $0.line == unread }
                #expect(Set(found.strokes(saying: found.words)) == Set(pieces.map(\.stroke.id)).subtracting(left.map(\.stroke.id)))
                #expect(Set(found.strokes(saying: Self.words.joined(separator: "\n"))) == Set(pieces.map(\.stroke.id)))
                let box = found.box(saying: found.words, font: .system, rules: rules, on: Self.page)
                #expect(!box.string.hasPrefix("\n") && !box.string.hasSuffix("\n"))
                // The letters of the words are nowhere the writing's are.
                let attributed = TextTypesetting.typed(box, appearance: .light)
                let small = 9.0, foot = 168 + Double(unread) * gap * small
                for line in TextTypesetting.placedLines(attributed, width: box.rect.width) where CTLineGetGlyphCount(line.line) > 1 {
                    let baseline = box.rect.y + line.baseline
                    #expect(abs(baseline - foot) > 1.5 * small, "line \(unread) at \(foot), words at \(baseline)")
                }
            }
        }
    }
}
