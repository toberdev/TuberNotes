import CoreGraphics
import Foundation
import Synchronization
import Testing
@testable import TNFormat
@testable import TNLibrary
@testable import TNModel
@testable import TNNotebook
@testable import TNRender

/// A recognizer that reads the same lines off every picture, and counts.
private final class ScriptedRecognizer: TextRecognizing {
    private let state: Mutex<(lines: [PageLine], reads: Int, isFailing: Bool)>
    private let delay: Duration

    init(_ words: [String], delay: Duration = .zero) {
        state = Mutex((Self.lines(words), 0, false))
        self.delay = delay
    }

    static func lines(_ words: [String]) -> [PageLine] {
        words.enumerated().map { PageLine(text: $1, region: PageRect(x: 50, y: 200 + Double($0) * 20, width: 300, height: 16)) }
    }

    var reads: Int { state.withLock { $0.reads } }
    func say(_ words: [String]) { state.withLock { $0.lines = Self.lines(words) } }
    func fail(_ isFailing: Bool) { state.withLock { $0.isFailing = isFailing } }

    func lines(in picture: CGImage, showing region: PageRect) async throws -> [PageLine] {
        try await Task.sleep(for: delay)
        return try state.withLock {
            $0.reads += 1
            if $0.isFailing { throw PageReadingFault.unreadable }
            return $0.lines
        }
    }
}

/// PDFs with no text in them, as scans are.
private struct NoPDFText: PDFTextReading {
    func lines(ofPage index: Int, in data: Data, asset: AssetRef, filling geometry: PageGeometry) async -> [PageLine] { [] }
}

private func pageIndex(_ store: NotebookStore, _ recognizer: any TextRecognizing) -> PageIndex {
    PageIndex(space: store.space, reader: PageReader(recognizer: recognizer, pdf: NoPDFText()))
}

extension NotebookStore {
    /// One page saved with `ink` and `layers`.
    fileprivate func put(_ ink: Ink, _ layers: [Layer] = [], on page: PageID, index: NotebookIndex) async throws {
        let report = try await save(SaveBatch(index: index, indexChanged: false, pages: [
            PageWrite(file: PageFile(pageID: page, hasInk: true, layers: layers.map(\.id)), ink: .archive(ink.dataRepresentation()), layerFiles: layers),
        ]))
        try #require(report.refusals.isEmpty)
    }

    fileprivate var closed: ReadableNotebook { .closed(notebookID, in: space) }

    fileprivate func texts(_ index: PageIndex) async throws -> [[String]] {
        var texts: [[String]] = []
        for page in try await closed.pages() { texts.append(try await index.lines(on: page, of: closed).map(\.text)) }
        return texts
    }
}

@Suite("Page index: a page is read once, and again when it is another")
struct PageIndexTests {
    @Test("Typed words and handwriting are read, in order down the page; the assistant's notes, links and highlights are not")
    func whatIsRead() async throws {
        let scratch = try Scratch("index-read")
        let index = Fixture.index(pages: 3)
        let store = try await NotebookStore.create(at: scratch.notebookURL, index: index)
        let above = textLayer("Chain rule", rect: PageRect(x: 40, y: 40, width: 300, height: 40), size: 16)
        let below = textLayer("Homework", rect: PageRect(x: 40, y: 600, width: 300, height: 40), size: 16)
        try await store.put(TestInk.drawing(strokes: 2), [below, above, Fixture.noteLayer(), Fixture.linkLayer(to: index.pageIDs[0])], on: index.pageIDs[0], index: index)
        let highlight = TestInk.line(from: CGPoint(x: 20, y: 20), to: CGPoint(x: 200, y: 20), kind: .highlighter)
        try await store.put(Ink(strokes: [highlight]), [Fixture.noteLayer()], on: index.pageIDs[1], index: index)

        let recognizer = ScriptedRecognizer(["dy/dx is", "f'(g(x)) g'(x)"])
        let words = pageIndex(store, recognizer)
        let texts = try await store.texts(words)
        #expect(texts == [["Chain rule", "dy/dx is", "f'(g(x)) g'(x)", "Homework"], [], []])
        #expect(recognizer.reads == 1, "a page with nothing written or pictured on it is not recognized")

        let first = try await words.lines(on: try await store.closed.pages()[0], of: store.closed)[0]
        #expect(first.region.x == 40 && first.region.y >= 40 && first.region.y < 50 && first.region.height < 30, "a typed line is where it is drawn: \(first.region)")
    }

