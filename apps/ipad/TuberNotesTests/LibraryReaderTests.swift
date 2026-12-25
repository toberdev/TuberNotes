import CoreGraphics
import CoreText
import Foundation
import PDFKit
import Synchronization
import Testing
@testable import TNAssistant
@testable import TNEditor
@testable import TNFormat
@testable import TNLibrary
@testable import TNModel
@testable import TNNotebook
@testable import TNRender
@testable import TuberNotes

/// Reads "stroke" off every picture, and counts.
final class CountingRecognizer: TextRecognizing {
    private let count = Mutex(0)
    var reads: Int { count.withLock { $0 } }

    func lines(in picture: CGImage, showing region: PageRect) async throws -> [PageLine] {
        count.withLock { $0 += 1 }
        return [PageLine(text: "stroke", region: PageRect(x: 10, y: 300, width: 80, height: 20))]
    }
}

/// A library of its own, and the editors open over it.
@MainActor final class LibraryBench {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("tn-reader-\(UUID().uuidString)", isDirectory: true)
    let library: Library
    let recognizer = CountingRecognizer()
    var editors: [NotebookID: EditorViewModel] = [:]
    private(set) lazy var reader = LibraryReader(library: library, reader: PageReader(recognizer: recognizer, pdf: PDFWords())) { [weak self] in
        self?.editors[$0]
    }

    init() throws { library = Library(store: try LibraryStore(base: root)) }
    deinit { try? FileManager.default.removeItem(at: root) }

    /// A notebook of `pages` pages, each with the text at its place.
    func add(_ name: String, in folder: String = "", _ pages: [[Layer]]) async throws -> NotebookID {
        let item = try await library.store.createNotebook(named: name, in: folder)
        let id = try #require(item.notebookID)
        let store = NotebookStore(space: library.store.space, notebookID: id)
        let first = try await store.load().index
        let index = first.withPages(first.pages + pages.dropFirst().map { _ in PageRecord(id: PageID(), geometry: .letter, paper: .drawn(.blank)) })
        let report = try await store.save(SaveBatch(index: index, indexChanged: true, pages: zip(index.pageIDs, pages).map { page, layers in
            PageWrite(file: PageFile(pageID: page, hasInk: false, layers: layers.map(\.id)), ink: .unchanged, layerFiles: layers)
        }))
        try #require(report.refusals.isEmpty)
        return id
    }

    func open(_ path: String) async throws -> (EditorViewModel, Notebook) {
        guard case .opened(let notebook) = await library.checkout(path) else { throw LibraryError.itemNotFound(path) }
        struct NoPalette: ToolPaletteStore {
            func load() -> ToolPaletteRecord? { nil }
            func save(_ record: ToolPaletteRecord) {}
        }
        let editor = EditorViewModel(
            notebook: notebook, palette: ToolPalette(store: NoPalette()), theme: .macaron, pages: .matchApp
        ) { _ in }
        editors[notebook.notebookID] = editor
        return (editor, notebook)
    }
}

@Suite("The library reader: what the assistant's tools read")
@MainActor
struct LibraryReaderTests {
    private typealias Bench = LibraryBench

    private func text(_ words: String, y: Double = 40) -> Layer {
        Layer(id: LayerID(), transform: .identity, payload: .text(TextLayer(
            rect: PageRect(x: 40, y: y, width: 400, height: 30), runs: [TextRun(string: words, style: .body)], alignment: .leading
        )))
    }

    private let note = Layer(id: LayerID(), transform: .identity, payload: .note(NoteLayer(
        rect: PageRect(x: 320, y: 100, width: 140, height: 16), anchor: PageRect(x: 72, y: 96, width: 240, height: 28), text: "a remark"
    )))

    @Test("Every notebook is listed with its folder and pages, and one in the trash is not")
    func listing() async throws {
        let bench = try Bench()
        _ = try await bench.library.store.createFolder(named: "Chem", in: "")
        let acids = try await bench.add("Acids", in: "Chem", [[], [], []])
        let old = try await bench.add("Old", [[text("acid")]])
        #expect(await bench.reader.notebooks().map(\.name) == ["Acids", "Old"])
        _ = try await bench.library.trash(at: "Old.tubernotes")
        let entries = await bench.reader.notebooks()
        let entry = try #require(entries.first)
        #expect(entries.count == 1 && entry.id == acids && entry.folder == "Chem" && entry.pageCount == 3)
        #expect(await bench.reader.search("acid", in: [old]).hits.isEmpty)
        await #expect(throws: LibraryReader.Fault.noNotebook) { try await bench.reader.text(of: old, pages: 1...1) }
    }

