import CoreGraphics
import Foundation
import Testing
@testable import TNEditor
@testable import TNFormat
@testable import TNLibrary
@testable import TNModel
@testable import TNNotebook

/// My notes: what is written beside a page for whoever presents it, kept with
/// it and never on it (`Docs/Contract.md`, *My notes are beside the page and
/// never on it*).
@Suite("My notes")
@MainActor
struct AsideTests {
    private func ink(_ count: Int, y: Double = 40) -> Ink {
        Ink(strokes: (0..<count).map { TestInk.stroke([CGPoint(x: 30, y: y + Double($0) * 20), CGPoint(x: 190, y: y + 6 + Double($0) * 20)]) })
    }

    private func reopen(_ scratch: Scratch) async throws -> Notebook {
        try await Notebook.open(store: NotebookStore.at(scratch.notebookURL), schedule: fast)
    }

    // MARK: Kept

    @Test("They are saved with their page, read back, and are no part of it: its ink, its revision and its version are as they were")
    func kept() async throws {
        let (scratch, notebook, page) = try await readyPage("aside-kept")
        notebook.inkChanged(on: page, ink(3))
        try await waitUntil { !notebook.isDirty }
        let before = try #require(notebook.state(of: page)?.content).revision, version = notebook.contentVersion(of: page)
        #expect(await notebook.takeUpAside(of: page) == Ink())
        #expect(await !notebook.hasAside(page))
        let mine = ink(2, y: 300)
        notebook.asideChanged(beside: page, mine)
        #expect(notebook.isDirty && notebook.aside(of: page) == mine)
        #expect(await notebook.hasAside(page))
        try await waitUntil { !notebook.isDirty }
        #expect(notebook.state(of: page)?.content?.revision == before && notebook.contentVersion(of: page) == version)
        #expect(await notebook.close() == .clean)

        let again = try await reopen(scratch)
        #expect(await again.takeUpAside(of: page) == mine)
        #expect(await again.hasAsides())
        again.windowChanged(to: [page])
        try await waitUntil { again.state(of: page)?.content != nil }
        #expect(again.state(of: page)?.content?.ink.strokes.count == 3)
        // Rubbed out to nothing, there are none.
        again.asideChanged(beside: page, Ink())
        #expect(await again.close() == .clean)
        let last = try await reopen(scratch)
        #expect(await !last.hasAsides())
        #expect(await last.takeUpAside(of: page) == Ink())
        _ = await last.close()
    }

    @Test("Folded away while they load, they are there when they come up again")
    func foldedWhileLoading() async throws {
        let (scratch, notebook, page) = try await readyPage("aside-folded")
        let surface = RecordingSurface(), editor = EditorViewModel(
            binding: EditorBinding(notebook: notebook, surface: surface), palette: ToolPalette(store: MemoryPaletteStore()), theme: .macaron
        )
        editor.present(AudienceSetup(showsWholePage: false, isBlank: false))
        editor.showAside(true)
        editor.showAside(false)
        try await waitUntil { notebook.aside(of: page) != nil }
        try await Task.sleep(for: .milliseconds(50))
        editor.showAside(true)
        try await waitUntil(.seconds(5)) { editor.asideState == .ready }
        #expect(surface.asides.last?.ink == Ink())
        #expect(await notebook.close() == .clean)
        withExtendedLifetime(scratch) {}
    }

    @Test("Ink that can't be read is not taken up, and what is kept is not written over")
    func unreadable() async throws {
        let (scratch, notebook, page) = try await readyPage("aside-unreadable")
        _ = await notebook.takeUpAside(of: page)
        notebook.asideChanged(beside: page, ink(1))
        #expect(await notebook.close() == .clean)
        let store = NotebookStore.at(scratch.notebookURL)
        let broken = try await Notebook.open(store: RefusingAsideStore(store), schedule: fast)
        #expect(await broken.takeUpAside(of: page) == nil)
        #expect(broken.aside(of: page) == nil)
        #expect(await broken.close() == .clean)
        #expect(try await store.loadAside(of: page) != nil)
    }

    // MARK: Undo

