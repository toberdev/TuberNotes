import CoreGraphics
import Foundation
import Synchronization
import Testing
@testable import TNFormat
@testable import TNLibrary
@testable import TNModel
@testable import TNNotebook
@testable import TNRender

/// What a person's own search finds in the words of a notebook's pages.
@Suite("Find: what a person typed, in the words on their pages")
struct PageFindTests {
    private func line(_ text: String, kind: PageLine.Kind = .handwriting, others: [String] = [], words: [ClosedRange<Double>] = []) -> PageLine {
        PageLine(text: text, region: PageRect(x: 100, y: 200, width: 300, height: 20), kind: kind, words: words, others: others)
    }

    /// The first characters found of each place, by page, in order.
    private func found(_ typed: String, _ pages: [[PageLine]]) throws -> [(page: Int, texts: [String])] {
        let query = try #require(FindQuery(typed))
        let folded = FoldedText(pages)
        return folded.hits(for: query).map { hit in
            (hit.page, folded.parts(of: hit, in: pages[hit.page]).flatMap { part in part.ranges.map { String(Array(part.text)[$0]) } })
        }
    }

    @Test("A match is found whatever its case, accents, width or dashes, and is marked as it is written", arguments: [
        ("resume", "My Résumé, again", "Résumé"), ("RÉSUMÉ", "my resume", "resume"), ("e. coli", "about E. coli", "E. coli"),
        ("hopital", "L\u{2019}Hôpital\u{2019}s rule", "Hôpital"), ("l'hôpital", "L\u{2019}Hôpital\u{2019}s rule", "L\u{2019}Hôpital"),
        ("p-value", "the p value is", "p value"), ("P Value", "the p\u{2013}value is", "p\u{2013}value"), ("ＡＢＣ", "say abc", "abc"),
        ("straße", "die Straße", "Straße"), ("光合", "什么是光合作用", "光合"), ("converge", "it converges", "converge"), ("verge", "converges", "verge"),
        ("naïve", "a nai\u{308}ve guess", "nai\u{308}ve"),
    ])
    func matching(typed: String, written: String, marked: String) throws {
        let hits = try found(typed, [[line("nothing here")], [line(written)]])
        #expect(hits.map(\.page) == [1] && hits.first?.texts == [marked], "\(hits)")
    }