    @Test("A closed notebook's pages are read by number, its notes left out, and a page it lacks is refused in words")
    func closed() async throws {
        let bench = try Bench()
        let id = try await bench.add("Bio", [[text("Osmosis"), note], [text("Diffusion")]])
        let pages = try await bench.reader.text(of: id, pages: 1...9)
        #expect(pages.map(\.text) == ["Osmosis", "Diffusion"] && pages.map(\.number) == [1, 2])
        #expect(bench.library.isCheckedOut("Bio.tubernotes") == false)
        #expect(bench.recognizer.reads == 0)
        do {
            _ = try await bench.reader.text(of: id, pages: 3...4)
            Issue.record("there is no page 3")
        } catch {
            #expect("\(error)" == "Bio has 2 pages, so there is no page 3.")
        }
        let found = await bench.reader.search("osmosis", in: [id])
        let hit = try #require(found.hits.first)
        #expect(found.isComplete && found.hits.count == 1)
        #expect(hit.name == "Bio" && hit.page == pages[0].page && hit.number == 1 && hit.passage == "Osmosis")
        #expect(await bench.reader.search("remark", in: [id]).hits.isEmpty)
    }

    @Test("An open notebook is read with the ink not saved yet, and only the page that changed is read again")
    func open() async throws {
        let bench = try Bench()
        let id = try await bench.add("Open", [[text("Osmosis")], [text("Diffusion")]])
        let (editor, notebook) = try await bench.open("Open.tubernotes")
        #expect(try await bench.reader.text(of: id, pages: 1...2).map(\.text) == ["Osmosis", "Diffusion"])
        let page = notebook.pageIDs[0]
        try await waitUntil { notebook.state(of: page)?.content != nil }
        try write(on: page, of: notebook, in: editor)
        #expect(notebook.dirtyPageCount == 1)
        #expect(try await bench.reader.text(of: id, pages: 1...2).map(\.text) == ["Osmosis\nstroke", "Diffusion"])
        #expect(await bench.reader.search("stroke", in: [id]).hits.map(\.page) == [page])
        #expect(bench.recognizer.reads == 1)
        let picture = try #require(await bench.reader.picture(of: id, page: 1, region: nil, in: .claudeHighResolution))
        #expect(picture.page == page && !picture.png.isEmpty)

        #expect(await editor.close() == .clean)
        bench.library.release("Open.tubernotes")
        bench.editors = [:]
        #expect(try await bench.reader.text(of: id, pages: 1...1).map(\.text) == ["Osmosis\nstroke"])
        #expect(bench.recognizer.reads == 1, "the page as saved is the page that was read")
    }

    @Test("A picture is the size a question's is, from the region's corner, as far as the page goes")
    func pictures() async throws {
        let bench = try Bench()
        let id = try await bench.add("Pictures", [[text("Osmosis")]])
        let limits = ImageLimits.claudeHighResolution
        let whole = try #require(await bench.reader.picture(of: id, page: 1, region: nil, in: limits))
        let asked = AskTab.Picture(page: .init(id: whole.page, number: 1, geometry: .letter), region: nil).frame(in: limits)
        #expect((whole.width, whole.height) == asked.size && whole.origin == asked.origin && whole.scale == asked.scale)
        let part = try #require(await bench.reader.picture(of: id, page: 1, region: PageRect(x: 512, y: 100, width: 200, height: 50), in: limits))
        #expect(part.width == 400 && part.height == 200 && part.origin == PagePoint(x: 512, y: 100) && part.scale == 4)
        #expect(await bench.reader.picture(of: id, page: 1, region: PageRect(x: 700, y: 0, width: 50, height: 50), in: limits) == nil)
        #expect(await bench.reader.picture(of: id, page: 2, region: nil, in: limits) == nil)
        #expect(await bench.reader.picture(of: NotebookID(), page: 1, region: nil, in: limits) == nil)
    }