    @Test("An undo takes back what was written there while they are up, and knows nothing of them once they are put away")
    func undo() async throws {
        let (scratch, notebook, page) = try await readyPage("aside-undo")
        notebook.inkChanged(on: page, ink(1))
        _ = await notebook.takeUpAside(of: page)
        let one = ink(1, y: 200), two = Ink(strokes: one.strokes + ink(1, y: 260).strokes)
        notebook.asideChanged(beside: page, one)
        notebook.asideChanged(beside: page, two)
        #expect(notebook.undo() == page && notebook.aside(of: page) == one)
        #expect(notebook.redo() == page && notebook.aside(of: page) == two)
        _ = notebook.undo()
        _ = notebook.undo()
        #expect(notebook.aside(of: page) == Ink() && notebook.state(of: page)?.content?.ink.strokes.count == 1)
        _ = notebook.redo()
        notebook.putAsidesAway()
        // The next undo is the page's own.
        #expect(notebook.undo() == page && notebook.state(of: page)?.content?.ink.isEmpty == true)
        #expect(await notebook.close() == .clean)
        let again = try await reopen(scratch)
        #expect(await again.takeUpAside(of: page) == one, "put away is not rubbed out")
        _ = await again.close()
    }

    // MARK: Where they go

    @Test("They go with a page that is duplicated, copied, put in the trash and brought back, and each copy's are its own")
    func withTheirPage() async throws {
        let (scratch, notebook, page) = try await readyPage("aside-pages")
        _ = await notebook.takeUpAside(of: page)
        notebook.asideChanged(beside: page, ink(2))
        let copy = try await notebook.duplicatePage(page)
        #expect(await notebook.takeUpAside(of: copy)?.strokes.count == 2)
        notebook.asideChanged(beside: copy, Ink())
        #expect(notebook.aside(of: page)?.strokes.count == 2)
        #expect(Set(notebook.aside(of: page)!.strokes.map(\.id)).count == 2)
        let copied = CopiedPage(
            source: notebook.notebookID, geometry: .letter, paper: .drawn(.blank), content: PageRevision(ink: Ink(), layers: []), assets: [:], aside: try #require(notebook.aside(of: page))
        )
        let pasted = try await notebook.pastePage(copied, after: copy)
        #expect(await notebook.takeUpAside(of: pasted)?.strokes.count == 2)
        try notebook.movePageToTrash(page)
        #expect(await notebook.close() == .clean)

        let again = try await reopen(scratch)
        try again.restorePage(page)
        #expect(await again.takeUpAside(of: page)?.strokes.count == 2)
        #expect(await again.takeUpAside(of: copy) == Ink())
        #expect(await again.takeUpAside(of: pasted)?.strokes.count == 2)
        _ = await again.close()
    }

