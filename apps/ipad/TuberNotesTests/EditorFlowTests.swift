import Foundation
import Testing
@testable import TNCanvas
@testable import TNEditor
@testable import TNFormat
@testable import TNModel
@testable import TNNotebook
import UIKit

/// TNTests' `MemoryPaletteStore`, its load and save only: that target is
/// not linked here.
final class MemoryPaletteStore: ToolPaletteStore, @unchecked Sendable {
    private let lock = NSLock()
    private var record: ToolPaletteRecord?

    func load() -> ToolPaletteRecord? { lock.withLock { record } }
    func save(_ record: ToolPaletteRecord) { lock.withLock { self.record = record } }
}

/// W1's first flow as the app wires it. `EditorViewModel`'s own initializer
/// builds the binding, its forwarder and the runtime over a notebook on disk,
/// and the runtime is hosted in a window. Taps go in through the view model,
/// strokes through the canvas's Pencil entry points, and what is asserted is the
/// live canvas and the notebook's custody. CanvasLifecycleTests proves the
/// binding and the runtime together; this proves the view model reaches them.
@Suite("Editor flow: the view model, the runtime and the notebook as the app wires them")
@MainActor
final class EditorFlowTests: HostingSuite {
    @MainActor
    private struct Tab {
        let editor: EditorViewModel
        let notebook: Notebook
        let runtime: PagedCanvasController
        let canvas: PageCanvasController
        let window: UIWindow

        var strokesOnCanvas: Int { canvas.ink.strokes.count }
        var content: PageContent? { notebook.state(of: canvas.pageID)?.content }
        var strokesInCustody: Int? { content?.ink.strokes.count }
        /// What the system's undo gesture finds on the responder chain.
        var systemUndo: UndoManager? { canvas.scrollView.undoManager }

        /// The close the app runs, then the window lets the runtime go, so
        /// nothing outlives the binding it reports to.
        func leave() async -> CloseOutcome {
            let outcome = await editor.close()
            window.rootViewController = nil
            return outcome
        }
    }

    private let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    private var package: URL { directory.appending(path: "Space") }
    /// The notebook `create` made, for `open` to open again.
    private var store: (any PackageStoring)?
    /// Shared by every tab, as the workspace's is.
    private let palette = ToolPalette(store: MemoryPaletteStore())

    isolated deinit {
        try? FileManager.default.removeItem(at: directory)
    }

