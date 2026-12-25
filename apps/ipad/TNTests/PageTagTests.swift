import CoreGraphics
import Foundation
import Testing
import UIKit
@testable import TNEditor
@testable import TNFormat
@testable import TNLibrary
@testable import TNModel
@testable import TNNotebook

/// Tags as the library and the pages keep them (`Docs/Contract.md`, *A tag is
/// a word the library has, and a mark on a page*).
@Suite("Tags")
@MainActor
struct PageTagTests {
    private func tag(_ name: String, _ color: LabelColor = .blue, turn: Int = 0) -> NoteTag { NoteTag(id: TagID(of: name, turn: turn), name: name, color: color) }

    private func notebook(_ name: String, pages: Int) async throws -> (Scratch, Notebook) {
        let scratch = try Scratch(name)
        let store = try await NotebookStore.create(at: scratch.notebookURL, index: Fixture.index(pages: pages))
        return (scratch, try await Notebook.open(store: store, schedule: fast))
    }

    // MARK: What one is

    @Test("A name is on one line, without the # it may be typed with, and no longer than a label holds; two that differ in capitals are one")
    func names() {
        #expect(TagName.clean("  ## exam \n 2 ") == "exam 2" && TagName.clean("#") == nil && TagName.clean(" \n") == nil)
        #expect(TagName.clean("c#") == "c#")
        #expect(TagName.clean(String(repeating: "long ", count: 20))!.count <= TagName.longest)
        #expect(TagName.key("Exam") == TagName.key("eXAM") && TagName.key("exam") != TagName.key("exams"))
        #expect(TagName.key("cafe\u{301}") == TagName.key("Caf\u{E9}"))
    }

    @Test("The same word is the same tag wherever it is made, and another once it was used and let go")
    func identities() {
        #expect(TagID(of: "Exam") == TagID(of: "exam") && TagID(of: "exam") != TagID(of: "exams"))
        #expect(TagID(of: "exam", turn: 1) != TagID(of: "exam"))
        // Every iPad has to come to this one, whatever build it runs.
        #expect(TagID(of: "exam").raw.uuidString == "A787E1DA-ADD0-858C-B640-F198D62F8889")
        #expect(Set((0..<2_000).map { TagID(of: "word \($0)") }).count == 2_000)
        #expect(TagID(of: "exam").raw.uuid.6 >> 4 == 8 && TagID(of: "exam").raw.uuid.8 >> 6 == 2)
        let library = LibraryTags([TagID(of: "exam"): nil, TagID(of: "lab"): TagMark(name: "Labs", color: .red)])
        #expect(library.new(named: "exam").id == TagID(of: "exam", turn: 1), "the deleted one stays deleted")
        #expect(library.new(named: "lab").id == TagID(of: "lab", turn: 1), "that word's first tag is called Labs now")
        #expect(library.new(named: "quiz").id == TagID(of: "quiz"))
    }

    @Test("A page's tags are called what the library calls them, one it deleted is off, one it never had says its own name, and two of one name are one")
    func calledByTheLibrary() {
        let exam = tag("exam"), lab = tag("lab", .green), quiz = tag("quiz", .red), test = tag("test", .gray)
        let marks = Dictionary(uniqueKeysWithValues: [exam, lab, quiz, test].map { ($0.id, $0.mark) })
        let library = LibraryTags([exam.id: TagMark(name: "Exam 2", color: .purple), lab.id: nil, test.id: TagMark(name: "exam 2", color: .gray)])
        #expect(library.all.count == 1 && library.all[0].ids == [exam.id, test.id])
        let shown = library.tags(for: marks)
        #expect(shown.map(\.name) == [library.all[0].name, "quiz"] && shown[0].ids == [exam.id, test.id] && shown[1].color == .red)
        #expect(LibraryTags().tags(for: marks).map(\.name) == ["exam", "lab", "quiz", "test"])
        #expect(library.tags(for: [:]).isEmpty && library.tag(named: "EXAM 2") == library.all[0] && library.tag(named: "lab") == nil)
        let ten = LibraryTags(Dictionary(uniqueKeysWithValues: ["b 10", "b 9", "A", "c"].map { (TagID(of: $0), TagMark(name: $0, color: .blue)) }))
        #expect(ten.all.map(\.name) == ["A", "b 9", "b 10", "c"])
    }

