import Foundation
import Testing
import UIKit
@testable import TNEditor
@testable import TNFormat
@testable import TNModel
@testable import TNNotebook

/// What the runtime was told, in order. Identities and sequences only:
/// what a test can assert about is the seam's vocabulary, not pixels.
enum SurfaceCall: Sendable, Equatable {
    case setPages([PageID], seq: StructureSeq, answering: ReportSeq?)
    case installContent(PageID, editable: Bool)
    case restoreInk(PageID, seq: InkSeq)
    case scroll(PageID)
    case retireAll
    case unload(PageID)
    case updateComposite(PageID)
    case beginTextEditing(PageID, LayerID)
    case endTextEditing(PageID, LayerID)
    case undoTyping
    case redoTyping
    case endToolUses
    case commitTextEditing
}

/// A surface that records instead of drawing. It stands where
/// `PagedCanvasController` stands, which is what lets the binding be
/// tested in a bundle with no host app and no Pencil.
@MainActor
final class RecordingSurface: CanvasRuntime {
    func installMovingLayers(_ moving: [MovingLayers], on page: PageID, answering request: UUID) {}
    private(set) var calls: [SurfaceCall] = []
    private(set) var environments: [CanvasEnvironment] = []
    private(set) var layersSeen: [PageID: [Layer]] = [:]
    private(set) var starts: [TextEditStart] = []
    /// Pages whose retire this surface defers, as a stroke in flight does.
    var deferring: Set<PageID> = []
    /// What the runtime answers when the binding asks, as a Pencil held
    /// down would make it answer.
    var isStrokeInFlight = false
    private(set) var temporaryTool: CanvasTool?
    var usedTemporaryTool = false

    func setTemporaryTool(_ tool: CanvasTool?) -> Bool {
        temporaryTool = tool
        let used = usedTemporaryTool
        if tool == nil { usedTemporaryTool = false }
        return used
    }

    private(set) var rings: [WheelRing] = []
    private(set) var letGoes = 0
    /// What was put beside each page, nil while it was not known.
    private(set) var asides: [(page: PageID, ink: Ink?)] = []
    func installAside(_ ink: Ink?, beside page: PageID) { asides.append((page, ink)) }
    private(set) var wheelsClosed = 0
    /// What the canvas says as the squeeze lets go.
    var onLetGo: () -> Void = {}
    func openWheel(_ ring: WheelRing) { rings.append(ring) }
    func letGoOfWheel() {
        letGoes += 1
        onLetGo()
    }
    func closeWheel() { wheelsClosed += 1 }
    func leanForScreenshot(to point: CGPoint) {}
    func turnRulerForScreenshot(to degrees: Int) {}
    func poseSideTab(_ tab: SideTabID) {}
    func poseTag() {}
    func poseTask(datesIt: Bool) {}
    private(set) var pageTags: [[PageID: [NoteTag]]] = []
    func setPageTags(_ tags: [PageID: [NoteTag]]) { pageTags.append(tags) }

    /// What the pages look like, for the eyedropper.
    var picture: CanvasPicture?
    func pictureShown() -> CanvasPicture? { picture }

    /// Where a commit reports the open box, as the runtime reports to its
    /// forwarder. Nil, and a commit is only recorded.
    weak var reporter: (any CanvasReporting)?
    /// The box that is up, with whatever has been typed into it.
    private(set) var openBox: (page: PageID, layer: LayerID, text: TextLayer)?

    func setPages(_ pages: [PageDescriptor], seq: StructureSeq, answering: ReportSeq?) {
        calls.append(.setPages(pages.map(\.id), seq: seq, answering: answering))
    }

    func installContent(_ snapshot: PageSnapshot) {
        calls.append(.installContent(snapshot.id, editable: snapshot.isEditable))
    }

    func restoreInk(on page: PageID, _ ink: Ink, seq: InkSeq, crossing: PlyCrossing?) {
        if let crossing { crossings.append(crossing) }
        calls.append(.restoreInk(page, seq: seq))
    }

    func scroll(to page: PageID) { calls.append(.scroll(page)) }

    private(set) var tapesAsked: [Bool] = []
    func liftTapes(_ isLifted: Bool, on page: PageID) { tapesAsked.append(isLifted) }

    func unload(_ page: PageID) { calls.append(.unload(page)) }

    func willRotate(_ page: PageID, by turn: PageRotation) { rotations.append(turn) }
    private(set) var rotations: [PageRotation] = []

    private(set) var links: [PageID: PageLinks] = [:]
    func setLinks(_ links: PageLinks, on page: PageID) { self.links[page] = links }

    private(set) var crossings: [PlyCrossing] = []

    func updateComposite(on page: PageID, _ composite: Composite, layers: [Layer], beside: Beside) {
        calls.append(.updateComposite(page))
        layersSeen[page] = layers
    }

    func beginTextEditing(on page: PageID, _ start: TextEditStart) {
        calls.append(.beginTextEditing(page, start.layer))
        starts.append(start)
        openBox = (page, start.layer, start.text)
    }