    /// A new one-page notebook, closed, so a tab opens it the way the app
    /// does: with no page loaded.
    private func create() async throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let created = try await Notebook.create(at: package, schedule: fast)
        #expect(await created.close() == .clean)
        store = created.store
    }

    /// A tab over the notebook, its canvas in a window and its page live.
    private func open() async throws -> Tab {
        let notebook = try await Notebook.open(store: try #require(store), schedule: fast)
        let editor = EditorViewModel(notebook: notebook, palette: palette, theme: .macaron, pages: .matchApp) { _ in }
        let runtime = try #require(editor.canvasHost as? PagedCanvasController)
        let window = host(runtime)
        let page = notebook.pageIDs[0]
        try await waitUntil { runtime.canvases[page] != nil }
        return Tab(editor: editor, notebook: notebook, runtime: runtime, canvas: try #require(runtime.canvases[page]), window: window)
    }

    @Test("One wheel after another: each squeeze opens one where the tip is, whether or not the last still stands")
    func squeezedAgainAndAgain() async throws {
        try await create()
        let tab = try await open()
        let editor = tab.editor
        editor.select(.ink(.fountain))
        let setup = WheelSetup(options: .builtIn, hand: .right)
        func squeeze(at tip: CGPoint) {
            editor.pencilSqueezeBegan(writing: .lasso, effect: .wheel, system: .ignore, at: tip, setup: setup)
            editor.pencilSqueezeEnded(writing: .lasso, effect: .wheel, system: .ignore, at: tip, setup: setup)
        }
        for tip in [CGPoint(x: 400, y: 500), CGPoint(x: 300, y: 600), CGPoint(x: 300, y: 600), CGPoint(x: 450, y: 450)] {
            squeeze(at: tip)
            #expect(editor.wheel?.ring.tip == tip && editor.wheel?.sight.isShown == true)
            #expect(tab.runtime.wheel?.lean.ring == editor.wheel?.ring, "the one drawn is the one pointed into")
        }
        // A double tap's too, over one that stands and with none.
        for tip in [CGPoint(x: 350, y: 550), CGPoint(x: 420, y: 520)] {
            editor.perform(.wheel, system: .ignore, at: tip, setup: setup)
            #expect(editor.wheel?.ring.tip == tip && tab.runtime.wheel?.lean.ring.tip == tip)
        }
        // And the last of them picks.
        let wheel = try #require(editor.wheel)
        editor.pencilSqueezeBegan(writing: .nothing, effect: .wheel, system: .ignore, at: wheel.ring.tip, setup: setup)
        tab.runtime.wheel?.move(to: WheelRing.point(249, 70, from: wheel.ring.tip))
        editor.pencilSqueezeEnded(writing: .nothing, effect: .wheel, system: .ignore, at: wheel.ring.tip, setup: setup)
        #expect(editor.tool == editor.palette.eraserTool && editor.wheel == nil && tab.runtime.wheel == nil)
        squeeze(at: wheel.ring.tip)
        #expect(editor.wheel != nil, "and again after a pick")
        // Closed with one up, it goes before what it reports to does.
        #expect(await editor.close() == .clean)
        #expect(editor.wheel == nil && tab.runtime.wheel == nil)
        tab.window.rootViewController = nil
    }

    /// A page after the first one, its canvas up and its ink read.
    private func secondCanvas(in tab: Tab) async throws -> PageCanvasController {
        let next = tab.notebook.appendPage()
        tab.editor.binding.drain()
        try await waitUntil { tab.runtime.canvases[next] != nil && tab.notebook.state(of: next)?.content != nil }
        return try #require(tab.runtime.canvases[next])
    }

    @Test("Two quick taps with the text tool open one box")
    func twoQuickTextTaps() async throws {
        try await create()
        let tab = try await open()
        try await waitUntil { tab.content != nil }
        tab.editor.selectText()
        tab.canvas.tapped(at: CGPoint(x: 200, y: 200), withFinger: true)
        tab.canvas.tapped(at: CGPoint(x: 203, y: 201), withFinger: true)
        try await waitUntil { if case .editing = tab.canvas.phase { true } else { false } }
        #expect(tab.content?.layers.count == 1)
        #expect(await tab.leave() == .clean)
    }

    @Test("A box asked for and not up yet is given up by writing, and never opens over the ink or on a second page")
    func aBoxGivenUp() async throws {
        try await create()
        let tab = try await open()
        try await waitUntil { tab.content != nil }
        let first = tab.canvas, second = try await secondCanvas(in: tab)
        tab.editor.select(.ink(.ball))
        first.doubleTapped(at: CGPoint(x: 200, y: 200))
        commitStroke(on: first)
        try await waitUntil { !tab.notebook.hasTextSession }
        #expect(first.ink.strokes.count == 1 && tab.content?.layers.isEmpty == true)
        for canvas in [first, second] { canvas.doubleTapped(at: CGPoint(x: 200, y: 500)) }
        func isOpen(_ canvas: PageCanvasController) -> Bool { if case .editing = canvas.phase { true } else { false } }
        try await waitUntil { isOpen(first) || isOpen(second) }
        try await Task.sleep(for: .milliseconds(200))
        #expect(isOpen(first) != isOpen(second))
        #expect(await tab.leave() == .clean)
    }

    @Test("Writing on another page ends the box left open, and Undo takes back the stroke")
    func aBoxLeftOnAnotherPage() async throws {
        try await create()
        let tab = try await open()
        try await waitUntil { tab.content != nil }
        let first = tab.canvas, second = try await secondCanvas(in: tab)
        tab.editor.select(.ink(.ball))
        first.doubleTapped(at: CGPoint(x: 200, y: 200))
        try await waitUntil { if case .editing = first.phase { true } else { false } }
        guard case .editing(_, let box) = first.phase else { return }
        box.insertText("milk")
        settle(tab.runtime, at: 1)
        commitStroke(on: second)
        #expect(!tab.notebook.hasTextSession)
        #expect(second.ink.strokes.count == 1)
        tab.editor.undo()
        #expect(second.ink.strokes.isEmpty, "the stroke, not the typing")
        #expect(tab.content?.layers.count == 1)
        #expect(await tab.leave() == .clean)
    }

    @Test("One page has a selection at a time: what is selected on another goes, and the editor knows of the one that stays")
    func oneSelectionAcrossPages() async throws {
        try await create()
        let tab = try await open()
        try await waitUntil { tab.content != nil }
        tab.editor.select(.ink(.ball))
        let first = tab.canvas, second = try await secondCanvas(in: tab)
        for canvas in [first, second] { commitStroke(on: canvas) }
        tab.editor.selectLasso()
        for canvas in [first, second, first] {
            canvas.selectStrokes(Set(canvas.ink.strokes.map(\.id)))
            let other = canvas === first ? second : first
            #expect(canvas.selection != nil && other.selection == nil)
            // What the menus ask: whether the page being read has one.
            #expect(tab.editor.hasSelection == (canvas === first))
        }
        first.tapped(at: CGPoint(x: 500, y: 700))
        #expect(first.selection == nil && second.selection == nil && !tab.editor.hasSelection)
        #expect(await tab.leave() == .clean)
    }

    @Test("A fill that lands after the eraser is taken leaves the eraser in the hand")
    func aLateFillKeepsTheEraser() async throws {
        try await create()
        let tab = try await open()
        tab.editor.select(.ink(.ball))
        penDown(on: tab.canvas, at: CGPoint(x: 380, y: 300))
        penMoves(on: tab.canvas, through: (1..<60).map { let a = Double($0) / 60 * 2 * .pi; return CGPoint(x: 300 + 80 * cos(a), y: 300 + 80 * sin(a)) })
        penUp(on: tab.canvas, at: CGPoint(x: 380, y: 300), t: 2)
        try await waitUntil { tab.strokesInCustody == 1 }
        tab.editor.setEraserOptions(EraserOptions(highlighterOnly: false, switchesBack: true))
        tab.editor.selectBucket()
        penDown(on: tab.canvas, at: CGPoint(x: 300, y: 300))
        penUp(on: tab.canvas, at: CGPoint(x: 300, y: 300), t: 0.06)
        tab.editor.selectEraser()
        try await waitUntil { tab.strokesInCustody == 2 }
        if case .erase = tab.editor.tool {} else { Issue.record("the fill took the eraser away") }
        #expect(await tab.leave() == .clean)
    }

    @Test("The tool chosen on the bar reaches the live canvas, and each eraser mode the menu picks reaches it too")
    func theBarsToolReachesTheCanvas() async throws {
        try await create()
        let tab = try await open()
        let canvas = tab.canvas
        func penKind() -> PenKind? { if case .pen(let pen, _, _) = canvas.tool { pen.kind } else { nil } }

        tab.editor.select(.ink(.highlighter))
        #expect(penKind() == .highlighter)
        let medium = EraserMode.stroke.diameter(.medium)
        tab.editor.select(.eraser)
        #expect(canvas.tool == .eraser(CanvasEraser(.stroke, diameter: medium)), "whole strokes")
        tab.editor.select(.eraser)
        #expect(canvas.tool == .eraser(CanvasEraser(.stroke, diameter: medium)), "a second tap opens the menu and changes nothing")
        tab.editor.selectEraser(.precision)
        #expect(canvas.tool == .eraser(CanvasEraser(.precision, diameter: medium)))
        tab.editor.selectEraser(.standard)
        #expect(canvas.tool == .eraser(CanvasEraser(.standard, diameter: medium)))
        tab.editor.select(.text)
        #expect(!canvas.pencilIsEnabled, "the text tool draws nothing")
        tab.editor.select(.ink(.brush))
        #expect(penKind() == .brush)
        #expect(canvas.pencilIsEnabled)
        #expect(await tab.leave() == .clean)
    }

    @Test("Paint bucket's fill is the notebook's, one undo and one redo while its color still spreads, a page left with one keeps it, and a tap on nothing closed is said")
    func aFillReachesCustody() async throws {
        try await create()
        let tab = try await open()
        tab.editor.select(.ink(.ball))
        penDown(on: tab.canvas, at: CGPoint(x: 380, y: 300))
        penMoves(on: tab.canvas, through: (1..<60).map { let a = Double($0) / 60 * 2 * .pi; return CGPoint(x: 300 + 80 * cos(a), y: 300 + 80 * sin(a)) })
        penUp(on: tab.canvas, at: CGPoint(x: 380, y: 300), t: 2)
        try await waitUntil { tab.strokesInCustody == 1 }
        func tap(_ x: Double, _ y: Double) {
            penDown(on: tab.canvas, at: CGPoint(x: x, y: y))
            penUp(on: tab.canvas, at: CGPoint(x: x, y: y), t: 0.06)
        }
        tab.editor.selectBucket()
        #expect(tab.canvas.tool == .bucket(ToolColor.cobaltBlue.rgba))
        tap(300, 300)
        tab.editor.undo()
        #expect(tab.strokesInCustody == 1, "not while the place is looked for: an undo is ignored as it is under the Pencil")
        try await waitUntil { tab.strokesInCustody == 2 }
        #expect(!tab.canvas.isStrokeInFlight && tab.strokesOnCanvas == 2)
        for _ in 0..<3 {
            tab.editor.undo()
            #expect(tab.strokesInCustody == 1 && tab.strokesOnCanvas == 1)
            tab.editor.redo()
            #expect(tab.strokesInCustody == 2 && tab.strokesOnCanvas == 2)
        }
        #expect(tab.editor.tapNote == nil)
        tap(500, 600)
        try await waitUntil { tab.editor.tapNote != nil }
        #expect(tab.editor.tapNote?.says == .nothingToFill && tab.strokesInCustody == 2)
        #expect(await tab.leave() == .clean)
        let again = try await open()
        try await waitUntil { again.strokesOnCanvas == 2 }
        #expect(again.canvas.ink.strokes.last?.isFill == true)
        #expect(await again.leave() == .clean)
    }

    @Test("A notebook closed the moment a shape is tapped waits for the fill and keeps it, with its page on screen and with Home over it")
    func closedWhileFilling() async throws {
        try await create()
        for (count, isShown) in [(1, true), (2, false)] {
            let tab = try await open()
            try await waitUntil { tab.strokesInCustody != nil }
            let y = 100 + 200 * Double(count)
            tab.editor.select(.ink(.ball))
            penDown(on: tab.canvas, at: CGPoint(x: 380, y: y))
            penMoves(on: tab.canvas, through: (1..<60).map { let a = Double($0) / 60 * 2 * .pi; return CGPoint(x: 300 + 80 * cos(a), y: y + 80 * sin(a)) })
            penUp(on: tab.canvas, at: CGPoint(x: 380, y: y), t: 2)
            try await waitUntil { tab.strokesInCustody == count * 2 - 1 }
            tab.editor.selectBucket()
            penDown(on: tab.canvas, at: CGPoint(x: 300, y: y))
            penUp(on: tab.canvas, at: CGPoint(x: 300, y: y), t: 0.06)
            #expect(tab.canvas.isStrokeInFlight, "the fill is still being looked for")
            // Home covers the notebook, and no canvas is in a window.
            if !isShown { tab.window.rootViewController = nil }
            #expect(await tab.leave() == .clean)
            #expect(tab.canvas.ink.strokes.count == count * 2)
        }
        let again = try await open()
        try await waitUntil { again.strokesOnCanvas == 4 }
        #expect(again.canvas.ink.strokes.filter(\.isFill).count == 2)
        #expect(await again.leave() == .clean)
    }

    @Test("Two hundred touches of Layers at random, with writing, erasing, lassoing, undo and redo between: the canvas has the ink of the one written on, and all of it is there when the notebook opens again")
    func layersAtRandom() async throws {
        try await create()
        let tab = try await open(), editor = tab.editor
        try await waitUntil { tab.content != nil && editor.plies != nil }
        #expect(editor.plies?.all.map(\.name) == ["Layer 1"] && editor.layerWrittenOn == nil)
        var random = SystemRandomNumberGenerator()
        func kept(_ page: PageRevision) -> [[String]] {
            page.everyPly.map { ["\($0.ply)"] + $0.content.ink.strokes.map { "\($0.id)" }.sorted() }
        }
        for step in 0..<200 {
            let plies = try #require(editor.plies), any = plies.all.randomElement(using: &random)!
            let y = Double.random(in: 80...600, using: &random)
            switch Int.random(in: 0..<16, using: &random) {
            case 0, 1, 2, 3:
                editor.select(.ink(.ball))
                commitStroke(on: tab.canvas, from: CGPoint(x: 100, y: y), to: CGPoint(x: 300, y: y))
            case 4:
                editor.select(.eraser)
                commitStroke(on: tab.canvas, from: CGPoint(x: 200, y: y - 30), to: CGPoint(x: 200, y: y + 30))
            case 5:
                editor.selectLasso()
                penDown(on: tab.canvas, at: CGPoint(x: 60, y: y))
                penMoves(on: tab.canvas, through: [CGPoint(x: 400, y: y), CGPoint(x: 400, y: y + 200), CGPoint(x: 60, y: y + 200)])
                penUp(on: tab.canvas, at: CGPoint(x: 60, y: y + 2))
                if Bool.random(using: &random) { tab.canvas.performSelectionAction(.move(any.id)) }
            case 6: editor.editPlies(.add)
            case 7: editor.editPlies(.hide(any.id, !any.isHidden))
            case 8: editor.editPlies(.lock(any.id, !any.isLocked))
            case 9:
                editor.thin(any.id, to: Int.random(in: 0...90, using: &random))
                if Bool.random(using: &random) { editor.editPlies(.seeThrough(any.id, Int.random(in: 0...90, using: &random))) } else { editor.endThinning() }
            case 10: editor.editPlies(.move(any.id, to: Int.random(in: 0..<plies.all.count, using: &random)))
            case 11: editor.editPlies(.delete(any.id))
            case 12, 13: editor.write(on: any.id)
            case 14: editor.undo()
            default: editor.redo()
            }
            let content = try #require(tab.content)
            try #require(tab.canvas.ink.strokes.map(\.id) == content.ink.strokes.map(\.id), "after \(step)")
            #expect(editor.plies == tab.notebook.plies(on: tab.canvas.pageID))
            if step.isMultiple(of: 20) { try await Task.sleep(for: .milliseconds(30)) }
        }
        // At rest the picture has the rest of the page, and the canvas draws
        // no ink but its own.
        try await waitUntil { tab.canvas.crossing == nil && tab.content?.compositeInFlight == false }
        let whole = try #require(tab.content?.revision)
        #expect(await tab.leave() == .clean)
        let again = try await open()
        try await waitUntil { again.content != nil }
        let brought = try #require(again.content?.revision)
        #expect(kept(brought) == kept(whole))
        #expect(await again.leave() == .clean)
    }

    @Test("A stroke reaches the notebook through the forwarder, and the bar hears it land")
    func aStrokeReachesCustody() async throws {
        try await create()
        let tab = try await open()
        #expect(!tab.editor.canUndo)

        commitStroke(on: tab.canvas)
        #expect(tab.strokesInCustody == 1)
        #expect(tab.editor.canUndo, "the drain refreshed the bar's mirror")
        #expect(await tab.leave() == .clean)
    }

    @Test("Undo from the bar and from the system restores the canvas and the notebook together, and a restore is no edit of its own")
    func undoRestoresCanvasAndCustody() async throws {
        try await create()
        let tab = try await open()
        let system = try #require(tab.systemUndo)
        commitStroke(on: tab.canvas)
        commitStroke(on: tab.canvas, from: CGPoint(x: 100, y: 400), to: CGPoint(x: 300, y: 400))
        let edits = try #require(tab.content?.editSeq)

        tab.editor.undo()
        #expect(tab.strokesOnCanvas == 1)
        #expect(tab.strokesInCustody == 1)
        system.undo()
        #expect(tab.strokesOnCanvas == 0)
        #expect(tab.strokesInCustody == 0)
        // A restore is never reported back: reported, it would be an edit
        // of its own, owing a save for nothing.
        await hop()
        #expect(tab.content?.editSeq == edits + 2, "two undos, two edits")
        #expect(!tab.editor.canUndo)
        #expect(tab.editor.canRedo)

        system.redo()
        tab.editor.redo()
        #expect(tab.strokesOnCanvas == 2)
        #expect(tab.strokesInCustody == 2)
        #expect(!tab.editor.canRedo)
        #expect(await tab.leave() == .clean)
    }

    @Test("The system's undo manager is told what the notebook's history can do")
    func undoAvailabilityReachesTheFilter() async throws {
        try await create()
        let tab = try await open()
        let system = try #require(tab.systemUndo)
        #expect(!system.canUndo)
        #expect(!system.canRedo)

        commitStroke(on: tab.canvas)
        #expect(system.canUndo)
        #expect(!system.canRedo)
        tab.editor.undo()
        #expect(!system.canUndo)
        #expect(system.canRedo)
        #expect(await tab.leave() == .clean)
    }

    @Test("Undo from the bar and from the system is ignored while a stroke is in flight, and the stroke lands whole")
    func undoMidStrokeIsIgnored() async throws {
        try await create()
        let tab = try await open()
        commitStroke(on: tab.canvas)

        penDown(on: tab.canvas, at: CGPoint(x: 100, y: 400))
        penMoves(on: tab.canvas, through: [CGPoint(x: 200, y: 400)])
        tab.editor.undo()
        tab.systemUndo?.undo()
        #expect(tab.strokesOnCanvas == 1, "the kept stroke is still there under the Pencil")
        #expect(tab.canvas.isStrokeInFlight, "and the stroke under it is still drawing")
        #expect(tab.strokesInCustody == 1)

        penUp(on: tab.canvas, at: CGPoint(x: 300, y: 400))
        #expect(tab.strokesOnCanvas == 2)
        #expect(tab.strokesInCustody == 2)
        tab.editor.undo()
        #expect(tab.strokesOnCanvas == 1, "the next undo takes exactly that stroke")
        #expect(tab.strokesInCustody == 1)
        #expect(await tab.leave() == .clean)
    }

    @Test("Leaving with a stroke in flight waits for it, and the notebook opens again holding it")
    func leavingMidStrokeKeepsTheStroke() async throws {
        try await create()
        let tab = try await open()
        penDown(on: tab.canvas)
        penMoves(on: tab.canvas, through: [CGPoint(x: 200, y: 300)])

        let leaving = Task { await tab.leave() }
        // The teardown has run, and deferred the page under the Pencil.
        try await waitUntil { !tab.runtime.scrollView.isScrollEnabled }
        #expect(!tab.notebook.isClosed, "the stroke is not in custody yet")

        penUp(on: tab.canvas)
        #expect(await leaving.value == .clean)

        let back = try await open()
        #expect(back.strokesOnCanvas == 1)
        #expect(back.strokesInCustody == 1)
        #expect(await back.leave() == .clean)
    }
}