    // MARK: On a page

    @Test("Put on and taken off it is saved, is nothing to undo, and writes nothing twice; its page's copy has it, the trash gives it back, and a page gone for good takes it along")
    func onAPage() async throws {
        let (scratch, notebook) = try await notebook("tags-page", pages: 3)
        let ids = notebook.pageIDs, exam = tag("exam"), lab = tag("lab", .green)
        func saved() async throws -> PageTags {
            await notebook.flush()
            return try await NotebookStore.at(scratch.notebookURL).load().index.tags
        }
        notebook.windowChanged(to: ids)
        try await waitUntil { ids.allSatisfy { notebook.state(of: $0)?.content != nil } }
        _ = notebook.drainChanges()
        notebook.put(exam, on: ids[0])
        notebook.put(lab, on: ids[0])
        notebook.put(exam, on: ids[2])
        #expect(notebook.isDirty && !notebook.canUndo && notebook.drainChanges().isEmpty)
        #expect(try await saved() == PageTags([ids[0]: [exam.id: exam.mark, lab.id: lab.mark], ids[2]: [exam.id: exam.mark]]))
        notebook.put(exam, on: ids[0])
        notebook.take(tag("quiz"), off: ids[0])
        #expect(!notebook.isDirty)
        notebook.take(exam, off: ids[0])
        #expect(try await saved()[ids[0]] == [lab.id: lab.mark])
        let copy = try await notebook.duplicatePage(ids[0])
        #expect(notebook.index.tags[copy] == [lab.id: lab.mark])
        try notebook.movePageToTrash(ids[2])
        #expect(try await saved()[ids[2]] == [exam.id: exam.mark])
        try notebook.restorePage(ids[2])
        #expect(notebook.index.tags[ids[2]] == [exam.id: exam.mark])
        notebook.deletePage(ids[2])
        #expect(try await saved()[ids[2]].isEmpty)
        #expect(await notebook.close() == .clean)
        withExtendedLifetime(scratch) {}
    }

    @Test("A page pasted from another notebook has the tags it was copied with, and a PDF that takes a blank page's place takes its tags")
    func pastedAndImported() async throws {
        let (scratch, notebook) = try await notebook("tags-paste", pages: 1)
        let exam = tag("exam"), first = notebook.pageIDs[0]
        let copied = CopiedPage(source: NotebookID(), geometry: .letter, paper: .drawn(.blank), content: PageRevision(ink: Ink(), layers: []), assets: [:], tags: [exam.id: exam.mark])
        let pasted = try await notebook.pastePage(copied, after: first)
        #expect(notebook.index.tags[pasted] == [exam.id: exam.mark] && notebook.index.tags[first].isEmpty)
        #expect(await notebook.close() == .clean)

        let blankly = try Scratch("tags-import")
        let blank = try await Notebook.create(at: blankly.notebookURL, schedule: fast)
        let only = blank.pageIDs[0]
        blank.windowChanged(to: [only])
        try await waitUntil { blank.state(of: only)?.content != nil }
        blank.put(exam, on: only)
        _ = try await blank.importPDF(try Fixture.pdfData(pages: 2))
        #expect(blank.index.tags == PageTags([blank.pageIDs[0]: [exam.id: exam.mark]]))
        #expect(await blank.close() == .clean)
        withExtendedLifetime((scratch, blankly)) {}
    }

    @Test("A page copied as the clipboard has it brings its tags")
    func throughTheClipboard() async throws {
        let (scratch, notebook) = try await notebook("tags-clipboard", pages: 1)
        let exam = tag("exam", .red), page = notebook.pageIDs[0]
        notebook.windowChanged(to: [page])
        try await waitUntil { notebook.state(of: page)?.content != nil }
        notebook.put(exam, on: page)
        let surface = RecordingSurface(), binding = EditorBinding(notebook: notebook, surface: surface)
        surface.reporter = binding
        let board = UIPasteboard.withUniqueName()
        defer { UIPasteboard.remove(withName: board.name) }
        let editor = EditorViewModel(binding: binding, palette: ToolPalette(store: MemoryPaletteStore()), theme: .slate, pasteboard: board)
        await editor.copyCurrentPage()
        await editor.pastePage()
        #expect(notebook.pageIDs.count == 2)
        #expect(notebook.index.tags[notebook.pageIDs[1]] == [exam.id: exam.mark])
        withExtendedLifetime(scratch) {}
    }