    /// Typing into the open box, as the person does.
    func type(_ string: String) {
        guard let box = openBox else {
            Issue.record("there is no box open to type into")
            return
        }
        // Wide enough for the words, as the box grows to them.
        let rect = TextLayer.newBox.moved(to: PagePoint(x: box.text.rect.x, y: box.text.rect.y))
        openBox?.text = box.text.with(rect: rect, runs: box.text.runs + [TextRun(string: string, style: .body)])
    }

    func endTextEditing(on page: PageID, layer: LayerID) { calls.append(.endTextEditing(page, layer)) }

    func apply(_ environment: CanvasEnvironment) { environments.append(environment) }

    func undoTyping() { calls.append(.undoTyping) }
    func redoTyping() { calls.append(.redoTyping) }

    func retireAll() -> [PageID] {
        calls.append(.retireAll)
        return Array(deferring)
    }

    func setUndoAvailability(canUndo: Bool, canRedo: Bool) {}

    private(set) var chromeInsets: [UIEdgeInsets] = []
    func setChromeInsets(_ insets: UIEdgeInsets, toolbar: UIEdgeInsets) { chromeInsets.append(insets) }
    private(set) var zoomWindowPlaces: [CGRect?] = []
    func setZoomWindowPlace(_ place: CGRect?) { zoomWindowPlaces.append(place) }
    func setCardCover(_ cover: UIEdgeInsets) {}
    func holdPull(_ points: CGFloat) {}
    func zoomForScreenshot(_ ratio: Double) {}

    func endToolUses() { calls.append(.endToolUses) }

    /// What the canvas answers about the part of a page on the screen.
    var shownPart: PageRect?
    func shownPart(of page: PageID) -> PageRect? { shownPart }
    var inserted: [LayerID] { selected.flatMap(\.layerIDs) }
    private(set) var selected: [CanvasSelection] = []
    func selectInserted(_ selection: CanvasSelection, on page: PageID) { selected.append(selection) }
    private(set) var fits = 0
    func zoomToFit() { fits += 1 }

    /// The open box reports its draft and closes, as a tap away closes it.
    func commitTextEditing() {
        calls.append(.commitTextEditing)
        guard let box = openBox else { return }
        openBox = nil
        reporter?.textEditingEnded(on: box.page, layer: box.layer, box.text)
    }

    // MARK: What a test asks

    var pagesSet: [[PageID]] {
        calls.compactMap { if case .setPages(let ids, _, _) = $0 { ids } else { nil } }
    }

    var installed: [PageID] {
        calls.compactMap { if case .installContent(let page, _) = $0 { page } else { nil } }
    }

    func answered(_ seq: ReportSeq) -> [PageID]? {
        for call in calls.reversed() {
            if case .setPages(let ids, _, let answering) = call, answering == seq { return ids }
        }
        return nil
    }
}

@Suite("EditorBinding: reports up, pushes down")
@MainActor
struct EditorBindingTests {
    /// A notebook with `pages` pages, saved and reopened, so every page is
    /// unloaded and a window has real work to do. `leftOn` is the index of the
    /// page it was last looking at, which `close()` writes to `view.json`.
    private func reopened(_ name: String, pages: Int, leftOn: Int? = nil) async throws -> (Scratch, Notebook) {
        let scratch = try Scratch(name)
        let notebook = try await Notebook.create(at: scratch.notebookURL, schedule: fast)
        for _ in 1..<pages { notebook.appendPage() }
        if let leftOn { notebook.pageBecameCurrent(notebook.pageIDs[leftOn]) }
        await notebook.flush()
        _ = await notebook.close()
        let store = NotebookStore.at(scratch.notebookURL)
        return (scratch, try await Notebook.open(store: store, schedule: fast))
    }

    @Test("A claimed or cancelled squeeze cannot run the regular binding on release")
    func squeezeReleaseKeepsTheLasso() async throws {
        let scratch = try Scratch("editor-squeeze-release")
        let notebook = try await Notebook.create(at: scratch.notebookURL, schedule: fast)
        let surface = RecordingSurface()
        let editor = EditorViewModel(binding: EditorBinding(notebook: notebook, surface: surface),
                                     palette: ToolPalette(store: MemoryPaletteStore()), theme: .macaron)

        func release() {
            editor.pencilSqueezeEnded(writing: .lasso, effect: .toolSettings, system: .ignore, at: nil, setup: .test)
        }

        release()
        #expect(editor.panelRequest == nil, "an unmatched release cannot switch the pen's tool")
        func begin(_ tool: SqueezeTool) {
            editor.pencilSqueezeBegan(writing: tool, effect: .toolSettings, system: .ignore, at: nil, setup: .test)
        }
        begin(.boxLasso)
        begin(.lasso)
        #expect(surface.temporaryTool == .lasso(.rectangle), "a repeated begin keeps the original shape")
        surface.usedTemporaryTool = true
        release()
        release()
        #expect(surface.temporaryTool == nil)
        #expect(editor.panelRequest == nil, "neither release can open a panel over the selection")

        begin(.lasso)
        editor.pencilSqueezeCancelled()
        release()
        #expect(surface.temporaryTool == nil && editor.panelRequest == nil)

        begin(.lasso)
        release()
        release()
        #expect(editor.panelRequest?.panel == .toolSettings)
        #expect(editor.panelRequest?.serial == 1, "an unclaimed squeeze still runs its normal action once")
        _ = await notebook.close()
        withExtendedLifetime(scratch) {}
    }

