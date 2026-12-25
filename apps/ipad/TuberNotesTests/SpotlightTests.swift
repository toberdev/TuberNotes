import CoreGraphics
import Foundation
import SwiftUI
import Testing
@testable import TNEditor
@testable import TNFormat
@testable import TNLibrary
@testable import TNModel
@testable import TNNotebook
@testable import TuberNotes

/// An index that is only a list, which can refuse, forget and be interrupted.
private actor ListedIndex: SpotlightIndex {
    struct Refused: Error {}

    private(set) var items: [String: SpotlightItem] = [:]
    private(set) var state: String?
    /// How many items were ever put in.
    private(set) var puts = 0
    private(set) var emptied = 0
    private var refusesToTakeOut = 0
    private var refusesToPut = false
    private var asItGoesIn: (@Sendable () async -> Void)?

    func mark() async throws -> String? { state }

    func start(over mark: String?) async throws {
        (items, state) = ([:], mark)
        emptied += 1
    }

    func put(_ new: [SpotlightItem]) async throws {
        if refusesToPut { throw Refused() }
        await asItGoesIn?()
        for item in new { items[item.place.identifier] = item }
        puts += new.count
    }

    func takeOut(_ identifiers: [String]) async throws {
        try refuse()
        for item in identifiers { items[item] = nil }
    }

    func takeOut(_ notebooks: Set<NotebookID>) async throws {
        try refuse()
        items = items.filter { !notebooks.contains($0.value.place.notebook) }
    }

    private func refuse() throws {
        guard refusesToTakeOut > 0 else { return }
        refusesToTakeOut -= 1
        throw Refused()
    }

    func refuse(toTakeOut times: Int) { refusesToTakeOut = times }
    func refuse(toPut: Bool) { refusesToPut = toPut }
    func onPut(_ act: (@Sendable () async -> Void)?) { asItGoesIn = act }
    func forget() { (items, state) = ([:], nil) }

    func titles(of notebook: NotebookID) -> [String] { items.values.filter { $0.place.notebook == notebook }.map(\.title).sorted() }
    func item(_ place: SpotlightItem.Place) -> SpotlightItem? { items[place.identifier] }
}

/// What this iPad's Spotlight has of the library (`Docs/Contract.md`, *Outside
/// the app*).
@Suite("Spotlight", .serialized)
@MainActor
struct SpotlightTests {
    private let owner = ScriptedOwner()

    private struct Bench {
        let workspace: Workspace, folder: String, index: ListedIndex, ledger: SpotlightLedger
        @MainActor var desk: SpotlightDesk { workspace.spotlight }
    }
    private struct Made { let path: String, id: NotebookID, page: PageID }

    private func withBench(_ body: (Bench) async throws -> Void) async throws {
        UserDefaults.standard.removeObject(forKey: "tn.spotlight")
        let files = FileManager.default.temporaryDirectory.appending(path: "spotlight-\(UUID().uuidString)", directoryHint: .isDirectory)
        let workspace = Workspace(), bench = Bench(workspace: workspace, folder: "Spotlight \(UUID().uuidString.prefix(6))", index: ListedIndex(), ledger: SpotlightLedger(folder: files))
        // Gone through by hand here.
        workspace.readingAhead.stop()
        workspace.lockDesk.use(owner)
        bench.desk.use(bench.index, bench.ledger)
        bench.desk.tries = [0, 0.01, 0.01, 0.01]
        #expect(await workspace.whenReady())
        _ = try await workspace.library.store.createFolder(named: bench.folder, in: "")
        var failure: (any Error)?
        do { try await body(bench) } catch { failure = error }
        workspace.lockDesk.finish(.no)
        await bench.desk.settle()
        for tab in workspace.tabs { await workspace.close(tabID: tab.id) }
        try? await workspace.library.store.deletePermanently(try await workspace.library.store.trash(at: bench.folder))
        try? FileManager.default.removeItem(at: files)
        UserDefaults.standard.removeObject(forKey: "tn.spotlight")
        if let failure { throw failure }
    }

    /// A notebook with `lines` typed one to a page.
    private func notebook(_ name: String, _ lines: [String] = [], in bench: Bench) async throws -> Made {
        let library = bench.workspace.library
        let item = try await library.store.createNotebook(named: name, in: bench.folder), id = try #require(item.notebookID)
        let page = try #require(try await library.store.package(at: item.relativePath).load().index.pageIDs.first)
        await bench.workspace.refreshIdentities()
        let made = Made(path: item.relativePath, id: id, page: page)
        if !lines.isEmpty { try await write(lines, in: made, bench) }
        return made
    }