    @Test("A page is read once; a stroke, a word or an eraser has it read again, and a note does not")
    func invalidation() async throws {
        let scratch = try Scratch("index-stale")
        let index = Fixture.index(pages: 2)
        let page = index.pageIDs[0], other = index.pageIDs[1]
        let store = try await NotebookStore.create(at: scratch.notebookURL, index: index)
        let ink = TestInk.drawing(strokes: 2)
        try await store.put(ink, on: page, index: index)
        try await store.put(TestInk.drawing(strokes: 2), on: other, index: index)
        let recognizer = ScriptedRecognizer(["before"])
        let words = pageIndex(store, recognizer)
        #expect(try await store.texts(words) == [["before"], ["before"]])
        #expect(try await store.texts(words) == [["before"], ["before"]])
        #expect(recognizer.reads == 2)

        // Saved again as it was, with a note on it: another save, the same words.
        try await store.put(ink, [Fixture.noteLayer()], on: page, index: index)
        #expect(try await store.texts(words) == [["before"], ["before"]])
        #expect(recognizer.reads == 2)

        recognizer.say(["after"])
        try await store.put(Ink(strokes: ink.strokes + TestInk.drawing(strokes: 1, seed: 80).strokes), on: page, index: index)
        #expect(try await store.texts(words) == [["after"], ["before"]], "only the page that changed is read again")
        #expect(recognizer.reads == 3)

        let erased = TestInk.erased(ink.strokes[0], along: [CGPoint(x: 30, y: 0), CGPoint(x: 30, y: 30)], radius: 6)
        try await store.put(Ink(strokes: [erased, ink.strokes[1]]), on: page, index: index)
        _ = try await store.texts(words)
        #expect(recognizer.reads == 4, "part of a stroke gone is another page")
    }

    @Test("A page another device changed earlier than this one's last save is read again, and its cover is another")
    func fromAnotherDevice() async throws {
        let scratch = try Scratch("index-synced")
        let index = Fixture.index(pages: 2)
        let there = try await NotebookStore.create(at: scratch.notebookURL, index: index)
        // Each page has strokes of its own: a stroke is on one page.
        let inks = index.pageIDs.map { _ in TestInk.drawing(strokes: 2) }
        for (page, ink) in zip(index.pageIDs, inks) { try await there.put(ink, on: page, index: index) }
        let here = NotebookStore(space: try SpaceStore(base: scratch.root.appendingPathComponent("Here", isDirectory: true)), notebookID: index.notebookID)
        func send() async throws -> Int {
            let scope = index.notebookID.raw
            try await there.space.seal(scope, limit: 1 << 20, repackAt: 100)
            var packs: [Data] = []
            for pack in try await there.space.packs(of: scope) { packs.append(try await there.space.pack(pack, of: scope)) }
            return try await here.space.ingest(packs)
        }
        #expect(try await send() > 0)

        // A stroke there, and then one here.
        let more = inks.map { Ink(strokes: $0.strokes + TestInk.drawing(strokes: 1, seed: 80).strokes) }
        try await there.put(more[0], on: index.pageIDs[0], index: index)
        try await Task.sleep(for: .milliseconds(5))
        try await here.put(more[1], on: index.pageIDs[1], index: index)
        let recognizer = ScriptedRecognizer(["before"])
        let words = pageIndex(here, recognizer)
        #expect(try await here.texts(words) == [["before"], ["before"]])
        let last = try #require(try await here.space.lastSave(of: index.notebookID))

        #expect(try await send() == 1)
        let now = try #require(try await here.space.lastSave(of: index.notebookID))
        #expect(now.time == last.time && now.mark != last.mark)
        recognizer.say(["after"])
        #expect(try await here.texts(words) == [["after"], ["before"]])
        #expect(recognizer.reads == 3)
    }

    @Test("What was read is there at the next launch, one that does not read is read again, and it goes with its notebook")
    func kept() async throws {
        let scratch = try Scratch("index-kept")
        let index = Fixture.index(pages: 2)
        let store = try await NotebookStore.create(at: scratch.notebookURL, index: index)
        let key = SpaceStore.AskKey.pages(store.notebookID)
        try await store.put(TestInk.drawing(strokes: 2), on: index.pageIDs[0], index: index)
        let recognizer = ScriptedRecognizer(["Kreb\u{2019}s cycle", "two\nlines"])
        let read = try await store.texts(pageIndex(store, recognizer))
        #expect(read == [["Kreb\u{2019}s cycle", "two lines"], []])

        let relaunched = pageIndex(store, recognizer)
        #expect(try await store.texts(relaunched) == read)
        #expect(recognizer.reads == 1)

        for broken in ["{", #"{"pages":[{"boxes":[1],"id":"\#(index.pageIDs[0])","revision":"1","text":"a"}]}"#] {
            let before = recognizer.reads
            try await store.space.setLocalForTest(key, Data(broken.utf8))
            #expect(try await store.texts(pageIndex(store, recognizer)) == read)
            #expect(recognizer.reads == before + 1)
        }

        #expect(await store.space.localValue(key) != nil)
        try await store.space.dropNotebook(store.notebookID)
        #expect(await store.space.localValue(key) == nil)
        try await store.space.setPageWords(Data("{}".utf8), of: store.notebookID)
        #expect(await store.space.localValue(key) == nil, "words read while it was deleted are not kept")
    }