    @Test("Two letters are the start of a word, one is nothing to look for, and one ideograph is a word")
    func short() throws {
        #expect(try found("co", [[line("second")], [line("a conic")]]).map(\.page) == [1])
        for typed in ["", " ", "a", "é", " - ", "- x"] { #expect(FindQuery(typed) == nil, "\(typed)") }
        #expect(try found("光", [[line("什么是光合作用")]]).count == 1)
        #expect(FindQuery("chain ") == FindQuery("Chain") && FindQuery("chain r") != FindQuery("chain"))
    }

    @Test("A word broken over two lines is one word, and a phrase goes on over the end of a line")
    func overLines() throws {
        let hits = try found("convergence", [[line("the radius of conver-"), line("gence is one")]])
        #expect(hits.map(\.texts) == [["conver", "gence"]])
        #expect(try found("radius of convergence", [[line("the radius of"), line("convergence is one")]]).map(\.texts) == [["radius of", "convergence"]])
        // A dash before a capital or at the end of the page breaks no word.
        #expect(try found("wordnext", [[line("a word-"), line("Next one")]]).isEmpty)
        #expect(try found("lastfirst", [[line("the last")], [line("first of all")]]).isEmpty, "a page's end is an end")
    }

    @Test("Every place on the line shown is marked on it")
    func oneLine() throws {
        let pages = [[line("a series that converges absolutely also converges"), line("and converges")]]
        let query = try #require(FindQuery("converges"))
        let folded = FoldedText(pages), hits = folded.hits(for: query)
        var first = hits[0]
        for hit in hits.dropFirst() { first.join(hit) }
        #expect(hits.count == 3 && folded.parts(of: first, in: pages[0]).map(\.ranges) == [[14..<23, 40..<49]])
    }

    @Test("Several words are found together first, and apart only on a page that has them all")
    func severalWords() throws {
        let pages = [
            [line("the ratio test"), line("series")], [line("ratio of a"), line("a test of it")], [line("ratio alone")], [line("test alone")],
        ]
        let hits = try found("ratio test", pages)
        #expect(hits.map(\.page) == [0, 1])
        #expect(hits[0].texts == ["ratio test"] && hits[1].texts == ["ratio"])
    }

    @Test("A line is found by another way it may read, once, and by its own words before that")
    func otherReadings() throws {
        let pages = [[line("Ask Pray about it", others: ["Ask Priya about it", "Ask Pry about it"])]]
        #expect(try found("priya", pages).map(\.texts) == [["Priya"]])
        #expect(try found("ask", pages).map(\.texts) == [["Ask"]])
        #expect(try found("pr", pages).count == 1)
        // Nothing runs from one reading into another.
        #expect(try found("itask", pages).isEmpty)
    }

    @Test("What is found is placed by the words' own boxes, and by its share of the line without them")
    func places() throws {
        let pages = [[line("it converges here", words: [100...115, 130...260, 280...400])]]
        let folded = FoldedText(pages), query = try #require(FindQuery("verge"))
        let part = try #require(folded.parts(of: folded.hits(for: query)[0], in: pages[0]).first)
        #expect(part.regions == [PageRect(x: 130, y: 200, width: 130, height: 20)])
        let plain = [[line("0123456789 1234 67")]]
        let other = FoldedText(plain), at = try #require(FindQuery("1234 67"))
        let region = try #require(other.parts(of: other.hits(for: at)[0], in: plain[0]).first?.regions.first)
        #expect(abs(region.x - (100 + 300 * 11.0 / 18)) < 0.5 && abs(region.width - 300 * 7.0 / 18) < 0.5)
    }

    // MARK: Over the index

    private struct Lines: TextRecognizing {
        let words: [String]
        func lines(in picture: CGImage, showing region: PageRect) async throws -> [PageLine] {
            words.enumerated().map { PageLine(text: $1, region: PageRect(x: 50, y: 300 + Double($0) * 20, width: 300, height: 16)) }
        }
    }
    private struct PDFLines: PDFTextReading {
        var words = "Every absolutely convergent series converges"
        func lines(ofPage index: Int, in data: Data, asset: AssetRef, filling geometry: PageGeometry) async -> [PageLine] {
            [PageLine(text: "\(words) \(index)", region: PageRect(x: 50, y: 50, width: 400, height: 16))]
        }
    }

    @Test("A page is found once for each kind of writing on it, only so many are given, and all are counted")
    func kinds() async throws {
        let scratch = try Scratch("find-kinds")
        let index = Fixture.index(pages: 5)
        let store = try await NotebookStore.create(at: scratch.notebookURL, index: index)
        let words = PageIndex(space: store.space, reader: PageReader(recognizer: Lines(words: ["it converges", "converges again"]), pdf: PDFLines()))
        for (n, page) in index.pageIDs.enumerated() where n < 4 {
            let typed = textLayer("Know when it converges", rect: PageRect(x: 40, y: 40, width: 400, height: 40), size: 16)
            let report = try await store.save(SaveBatch(index: index, indexChanged: false, pages: [
                PageWrite(
                    file: PageFile(pageID: page, hasInk: true, layers: n == 0 ? [typed.id] : []),
                    ink: .archive(TestInk.drawing(strokes: 1).dataRepresentation()), layerFiles: n == 0 ? [typed] : []
                ),
            ]))
            try #require(report.refusals.isEmpty)
        }
        let notebook = ReadableNotebook.closed(store.notebookID, in: store.space)
        let query = try #require(FindQuery("converge"))
        let before = try #require(await words.find(query, in: notebook, .pages(most: 2)))
        #expect(before.matches.isEmpty && before.unread == 5, "finding reads no page")
        #expect(await words.count(of: notebook).map { [$0.pages, $0.read] } == [5, 0])
        #expect(await words.read(notebook))
        let found = try #require(await words.find(query, in: notebook, .pages(most: 2)))
        #expect(found.unread == 0 && found.pages == [.handwriting: 4, .typed: 1])
        #expect(found.matches.map(\.kind) == [.typed, .handwriting, .handwriting] && found.matches.map(\.number) == [1, 1, 2])
        #expect(found.matches.map(\.count) == [1, 2, 2])
        let inside = try #require(FindQuery("ver"))
        let twice = try #require(await words.find(inside, in: notebook, .pages(most: 1))).matches[1]
        #expect(twice.count == 2 && twice.parts.map(\.ranges.count) == [1], "the other is on another line")
        let places = try #require(await words.find(query, in: notebook, .places))
        #expect(places.matches.map(\.number) == [1, 1, 1, 2, 2, 3, 3, 4, 4])
        #expect(await words.count(of: notebook).map { [$0.pages, $0.read] } == [5, 5])

        // And at the next launch, from what was kept, with each line's kind.
        let relaunched = PageIndex(space: store.space, reader: PageReader(recognizer: Lines(words: []), pdf: PDFLines()))
        #expect(await relaunched.find(query, in: notebook, .places) == places)

        // Read by another reader, it is read again, and found meanwhile.
        await relaunched.read(with: PageReader(recognizer: Lines(words: ["now it diverges"]), pdf: PDFLines(), languages: [Locale.Language(identifier: "es")]))
        #expect(await relaunched.find(query, in: notebook, .places)?.unread == 5)
        #expect(await relaunched.find(query, in: notebook, .places)?.matches.count == 9)
        #expect(await relaunched.read(notebook))
        #expect(await relaunched.find(query, in: notebook, .places)?.matches.map(\.kind) == [.typed])
    }

    @Test("A search cancelled gives nothing, and one of a notebook that is not there gives nothing")
    func cancelled() async throws {
        let scratch = try Scratch("find-cancel")
        let store = try await NotebookStore.create(at: scratch.notebookURL, index: Fixture.index(pages: 2))
        let words = PageIndex(space: store.space, reader: PageReader(recognizer: Lines(words: []), pdf: PDFLines()))
        let notebook = ReadableNotebook.closed(store.notebookID, in: store.space), query = try #require(FindQuery("word"))
        let search = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await words.find(query, in: notebook, .places)
        }
        #expect(await search.value == nil)
        #expect(await words.find(query, in: .closed(NotebookID(), in: store.space), .places) == nil)
    }

