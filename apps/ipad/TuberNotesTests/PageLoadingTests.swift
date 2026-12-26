import Foundation
import Testing
@testable import TNCanvas
@testable import TNEditor
@testable import TNFormat
@testable import TNModel
@testable import TNNotebook
import UIKit

/// What a turn finds held, and what holding more may not cost: the window
/// follows the pages as they move, a jump waits for its page, and the
/// notebook keeps the pages shown last under a budget, which must never show
/// stale ink, drop an edit, let go of unsaved work, or grow past its bound.
@Suite("Page loading: what a turn finds ready, and what keeping pages may not lose")
@MainActor
final class PageLoadingTests: HostingSuite {
    @MainActor
    struct Editor {
        let notebook: Notebook
        let binding: EditorBinding
        let runtime: PagedCanvasController
        let window: UIWindow
        let directory: URL
        let store: WatchedStore

        func close() async {
            await store.release()
            await store.acceptSaves()
            _ = binding.retireAll()
            binding.drain()
            _ = await notebook.close()
            window.rootViewController = nil
            try? FileManager.default.removeItem(at: directory)
        }
    }

    /// A notebook of `pages` pages on disk, each holding `strokes` lines,
    /// opened again as the app opens one, with its editor on the first
    /// page. The pages at `missing` do not read.
    private func open(pages: Int, strokes: Int = 0, missing: [Int] = [], budget: Int? = nil) async throws -> Editor {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let created = try await Notebook.create(at: directory.appending(path: "Space"), schedule: fast)
        var ids = [created.pageIDs[0]]
        for _ in 1..<pages { ids.append(created.appendPage(after: ids.last)) }
        if strokes > 0 {
            created.windowChanged(to: [ids[0]])
            try await waitUntil { created.state(of: ids[0])?.content != nil }
            for page in ids { created.inkChanged(on: page, strokeDrawing(strokes: strokes)) }
        }
        _ = created.drainChanges()
        #expect(await created.close() == .clean)
        let base = try #require(created.store as? NotebookStore)
        for index in missing {
            try await base.space.breakPage(created.pageIDs[index], of: base.notebookID)
        }
        let store = WatchedStore(base)
        let notebook = try await Notebook.open(store: store, schedule: fast)
        if let budget { Self.limit(notebook, toBudget: budget) }
        let binding = EditorBinding(notebook: notebook, environment: testEnvironment, onLinkActivated: { _ in })
        let runtime = binding.host as! PagedCanvasController
        let window = host(runtime)
        return Editor(notebook: notebook, binding: binding, runtime: runtime, window: window, directory: directory, store: store)
    }

    /// Memory as the system would report it to a notebook whose cache, once
    /// full, holds `budget`: what is left falls as the cache fills.
    private static func limit(_ notebook: Notebook, toBudget budget: Int) {
        let total = Notebook.cacheMargin + 2 * budget
        notebook.headroom = { [unowned notebook] in total - notebook.cachedBytes }
    }

    private func isUnloaded(_ state: PageState?) -> Bool {
        if case .unloaded = state { true } else { false }
    }

    /// A finger turn from where the pages rest to `index`, a frame at a
    /// time, as the scroll view would move them, coming to rest there.
    private func swipe(_ runtime: PagedCanvasController, to index: Int, frames: Int = 4) {
        let from = runtime.scrollView.contentOffset.x
        let to = runtime.currentLayout.offset(at: index).x
        runtime.scrollViewWillBeginDragging(runtime.scrollView)
        for n in 1...frames {
            let x = from + (to - from) * Double(n) / Double(frames)
            runtime.scrollView.setContentOffset(CGPoint(x: x, y: 0), animated: false)
        }
        runtime.scrollViewDidEndDecelerating(runtime.scrollView)
    }

    // MARK: Ink integrity