    private func write(_ lines: [String], in made: Made, _ bench: Bench) async throws {
        guard case .opened(let notebook) = await bench.workspace.library.checkout(made.path) else { throw LibraryError.itemNotFound(made.path) }
        for (n, line) in lines.enumerated() {
            while notebook.pageIDs.count <= n { _ = try await notebook.addPage(at: .last, geometry: .letter, paper: .drawn(.blank)) }
            let page = notebook.pageIDs[n]
            notebook.windowChanged(to: [page])
            try await waitUntil { notebook.state(of: page)?.content != nil }
            for layer in notebook.state(of: page)?.content?.layers ?? [] { _ = notebook.deleteLayer(layer.id, on: page) }
            guard !line.isEmpty else { continue }
            try notebook.insertLayer(Layer(id: LayerID(), transform: .identity, payload: .text(TextLayer(
                rect: PageRect(x: 40, y: 40, width: 400, height: 40), runs: [TextRun(string: line, style: .body)], alignment: .leading
            ))), on: page)
        }
        #expect(await notebook.close() == .clean)
        bench.workspace.library.release(made.path)
        await bench.workspace.refreshIdentities()
    }

    /// One time through the notebooks of the bench, as reading ahead goes: read
    /// first, then handed on.
    private func pass(_ bench: Bench, resting: ReadAhead.Rest = {}) async throws {
        let places = await bench.workspace.reader.places().filter { $0.path.hasPrefix(bench.folder) }
        var read: [NotebookID: Int] = [:]
        for place in places {
            _ = await bench.workspace.reader.readAhead(in: place) {}
            read[place.id] = await bench.workspace.reader.count(of: place)?.read
        }
        try await bench.desk.follow(places, readPages: read, reads: [:], resting: resting)
    }

    // MARK: What goes in

    @Test("A result's name is read back as where it goes, and nothing else is one")
    func names() {
        let notebook = NotebookID(), page = PageID()
        for place in [SpotlightItem.Place.notebook(notebook), .page(page, in: notebook), .cards(notebook)] {
            #expect(SpotlightItem.Place(identifier: place.identifier) == place && place.notebook == notebook)
        }
        for other in ["", "/", "notebook", "notebook/", "notebook/x", "page/\(UUID())", "cards/\(UUID())/\(UUID())", "trash/\(UUID())", "notebook/\(UUID())/"] {
            #expect(SpotlightItem.Place(identifier: other) == nil, "\(other)")
        }
    }

    @Test("A notebook has itself, each page with words on it and its cards, by the names they are known by")
    func items() {
        let notebook = NotebookID(), pages = [PageID(), PageID(), PageID()]
        let items = SpotlightItem.all(
            of: notebook, named: "Cell biology", in: "Biology", isBoard: false, modified: .now,
            pages: [(pages[0], 1, ["The Golgi sorts and ships", "proteins"]), (pages[1], 2, ["", "—"]), (pages[2], 4, ["Osmosis"])], cards: (1, "What does the Golgi do?")
        )
        #expect(items.map(\.title) == ["Cell biology", "Cell biology, page 1", "Cell biology, page 4", "Cell biology"])
        #expect(items.map(\.detail) == ["Notebook in Biology", "The Golgi sorts and ships proteins", "Osmosis", "Flashcards, 1 card"])
        #expect(items[1].words == "The Golgi sorts and ships\nproteins" && items[3].words == "What does the Golgi do?")
        let board = SpotlightItem.all(of: notebook, named: "Plan", in: "", isBoard: true, modified: .now, pages: [(pages[0], 2, ["ideas"])], cards: (0, ""))
        #expect(board.map(\.title) == ["Plan", "Plan, board 2"] && board[0].detail == "Whiteboard")
        let long = SpotlightItem.all(of: notebook, named: "Long", in: "", isBoard: false, modified: .now, pages: [(pages[0], 1, [String](repeating: "word", count: 40_000))], cards: nil)
        #expect(long[1].words.count == SpotlightItem.longest && long[1].detail.count == SpotlightItem.shown)
        // The same thing is the same number in another launch, and another is not.
        #expect(items[1].mark == 0 || items[1].mark != items[2].mark)
        #expect(SpotlightItem(place: .notebook(notebook), title: "a", detail: "", words: "", modified: .now).mark == SpotlightItem(place: .cards(notebook), title: "a", detail: "", words: "", modified: .distantPast).mark)
    }