    @Test("A PDF page's text is read from the PDF, each line where the page draws it, turned pages too", arguments: [0, 90])
    func pdfText(rotation: Int) async throws {
        let words = "Newton published the Principia in 1687"
        let output = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 400, height: 600)
        let consumer = try #require(CGDataConsumer(data: output))
        let context = try #require(CGContext(consumer: consumer, mediaBox: &box, nil))
        context.beginPage(mediaBox: &box)
        let font = CTFontCreateWithName("Helvetica" as CFString, 16, nil)
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: words, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font]))
        context.textPosition = CGPoint(x: 40, y: 500)
        CTLineDraw(line, context)
        context.endPage()
        context.closePDF()
        var data = output as Data
        if rotation != 0 {
            let document = try #require(PDFDocument(data: data))
            document.page(at: 0)?.rotation = rotation
            data = try #require(document.dataRepresentation())
        }
        let geometry = rotation == 0 ? PageGeometry(width: 800, height: 1200) : PageGeometry(width: 1200, height: 800)
        let lines = await PDFWords().lines(ofPage: 0, in: data, asset: AssetRef(id: AssetID(), format: .pdf), filling: geometry)
        let read = try #require(lines.first)
        #expect(lines.count == 1 && read.text.trimmingCharacters(in: .whitespacesAndNewlines) == words)
        // 40 across and 100 down at two to one; a quarter turn puts the top at the trailing edge.
        if rotation == 0 {
            #expect(abs(read.region.x - 80) < 6 && read.region.y > 150 && read.region.y + read.region.height < 220, "\(read.region)")
        } else {
            #expect(abs(read.region.y - 80) < 6 && read.region.x > 980 && read.region.x + read.region.width < 1050, "\(read.region)")
        }
    }

    private func write(on page: PageID, of notebook: Notebook, in editor: EditorViewModel) throws {
        try Bench.write(on: page, of: notebook, in: editor)
    }
}

extension LibraryBench {
    /// A stroke more on the page, unsaved, in custody and on the canvas.
    static func write(on page: PageID, of notebook: Notebook, in editor: EditorViewModel) throws {
        try notebook.pasteStrokes(Ink(strokes: [stroke()]), on: page, centredOn: PagePoint(x: 200, y: 300))
        editor.binding.drain()
    }

    private static func stroke() -> InkStroke {
        var pen = InkEngine.defaults(.ball, color: RGBA8(red: 0, green: 0, blue: 0, alpha: 255))
        pen.stabilization = 0
        let samples = (0..<8).map { (n: Int) -> StrokeSample in
            StrokeSample(t: UInt32(n * 8), x: Int32(1024 * (60 + n * 10)), y: 1024 * 300, force: 32768, altitude: 16384, azimuth: 0, roll: 0)
        }
        return InkStroke(id: StrokeID(), pen: pen, brushVersion: InkEngine.brushVersion, created: 0, transform: .identity, samples: samples, mask: [])
    }
}

