import CoreGraphics
import Foundation
import Testing
@testable import TNFormat
@testable import TNModel
@testable import TNRender
@testable import TuberNotes

struct NoAssets: AssetReading {
    func readAsset(_ ref: AssetRef) async throws(FormatFault) -> Data { throw .invalidWrite("no assets") }
}

struct NoPDFText: PDFTextReading {
    func lines(ofPage index: Int, in data: Data, asset: AssetRef, filling geometry: PageGeometry) async -> [PageLine] { [] }
}

/// The two readers of handwriting over the same pages, and what a page reads
/// as with both: how many of the words that were written can be found, how
/// many letters are wrong, and how long it took. Off unless the runner's
/// environment asks for it (`TEST_RUNNER_TN_BENCH=1`): the ink is made up
/// (`HandwrittenSamples`) and a simulator's time is not an iPad's.
@Suite("Handwriting benchmark: strokes against a picture", .enabled(if: ProcessInfo.processInfo.environment["TN_BENCH"] != nil), .serialized)
struct HandwritingBenchmarkTests {
    private struct Score {
        var found = 0, asked = 0, wrong = 0, letters = 0
        var time = Duration.zero
        var pages = 0

        /// `lines` against what was written: each line written by the line
        /// read that is most like it.
        mutating func add(_ lines: [PageLine], of written: [String], in time: Duration) {
            let said = Set(lines.flatMap { [$0.text] + $0.others }.flatMap(Self.words))
            let words = written.flatMap(Self.words).filter { $0.count > 1 }
            found += words.count { said.contains($0) }
            asked += words.count
            for line in written {
                wrong += min(line.count, lines.map { Self.distance(line, $0.text) }.min() ?? line.count)
                letters += line.count
            }
            self.time += time
            pages += 1
        }

        static func words(_ text: String) -> [String] {
            text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).split { !$0.isLetter && !$0.isNumber }.map(String.init)
        }

        static func distance(_ a: String, _ b: String) -> Int {
            let a = Array(a), b = Array(b)
            var row = Array(0...b.count)
            for i in a.indices {
                var last = row[0]
                row[0] = i + 1
                for j in b.indices {
                    let next = min(row[j + 1] + 1, row[j] + 1, last + (a[i] == b[j] ? 0 : 1))
                    last = row[j + 1]
                    row[j + 1] = next
                }
            }
            return row[b.count]
        }

