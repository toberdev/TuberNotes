import CoreGraphics
import Foundation
import Testing
import UIKit
@testable import TNEditor
@testable import TNFormat
@testable import TNModel
@testable import TNNotebook

/// Side tabs as the notebook holds them and as they are kept
/// (`Docs/Contract.md`, *Side tabs divide a notebook into sections*).
@Suite("Side tabs")
@MainActor
struct SideTabTests {
    private let day = Date(timeIntervalSince1970: 1_800_100_000)

    private func tab(_ name: String, _ page: PageID, _ color: LabelColor = .blue) -> SideTab { SideTab(id: SideTabID(), name: name, color: color, page: page) }

    /// Each section as its name and the pages it has.
    private func shown(_ index: NotebookIndex) -> [String] { index.sections.map { "\($0.tab.name) \($0.first)-\($0.last)" } }

    private func notebook(_ name: String, pages: Int) async throws -> (Scratch, Notebook) {
        let scratch = try Scratch(name)
        let store = try await NotebookStore.create(at: scratch.notebookURL, index: Fixture.index(pages: pages))
        return (scratch, try await Notebook.open(store: store, schedule: fast))
    }

    // MARK: Sections

    @Test("A section runs from its tab's page to the page before the next tab, in page order whatever order they were made in, and pages before the first are in none")
    func sections() {
        let bare = Fixture.index(pages: 6), ids = bare.pageIDs
        #expect(bare.sections.isEmpty)
        let index = bare.withTabs([tab("Labs", ids[4]), tab("Lectures", ids[1])])
        #expect(shown(index) == ["Lectures 1-3", "Labs 4-5"])
        #expect((0..<6).map { index.sections.section(at: $0)?.tab.name } == [nil, "Lectures", "Lectures", "Lectures", "Labs", "Labs"])
        // Its page moves, and it goes along.
        #expect(shown(index.withPages([4, 0, 1, 2, 3, 5].map { index.pages[$0] })) == ["Labs 0-1", "Lectures 2-5"])
        #expect(throws: Never.self) { try index.validated() }
    }

    @Test("A tab whose page is in the trash stands at the page after it while its section has one, is out of sight when it hasn't, and is back with its page")
    func trashedPages() {
        let ids = Fixture.index(pages: 5), index = ids.withTabs([tab("One", ids.pageIDs[0]), tab("Two", ids.pageIDs[2]), tab("Three", ids.pageIDs[3])])
        #expect(shown(index) == ["One 0-1", "Two 2-2", "Three 3-4"])
        let first = index.trashing(index.pageIDs[0], at: day)
        #expect(shown(first) == ["One 0-0", "Two 1-1", "Three 2-3"])
        let two = first.trashing(index.pageIDs[2], at: day)
        #expect(shown(two) == ["One 0-0", "Three 1-2"], "its only page is gone")
        #expect(two.tabs == index.tabs, "nothing is written about the tab itself")
        #expect(shown(two.restoring(index.pageIDs[2])) == ["One 0-0", "Two 1-1", "Three 2-3"])
        let last = index.trashing(index.pageIDs[3], at: day).trashing(index.pageIDs[4], at: day)
        #expect(shown(last) == ["One 0-1", "Two 2-2"])
        #expect(last.restoring(index.pageIDs[4]).sections.last?.tab.name == "Three")
        #expect([index.pageIDs[3], index.pageIDs[4]].reduce(last) { $0.restoring($1) } == index)
    }

    @Test("Two tabs a merge put on one page both stand there, and one at a page that isn't here is kept, not shown, and refuses nothing")
    func merged() {
        let bare = Fixture.index(pages: 3), ids = bare.pageIDs
        let index = bare.withTabs([tab("Mine", ids[1]), tab("Theirs", ids[1]), tab("Early", PageID())])
        #expect(shown(index) == ["Mine 1-0", "Theirs 1-2"])
        #expect(index.sections.section(at: 1)?.tab.name == "Theirs")
        #expect(throws: Never.self) { try index.validated() }
        let twice = bare.withTabs([index.tabs[0], index.tabs[0]])
        #expect(throws: NotebookIndexFault.self) { try twice.validated() }
    }