    // MARK: How long

    /// 400 notebooks of 20 written pages and 8 PDFs of 1,000, which is more
    /// than a person has. `TN_BENCH=1` runs it; the numbers are printed.
    @Test("A large library is looked through", .enabled(if: ProcessInfo.processInfo.environment["TN_BENCH"] != nil))
    func large() async throws {
        let vocabulary = (0..<4000).map { n -> String in
            let letters = (0..<(3 + n % 8)).map { m -> UInt8 in
                let mixed = n * 31 + m * 17 + n / (7 + m)
                return UInt8(97 + mixed % 26)
            }
            return String(decoding: letters, as: UTF8.self)
        }
        func page(_ seed: Int, lines: Int, kind: PageLine.Kind) -> [PageLine] {
            (0..<lines).map { n -> PageLine in
                let words = (0..<9).map { m -> String in vocabulary[(seed * 131 + n * 37 + m * 911) % vocabulary.count] }
                let end = seed % 97 == 0 && n == 3 ? " converges" : ""
                return PageLine(text: words.joined(separator: " ") + end, region: PageRect(x: 40, y: Double(n) * 20, width: 500, height: 16), kind: kind)
            }
        }
        let clock = ContinuousClock()
        var notebooks: [FoldedText] = []
        let folding = clock.measure {
            for n in 0..<400 { notebooks.append(FoldedText((0..<20).map { page(n * 20 + $0, lines: 16, kind: .handwriting) })) }
            for n in 0..<8 { notebooks.append(FoldedText((0..<1000).map { page(9000 + n * 1000 + $0, lines: 40, kind: .pdf) })) }
        }
        let bytes = notebooks.reduce(0) { $0 + $1.size }
        print("FIND library folded in \(folding), \(bytes / 1_048_576) MB for 16,000 pages")
        for typed in ["co", "con", "conv", "converge", "nothing like it", "converges \(vocabulary[12])"] {
            guard let query = FindQuery(typed) else { continue }
            var hits = 0
            let time = clock.measure { hits = notebooks.reduce(0) { $0 + $1.hits(for: query).count } }
            print("FIND \"\(typed)\" \(time) for \(hits) places")
            #expect(time < .seconds(2))
        }
    }
}

