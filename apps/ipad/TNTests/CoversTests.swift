import CoreGraphics
import Foundation
import Testing
@testable import TNFormat
@testable import TNLibrary
@testable import TNModel
@testable import TNNotebook
@testable import TNRender

@Suite("Covers: kept for the next launch, drawn a few at a time, and never of what is locked")
@MainActor
struct CoversTests {
    /// The library at `base` as a launch of the app opens it.
    private func launch(_ base: URL) throws -> (library: Library, kept: CoverStore) {
        let kept = CoverStore(folder: base.appendingPathComponent("Covers", isDirectory: true))
        return (Library(store: try LibraryStore(base: base), coverFiles: kept), kept)
    }

    private func files(_ base: URL) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: base.appendingPathComponent("Covers").path)) ?? []).sorted()
    }

    /// Keeping is behind the drawing, which waits for none of it.
    private func waitFor(_ count: Int, in store: CoverStore) async throws {
        for _ in 0..<2000 {
            if await store.sizeForTesting.count == count { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        Issue.record("\(await store.sizeForTesting.count) are kept, not \(count)")
    }

    @Test("A cover drawn once is there at the next launch before anything is drawn, and for that save of the notebook alone")
    func nextLaunch() async throws {
        let scratch = try Scratch("covers-launch")
        defer { withExtendedLifetime(scratch) {} }
        let item: TNLibrary.LibraryItem
        do {
            let (library, kept) = try launch(scratch.root)
            item = try await library.store.createNotebook(named: "Plain", in: "")
            _ = try await library.glance()
            #expect(library.coverAtOnce(of: item, setting: .matchApp, themeIsDark: false) == nil)
            #expect(await library.keptCover(of: item, setting: .matchApp, themeIsDark: false) == nil)
            let drawn = try #require(await library.cover(of: item, setting: .matchApp, themeIsDark: false))
            #expect(library.coverAtOnce(of: item, setting: .matchApp, themeIsDark: false) === drawn)
            #expect(library.coverAtOnce(of: item, setting: .matchApp, themeIsDark: true) == nil, "the night's is another")
            try await waitFor(1, in: kept)
        }
        let (library, kept) = try launch(scratch.root)
        let found = try #require(await library.keptCover(of: item, setting: .matchApp, themeIsDark: false))
        #expect(found.width == Renderer.thumbnailPixels(for: .letter).width)
        #expect(await library.cover(of: item, setting: .matchApp, themeIsDark: false) === found, "and it is right, so none is drawn")

        guard case .opened(let notebook) = await library.checkout(item.relativePath, schedule: fast) else { Issue.record("open failed"); return }
        let page = notebook.pageIDs[0]
        notebook.windowChanged(to: [page])
        try await waitUntil { notebook.state(of: page)?.content != nil }
        notebook.inkChanged(on: page, TestInk.drawing(strokes: 1))
        #expect(await notebook.close() == .clean)
        library.release(item.relativePath)
        let glance = try await library.glance()
        let saved = try #require(glance.item(at: item.relativePath))
        library.purge()
        #expect(await library.keptCover(of: saved, setting: .matchApp, themeIsDark: false) == nil)
        #expect(await library.cover(of: saved, setting: .matchApp, themeIsDark: false) != nil)
        try await waitFor(1, in: kept)
        #expect(files(scratch.root).count == 1, "the last of a notebook takes the place of the one before")
    }

    @Test("A locked notebook's cover goes from the iPad and from memory, and none is kept while it is locked")
    func locked() async throws {
        let scratch = try Scratch("covers-lock")
        defer { withExtendedLifetime(scratch) {} }
        let (library, kept) = try launch(scratch.root)
        let item = try await library.store.createNotebook(named: "Secret", in: "")
        let other = try await library.store.createNotebook(named: "Plain", in: "")
        _ = try await library.glance()
        for one in [item, other] { _ = await library.cover(of: one, setting: .matchApp, themeIsDark: false) }
        try await waitFor(2, in: kept)
        try await library.setLocked(try #require(item.notebookID), true)
        try await waitFor(1, in: kept)
        #expect(files(scratch.root).allSatisfy { !$0.contains(item.notebookID!.raw.uuidString) })
        #expect(library.coverAtOnce(of: item, setting: .matchApp, themeIsDark: false) == nil)
        #expect(await library.keptCover(of: item, setting: .matchApp, themeIsDark: false) == nil)
        #expect(await library.cover(of: item, setting: .matchApp, themeIsDark: false) == nil)
        // One on its way to the disk as the lock goes on is not kept either.
        let key = CoverKey(notebook: try #require(item.notebookID), appearance: .light, own: false)
        await kept.keep(Data([1]), CoverStamp(saved: 1, version: 1), for: key)
        #expect(await kept.sizeForTesting.count == 1)
        // Nor by the next launch, whatever it finds.
        #expect(library.coverAtOnce(of: other, setting: .matchApp, themeIsDark: false) != nil)
    }

    @Test("What left the library leaves the covers, one in the trash keeps its own, and other fonts have all drawn again")
    func gone() async throws {
        let scratch = try Scratch("covers-gone")
        defer { withExtendedLifetime(scratch) {} }
        let (library, kept) = try launch(scratch.root)
        let first = try await library.store.createNotebook(named: "First", in: ""), second = try await library.store.createNotebook(named: "Second", in: "")
        _ = try await library.glance()
        for one in [first, second] { _ = await library.cover(of: one, setting: .matchApp, themeIsDark: false) }
        try await waitFor(2, in: kept)
        let entry = try await library.trash(at: first.relativePath)
        _ = try await library.glance()
        #expect(await library.keptCover(of: entry.item, setting: .matchApp, themeIsDark: false) != nil)
        #expect(await kept.sizeForTesting.count == 2)
        try await library.store.deletePermanently(entry)
        _ = try await library.glance()
        try await waitFor(1, in: kept)
        library.covers.forgetAll()
        try await waitFor(0, in: kept)
        #expect(library.coverAtOnce(of: second, setting: .matchApp, themeIsDark: false) == nil)
    }

    @Test("Past its size the store lets the notebook changed longest ago go, and what is no cover of this build's goes when it is looked in")
    func bounds() async throws {
        let scratch = try Scratch("covers-bound")
        defer { withExtendedLifetime(scratch) {} }
        let keys = (0..<4).map { _ in CoverKey(notebook: NotebookID(), appearance: .light, own: false) }
        let store = CoverStore(folder: scratch.root, limit: 250)
        await store.keep(Data(count: 100), CoverStamp(saved: 1, version: 1), for: keys[0])
        #expect(await store.sizeForTesting.count == 0, "none before the library was read")
        await store.sweep(keeping: Set(keys.map(\.notebook)))
        for (n, saved) in [(0, 30), (1, 10), (2, 20)] {
            await store.keep(Data(count: 100), CoverStamp(saved: UInt64(saved), version: 1), for: keys[n])
        }
        #expect(await store.sizeForTesting == (2, 200))
        #expect(await store.holds(keys[1].notebook, savedAt: 10, following: .light) == false)
        #expect(await store.holds(keys[0].notebook, savedAt: 30, following: .light))
        #expect(await store.holds(keys[0].notebook, savedAt: 29, following: .light) == false)
        await store.keep(Data(count: 300), CoverStamp(saved: 40, version: 1), for: keys[3])
        #expect(await store.sizeForTesting.count == 2)

        try Data([1]).write(to: scratch.root.appendingPathComponent("0_old.jpg"))
        let next = CoverStore(folder: scratch.root)
        #expect(await next.sizeForTesting.count == 2)
        #expect(try FileManager.default.contentsOfDirectory(atPath: scratch.root.path).count == 2)
    }

    @Test("A notebook with a look of its own has the one cover by day and by night")
    func ownAppearance() async throws {
        let scratch = try Scratch("covers-own")
        defer { withExtendedLifetime(scratch) {} }
        let (library, _) = try launch(scratch.root)
        let item = try await library.store.createNotebook(named: "Own", in: "")
        guard case .opened(let notebook) = await library.checkout(item.relativePath, schedule: fast) else { Issue.record("open failed"); return }
        notebook.setOwnAppearance(.dark)
        #expect(await notebook.close() == .clean)
        library.release(item.relativePath)
        let saved = try #require(try await library.glance().item(at: item.relativePath))
        let day = try #require(await library.cover(of: saved, setting: .matchApp, themeIsDark: false))
        #expect(library.coverAtOnce(of: saved, setting: .matchApp, themeIsDark: true) === day)
        #expect(library.coverAtOnce(of: saved, setting: .light, themeIsDark: false) === day)
    }

    @Test("Covers nobody has looked at yet are drawn ahead, kept, and held in no memory")
    func ahead() async throws {
        let scratch = try Scratch("covers-ahead")
        defer { withExtendedLifetime(scratch) {} }
        let (library, kept) = try launch(scratch.root)
        for name in ["One", "Two"] { _ = try await library.store.createNotebook(named: name, in: "") }
        _ = try await library.store.createWhiteboard(named: "Board", in: "")
        let secret = try await library.store.createNotebook(named: "Secret", in: "")
        try await library.setLocked(try #require(secret.notebookID), true)
        let items = try await library.glance().tree
        var rests = 0
        try await library.covers.drawAhead(items, setting: .matchApp, themeIsDark: false) { rests += 1 }
        #expect(rests == 3)
        try await waitFor(3, in: kept)
        #expect(items.allSatisfy { library.coverAtOnce(of: $0, setting: .matchApp, themeIsDark: false) == nil })
        try await library.covers.drawAhead(items, setting: .matchApp, themeIsDark: false) { rests += 1 }
        #expect(rests == 3, "what is kept is not drawn again")
        await #expect(throws: CancellationError.self) {
            try await library.covers.drawAhead(items, setting: .matchApp, themeIsDark: true) { throw CancellationError() }
        }
    }

    @Test("Home's first reading has the kept covers in memory before it is shown, in the time it has and of what is not locked")
    func madeReady() async throws {
        let scratch = try Scratch("covers-ready")
        defer { withExtendedLifetime(scratch) {} }
        do {
            let (library, kept) = try launch(scratch.root)
            for name in ["One", "Two", "Three", "Secret"] { _ = try await library.store.createNotebook(named: name, in: "") }
            try await library.covers.drawAhead(try await library.glance().tree, setting: .matchApp, themeIsDark: false) {}
            try await waitFor(4, in: kept)
        }
        let (library, _) = try launch(scratch.root)
        func shown(_ items: [TNLibrary.LibraryItem]) -> Set<String> {
            Set(items.filter { library.coverAtOnce(of: $0, setting: .matchApp, themeIsDark: false) != nil }.map(\.name))
        }
        let browser = LibraryBrowser(library: library, options: HomeOptions(store: MemoryViewOptionsStore()))
        await browser.reload { glance in
            #expect(browser.glance == nil, "it is shown once they are in")
            await library.readyCovers(of: glance.tree, setting: .matchApp, themeIsDark: false, within: .zero)
            #expect(shown(glance.tree).isEmpty, "none is waited for longer than that")
            await library.readyCovers(of: glance.tree.filter { $0.name != "Secret" }, setting: .matchApp, themeIsDark: false, within: .seconds(30))
        }
        #expect(shown(browser.displayed) == ["One", "Two", "Three"])
        var asked = 0
        await browser.reload { _ in asked += 1 }
        #expect(asked == 0, "only the first is waited for")

        library.purge()
        let secret = try #require(browser.displayed.first { $0.name == "Secret" })
        try await library.setLocked(try #require(secret.notebookID), true)
        await library.readyCovers(of: browser.displayed, setting: .matchApp, themeIsDark: false, within: .seconds(30))
        #expect(shown(browser.displayed) == ["One", "Two", "Three"])
    }

    // MARK: Turns

    @Test("The first asked for is drawn first, two at a time and never two of one notebook, and one ahead only when none waits")
    func turns() async throws {
        let turns = CoverTurns(most: 2)
        let books = (0..<4).map { _ in NotebookID() }
        var took: [String] = []
        func ask(_ name: String, _ book: Int, isAhead: Bool = false) -> Task<Void, Never> {
            Task { if await turns.take(books[book], isAhead: isAhead) { took.append(name) } else { took.append("not \(name)") } }
        }
        func settled(_ count: Int) async throws { try await waitUntil { took.count == count } }
        _ = ask("a", 0); try await settled(1)
        _ = ask("a again", 0)
        _ = ask("b", 1); try await settled(2)
        _ = ask("ahead", 2, isAhead: true)
        let gone = ask("c", 2)
        _ = ask("d", 3)
        try await Task.sleep(for: .milliseconds(30))
        #expect(took == ["a", "b"])
        gone.cancel(); try await settled(3)
        #expect(took.last == "not c", "one scrolled away asks for none")
        turns.give(books[1]); try await settled(4)
        #expect(took.last == "d", "the one of a's notebook waits for a")
        turns.give(books[0]); try await settled(5)
        #expect(took.last == "a again")
        turns.give(books[3])
        try await Task.sleep(for: .milliseconds(30))
        #expect(took.count == 5, "one ahead waits until nothing else is drawn")
        turns.give(books[0]); try await settled(6)
        #expect(took.last == "ahead")
    }

    @Test("A cache whose values are used keeps those longest, and lets go of what it is told to")
    func boundedCache() {
        var cache = BoundedCache<Int, Int>(bound: 30, cost: { $0 })
        for n in 1...3 { cache.insert(10, for: n) }
        #expect(cache.use(1) == 10)
        cache.insert(10, for: 4)
        #expect(cache[1] == 10 && cache[2] == nil && cache[3] == 10)
        cache.remove { $0 == 3 }
        #expect(cache[3] == nil && cache[1] == 10)
        cache.insert(20, for: 5)
        #expect(cache[1] == nil && cache[4] == 10 && cache[5] == 20)
    }
}