        var line: String {
            let ms = Double((time / max(pages, 1)).components.attoseconds) / 1e15 + Double((time / max(pages, 1)).components.seconds) * 1000
            return String(format: "words %.1f%% (%d of %d), letters wrong %.1f%%, %.0f ms a page", 100 * Double(found) / Double(asked), found, asked, 100 * Double(wrong) / Double(letters), ms)
        }
    }

    static let texts: [(name: String, language: String, lines: [String])] = [
        ("notes", "en", [
            "The derivative of a product is", "Does the series converge for all x", "Mitochondria make most of the ATP", "Office hours moved to Thursday",
            "limit as n goes to infinity", "Newton method needs a good guess", "Ask Priya about the lab report", "Entropy never decreases in a",
            "closed system (second law)", "Chapter 7 quiz on March 14", "buy oat milk, bread and eggs", "The French Revolution began 1789",
            "Eigenvalues of a symmetric matrix", "are real, vectors orthogonal", "Golgi sorts and ships proteins", "Return library books by Friday",
        ]),
        ("maths", "en", [
            "Solve 3x + 5 = 20 for x", "f(x) = 2x + 7", "the slope is m = 4", "a + b = c where a is prime", "area = 6 cm by 12 cm", "Let y = 10 - z",
            "then z = 3 and y = 7", "Momentum p = m v is conserved", "Kinetic energy = half m v squared",
        ]),
        ("spanish", "es", ["El niño comió una manzana roja", "La energía cinética depende de", "la velocidad del cuerpo", "Mañana tenemos examen de historia", "El corazón bombea la sangre"]),
        ("german", "de", ["Die Prüfung ist am Dienstag", "Wärme fliesst vom warmen", "zum kalten Körper", "Bitte das Buch mitbringen"]),
        ("french", "fr", ["Le théorème de Thales est utile", "La lumière est une onde", "Il faut réviser le chapitre 3", "La fenêtre est ouverte"]),
    ]

    @Test("Each kind of notes, in each hand")
    func readers() async throws {
        let clock = ContinuousClock()
        let renderer = Renderer(assets: NoAssets())
        var overall: [String: Score] = [:]
        for text in Self.texts {
            let languages = [Locale.Language(identifier: text.language)] + (text.language == "en" ? [] : [Locale.Language(identifier: "en")])
            let strokes = try #require(StrokeReader(languages: languages))
            let picture = TextRecognizer(languages: languages)
            let both = PageReader(recognizer: picture, pdf: NoPDFText(), strokes: strokes, languages: languages)
            for hand in HandwrittenSamples.Hand.all {
                var scores: [String: Score] = [:]
                for seed in 1...3 {
                    let ink = HandwrittenSamples.page(text.lines, by: hand, seed: UInt64(seed))
                    var began = clock.now
                    let read = try await strokes.read(ink, lines: [])
                    scores["strokes", default: Score()].add(read.lines.map(\.line), of: text.lines, in: clock.now - began)
                    began = clock.now
                    let drawn = try #require(await renderer.reading(geometry: .letter, paper: .drawn(.blank), layers: [], ink: ink))
                    let seen = try await picture.lines(in: drawn, showing: PageRect(x: 0, y: 0, width: 612, height: 792))
                    scores["picture", default: Score()].add(seen, of: text.lines, in: clock.now - began)
                    began = clock.now
                    let page = try await both.lines(geometry: .letter, paper: .drawn(.blank), layers: [], ink: ink, assets: NoAssets(), renderer: renderer)
                    scores["page", default: Score()].add(page, of: text.lines, in: clock.now - began)
                    if seed == 1 { print("READER \(text.name) \(hand.name) placed \(page.count { !$0.words.isEmpty })/\(page.count): \(page.map(\.text))") }
                }
                for reader in ["strokes", "picture", "page"] {
                    print("READER \(text.name) \(hand.name) \(reader): \(scores[reader]!.line)")
                    let one = scores[reader]!
                    for key in ["\(text.name == "maths" ? "maths" : "words") \(reader)"] {
                        var sum = overall[key] ?? Score()
                        sum.found += one.found; sum.asked += one.asked; sum.wrong += one.wrong; sum.letters += one.letters; sum.time += one.time; sum.pages += one.pages
                        overall[key] = sum
                    }
                }
            }
        }
        for (name, score) in overall.sorted(by: { $0.key < $1.key }) { print("READER overall \(name): \(score.line)") }
    }

    // MARK: As it is left on a page

    /// What was read of pages whose lines climb, sink and run into each other.
    private struct Tally {
        var inOrder = 0, anywhere = 0, words = 0, read = 0, lost = 0, lines = 0, pages = 0
        var time = Duration.zero

        mutating func add(_ said: [String], others: [String], of written: [String], in time: Duration) {
            let all = written.flatMap(Score.words), got = said.flatMap(Score.words), known = Set((said + others).flatMap(Score.words))
            // The longest run of the words that were written, in their order.
            var row = [Int](repeating: 0, count: got.count + 1)
            for word in all {
                var last = 0
                for n in got.indices { (row[n + 1], last) = (word == got[n] ? last + 1 : max(row[n + 1], row[n]), row[n + 1]) }
            }
            inOrder += row[got.count]
            anywhere += all.count { known.contains($0) }
            words += all.count
            read += got.count
            let each = (said + others).map { Set(Score.words($0)) }
            lost += written.count { line in let own = Score.words(line); return !each.contains { said in own.count { said.contains($0) } * 2 >= own.count } }
            lines += written.count
            self.time += time
            pages += 1
        }

        static func + (a: Tally, b: Tally) -> Tally {
            Tally(inOrder: a.inOrder + b.inOrder, anywhere: a.anywhere + b.anywhere, words: a.words + b.words, read: a.read + b.read, lost: a.lost + b.lost, lines: a.lines + b.lines, pages: a.pages + b.pages, time: a.time + b.time)
        }

        var line: String {
            String(format: "right and in order %.1f%%, found %.1f%% of %d words, %.1f%% too many, %d of %d lines lost, %.0f ms a page",
                   100 * Double(inOrder) / Double(words), 100 * Double(anywhere) / Double(words), words, 100 * Double(read - inOrder) / Double(max(read, 1)), lost, lines, time / .milliseconds(max(pages, 1)))
        }
    }

    /// Sentences, a list, two columns, and lines and labels round a drawing.
    private static func page(_ kind: String, by hand: HandwrittenSamples.Hand, mess: HandwrittenSamples.Mess, seed: Int) -> (lines: [String], pieces: [HandwrittenSamples.Piece]) {
        typealias H = HandwrittenSamples
        let s = UInt64(seed)
        switch kind {
        case "sentences":
            let texts = [
                ["mitosis makes 2 cells", "each has the same dna", "prophase then metaphase", "then anaphase and telophase", "", "meiosis makes 4", "with half the dna"],
                ["The heart pumps blood to the lungs", "through the pulmonary artery and it", "comes back by the veins", "", "Valves keep it from going backwards", "when the pressure drops"],
                ["Mitochondria make most of the ATP", "Entropy never decreases in a", "closed system", "", "Ask Priya about the lab report", "Office hours moved to Thursday"],
            ]
            let text = texts[seed % texts.count]
            return (text, H.messy(text, by: hand, mess: mess, seed: s, at: CGPoint(x: 70, y: 110)))
        case "list":
            let text = ["1. Buy milk and eggs", "2. Call the bank", "  - ask about the loan", "  - and the fee", "3. ok", "4. Send the form"]
            return (text, H.messy(text, by: hand, mess: mess, seed: s + 100, at: CGPoint(x: 70, y: 110)))
        case "columns":
            let left = ["The left side", "has short lines", "of its own that", "end early"], right = ["The right side", "is another one", "and goes along", "beside it", "one more down"]
            let x = 40 + 262 * max(hand.size / 9, 0.7)
            return (left + right, H.messy(left, by: hand, mess: mess, seed: s + 200, at: CGPoint(x: 40, y: 110)) + H.messy(right, by: hand, mess: mess, seed: s + 300, at: CGPoint(x: x, y: 118)))
        default:
            func ring(_ x: Double, _ y: Double, _ rx: Double, _ ry: Double) -> H.Piece {
                H.drawing((0...24).map { let a = Double($0) / 24 * 2.05 * .pi; return CGPoint(x: x + rx * cos(a), y: y + ry * sin(a)) })
            }
            var pieces = H.messy(["The cell has a wall"], by: hand, mess: mess, seed: s + 400, at: CGPoint(x: 90, y: 110))
            pieces += H.messy(["with pores in it", "that let water by"], by: hand, mess: mess, seed: s + 450, at: CGPoint(x: 330, y: 340))
            pieces += [ring(190, 260, 100, 80), ring(175, 270, 30, 24), H.drawing([CGPoint(x: 330, y: 215), CGPoint(x: 280, y: 235), CGPoint(x: 230, y: 262)])]
            pieces += H.messy(["and a nucleus inside it"], by: hand, mess: mess, seed: s + 500, at: CGPoint(x: 90, y: 430))
            return (["The cell has a wall", "with pores in it", "that let water by", "and a nucleus inside it"], pieces)
        }
    }

    /// `TN_BENCH` is how many pages of each kind, in each hand and mess.
    @Test("Writing as it is left on a page: as Text reads it and as search does, with and without a reader of strokes")
    func asLeft() async throws {
        let clock = ContinuousClock(), renderer = Renderer(assets: NoAssets()), languages = [Locale.Language(identifier: "en")]
        let picture = TextRecognizer(languages: languages)
        let readers = [
            ("strokes", PageReader(recognizer: picture, pdf: NoPDFText(), strokes: StrokeReader(languages: languages), languages: languages)),
            ("no strokes", PageReader(recognizer: picture, pdf: NoPDFText(), languages: languages)),
        ]
        var tallies: [String: Tally] = [:]
        for seed in 1...max(1, Int(ProcessInfo.processInfo.environment["TN_BENCH"] ?? "") ?? 1) {
            for kind in ["sentences", "list", "columns", "figure"] {
                for (name, mess) in [("neat", HandwrittenSamples.Mess.none), ("usual", .usual), ("bad", .bad)] {
                    for hand in HandwrittenSamples.Hand.all {
                        let page = Self.page(kind, by: hand, mess: mess, seed: seed), ink = Ink(strokes: page.pieces.map(\.stroke)), written = page.lines.filter { !$0.isEmpty }
                        for (reader, reads) in readers {
                            var began = clock.now
                            let text = try await reads.lines(writtenIn: ink, onBoard: false).compactMap(\.line)
                            tallies["Text, \(reader): \(kind) \(name)", default: Tally()].add(text.map(\.text), others: text.flatMap(\.others), of: written, in: clock.now - began)
                            began = clock.now
                            let found = try await reads.lines(geometry: .letter, paper: .drawn(.blank), layers: [], ink: ink, assets: NoAssets(), renderer: renderer)
                            tallies["search, \(reader): \(kind) \(name)", default: Tally()].add(found.map(\.text), others: found.flatMap(\.others), of: written, in: clock.now - began)
                        }
                    }
                }
            }
        }
        for (name, tally) in tallies.sorted(by: { $0.key < $1.key }) { print("LEFT \(name): \(tally.line)") }
        for (name, all) in Dictionary(grouping: tallies, by: { $0.key.prefix { $0 != ":" } }).sorted(by: { $0.key < $1.key }) {
            print("LEFT all \(name): \(all.map(\.value).reduce(Tally(), +).line)")
            for mess in ["neat", "usual", "bad"] { print("LEFT all \(name) \(mess): \(all.filter { $0.key.hasSuffix(mess) }.map(\.value).reduce(Tally(), +).line)") }
        }
    }
}