    // MARK: Kept

    @Test("A tab is saved as it is made, renamed, recolored, moved and deleted, is nothing to undo, and an unchanged one writes nothing")
    func savesAndReopens() async throws {
        let (scratch, notebook) = try await notebook("side-tab-save", pages: 3)
        let ids = notebook.pageIDs
        _ = notebook.drainChanges()
        let lectures = notebook.addSideTab(named: "Lectures", color: .blue, at: ids[2]), labs = notebook.addSideTab(named: "Labs", color: .green, at: ids[0])
        #expect(notebook.isDirty && !notebook.canUndo && notebook.drainChanges().isEmpty)
        func saved() async throws -> [SideTab] {
            await notebook.flush()
            return try await NotebookStore.at(scratch.notebookURL).load().index.tabs
        }
        #expect(try await saved() == notebook.index.tabs)
        #expect(notebook.index.tabs.map(\.id) == [lectures, labs])
        notebook.renameSideTab(labs, to: "Lab reports")
        notebook.recolorSideTab(labs, to: .red)
        notebook.moveSideTab(labs, to: ids[1])
        #expect(try await saved() == [SideTab(id: lectures, name: "Lectures", color: .blue, page: ids[2]), SideTab(id: labs, name: "Lab reports", color: .red, page: ids[1])])
        notebook.renameSideTab(labs, to: "Lab reports")
        notebook.recolorSideTab(labs, to: .red)
        notebook.moveSideTab(labs, to: ids[1])
        #expect(!notebook.isDirty)
        notebook.removeSideTab(lectures)
        #expect(try await saved().map(\.id) == [labs])
        // Deleted for good, its page takes it along.
        notebook.deletePage(ids[1])
        #expect(try await saved().isEmpty)
        #expect(!notebook.canUndo)
        #expect(await notebook.close() == .clean)
        withExtendedLifetime(scratch) {}
    }

    @Test("A copy of a page has no tab, a page moved or put in the trash and brought back keeps its own, and an undo of the trash does too")
    func pageActions() async throws {
        let (scratch, notebook) = try await notebook("side-tab-pages", pages: 3)
        let ids = notebook.pageIDs
        notebook.addSideTab(named: "Lectures", color: .blue, at: ids[1])
        notebook.windowChanged(to: ids)
        try await waitUntil { ids.allSatisfy { notebook.state(of: $0)?.content != nil } }
        let copy = try await notebook.duplicatePage(ids[1])
        #expect(shown(notebook.index) == ["Lectures 1-3"] && notebook.pageIDs[2] == copy)
        notebook.movePage(ids[1], before: ids[0])
        #expect(shown(notebook.index) == ["Lectures 0-3"])
        try notebook.movePageToTrash(ids[1])
        #expect(shown(notebook.index) == ["Lectures 0-2"])
        notebook.undo()
        #expect(notebook.index.tabs.map(\.page) == [ids[1]] && shown(notebook.index) == ["Lectures 0-3"])
        try notebook.movePageToTrash(ids[1])
        await notebook.flush()
        #expect(shown(try await NotebookStore.at(scratch.notebookURL).load().index) == ["Lectures 0-2"])
        try notebook.restorePage(ids[1])
        #expect(shown(notebook.index) == ["Lectures 0-3"])
        #expect(await notebook.close() == .clean)
        withExtendedLifetime(scratch) {}
    }