    @Test("A search reads what is missing, says what it had no time for, and says when a page does not read")
    func searching() async throws {
        let scratch = try Scratch("index-search")
        let index = Fixture.index(pages: 4)
        let store = try await NotebookStore.create(at: scratch.notebookURL, index: index)
        for page in index.pageIDs { try await store.put(TestInk.drawing(strokes: 1), on: page, index: index) }
        let recognizer = ScriptedRecognizer(["osmosis"], delay: .milliseconds(20))
        let words = pageIndex(store, recognizer)

        let hurried = await words.search("osmosis", in: [store.closed], within: .zero)
        #expect(hurried.hits.isEmpty && !hurried.isComplete)
        let whole = await words.search("osmosis", in: [store.closed], within: .seconds(30))
        #expect(whole.hits.map(\.number) == [1, 2, 3, 4] && whole.isComplete)
        let again = await words.search("osmosis", in: [store.closed], within: .zero)
        #expect(again.hits.count == 4 && again.isComplete, "with every page read, no time is needed")
        #expect(recognizer.reads == 4)

        try await store.space.breakPage(index.pageIDs[2], of: store.notebookID)
        let broken = await words.search("osmosis", in: [store.closed], within: .seconds(30))
        #expect(!broken.isComplete)
        #expect(broken.hits.count == 4, "a page is still found by what it said")
        let missing = await words.search("osmosis", in: [.closed(NotebookID(), in: store.space)], within: .zero)
        #expect(missing.hits.isEmpty && !missing.isComplete)
    }

    @Test("Reading ahead stops when it is cancelled, and keeps what it had read")
    func cancelling() async throws {
        let scratch = try Scratch("index-cancel")
        let index = Fixture.index(pages: 40)
        let store = try await NotebookStore.create(at: scratch.notebookURL, index: index)
        for page in index.pageIDs { try await store.put(TestInk.drawing(strokes: 1), on: page, index: index) }
        let recognizer = ScriptedRecognizer(["word"], delay: .milliseconds(30))
        let words = pageIndex(store, recognizer)
        let reading = Task { await words.read(store.closed) }
        try await waitUntil { recognizer.reads >= 2 }
        reading.cancel()
        #expect(await reading.value == false)
        let reads = recognizer.reads
        #expect(reads < 40)
        try await Task.sleep(for: .milliseconds(100))
        #expect(recognizer.reads == reads)
        let kept = try #require(await store.space.localValue(SpaceStore.AskKey.pages(store.notebookID)))
        let pages = try #require(try jsonObject(kept)["pages"] as? [Any])
        // The page being read as it was cancelled may be let go.
        #expect(pages.count == reads || pages.count == reads - 1)
    }

    @Test("The system's recognizer reads a typed page off its picture, each line where it is")
    func recognizing() async throws {
        let layers = [
            textLayer("Photosynthesis happens in leaves", rect: PageRect(x: 60, y: 100, width: 500, height: 40), size: 24),
            textLayer("Energy comes from sunlight", rect: PageRect(x: 60, y: 400, width: 500, height: 40), size: 24),
        ]
        struct NoAssets: AssetReading {
            func readAsset(_ ref: AssetRef) async throws(FormatFault) -> Data { throw .invalidWrite("no assets") }
        }
        let picture = try #require(await Renderer(assets: NoAssets()).reading(geometry: .letter, paper: .drawn(.blank), layers: layers, ink: Ink()))
        let lines = try await TextRecognizer().lines(in: picture, showing: PageRect(x: 0, y: 0, width: 612, height: 792))
        #expect(lines.map(\.text) == ["Photosynthesis happens in leaves", "Energy comes from sunlight"])
        let regions = lines.map(\.region)
        try #require(regions.count == 2)
        #expect(abs(regions[0].x - 60) < 8 && regions[0].y > 95 && regions[0].y + regions[0].height < 145)
        #expect(regions[1].y > 395 && regions[1].y + regions[1].height < 445)
    }

