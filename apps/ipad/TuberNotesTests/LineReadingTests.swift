import CoreGraphics
import Foundation
import Synchronization
import Testing
@testable import TNModel
@testable import TNRender
@testable import TuberNotes

/// Handwriting read by the lines it was found to have: which reader is asked
/// for which of them, and what is left of one that none can read.
@Suite("Handwriting read a line at a time", .serialized)
struct LineReadingTests {
    private typealias H = HandwrittenSamples

    private static let notes = ["mitosis makes 2 cells", "each has the same dna", "prophase then metaphase", "then anaphase and telophase", "", "meiosis makes 4", "with half the dna"]
    private static let written = notes.filter { !$0.isEmpty }
    /// Lines that climb into each other, as a hurried person leaves them.
    private static let messy = H.messy(notes, by: .everyday, mess: .bad, seed: 5, at: CGPoint(x: 80, y: 130))

    private final class Eyes: TextRecognizing {
        private let state = Mutex<[PageRect]>([])
        let answer: @Sendable (PageRect) -> [PageLine]
        init(_ answer: @escaping @Sendable (PageRect) -> [PageLine] = { _ in [] }) { self.answer = answer }
        var looks: [PageRect] { state.withLock { $0 } }
        func lines(in picture: CGImage, showing region: PageRect) async throws -> [PageLine] {
            state.withLock { $0.append(region) }
            return answer(region)
        }
    }
    private struct Hand: StrokeReading {
        let version = "1"
        var knowsEveryLanguage = true
        /// What it has beside the lines it is asked for.
        var others: [PageLine] = []
        let answer: @Sendable ([[StrokeID]]) -> [StrokeReadout.Line?]
        func read(_ ink: Ink, lines: [[StrokeID]]) async throws -> StrokeReadout { StrokeReadout(given: answer(lines), lines: others.map { .init($0) }, unread: 1) }
    }

    private static func line(_ text: String, isFormula: Bool = false) -> StrokeReadout.Line {
        StrokeReadout.Line(PageLine(text: text, region: PageRect(x: 0, y: 0, width: 10, height: 10)), isFormula: isFormula)
    }

    private static func read(_ pieces: [H.Piece], by hand: Hand?, _ eyes: Eyes) async throws -> [WrittenLine] {
        try await PageReader(recognizer: eyes, pdf: NoPDFText(), strokes: hand).lines(writtenIn: Ink(strokes: pieces.map(\.stroke)), onBoard: false)
    }

    @Test("The strokes' reader is asked for each line that is there, in order, and no picture is made when it reads them all")
    func linesAsked() async throws {
        let eyes = Eyes(), lines = try await Self.read(Self.messy, by: Hand { $0.indices.map { Self.line(Self.written[$0]) } }, eyes)
        #expect(lines.map { $0.line?.text } == Self.written && eyes.looks.isEmpty)
        #expect(lines.map(\.blanks) == [0, 0, 0, 0, 1, 0])
        for (line, n) in zip(lines, [0, 1, 2, 3, 5, 6]) {
            #expect(Set(line.strokes) == Set(Self.messy.filter { $0.line == n }.map(\.stroke.id)), "line \(n)")
        }
    }

    @Test("A line it can't read is looked at by itself, and one that no reader can is still a line, with its strokes")
    func lineUnread() async throws {
        let hand = Hand { $0.indices.map { $0 == 2 ? nil : Self.line(Self.written[$0]) } }
        let own = Self.messy.filter { $0.line == 2 }, place = own.reduce(CGRect.null) { $0.union($1.stroke.bounds) }
        let eyes = Eyes { region in [PageLine(text: "seen", region: PageRect(x: region.x + 12, y: region.y + 12, width: region.width - 24, height: region.height - 24), words: [region.x + 12...region.x + region.width - 12])] }
        let seen = try await Self.read(Self.messy, by: hand, eyes)
        #expect(seen.map { $0.line?.text } == [Self.written[0], Self.written[1], "seen"] + Self.written[3...])
        #expect(eyes.looks.count == 1 && eyes.looks[0].height < 60, "that line and no other: \(eyes.looks)")
        let line = try #require(seen[2].line)
        #expect(abs(line.region.x - place.minX) < 1 && abs(line.region.y - place.minY) < 1, "where it is on the page")
        #expect(line.words.count == 1 && abs(line.words[0].lowerBound - place.minX) < 4 && abs(line.words[0].upperBound - place.maxX) < 4, "\(line.words) for \(place)")

        let blind = try await Self.read(Self.messy, by: hand, Eyes())
        #expect(blind.count == 6 && blind[2].line == nil && Set(blind[2].strokes) == Set(own.map(\.stroke.id)))
    }