    @Test("A PDF that takes the place of a blank first page takes its tab too")
    func importTakesItsPlace() async throws {
        let scratch = try Scratch("side-tab-import")
        let notebook = try await Notebook.create(at: scratch.notebookURL, schedule: fast)
        let blank = notebook.pageIDs[0]
        notebook.windowChanged(to: [blank])
        try await waitUntil { notebook.state(of: blank)?.content != nil }
        notebook.addSideTab(named: "Worksheet", color: .yellow, at: blank)
        _ = try await notebook.importPDF(try Fixture.pdfData(pages: 3))
        #expect(!notebook.pageIDs.contains(blank))
        #expect(shown(notebook.index) == ["Worksheet 0-2"])
        #expect(await notebook.close() == .clean)
        withExtendedLifetime(scratch) {}
    }

    @Test("A tab renamed on one iPad while it is moved and recolored on another is all three, one made on each is two, and a delete holds")
    func mergesByField() async throws {
        let here = try Scratch("side-tab-here"), there = try Scratch("side-tab-there")
        let a = try SpaceStore(base: here.root), b = try SpaceStore(base: there.root)
        let bare = Fixture.index(pages: 4), id = bare.notebookID, ids = bare.pageIDs
        func put(_ index: NotebookIndex, in space: SpaceStore) async throws { _ = try await NotebookStore(space: space, notebookID: id).save(SaveBatch(index: index, indexChanged: true, pages: [])) }
        func trade() async throws {
            for (from, to) in [(a, b), (b, a)] {
                var packs: [Data] = []
                try await from.seal(id.raw, limit: 1 << 20, repackAt: .max)
                for pack in try await from.packs(of: id.raw) { packs.append(try await from.pack(pack, of: id.raw)) }
                _ = try await to.ingest(packs)
            }
        }
        func held(_ space: SpaceStore) async throws -> NotebookIndex { try await NotebookStore(space: space, notebookID: id).load().index }

        try await a.createNotebook(bare)
        let shared = tab("Lectures", ids[0]), going = tab("Old", ids[3])
        try await put(bare.withTabs([shared, going]), in: a)
        try await trade()
        #expect(try await held(b).tabs == [shared, going])

        try await put(bare.withTabs([shared.with(name: "Lecture notes"), tab("Labs", ids[2])]), in: a)
        let onB = try await held(b)
        try await put(onB.withTabs([shared.with(color: .purple, page: ids[1]), going.with(name: "Older"), tab("Exams", ids[2])]), in: b)
        try await trade()
        let (one, two) = (try await held(a), try await held(b))
        #expect(one.tabs == two.tabs)
        #expect(one.tabs.first == SideTab(id: shared.id, name: "Lecture notes", color: .purple, page: ids[1]))
        #expect(Set(one.tabs.map(\.name)) == ["Lecture notes", "Labs", "Exams"], "neither new one is lost, and the deleted one stays deleted")
        withExtendedLifetime((here, there)) {}
    }

    @Test("A tab this build can't read is passed over and left as it is held, and a color it doesn't know is kept")
    func unreadable() async throws {
        let scratch = try Scratch("side-tab-unreadable")
        let bare = Fixture.index(pages: 2), id = bare.notebookID
        try await SpaceStore(base: scratch.root).createNotebook(bare)
        let odd = UUID(), teal = UUID(), raw = try Space(at: scratch.root.appendingPathComponent("Library.tnspace"))
        try raw.commit(scope: id.raw) { sets throws(SpaceFault) in
            sets.kind(odd, "tab")
            sets.place(odd, under: id.raw)
            sets.set(odd, "name", Data("No page".utf8))
            sets.kind(teal, "tab")
            sets.place(teal, under: id.raw)
            sets.set(teal, "name", Data("Teal".utf8))
            sets.set(teal, "color", Data("teal".utf8))
            sets.set(teal, "at", bare.pageIDs[1].raw.sixteen)
        }
        let store = NotebookStore(space: try SpaceStore(base: scratch.root), notebookID: id)
        let loaded = try await store.load().index
        #expect(loaded.tabs.map(\.name) == ["Teal"] && loaded.tabs[0].color.name == "Gray")
        _ = try await store.save(SaveBatch(index: loaded.withTabs([loaded.tabs[0].with(name: "Green blue")]), indexChanged: true, pages: []))
        let nodes = try raw.tree(id.raw, includingDead: true).filter { $0.kind == "tab" }
        #expect(nodes.allSatisfy(\.alive) && nodes.count == 2)
        #expect(nodes.first { $0.id == teal }?.fields["color"] == Data("teal".utf8))
        withExtendedLifetime(scratch) {}
    }

