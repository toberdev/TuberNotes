import Foundation
import Observation
import Testing
@testable import TNLibrary
@testable import TNModel
@testable import TNNotebook

@Suite("Library browser: where you are, what is shown, what an intention does")
@MainActor
struct LibraryBrowserTests {
    private func makeBrowser(_ name: String) throws -> (Scratch, LibraryBrowser) {
        let scratch = try Scratch(name)
        let library = Library(store: try LibraryStore(base: scratch.root))
        return (scratch, LibraryBrowser(library: library, options: HomeOptions(store: MemoryViewOptionsStore())))
    }

    @Test("The filter narrows to one kind and All brings the rest back")
    func filtering() async throws {
        let (scratch, browser) = try makeBrowser("browser-filter")
        defer { withExtendedLifetime(scratch) {} }
        _ = try await browser.library.store.createFolder(named: "Term", in: "")
        _ = try await browser.library.store.createNotebook(named: "Essay", in: "")
        await browser.reload()
        #expect(browser.displayed.count == 2)

        browser.filter = .notebooks
        #expect(browser.displayed.map(\.name) == ["Essay"])
        browser.filter = .folders
        #expect(browser.displayed.map(\.name) == ["Term"])
        browser.filter = .all
        #expect(browser.displayed.count == 2)
    }

