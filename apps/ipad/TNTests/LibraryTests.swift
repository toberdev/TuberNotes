import Foundation
import Testing
@testable import TNEditor
@testable import TNFormat
@testable import TNLibrary
@testable import TNModel
@testable import TNNotebook

@Suite("Library: the tree, the trash, the ledger")
@MainActor
struct LibraryTests {
    func makeLibrary(_ name: String) throws -> (Scratch, Library) {
        let scratch = try Scratch(name)
        return (scratch, Library(store: try LibraryStore(base: scratch.root)))
    }

    @Test("Create, list, rename, move: the tree round-trips and names validate")
    func tree() async throws {
        let (scratch, library) = try makeLibrary("lib-tree")
        defer { withExtendedLifetime(scratch) {} }
        let folder = try await library.store.createFolder(named: "Math", in: "")
        let notebook = try await library.store.createNotebook(named: "Algebra", in: "Math")
        #expect(notebook.relativePath == "Math/Algebra.tubernotes")
        #expect(try await library.store.list(folder: "Math").map(\.name) == ["Algebra"])
        let renamed = try await library.rename(at: notebook.relativePath, to: "Algebra II")
        #expect(renamed.relativePath == "Math/Algebra II.tubernotes")
        let moved = try await library.move(at: renamed.relativePath, toFolder: "")
        #expect(moved.relativePath == "Algebra II.tubernotes")
        #expect(try await library.store.list(folder: "").map(\.name) == ["Algebra II", "Math"])
        await #expect(throws: LibraryError.invalidName("../x")) { try await library.store.createFolder(named: "../x", in: "") }
        await #expect(throws: LibraryError.destinationInsideSource) { try await library.move(at: folder.relativePath, toFolder: "Math") }
        #expect(await library.store.folderID(of: "Math") != nil)
    }