    @Test("What is on the pages goes in, and after that only what changed; a page that says nothing any more comes out, and a renamed notebook goes in by its new name")
    func follows() async throws {
        try await withBench { bench in
            let biology = try await notebook("Biology", ["the Golgi sorts proteins", "osmosis", ""], in: bench), index = bench.index
            let line = Layer(id: LayerID(), transform: .identity, payload: .text(TextLayer(rect: PageRect(x: 0, y: 0, width: 100, height: 20), runs: [TextRun(string: "What does the Golgi do?", style: .body)], alignment: .leading)))
            try await bench.workspace.library.store.keep(
                Flashcard(question: ElementDrawing(ink: Ink(), layers: [line]), answer: ElementDrawing(ink: strokeDrawing(strokes: 1), layers: []), page: biology.page, made: 1), in: biology.id
            )
            await bench.workspace.cards.reload()
            try await pass(bench)
            #expect(await index.titles(of: biology.id) == ["Biology", "Biology", "Biology, page 1", "Biology, page 2"])
            #expect(await index.item(.page(biology.page, in: biology.id))?.words == "the Golgi sorts proteins")
            #expect(await index.item(.cards(biology.id))?.words == "What does the Golgi do?")
            let puts = await index.puts
            try await pass(bench)
            #expect(await index.puts == puts, "nothing changed")
            // Another launch finds what it left.
            bench.desk.use(index, bench.ledger)
            try await pass(bench)
            #expect(await index.puts == puts)

            try await write(["the Golgi sorts and ships", ""], in: biology, bench)
            try await pass(bench)
            #expect(await index.puts == puts + 1)
            #expect(await index.titles(of: biology.id) == ["Biology", "Biology", "Biology, page 1"])

            _ = try await bench.workspace.library.rename(at: biology.path, to: "Cells")
            await bench.workspace.refreshIdentities()
            await bench.workspace.cards.reload()
            try await pass(bench)
            #expect(await index.titles(of: biology.id) == ["Cells", "Cells", "Cells, page 1"])
        }
    }

    // MARK: What comes out

    @Test("Trashed, deleted or locked, a notebook is out whole; put back or unlocked, it is in again")
    func comesOut() async throws {
        try await withBench { bench in
            let journal = try await notebook("Journal", ["zebrafish"], in: bench), other = try await notebook("Biology", ["osmosis"], in: bench), index = bench.index
            try await pass(bench)
            #expect(await index.titles(of: journal.id).count == 2)
            try await bench.workspace.library.setLocked(journal.id, true)
            await bench.desk.settle()
            #expect(await index.titles(of: journal.id).isEmpty)
            #expect(await index.titles(of: other.id).count == 2)
            // Open to its owner, it is still in no search but its own.
            _ = await bench.workspace.open(path: journal.path, name: "Journal")
            #expect(bench.workspace.library.locks.isOpen(journal.id))
            try await pass(bench)
            #expect(await index.titles(of: journal.id).isEmpty)
            bench.workspace.showLibrary()
            try await bench.workspace.library.setLocked(journal.id, false)
            try await pass(bench)
            #expect(await index.titles(of: journal.id).count == 2)

            for tab in bench.workspace.tabs { await bench.workspace.close(tabID: tab.id) }
            let entry = try await bench.workspace.library.trash(at: journal.path)
            await bench.workspace.refreshIdentities()
            try await gone(journal.id, from: index)
            _ = try await bench.workspace.library.store.recover(entry)
            await bench.workspace.refreshIdentities()
            try await pass(bench)
            #expect(await index.titles(of: journal.id).count == 2)
            try await bench.workspace.library.store.deletePermanently(try await bench.workspace.library.trash(at: journal.path))
            await bench.workspace.refreshIdentities()
            try await gone(journal.id, from: index)
            #expect(await index.titles(of: other.id).count == 2)
        }
    }

    private func gone(_ notebook: NotebookID, from index: ListedIndex) async throws {
        for _ in 0..<300 where await !index.titles(of: notebook).isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        #expect(await index.titles(of: notebook).isEmpty)
    }