    // MARK: The editor

    private func editor(_ name: String, pages: Int) async throws -> (Scratch, EditorViewModel, RecordingSurface) {
        let (scratch, notebook) = try await notebook(name, pages: pages)
        let surface = RecordingSurface()
        let binding = EditorBinding(notebook: notebook, surface: surface)
        surface.reporter = binding
        return (scratch, EditorViewModel(binding: binding, palette: ToolPalette(store: MemoryPaletteStore()), theme: .slate), surface)
    }

    @Test("One is made at the page being read with its name on one line, a page takes no second, and a name of nothing makes and changes none")
    func theEditorMakesThem() async throws {
        let (scratch, editor, _) = try await editor("side-tab-editor", pages: 3)
        #expect(editor.addSideTab(named: " \n ", color: .blue) == nil && editor.sections.isEmpty)
        let made = try #require(editor.addSideTab(named: "  Lecture\nnotes ", color: .blue))
        #expect(editor.sections.map(\.tab.name) == ["Lecture notes"] && editor.sideTabHere?.id == made)
        #expect(editor.addSideTab(named: "Again", color: .red) == nil)
        editor.renameSideTab(made, to: "")
        #expect(editor.sections[0].tab.name == "Lecture notes")
        editor.renameSideTab(made, to: String(repeating: "long ", count: 30))
        #expect(editor.sections[0].tab.name.count <= EditorViewModel.longestSideTab)
        editor.binding.pageBecameCurrent(editor.navigatorPages[1].id)
        #expect(editor.sideTabHere == nil && editor.currentSection?.id == made, "it is in the section, and not where it begins")
        editor.moveSideTabHere(made)
        #expect(editor.sections.map(\.first) == [1])
        editor.removeSideTab(made)
        #expect(editor.sections.isEmpty)
        withExtendedLifetime(scratch) {}
    }

    @Test("The page keeps clear of the tabs' column only while there are some")
    func roomForThem() async throws {
        let (scratch, editor, surface) = try await editor("side-tab-room", pages: 2)
        editor.setChromeInsets(UIEdgeInsets(top: 70, left: 0, bottom: 20, right: 0))
        let bare = try #require(surface.chromeInsets.last)
        let made = try #require(editor.addSideTab(named: "Lectures", color: .blue))
        let withTabs = try #require(surface.chromeInsets.last)
        #expect(withTabs.right == bare.right + SideTabColumn.reserve && withTabs.top == bare.top)
        editor.removeSideTab(made)
        #expect(surface.chromeInsets.last == bare)
        withExtendedLifetime(scratch) {}
    }