    @Test("A line taken for a formula, and one whose words are run together, are what the picture says, and are found by both")
    func doubtful() async throws {
        let hand = Hand { $0.indices.map { $0 == 0 ? Self.line("m2c", isFormula: true) : $0 == 1 ? Self.line("eachhasthesamedna") : Self.line(Self.written[$0]) } }
        let eyes = Eyes { region in
            [("mitosis makes 2 cells", 0.25), ("each has the same dna", 0.75)].map { text, at in PageLine(text: text, region: PageRect(x: region.x, y: region.y + at * region.height - 5, width: region.width, height: 10)) }
        }
        let lines = try await Self.read(Self.messy, by: hand, eyes)
        #expect(lines.map { $0.line?.text } == Self.written && eyes.looks.count == 1)
        #expect(lines[0].line?.others == ["m2c"] && lines[1].line?.others == ["eachhasthesamedna"])
    }

    @Test("Two columns are read one after the other, and the labels in a drawing are no line of the text")
    func order() async throws {
        let left = ["The left side", "has short lines", "of its own that"], right = ["The right side", "is another one", "and goes along", "beside it"]
        let columns = H.messy(left, seed: 2, at: CGPoint(x: 40, y: 100)) + H.messy(right, seed: 9, at: CGPoint(x: 300, y: 112), firstLine: 10)
        let read = try await Self.read(columns, by: Hand { $0.indices.map { Self.line("\($0)") } }, Eyes())
        #expect(read.map { line in columns.first { $0.stroke.id == line.strokes.first }?.line } == [0, 1, 2, 10, 11, 12, 13])

        let ring = H.drawing((0...24).map { let a = Double($0) / 24 * 2 * .pi; return CGPoint(x: 230 + 100 * cos(a), y: 230 + 70 * sin(a)) })
        let label = H.messy(["nuc"], by: H.Hand(name: "small", size: 7), mess: .none, seed: 4, at: CGPoint(x: 210, y: 235))
        let figure = H.messy(["The cell has a wall"], seed: 4) + H.messy(["and a nucleus inside it"], seed: 5, at: CGPoint(x: 60, y: 360), firstLine: 1) + [ring] + label
        let lines = try await Self.read(figure, by: Hand { $0.indices.map { Self.line("\($0)") } }, Eyes())
        #expect(lines.count == 2 && Set(lines.flatMap(\.strokes)).isDisjoint(with: Set((label + [ring]).map(\.stroke.id))))
    }

    @Test("A page is read the same way for search, and what stands on no line, such as a drawing's label, as the readers find it")
    func aPage() async throws {
        let ring = H.drawing((0...24).map { let a = Double($0) / 24 * 2 * .pi; return CGPoint(x: 230 + 100 * cos(a), y: 230 + 70 * sin(a)) })
        let label = H.messy(["nuc"], by: H.Hand(name: "small", size: 7), mess: .none, seed: 4, at: CGPoint(x: 210, y: 235))
        let words = H.messy(["The cell has a wall"], seed: 4) + H.messy(["and a nucleus inside it"], seed: 5, at: CGPoint(x: 60, y: 360), firstLine: 1)
        let ink = Ink(strokes: (words + [ring] + label).map(\.stroke)), place = Ink(strokes: ([ring] + label).map(\.stroke)).bounds
        func read(by hand: Hand?, _ eyes: Eyes) async throws -> [PageLine] {
            try await PageReader(recognizer: eyes, pdf: NoPDFText(), strokes: hand).lines(
                geometry: .letter, paper: .drawn(.lined), layers: [], ink: ink, assets: NoAssets(), renderer: Renderer(assets: NoAssets())
            )
        }
        let nuc = PageLine(text: "nuc", region: PageRect(x: 210, y: 225, width: 20, height: 12)), eyes = Eyes()
        let lines = try await read(by: Hand(others: [nuc]) { $0.indices.map { Self.line(["The cell has a wall", "and a nucleus inside it"][$0]) } }, eyes)
        #expect(lines.map(\.text).sorted() == ["The cell has a wall", "and a nucleus inside it", "nuc"] && eyes.looks.isEmpty, "\(lines.map(\.text)), \(eyes.looks)")

        let alone = Eyes { region in region.height < 180 && region.y > 100 ? [nuc] : [] }
        #expect(try await read(by: nil, alone).map(\.text) == ["nuc"])
        #expect(alone.looks.count == 2 && alone.looks.contains { abs($0.x - place.minX + 12) < 1 && abs($0.y - place.minY + 12) < 1 }, "the drawing by itself: \(alone.looks)")
    }

    @Test("Lines that climb into each other are read, each of them and in order, with a reader of strokes and without one", arguments: [true, false])
    func forReal(withStrokes: Bool) async throws {
        let languages = [Locale.Language(identifier: "en")], strokes = StrokeReader(languages: languages)
        guard !withStrokes || strokes != nil else { return }
        let reader = PageReader(recognizer: TextRecognizer(languages: languages), pdf: NoPDFText(), strokes: withStrokes ? strokes : nil, languages: languages)
        let lines = try await reader.lines(writtenIn: Ink(strokes: Self.messy.map(\.stroke)), onBoard: false)
        #expect(lines.count == 6)
        for (line, text) in zip(lines, Self.written) {
            let said = Set((line.line?.text ?? "").lowercased().split(separator: " ")), words = text.split(separator: " ")
            #expect(words.count { said.contains($0) } * 4 >= words.count * 3, "\(line.line?.text ?? "nothing") for \(text)")
        }
    }
}