    @Test("Locked just as it goes in, it does not stay in")
    func lockedMeanwhile() async throws {
        try await withBench { bench in
            let journal = try await notebook("Journal", ["zebrafish"], in: bench), library = bench.workspace.library
            await bench.index.onPut { try? await library.setLocked(journal.id, true) }
            try await pass(bench)
            await bench.index.onPut(nil)
            await bench.desk.settle()
            #expect(await bench.index.titles(of: journal.id).isEmpty)
            #expect(bench.ledger.entry(of: journal.id) == nil)
            // Locked on another iPad, or as the app was closed: out as it opens.
            try await library.setLocked(journal.id, false)
            try await pass(bench)
            #expect(await bench.index.titles(of: journal.id).count == 2)
        }
    }

    @Test("One that won't come out is tried again, and if it still won't the whole index is made again")
    func wontLetGo() async throws {
        try await withBench { bench in
            let journal = try await notebook("Journal", ["zebrafish"], in: bench), other = try await notebook("Biology", ["osmosis"], in: bench), index = bench.index
            try await pass(bench)
            await index.refuse(toTakeOut: 2)
            try await bench.workspace.library.setLocked(journal.id, true)
            await bench.desk.settle()
            #expect(await index.titles(of: journal.id).isEmpty)
            try await bench.workspace.library.setLocked(journal.id, false)
            try await pass(bench)
            let emptied = await index.emptied
            await index.refuse(toTakeOut: 4)
            try await bench.workspace.library.setLocked(journal.id, true)
            await bench.desk.settle()
            try await pass(bench)
            #expect(await index.emptied == emptied + 1)
            #expect(await index.titles(of: journal.id).isEmpty)
            #expect(await index.titles(of: other.id).count == 2)
        }
    }

    // MARK: Lost, stopped and off

    @Test("The index lost, or the list of what is in it, it is all made again; one that refuses is filled the next time")
    func lost() async throws {
        try await withBench { bench in
            let biology = try await notebook("Biology", ["osmosis"], in: bench), index = bench.index
            await index.refuse(toPut: true)
            try await pass(bench)
            #expect(await index.titles(of: biology.id).isEmpty)
            await index.refuse(toPut: false)
            try await pass(bench)
            #expect(await index.titles(of: biology.id).count == 2)

            await index.forget()
            bench.desk.use(index, bench.ledger)
            try await pass(bench)
            #expect(await index.titles(of: biology.id).count == 2)
            let mark = await index.state
            #expect(mark != nil && mark == bench.ledger.mark)

            try bench.ledger.start(over: nil)
            bench.desk.use(index, bench.ledger)
            try await pass(bench)
            #expect(await index.titles(of: biology.id).count == 2)
            #expect(await index.state == bench.ledger.mark)
        }
    }