    @Test("Opening pushes the page order down before anything is asked for")
    func openingPushesSetPages() async throws {
        let scratch = try Scratch("editor-open")
        let notebook = try await Notebook.create(at: scratch.notebookURL, schedule: fast)
        let surface = RecordingSurface()
        let binding = EditorBinding(notebook: notebook, surface: surface)

        #expect(surface.pagesSet.contains(notebook.pageIDs))
        #expect(surface.installed.isEmpty, "no page is loaded until a window asks for one")
        _ = binding
        _ = await notebook.close()
    }

    @Test("A notebook left on page three opens there: the saved page is pushed after the order")
    func openingScrollsToTheSavedPage() async throws {
        let (scratch, notebook) = try await reopened("editor-reopen-current", pages: 3, leftOn: 2)
        let third = notebook.pageIDs[2]
        #expect(notebook.currentPageID == third, "view.json is read into the notebook")

        let surface = RecordingSurface()
        let binding = EditorBinding(notebook: notebook, surface: surface)

        let order = try #require(surface.calls.firstIndex { if case .setPages = $0 { true } else { false } })
        let scroll = try #require(surface.calls.firstIndex(of: .scroll(third)))
        #expect(scroll > order, "the runtime must know the page list before it can be sent to one of them")

        _ = binding
        _ = scratch
        _ = await notebook.close()
    }

