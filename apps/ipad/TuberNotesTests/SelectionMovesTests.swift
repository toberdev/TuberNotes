import Foundation
import Testing
@testable import TNCanvas
@testable import TNEditor
@testable import TNFormat
@testable import TNModel
@testable import TNNotebook
import UIKit

/// Moving what is selected, over a notebook on disk as the app has it: by a
/// drag that is let go, one the system takes away, an arrow key and VoiceOver.
@Suite("A selection moves, stays in sight, and goes back when its drag is taken away")
@MainActor
final class SelectionMovesTests: HostingSuite {
    private let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)

    isolated deinit {
        try? FileManager.default.removeItem(at: directory)
    }

    @MainActor private struct Page {
        let editor: EditorViewModel
        let notebook: Notebook
        let runtime: PagedCanvasController
        let canvas: PageCanvasController
        var id: PageID { canvas.pageID }
        var content: PageContent { get throws { try #require(notebook.state(of: id)?.content) } }

        func leave() async {
            _ = await editor.close()
            runtime.view.window?.rootViewController = nil
        }
    }

    /// One page on the screen with a word of ink and `layers`.
    private func page(_ layers: [Layer] = []) async throws -> Page {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let notebook = try await Notebook.create(at: directory.appending(path: "Space"), schedule: fast)
        let editor = EditorViewModel(notebook: notebook, palette: ToolPalette(store: MemoryPaletteStore()), theme: .macaron, pages: .matchApp) { _ in }
        let runtime = try #require(editor.canvasHost as? PagedCanvasController)
        host(runtime)
        let id = notebook.pageIDs[0]
        try await waitUntil { runtime.canvases[id] != nil && notebook.state(of: id)?.content != nil }
        let page = Page(editor: editor, notebook: notebook, runtime: runtime, canvas: try #require(runtime.canvases[id]))
        editor.select(.ink(.ball))
        commitStroke(on: page.canvas)
        editor.binding.edit { for layer in layers { try? notebook.insertLayer(layer, on: id) } }
        try await waitUntil { page.canvas.layers.count == layers.count && notebook.state(of: id)?.content?.ink.strokes.count == 1 }
        editor.selectLasso()
        return page
    }

    private func takeTheInk(_ page: Page) throws -> LassoSelectionView {
        let bounds = try page.content.ink.bounds.insetBy(dx: -10, dy: -10)
        page.canvas.finishLasso(.rectangle, through: [bounds.origin, CGPoint(x: bounds.maxX, y: bounds.maxY)])
        guard case .strokes(let frame) = page.canvas.phase, !frame.isEmpty else { throw Missed() }
        return frame
    }

    private struct Missed: Error {}

    /// The touch the simulator has none of, through the frame's own handler.
    private func pan(_ frame: UIView, _ steps: [(UIGestureRecognizer.State, CGPoint)]) {
        for (state, point) in steps { frame.perform(NSSelectorFromString("handlePan:"), with: Hand(state, by: point)) }
    }

    private final class Hand: UIPanGestureRecognizer {
        private let given: State
        private let shift: CGPoint

        init(_ state: State, by shift: CGPoint) {
            given = state
            self.shift = shift
            super.init(target: nil, action: nil)
        }

        override var state: State {
            get { given }
            set {}
        }
        override func translation(in view: UIView?) -> CGPoint { shift }
    }

    @Test("A lasso's drag the system takes away leaves the ink where it was and records nothing; one let go moves it")
    func aLassosDragTakenAway() async throws {
        let page = try await page()
        let ink = try page.content.ink, frame = try takeTheInk(page), centre = frame.center
        pan(frame, [(.began, .zero), (.changed, CGPoint(x: 80, y: 90)), (.cancelled, CGPoint(x: 80, y: 90))])
        #expect(try page.content.ink == ink && page.canvas.ink == ink)
        #expect(frame.center == centre && !frame.isDragging)
        pan(frame, [(.began, .zero), (.changed, CGPoint(x: 80, y: 90)), (.ended, CGPoint(x: 80, y: 90))])
        #expect(try abs(page.content.ink.bounds.minX - ink.bounds.minX - 80) < 0.1)
        page.editor.undo()
        #expect(try page.content.ink == ink, "the drag that was let go is the one entry")
        page.editor.undo()
        #expect(try page.content.ink.isEmpty)
        await page.leave()
    }

    @Test("A photo's drag and pull taken away leave it as it was, and an arrow's leaves no arrow")
    func aFramesDragTakenAway() async throws {
        let image = imageLayer(x: 100, y: 400)
        let page = try await page([image])
        let before = try page.content.revision
        page.canvas.tapped(at: centre(of: image))
        let frame = try #require(selectionFrame(on: page.canvas))
        page.canvas.view.layoutIfNeeded()
        for start in [CGPoint(x: 60, y: 40), CGPoint(x: frame.bounds.maxX, y: frame.bounds.maxY)] {
            frame.beginDrag(at: start)
            frame.continueDrag(to: CGPoint(x: start.x + 50, y: start.y + 30), by: CGPoint(x: 50, y: 30))
            #expect(frame.working != frame.accepted)
            frame.cancelDrag()
            #expect(frame.working == image.placement && !frame.isDragging)
        }
        #expect(try page.content.revision == before)
        #expect(page.canvas.selectionBar != nil, "it is still selected, and so has its toolbar")
        await page.leave()
    }

    @Test("Let go past any edge, a quarter of the writing or the photo is still on the page")
    func staysInSight() async throws {
        let image = imageLayer(x: 100, y: 400)
        let page = try await page([image])
        let sheet = page.canvas.geometry.rect
        for way in [CGPoint(x: 5000, y: 5000), CGPoint(x: -5000, y: -5000), CGPoint(x: 0, y: 5000)] {
            let frame = try takeTheInk(page)
            pan(frame, [(.began, .zero), (.changed, way), (.ended, way)])
            let bounds = try page.content.ink.bounds, left = bounds.intersection(sheet)
            #expect(left.width >= min(bounds.width, 24) - 0.5 && left.height >= min(bounds.height, 24) - 0.5, "\(way): \(bounds)")
            page.editor.undo()
        }
        page.canvas.putDown()
        page.canvas.tapped(at: centre(of: image))
        let frame = try #require(selectionFrame(on: page.canvas))
        frame.beginDrag(at: CGPoint(x: 60, y: 40))
        frame.continueDrag(to: CGPoint(x: 60, y: 40), by: CGPoint(x: 5000, y: 0))
        frame.endDrag()
        #expect(try page.content.layers.first?.placement.tx == Double(sheet.maxX) - 30, "a photo 120 wide keeps 30 of it on")
        await page.leave()
    }

    private func press(_ key: String, _ flags: UIKeyModifierFlags = [], on page: Page) throws {
        // Another test's text field may be typing, and the canvas leaves it be.
        page.runtime.becomeFirstResponder()
        let command = try #require(page.runtime.keyCommands?.first { $0.input == key && $0.modifierFlags == flags })
        let action = try #require(command.action)
        #expect(page.runtime.canPerformAction(action, withSender: command))
        page.runtime.perform(action, with: command)
    }

    @Test("Arrow keys nudge what is selected, a run of them is one undo step, and another selection begins another")
    func arrowKeys() async throws {
        let image = imageLayer(x: 100, y: 400)
        let page = try await page([image])
        let before = try page.content.revision
        #expect(page.runtime.keyCommands?.contains { $0.input == UIKeyCommand.inputUpArrow } == false, "nothing to move")
        _ = try takeTheInk(page)
        let zoom = page.canvas.scrollView.zoomScale
        for _ in 0..<5 { try press(UIKeyCommand.inputRightArrow, on: page) }
        try press(UIKeyCommand.inputDownArrow, .shift, on: page)
        let moved = try page.content.ink.bounds
        #expect(abs(moved.minX - before.ink.bounds.minX - 5 / zoom) < 0.2 && abs(moved.minY - before.ink.bounds.minY - 10 / zoom) < 0.2)
        guard case .strokes(let frame) = page.canvas.phase else { Issue.record("let go of"); return }
        #expect(frame.frame.contains(moved.insetBy(dx: 1, dy: 1)), "its frame goes along")
        #expect(page.canvas.selectionBar != nil)

        page.canvas.putDown()
        page.canvas.tapped(at: centre(of: image))
        for _ in 0..<3 { try press(UIKeyCommand.inputLeftArrow, on: page) }
        #expect(try abs((page.content.layers.first?.placement.tx ?? 0) - 100 + 3 / Double(zoom)) < 1e-6)

        page.editor.undo()
        #expect(try page.content.layers.first?.placement == image.placement && page.content.ink.bounds == moved)
        page.editor.undo()
        #expect(try page.content.revision == before)
        page.editor.redo()
        #expect(try page.content.ink.bounds == moved, "and a redo is all of the run")
        await page.leave()
    }

    @Test("VoiceOver moves either selection by its actions, and a locked photo by none")
    func voiceOver() async throws {
        let image = imageLayer(x: 100, y: 400)
        let page = try await page([image])
        func move(_ name: String, _ view: UIView) throws {
            #expect(view.isAccessibilityElement)
            let action = try #require(view.accessibilityCustomActions?.first { $0.name == name })
            #expect(action.actionHandler?(action) == true)
        }
        let zoom = Double(page.canvas.scrollView.zoomScale)
        let ink = try page.content.ink.bounds
        try move("Move down", try takeTheInk(page))
        #expect(try abs(Double(page.content.ink.bounds.minY - ink.minY) - 10 / zoom) < 0.2)
        page.canvas.putDown()
        page.canvas.tapped(at: centre(of: image))
        let frame = try #require(selectionFrame(on: page.canvas))
        try move("Move left", frame)
        let there = try #require(try page.content.layers.first?.placement)
        #expect(abs(there.tx - 100 + 10 / zoom) < 1e-6)
        _ = page.notebook.setLayerLock(image.id, on: page.id, locked: true)
        page.editor.binding.drain()
        try await waitUntil { frame.isLocked }
        try move("Move left", frame)
        #expect(try page.content.layers.first?.placement == there)
        await page.leave()
    }

    @Test("Select all takes the ink and what is not locked, and Duplicate copies what is selected as its toolbar would")
    func selectAllAndDuplicate() async throws {
        let image = imageLayer(x: 100, y: 400), locked = imageLayer(x: 300, y: 500).withLock(true)
        let page = try await page([image, locked])
        let all = #selector(UIResponderStandardEditActions.selectAll(_:))
        #expect(page.runtime.canPerformAction(all, withSender: nil))
        page.runtime.selectAll(nil)
        guard case .strokes(let frame) = page.canvas.phase else { Issue.record("nothing taken"); return }
        #expect(try frame.selection == .region(Set(page.content.ink.strokes.map(\.id)), [image.id]))
        #expect(page.editor.hasSelection && page.canvas.selectionBar != nil)
        page.editor.duplicateSelection()
        #expect(try page.content.ink.strokes.count == 2 && page.content.layers.count == 3)
        page.editor.undo()
        #expect(try page.content.ink.strokes.count == 1 && page.content.layers.count == 2)
        page.canvas.putDown()
        page.editor.duplicateSelection()
        #expect(try page.content.ink.strokes.count == 1, "with nothing selected it does nothing")
        await page.leave()
    }
}