    @Test("Told to stop between two pieces, it stops, and goes on from there")
    func stopped() async throws {
        try await withBench { bench in
            let biology = try await notebook("Biology", (0..<50).map { "line \($0)" }, in: bench), index = bench.index
            var rests = 0
            await #expect(throws: CancellationError.self) {
                try await pass(bench) {
                    rests += 1
                    if rests == 3 { throw CancellationError() }
                }
            }
            #expect(await index.puts == 40)
            try await pass(bench)
            #expect(await index.puts == 51)
            #expect(await index.titles(of: biology.id).count == 51)
        }
    }

    @Test("Turned off, it is empty and stays empty, also after a launch; on again, it fills")
    func off() async throws {
        try await withBench { bench in
            let biology = try await notebook("Biology", ["osmosis"], in: bench), index = bench.index
            try await pass(bench)
            #expect(bench.desk.isOn && bench.desk.isThere)
            for _ in 0..<2 {
                bench.desk.turn(false)
                await bench.desk.settle()
                try await pass(bench)
                #expect(await index.items.isEmpty)
                #expect(await index.state == nil && bench.ledger.notebooks.isEmpty)
                #expect(!Workspace().spotlight.isOn, "remembered")
                bench.desk.turn(true)
                try await pass(bench)
                #expect(await index.titles(of: biology.id).count == 2)
            }
            // Off as something goes in.
            bench.desk.use(index, bench.ledger)
            try await write(["diffusion"], in: biology, bench)
            let desk = bench.desk
            await index.onPut { await desk.turn(false) }
            try await pass(bench)
            await index.onPut(nil)
            await desk.settle()
            #expect(await index.items.isEmpty)
        }
    }

    @Test("Writing, renaming, locking, trashing, stopping and losing it in any order, it ends with just what the library's own search has", arguments: 0..<4)
    func abuse(seed: UInt64) async throws {
        try await withBench { bench in
            var dice = HandwrittenSamples.Dice(seed &+ 23), books: [Made] = [], shut: Set<NotebookID> = [], bin: [TrashEntry] = []
            let words = ["golgi", "osmosis", "diffusion", "mitosis", "", "enzyme"], index = bench.index, library = bench.workspace.library
            for n in 0..<3 { books.append(try await notebook("Book \(n)", ["golgi", "osmosis"], in: bench)) }
            for _ in 0..<35 {
                let n = Int.random(in: 0..<books.count, using: &dice), book = books[n]
                guard case .live(let path) = library.identities.resolve(book.id) else {
                    if let entry = bin.popLast() {
                        _ = try await library.store.recover(entry)
                        await bench.workspace.refreshIdentities()
                    }
                    continue
                }
                switch Int.random(in: 0..<9, using: &dice) {
                case 0, 1: try await write([words.randomElement(using: &dice)!, words.randomElement(using: &dice)!], in: Made(path: path, id: book.id, page: book.page), bench)
                case 2:
                    try await library.setLocked(book.id, !shut.contains(book.id))
                    if shut.remove(book.id) == nil { shut.insert(book.id) }
                case 3:
                    bin.append(try await library.trash(at: path))
                    await bench.workspace.refreshIdentities()
                case 4: try? await pass(bench) { if Bool.random(using: &dice) { throw CancellationError() } }
                case 5:
                    if Bool.random(using: &dice) { await index.forget() }
                    bench.desk.use(index, bench.ledger)
                case 6: await index.refuse(toTakeOut: Int.random(in: 0..<6, using: &dice))
                case 7:
                    bench.desk.turn(false)
                    bench.desk.turn(true)
                default: try await pass(bench)
                }
            }
            await index.refuse(toTakeOut: 0)
            await bench.workspace.refreshIdentities()
            try await Task.sleep(for: .milliseconds(100))
            await bench.desk.settle()
            // As a launch does.
            bench.desk.use(index, bench.ledger)
            bench.desk.sweep()
            try await Task.sleep(for: .milliseconds(100))
            await bench.desk.settle()
            try await pass(bench)
            var there: Set<String> = []
            for place in await bench.workspace.reader.places() where place.path.hasPrefix(bench.folder) {
                there.insert(SpotlightItem.Place.notebook(place.id).identifier)
                for page in try #require(await bench.workspace.reader.wordsRead(in: place)) where page.lines.joined().contains(where: \.isLetter) {
                    there.insert(SpotlightItem.Place.page(page.page, in: place.id).identifier)
                }
            }
            #expect(await Set(index.items.keys) == there)
            #expect(await index.items.values.allSatisfy { bench.workspace.library.locks.mayShow($0.place.notebook) })
        }
    }

    // MARK: When, and where a tap goes

    private final class Box { var now = ReadingConditions() }

    @Test("It is gone through while the app is in front and nobody writes, and not otherwise")
    func whenItGoes() async throws {
        try await withBench { bench in
            _ = try await notebook("Biology", ["osmosis"], in: bench)
            let iPad = Box()
            iPad.now.isActive = false
            var handed = 0, rested = 0
            let ahead = ReadAhead(reader: bench.workspace.reader, restingTime: .milliseconds(10), lookingTime: .milliseconds(50)) { iPad.now } editors: { [] }
            ahead.follow = { places, read, rest in
                handed += 1
                #expect(!places.isEmpty && !read.isEmpty)
                try await rest()
                rested += 1
            }
            ahead.start()
            try await Task.sleep(for: .milliseconds(200))
            #expect(handed == 0)
            iPad.now.isActive = true
            try await waitUntil { rested > 1 }
            iPad.now.isLowPower = true
            try await Task.sleep(for: .milliseconds(1200))
            let before = rested
            try await Task.sleep(for: .milliseconds(300))
            #expect(rested == before)
            ahead.stop()
        }
    }

    @Test("A result opens its notebook, its page, or its cards; one that is locked by now asks its owner; one that is gone says so")
    func taps() async throws {
        try await withBench { bench in
            let workspace = bench.workspace, biology = try await notebook("Biology", ["one", "two", "three"], in: bench)
            let index = try await workspace.library.store.package(at: biology.path).load().index
            let screen = try LaidOutScreen(RootView(), in: workspace, size: CGSize(width: 834, height: 1194))
            defer { screen.close() }
            await workspace.open(found: .notebook(biology.id))
            #expect(workspace.activeTabID == biology.id)
            workspace.showLibrary()
            await workspace.open(found: .page(index.pageIDs[2], in: biology.id))
            #expect(workspace.activeTabID == biology.id)
            try await waitUntil { workspace.activeTab?.editor.currentPageID == index.pageIDs[2] }
            await workspace.open(found: .page(PageID(), in: biology.id))
            #expect(workspace.banner == "That page is no longer in Biology.")
            workspace.showLibrary()
            // Its cards are gone since.
            await workspace.open(found: .cards(biology.id))
            #expect(workspace.activeTabID == biology.id)
            let line = ElementDrawing(ink: strokeDrawing(strokes: 1), layers: [])
            #expect(await workspace.cards.keep([Flashcard(question: line, answer: line, page: nil, made: 1)], in: biology.id))
            await workspace.open(found: .cards(biology.id))
            try await waitUntil { workspace.browser.section == .review && workspace.cards.sitting?.deck == biology.id }
            workspace.cards.rise()
            workspace.browser.section = .documents

            await workspace.close(tabID: biology.id)
            try await workspace.library.setLocked(biology.id, true)
            owner.answers = [.canceled]
            let opening = Task { await workspace.open(found: .page(index.pageIDs[1], in: biology.id)) }
            try await waitUntil { workspace.lockDesk.window != nil }
            #expect(workspace.tabs.isEmpty)
            workspace.lockDesk.finish(.no)
            await opening.value
            #expect(workspace.tabs.isEmpty)
            owner.answers = [.owner]
            await workspace.open(found: .page(index.pageIDs[1], in: biology.id))
            // In its new canvas, though the last one had hardly gone.
            try await waitUntil { workspace.activeTab?.editor.currentPageID == index.pageIDs[1] && workspace.activeTab?.editor.partShown != nil }
            await workspace.open(found: .notebook(NotebookID()))
            #expect(workspace.banner == "That notebook is no longer in your library.")
            workspace.banner = nil
        }
    }

    @Test("Settings has its switch on Search and how to add a widget on Home, whole at every size and the largest text, and neither where there is nothing for it")
    func settings() async throws {
        let files = FileManager.default.temporaryDirectory.appending(path: "outside-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: files) }
        let workspace = Workspace(), without = Workspace()
        workspace.spotlight.use(ListedIndex(), SpotlightLedger(folder: files))
        workspace.widgets.use(GlanceStore(folder: files)) {}
        without.widgets.useNone()
        for size in [CGSize(width: 834, height: 1194), CGSize(width: 1194, height: 834), CGSize(width: 390, height: 1194)] {
            for text in [DynamicTypeSize.large, .accessibility5] {
                for (page, words) in [(AnyView(SearchSettingsPage()), "Show in Spotlight"), (AnyView(HomeSettingsPage()), "To add a widget")] {
                    let screen = try LaidOutScreen(page, in: workspace, size: size, typeSize: text)
                    // A system switch's frame is its words', and not its row's.
                    let faults = try await screen.faults { $0 == words || $0.hasPrefix("Read older notebooks") }, isThere = try await screen.elements().contains { $0.label.contains(words) }
                    #expect(faults.isEmpty, "\(words) at \(size), \(text): \(faults)")
                    // Below the fold of a low window.
                    #expect(isThere || text != .large || size.height < 1_000, "\(words) at \(size)")
                    screen.close()
                    let bare = try LaidOutScreen(page, in: without, size: size, typeSize: text)
                    #expect(try await !bare.elements().contains { $0.label.contains(words) })
                    bare.close()
                }
            }
        }
    }

    /// The system's own, in an index of the simulator's.
    @Test("The system's index takes items, keeps its mark, lets go of a notebook whole, and is empty when told to be")
    func system() async throws {
        let index = try #require(SystemSpotlight(named: "test-\(UUID().uuidString)") { _ in }), notebook = NotebookID(), other = NotebookID()
        try await index.start(over: "here")
        #expect(try await index.mark() == "here")
        let items = [notebook, other].flatMap { id in
            SpotlightItem.all(of: id, named: "Zebrafish", in: "", isBoard: false, modified: .now, pages: [(PageID(), 1, ["zebrafish"])], cards: (2, "fins"))
        }
        try await index.put(items)
        try await index.takeOut([items[0].place.identifier])
        try await index.takeOut([notebook])
        #expect(try await index.mark() == "here")
        try await index.start(over: nil)
        // The system forgets the mark a moment after it says it is done.
        for _ in 0..<100 where try await index.mark() != nil { try await Task.sleep(for: .milliseconds(100)) }
        #expect(try await index.mark() == nil)
    }
}