    @Test("A notebook that is duplicated and one sent as a file have them, and a page read to be drawn, exported or searched is the same with them and without")
    func copiesAndPictures() async throws {
        let scratch = try Scratch("aside-library"), library = Library(store: try LibraryStore(base: scratch.root))
        let item = try await library.store.createNotebook(named: "Talk", in: ""), id = try #require(item.notebookID), space = library.store.space
        let store = NotebookStore(space: space, notebookID: id), index = try await store.load().index, page = index.pageIDs[0]
        let mine = ink(2, y: 500)
        _ = try await store.save(SaveBatch(index: index, indexChanged: false, pages: [
            PageWrite(file: PageFile(pageID: page, hasInk: true, layers: []), ink: .archive(InkEngine.encode(ink(1))), layerFiles: []),
        ]))
        let before = try await store.loadPage(page)
        _ = try await store.save(SaveBatch(index: index, indexChanged: false, pages: [], asides: [page: InkEngine.encode(mine)]))
        let after = try await store.loadPage(page)
        #expect(before.inkArchive == after.inkArchive && after.layers.isEmpty && after.held.isEmpty && after.tasks.isEmpty)

        let file = try #require(try await SpudFile.data(of: id, named: "Talk", from: space))
        let sent = try #require(try await library.importSpud(file, named: "Talk", in: "") { _, _ in })
        let duplicate = try await library.store.duplicateNotebook(at: item.relativePath)
        for copy in [sent, duplicate] {
            let copied = NotebookStore(space: space, notebookID: try #require(copy.notebookID)), pages = try await copied.load().index.pageIDs
            let held = try Ink(data: try #require(try await copied.loadAside(of: pages[0])))
            #expect(held.strokes.map(\.samples) == mine.strokes.map(\.samples))
            #expect(Set(held.strokes.map(\.id)).isDisjoint(with: mine.strokes.map(\.id)))
        }
    }

    // MARK: Two iPads

    @Test("Two iPads that wrote beside one page while apart both keep their lines, and what one rubbed out is gone from both")
    func merged() async throws {
        let here = try Scratch("aside-here"), there = try Scratch("aside-there")
        let a = try SpaceStore(base: here.root), b = try SpaceStore(base: there.root), root = await a.root
        try await b.join(root)
        let index = Fixture.index(pages: 1), page = index.pageIDs[0], id = index.notebookID
        func trade() async throws {
            for (from, to) in [(a, b), (b, a)] {
                for scope in [root, id.raw] {
                    var packs: [Data] = []
                    try await from.seal(scope, limit: 1 << 20, repackAt: .max)
                    for pack in try await from.packs(of: scope) { packs.append(try await from.pack(pack, of: scope)) }
                    _ = try await to.ingest(packs)
                }
            }
        }
        func edit(_ space: SpaceStore, _ change: (Ink) -> Ink) async throws {
            let notebook = try await Notebook.open(store: NotebookStore(space: space, notebookID: id), schedule: fast)
            let held = try #require(await notebook.takeUpAside(of: page))
            notebook.asideChanged(beside: page, change(held))
            #expect(await notebook.close() == .clean)
        }
        func held(_ space: SpaceStore) async throws -> Set<StrokeID> {
            Set(try await NotebookStore(space: space, notebookID: id).loadAside(of: page).map { try Ink(data: $0).strokes.map(\.id) } ?? [])
        }
        let mine = ink(2), theirs = ink(1, y: 300)
        try await a.createNotebook(index)
        try await trade()
        // Neither had any: each made the one object there is for them.
        try await edit(a) { Ink(strokes: $0.strokes + mine.strokes) }
        try await edit(b) { Ink(strokes: $0.strokes + theirs.strokes) }
        try await trade()
        let all = Set((mine.strokes + theirs.strokes).map(\.id))
        for space in [a, b] { #expect(try await held(space) == all) }
        try await edit(a) { Ink(strokes: Array($0.strokes.dropFirst())) }
        try await edit(b) { Ink(strokes: $0.strokes + ink(1, y: 400).strokes) }
        try await trade()
        let one = try await held(a), two = try await held(b)
        #expect(one == two && one.count == 3)
    }

    // MARK: The editor's

    @Test("They show the page being read, go to the canvas as they come in, and are written in with the pen in hand or the last one; put away, an undo forgets them")
    func editor() async throws {
        let (scratch, notebook, page) = try await readyPage("aside-editor")
        let next = notebook.appendPage()
        notebook.windowChanged(to: [page, next])
        try await waitUntil { notebook.state(of: next)?.content != nil }
        let surface = RecordingSurface(), editor = EditorViewModel(
            binding: EditorBinding(notebook: notebook, surface: surface), palette: ToolPalette(store: MemoryPaletteStore()), theme: .macaron
        )
        // Nothing of them is taken up until they are shown, which is only
        // while the notebook is presented.
        editor.showAside(true)
        #expect(!editor.showsAside && notebook.asides.isEmpty)
        editor.present(AudienceSetup(showsWholePage: false, isBlank: false))
        editor.showAside(true)
        try await waitUntil { editor.asideState == .ready }
        #expect(surface.asides.last?.page == page && surface.asides.last?.ink == Ink())
        editor.select(.ink(.ball))
        guard case .pen? = surface.environments.last?.asideTool else { Issue.record("no pen beside the page"); return }
        editor.selectEraser()
        guard case .eraser? = surface.environments.last?.asideTool else { Issue.record("no eraser beside the page"); return }
        for take in [{ editor.selectLasso() }, { editor.selectText() }, { editor.selectTape() }, { editor.setLaser(on: true) }] {
            take()
            guard case .pen? = surface.environments.last?.asideTool else { Issue.record("the last pen writes there"); return }
        }
        editor.binding.asideChanged(beside: page, ink(1))
        #expect(editor.canUndo && notebook.aside(of: page)?.strokes.count == 1)
        editor.undo()
        #expect(surface.asides.last?.ink == Ink())
        editor.redo()
        #expect(surface.asides.last?.ink?.strokes.count == 1)

        // Another page, another sheet.
        editor.binding.pageBecameCurrent(next)
        try await waitUntil { surface.asides.last?.page == next && editor.asideState == .ready }
        #expect(surface.asides.last?.ink == Ink())
        var broughtUp = 0
        editor.onAsideRestored = { broughtUp += 1 }
        editor.showAside(false)
        #expect(surface.environments.last?.asideTool == nil)
        editor.undo()
        #expect(broughtUp == 1, "an undo in notes that are folded away brings them back")
        editor.redo()
        editor.present(nil)
        #expect(!editor.showsAside && !editor.isLaserOn)
        editor.undo()
        #expect(notebook.pageIDs == [page] && !editor.canUndo, "the step left is the page added")
        #expect(await notebook.close() == .clean)
        withExtendedLifetime(scratch) {}
    }
}

/// A store whose asides do not read.
private final class RefusingAsideStore: ForwardingStore, @unchecked Sendable {
    override func loadAside(of page: PageID) async throws(FormatFault) -> Data? { throw .invalidWrite("the disk gave nothing") }
}