    @Test("Search ignores case and accents, and a new place clears it")
    func searching() async throws {
        let (scratch, browser) = try makeBrowser("browser-search")
        defer { withExtendedLifetime(scratch) {} }
        _ = try await browser.library.store.createFolder(named: "Café", in: "")
        _ = try await browser.library.store.createNotebook(named: "Essay", in: "")
        await browser.reload()

        browser.searchText = "cafe"
        #expect(browser.displayed.map(\.name) == ["Café"])
        browser.searchText = "ESS"
        #expect(browser.displayed.map(\.name) == ["Essay"])

        browser.searchText = "cafe"
        browser.enter(try #require(browser.displayed.first))
        #expect(browser.searchText.isEmpty)
        browser.searchText = "x"
        browser.back()
        #expect(browser.searchText.isEmpty)
        browser.searchText = "x"
        browser.section = .trash
        #expect(browser.searchText.isEmpty)
    }

    @Test("A search reads the whole library, wherever the reader is standing")
    func searchingTheWholeTree() async throws {
        let (scratch, browser) = try makeBrowser("browser-search-tree")
        defer { withExtendedLifetime(scratch) {} }
        _ = try await browser.library.store.createFolder(named: "Term", in: "")
        _ = try await browser.library.store.createFolder(named: "Week 1", in: "Term")
        _ = try await browser.library.store.createNotebook(named: "Deep", in: "Term/Week 1")
        _ = try await browser.library.store.createNotebook(named: "Essay", in: "")

        // From the root.
        browser.searchText = "deep"
        await browser.reload()
        #expect(browser.displayed.map(\.name) == ["Deep"])
        #expect(browser.displayed.first?.parentPath == "Term/Week 1")

        // And from a folder that does not contain it.
        browser.searchText = ""
        await browser.reload()
        browser.enter(try #require(browser.displayed.first { $0.name == "Term" }))
        browser.searchText = "deep"
        await browser.reload()
        #expect(browser.displayed.map(\.name) == ["Deep"])

        // Clearing it puts the folder's own listing back.
        browser.searchText = ""
        await browser.reload()
        #expect(browser.displayed.map(\.name) == ["Week 1"])
    }

    @Test("A search finds folders beside notebooks, and from Favorites as much as from Documents")
    func searchingFindsBothKinds() async throws {
        let (scratch, browser) = try makeBrowser("browser-search-kinds")
        defer { withExtendedLifetime(scratch) {} }
        _ = try await browser.library.store.createFolder(named: "Physics", in: "")
        _ = try await browser.library.store.createFolder(named: "Term", in: "")
        _ = try await browser.library.store.createNotebook(named: "Physics notes", in: "Term")
        _ = try await browser.library.store.createNotebook(named: "Essay", in: "")
        await browser.reload()

        browser.searchText = "phys"
        await browser.reload()
        #expect(browser.displayed.map(\.name).sorted() == ["Physics", "Physics notes"])
        #expect(Set(browser.displayed.map(\.kind)) == [.folder, .notebook])

        // Nothing is starred, so the section's own listing is empty; the
        // search still reads the whole library.
        browser.section = .favorites
        await browser.reload()
        #expect(browser.displayed.isEmpty)
        browser.searchText = "phys"
        await browser.reload()
        #expect(browser.displayed.map(\.name).sorted() == ["Physics", "Physics notes"])
        browser.searchText = ""
        await browser.reload()
        #expect(browser.displayed.isEmpty)
    }

    @Test("A search leaves the trash out, and in the trash section looks at nothing else")
    func searchingAroundTheTrash() async throws {
        let (scratch, browser) = try makeBrowser("browser-search-trash")
        defer { withExtendedLifetime(scratch) {} }
        _ = try await browser.library.store.createFolder(named: "Term", in: "")
        _ = try await browser.library.store.createNotebook(named: "Lost", in: "Term")
        let gone = try await browser.library.store.createNotebook(named: "Lost cause", in: "")
        await browser.reload()
        await browser.trash([gone.relativePath])
        #expect(browser.refusal == nil)

        browser.searchText = "lost"
        await browser.reload()
        #expect(browser.displayed.map(\.name) == ["Lost"])

        browser.section = .trash
        #expect(browser.searchText.isEmpty)
        await browser.reload()
        #expect(browser.displayedTrash.map(\.name) == ["Lost cause"])
        browser.searchText = "lost"
        await browser.reload()
        #expect(browser.displayedTrash.map(\.name) == ["Lost cause"])
        #expect(browser.displayed.isEmpty, "the tree is not read from the trash section")
        browser.searchText = "term"
        #expect(browser.displayedTrash.isEmpty)
        browser.searchText = ""
        #expect(browser.displayedTrash.count == 1)
    }

    @Test("Creating a notebook remembers its size and paper; a refused one does not")
    func theNewNotebookSheetOpensOnTheLastChoice() async throws {
        let (scratch, browser) = try makeBrowser("browser-new-notebook")
        defer { withExtendedLifetime(scratch) {} }
        #expect(browser.options.newNotebook == nil, "nothing has been created here yet")

        let a5 = PageGeometry(width: 420, height: 595)
        await browser.createNotebook(named: "Essay", geometry: a5, paper: .lined)
        #expect(browser.refusal == nil)
        #expect(browser.options.newNotebook == NotebookSetup(geometry: a5, paper: .lined))

        // A taken name lands beside the first as "Essay (1)", and the caller
        // gets the item to open.
        let second = await browser.createNotebook(named: "Essay", geometry: .letter, paper: .grid)
        #expect(second?.relativePath == "Essay (1).tubernotes")
        #expect(browser.options.newNotebook == NotebookSetup(geometry: .letter, paper: .grid))

        // A notebook that was not made is not a choice.
        let refused = await browser.createNotebook(named: ".hidden", geometry: a5, paper: .lined)
        #expect(refused == nil)
        #expect(browser.refusal != nil)
        #expect(browser.options.newNotebook == NotebookSetup(geometry: .letter, paper: .grid))
    }

    @Test("Creating without the sheet takes the last setup, and names repeat beside each other")
    func creatingOnTheLastSetup() async throws {
        let (scratch, browser) = try makeBrowser("browser-last-setup")
        defer { withExtendedLifetime(scratch) {} }

        // Nothing made here yet, so letter blank, as the sheet would open.
        let first = await browser.createNotebookWithLastSetup(named: "New notebook")
        #expect(first?.relativePath == "New notebook.tubernotes")
        #expect(browser.options.newNotebook == NotebookSetup(geometry: .standard, paper: .blank))

        let a5 = PageGeometry(width: 420, height: 595)
        await browser.createNotebook(named: "Essay", geometry: a5, paper: .lined)

        let second = await browser.createNotebookWithLastSetup(named: "New notebook")
        #expect(second?.relativePath == "New notebook (1).tubernotes")
        #expect(browser.options.newNotebook == NotebookSetup(geometry: a5, paper: .lined))
    }

    @Test("A new item's name is trimmed, and a blank one is New notebook or New folder")
    func aBlankNameTakesTheDefault() async throws {
        let (scratch, browser) = try makeBrowser("browser-blank-name")
        defer { withExtendedLifetime(scratch) {} }
        await browser.createFolder(named: "  ")
        await browser.createFolder(named: " Term\n")
        let made = await browser.createNotebook(named: "", geometry: .letter, paper: .blank)
        #expect(made?.relativePath == "New notebook.tubernotes")
        #expect(browser.refusal == nil)
        #expect(browser.displayed.map(\.name).sorted() == ["New folder", "New notebook", "Term"])
    }

    @Test("A slash in a name is a dash, for a new item and a rename alike, and a search for the slash finds it")
    func aSlashInAName() async throws {
        let (scratch, browser) = try makeBrowser("browser-slash")
        defer { withExtendedLifetime(scratch) {} }
        let made = await browser.createNotebook(named: " Calc 9/12 ", geometry: .letter, paper: .blank)
        #expect(made?.name == "Calc 9-12" && browser.refusal == nil)
        await browser.createFolder(named: "Fall/Winter")
        await browser.rename(try #require(browser.displayed.first { $0.kind == .folder }), to: "26/27")
        #expect(browser.refusal == nil)
        #expect(browser.displayed.map(\.name).sorted() == ["26-27", "Calc 9-12"])
        browser.searchText = "9/1"
        await browser.reload()
        #expect(browser.displayed.map(\.name) == ["Calc 9-12"])
    }

    @Test("Entering and leaving a folder walks the path")
    func walkingTheTree() async throws {
        let (scratch, browser) = try makeBrowser("browser-walk")
        defer { withExtendedLifetime(scratch) {} }
        _ = try await browser.library.store.createFolder(named: "Term", in: "")
        _ = try await browser.library.store.createFolder(named: "Week 1", in: "Term")
        _ = try await browser.library.store.createNotebook(named: "Notes", in: "Term/Week 1")
        await browser.reload()

        browser.enter(try #require(browser.displayed.first))
        #expect(browser.folder == "Term")
        await browser.reload()
        browser.enter(try #require(browser.displayed.first))
        #expect(browser.folder == "Term/Week 1")
        await browser.reload()
        #expect(browser.displayed.map(\.name) == ["Notes"])

        browser.back()
        #expect(browser.folder == "Term")
        browser.back()
        #expect(browser.folder == "")
        browser.back()
        #expect(browser.folder == "")
    }

    @Test("A folder opens on what is in it, and so do Back, the stars and any other place, before anything is read again")
    func knownAlready() async throws {
        let (scratch, browser) = try makeBrowser("browser-known")
        defer { withExtendedLifetime(scratch) {} }
        let store = browser.library.store
        _ = try await store.createFolder(named: "Term", in: "")
        _ = try await store.createFolder(named: "Week 1", in: "Term")
        _ = try await store.createNotebook(named: "Notes", in: "Term")
        #expect(browser.listing == .loading)
        await browser.reload()

        let term = try #require(browser.displayed.first)
        browser.enter(term)
        #expect(browser.displayed.map(\.name).sorted() == ["Notes", "Week 1"])
        // The second tap of a double tap, which used to unload it for good.
        browser.enter(term)
        #expect(browser.displayed.count == 2)
        let week = try #require(browser.displayed.first { $0.kind == .folder })
        browser.enter(week)
        #expect(browser.listing == .loaded([]))
        #expect(browser.displayed(at: LibraryPlace(section: .documents, folder: "Term"), searching: "").count == 2, "what it opened over is still there to draw")
        browser.back()
        #expect(browser.displayed.count == 2)
        browser.section = .favorites
        #expect(browser.listing == .loaded([]))
        browser.section = .documents
        #expect(browser.displayed.count == 2)
    }

    @Test("A folder made since the library was read is on its way until it is read again, and one that is gone is refused")
    func notKnownYet() async throws {
        let (scratch, browser) = try makeBrowser("browser-unknown")
        defer { withExtendedLifetime(scratch) {} }
        await browser.reload()
        let new = try await browser.library.store.createFolder(named: "New", in: "")
        browser.enter(new)
        #expect(browser.listing == .loading)
        await browser.reload()
        #expect(browser.listing == .loaded([]))
        _ = try await browser.library.store.trash(at: "New")
        await browser.reload()
        guard case .refused = browser.listing else { Issue.record("\(browser.listing)"); return }
        browser.back()
        #expect(browser.listing == .loaded([]))
    }

    @Test("Readings asked for together end on the library as it is, whichever comes in last")
    func readingsTogether() async throws {
        let (scratch, browser) = try makeBrowser("browser-together")
        defer { withExtendedLifetime(scratch) {} }
        var readings: [Task<Void, Never>] = []
        for n in 1...8 {
            _ = try await browser.library.store.createNotebook(named: "Page \(n)", in: "")
            readings.append(Task { await browser.reload() })
        }
        for reading in readings { await reading.value }
        #expect(browser.displayed.count == 8)
    }

    @Test("A nested folder's parent is one level up, where back goes and a drop on the way back lands")
    func parentFolderOfANestedFolder() async throws {
        let (scratch, browser) = try makeBrowser("browser-parent")
        defer { withExtendedLifetime(scratch) {} }
        _ = try await browser.library.store.createFolder(named: "Term", in: "")
        _ = try await browser.library.store.createFolder(named: "Week 1", in: "Term")
        #expect(browser.parentFolder == "")

        await browser.reload()
        browser.enter(try #require(browser.displayed.first))
        await browser.reload()
        browser.enter(try #require(browser.displayed.first))
        #expect(browser.parentFolder == "Term")

        browser.back()
        #expect(browser.folder == "Term")
        #expect(browser.parentFolder == "")
    }

    @Test("Selection begins empty, toggles, takes all of what is displayed, and ends with the section")
    func selecting() async throws {
        let (scratch, browser) = try makeBrowser("browser-select")
        defer { withExtendedLifetime(scratch) {} }
        _ = try await browser.library.store.createNotebook(named: "One", in: "")
        _ = try await browser.library.store.createNotebook(named: "Two", in: "")
        await browser.reload()
        #expect(browser.selection == nil)

        browser.beginSelecting()
        #expect(browser.selection == [])
        let first = try #require(browser.displayed.first)
        browser.toggleSelected(first)
        #expect(browser.selection == [first.relativePath])
        browser.toggleSelected(first)
        #expect(browser.selection == [])

        browser.filter = .notebooks
        browser.selectAll()
        #expect(browser.selection == Set(browser.displayed.map(\.relativePath)))
        browser.section = .favorites
        #expect(browser.selection == nil)
    }

    @Test("Moving a selection lands every item and the listing reloads")
    func movingASelection() async throws {
        let (scratch, browser) = try makeBrowser("browser-move")
        defer { withExtendedLifetime(scratch) {} }
        _ = try await browser.library.store.createFolder(named: "Done", in: "")
        _ = try await browser.library.store.createNotebook(named: "One", in: "")
        _ = try await browser.library.store.createNotebook(named: "Two", in: "")
        await browser.reload()

        browser.beginSelecting()
        for item in browser.displayed where item.kind == .notebook { browser.toggleSelected(item) }
        let chosen = try #require(browser.selection)
        browser.endSelecting()
        await browser.move(chosen, toFolder: "Done")

        #expect(browser.refusal == nil)
        #expect(browser.displayed.map(\.name) == ["Done"])
        #expect(try await browser.library.store.list(folder: "Done").map(\.name) == ["One", "Two"])
    }

    @Test("Moving an item into the folder it is already in is a no-op, not a refusal")
    func movingIntoTheCurrentParent() async throws {
        let (scratch, browser) = try makeBrowser("browser-move-noop")
        defer { withExtendedLifetime(scratch) {} }
        _ = try await browser.library.store.createFolder(named: "Done", in: "")
        _ = try await browser.library.store.createNotebook(named: "One", in: "Done")
        await browser.reload()

        await browser.move(["Done/One.tubernotes"], toFolder: "Done")
        #expect(browser.refusal == nil)
        #expect(try await browser.library.store.list(folder: "Done").map(\.name) == ["One"])
    }

    @Test("A folder moves with the notebook open in it, which stays open")
    func movingAFolderHoldingAnOpenNotebook() async throws {
        let (scratch, browser) = try makeBrowser("browser-move-open-folder")
        defer { withExtendedLifetime(scratch) {} }
        _ = try await browser.library.store.createFolder(named: "Archive", in: "")
        _ = try await browser.library.store.createFolder(named: "Term", in: "")
        let open = try await browser.library.store.createNotebook(named: "Open", in: "Term")
        await browser.reload()
        guard case .opened(let notebook) = await browser.library.checkout(open.relativePath) else {
            Issue.record("open failed")
            return
        }

        await browser.move(["Term"], toFolder: "Archive")
        #expect(browser.refusal == nil)
        #expect(try await browser.library.store.list(folder: "Archive/Term").map(\.name) == ["Open"])
        #expect(browser.library.path(of: notebook.notebookID) == "Archive/Term/Open.tubernotes")

        #expect(await notebook.close() == .clean)
        browser.library.release("Archive/Term/Open.tubernotes")
    }

    @Test("A three-item move with one name taken lands the other two and refuses once")
    func aPartlyRefusedMove() async throws {
        let (scratch, browser) = try makeBrowser("browser-move-gathers")
        defer { withExtendedLifetime(scratch) {} }
        _ = try await browser.library.store.createFolder(named: "Done", in: "")
        for name in ["One", "Taken", "Two"] { _ = try await browser.library.store.createNotebook(named: name, in: "") }
        _ = try await browser.library.store.createNotebook(named: "Taken", in: "Done")
        await browser.reload()

        // "One" sorts before "Taken", so the refusal lands in the middle of the
        // loop: gathering, not stopping, is what leaves "Two" moved as well.
        await browser.move(["One.tubernotes", "Taken.tubernotes", "Two.tubernotes"], toFolder: "Done")
        #expect(browser.refusal == LibraryError.alreadyExists("Taken.tubernotes").description)
        #expect(browser.selection == nil)
        #expect(try await browser.library.store.list(folder: "Done").map(\.name) == ["One", "Taken", "Two"])
        #expect(try await browser.library.store.list(folder: "").map(\.name) == ["Done", "Taken"])
    }

    @Test("A move and a trash say what they took, and it goes back where it was; what goes with a folder is not taken twice")
    func takingBack() async throws {
        let (scratch, browser) = try makeBrowser("browser-take-back")
        defer { withExtendedLifetime(scratch) {} }
        let store = browser.library.store
        for name in ["Done", "Term"] { _ = try await store.createFolder(named: name, in: "") }
        _ = try await store.createNotebook(named: "One", in: "")
        _ = try await store.createNotebook(named: "Two", in: "Term")
        _ = try await store.createNotebook(named: "There", in: "Done")
        let before = try await store.listTree(under: "").map(\.relativePath)

        let moved = await browser.move(["One.tubernotes", "Term", "Term/Two.tubernotes", "Done/There.tubernotes"], toFolder: "Done")
        #expect(moved == [.init(path: "Done/One.tubernotes", from: ""), .init(path: "Done/Term", from: "")])
        #expect(browser.refusal == nil)
        await browser.putBack(moved)
        #expect(try await store.listTree(under: "").map(\.relativePath) == before)

        let trashed = await browser.trash(["Term", "Term/Two.tubernotes", "Done/There.tubernotes"])
        #expect(trashed.map(\.name) == ["There", "Term"] && browser.refusal == nil)
        #expect(await browser.recover(trashed).map(\.relativePath) == ["Done/There.tubernotes", "Term"])
        #expect(try await store.listTree(under: "").map(\.relativePath) == before)
    }

    @Test("The folder on screen is followed to its new name and place, and left when it goes to the trash")
    func theFolderOnScreen() async throws {
        let (scratch, browser) = try makeBrowser("browser-follow")
        defer { withExtendedLifetime(scratch) {} }
        let store = browser.library.store
        for (name, place) in [("Term", ""), ("Year", ""), ("Week 1", "Term")] { _ = try await store.createFolder(named: name, in: place) }
        let term = try #require(try await store.list(folder: "").first { $0.name == "Term" })
        browser.enter(try #require(try await store.list(folder: "Term").first))
        await browser.rename(term, to: "Fall")
        #expect(browser.folder == "Fall/Week 1" && browser.listing == .loaded([]))
        let moved = await browser.move(["Fall"], toFolder: "Year")
        #expect(browser.folder == "Year/Fall/Week 1" && browser.listing == .loaded([]))
        await browser.putBack(moved)
        #expect(browser.folder == "Fall/Week 1")
        await browser.trash(["Fall"])
        #expect(browser.folder == "" && browser.displayed.map(\.name) == ["Year"])
    }

    @Test("What is chosen is duplicated, an open notebook as well as a closed one, and a folder says it can't be")
    func duplicatingWhatIsOpen() async throws {
        let (scratch, browser) = try makeBrowser("browser-duplicate")
        defer { withExtendedLifetime(scratch) {} }
        for name in ["Open", "Shut"] { _ = try await browser.library.store.createNotebook(named: name, in: "") }
        await browser.createFolder(named: "Term")
        guard case .opened(let notebook) = await browser.library.checkout("Open.tubernotes") else { Issue.record("open failed"); return }

        #expect(await browser.duplicate(["Open.tubernotes", "Shut.tubernotes"]).map(\.name) == ["Open copy", "Shut copy"])
        #expect(browser.refusal == nil && browser.displayed.map(\.name).sorted() == ["Open", "Open copy", "Shut", "Shut copy", "Term"])
        #expect(await browser.duplicate(["Term"]).isEmpty && browser.refusal == "Term isn't a notebook.")
        #expect(await notebook.close() == .clean)
        browser.library.release("Open.tubernotes")
    }

    @Test("A refused mutation says so and leaves the listing standing")
    func aRefusalLands() async throws {
        let (scratch, browser) = try makeBrowser("browser-refusal")
        defer { withExtendedLifetime(scratch) {} }
        let item = try await browser.library.store.createNotebook(named: "Open", in: "")
        await browser.reload()
        guard case .opened(let notebook) = await browser.library.checkout(item.relativePath) else {
            Issue.record("open failed")
            return
        }

        await browser.trash([item.relativePath])
        #expect(browser.refusal == "Open is open. Close it first.")
        #expect(browser.displayed.map(\.name) == ["Open"])

        #expect(await notebook.close() == .clean)
        browser.library.release(item.relativePath)
        await browser.trash([item.relativePath])
        #expect(browser.refusal == nil)
        #expect(browser.displayed.isEmpty)
    }

    @Test("A move's destinations leave out the folders being moved and everything inside them")
    func destinations() async throws {
        let (scratch, browser) = try makeBrowser("browser-destinations")
        defer { withExtendedLifetime(scratch) {} }
        _ = try await browser.library.store.createFolder(named: "Outer", in: "")
        _ = try await browser.library.store.createFolder(named: "Inner", in: "Outer")
        _ = try await browser.library.store.createFolder(named: "Other", in: "")
        await browser.reload()

        #expect(try await browser.destinations(excluding: []).folders.map(\.item.relativePath) == ["Other", "Outer", "Outer/Inner"])
        #expect(try await browser.destinations(excluding: ["Outer"]).folders.map(\.item.relativePath) == ["Other"])
        // A folder left with none inside has nothing to open.
        #expect(try await browser.destinations(excluding: ["Outer/Inner"]).folders.map(\.hasSubfolders) == [false, false])

        // One made on the way goes where the move was looking.
        #expect(try await browser.createFolder(named: "Deep", in: "Outer/Inner").relativePath == "Outer/Inner/Deep")
        #expect(browser.listing.items.map(\.name) == ["Other", "Outer"])
    }

    @Test("The favorites section lists what is starred, and a tap there unstars it")
    func favoritesSection() async throws {
        let (scratch, browser) = try makeBrowser("browser-favorites")
        defer { withExtendedLifetime(scratch) {} }
        _ = try await browser.library.store.createFolder(named: "Term", in: "")
        _ = try await browser.library.store.createNotebook(named: "Essay", in: "Term")
        await browser.reload()

        let folder = try #require(browser.displayed.first)
        await browser.toggleFavorite(folder)
        #expect(browser.isFavorite(folder))

        browser.section = .favorites
        await browser.reload()
        #expect(browser.displayed.map(\.name) == ["Term"])
        await browser.toggleFavorite(try #require(browser.displayed.first))
        #expect(browser.displayed.isEmpty)
        #expect(browser.favorites.isEmpty)
    }

    @Test("Setting a decoration reloads the listing and the item carries it")
    func decorating() async throws {
        let (scratch, browser) = try makeBrowser("browser-decorate")
        defer { withExtendedLifetime(scratch) {} }
        _ = try await browser.library.store.createFolder(named: "Term", in: "")
        await browser.reload()
        let folder = try #require(browser.displayed.first)
        #expect(folder.decoration == .plain)

        let chosen = FolderDecoration(color: .green, symbol: .book)
        await browser.setDecoration(chosen, on: folder)
        #expect(browser.refusal == nil)
        #expect(browser.displayed.first?.decoration == chosen)
    }

    @Test("The trash section lists, recovers, deletes, and empties")
    func trashSection() async throws {
        let (scratch, browser) = try makeBrowser("browser-trash")
        defer { withExtendedLifetime(scratch) {} }
        _ = try await browser.library.store.createNotebook(named: "One", in: "")
        _ = try await browser.library.store.createNotebook(named: "Two", in: "")
        _ = try await browser.library.store.createNotebook(named: "Three", in: "")
        await browser.reload()
        await browser.trash(Set(browser.displayed.map(\.relativePath)))
        #expect(browser.displayed.isEmpty)

        browser.section = .trash
        await browser.reload()
        #expect(browser.trash.count == 3)

        await browser.recover(Array(browser.trash.prefix(1)))
        #expect(browser.trash.count == 2)
        await browser.deletePermanently(Array(browser.trash.prefix(1)))
        #expect(browser.trash.count == 1)
        await browser.emptyTrash()
        #expect(browser.trash.isEmpty)
        #expect(browser.refusal == nil)

        browser.section = .documents
        await browser.reload()
        #expect(browser.displayed.count == 1)
    }

    @Test("Inspecting shows one notebook, follows its rename, and ends with a move, a trash or a new place")
    func inspecting() async throws {
        let (scratch, browser) = try makeBrowser("browser-inspect")
        defer { withExtendedLifetime(scratch) {} }
        _ = try await browser.library.store.createFolder(named: "Term", in: "")
        _ = try await browser.library.store.createNotebook(named: "Essay", in: "")
        _ = try await browser.library.store.createNotebook(named: "Draft", in: "")
        await browser.reload()
        let essay = try #require(browser.displayed.first { $0.name == "Essay" })

        browser.inspect(essay)
        #expect(browser.inspectedItem == essay)
        browser.endInspecting()
        #expect(browser.inspectedItem == nil)

        browser.inspect(essay)
        await browser.rename(essay, to: "Final")
        #expect(browser.inspected == "Final.tubernotes")
        #expect(browser.inspectedItem?.name == "Final")

        // A rename of something else leaves the details where they are.
        let draft = try #require(browser.displayed.first { $0.name == "Draft" })
        await browser.rename(draft, to: "Outline")
        #expect(browser.inspectedItem?.name == "Final")

        let final = try #require(browser.inspectedItem)
        await browser.move([final.relativePath], toFolder: "Term")
        #expect(browser.inspectedItem == nil)

        let outline = try #require(browser.displayed.first { $0.name == "Outline" })
        browser.inspect(outline)
        await browser.trash([outline.relativePath])
        #expect(browser.inspectedItem == nil)

        await browser.reload()
        browser.enter(try #require(browser.displayed.first { $0.name == "Term" }))
        await browser.reload()
        browser.inspect(try #require(browser.displayed.first))
        browser.back()
        #expect(browser.inspected == nil)

        await browser.reload()
        browser.enter(try #require(browser.displayed.first { $0.name == "Term" }))
        await browser.reload()
        browser.inspect(try #require(browser.displayed.first))
        browser.beginSelecting()
        #expect(browser.inspected == nil)
    }

    @Test("The overview is read with every reload while the sidebar shows, and not otherwise")
    func overview() async throws {
        let (scratch, browser) = try makeBrowser("browser-overview")
        defer { withExtendedLifetime(scratch) {} }
        let store = browser.library.store
        _ = try await store.createFolder(named: "Term", in: "")
        _ = try await store.createNotebook(named: "Essay", in: "Term")
        _ = try await store.createNotebook(named: "Notes", in: "")
        let old = try await store.createNotebook(named: "Old", in: "")
        _ = try await store.trash(at: old.relativePath)

        browser.options.presentation = .tabs
        await browser.reload()
        #expect(browser.overview == nil)

        browser.options.presentation = .sidebar
        await browser.reload()
        let overview = try #require(browser.overview)
        #expect(overview.notebookCount == 2)
        #expect(overview.trashCount == 1)
        #expect(overview.favoriteCount == 0)
        #expect(overview.folders.map(\.id) == ["Term"])
        #expect(overview.notebookCount(under: "Term") == 1)

        // An intention reloads, and the overview with it.
        await browser.toggleFavorite(try #require(browser.displayed.first { $0.name == "Notes" }))
        #expect(browser.overview?.favoriteCount == 1)
        await browser.createNotebook(named: "Fresh", geometry: .letter, paper: .blank)
        #expect(browser.overview?.notebookCount == 3)

        browser.options.presentation = .inspector
        await browser.reload()
        #expect(browser.overview == nil)
    }

    /// SwiftUI is told before a change is made, and draws a view then and there
    /// when it has another change waiting.
    @MainActor private final class DrawnAtOnce {
        let draw: () -> String
        private(set) var shown = ""

        init(_ draw: @escaping () -> String) {
            self.draw = draw
            look()
        }

        private func look() {
            shown = withObservationTracking(draw) { MainActor.assumeIsolated { self.look() } }
        }
    }

    @Test("What is drawn at the moment it is told of a new place still ends up on it")
    func drawnAtOnce() async throws {
        let (scratch, browser) = try makeBrowser("browser-drawn")
        defer { withExtendedLifetime(scratch) {} }
        _ = try await browser.library.store.createFolder(named: "Term", in: "")
        await browser.reload()
        let sidebar = DrawnAtOnce { "\(browser.section) \(browser.folder)" }, listing = DrawnAtOnce { "\(browser.place.section) \(browser.place.folder)" }
        func expectShown(_ place: String) {
            #expect(sidebar.shown == place)
            #expect(listing.shown == place)
        }

        browser.section = .tasks
        expectShown("tasks ")
        browser.showDocuments()
        expectShown("documents ")
        browser.enter(try #require(browser.displayed.first))
        expectShown("documents Term")
        browser.back()
        expectShown("documents ")
    }

    @Test("Creating a folder and a notebook puts both in the folder being shown")
    func creating() async throws {
        let (scratch, browser) = try makeBrowser("browser-create")
        defer { withExtendedLifetime(scratch) {} }
        await browser.createFolder(named: "Term")
        #expect(browser.displayed.map(\.name) == ["Term"])

        browser.enter(try #require(browser.displayed.first))
        await browser.createNotebook(named: "Essay", geometry: .letter, paper: .lined)
        #expect(browser.displayed.map(\.name) == ["Essay"])
        #expect(try await browser.library.store.list(folder: "Term").map(\.name) == ["Essay"])

        await browser.createFolder(named: "..")
        #expect(browser.refusal == "A name can't start with a period. Choose another name.")
    }
}