    // MARK: Two iPads

    /// Two libraries that trade everything they have.
    private struct Pair {
        let here: Scratch, there: Scratch, a: SpaceStore, b: SpaceStore

        init(_ name: String) throws {
            (here, there) = (try Scratch("\(name)-here"), try Scratch("\(name)-there"))
            (a, b) = (try SpaceStore(base: here.root), try SpaceStore(base: there.root))
        }

        /// One library on both, as a backup or a sync leaves them.
        func joined() async throws -> UUID {
            let root = await a.root
            try await b.join(root)
            return root
        }

        func trade(_ scopes: [UUID]) async throws {
            for (from, to) in [(a, b), (b, a)] {
                for scope in scopes {
                    var packs: [Data] = []
                    try await from.seal(scope, limit: 1 << 20, repackAt: .max)
                    for pack in try await from.packs(of: scope) { packs.append(try await from.pack(pack, of: scope)) }
                    _ = try await to.ingest(packs)
                }
            }
        }
    }

    @Test("A tag renamed on one iPad while it is put on pages on another is put on them by its new name; two put on one page both stay; and the same new word on both is one tag")
    func renamedWhilePutOn() async throws {
        let pair = try Pair("tags-merge"), (a, b) = (pair.a, pair.b)
        let bare = Fixture.index(pages: 3), id = bare.notebookID, ids = bare.pageIDs, root = try await pair.joined()
        func index(_ space: SpaceStore) async throws -> NotebookIndex { try await NotebookStore(space: space, notebookID: id).load().index }
        func put(_ tags: [(NoteTag, Int)], in space: SpaceStore) async throws {
            var made = try await index(space)
            for (tag, page) in tags { made = made.withTags(made.tags.putting([tag.id: tag.mark], on: ids[page])) }
            _ = try await NotebookStore(space: space, notebookID: id).save(SaveBatch(index: made, indexChanged: true, pages: []))
        }
        let exam = tag("exam")
        try await a.createNotebook(bare)
        try await a.keepTag(exam)
        try await put([(exam, 0)], in: a)
        try await pair.trade([root, id.raw])
        #expect(try await b.libraryTags().all == [exam])

        // One renames it and puts Lab on page 2; the other colors it, puts it
        // on page 2 too, and makes the same new word.
        try await a.changeTag(exam.ids, name: "Exam 2", color: nil, as: exam.mark)
        let lab = tag("lab", .green)
        try await a.keepTag(lab)
        try await put([(lab, 1)], in: a)
        try await b.changeTag(exam.ids, name: nil, color: .red, as: exam.mark)
        try await b.keepTag(tag("Lab", .yellow))
        try await put([(exam, 1), (tag("Lab", .yellow), 2)], in: b)
        try await pair.trade([root, id.raw])

        for space in [a, b] {
            let library = try await space.libraryTags(), index = try await index(space)
            #expect(library.all.map(\.name) == ["Exam 2", library.all.last!.name] && library.all.count == 2)
            #expect(library.all[0].color == .red && library.all[1].key == "lab" && library.all[1].ids == [lab.id])
            #expect(ids.map { library.tags(for: index.tags[$0]).map(\.key) } == [["exam 2"], ["exam 2", "lab"], ["lab"]])
        }
        let (one, two) = (try await a.libraryTags(), try await b.libraryTags())
        #expect(one == two)
        withExtendedLifetime(pair) {}
    }

    @Test("One deleted on one iPad while it is put on a page on another is off that page too, writes no page, and the word is there to be used again")
    func deletedWhilePutOn() async throws {
        let pair = try Pair("tags-delete"), (a, b) = (pair.a, pair.b), root = try await pair.joined()
        let bare = Fixture.index(pages: 2), id = bare.notebookID, exam = tag("exam")
        try await a.createNotebook(bare)
        try await a.keepTag(exam)
        try await pair.trade([root, id.raw])
        let before = try await a.version(of: id.raw)
        try await a.deleteTag(exam.ids)
        #expect(try await a.version(of: id.raw) == before, "no page is written")
        _ = try await NotebookStore(space: b, notebookID: id).save(SaveBatch(
            index: bare.withTags(PageTags([bare.pageIDs[0]: [exam.id: exam.mark]])), indexChanged: true, pages: []
        ))
        try await pair.trade([root, id.raw])
        for space in [a, b] {
            let library = try await space.libraryTags(), index = try await NotebookStore(space: space, notebookID: id).load().index
            #expect(library.all.isEmpty && library.tags(for: index.tags[bare.pageIDs[0]]).isEmpty)
            // The word again is another tag, and not on the pages the old one was.
            let again = library.new(named: "exam")
            #expect(again.id != exam.id && !index.tags[bare.pageIDs[0]].keys.contains(again.id))
        }
        withExtendedLifetime(pair) {}
    }