/// Which reader reads a page's ink, and what each is asked.
@Suite("Page reader: strokes first, and the picture where they leave something")
struct PageReaderTests {
    private final class Eyes: TextRecognizing {
        private let state = Mutex<(lines: [PageLine], looks: [PageRect])>(([], []))
        init(_ lines: [PageLine] = []) { state.withLock { $0.lines = lines } }
        var looks: [PageRect] { state.withLock { $0.looks } }
        func lines(in picture: CGImage, showing region: PageRect) async throws -> [PageLine] {
            state.withLock { $0.looks.append(region); return $0.lines }
        }
    }
    private final class Hand: StrokeReading {
        let version = "1"
        let knowsEveryLanguage: Bool
        let answer: @Sendable (Ink) -> StrokeReadout
        private let asked = Mutex<[Ink]>([])
        var inks: [Ink] { asked.withLock { $0 } }
        init(knowsEveryLanguage: Bool = true, _ answer: @escaping @Sendable (Ink) -> StrokeReadout) {
            self.knowsEveryLanguage = knowsEveryLanguage
            self.answer = answer
        }
        func read(_ ink: Ink, lines: [[StrokeID]]) async throws -> StrokeReadout {
            asked.withLock { $0.append(ink) }
            let said = answer(ink)
            return StrokeReadout(given: lines.map { _ in nil }, lines: said.lines, unread: said.unread)
        }
    }
    private struct NoAssets: AssetReading {
        func readAsset(_ ref: AssetRef) async throws(FormatFault) -> Data { throw .invalidWrite("no assets") }
    }
    private struct NoPDF: PDFTextReading {
        func lines(ofPage index: Int, in data: Data, asset: AssetRef, filling geometry: PageGeometry) async -> [PageLine] { [] }
    }

    private static func at(_ text: String, y: Double = 100, x: Double = 50, others: [String] = []) -> PageLine {
        PageLine(text: text, region: PageRect(x: x, y: y, width: 200, height: 20), others: others)
    }

    private func read(_ ink: Ink, eyes: Eyes, hand: Hand?, geometry: PageGeometry = .letter, layers: [Layer] = []) async throws -> [PageLine] {
        try await PageReader(recognizer: eyes, pdf: NoPDF(), strokes: hand).lines(
            geometry: geometry, paper: .drawn(.blank), layers: layers, ink: ink, assets: NoAssets(), renderer: Renderer(assets: NoAssets())
        )
    }

    @Test("With every stroke read no picture is made; without a stroke reader the picture is what is read")
    func strokesFirst() async throws {
        let ink = TestInk.drawing(strokes: 4)
        let eyes = Eyes([Self.at("seen")])
        let hand = Hand { _ in StrokeReadout(lines: [.init(Self.at("written"))], unread: 2) }
        #expect(try await read(ink, eyes: eyes, hand: hand).map(\.text) == ["written"])
        #expect(eyes.looks.isEmpty && hand.inks.count == 1)
        #expect(try await read(ink, eyes: eyes, hand: nil).map(\.text) == ["seen"])
        #expect(eyes.looks.count == 1)
    }