    @Test("A tap goes to its page, one on the tab of the page being read opens its card, a hold opens any one's, and read only opens none")
    func touches() async throws {
        let (scratch, editor, _) = try await editor("side-tab-touch", pages: 4)
        editor.canvasHost.view.frame = CGRect(x: 0, y: 0, width: 834, height: 1210)
        let ids = editor.navigatorPages.map(\.id), frame = CGRect(x: 700, y: 100, width: 60, height: 44)
        let first = try #require(editor.addSideTab(named: "One", color: .blue))
        editor.binding.pageBecameCurrent(ids[2])
        let second = try #require(editor.addSideTab(named: "Two", color: .green))
        editor.binding.sideTabTouched(second, at: frame, isHeld: false)
        #expect(editor.sideTabCard?.tab == second && editor.sideTabCard?.frame == frame)
        editor.dismissSideTabCard()
        editor.binding.sideTabTouched(first, at: frame, isHeld: false)
        #expect(editor.sideTabCard == nil, "it went there")
        editor.binding.sideTabTouched(first, at: frame, isHeld: true)
        #expect(editor.sideTabCard?.tab == first)
        editor.setReading(true)
        #expect(editor.sideTabCard == nil)
        editor.binding.sideTabTouched(first, at: frame, isHeld: true)
        #expect(editor.sideTabCard == nil)
        editor.setReading(false)
        editor.binding.sideTabTouched(first, at: frame, isHeld: true)
        editor.removeSideTab(first)
        #expect(editor.sideTabCard == nil)
        editor.binding.sideTabTouched(first, at: frame, isHeld: true)
        #expect(editor.sideTabCard == nil, "one that has gone is not there to be touched")
        withExtendedLifetime(scratch) {}
    }

    @Test("Whatever is done with them and with the pages, in any order, every page has one section or none, and what is saved is what is held", arguments: [1, 2, 3] as [UInt64])
    func abuse(_ seed: UInt64) async throws {
        let (scratch, editor, _) = try await editor("side-tab-abuse-\(seed)", pages: 5)
        let notebook = editor.binding.notebook
        var random = SeededRandom(seed: seed)
        for _ in 0..<160 {
            let pages = notebook.pageIDs, page = pages.randomElement(using: &random)!, tab = notebook.index.tabs.randomElement(using: &random)?.id ?? SideTabID()
            editor.binding.pageBecameCurrent(page)
            switch Int.random(in: 0..<11, using: &random) {
            case 0, 1: editor.addSideTab(named: ["Labs", "", "Exam prep"].randomElement(using: &random)!, color: LabelColor.all.randomElement(using: &random)!)
            case 2: editor.renameSideTab(tab, to: ["Notes", " "].randomElement(using: &random)!)
            case 3: editor.recolorSideTab(tab, to: LabelColor.all.randomElement(using: &random)!)
            case 4: editor.moveSideTabHere(tab)
            case 5: editor.removeSideTab(tab)
            case 6: editor.movePageToTrash(page)
            case 7: if let gone = editor.trashedPages.randomElement(using: &random) { editor.restorePage(gone.id) }
            case 8: editor.movePage(page, before: pages.randomElement(using: &random)!)
            case 9: editor.undo()
            default: editor.addPage(after: page)
            }
            let index = notebook.index
            #expect(throws: Never.self) { try index.validated() }
            #expect(editor.sections == index.sections)
            #expect(Set(index.tabs.map(\.page)).count == index.tabs.count, "one tab a page")
            var next = index.sections.first?.first ?? 0
            for section in index.sections {
                #expect(section.first == next && section.last >= section.first)
                next = section.last + 1
            }
            #expect(index.sections.isEmpty || next == index.pages.count)
        }
        await notebook.flush()
        #expect(try await NotebookStore.at(scratch.notebookURL).load().index.tabs.sorted { $0.id.raw.uuidString < $1.id.raw.uuidString }
            == notebook.index.tabs.sorted { $0.id.raw.uuidString < $1.id.raw.uuidString })
        withExtendedLifetime(scratch) {}
    }

    @Test("A new one is a color not in use yet, and gray only by choice")
    func colors() {
        var taken: [LabelColor] = []
        for _ in 0..<5 { taken.append(.next(after: taken)) }
        #expect(Set(taken) == Set(LabelColor.all.dropLast()))
        #expect(LabelColor.next(after: taken) == .blue)
        for preset in Theme.presets {
            for color in LabelColor.all {
                for pale in [false, true] {
                    #expect(Theme.contrast(color.ink(in: preset.theme, isPale: pale), color.paper(in: preset.theme, isPale: pale)) >= 4.5, "\(color.rawValue) in \(preset.name), pale \(pale)")
                }
            }
        }
    }
}