    @Test("Two tags given one name are shown, changed and deleted as one, and a change that changes nothing makes no patch")
    func twoOfOneName() async throws {
        let scratch = try Scratch("tags-same"), space = try SpaceStore(base: scratch.root), root = await space.root
        let exam = tag("exam"), test = tag("test", .red)
        for tag in [exam, test] { try await space.keepTag(tag) }
        try await space.changeTag(test.ids, name: "Exam", color: nil, as: test.mark)
        let held = try await space.libraryTags(), both = try #require(held.all.first)
        #expect(both.ids == [exam.id, test.id] && held.all.count == 1)
        try await space.changeTag(both.ids, name: "Final", color: .purple, as: both.mark)
        let final = try await space.libraryTags()
        #expect(final.all.map(\.name) == ["Final"] && final.held.values.allSatisfy { $0 == TagMark(name: "Final", color: .purple) })
        let version = try await space.version(of: root)
        try await space.changeTag(both.ids, name: "Final", color: .purple, as: both.mark)
        try await space.keepTag(exam)
        #expect(try await space.version(of: root) == version)
        try await space.deleteTag(both.ids)
        #expect(try await space.libraryTags().all.isEmpty)
        withExtendedLifetime(scratch) {}
    }

    @Test("A mark this build can't read is passed over and left as it is held, and so is a tag with no name")
    func unreadable() async throws {
        let scratch = try Scratch("tags-unreadable"), bare = Fixture.index(pages: 1), id = bare.notebookID, page = bare.pageIDs[0], exam = tag("exam")
        try await SpaceStore(base: scratch.root).createNotebook(bare.withTags(PageTags([page: [exam.id: exam.mark]])))
        let raw = try Space(at: scratch.root.appendingPathComponent("Library.tnspace")), odd = UUID(), nameless = UUID()
        let field = "tag/\(odd.uuidString.lowercased())"
        try raw.commit(scope: id.raw) { sets throws(SpaceFault) in sets.set(page.raw, field, Data("not one".utf8)) }
        try raw.commit(scope: raw.root) { sets throws(SpaceFault) in
            sets.kind(nameless, "tag")
            sets.place(nameless, under: raw.root)
        }
        let space = try SpaceStore(base: scratch.root), store = NotebookStore(space: space, notebookID: id)
        #expect(try await space.libraryTags() == LibraryTags())
        let index = try await store.load().index
        #expect(index.tags == PageTags([page: [exam.id: exam.mark]]))
        _ = try await store.save(SaveBatch(index: index.withTags(PageTags()), indexChanged: true, pages: []))
        let node = try #require(try raw.tree(id.raw, includingDead: true).first { $0.id == page.raw })
        #expect(node.fields[field] == Data("not one".utf8) && !node.fields.keys.contains("tag/\(exam.id.raw.uuidString.lowercased())"))
        withExtendedLifetime(scratch) {}
    }

    // MARK: Files and copies