    @Test("The picture is looked at when the strokes give nothing, leave much, or are in a language they don't know")
    func fallback() async throws {
        let ink = TestInk.drawing(strokes: 10)
        let nothing = Hand { _ in StrokeReadout(lines: [], unread: 10) }
        #expect(try await read(ink, eyes: Eyes([Self.at("seen")]), hand: nothing).map(\.text) == ["seen"])
        let some = Hand { _ in StrokeReadout(lines: [.init(Self.at("written"))], unread: 7) }
        #expect(try await read(ink, eyes: Eyes([Self.at("other word"), Self.at("below", y: 300)]), hand: some).map(\.text) == ["written", "below"])
        let foreign = Hand(knowsEveryLanguage: false) { _ in StrokeReadout(lines: [.init(Self.at("nprbet")), .init(Self.at("hello", y: 200))], unread: 0) }
        #expect(try await read(ink, eyes: Eyes([Self.at("привет"), Self.at("hallo", y: 200)]), hand: foreign).map(\.text) == ["привет", "hello"])
    }

    @Test("A line taken for a formula is what the picture says, and is still found by the formula")
    func formula() async throws {
        let hand = Hand { _ in
            StrokeReadout(lines: [.init(Self.at("so f(x)=2x"), isFormula: true), .init(Self.at("which is a line", y: 200))], unread: 0)
        }
        let lines = try await read(TestInk.drawing(strokes: 3), eyes: Eyes([Self.at("so f(x) = 2x"), Self.at("which is a tine", y: 200)]), hand: hand)
        #expect(lines.map(\.text) == ["so f(x) = 2x", "which is a line"] && lines[0].others == ["so f(x)=2x"])
        #expect(lines.allSatisfy { $0.kind == .handwriting })
    }

    @Test("The highlighter is not writing, and a page of nothing else is not read")
    func highlighter() async throws {
        let marker = TestInk.line(from: CGPoint(x: 20, y: 20), to: CGPoint(x: 200, y: 20), kind: .highlighter)
        let hand = Hand { ink in StrokeReadout(lines: [.init(Self.at("\(ink.strokes.count)"))], unread: 0) }, eyes = Eyes()
        #expect(try await read(Ink(strokes: [marker]), eyes: eyes, hand: hand).isEmpty)
        #expect(hand.inks.isEmpty && eyes.looks.isEmpty)
        #expect(try await read(Ink(strokes: TestInk.drawing(strokes: 3).strokes + [marker]), eyes: eyes, hand: hand).map(\.text) == ["3"])
    }

    @Test("A board is read round each clump of its writing, and never across the whole of it")
    func boards() async throws {
        func clump(_ x: Double, _ y: Double, size: Double) -> [InkStroke] {
            (0..<12).map { n in TestInk.line(from: CGPoint(x: x + Double(n) * size, y: y), to: CGPoint(x: x + Double(n) * size, y: y + size)) }
        }
        let near = clump(-300, -200, size: 14), far = clump(90_000, 40_000, size: 140)
        let arrow = TestInk.line(from: CGPoint(x: -200, y: -150), to: CGPoint(x: 90_000, y: 40_000))
        let hand = Hand { _ in StrokeReadout(lines: [], unread: 12) }
        let eyes = Eyes([Self.at("word")])
        _ = try await read(Ink(strokes: near + [arrow] + far), eyes: eyes, hand: hand, geometry: .board)
        #expect(hand.inks.map(\.strokes.count).sorted() == [12, 12])
        #expect(eyes.looks.count == 2 && eyes.looks.allSatisfy { $0.width < 3000 }, "\(eyes.looks)")
    }
}