    @Test("An edit on a page shows after turning far away and back, whether the notebook kept the page or let it go", arguments: [true, false])
    func anEditSurvivesTurningAwayAndBack(kept: Bool) async throws {
        let editor = try await open(pages: 30, budget: kept ? nil : 0)
        let (notebook, runtime) = (editor.notebook, editor.runtime)
        let ids = notebook.pageIDs
        try await waitUntil { runtime.canvases[ids[0]] != nil }
        commitStroke(on: try #require(runtime.canvases[ids[0]]))
        await notebook.flush()
        #expect(!notebook.isDirty)

        settle(runtime, at: 20)
        try await waitUntil { runtime.canvases[ids[20]] != nil }
        #expect(isUnloaded(notebook.state(of: ids[0])) == !kept, kept ? "the page shown last is kept" : "with no budget the page is let go")
        #expect((runtime.snapshots[ids[0]] != nil) == kept, "the runtime holds a snapshot only of a page the notebook holds")

        settle(runtime, at: 0)
        try await waitUntil { runtime.canvases[ids[0]] != nil }
        #expect(runtime.canvases[ids[0]]?.ink.strokes.count == 1)
        #expect(notebook.state(of: ids[0])?.content?.ink.strokes.count == 1)
        #expect(!notebook.isDirty, "turning is not an edit")
        await editor.close()
    }

    @Test("An undo reaches a page the notebook let go, and the page comes back as the undo left it")
    func undoReachesAPageLetGo() async throws {
        let editor = try await open(pages: 30, budget: 0)
        let (notebook, binding, runtime) = (editor.notebook, editor.binding, editor.runtime)
        let ids = notebook.pageIDs
        settle(runtime, at: 2)
        try await waitUntil { runtime.canvases[ids[2]] != nil }
        commitStroke(on: try #require(runtime.canvases[ids[2]]))
        await notebook.flush()
        settle(runtime, at: 25)
        try await waitUntil { runtime.canvases[ids[25]] != nil }
        #expect(isUnloaded(notebook.state(of: ids[2])))

        binding.undoRequested()
        try await waitUntil { runtime.currentPageID == ids[2] && runtime.canvases[ids[2]] != nil }
        #expect(runtime.canvases[ids[2]]?.ink.strokes.isEmpty == true)
        #expect(notebook.state(of: ids[2])?.content?.ink.strokes.isEmpty == true)
        #expect(notebook.canRedo)
        await editor.close()
    }

    @Test("A page with unsaved ink is never let go, whatever the budget, and is let go once it is saved")
    func unsavedInkIsNeverEvicted() async throws {
        let editor = try await open(pages: 30, budget: 0)
        let (notebook, runtime, store) = (editor.notebook, editor.runtime, editor.store)
        let ids = notebook.pageIDs
        try await waitUntil { runtime.canvases[ids[0]] != nil }
        await store.hold()
        commitStroke(on: try #require(runtime.canvases[ids[0]]))
        settle(runtime, at: 20)
        settle(runtime, at: 24)
        #expect(notebook.state(of: ids[0])?.content?.ink.strokes.count == 1, "the unsaved page is held")
        #expect(notebook.state(of: ids[0])?.isDirty == true)

        await store.release()
        await notebook.flush()
        #expect(!notebook.isDirty)
        settle(runtime, at: 20)
        #expect(isUnloaded(notebook.state(of: ids[0])), "saved, it goes at the next window")
        await editor.close()
    }

    @Test("A save after turning through the notebook and back names only the page that changed")
    func savesNameOnlyChangedPages() async throws {
        let editor = try await open(pages: 40, strokes: 3)
        let (notebook, runtime, store) = (editor.notebook, editor.runtime, editor.store)
        let ids = notebook.pageIDs
        for index in stride(from: 3, through: 30, by: 3) { swipe(runtime, to: index) }
        settle(runtime, at: 10)
        try await waitUntil { runtime.canvases[ids[10]]?.surface.hasDrawn == true }
        await notebook.flush()
        #expect(store.saved.isEmpty, "loading, keeping and showing pages writes nothing")

        commitStroke(on: try #require(runtime.canvases[ids[10]]))
        await notebook.flush()
        #expect(store.saved.map(\.pages) == [[ids[10]]])
        #expect(store.saved.first?.indexChanged == false)
        await editor.close()
    }

    @Test("A page the notebook refuses shows its refusal however it is reached: a jump, a swipe through it, or a turn back")
    func aRefusedPageSaysWhyEveryWay() async throws {
        let editor = try await open(pages: 12, missing: [6])
        let (notebook, runtime) = (editor.notebook, editor.runtime)
        let ids = notebook.pageIDs
        let fault = PlaceholderCopy.text(for: .layerRefused(.fileMissing(LayerID())))
        try await waitUntil { runtime.canvases[ids[0]] != nil }

        runtime.scroll(to: ids[6])
        try await waitUntil { runtime.currentPageID == ids[6] }
        // Loading until it was read.
        try await waitUntil { runtime.placeholders[ids[6]]?.text == fault }
        #expect(runtime.canvases[ids[6]] == nil)

        swipe(runtime, to: 9)
        // Back to page 5, which holds page 7 two behind it: a swipe that
        // passes the refused page on the way.
        swipe(runtime, to: 4, frames: 12)
        try await waitUntil { runtime.placeholders[ids[6]]?.text == fault }
        #expect(runtime.canvases[ids[6]] == nil, "never an editable canvas over a page that cannot save")
        await editor.close()
    }

    @Test("A page out of sight rests once it has drawn, one only in view after a while, and both draw what changes on them")
    func outOfSightRests() async throws {
        let editor = try await open(pages: 5, strokes: 2)
        let runtime = editor.runtime, ids = editor.notebook.pageIDs
        func isResting(_ index: Int) -> Bool? {
            runtime.canvases[ids[index]].map { $0.surface.renderer.isResting($0.surface.glass) }
        }
        try await waitUntil { isResting(1) == true }
        #expect(isResting(0) == false, "the one being read never does: ink comes to it at any moment")

        let beside = try #require(runtime.canvases[ids[1]]).surface.renderer
        beside.owe()
        #expect(isResting(1) == false)
        // Only a frame drawn takes it back to rest.
        try await waitUntil { isResting(1) == true }

        settle(runtime, at: 1)
        #expect(isResting(1) == false)
        try await waitUntil { isResting(0) == true && isResting(2) == true }
        #expect(isResting(1) == false)

        // Two of them in view, and none turned to yet.
        let (one, two) = (runtime.restingOffset(at: 1), runtime.restingOffset(at: 2))
        runtime.scrollView.contentOffset = CGPoint(x: (one.x + two.x) / 2, y: (one.y + two.y) / 2)
        #expect(isResting(2) == false, "it may be written on at once")
        try await waitUntil { isResting(2) == true }
        #expect(isResting(1) == false)
        try #require(runtime.canvases[ids[2]]).surface.renderer.owe()
        #expect(isResting(2) == false)
        settle(runtime, at: 2)
        try await waitUntil { isResting(1) == true }
        #expect(isResting(2) == false)
        await editor.close()
    }

    // MARK: Memory

    @Test("Swiping through three hundred pages keeps what the notebook holds inside its budget, and the canvases few")
    func swipingThroughEverythingStaysBounded() async throws {
        let budget = 40 << 20
        let editor = try await open(pages: 300, strokes: 2, budget: budget)
        let (notebook, runtime) = (editor.notebook, editor.runtime)
        let ids = notebook.pageIDs
        try await waitUntil { runtime.canvases[ids[0]] != nil }
        // A Letter composite at the base scale is the largest thing a page
        // holds; the window is at most eight pages.
        let composite = Int(612 * Notebook.baseCompositeScale) * 4 * Int(792 * Notebook.baseCompositeScale)
        let mostHeld = 8 + budget / composite + 1
        var peak = 0, peakCached = 0
        runtime.scrollViewWillBeginDragging(runtime.scrollView)
        let width = runtime.currentLayout.slot.width
        for index in 1..<ids.count {
            for quarter in 1...4 {
                runtime.scrollView.setContentOffset(CGPoint(x: width * (Double(index - 1) + Double(quarter) / 4), y: 0), animated: false)
            }
            try await waitUntil { runtime.snapshots[ids[index]] != nil }
            let held = ids.count { notebook.state(of: $0)?.content != nil }
            peak = max(peak, held)
            peakCached = max(peakCached, notebook.cachedBytes)
            #expect(notebook.cachedBytes <= budget, "on page \(index + 1) the cache holds \(notebook.cachedBytes) bytes")
            #expect(held <= mostHeld, "on page \(index + 1) the notebook holds \(held) pages")
            #expect(runtime.canvases.count <= 4, "on page \(index + 1) there are \(runtime.canvases.count) canvases")
            #expect(runtime.snapshots.keys.allSatisfy { notebook.state(of: $0)?.content != nil }, "a snapshot only of a page the notebook holds")
        }
        runtime.scrollViewDidEndDecelerating(runtime.scrollView)
        #expect(peakCached > budget / 2, "the cache was used: it held \(peakCached) bytes at most")
        await editor.close()
    }

    @Test("A fling reads the page it stops on next, and none of the pages it passed while the store was busy")
    func aFlingReadsOnlyWhatItStillWants() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let created = try await Notebook.create(at: directory.appending(path: "Space"), schedule: fast)
        var ids = [created.pageIDs[0]]
        for _ in 1..<60 { ids.append(created.appendPage(after: ids.last)) }
        _ = created.drainChanges()
        #expect(await created.close() == .clean)
        let store = WatchedStore(try #require(created.store as? NotebookStore))
        let notebook = try await Notebook.open(store: store, schedule: fast)
        await store.holdReads()
        for page in ids.prefix(50) { notebook.windowChanged(to: [page]) }
        try await waitUntil { store.read.count == 2 }
        await store.releaseReads()
        try await waitUntil { notebook.state(of: ids[49])?.content != nil }
        // The first two reads go out together, in either order.
        #expect(store.read.count == 3)
        #expect(Set(store.read.prefix(2)) == [ids[0], ids[1]])
        #expect(store.read.last == ids[49])
        #expect(notebook.state(of: ids[25])?.content == nil)
        _ = notebook.drainChanges()
        _ = await notebook.close()
    }

    // MARK: The budget, from the memory left

    @Test("The page cache may hold half of what the app could still use beyond a gigabyte, and grows as that grows")
    func theBudgetFollowsTheMemoryLeft() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let notebook = try await Notebook.create(at: directory.appending(path: "Space"), schedule: fast)
        @MainActor final class Left { var bytes = 0 }
        let reading = Left()
        notebook.headroom = { reading.bytes }
        #expect(notebook.pageCacheBudget == 0, "nothing left, nothing kept")
        reading.bytes = Notebook.cacheMargin / 2
        #expect(notebook.pageCacheBudget == 0, "inside the margin, nothing kept")
        reading.bytes = Notebook.cacheMargin + (400 << 20)
        #expect(notebook.pageCacheBudget == 200 << 20)
        reading.bytes = Notebook.cacheMargin + (4 << 30)
        #expect(notebook.pageCacheBudget == 2 << 30, "more memory, a larger cache")
        reading.bytes = Notebook.cacheMargin + (400 << 20)
        #expect(notebook.pageCacheBudget == 200 << 20, "and smaller again as the rest of the app takes it")
        _ = notebook.drainChanges()
        _ = await notebook.close()
    }

    @Test("A memory warning cuts the cache to a quarter until the pressure passes, critical empties it, and unsaved ink stays through both")
    func pressureCutsTheCache() async throws {
        let editor = try await open(pages: 40, strokes: 2, budget: 400 << 20)
        let (notebook, binding, runtime, store) = (editor.notebook, editor.binding, editor.runtime, editor.store)
        let ids = notebook.pageIDs
        try await waitUntil { runtime.canvases[ids[0]] != nil }
        await store.hold()
        commitStroke(on: try #require(runtime.canvases[ids[0]]))
        for index in stride(from: 4, through: 24, by: 4) {
            settle(runtime, at: index)
            try await waitUntil { runtime.canvases[ids[index]] != nil }
        }
        let full = notebook.cachedBytes
        #expect(full > 0)
        #expect(notebook.state(of: ids[0])?.isDirty == true)

        binding.intention { notebook.memoryPressure(.warning) }
        #expect(notebook.cachedBytes <= full / 4)
        #expect(notebook.pageCacheBudget <= full / 4, "held there while the system is pressed")
        settle(runtime, at: 30)
        try await waitUntil { runtime.canvases[ids[30]] != nil }
        settle(runtime, at: 36)
        try await waitUntil { runtime.canvases[ids[36]] != nil }
        #expect(notebook.cachedBytes <= full / 4, "turning on does not grow it")
        #expect(notebook.state(of: ids[0])?.content?.ink.strokes.count == 3, "the unsaved page is held, its two strokes and the new one")

        binding.intention { notebook.memoryPressure(.critical) }
        #expect(notebook.cachedBytes == 0)
        #expect(notebook.state(of: ids[0])?.content?.ink.strokes.count == 3, "the unsaved page is held, its two strokes and the new one")
        #expect(runtime.canvases[ids[36]] != nil, "the window's pages stay")

        binding.intention { notebook.memoryPressure(.normal) }
        #expect(notebook.pageCacheBudget == 400 << 20, "the pressure passed, the cache may grow again")

        await store.release()
        await notebook.flush()
        #expect(!notebook.isDirty)
        await editor.close()
    }

    @Test("Going to the background waits for the save running, then lets go of every clean page kept, and keeps the window's pages and an unsaved one")
    func theBackgroundEmptiesTheCache() async throws {
        let editor = try await open(pages: 30, strokes: 2)
        let (notebook, runtime, store) = (editor.notebook, editor.runtime, editor.store)
        let view = EditorViewModel(binding: editor.binding, palette: ToolPalette(store: MemoryPaletteStore()), theme: .macaron)
        let ids = notebook.pageIDs
        try await waitUntil { runtime.canvases[ids[0]] != nil }
        await store.hold()
        await store.refuseSaves()
        commitStroke(on: try #require(runtime.canvases[ids[0]]))
        for index in [8, 16, 24] {
            settle(runtime, at: index)
            try await waitUntil { runtime.canvases[ids[index]]?.surface.hasDrawn == true }
        }
        let kept = notebook.cachedBytes
        #expect(kept > 0)

        let backgrounding = Task { await view.enteredBackground() }
        for _ in 0..<5 { await hop() }
        #expect(notebook.cachedBytes == kept, "nothing goes while the save runs")
        #expect(!store.saved.isEmpty, "the save is out")
        await store.release()
        await backgrounding.value

        #expect(notebook.cachedBytes == 0)
        #expect(notebook.state(of: ids[0])?.isDirty == true, "the save failed, so the page is still owed")
        #expect(notebook.state(of: ids[0])?.content?.ink.strokes.count == 3, "and held, its two strokes and the new one")
        #expect(notebook.state(of: ids[24])?.content != nil, "the window's pages stay")
        #expect(runtime.canvases[ids[24]]?.surface.hasDrawn == true, "and the page on the screen stays drawn")
        #expect(isUnloaded(notebook.state(of: ids[12])))

        await store.acceptSaves()
        await notebook.flush()
        #expect(!notebook.isDirty)
        await editor.close()
    }

    @Test("Memory pressure lets go of every page outside the window, and a page let go comes back when turned to")
    func memoryPressureEmptiesTheCache() async throws {
        let editor = try await open(pages: 20, strokes: 2)
        let (notebook, binding, runtime) = (editor.notebook, editor.binding, editor.runtime)
        let ids = notebook.pageIDs
        try await waitUntil { runtime.canvases[ids[0]] != nil }
        settle(runtime, at: 15)
        try await waitUntil { runtime.canvases[ids[15]] != nil }
        #expect(notebook.state(of: ids[0])?.content != nil, "kept")

        binding.intention { notebook.prune() }
        #expect(isUnloaded(notebook.state(of: ids[0])))
        #expect(runtime.snapshots[ids[0]] == nil)
        #expect(notebook.cachedBytes == 0)
        #expect(runtime.canvases[ids[15]] != nil, "the window's pages stay")

        settle(runtime, at: 0)
        try await waitUntil { runtime.canvases[ids[0]]?.ink.strokes.count == 2 }
        await editor.close()
    }

    // MARK: The window, in the runtime

    /// A hosted runtime with `count` pages, each installed blank.
    private func installedRuntime(_ reporter: RecordingReporter, pages count: Int) -> (PagedCanvasController, [PageID]) {
        let runtime = hosted(reporter)
        let pages = descriptors(count)
        runtime.setPages(pages, seq: StructureSeq(1), answering: nil)
        for page in pages { installBlank(page.id, on: runtime) }
        return (runtime, pages.map(\.id))
    }

    @Test("Under a finger the window follows the page nearest the middle, and a page is built as it comes near the screen or once the pages rest")
    func theWindowFollowsTheFinger() async throws {
        let reporter = RecordingReporter()
        let (runtime, ids) = installedRuntime(reporter, pages: 12)
        #expect(Set(runtime.canvases.keys) == Set(ids[0...2]), "at rest the page past the next is built too")
        let width = runtime.currentLayout.slot.width

        runtime.scrollViewWillBeginDragging(runtime.scrollView)
        runtime.scrollView.setContentOffset(CGPoint(x: width * 0.6, y: 0), animated: false)
        #expect(Set(runtime.canvases.keys) == Set(ids[0...2]), "a single turn builds nothing while it moves")
        #expect(reporter.windows.last.map(Set.init) == Set(ids[0...5]), "the window reaches four ahead of where the pages go")
        #expect(reporter.becameCurrent.isEmpty, "nothing has landed")

        runtime.scrollView.setContentOffset(CGPoint(x: width * 1.6, y: 0), animated: false)
        #expect(runtime.canvases[ids[3]] != nil, "a page half a slot from the screen is built at once")
        #expect(runtime.canvases[ids[4]] == nil, "and one further waits")
        #expect(Set(runtime.canvases.keys) == Set(ids[0...3]), "the page the focus left keeps its neighbours")

        runtime.scrollView.setContentOffset(CGPoint(x: width * 2.6, y: 0), animated: false)
        #expect(runtime.canvases[ids[4]] != nil)
        #expect(runtime.canvases[ids[0]] == nil, "a page two behind the page left is let go")
        #expect(runtime.canvases.count == 4)

        runtime.scrollView.setContentOffset(CGPoint(x: width * 3, y: 0), animated: false)
        runtime.scrollViewDidEndDecelerating(runtime.scrollView)
        #expect(reporter.becameCurrent == [ids[3]])
        #expect(Set(runtime.canvases.keys) == Set(ids[2...5]), "at rest the live window is the page, one either side, and the page past the next")
        _ = runtime.retireAll()
    }

    @Test("A far jump moves the window and slides as it is asked for, onto its page from its neighbour")
    func aFarJumpSlidesAtOnceFromTheNeighbour() async throws {
        let reporter = RecordingReporter()
        let runtime = hosted(reporter)
        let pages = descriptors(50)
        let ids = pages.map(\.id)
        runtime.setPages(pages, seq: StructureSeq(1), answering: nil)
        installBlank(ids[0], on: runtime)
        try await waitUntil { runtime.canvases[ids[0]]?.surface.hasDrawn == true }

        runtime.scroll(to: ids[40])
        #expect(reporter.turning.last == ids[40], "the jump names where it goes as it is asked for")
        #expect(reporter.windows.last.map { Set($0).isSuperset(of: ids[38...44]) } == true, "the window is the target's at once")
        let entry = runtime.currentLayout.offset(at: 39).x
        #expect(runtime.scrollView.contentOffset.x >= entry - SlotLayout.settleTolerance, "it slides at once, from the target's neighbour")
        var offsets: [CGFloat] = []
        try await waitUntil {
            offsets.append(runtime.scrollView.contentOffset.x)
            return runtime.currentPageID == ids[40]
        }
        #expect(offsets.allSatisfy { $0 >= entry - SlotLayout.settleTolerance }, "the slide passes only the target's neighbour")
        #expect(reporter.becameCurrent.last == ids[40])
        #expect(runtime.canvases[ids[0]] == nil, "once landed, the page it left is let go")
        _ = runtime.retireAll()
    }

    @Test("A jump to a page not yet read slides at once, and the page comes on as its placeholder")
    func aJumpDoesNotWaitForItsPage() async throws {
        let reporter = RecordingReporter()
        let (runtime, ids) = (hosted(reporter), descriptors(30))
        runtime.setPages(ids, seq: StructureSeq(1), answering: nil)
        installBlank(ids[0].id, on: runtime)
        runtime.scroll(to: ids[20].id)
        #expect(runtime.scrollView.contentOffset.x > 0, "nothing waits")
        try await waitUntil { runtime.currentPageID == ids[20].id }
        #expect(runtime.placeholders[ids[20].id] != nil, "it comes on as it is")
        _ = runtime.retireAll()
    }

    @Test("A jump to a page the notebook holds waits for its canvas's first frame, and no longer")
    func aJumpWaitsOnlyForAFirstFrame() async throws {
        let reporter = RecordingReporter()
        let (runtime, ids) = (hosted(reporter), descriptors(30))
        runtime.setPages(ids, seq: StructureSeq(1), answering: nil)
        installBlank(ids[0].id, on: runtime)
        installBlank(ids[20].id, on: runtime)
        runtime.scroll(to: ids[20].id)
        let canvas = try #require(runtime.canvases[ids[20].id], "built as the window moved")
        #expect(!canvas.surface.hasDrawn)
        #expect(runtime.scrollView.contentOffset.x == 0, "the slide waits for the canvas's first frame")
        try await waitUntil { runtime.currentPageID == ids[20].id }
        #expect(canvas.surface.hasDrawn)
        _ = runtime.retireAll()
    }

    @Test("The first window is the one around the page the notebook opens on, and none is around the first page")
    func theFirstWindowIsTheOpeningPages() {
        let reporter = RecordingReporter()
        let runtime = PagedCanvasController(reporter: reporter, environment: testEnvironment)
        let pages = descriptors(20)
        runtime.setPages(pages, seq: StructureSeq(1), answering: nil)
        #expect(reporter.windows.isEmpty, "no window before there is a page to centre it on")
        runtime.scroll(to: pages[12].id)
        #expect(reporter.windows.map(Set.init) == [Set(pages[10...14].map(\.id))])
        host(runtime)
        #expect(reporter.windows.allSatisfy { !$0.contains(pages[0].id) })
        #expect(runtime.currentPageID == pages[12].id)
        _ = runtime.retireAll()
    }
}

/// The notebook's own store with every save recorded and, on request,
/// held until released.
final class WatchedStore: PackageStoring, @unchecked Sendable {
    let base: NotebookStore
    private let lock = NSLock()
    private var batches: [SaveBatch] = []
    private var holding = false

    init(_ base: NotebookStore) { self.base = base }

    /// The pages of every save, in order.
    var saved: [(pages: [PageID], indexChanged: Bool)] {
        lock.withLock { batches.map { ($0.pages.map(\.pageID), $0.indexChanged) } }
    }

    func hold() async { lock.withLock { holding = true } }
    func release() async { lock.withLock { holding = false; holdingReads = false } }
    /// Every save from now fails, as a full disk would: the pages stay dirty.
    func refuseSaves() async { lock.withLock { refusing = true } }
    func acceptSaves() async { lock.withLock { refusing = false } }
    private var refusing = false

    /// The pages read, in the order their reads reached the store.
    var read: [PageID] { lock.withLock { reads } }
    private var reads: [PageID] = []
    private var holdingReads = false
    func holdReads() async { lock.withLock { holdingReads = true } }
    func releaseReads() async { lock.withLock { holdingReads = false } }

    func load() async throws(FormatFault) -> LoadedNotebook { try await base.load() }
    func spud(named name: String) async throws(DocumentCopyFault) -> Data? { try await base.spud(named: name) }
    func loadPage(_ page: PageID) async throws(FormatFault) -> PageBytes {
        lock.withLock { reads.append(page) }
        while lock.withLock({ holdingReads }) { try? await Task.sleep(for: .milliseconds(5)) }
        return try await base.loadPage(page)
    }
    func save(_ batch: SaveBatch) async throws(FormatFault) -> SaveReport {
        lock.withLock { batches.append(batch) }
        while lock.withLock({ holding }) { try? await Task.sleep(for: .milliseconds(5)) }
        if lock.withLock({ refusing }) { throw .noPackage }
        return try await base.save(batch)
    }
    func loadAside(of page: PageID) async throws(FormatFault) -> Data? { try await base.loadAside(of: page) }
    func writeAsset(_ data: Data, _ ref: AssetRef) async throws(FormatFault) { try await base.writeAsset(data, ref) }
    func readAsset(_ ref: AssetRef) async throws(FormatFault) -> Data { try await base.readAsset(ref) }
    func readView() async -> ViewState? { await base.readView() }
    func writeView(_ view: ViewState) async throws(FormatFault) { try await base.writeView(view) }
    func readReading() async -> Bool { await base.readReading() }
    func writeReading(_ isReading: Bool) async throws(FormatFault) { try await base.writeReading(isReading) }
}