    @Test("In another library a file's tags are that library's of the same names, and the rest are made there once it is in; a page in the trash leaves none behind")
    func toAnotherLibrary() async throws {
        let scratch = try Scratch("tags-from"), other = try Scratch("tags-to")
        let from = Library(store: try LibraryStore(base: scratch.root)), to = Library(store: try LibraryStore(base: other.root))
        let shelf = TagShelf(store: from.store), theirs = TagShelf(store: to.store)
        let exam = try #require(await shelf.tag(named: "#exam")), lab = try #require(await shelf.tag(named: "lab")), secret = try #require(await shelf.tag(named: "secret"))
        let item = try await from.store.createNotebook(named: "Notes", in: "")
        guard case .opened(let notebook) = await from.checkout(item.relativePath, schedule: fast) else { Issue.record("it does not open"); return }
        let second = notebook.appendPage(), third = notebook.appendPage()
        notebook.put(exam, on: notebook.pageIDs[0])
        notebook.put(lab, on: second)
        notebook.put(secret, on: third)
        try notebook.movePageToTrash(third)
        #expect(await notebook.close() == .clean)
        from.release(item.relativePath)
        // Renamed since, and one of that name is there already, in capitals.
        await shelf.rename(exam, to: "Midterm")
        let held = try #require(await theirs.tag(named: "MIDTERM"))
        await theirs.recolor(held, to: .purple)
        let data = try #require(try await SpudFile.data(of: notebook.notebookID, named: "Notes", from: from.store.space))
        #expect(data.range(of: Data("secret".utf8)) == nil && data.range(of: Data("Midterm".utf8)) != nil)
        let opened = try #require(try await to.importSpud(data, named: "", in: "") { _, _ in })
        await theirs.reload()
        #expect(theirs.tags.all.map(\.name) == ["lab", "MIDTERM"])
        let index = try await NotebookStore(space: to.store.space, notebookID: opened.notebookID!).load().index
        #expect(index.pageIDs.map { theirs.tags.tags(for: index.tags[$0]).map(\.name) } == [["MIDTERM"], ["lab"]])
        // And a copy in one library is of the same tags.
        let copy = try await from.duplicateNotebook(at: item.relativePath)
        let twin = try await NotebookStore(space: from.store.space, notebookID: copy.notebookID!).load().index
        #expect(twin.pageIDs.map { shelf.tags.tags(for: twin.tags[$0]).map(\.name) } == [["Midterm"], ["lab"]])
        withExtendedLifetime((scratch, other)) {}
    }

    @Test("A board has tags as a page does, through a rename, a copy and a close")
    func boards() async throws {
        let scratch = try Scratch("tags-board"), library = Library(store: try LibraryStore(base: scratch.root)), exam = tag("exam")
        let item = try await library.store.createWhiteboard(named: "Map", in: "")
        guard case .opened(let board) = await library.checkout(item.relativePath, schedule: fast) else { Issue.record("it does not open"); return }
        let first = board.pageIDs[0], second = board.addBoard(after: first)
        board.put(exam, on: second)
        board.nameBoard(second, "Cells")
        #expect(await board.close() == .clean)
        library.release(item.relativePath)
        let index = try await library.store.space.loadWhiteboard(item.notebookID!)
        #expect(index.tags == PageTags([second: [exam.id: exam.mark]]) && index.boards.map(\.name) == [nil, "Cells"])
        let copy = try await library.duplicateNotebook(at: item.relativePath)
        let twin = try await library.store.space.loadWhiteboard(copy.notebookID!)
        #expect(twin.boards.map { twin.tags[$0.id.page].values.map(\.name) } == [[], ["exam"]])
        withExtendedLifetime(scratch) {}
    }

    // MARK: The editor

    private func editor(_ name: String, pages: Int) async throws -> (Scratch, EditorViewModel, RecordingSurface) {
        let (scratch, notebook) = try await notebook(name, pages: pages)
        let surface = RecordingSurface(), binding = EditorBinding(notebook: notebook, surface: surface)
        surface.reporter = binding
        return (scratch, EditorViewModel(binding: binding, palette: ToolPalette(store: MemoryPaletteStore()), theme: .slate), surface)
    }