@Suite("Chats and memories as the space keeps them")
struct SpaceArchiveTests {
    private func space() throws -> (URL, SpaceStore) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("tn-archive-\(UUID().uuidString)", isDirectory: true)
        return (root, try SpaceStore(base: root))
    }

    private func chat(_ title: String, updated: Double, _ questions: [String]) -> AskChat {
        let source = AskSource(number: 1, notebook: NotebookID(), name: "Bio", page: PageID(), pageNumber: 2, region: PageRect(x: 1, y: 2, width: 3, height: 4))
        return AskChat(
            id: UUID(), title: title, created: Date(timeIntervalSince1970: 1_700_000_000), updated: Date(timeIntervalSince1970: 1_700_000_000 + updated),
            turns: questions.map { question in
                AskChat.Turn(
                    question: question, attachments: [AskAttachment(title: "Page 2")], model: "Opus", provider: .claude,
                    parts: [
                        .words("Water moves."),
                        .card(.quiz(.init(title: "Osmosis", questions: [.init(ask: "Which way?", choices: ["In", "Out"], answer: 0, why: "It does.", source: nil)]))),
                    ],
                    steps: [
                        AskStep(id: "a", kind: .read, doing: "Reading", did: "Read", state: .done, sources: [source]),
                        AskStep(id: "b", kind: .write, doing: "Adding", did: "Added", state: .asking(AskProposal(title: "Add a page?"))),
                        AskStep(id: "c", kind: .look, doing: "Looking", did: "Looked", state: .failed("No such page.")),
                    ],
                    seconds: nil, isWhole: true, links: nil
                )
            }
        )
    }

    @Test("A chat is saved, listed newest first, saved over, and deleted with its words")
    func chats() async throws {
        let (root, space) = try space()
        defer { try? FileManager.default.removeItem(at: root) }
        let archive = SpaceArchive(store: space)
        #expect(await archive.chats().isEmpty)
        let first = chat("Osmosis", updated: 10, ["What is\n osmosis?", "And diffusion?"])
        var second = chat("Acids", updated: 5, ["What is an acid?"])
        try await archive.save(first)
        try await archive.save(second)
        #expect(await archive.chats().map(\.title) == ["Osmosis", "Acids"])
        #expect(await archive.chats().first?.preview == "What is osmosis? \u{00B7} And diffusion?")
        #expect(await archive.chat(first.id) == first)

        second.updated = Date(timeIntervalSince1970: 1_700_000_100)
        second.title = "Acids and bases"
        try await archive.save(second)
        #expect(await SpaceArchive(store: space).chats().map(\.title) == ["Acids and bases", "Osmosis"])

        try await archive.removeChat(first.id)
        #expect(await archive.chats().map(\.id) == [second.id])
        #expect(await archive.chat(first.id) == nil)
        #expect(await space.localValue(SpaceStore.AskKey.chat(first.id)) == nil)
        try await archive.removeChat(first.id)
        #expect(await archive.chats().count == 1)
    }

    @Test("Chats saved at once are all listed")
    func together() async throws {
        let (root, space) = try space()
        defer { try? FileManager.default.removeItem(at: root) }
        let archive = SpaceArchive(store: space)
        let all = (0..<20).map { chat("Chat \($0)", updated: Double($0), ["q"]) }
        try await withThrowingTaskGroup(of: Void.self) { group in
            for chat in all { group.addTask { try await archive.save(chat) } }
            try await group.waitForAll()
        }
        #expect(await archive.chats().map(\.id) == all.reversed().map(\.id))
    }

    @Test("Memories come back as they were kept, and an empty list is an empty list")
    func memories() async throws {
        let (root, space) = try space()
        defer { try? FileManager.default.removeItem(at: root) }
        let archive = SpaceArchive(store: space)
        #expect(await archive.memories().isEmpty)
        let day = Date(timeIntervalSince1970: 1_700_000_000)
        let kept = [
            Memory(topic: .courses, text: "Takes Bio 220.", created: day, chat: UUID()),
            Memory(topic: .progress, text: "Exam on Friday.", created: day, updated: day + 60, until: day + 86_400, chat: nil),
        ]
        try await archive.save(kept)
        #expect(await SpaceArchive(store: space).memories() == kept)
        try await archive.save([Memory]())
        #expect(await archive.memories().isEmpty)
    }

    @Test("A value that does not read is none, and the next save writes over it")
    func unreadable() async throws {
        let (root, space) = try space()
        defer { try? FileManager.default.removeItem(at: root) }
        let archive = SpaceArchive(store: space)
        let saved = chat("Osmosis", updated: 1, ["q"])
        try await archive.save(saved)
        for broken in ["{", "[]", "{\"id\":1}"] {
            try await space.setLocalValue(Data(broken.utf8), for: SpaceStore.AskKey.chat(saved.id))
            #expect(await archive.chat(saved.id) == nil)
        }
        #expect(await archive.chats().count == 1)
        try await space.setLocalValue(Data("{".utf8), for: SpaceStore.AskKey.chats)
        try await space.setLocalValue(Data("{".utf8), for: SpaceStore.AskKey.memories)
        #expect(await archive.chats().isEmpty)
        #expect(await archive.memories().isEmpty)
        try await archive.save(saved)
        #expect(await archive.chats().map(\.id) == [saved.id])
        #expect(await archive.chat(saved.id) == saved)
    }
}
