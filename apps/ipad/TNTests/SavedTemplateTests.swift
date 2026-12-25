import Foundation
import Testing
@testable import TNFormat
@testable import TNLibrary
@testable import TNModel
@testable import TNNotebook
@testable import TNRender

@Suite("Library: saved templates")
@MainActor
struct SavedTemplateTests {
    private let pink = PageTemplate(.lined, spacing: 20, color: .custom(RGBA8(red: 0xF4, green: 0xC2, blue: 0xC2, alpha: 0xFF)))

    private func artwork() throws -> (paper: PageTemplate, asset: TemplateAsset) {
        let ref = AssetRef(id: AssetID(), format: .pdf)
        return (PageTemplate(.grid, artwork: TemplateArtwork(asset: ref, sourcePageIndex: 0)), TemplateAsset(ref: ref, data: try Fixture.pdfData(pages: 1)))
    }

    /// The files the library keeps templates' artwork in.
    private func kept(in scratch: Scratch) -> [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: scratch.root.appendingPathComponent("Assets/Templates").path)) ?? []
    }

    @Test("One is saved, renamed, changed, duplicated and deleted, reads back after a reopen, and lists the newest first")
    func theShelf() async throws {
        let scratch = try Scratch("templates")
        let shelf = TemplateShelf(store: try LibraryStore(base: scratch.root))
        let first = try #require(await shelf.save(pink, named: "  Lecture ", size: .letter))
        #expect(first.name == "Lecture" && first.size == nil, "one with no artwork goes on a page of any size")
        await shelf.save(.dotted, named: "  ", size: nil)
        #expect(shelf.templates.map(\.name) == [TemplateShelf.unnamed, "Lecture"])
        await shelf.rename(first, to: "Seminar")
        await shelf.change(first, to: pink.with(spacing: 30))
        await shelf.duplicate(try #require(shelf.templates.last))
        #expect(shelf.templates.map(\.name) == ["Seminar copy", TemplateShelf.unnamed, "Seminar"])
        await shelf.delete(shelf.templates[1])
        #expect(shelf.refusal == nil)

        let again = TemplateShelf(store: try LibraryStore(base: scratch.root))
        await again.reload()
        #expect(again.templates == shelf.templates)
        #expect(again.templates.map(\.name) == ["Seminar copy", "Seminar"])
        #expect(again.templates.allSatisfy { $0.paper == pink.with(spacing: 30) })
        // Neither a folder nor a notebook: the library lists what it did.
        #expect(try await LibraryStore(base: scratch.root).listTree(under: "").isEmpty)
        await again.delete(first)
        await again.delete(first)
        #expect(again.refusal != nil, "one that is gone is refused, and says so")
    }

    @Test("A change that changes nothing writes no patch")
    func unchangedWritesNothing() async throws {
        let scratch = try Scratch("templates-unchanged")
        let store = try LibraryStore(base: scratch.root)
        let saved = try await store.saveTemplate(pink, named: "Pink", size: nil, asset: nil)
        func patches() async throws -> UInt64 { try await store.space.patchesInTheLibrary() }
        let before = try await patches()
        try await store.renameTemplate(saved.id, to: "Pink")
        try await store.changeTemplate(saved.id, to: pink)
        #expect(try await patches() == before)
        try await store.renameTemplate(saved.id, to: "Rose")
        #expect(try await patches() == before + 1)
    }

    @Test("Artwork is the library's: it outlives the notebook it came from, a template deleted leaves its twin's, and the last one takes it")
    func artworkOutlivesItsNotebook() async throws {
        let scratch = try Scratch("templates-artwork")
        let library = Library(store: try LibraryStore(base: scratch.root))
        let shelf = TemplateShelf(store: library.store)
        let item = try await library.store.createNotebook(named: "Source", in: "")
        let store = try await library.store.notebookStore(at: item.relativePath)
        let (paper, asset) = try artwork()
        try await store.writeAsset(asset.data, asset.ref)
        let saved = try #require(await shelf.save(paper, named: "Sheet", size: .letter, asset: asset))
        #expect(saved.size == .letter)
        _ = try await library.trash(at: item.relativePath)
        try await library.store.emptyTrash()
        #expect(await shelf.asset(of: paper) == asset)

        await shelf.duplicate(saved)
        await shelf.delete(saved)
        #expect(kept(in: scratch) == [asset.ref.fileName], "its copy prints it still")
        await shelf.change(shelf.templates[0], to: paper.with(color: .dark))
        #expect(kept(in: scratch) == [asset.ref.fileName])
        await shelf.delete(shelf.templates[0])
        #expect(shelf.refusal == nil && kept(in: scratch).isEmpty)
    }

    @Test("Artwork the library was not given is refused, and nothing is saved")
    func missingArtworkIsRefused() async throws {
        let scratch = try Scratch("templates-missing")
        let shelf = TemplateShelf(store: try LibraryStore(base: scratch.root))
        let (paper, asset) = try artwork()
        #expect(await shelf.save(paper, named: "Sheet", size: .letter) == nil)
        #expect(shelf.refusal != nil && shelf.templates.isEmpty)
        #expect(await shelf.save(paper, named: "Sheet", size: nil, asset: asset) == nil, "artwork says what page it was drawn for")
        #expect(shelf.templates.isEmpty)
    }

    @Test("A notebook made on a template holds its own copy of what it prints, and changing or deleting the template changes no page")
    func pagesHoldTheirOwn() async throws {
        let scratch = try Scratch("templates-pages")
        let library = Library(store: try LibraryStore(base: scratch.root))
        let shelf = TemplateShelf(store: library.store)
        let (paper, asset) = try artwork()
        let saved = try #require(await shelf.save(paper, named: "Sheet", size: .letter, asset: asset))
        let item = try await library.store.createNotebook(named: "Notes", in: "", geometry: .letter, paper: paper)
        await shelf.change(saved, to: paper.with(color: .blue))
        await shelf.delete(try #require(shelf.templates.first))
        #expect(shelf.templates.isEmpty && kept(in: scratch).isEmpty)

        let loaded = try await library.store.notebookStore(at: item.relativePath).load()
        #expect(loaded.pageFaults.isEmpty)
        #expect(loaded.index.pages.map(\.paper) == [.drawn(paper)])
        // A page on paper whose artwork is gone is refused by name, as one
        // whose photo is.
        try FileManager.default.removeItem(at: library.store.space.assetURL(asset.ref, of: loaded.index.notebookID))
        let broken = try await library.store.notebookStore(at: item.relativePath).load()
        #expect(broken.pageFaults[broken.index.pageIDs[0]] == [.paperAssetMissing(asset.ref.fileName)])
        // And a new notebook on it, now nobody has it, is refused whole.
        await #expect(throws: LibraryError.self) { try await library.store.createNotebook(named: "Later", in: "", geometry: .letter, paper: paper) }
        #expect(try await library.store.listTree(under: "").count == 1)
    }

    @Test("A page is saved as a template with what is on it, and one with nothing on it has no artwork")
    func aPageAsATemplate() async throws {
        let scratch = try Scratch("template-page")
        let notebook = try await Notebook.create(at: scratch.root, schedule: fast)
        let page = notebook.pageIDs[0]
        notebook.windowChanged(to: [page])
        try await waitUntil { notebook.state(of: page)?.content != nil }
        try await notebook.setPaper(.drawn(pink), on: page)
        #expect(try await notebook.artwork(of: page) == nil)
        notebook.inkChanged(on: page, TestInk.drawing(strokes: 2))
        let artwork = try #require(try await notebook.artwork(of: page))
        #expect(PDFSource(data: artwork)?.pageCount == 1)
        #expect(notebook.paper(of: page) == .drawn(pink), "the page is as it was")
        _ = await notebook.close()
    }

    @Test("A page pasted into another notebook brings what its paper prints")
    func pastesBringArtwork() throws {
        let (paper, asset) = try artwork()
        let source = NotebookID()
        var here = PastedAssets(from: source, to: source, bytes: [:])
        #expect(try here.paper(.drawn(paper)) == .drawn(paper))
        var elsewhere = PastedAssets(from: source, to: NotebookID(), bytes: [asset.ref.fileName: asset.data])
        let pasted = try #require(try elsewhere.paper(.drawn(paper)).drawn)
        #expect(pasted.artwork?.asset != asset.ref && pasted.with(artwork: nil) == paper.with(artwork: nil))
        #expect(elsewhere.writes.map(\.0) == [asset.data] && elsewhere.writes.map(\.1) == [pasted.artwork?.asset])
        var missing = PastedAssets(from: source, to: NotebookID(), bytes: [:])
        #expect(throws: FormatFault.self) { try missing.paper(.drawn(paper)) }
    }
}

extension SpaceStore {
    func patchesInTheLibrary() throws -> UInt64 { try space.version(scope: space.root).values.reduce(0, +) }
}