    @Test("The page's tags are the library's as it calls them now, the page keeps clear of their column while the notebook has some, and a card goes with its tag")
    func theEditor() async throws {
        let (scratch, editor, surface) = try await editor("tags-editor", pages: 2)
        editor.canvasHost.view.frame = CGRect(x: 0, y: 0, width: 834, height: 1210)
        editor.setChromeInsets(UIEdgeInsets(top: 70, left: 0, bottom: 20, right: 0))
        let bare = try #require(surface.chromeInsets.last), exam = tag("exam"), lab = tag("lab", .green), ids = editor.navigatorPages.map(\.id)
        editor.put(exam)
        editor.put(lab)
        #expect(editor.pageTags == [exam, lab])
        let kept = try #require(surface.chromeInsets.last)
        #expect(kept.right == bare.right + SideTabColumn.reserve && kept.top == bare.top)
        #expect(surface.pageTags.last == [ids[0]: [exam, lab]])
        editor.binding.pageBecameCurrent(ids[1])
        #expect(editor.pageTags.isEmpty && surface.chromeInsets.last == kept, "every page is one size")
        editor.binding.tagTouched(exam.id, at: .zero)
        #expect(editor.tagCard == nil, "that page has none")
        editor.binding.pageBecameCurrent(ids[0])
        editor.apply(tags: LibraryTags([exam.id: TagMark(name: "Midterm", color: .red), lab.id: lab.mark]))
        #expect(editor.pageTags.map(\.name) == ["lab", "Midterm"] && surface.pageTags.last?[ids[0]]?.last?.color == .red)
        editor.binding.tagTouched(exam.id, at: CGRect(x: 1, y: 2, width: 3, height: 4))
        #expect(editor.tagCard?.tag == exam.id && editor.tagCard?.frame.width == 3)
        // Deleted, or taken off, the card has nothing to be about.
        editor.apply(tags: LibraryTags([exam.id: nil, lab.id: lab.mark]))
        #expect(editor.tagCard == nil && editor.pageTags == [lab])
        editor.binding.tagTouched(nil, at: .zero)
        #expect(editor.tagCard != nil, "the label of the rest")
        editor.dismissTagCard()
        editor.take(lab)
        #expect(editor.pageTags.isEmpty && surface.chromeInsets.last == bare)
        // Read only, one is still the way to the others.
        editor.put(lab)
        editor.setReading(true)
        editor.binding.tagTouched(lab.id, at: .zero)
        #expect(editor.tagCard?.tag == lab.id)
        editor.take(lab)
        editor.put(exam)
        #expect(editor.pageTags == [lab])
        withExtendedLifetime(scratch) {}
    }

    @Test("Whatever is done with tags and pages, in any order, what is shown is what the library calls what is held, and what is saved is what is held", arguments: [1, 2, 3] as [UInt64])
    func abuse(_ seed: UInt64) async throws {
        let scratch = try Scratch("tags-abuse-\(seed)"), library = Library(store: try LibraryStore(base: scratch.root)), shelf = TagShelf(store: library.store)
        let item = try await library.store.createNotebook(named: "Notes", in: "")
        guard case .opened(let notebook) = await library.checkout(item.relativePath, schedule: fast) else { Issue.record("it does not open"); return }
        for _ in 0..<3 { notebook.appendPage() }
        let editor = EditorViewModel(notebook: notebook, palette: ToolPalette(store: MemoryPaletteStore()), theme: .slate, pages: .matchApp) { _ in }
        shelf.onChange = { editor.apply(tags: $0) }
        var random = SeededRandom(seed: seed)
        let words = ["exam", "EXAM", "#lab", " quiz ", "", "ask in office hours", "exam 2"]
        for _ in 0..<140 {
            let pages = notebook.pageIDs, page = pages.randomElement(using: &random)!
            let any = shelf.tags.all.randomElement(using: &random) ?? tag("nowhere")
            editor.binding.pageBecameCurrent(page)
            switch Int.random(in: 0..<10, using: &random) {
            case 0, 1, 2: if let tag = await shelf.tag(named: words.randomElement(using: &random)!) { editor.put(tag) }
            case 3: editor.take(any)
            case 4: await shelf.rename(any, to: words.randomElement(using: &random)!)
            case 5: await shelf.recolor(any, to: LabelColor.all.randomElement(using: &random)!)
            case 6: await shelf.delete(any)
            case 7: editor.movePageToTrash(page)
            case 8: if let gone = editor.trashedPages.randomElement(using: &random) { editor.restorePage(gone.id) }
            default: editor.undo()
            }
            #expect(shelf.refusal == nil)
            #expect(Set(shelf.tags.all.map(\.key)).count == shelf.tags.all.count, "one tag a name")
            let shown = shelf.tags.tags(for: notebook.index.tags[editor.currentPageID])
            #expect(editor.pageTags == shown && Set(shown.map(\.key)).count == shown.count)
            #expect(shown.allSatisfy { shelf.tags.all.contains($0) }, "every one on a page is the library's")
        }
        await notebook.flush()
        #expect(try await NotebookStore(space: library.store.space, notebookID: notebook.notebookID).load().index.tags == notebook.index.tags)
        #expect(await editor.close() == .clean)
        withExtendedLifetime(scratch) {}
    }
}