    @Test("A page whose picture doesn't read is an error, and is not kept as a page with no words")
    func failing() async throws {
        let scratch = try Scratch("index-fail")
        let index = Fixture.index(pages: 1)
        let store = try await NotebookStore.create(at: scratch.notebookURL, index: index)
        try await store.put(TestInk.drawing(strokes: 1), on: index.pageIDs[0], index: index)
        let recognizer = ScriptedRecognizer(["word"])
        recognizer.fail(true)
        let words = pageIndex(store, recognizer)
        await #expect(throws: PageReadingFault.unreadable) { try await store.texts(words) }
        recognizer.fail(false)
        #expect(try await store.texts(words) == [["word"]])
    }
}

@Suite("Page search: the passages that answer a question's words")
struct PageSearchTests {
    private let notebook = NotebookID()

    private func page(_ number: Int, _ lines: [String]) -> PageSearch.Page {
        PageSearch.Page(notebook: notebook, page: PageID(), number: number, lines: lines.enumerated().map {
            PageLine(text: $1, region: PageRect(x: 50, y: 100 + Double($0) * 20, width: 200, height: 16))
        })
    }

    private func numbers(_ query: String, _ pages: [PageSearch.Page]) async -> [Int] {
        await PageSearch.hits(for: query, in: pages).map(\.number)
    }

    @Test("A word is found by its case, accents, stem and start, and with one letter misread", arguments: [
        ("Résumé", "resume"), ("hopital's", "L'Hôpital\u{2019}s rule"), ("derivative", "find the derivatives"),
        ("deriving", "derived from"), ("integr", "Integrals"), ("integration", "the integral"),
        ("mitochondria", "mitochondrla"), ("photosynthesis", "photosynthsis"), ("theorem", "theroem"),
        ("modern", "modem"), ("limit", "1imit"), ("studies", "study"), ("光合作用", "什么是光合作用"),
    ])
    func finding(asked: String, written: String) async {
        #expect(await numbers(asked, [page(1, ["something else"]), page(2, [written])]) == [2])
    }

    @Test("A word that is another word is not found", arguments: [
        ("cat", "cut"), ("1789", "1798"), ("water", "later"), ("interest", "interface"), ("x", "y"), ("5", "s"),
    ])
    func notFinding(asked: String, written: String) async {
        #expect(await numbers(asked, [page(1, [written])]).isEmpty)
    }

    @Test("More of the words beat fewer, rare words beat common ones, and close ones beat those far apart")
    func ranking() async {
        #expect(await numbers("chain rule", [page(1, ["the rule of law"]), page(2, ["the chain rule"])]).first == 2)
        let cells = (1...6).map { page($0, ["the cell wall"]) } + [page(7, ["osmosis in roots"])]
        #expect(await numbers("cell osmosis", cells).first == 7)
        let apart = page(1, ["chain of events and some more words besides", "that go on for a while before a rule"])
        #expect(await numbers("chain rule", [apart, page(2, ["chain rule"])]) == [2, 1])
        // An exact word beats one that is only like it.
        #expect(await numbers("integral", [page(1, ["integration"]), page(2, ["integral"])]).first == 2)
    }

    @Test("A passage is its lines and the line either side, and its region is around them")
    func passages() async throws {
        let lines = ["one", "two", "the krebs cycle", "makes ATP", "five", "six"]
        let hits = await PageSearch.hits(for: "What is the Krebs cycle?", in: [page(3, lines)])
        let hit = try #require(hits.first)
        #expect(hits.count == 1)
        #expect(hit.passage == "two\nthe krebs cycle\nmakes ATP")
        #expect(hit.region == PageRect(x: 50, y: 120, width: 200, height: 56))

        // A line in another part of the page is not a neighbour.
        let far = PageSearch.Page(notebook: notebook, page: PageID(), number: 1, lines: [
            PageLine(text: "margin", region: PageRect(x: 500, y: 90, width: 50, height: 16)),
            PageLine(text: "krebs", region: PageRect(x: 50, y: 100, width: 50, height: 16)),
            PageLine(text: "footer", region: PageRect(x: 50, y: 700, width: 50, height: 16)),
        ])
        #expect(await PageSearch.hits(for: "krebs", in: [far]).map(\.passage) == ["krebs"])
    }

    @Test("Nothing asked and nothing there are no hits, and a page gives two passages at most")
    func bounds() async {
        #expect(await numbers(" ?! ", [page(1, ["word"])]).isEmpty)
        #expect(await numbers("word", []).isEmpty)
        #expect(await numbers("the", [page(1, ["the end"])]) == [1], "a query of nothing but small words looks for them")
        let long = page(1, (0..<40).map { $0 % 10 == 0 ? "enzyme" : "line \($0)" })
        #expect(await numbers("enzyme", [long]).count == 2)
        #expect(await numbers("enzyme", (1...50).map { page($0, ["enzyme"]) }) == Array(1...20))
    }
}