    @Test("A window report leads to content for those pages once they load")
    func windowChangedInstallsContent() async throws {
        let (scratch, notebook) = try await reopened("editor-window", pages: 3)
        let surface = RecordingSurface()
        let binding = EditorBinding(notebook: notebook, surface: surface)
        let pages = notebook.pageIDs

        #expect(surface.installed.isEmpty)
        binding.windowChanged(to: pages)
        try await waitUntil { Set(surface.installed) == Set(pages) }
        #expect(surface.calls.allSatisfy {
            if case .installContent(_, let editable) = $0 { editable } else { true }
        })
        _ = await notebook.close()
        _ = scratch
    }

    @Test("Pruning a page tells the runtime to forget its content, and the page comes back by a new install")
    func pruneTellsTheRuntimeWhatItDropped() async throws {
        let (scratch, notebook) = try await reopened("editor-prune", pages: 3)
        // No memory left for a page shown before, so the page that leaves goes.
        notebook.headroom = { 0 }
        let surface = RecordingSurface()
        let binding = EditorBinding(notebook: notebook, surface: surface)
        let (first, second) = (notebook.pageIDs[0], notebook.pageIDs[1])
        binding.windowChanged(to: [first])
        try await waitUntil { surface.installed.contains(first) }
        binding.retired(first, finalInk: nil)

        binding.windowChanged(to: [second])
        #expect(surface.calls.contains(.unload(first)))
        if case .unloaded = notebook.state(of: first) {} else { Issue.record("page is \(String(describing: notebook.state(of: first)))") }

        binding.windowChanged(to: [first])
        try await waitUntil { surface.installed.count { $0 == first } == 2 }
        _ = await notebook.close()
        _ = scratch
    }

    @Test("Undo after an ink report restores that page's ink and scrolls to it")
    func undoRestoresInkAndScrolls() async throws {
        let scratch = try Scratch("editor-undo")
        let notebook = try await Notebook.create(at: scratch.notebookURL, schedule: fast)
        let surface = RecordingSurface()
        let binding = EditorBinding(notebook: notebook, surface: surface)
        let page = notebook.pageIDs[0]

        binding.windowChanged(to: [page])
        try await waitUntil { surface.installed.contains(page) }
        binding.inkChanged(on: page, TestInk.drawing(strokes: 3))
        #expect(notebook.canUndo)

        // The binding scrolled to this page when it opened, so only what the
        // undo itself pushed counts.
        let before = surface.calls.count
        binding.undoRequested()
        let pushed = Array(surface.calls[before...])
        guard pushed.count >= 2, case .restoreInk(let restored, _) = pushed[pushed.count - 2] else {
            Issue.record("the undo pushed \(pushed), not a restore then a scroll")
            return
        }
        #expect(restored == page)
        #expect(pushed.last == .scroll(page))
        #expect(notebook.state(of: page)?.content?.ink.strokes.isEmpty == true)
        _ = await notebook.close()
    }

    @Test("A recent is a report that moved custody: new ink, and never ink already held")
    func aRecentIsAReportThatMovedCustody() async throws {
        let scratch = try Scratch("editor-ink-reported")
        let notebook = try await Notebook.create(at: scratch.notebookURL, schedule: fast)
        let surface = RecordingSurface()
        let binding = EditorBinding(notebook: notebook, surface: surface)
        let page = notebook.pageIDs[0]
        var reported = 0
        binding.onInkReported = { _, _ in reported += 1 }
        binding.windowChanged(to: [page])
        try await waitUntil { surface.installed.contains(page) }
        let (one, two) = (TestInk.drawing(strokes: 1), TestInk.drawing(strokes: 2))

        binding.inkChanged(on: page, one)
        binding.inkChanged(on: page, two)
        #expect(reported == 2, "a stroke drawn is reported")
        binding.inkChanged(on: page, two)
        #expect(reported == 2, "ink already held is not")

        binding.undoRequested()
        #expect(surface.calls.contains { if case .restoreInk = $0 { true } else { false } })
        binding.inkChanged(on: page, one)
        #expect(reported == 2, "the restored ink, restated, is not")
        binding.inkChanged(on: page, two)
        #expect(reported == 3, "a stroke drawn over the restore is")
        _ = await notebook.close()
        withExtendedLifetime(scratch) {}
    }

    @Test("An ink report reaches the notebook with the pen gestures the closure answers")
    func inkReportsCarryThePenGestures() async throws {
        let scratch = try Scratch("editor-gesture")
        let notebook = try await Notebook.create(at: scratch.notebookURL, schedule: fast)
        notebook.appendPage()
        let surface = RecordingSurface()
        let binding = EditorBinding(notebook: notebook, surface: surface)
        let (unbound, bound) = (notebook.pageIDs[0], notebook.pageIDs[1])
        binding.windowChanged(to: [unbound, bound])
        try await waitUntil { surface.installed.contains(unbound) && surface.installed.contains(bound) }

        // Three lines down the page and a scratch-out across the top two.
        let lines = (0..<3).map {
            TestInk.line(from: CGPoint(x: 30, y: CGFloat($0) * 50), to: CGPoint(x: 90, y: CGFloat($0) * 50))
        }
        let scribbled = Ink(strokes: lines + [TestInk.zigzag(over: CGRect(x: 20, y: -10, width: 80, height: 70), turns: 4)])

        // The default answer is no gesture at all, so the scratch-out is ink.
        binding.inkChanged(on: unbound, Ink(strokes: lines))
        binding.inkChanged(on: unbound, scribbled)
        #expect(notebook.state(of: unbound)?.content?.ink.strokes.count == 4)
        #expect(!surface.calls.contains { if case .restoreInk(let p, _) = $0 { p == unbound } else { false } })

        binding.gesturesForStroke = { .builtIn }
        binding.inkChanged(on: bound, Ink(strokes: lines))
        binding.inkChanged(on: bound, scribbled)
        #expect(notebook.state(of: bound)?.content?.ink.strokes.count == 1, "the two crossed lines and the scribble are gone")
        #expect(surface.calls.contains { if case .restoreInk(let p, _) = $0 { p == bound } else { false } })
        _ = await notebook.close()
        withExtendedLifetime(scratch) {}
    }

    @Test("Undo and redo are ignored while the runtime has a stroke in flight, and the stack is untouched")
    func undoIsIgnoredWhileAStrokeIsInFlight() async throws {
        let scratch = try Scratch("editor-undo-under-stroke")
        let notebook = try await Notebook.create(at: scratch.notebookURL, schedule: fast)
        let surface = RecordingSurface()
        let binding = EditorBinding(notebook: notebook, surface: surface)
        let page = notebook.pageIDs[0]
        binding.windowChanged(to: [page])
        try await waitUntil { surface.installed.contains(page) }
        binding.inkChanged(on: page, TestInk.drawing(strokes: 3))
        surface.isStrokeInFlight = true
        let told = surface.calls.count

        binding.undoRequested()
        binding.redoRequested()
        #expect(surface.calls.count == told, "nothing was pushed and nothing scrolled")
        #expect(notebook.canUndo && !notebook.canRedo, "the stack did not move")
        #expect(notebook.state(of: page)?.content?.ink.strokes.count == 3)

        surface.isStrokeInFlight = false
        binding.undoRequested()
        #expect(surface.calls.contains { if case .restoreInk(let p, _) = $0 { p == page } else { false } })
        #expect(surface.calls.last == .scroll(page))
        _ = await notebook.close()
        withExtendedLifetime(scratch) {}
    }

    @Test("A commit that lands under the next stroke is kept as ink, and no restore is pushed")
    func aReportUnderAStrokeRunsNoGesture() async throws {
        let scratch = try Scratch("editor-gesture-under-stroke")
        let notebook = try await Notebook.create(at: scratch.notebookURL, schedule: fast)
        notebook.appendPage()
        let surface = RecordingSurface()
        let binding = EditorBinding(notebook: notebook, surface: surface)
        let (underAStroke, atRest) = (notebook.pageIDs[0], notebook.pageIDs[1])
        binding.windowChanged(to: [underAStroke, atRest])
        try await waitUntil { surface.installed.contains(underAStroke) && surface.installed.contains(atRest) }
        let lines = (0..<3).map {
            TestInk.line(from: CGPoint(x: 30, y: CGFloat($0) * 50), to: CGPoint(x: 90, y: CGFloat($0) * 50))
        }
        let scribbled = Ink(strokes: lines + [TestInk.zigzag(over: CGRect(x: 20, y: -10, width: 80, height: 70), turns: 4)])
        binding.gesturesForStroke = { .builtIn }

        surface.isStrokeInFlight = true
        binding.inkChanged(on: underAStroke, Ink(strokes: lines))
        binding.inkChanged(on: underAStroke, scribbled)
        #expect(!surface.calls.contains { if case .restoreInk = $0 { true } else { false } })
        #expect(notebook.state(of: underAStroke)?.content?.ink == scribbled, "every stroke the report carried")

        surface.isStrokeInFlight = false
        binding.inkChanged(on: atRest, Ink(strokes: lines))
        binding.inkChanged(on: atRest, scribbled)
        #expect(surface.calls.contains { if case .restoreInk(let p, _) = $0 { p == atRest } else { false } }, "the gesture still runs at rest")
        _ = await notebook.close()
        withExtendedLifetime(scratch) {}
    }

    @Test("An undo whose entry is a layer change scrolls to that page, with no ink to restore")
    func undoOfALayerChangeScrolls() async throws {
        let scratch = try Scratch("editor-undo-layer")
        let notebook = try await Notebook.create(at: scratch.notebookURL, schedule: fast)
        let surface = RecordingSurface()
        let binding = EditorBinding(notebook: notebook, surface: surface)
        let page = notebook.pageIDs[0]

        binding.windowChanged(to: [page])
        try await waitUntil { surface.installed.contains(page) }
        try notebook.insertLayer(textLayer("hi"), on: page)
        binding.drain()
        try await waitUntil { surface.layersSeen[page]?.count == 1 }
        #expect(notebook.canUndo)

        binding.undoRequested()
        #expect(surface.calls.last == .scroll(page), "the scroll answers the undo, after the drain")
        #expect(!surface.calls.contains { if case .restoreInk = $0 { true } else { false } })
        #expect(notebook.state(of: page)?.content?.layers.isEmpty == true)
        _ = await notebook.close()
    }

    @Test("A delete request answers with the composite that omits the layer, and the delete is undoable")
    func deleteRequestOmitsTheLayer() async throws {
        let scratch = try Scratch("editor-delete-layer")
        let notebook = try await Notebook.create(at: scratch.notebookURL, schedule: fast)
        let surface = RecordingSurface()
        let binding = EditorBinding(notebook: notebook, surface: surface)
        let page = notebook.pageIDs[0]

        binding.windowChanged(to: [page])
        try await waitUntil { surface.installed.contains(page) }
        let layer = Fixture.imageLayer()
        try await notebook.addLayer(layer, assetData: Fixture.archive(3, count: 128), on: page)
        binding.drain()
        try await waitUntil { surface.layersSeen[page]?.map(\.id) == [layer.id] }

        binding.layerDeleteRequested(on: page, layer: layer.id)
        try await waitUntil { surface.layersSeen[page]?.isEmpty == true }
        #expect(notebook.state(of: page)?.content?.layers.isEmpty == true)
        #expect(notebook.canUndo, "a delete is one entry on the stack")

        #expect(notebook.undo() == page)
        #expect(notebook.state(of: page)?.content?.layers.map(\.id) == [layer.id])
        _ = await notebook.close()
        _ = scratch
    }

    @Test("A lock request answers with a composite whose layer carries the flag; a delete under it is refused; undo unlocks")
    func lockRequestLocksTheLayer() async throws {
        let scratch = try Scratch("editor-lock-layer")
        let notebook = try await Notebook.create(at: scratch.notebookURL, schedule: fast)
        let surface = RecordingSurface()
        let binding = EditorBinding(notebook: notebook, surface: surface)
        let page = notebook.pageIDs[0]

        binding.windowChanged(to: [page])
        try await waitUntil { surface.installed.contains(page) }
        let layer = Fixture.imageLayer()
        try await notebook.addLayer(layer, assetData: Fixture.archive(4, count: 128), on: page)
        binding.drain()
        try await waitUntil { surface.layersSeen[page]?.map(\.id) == [layer.id] }
        let composites = surface.calls.count { if case .updateComposite = $0 { true } else { false } }

        binding.layerLockRequested(on: page, layer: layer.id, locked: true)
        try await waitUntil { surface.layersSeen[page]?.first?.locked == true }
        #expect(surface.calls.count { if case .updateComposite = $0 { true } else { false } } == composites + 1)
        #expect(notebook.canUndo, "a lock is one entry on the stack")

        binding.layerDeleteRequested(on: page, layer: layer.id)
        binding.drain()
        #expect(notebook.state(of: page)?.content?.layers.map(\.id) == [layer.id], "a locked layer is not deleted")
        #expect(binding.layerTransformed(on: page, layer: layer.id, to: .translation(x: 3, y: 3)) == .refused(reason: "layer \(layer.id) is locked"))

        #expect(notebook.undo() == page)
        try await waitUntil { surface.layersSeen[page]?.first?.locked == false }
        #expect(notebook.state(of: page)?.content?.layers == [layer])
        _ = await notebook.close()
        _ = scratch
    }

    @Test("A text box's new origin reaches the notebook at the size it had, the composite carries it, Undo puts it back, and a locked box is refused")
    func rectChangeReachesTheNotebook() async throws {
        let scratch = try Scratch("editor-move-rect")
        let notebook = try await Notebook.create(at: scratch.notebookURL, schedule: fast)
        let surface = RecordingSurface()
        let binding = EditorBinding(notebook: notebook, surface: surface)
        let page = notebook.pageIDs[0]

        binding.windowChanged(to: [page])
        try await waitUntil { surface.installed.contains(page) }
        let box = textLayer("hi", rect: PageRect(x: 10, y: 10, width: 200, height: 60))
        try notebook.insertLayer(box, on: page)
        binding.drain()
        try await waitUntil { surface.layersSeen[page]?.map(\.id) == [box.id] }

        #expect(binding.layerMoved(on: page, layer: box.id, to: PagePoint(x: 300, y: 500)) == .accepted)
        try await waitUntil { surface.layersSeen[page]?.first?.rect == PageRect(x: 300, y: 500, width: 200, height: 60) }

        binding.undoRequested()
        try await waitUntil { surface.layersSeen[page]?.first?.rect == PageRect(x: 10, y: 10, width: 200, height: 60) }

        #expect(notebook.setLayerLock(box.id, on: page, locked: true) == .accepted)
        #expect(binding.layerMoved(on: page, layer: box.id, to: PagePoint(x: 0, y: 0)) == .refused(reason: "layer \(box.id) is locked"))
        #expect(notebook.state(of: page)?.content?.layers.first?.rect == PageRect(x: 10, y: 10, width: 200, height: 60))
        _ = await notebook.close()
        _ = scratch
    }

    @Test("A move pushes one page order and is undone by one undo; a self-drop, a next-neighbour drop, and the last page onto the end push nothing")
    func movePageGuards() async throws {
        let (scratch, notebook) = try await reopened("editor-move", pages: 3)
        let surface = RecordingSurface()
        let editor = EditorViewModel(binding: EditorBinding(notebook: notebook, surface: surface), palette: ToolPalette(store: MemoryPaletteStore()), theme: .macaron)
        let (a, b, c) = (notebook.pageIDs[0], notebook.pageIDs[1], notebook.pageIDs[2])
        let pushed = surface.pagesSet.count

        editor.movePage(a, before: a)
        editor.movePage(a, before: b)
        editor.movePage(c, before: nil)
        #expect(surface.pagesSet.count == pushed)
        #expect(notebook.pageIDs == [a, b, c])
        #expect(!notebook.isDirty, "an unchanged order is not a save")

        editor.movePage(c, before: a)
        #expect(surface.pagesSet.count == pushed + 1)
        #expect(surface.pagesSet.last == [c, a, b])

        // One undo each, a page gone in between or not.
        editor.movePage(c, by: .later)
        #expect(notebook.pageIDs == [a, c, b])
        #expect(!editor.canMovePage(a, by: .earlier) && !editor.canMovePage(b, by: .later))
        editor.movePage(c, by: .later)
        #expect(notebook.pageIDs == [a, b, c])
        editor.movePage(a, by: .earlier)
        #expect(notebook.undo() == c && notebook.pageIDs == [a, c, b])
        #expect(notebook.undo() == c && notebook.pageIDs == [c, a, b])
        #expect(notebook.undo() == c && notebook.pageIDs == [a, b, c])
        #expect(notebook.undo() == nil)
        #expect(notebook.redo() == c && notebook.pageIDs == [c, a, b])
        notebook.deletePage(a)
        #expect(notebook.undo() == c && notebook.pageIDs == [b, c])
        _ = await notebook.close()
        withExtendedLifetime(scratch) {}
    }

    @Test("Several pages move, and go to the trash, as one step each, and all of them can't go")
    func severalPages() async throws {
        let (scratch, notebook) = try await reopened("editor-several", pages: 5)
        let surface = RecordingSurface()
        let editor = EditorViewModel(binding: EditorBinding(notebook: notebook, surface: surface), palette: ToolPalette(store: MemoryPaletteStore()), theme: .macaron)
        let was = notebook.pageIDs, (a, b, c, d, e) = (was[0], was[1], was[2], was[3], was[4])
        editor.movePages([d, a], before: c)
        #expect(notebook.pageIDs == [b, a, d, c, e], "in the order they stood in")
        editor.movePages([a, d], before: d)
        #expect(notebook.pageIDs == [b, a, d, c, e], "before one of themselves is nowhere")
        editor.undo()
        #expect(notebook.pageIDs == was)
        editor.movePages([a, b], before: nil)
        #expect(notebook.pageIDs == [c, d, e, a, b])
        editor.undo()
        #expect(notebook.pageIDs == was)

        let pushed = surface.pagesSet.count
        editor.movePagesToTrash([a, c, d])
        #expect(surface.pagesSet.count == pushed + 1, "told once: of one gone and then the next, the canvas asks for pages that are about to go")
        #expect(notebook.pageIDs == [b, e] && editor.trashedPages.count == 3 && notebook.currentPageID == b)
        editor.undo()
        #expect(notebook.pageIDs == was && editor.trashedPages.isEmpty)
        #expect(surface.pagesSet.count == pushed + 2 && surface.pagesSet.last == was)
        editor.redo()
        #expect(notebook.pageIDs == [b, e])
        editor.undo()
        editor.movePagesToTrash(Set(was))
        #expect(notebook.pageIDs == was && editor.lastContentError != nil)
        editor.draftExport(of: [b, d], named: "Tides")
        #expect(editor.exportDraft?.numbers == [2, 4] && editor.exportDraft?.scope == .somePages)
        _ = await notebook.close()
        _ = scratch
    }

    @Test("Adding after a page pushes the order then scrolls to the new page; trashing the only page pushes nothing")
    func addAfterAndTrashLast() async throws {
        let scratch = try Scratch("editor-add-delete")
        let notebook = try await Notebook.create(at: scratch.notebookURL, schedule: fast)
        let surface = RecordingSurface()
        let editor = EditorViewModel(binding: EditorBinding(notebook: notebook, surface: surface), palette: ToolPalette(store: MemoryPaletteStore()), theme: .macaron)
        let first = notebook.pageIDs[0]
        let pushed = surface.pagesSet.count

        editor.movePageToTrash(first)
        #expect(surface.pagesSet.count == pushed)
        #expect(editor.navigatorPages.map(\.isDeletable) == [false])

        editor.addPage(after: first)
        let created = try #require(notebook.pageIDs.last)
        #expect(surface.pagesSet.last == [first, created])
        #expect(surface.calls.last == .scroll(created), "the scroll follows the push")
        #expect(editor.navigatorPages.map(\.isDeletable) == [true, true])
        #expect(editor.navigatorPages.map(\.version) == [0, 1])
        _ = await notebook.close()
    }

    @Test("A navigator cell's loading flag follows the page's state across a window change")
    func navigatorPagesFollowLoading() async throws {
        let (scratch, notebook) = try await reopened("editor-navigator", pages: 2)
        let surface = RecordingSurface()
        let binding = EditorBinding(notebook: notebook, surface: surface)
        let editor = EditorViewModel(binding: binding, palette: ToolPalette(store: MemoryPaletteStore()), theme: .macaron)
        let (a, b) = (notebook.pageIDs[0], notebook.pageIDs[1])
        #expect(editor.navigatorPages.map(\.isLoading) == [false, false])
        #expect(editor.navigatorPages.map(\.isCurrent) == [true, false])

        editor.scroll(to: b)
        #expect(surface.calls.last == .scroll(b))
        binding.pageBecameCurrent(b)
        #expect(editor.navigatorPages.map(\.isCurrent) == [false, true])

        binding.windowChanged(to: [a])
        #expect(editor.navigatorPages.map(\.isLoading) == [true, false])
        try await waitUntil { surface.installed.contains(a) }
        #expect(editor.navigatorPages.map(\.isLoading) == [false, false])
        _ = await notebook.close()
        _ = scratch
    }

    @Test("A pull past either end is answered by a page order carrying that report's sequence, and the new page copies the one at that end")
    func boundariesAnswerWithSetPages() async throws {
        let scratch = try Scratch("editor-boundary")
        // A4 landscape, so the copied geometry is not the default one.
        let a4Landscape = try #require(PageSize.a4.geometry(.landscape))
        let notebook = try await Notebook.create(at: scratch.notebookURL, geometry: a4Landscape, schedule: fast)
        let first = notebook.pageIDs[0]
        try await notebook.setPaper(.drawn(.lined), on: first)
        let surface = RecordingSurface()
        let binding = EditorBinding(notebook: notebook, surface: surface)
        let before = notebook.pageIDs

        binding.boundaryReached(.end, seq: ReportSeq(7))

        let answer = try #require(surface.answered(ReportSeq(7)), "the append answered no report")
        #expect(answer.count == before.count + 1)
        #expect(Array(answer.prefix(before.count)) == before)

        // The pull still takes the template's paper and size with it.
        let pulled = try #require(answer.last)
        #expect(notebook.paper(of: pulled) == .drawn(.lined))
        #expect(notebook.index.record(of: pulled)?.geometry == a4Landscape)

        // And past the start, before the first page and like it.
        try await notebook.setPaper(.drawn(.grid), on: first)
        binding.boundaryReached(.start, seq: ReportSeq(8))
        let second = try #require(surface.answered(ReportSeq(8)), "the prepend answered no report")
        #expect(Array(second.dropFirst()) == answer)
        #expect(notebook.paper(of: second[0]) == .drawn(.grid))
        _ = await notebook.close()
    }

    @Test("A text box request is answered by the omitting composite then the begin, and a commit by the composite then the end")
    func textRequestsAreAnsweredAfterTheComposite() async throws {
        let scratch = try Scratch("editor-text")
        let notebook = try await Notebook.create(at: scratch.notebookURL, schedule: fast)
        let surface = RecordingSurface()
        let binding = EditorBinding(notebook: notebook, surface: surface)
        let page = notebook.pageIDs[0]
        binding.windowChanged(to: [page])
        try await waitUntil { surface.installed.contains(page) }

        binding.textBoxRequested(on: page, at: PagePoint(x: 30, y: 40), typing: .builtIn)
        let layer = try #require(notebook.state(of: page)?.content?.layers.first)
        guard case .text(let empty) = layer.payload else { Issue.record("not text"); return }
        #expect(empty.runs.isEmpty && empty.hugs && empty.rect.x == 30 && empty.rect.y < 40 && empty.rect.y + empty.rect.height > 40, "one empty line where the tap was")
        try await waitUntil { surface.calls.contains(.beginTextEditing(page, layer.id)) }
        #expect(Array(surface.calls.suffix(2)) == [.updateComposite(page), .beginTextEditing(page, layer.id)])
        #expect(surface.layersSeen[page]?.map(\.id) == [layer.id])
        let start = try #require(surface.starts.last)

        let typed = TextLayer(rect: start.text.rect, runs: [TextRun(string: "typed", style: .body)], alignment: .leading)
        binding.textEditingEnded(on: page, layer: layer.id, typed)
        try await waitUntil { surface.calls.contains(.endTextEditing(page, layer.id)) }
        #expect(Array(surface.calls.suffix(2)) == [.updateComposite(page), .endTextEditing(page, layer.id)])
        #expect(notebook.state(of: page)?.content?.layers.first?.payload == .text(typed))
        _ = await notebook.close()
    }

    @Test("Undo and redo during a text session go to the typing, and the notebook's stack is not touched")
    func undoDuringASessionGoesToTyping() async throws {
        let scratch = try Scratch("editor-undo-typing")
        let notebook = try await Notebook.create(at: scratch.notebookURL, schedule: fast)
        let surface = RecordingSurface()
        let binding = EditorBinding(notebook: notebook, surface: surface)
        let page = notebook.pageIDs[0]
        binding.windowChanged(to: [page])
        try await waitUntil { surface.installed.contains(page) }
        binding.inkChanged(on: page, TestInk.drawing(strokes: 3))
        #expect(notebook.canUndo && !notebook.canRedo)

        binding.textBoxRequested(on: page, at: PagePoint(x: 30, y: 40), typing: .builtIn)
        #expect(notebook.hasTextSession)
        // Every call from here on is the session's. The opening push is not:
        // a binding sends the runtime to the page the notebook was left on as
        // soon as it has the order, and that happened before any of this.
        let beforeTheUndo = surface.calls.count
        binding.undoRequested()
        binding.redoRequested()
        #expect(Array(surface.calls.suffix(2)) == [.undoTyping, .redoTyping])
        #expect(notebook.canUndo && !notebook.canRedo, "the stack did not move")
        #expect(notebook.state(of: page)?.content?.ink.strokes.count == 3)
        #expect(!surface.calls.contains { if case .restoreInk = $0 { true } else { false } })
        #expect(!surface.calls.dropFirst(beforeTheUndo).contains { if case .scroll = $0 { true } else { false } },
                "an undo that restores a loaded page in place takes the reader nowhere")
        _ = await notebook.close()
    }

    @Test("A commit ends the open box before it returns, and the end is pushed once its composite lands")
    func commitTextEditingDrains() async throws {
        let scratch = try Scratch("editor-commit-text")
        let notebook = try await Notebook.create(at: scratch.notebookURL, schedule: fast)
        let surface = RecordingSurface()
        let binding = EditorBinding(notebook: notebook, surface: surface)
        surface.reporter = binding
        let page = notebook.pageIDs[0]
        binding.windowChanged(to: [page])
        try await waitUntil { surface.installed.contains(page) }
        let told = surface.calls.count
        binding.commitTextEditing()
        #expect(Array(surface.calls.dropFirst(told)) == [.commitTextEditing], "with no box open, nothing answers")

        binding.textBoxRequested(on: page, at: PagePoint(x: 30, y: 40), typing: .builtIn)
        try await waitUntil { surface.openBox != nil }
        let layer = try #require(surface.openBox?.layer)
        surface.type("answer")

        binding.commitTextEditing()
        #expect(!notebook.hasTextSession, "the report reached the notebook before the call returned")
        let committed = notebook.state(of: page)?.content?.layers.first?.payload
        let words: String? = if case .text(let text) = committed { text.runs.map(\.string).joined() } else { nil }
        #expect(words == "answer")
        #expect(notebook.canUndo, "the session is one entry")
        try await waitUntil { surface.calls.contains(.endTextEditing(page, layer)) }
        let commit = try #require(surface.calls.lastIndex(of: .commitTextEditing))
        #expect(Array(surface.calls.dropFirst(commit).suffix(2)) == [.updateComposite(page), .endTextEditing(page, layer)])
        _ = await notebook.close()
    }
}