    @Test("Creating under a taken name lands on the first free Name (n); renaming onto one refuses")
    func takenNames() async throws {
        let (scratch, library) = try makeLibrary("lib-taken-names")
        defer { withExtendedLifetime(scratch) {} }
        _ = try await library.store.createNotebook(named: "New notebook", in: "")
        let second = try await library.store.createNotebook(named: "New notebook", in: "")
        let third = try await library.store.createNotebook(named: "New notebook", in: "")
        #expect(second.relativePath == "New notebook (1).tubernotes")
        #expect(third.relativePath == "New notebook (2).tubernotes")
        _ = try await library.store.createFolder(named: "New folder", in: "")
        let folder = try await library.store.createFolder(named: "New folder", in: "")
        #expect(folder.relativePath == "New folder (1)")
        await #expect(throws: LibraryError.alreadyExists("New notebook (1)")) {
            try await library.rename(at: third.relativePath, to: "New notebook (1)")
        }
    }

    @Test("Two creates in flight under one name land as two notebooks under two names")
    func concurrentCreatesClaimDistinctNames() async throws {
        let (scratch, library) = try makeLibrary("lib-concurrent-create")
        defer { withExtendedLifetime(scratch) {} }
        let store = library.store
        async let first = store.createNotebook(named: "New notebook", in: "")
        async let second = store.createNotebook(named: "New notebook", in: "")
        let made = try await [first, second]
        #expect(Set(made.map(\.relativePath)) == ["New notebook.tubernotes", "New notebook (1).tubernotes"])
        let ids = made.compactMap(\.notebookID)
        #expect(Set(ids).count == 2)
        #expect(Set(try await store.list(folder: "").compactMap(\.notebookID)) == Set(ids))
    }

    @Test("A move into the current parent returns the item and writes nothing")
    func movingIntoTheCurrentParent() async throws {
        let (scratch, library) = try makeLibrary("lib-move-nowhere")
        defer { withExtendedLifetime(scratch) {} }
        _ = try await library.store.createFolder(named: "Drafts", in: "")
        let item = try await library.store.createNotebook(named: "Essay", in: "Drafts")
        let before = try await library.store.list(folder: "Drafts")

        let stayed = try await library.move(at: item.relativePath, toFolder: "Drafts")
        #expect(stayed.relativePath == item.relativePath)
        #expect(try await library.store.list(folder: "Drafts") == before)

        // And at the root, where the parent path is the empty string.
        let loose = try await library.store.createNotebook(named: "Loose", in: "")
        let alsoStayed = try await library.move(at: loose.relativePath, toFolder: "")
        #expect(alsoStayed.relativePath == loose.relativePath)
        #expect(try await library.store.list(folder: "").map(\.name) == ["Drafts", "Loose"])
    }

    @Test("The tree lists everything under a folder, depth first, by full path")
    func listingTheTree() async throws {
        let (scratch, library) = try makeLibrary("lib-tree-walk")
        defer { withExtendedLifetime(scratch) {} }
        _ = try await library.store.createFolder(named: "Term", in: "")
        _ = try await library.store.createFolder(named: "Week 1", in: "Term")
        _ = try await library.store.createNotebook(named: "Deep", in: "Term/Week 1")
        _ = try await library.store.createNotebook(named: "Loose", in: "")

        let whole = try await library.store.listTree(under: "")
        #expect(whole.map(\.relativePath) == [
            "Loose.tubernotes",
            "Term",
            "Term/Week 1",
            "Term/Week 1/Deep.tubernotes",
        ])
        #expect(whole.last?.parentPath == "Term/Week 1")
        #expect(whole.first?.parentPath == "")

        // Under a folder, the root's other items are not in it.
        #expect(try await library.store.listTree(under: "Term").map(\.relativePath) == [
            "Term/Week 1",
            "Term/Week 1/Deep.tubernotes",
        ])
    }

    @Test("Checkout is exclusive: a second checkout, during the open or after it, says alreadyOpen, a trash refuses, release lifts both")
    func ledger() async throws {
        let (scratch, library) = try makeLibrary("lib-ledger")
        defer { withExtendedLifetime(scratch) {} }
        let item = try await library.store.createNotebook(named: "Notes", in: "")
        let first = Task { await library.checkout(item.relativePath) }
        await Task.yield()
        try #require(library.isCheckedOut(item.relativePath), "the first open is in flight")
        guard case .alreadyOpen(let waited) = await library.checkout(item.relativePath),
              case .opened(let notebook) = await first.value else {
            Issue.record("the first checkout must open and the second wait for it"); return
        }
        #expect(waited == notebook.notebookID)
        guard case .alreadyOpen(let id) = await library.checkout(item.relativePath) else { Issue.record("second checkout opened"); return }
        #expect(id == notebook.notebookID)
        await #expect(throws: LibraryError.notebookIsOpen(name: "Notes")) { try await library.trash(at: item.relativePath) }
        #expect(library.isCheckedOut(item.relativePath))
        #expect(await notebook.close() == .clean)
        library.release(item.relativePath)
        #expect(!library.isCheckedOut(item.relativePath))
        _ = try await library.trash(at: item.relativePath)
    }

    @Test("An open notebook is renamed and moved, by itself and with its folder, and stays the one that is open")
    func openNotebooksMove() async throws {
        let (scratch, library) = try makeLibrary("lib-open-moves")
        defer { withExtendedLifetime(scratch) {} }
        var told: [[String: String]] = []
        library.onMove = { told.append($0) }
        for name in ["Term", "Archive"] { _ = try await library.store.createFolder(named: name, in: "") }
        let item = try await library.store.createNotebook(named: "Notes", in: "")
        guard case .opened(let notebook) = await library.checkout(item.relativePath, schedule: fast) else { Issue.record("open failed"); return }
        let page = notebook.pageIDs[0]
        notebook.windowChanged(to: [page])
        try await waitUntil { notebook.state(of: page)?.content != nil }
        notebook.inkChanged(on: page, TestInk.drawing(strokes: 2))

        _ = try await library.move(at: "Notes.tubernotes", toFolder: "Term")
        _ = try await library.rename(at: "Term/Notes.tubernotes", to: "Plan")
        _ = try await library.move(at: "Term", toFolder: "Archive")
        #expect(told == [
            ["Notes.tubernotes": "Term/Notes.tubernotes"],
            ["Term/Notes.tubernotes": "Term/Plan.tubernotes"],
            ["Term/Plan.tubernotes": "Archive/Term/Plan.tubernotes"],
        ])
        let now = "Archive/Term/Plan.tubernotes"
        #expect(library.path(of: notebook.notebookID) == now)
        guard case .alreadyOpen(notebook.notebookID) = await library.checkout(now) else { Issue.record("it opened twice"); return }
        // Nothing is told of a move that changes no path, or one refused.
        _ = try await library.move(at: "Archive/Term", toFolder: "Archive")
        await #expect(throws: LibraryError.destinationInsideSource) { try await library.move(at: "Archive", toFolder: "Archive/Term") }
        #expect(told.count == 3 && library.isCheckedOut(now))
        await #expect(throws: LibraryError.notebookIsOpen(name: "Plan")) { try await library.trash(at: "Archive") }

        // What was drawn before it moved is saved after.
        #expect(await notebook.close() == .clean)
        library.release(now)
        guard case .opened(let again) = await library.checkout(now) else { Issue.record("it did not open again"); return }
        again.windowChanged(to: [page])
        try await waitUntil { again.state(of: page)?.content != nil }
        #expect(again.state(of: page)?.content?.ink.strokes.count == 2)
        // One whose saves are given up as it moves leaves the ledger too.
        async let moved = library.move(at: now, toFolder: "")
        await library.discard(library.path(of: again.notebookID) ?? now)
        _ = try await moved
        #expect(library.path(of: again.notebookID) == nil && !library.isLocked("Archive") && !library.isCheckedOut("Plan.tubernotes"))
    }

    @Test("A move waits for a notebook that is still opening, and takes it along")
    func moveDuringAnOpen() async throws {
        let (scratch, library) = try makeLibrary("lib-move-opening")
        defer { withExtendedLifetime(scratch) {} }
        _ = try await library.store.createFolder(named: "Term", in: "")
        for round in 0..<20 {
            let item = try await library.store.createNotebook(named: "Notes \(round)", in: "")
            let outcome = Task { await library.checkout(item.relativePath) }
            while !library.isCheckedOut(item.relativePath) { await Task.yield() }
            let moved = try await library.move(at: item.relativePath, toFolder: "Term")
            guard case .opened(let notebook) = await outcome.value else { Issue.record("round \(round): the open failed"); return }
            #expect(library.path(of: notebook.notebookID) == moved.relativePath && !library.isCheckedOut(item.relativePath))
            #expect(await notebook.close() == .clean)
            library.release(moved.relativePath)
        }
    }

    @Test("Two checkouts of an unreadable notebook both report its format fault")
    func concurrentCheckoutsReportTheRealFault() async throws {
        let (scratch, library) = try makeLibrary("lib-concurrent-fault")
        defer { withExtendedLifetime(scratch) {} }
        let item = try await library.store.createNotebook(named: "Broken", in: "")
        try await library.store.space.breakIndex(of: try #require(item.notebookID))

        let first = Task { await library.checkout(item.relativePath) }
        await Task.yield()
        try #require(library.isCheckedOut(item.relativePath), "the first open is in flight")
        let second = await library.checkout(item.relativePath)
        guard case .failed(let fault) = await first.value, case .failed(let waited) = second else {
            Issue.record("an unreadable notebook must not open"); return
        }
        guard case .format = fault else { Issue.record("the open must refuse by the format, got \(fault)"); return }
        #expect(waited == fault)
        #expect(!library.isCheckedOut(item.relativePath))
    }

    @Test("A checkout waits behind a trash of its path, and racing one never opens a notebook the trash took")
    func checkoutWaitsForAnInFlightTrash() async throws {
        let (scratch, library) = try makeLibrary("lib-trash-race")
        defer { withExtendedLifetime(scratch) {} }
        // The trash holds its path and suspends on the store; the checkout
        // runs next on the main actor, so without the wait it would claim.
        let held = try await library.store.createNotebook(named: "Notes", in: "").relativePath
        let trash = Task { try await library.trash(at: held) }
        let checkout = Task { await library.checkout(held) }
        await Task.yield()
        #expect(!library.isCheckedOut(held), "the checkout waits behind the trash's hold")
        guard case .failed(.itemNotFound(held)) = await checkout.value else {
            Issue.record("the waiting checkout must find no notebook"); return
        }
        let trashed = await trash.result
        #expect(throws: Never.self) { try trashed.get() }

        for round in 0..<50 {
            let path = try await library.store.createNotebook(named: "Notes", in: "").relativePath
            let trash = Task { try await library.trash(at: path) }
            async let outcome = library.checkout(path)
            let trashed = await trash.result
            let listed = try await library.store.list(folder: "").contains { $0.relativePath == path }
            switch await outcome {
            case .opened(let notebook):
                #expect(listed, "round \(round): an open notebook is where it was opened")
                #expect(throws: LibraryError.notebookIsOpen(name: "Notes")) { try trashed.get() }
                #expect(await notebook.close() == .clean)
                library.release(path)
                _ = try await library.trash(at: path)
            case .failed(.itemNotFound(path)):
                #expect(!listed, "round \(round)")
                #expect(throws: Never.self) { try trashed.get() }
            case let other:
                Issue.record("round \(round): \(other)")
            }
        }
    }

    @Test("A discard stops the save engine before the checkout ends, and nothing more is written")
    func discardStopsTheSaveEngine() async throws {
        let (scratch, library) = try makeLibrary("lib-discard")
        defer { withExtendedLifetime(scratch) {} }
        let item = try await library.store.createNotebook(named: "Notes", in: "")
        guard case .opened(let notebook) = await library.checkout(item.relativePath, schedule: fast) else { Issue.record("open failed"); return }
        let page = notebook.pageIDs[0]
        notebook.windowChanged(to: [page])
        try await waitUntil { notebook.state(of: page)?.content != nil }
        let id = try #require(item.notebookID)
        let before = try await library.store.space.patches(of: id)
        notebook.inkChanged(on: page, TestInk.drawing(strokes: 2))
        #expect(notebook.debounce != nil, "the edit armed a pass")

        await library.discard(item.relativePath)
        #expect(notebook.isClosed)
        #expect(notebook.debounce == nil && notebook.currentSave == nil)
        #expect(!library.isCheckedOut(item.relativePath))
        try await Task.sleep(for: .milliseconds(200))   // well past the pass's 20 ms debounce
        #expect(try await library.store.space.patches(of: id) == before)
    }

    @Test("A folder holding an open notebook is locked too, and the refusal names the notebook")
    func ancestorLock() async throws {
        let (scratch, library) = try makeLibrary("lib-ancestor")
        defer { withExtendedLifetime(scratch) {} }
        _ = try await library.store.createFolder(named: "Work", in: "")
        let item = try await library.store.createNotebook(named: "Plan", in: "Work")
        guard case .opened(let notebook) = await library.checkout(item.relativePath) else { Issue.record("open failed"); return }
        #expect(library.isLocked("Work"))
        await #expect(throws: LibraryError.notebookIsOpen(name: "Plan")) { try await library.trash(at: "Work") }
        #expect(await notebook.close() == .clean)
        library.release(item.relativePath)
        #expect(!library.isLocked("Work"))
    }

    @Test("Trash and recover restores the original name; a collision suffixes; a vanished origin lands at the root")
    func trashRoundTrip() async throws {
        let (scratch, library) = try makeLibrary("lib-trash")
        defer { withExtendedLifetime(scratch) {} }
        _ = try await library.store.createFolder(named: "Old", in: "")
        let item = try await library.store.createNotebook(named: "Journal", in: "Old")
        let entry = try await library.trash(at: item.relativePath)
        #expect(entry.name == "Journal")
        #expect(try await library.store.list(folder: "Old").isEmpty)
        let listed = try await library.store.listTrash()
        #expect(listed.map(\.id) == [entry.id])
        let recovered = try await library.store.recover(entry)
        #expect(recovered.relativePath == "Old/Journal.tubernotes")

        // Collision: trash it, create another with the same name, recover.
        let again = try await library.trash(at: recovered.relativePath)
        _ = try await library.store.createNotebook(named: "Journal", in: "Old")
        #expect(try await library.store.recover(again).relativePath == "Old/Journal (1).tubernotes")

        // Vanished origin: trash the notebook, then trash its folder, recover the notebook.
        let third = try await library.trash(at: "Old/Journal (1).tubernotes")
        _ = try await library.trash(at: "Old")
        #expect(try await library.store.recover(third).relativePath == "Journal (1).tubernotes")
    }

    @Test("A recovery and a duplicate land on the first free Name (n), as a create does")
    func recoverUsesFreeName() async throws {
        let (scratch, library) = try makeLibrary("lib-recover-free-name")
        defer { withExtendedLifetime(scratch) {} }
        let journal = try await library.store.createNotebook(named: "Journal", in: "")
        let trashedNotebook = try await library.trash(at: journal.relativePath)
        _ = try await library.store.createNotebook(named: "Journal", in: "")
        _ = try await library.store.createNotebook(named: "Journal", in: "")
        #expect(try await library.store.recover(trashedNotebook).relativePath == "Journal (2).tubernotes")

        let term = try await library.store.createFolder(named: "Term", in: "")
        let trashedFolder = try await library.trash(at: term.relativePath)
        _ = try await library.store.createFolder(named: "Term", in: "")
        let recovered = try await library.store.recover(trashedFolder)
        #expect(recovered.relativePath == "Term (1)")
        #expect(recovered.folderID == term.folderID)

        #expect(try await library.duplicateNotebook(at: "Journal.tubernotes").relativePath == "Journal copy.tubernotes")
        #expect(try await library.duplicateNotebook(at: "Journal.tubernotes").relativePath == "Journal copy (1).tubernotes")
    }

    @Test("Duplicate mints identities of its own for the notebook and its pages, and the copy's ink, layers and links read")
    func duplicate() async throws {
        let (scratch, library) = try makeLibrary("lib-dup")
        defer { withExtendedLifetime(scratch) {} }
        let item = try await library.store.createNotebook(named: "Source", in: "")
        guard case .opened(let notebook) = await library.checkout(item.relativePath, schedule: fast) else { Issue.record("open failed"); return }
        let page = notebook.pageIDs[0]
        let second = notebook.appendPage(after: page)
        notebook.windowChanged(to: [page, second])
        try await waitUntil { notebook.state(of: page)?.content != nil && notebook.state(of: second)?.content != nil }
        notebook.inkChanged(on: page, TestInk.drawing(strokes: 4))
        try await notebook.addLayer(Fixture.imageLayer().withRaised(1_800_000_000_000), assetData: try Fixture.imageData(width: 30, height: 20), on: page)
        try notebook.addLinkLayer(on: second, rect: PageRect(x: 10, y: 10, width: 100, height: 40), target: .internalPage(page))
        notebook.bookmark(second, titled: "Two")
        #expect(await notebook.close() == .clean)
        library.release(item.relativePath)

        let copy = try await library.duplicateNotebook(at: item.relativePath)
        #expect(copy.relativePath == "Source copy.tubernotes")
        let original = try await library.store.notebookStore(at: item.relativePath).load()
        let duplicated = try await library.store.notebookStore(at: copy.relativePath)
        let copied = try await duplicated.load()
        #expect(copied.index.notebookID != original.index.notebookID)
        #expect(copied.index.pages.count == 2 && Set(copied.index.pageIDs).isDisjoint(with: original.index.pageIDs))
        #expect(copied.index.bookmarks == [PageBookmark(page: copied.index.pageIDs[1], title: "Two")])
        let first = try await duplicated.loadPage(copied.index.pageIDs[0])
        #expect(first.faults.isEmpty)
        #expect(try Ink(data: try #require(first.inkArchive)).strokes.count == 4)
        #expect(first.layers.map(\.raised) == [1_800_000_000_000], "raised above the ink as it was")
        let link = try await duplicated.loadPage(copied.index.pageIDs[1]).layers.first
        guard case .link(let target) = link?.payload else { Issue.record("the link did not copy"); return }
        #expect(target.target == .internalPage(copied.index.pageIDs[0]), "a link inside the notebook names the copy's page")

        // The original is untouched by the copy.
        let held = try await library.store.notebookStore(at: item.relativePath).loadPage(page)
        #expect(held.faults.isEmpty && held.layers.count == 1)
        #expect(try Ink(data: try #require(held.inkArchive)).strokes.count == 4)
    }

    @Test("An open notebook is duplicated with what has not been saved yet, and stays open; one still opening is let finish")
    func duplicatingAnOpenNotebook() async throws {
        let (scratch, library) = try makeLibrary("lib-dup-open")
        defer { withExtendedLifetime(scratch) {} }
        let item = try await library.store.createNotebook(named: "Master", in: "")
        let opening = Task { await library.checkout(item.relativePath, schedule: SaveSchedule()) }
        await Task.yield()
        #expect(try await library.duplicateNotebook(at: item.relativePath).name == "Master copy")
        guard case .opened(let notebook) = await opening.value else { Issue.record("open failed"); return }
        let page = notebook.pageIDs[0]
        notebook.windowChanged(to: [page])
        try await waitUntil { notebook.state(of: page)?.content != nil }
        notebook.inkChanged(on: page, TestInk.drawing(strokes: 3))
        #expect(notebook.isDirty)

        let copy = try await library.store.notebookStore(at: try await library.duplicateNotebook(at: item.relativePath).relativePath)
        let copied = try await copy.loadPage(try await copy.load().index.pageIDs[0])
        #expect(try Ink(data: try #require(copied.inkArchive)).strokes.count == 3)
        #expect(library.isCheckedOut(item.relativePath) && !notebook.isClosed)
        #expect(await notebook.close() == .clean)
        library.release(item.relativePath)
    }

    @Test("A duplicate keeps a page that does not read, refused in the copy as in the original")
    func aDuplicateKeepsARefusedPage() async throws {
        let (scratch, library) = try makeLibrary("lib-dup-refused")
        defer { withExtendedLifetime(scratch) {} }
        let item = try await library.store.createNotebook(named: "Source", in: "")
        let source = try await library.store.notebookStore(at: item.relativePath)
        let page = try await source.load().index.pageIDs[0]
        try await library.store.space.breakPage(page, of: source.notebookID)

        let copy = try await library.duplicateNotebook(at: item.relativePath)
        let duplicated = try await library.store.notebookStore(at: copy.relativePath)
        let copiedPage = try await duplicated.load().index.pageIDs[0]
        #expect(try await source.loadPage(page).faults.count == 1)
        #expect(try await duplicated.loadPage(copiedPage).faults.count == 1)
    }

    @Test("The identity index resolves live, trashed, and missing, and survives a move")
    func identities() async throws {
        let (scratch, library) = try makeLibrary("lib-ids")
        defer { withExtendedLifetime(scratch) {} }
        _ = try await library.store.createFolder(named: "A", in: "")
        let item = try await library.store.createNotebook(named: "Linked", in: "A")
        let id = try #require(item.notebookID)
        try await library.refreshIdentities()
        #expect(library.identities.resolve(id) == .live(path: item.relativePath))
        let moved = try await library.move(at: item.relativePath, toFolder: "")
        try await library.refreshIdentities()
        #expect(library.identities.resolve(id) == .live(path: moved.relativePath))
        let entry = try await library.trash(at: moved.relativePath)
        try await library.refreshIdentities()
        #expect(library.identities.resolve(id) == .trashed(container: entry.id))
        try await library.store.deletePermanently(entry)
        try await library.refreshIdentities()
        #expect(library.identities.resolve(id) == .missing)
    }

    @Test("A notebook created at a stated size and paper has exactly that one page")
    func createNotebookAtAStatedSizeAndPaper() async throws {
        let (scratch, library) = try makeLibrary("lib-page-size")
        defer { withExtendedLifetime(scratch) {} }
        let a5 = try #require(PageSize.a5.geometry(.portrait))
        let item = try await library.store.createNotebook(named: "Pocket", in: "", geometry: a5, paper: .lined)

        let loaded = try await library.store.notebookStore(at: item.relativePath).load()
        #expect(loaded.pageFaults.isEmpty)
        #expect(loaded.index.pages.count == 1)
        let record = try #require(loaded.index.pages.first)
        #expect(record.geometry == a5)
        #expect(record.paper == .drawn(.lined))
    }

    @Test("A listed item carries its identity and when it was made")
    func identityAndCreationDate() async throws {
        let (scratch, library) = try makeLibrary("lib-identity")
        defer { withExtendedLifetime(scratch) {} }
        let before = Date()
        _ = try await library.store.createFolder(named: "Term", in: "")
        _ = try await library.store.createNotebook(named: "Physics", in: "Term")
        let after = Date()

        let notebook = try #require(try await library.store.list(folder: "Term").first)
        let loaded = try await library.store.notebookStore(at: notebook.relativePath).load()
        #expect(notebook.createdAt == loaded.index.createdAt)
        #expect(notebook.folderID == nil)
        #expect(notebook.identity == .notebook(loaded.index.notebookID))

        let folder = try #require(try await library.store.list(folder: "").first)
        #expect(folder.notebookID == nil)
        #expect(folder.folderID == (await library.store.folderID(of: "Term")))
        #expect(folder.identity == .folder(try #require(folder.folderID)))
        #expect(folder.createdAt >= before && folder.createdAt <= after)
    }

    @Test("A cover source is the first page, at the version the listing shows")
    func coverSource() async throws {
        let (scratch, library) = try makeLibrary("lib-cover-source")
        defer { withExtendedLifetime(scratch) {} }
        let a5 = try #require(PageSize.a5.geometry(.portrait))
        let item = try await library.store.createNotebook(named: "Sketch", in: "", geometry: a5, paper: .grid)

        let source = try await library.store.coverSource(of: try #require(item.notebookID))
        let loaded = try await library.store.notebookStore(at: item.relativePath).load()
        #expect(source.pageID == loaded.index.pageIDs[0])
        #expect(source.geometry == a5)
        #expect(source.paper == .drawn(.grid))
        #expect(source.bytes.faults.isEmpty)
        let listed = try #require(try await library.store.list(folder: "").first { $0.kind == .notebook })
        #expect(source.version == listed.mark)
    }

    @Test("listFolders sees folders only; emptyTrash takes every notebook in it out of the space")
    func foldersAndEmptyTrash() async throws {
        let (scratch, library) = try makeLibrary("lib-folders-empty")
        defer { withExtendedLifetime(scratch) {} }
        _ = try await library.store.createFolder(named: "Archive", in: "")
        _ = try await library.store.createFolder(named: "Current", in: "")
        let notebook = try await library.store.createNotebook(named: "Loose", in: "")
        #expect(try await library.store.listFolders(in: "").map(\.name) == ["Archive", "Current"])
        #expect(try await library.store.listFolders(in: "Archive").isEmpty)

        let inside = try await library.store.createNotebook(named: "Inside", in: "Current")
        _ = try await library.trash(at: notebook.relativePath)
        _ = try await library.trash(at: "Current")
        #expect(try await library.store.listTrash().count == 2)
        try await library.store.emptyTrash()
        #expect(try await library.store.listTrash().isEmpty)
        for made in [notebook, inside] {
            #expect(try await library.store.space.patches(of: try #require(made.notebookID)) == 0, "\(made.name) left patches")
        }
        #expect(try await library.store.listTree(under: "").map(\.name) == ["Archive"])
    }

    @Test("A big trash empties at once, and its notebooks go after, by the next app too; what was trashed on its own inside one that goes stays")
    func bigTrash() async throws {
        let (scratch, library) = try makeLibrary("lib-big-trash")
        defer { withExtendedLifetime(scratch) {} }
        let store = library.store
        _ = try await store.createFolder(named: "Import", in: "")
        var inside: [NotebookID] = []
        for n in 0..<90 { inside.append(try #require(try await store.createNotebook(named: "\(n)", in: "Import").notebookID)) }
        let own = try await store.createNotebook(named: "Own", in: "Import")
        _ = try await library.trash(at: own.relativePath)
        let folder = try await library.trash(at: "Import")

        try await store.deleteFromTrash([folder])
        #expect(try await store.listTrash().map(\.name) == ["Own"], "out of the trash before anything it held has gone")
        #expect(try await store.space.patches(of: inside[0]) > 0)
        await #expect(throws: LibraryError.self, "it is there no more") { try await store.deleteFromTrash([folder]) }

        // The app was closed there: the next one goes on with it.
        let next = try LibraryStore(base: scratch.root)
        #expect(try await next.space.libraryDropDeleted(), "there are more than go in one turn")
        // Not taken for what another iPad deleted and this one had changed.
        for id in await next.space.deleted { try await next.space.libraryKeep(id) }
        try await next.finishDeleting()
        for id in inside { #expect(try await next.space.patches(of: id) == 0) }
        #expect(await next.space.deleted.isEmpty)
        #expect(try await next.listTrash().map(\.name) == ["Own"])
        #expect(try await next.space.patches(of: try #require(own.notebookID)) > 0)

        // Everything, one inside another.
        _ = try await next.createFolder(named: "Outer", in: "")
        let deep = try await next.createNotebook(named: "Deep", in: "Outer")
        _ = try await next.trash(at: deep.relativePath)
        _ = try await next.trash(at: "Outer")
        try await next.emptyTrash()
        #expect(try await next.listTrash().isEmpty)
        #expect(try await next.space.patches(of: try #require(deep.notebookID)) == 0)
    }

    @Test("A star round-trips, and the listing mixes kinds across parents")
    func favorites() async throws {
        let (scratch, library) = try makeLibrary("lib-favorites")
        defer { withExtendedLifetime(scratch) {} }
        let work = try await library.store.createFolder(named: "Work", in: "")
        let plan = try await library.store.createNotebook(named: "Plan", in: "Work")
        _ = try await library.store.createNotebook(named: "Loose", in: "")
        #expect(try await library.store.favorites().isEmpty)

        let folderIdentity = try #require(work.identity)
        let notebookIdentity = try #require(plan.identity)
        try await library.store.setFavorite(folderIdentity, true)
        try await library.store.setFavorite(notebookIdentity, true)
        #expect(try await library.store.favorites() == [folderIdentity, notebookIdentity])
        #expect(try await library.store.listFavorites().map(\.relativePath) == ["Work", "Work/Plan.tubernotes"])

        try await library.store.setFavorite(folderIdentity, false)
        #expect(try await library.store.listFavorites().map(\.relativePath) == ["Work/Plan.tubernotes"])
    }

    @Test("A star follows the item through rename, move, trash, and recovery")
    func favoriteSurvivesEveryMove() async throws {
        let (scratch, library) = try makeLibrary("lib-favorite-survives")
        defer { withExtendedLifetime(scratch) {} }
        _ = try await library.store.createFolder(named: "Drafts", in: "")
        let item = try await library.store.createNotebook(named: "Essay", in: "Drafts")
        let identity = try #require(item.identity)
        try await library.store.setFavorite(identity, true)

        let renamed = try await library.rename(at: item.relativePath, to: "Essay II")
        #expect(try await library.store.listFavorites().map(\.relativePath) == [renamed.relativePath])
        let moved = try await library.move(at: renamed.relativePath, toFolder: "")
        #expect(try await library.store.listFavorites().map(\.relativePath) == [moved.relativePath])

        let entry = try await library.trash(at: moved.relativePath)
        #expect(try await library.store.listFavorites().isEmpty)
        #expect(try await library.store.favorites() == [identity])
        let recovered = try await library.store.recover(entry)
        #expect(try await library.store.listFavorites().map(\.relativePath) == [recovered.relativePath])
    }

    @Test("A folder's colour and symbol round trip, and a new folder is plain")
    func decoration() async throws {
        let (scratch, library) = try makeLibrary("lib-decoration")
        defer { withExtendedLifetime(scratch) {} }
        let made = try await library.store.createFolder(named: "Term", in: "")
        #expect(made.decoration == .plain)
        #expect(made.decoration?.color == .neutral)
        #expect(made.decoration?.symbol == .folder)

        let chosen = FolderDecoration(color: .blue, symbol: .star)
        try await library.store.setDecoration(chosen, at: "Term")
        #expect(try await library.store.list(folder: "").first?.decoration == chosen)
        // Decorating reads the identity back rather than minting one.
        #expect(await library.store.folderID(of: "Term") == made.folderID)

        // A notebook has no sidecar, so it has no decoration and cannot take
        // one.
        let essay = try await library.store.createNotebook(named: "Essay", in: "")
        #expect(essay.decoration == nil)
        await #expect(throws: LibraryError.notAFolder(essay.relativePath)) {
            try await library.store.setDecoration(chosen, at: essay.relativePath)
        }
    }

    @Test("A folder is made with the look it was given, and a symbol this build does not draw is kept as it is")
    func aSymbolIsKeptByName() async throws {
        let (scratch, library) = try makeLibrary("lib-symbol-kept")
        defer { withExtendedLifetime(scratch) {} }
        let newer = FolderSymbol(rawValue: "a symbol from a newer build")
        let made = try await library.store.createFolder(named: "Term", in: "", decoration: FolderDecoration(color: .green, symbol: newer))
        let identity = try #require(made.identity)
        try await library.store.setFavorite(identity, true)

        // Nothing about the folder is lost to it.
        let listed = try #require(try await library.store.list(folder: "").first)
        #expect(listed.fault == nil && listed.identity == identity)
        #expect(listed.decoration == FolderDecoration(color: .green, symbol: newer))
        #expect(try await library.store.listFavorites().map(\.name) == ["Term"])

        // A new color alone leaves it, in the record as in the listing.
        try await library.store.setDecoration(FolderDecoration(color: .red, symbol: try #require(listed.decoration).symbol), at: "Term")
        let written = try jsonObject(Codecs.encode(try await library.store.folderFile(of: "Term")))
        #expect(written["symbol"] as? String == newer.rawValue)
        #expect(written["color"] as? String == "red")
        #expect(await library.store.folderID(of: "Term") == made.folderID)
    }

    @Test("Decoration follows the folder through rename, move, trash, and recovery")
    func decorationSurvivesEveryMove() async throws {
        let (scratch, library) = try makeLibrary("lib-decoration-survives")
        defer { withExtendedLifetime(scratch) {} }
        _ = try await library.store.createFolder(named: "Archive", in: "")
        _ = try await library.store.createFolder(named: "Term", in: "")
        let chosen = FolderDecoration(color: .purple, symbol: .school)
        try await library.store.setDecoration(chosen, at: "Term")

        let renamed = try await library.rename(at: "Term", to: "Autumn")
        #expect(renamed.decoration == chosen)
        let moved = try await library.move(at: renamed.relativePath, toFolder: "Archive")
        #expect(moved.decoration == chosen)

        let entry = try await library.trash(at: moved.relativePath)
        let recovered = try await library.store.recover(entry)
        #expect(recovered.decoration == chosen)
    }

    @Test("A folder record this build cannot read lists the folder with its fault and no identity, and what it holds")
    func anUnreadableFolderRecordIsListedLoudly() async throws {
        let (scratch, library) = try makeLibrary("lib-folder-unreadable")
        defer { withExtendedLifetime(scratch) {} }
        let made = try await library.store.createFolder(named: "Term", in: "")
        let identity = try #require(made.identity)
        try await library.store.setFavorite(identity, true)
        _ = try await library.store.createNotebook(named: "Essay", in: "Term")
        let written = try jsonObject(Codecs.encode(try await library.store.folderFile(of: "Term")))

        var chartreuse = written
        chartreuse["color"] = "chartreuse"
        var newer = written
        newer["formatVersion"] = FolderFile.currentFormatVersion + 1
        newer["tint"] = "blue"
        var short = written
        short.removeValue(forKey: "symbol")
        for (record, reason) in [
            (try jsonData(chartreuse), "chartreuse"),
            (try jsonData(newer), FormatFault.newerFormat(found: FolderFile.currentFormatVersion + 1).description),
            (try jsonData(short), "missing key symbol"),
            (Data(), "corrupt JSON"),
        ] {
            try await library.store.space.setRootField("folder", record, on: made.folderID!.raw)
            let listed = try #require(try await library.store.list(folder: "").first)
            #expect(listed.name == "Term")
            #expect(listed.decoration == nil && listed.folderID == nil && listed.identity == nil)
            let fault = try #require(listed.fault, "\(reason)")
            #expect(fault.description.hasPrefix("Term can't be read: "), "\(fault)")
            #expect(fault.description.contains(reason), "\(fault)")
            #expect(try await library.store.list(folder: "Term").map(\.name) == ["Essay"])
            #expect(try await library.store.listFavorites().isEmpty, "a folder with no identity has no star")
            await #expect(throws: fault) {
                try await library.store.setDecoration(FolderDecoration(color: .red, symbol: .star), at: "Term")
            }
        }
    }

    @Test("Two entries naming one notebook are both listed, a link to it is collided, and neither is rewritten")
    func collidedEntriesAreBothListed() async throws {
        let (scratch, library) = try makeLibrary("lib-collide")
        defer { withExtendedLifetime(scratch) {} }
        let item = try await library.store.createNotebook(named: "One", in: "")
        let id = try #require(item.notebookID)
        try await library.store.space.enterAgain(id, named: "Two")
        let patches = try await library.store.space.patches(of: id)

        try await library.refreshIdentities()
        #expect(try await library.store.list(folder: "").map(\.notebookID) == [id, id])
        #expect(library.identities.live == [id: "One.tubernotes"])
        #expect(library.identities.collisions == ["Two.tubernotes": id])
        #expect(library.identities.resolve(id) == .collided)
        #expect(try await library.store.space.patches(of: id) == patches)
    }

    @Test("A collided path does not open, and neither does a path whose identity another checkout holds")
    func checkoutOfACollidedPathIsRefused() async throws {
        let (scratch, library) = try makeLibrary("lib-collide-checkout")
        defer { withExtendedLifetime(scratch) {} }
        let item = try await library.store.createNotebook(named: "One", in: "")
        try await library.store.space.enterAgain(try #require(item.notebookID), named: "Two")

        // Before the index is built, only the ledger can see the collision.
        guard case .opened(let two) = await library.checkout("Two.tubernotes") else { Issue.record("open failed"); return }
        guard case .failed(.identityCollision("One.tubernotes")) = await library.checkout("One.tubernotes") else {
            Issue.record("a second checkout under one identity must refuse")
            return
        }
        #expect(library.isCheckedOut("Two.tubernotes") && !library.isCheckedOut("One.tubernotes"))
        #expect(await two.close() == .clean)
        library.release("Two.tubernotes")

        try await library.refreshIdentities()
        guard case .failed(.identityCollision("Two.tubernotes")) = await library.checkout("Two.tubernotes") else {
            Issue.record("a collided path must refuse")
            return
        }
        guard case .opened(let one) = await library.checkout("One.tubernotes") else { Issue.record("open failed"); return }
        #expect(await one.close() == .clean)
        library.release("One.tubernotes")
    }

    @Test("A trash record that does not read lists its item with the fault, and recovers where the item was")
    func anUnreadableTrashRecordIsListedAndRecoverable() async throws {
        let (scratch, library) = try makeLibrary("lib-trash-record")
        defer { withExtendedLifetime(scratch) {} }
        _ = try await library.store.createFolder(named: "Term", in: "")
        let item = try await library.store.createNotebook(named: "Essay", in: "Term")
        let entry = try await library.trash(at: item.relativePath)
        var newer = try jsonObject(Codecs.encode(try entry.origin.get()))
        newer["formatVersion"] = TrashOrigin.currentFormatVersion + 1
        try await library.store.space.setTrashRecord(try jsonData(newer), of: try #require(item.notebookID))

        let listed = try await library.store.listTrash()
        #expect(listed.map(\.id) == [entry.id])
        let refused = try #require(listed.first)
        #expect(refused.name == "Essay" && refused.kind == .notebook && refused.notebookID == item.notebookID)
        guard case .failure(let fault) = refused.origin else { Issue.record("an unreadable record must be the entry's fault"); return }
        #expect(fault.description.hasPrefix("Essay can't be read: "), "\(fault)")

        _ = try await library.store.createNotebook(named: "Essay", in: "Term")
        let recovered = try await library.store.recover(refused)
        #expect(recovered.relativePath == "Term/Essay (1).tubernotes")
        #expect(recovered.notebookID == item.notebookID)
        #expect(try await library.store.listTrash().isEmpty)
    }

    @Test("Deleting for good takes the notebook's patches, assets and view out of the space, and leaves the rest whole")
    func deletePermanently() async throws {
        let (scratch, library) = try makeLibrary("lib-purge")
        defer { withExtendedLifetime(scratch) {} }
        let doomed = try await library.store.createNotebook(named: "Doomed", in: "")
        let kept = try await library.store.createNotebook(named: "Kept", in: "")
        let id = try #require(doomed.notebookID)
        let store = try await library.store.notebookStore(at: doomed.relativePath)
        let asset = AssetRef(id: AssetID(), format: .pdf)
        try await store.writeAsset(Fixture.archive(2, count: 64), asset)
        try await store.writeView(ViewState(currentPageID: try await store.load().index.pageIDs[0]))

        let entry = try await library.trash(at: doomed.relativePath)
        #expect(try await library.store.space.patches(of: id) > 0, "the trash keeps the notebook")
        try await library.store.deletePermanently(entry)
        #expect(try await library.store.space.patches(of: id) == 0)
        #expect(await store.readView() == nil)
        #expect(!FileManager.default.fileExists(atPath: store.assetURL(asset).path))
        #expect(try await library.store.listTrash().isEmpty)
        #expect(try await library.store.list(folder: "").map(\.relativePath) == [kept.relativePath])
        #expect(try await library.store.notebookStore(at: kept.relativePath).load().pageFaults.isEmpty)
    }

    @Test("A library opened again from disk holds what it held: the tree, the stars, the trash, the ink")
    func reopenedFromDisk() async throws {
        let scratch = try Scratch("lib-reopen")
        let page: PageID
        do {
            let library = Library(store: try LibraryStore(base: scratch.root))
            let term = try await library.store.createFolder(named: "Term", in: "")
            try await library.store.setDecoration(FolderDecoration(color: .green, symbol: .star), at: "Term")
            try await library.store.setFavorite(try #require(term.identity), true)
            let item = try await library.store.createNotebook(named: "Essay", in: "Term")
            let gone = try await library.store.createNotebook(named: "Gone", in: "")
            _ = try await library.trash(at: gone.relativePath)
            guard case .opened(let notebook) = await library.checkout(item.relativePath, schedule: fast) else { Issue.record("open failed"); return }
            page = notebook.pageIDs[0]
            notebook.windowChanged(to: [page])
            try await waitUntil { notebook.state(of: page)?.content != nil }
            notebook.inkChanged(on: page, TestInk.drawing(strokes: 3))
            #expect(await notebook.close() == .clean)
            library.release(item.relativePath)
        }
        let store = try LibraryStore(base: scratch.root)
        #expect(try await store.listTree(under: "").map(\.relativePath) == ["Term", "Term/Essay.tubernotes"])
        #expect(try await store.folderFile(of: "Term").decoration == FolderDecoration(color: .green, symbol: .star))
        #expect(try await store.listFavorites().map(\.relativePath) == ["Term"])
        #expect(try await store.listTrash().map(\.name) == ["Gone"])
        let bytes = try await store.notebookStore(at: "Term/Essay.tubernotes").loadPage(page)
        #expect(try Ink(data: try #require(bytes.inkArchive)).shape == TestInk.drawing(strokes: 3).shape)
    }
}

extension SpaceStore {
    /// The first page's record, broken, so the notebook does not open.
    func breakIndex(of notebook: NotebookID) throws {
        let page = try load(notebook).index.pageIDs[0]
        try space.commit(scope: notebook.raw) { sets throws(SpaceFault) in
            sets.set(page.raw, SpaceStore.Field.page, Data("{".utf8))
        }
    }

    /// One field of a library object, set as it is given.
    func setRootField(_ field: String, _ value: Data, on object: UUID) throws {
        try space.commit(scope: space.root) { sets throws(SpaceFault) in sets.set(object, field, value) }
    }

    /// A second entry at the root naming `notebook`, as a merge of two
    /// devices' libraries can leave one.
    func enterAgain(_ notebook: NotebookID, named name: String) throws {
        let entry = Space.mint()
        let root = space.root
        try space.commit(scope: root) { sets throws(SpaceFault) in
            sets.kind(entry, "entry")
            sets.place(entry, under: root)
            sets.set(entry, "name", Data(name.utf8))
            sets.set(entry, "notebook", withUnsafeBytes(of: notebook.raw.uuid) { Data($0) })
        }
    }

    /// The trash record of the entry naming `notebook`, set as it is given.
    func setTrashRecord(_ record: Data, of notebook: NotebookID) throws {
        let identity = withUnsafeBytes(of: notebook.raw.uuid) { Data($0) }
        guard let entry = try space.tree(space.root).first(where: { $0.kind == "entry" && $0.fields["notebook"] == identity }) else {
            throw LibraryError.itemNotFound("\(notebook)")
        }
        try setRootField("trashed", record, on: entry.id)
    }
}
