import CoreGraphics
import Testing
@testable import TNCanvas
@testable import TNModel
import UIKit

/// When the page moves for what is over it (`CanvasRoom`): a docked pane
/// keeps the zoom and slides the page by half its width, the toolbar is made
/// room for only while the whole page is in view, and the keyboard moves
/// nothing but a text box's caret, up or down, and only for the docked
/// keyboard.
@Suite("Canvas room: panes, the toolbar and the keyboard")
@MainActor
final class CanvasRoomTests: HostingSuite {
    /// Held for the whole test: a runtime keeps its reporter unowned.
    private let reporter = RecordingReporter()

    // MARK: - The rules, as arithmetic

    @Test("A pane docking keeps the zoom; one leaving raises it only to the new fit")
    func aPaneKeepsTheZoom() {
        // Docking: the fit shrinks under the zoom, which stays.
        #expect(CanvasRoom.zoom(1.34, oldFit: 1.34, newFit: 0.85, paneMoved: true) == 1.34)
        // Zoomed in, the same.
        #expect(CanvasRoom.zoom(2.5, oldFit: 1.34, newFit: 0.85, paneMoved: true) == 2.5)
        // Leaving from the docked fit: the zoom is raised to the wider fit,
        // never left below it.
        #expect(CanvasRoom.zoom(0.85, oldFit: 0.85, newFit: 1.34, paneMoved: true) == 1.34)
    }

    @Test("The toolbar or the bars moving re-fit a page at its fit, and leave a zoomed page's zoom alone")
    func theToolbarRefitsOnlyAtTheFit() {
        #expect(CanvasRoom.zoom(1.34, oldFit: 1.34, newFit: 1.25, paneMoved: false) == 1.25)
        #expect(CanvasRoom.zoom(1.34, oldFit: 1.25, newFit: 1.34, paneMoved: false) == 1.34)
        #expect(CanvasRoom.zoom(2.0, oldFit: 1.34, newFit: 1.25, paneMoved: false) == 2.0)
    }

    @Test("The toolbar's say is whole at the fit, fades over the first tenth of a pinch in, and comes back out")
    func theToolbarSayFades() {
        var say: CGFloat = 1
        say = CanvasRoom.toolbarSay(say, from: 1, to: 1.05)
        #expect(abs(say - 0.5) < 1e-9)
        say = CanvasRoom.toolbarSay(say, from: 1.05, to: 1.6)
        #expect(say == 0)
        say = CanvasRoom.toolbarSay(say, from: 1.6, to: 1.05)
        #expect(abs(say - 0.5) < 1e-9)
        say = CanvasRoom.toolbarSay(say, from: 1.05, to: 1)
        #expect(say == 1)
        // A pane docked at the fit leaves the page 1.6 times the new fit with
        // the say it had: zooming further in from there takes none away, and
        // zooming out to the fit gives it all.
        say = CanvasRoom.toolbarSay(1, from: 1.6, to: 2.4)
        #expect(say == 1)
        #expect(CanvasRoom.toolbarSay(0.3, from: 1.6, to: 1) == 1)
    }

    @Test("Smaller than the room, a page is centred heeding the toolbar by its say; larger, every edge clears all the chrome")
    func theInsetCentresByTheSay() {
        let bounds = CGSize(width: 1210, height: 834)
        let insets = UIEdgeInsets(top: 100, left: 76, bottom: 20, right: 0)
        let toolbar = UIEdgeInsets(top: 0, left: 76, bottom: 0, right: 0)
        let page = CGSize(width: 700, height: 714)

        // At the fit the page is centred beside the toolbar.
        let heeded = CanvasRoom.contentInset(content: page, bounds: bounds, insets: insets, toolbar: toolbar, weight: 1)
        #expect(abs(heeded.left - (76 + (1210 - 76 - 700) / 2)) < 1e-9)
        #expect(abs(heeded.left + page.width + heeded.right - bounds.width) < 1e-9)

        // Zoomed in, it is centred in the room as if the toolbar were not
        // there, so moving the toolbar moves nothing.
        let unheeded = CanvasRoom.contentInset(content: page, bounds: bounds, insets: insets, toolbar: toolbar, weight: 0)
        #expect(abs(unheeded.left - (1210 - 700) / 2) < 1e-9)
        let moved = CanvasRoom.contentInset(
            content: page, bounds: bounds, insets: UIEdgeInsets(top: 100, left: 0, bottom: 20, right: 76),
            toolbar: UIEdgeInsets(top: 0, left: 0, bottom: 0, right: 76), weight: 0
        )
        #expect(abs(moved.left - unheeded.left) < 1e-9)

        // Taller than the room, its edges scroll clear of all of it.
        let tall = CanvasRoom.contentInset(
            content: CGSize(width: 700, height: 1600), bounds: bounds, insets: insets, toolbar: toolbar, weight: 0
        )
        #expect(tall.top == 100 && tall.bottom == 20)
    }

    @Test("Where a page grows past the room, the inset changes and the place it rests does not")
    func theSeamDoesNotJump() {
        let bounds = CGSize(width: 820, height: 1180)
        let insets = UIEdgeInsets(top: 160, left: 0, bottom: 0, right: 0)
        let toolbar = UIEdgeInsets(top: 56, left: 0, bottom: 0, right: 0)
        let weight: CGFloat = 0.4
        // Just shorter than the room the say leaves, and just taller.
        let room = 1180 - (160 - 56 * (1 - weight))
        let short = CGSize(width: 1000, height: room - 0.01)
        let long = CGSize(width: 1000, height: room + 0.01)
        let before = CanvasRoom.contentInset(content: short, bounds: bounds, insets: insets, toolbar: toolbar, weight: weight)
        let after = CanvasRoom.contentInset(content: long, bounds: bounds, insets: insets, toolbar: toolbar, weight: weight)
        let resting = CGPoint(x: 0, y: -before.top)
        let kept = CanvasRoom.clamped(resting, content: long, bounds: bounds, inset: after)
        #expect(abs(kept.y - resting.y) < 0.02)
    }

    // MARK: - The keyboard, as arithmetic

    @Test("Only the docked keyboard counts: not a floating one, a split one, nor a hardware keyboard's bar")
    func onlyTheDockedKeyboard() {
        let screen = CGRect(x: 0, y: 0, width: 834, height: 1210)
        #expect(CanvasRoom.dockedKeyboardTop(CGRect(x: 0, y: 810, width: 834, height: 400), screen: screen) == 810)
        // Floating: a small keyboard the person moves, somewhere over the page.
        #expect(CanvasRoom.dockedKeyboardTop(CGRect(x: 200, y: 700, width: 320, height: 250), screen: screen) == nil)
        // Undocked and raised: full width, clear of the foot.
        #expect(CanvasRoom.dockedKeyboardTop(CGRect(x: 0, y: 500, width: 834, height: 400), screen: screen) == nil)
        // A hardware keyboard's shortcuts bar.
        #expect(CanvasRoom.dockedKeyboardTop(CGRect(x: 0, y: 1155, width: 834, height: 55), screen: screen) == nil)
        #expect(CanvasRoom.dockedKeyboardTop(nil, screen: screen) == nil)
    }

    @Test("A box the keyboard would cover is lifted just clear of it, one near the top lowered, and one in the clear left alone")
    func theCaretsComfort() {
        let top: CGFloat = 150, keyboard: CGFloat = 810
        let comfort = CanvasRoom.comfort
        // Under the keyboard: up until its foot is `comfort` above it.
        let low = CGRect(x: 100, y: 900, width: 300, height: 60)
        let caret = CGRect(x: 100, y: 900, width: 2, height: 22)
        #expect(CanvasRoom.caretLift(box: low, caret: caret, top: top, keyboardTop: keyboard) == 960 - (810 - comfort))
        // Under the chrome along the top: down.
        let high = CGRect(x: 100, y: 120, width: 300, height: 60)
        #expect(CanvasRoom.caretLift(box: high, caret: high.insetBy(dx: 0, dy: 19), top: top, keyboardTop: keyboard) == 120 - (150 + comfort))
        // In the clear: nothing.
        let clear = CGRect(x: 100, y: 400, width: 300, height: 60)
        #expect(CanvasRoom.caretLift(box: clear, caret: clear, top: top, keyboardTop: keyboard) == 0)
        // A box taller than the band keeps its caret's line clear instead.
        let tall = CGRect(x: 100, y: 300, width: 300, height: 700)
        let line = CGRect(x: 100, y: 900, width: 2, height: 22)
        #expect(CanvasRoom.caretLift(box: tall, caret: line, top: top, keyboardTop: keyboard) == 922 - (810 - comfort))
    }

    // MARK: - Hosted: the page under the chrome

    private func livePage() throws -> (PagedCanvasController, PageCanvasController) {
        let runtime = hosted(reporter)
        let pages = descriptors(1)
        runtime.setPages(pages, seq: StructureSeq(1), answering: nil)
        installBlank(pages[0].id, on: runtime)
        let canvas = try #require(runtime.canvases[pages[0].id])
        canvas.view.layoutIfNeeded()
        return (runtime, canvas)
    }

    private func origin(of canvas: PageCanvasController) -> CGPoint {
        canvas.pageView.convert(CGPoint.zero, to: canvas.view)
    }

    @Test("A pane docking keeps the zoom and slides the page by half its width, and nothing else of it moves")
    func dockingSlidesThePage() throws {
        let (runtime, canvas) = try livePage()
        // The row and, on a line of its own under it, the toolbar.
        runtime.setChromeInsets(UIEdgeInsets(top: 156, left: 0, bottom: 20, right: 0), toolbar: UIEdgeInsets(top: 56, left: 0, bottom: 0, right: 0))
        canvas.view.layoutIfNeeded()
        let zoom = canvas.scrollView.zoomScale
        let before = origin(of: canvas)

        runtime.setChromeInsets(UIEdgeInsets(top: 156, left: 300, bottom: 20, right: 8), toolbar: UIEdgeInsets(top: 56, left: 0, bottom: 0, right: 0))
        #expect(canvas.scrollView.zoomScale == zoom)
        let after = origin(of: canvas)
        #expect(abs(after.x - before.x - (300 - 8) / 2) < 0.5, "the page moved \(after.x - before.x) across")
        #expect(abs(after.y - before.y) < 0.5, "the page moved \(after.y - before.y) down")

        // And back, to where it was.
        runtime.setChromeInsets(UIEdgeInsets(top: 156, left: 0, bottom: 20, right: 0), toolbar: UIEdgeInsets(top: 56, left: 0, bottom: 0, right: 0))
        #expect(canvas.scrollView.zoomScale == zoom)
        #expect(abs(origin(of: canvas).x - before.x) < 0.5)
        _ = runtime.retireAll()
    }

    @Test("Turned with a pane at the side, a page the pane found at its fit is fitted, and one zoomed since keeps its zoom", arguments: [false, true])
    func turningWithAPane(isZoomed: Bool) throws {
        let (runtime, canvas) = try livePage()
        let wide = CGSize(width: 1210, height: 834), tall = CGSize(width: 834, height: 1210)
        func turn(to size: CGSize) {
            runtime.view.frame = CGRect(origin: .zero, size: size)
            runtime.view.layoutIfNeeded()
            canvas.view.layoutIfNeeded()
        }
        turn(to: wide)
        runtime.setChromeInsets(UIEdgeInsets(top: 92, left: 0, bottom: 230, right: 330))
        canvas.view.layoutIfNeeded()
        canvas.scrollView.zoomScale = canvas.scrollView.minimumZoomScale * (isZoomed ? 2 : 1)
        // The pane goes, and what was beside the page comes under it, before
        // the window has its new shape.
        runtime.setChromeInsets(UIEdgeInsets(top: 144, left: 0, bottom: 290, right: 0))
        let ratio = canvas.scrollView.zoomScale / canvas.scrollView.minimumZoomScale
        #expect(ratio > 1.05)
        turn(to: tall)
        let now = canvas.scrollView.zoomScale / canvas.scrollView.minimumZoomScale
        #expect(abs(now - (isZoomed ? ratio : 1)) < 1e-6)
        if !isZoomed { #expect(origin(of: canvas).y >= 144 - 0.5, "all of it is clear of the chrome: \(origin(of: canvas))") }
        _ = runtime.retireAll()
    }

    @Test("At the fit, the toolbar parked on a side re-fits the page clear of it")
    func theToolbarAtTheFit() throws {
        let (runtime, canvas) = try livePage()
        runtime.setChromeInsets(UIEdgeInsets(top: 100, left: 0, bottom: 20, right: 0))
        canvas.view.layoutIfNeeded()
        let fit = canvas.scrollView.zoomScale

        runtime.setChromeInsets(UIEdgeInsets(top: 100, left: 76, bottom: 20, right: 0), toolbar: UIEdgeInsets(top: 0, left: 76, bottom: 0, right: 0))
        #expect(canvas.scrollView.zoomScale < fit)
        #expect(abs(canvas.scrollView.zoomScale - canvas.scrollView.minimumZoomScale) < 1e-9)
        #expect(origin(of: canvas).x >= 76 - 0.5)
        _ = runtime.retireAll()
    }

    @Test("Zoomed in, the toolbar moving moves nothing: not the zoom, not the page")
    func theToolbarZoomedIn() throws {
        let (runtime, canvas) = try livePage()
        runtime.setChromeInsets(UIEdgeInsets(top: 100, left: 76, bottom: 20, right: 0), toolbar: UIEdgeInsets(top: 0, left: 76, bottom: 0, right: 0))
        canvas.view.layoutIfNeeded()
        // The person's pinch, to twice the fit, panned into the middle.
        canvas.scrollView.zoomScale = canvas.scrollView.minimumZoomScale * 2
        canvas.scrollView.contentOffset = CGPoint(x: 300, y: 400)
        let zoom = canvas.scrollView.zoomScale
        let before = origin(of: canvas)

        for (all, toolbar) in [
            (UIEdgeInsets(top: 100, left: 0, bottom: 20, right: 76), UIEdgeInsets(top: 0, left: 0, bottom: 0, right: 76)),
            (UIEdgeInsets(top: 100, left: 0, bottom: 96, right: 0), UIEdgeInsets(top: 0, left: 0, bottom: 76, right: 0)),
            (UIEdgeInsets(top: 156, left: 0, bottom: 20, right: 0), UIEdgeInsets(top: 56, left: 0, bottom: 0, right: 0)),
        ] {
            runtime.setChromeInsets(all, toolbar: toolbar)
            #expect(canvas.scrollView.zoomScale == zoom)
            let after = origin(of: canvas)
            #expect(abs(after.x - before.x) < 0.5 && abs(after.y - before.y) < 0.5, "the page moved to \(after) from \(before)")
        }
        _ = runtime.retireAll()
    }

    // MARK: - Hosted: the keyboard

    private func post(keyboard frame: CGRect?) {
        let name = frame == nil ? UIResponder.keyboardWillHideNotification : UIResponder.keyboardWillChangeFrameNotification
        NotificationCenter.default.post(name: name, object: nil, userInfo: [
            UIResponder.keyboardFrameEndUserInfoKey: NSValue(cgRect: frame ?? .zero),
            UIResponder.keyboardAnimationDurationUserInfoKey: NSNumber(value: 0.25),
            UIResponder.keyboardAnimationCurveUserInfoKey: NSNumber(value: 7),
        ])
    }

    private func dockedKeyboard(on canvas: PageCanvasController, height: CGFloat = 400) throws -> CGRect {
        let screen = try #require(canvas.view.window?.windowScene?.screen).bounds
        return CGRect(x: screen.minX, y: screen.maxY - height, width: screen.width, height: height)
    }

    @Test("The keyboard moves nothing while no text box is being typed in: not the zoom, the page or its range")
    func theKeyboardMovesNothing() throws {
        let (runtime, canvas) = try livePage()
        runtime.setChromeInsets(UIEdgeInsets(top: 100, left: 0, bottom: 20, right: 0))
        canvas.view.layoutIfNeeded()
        let zoom = canvas.scrollView.zoomScale
        let offset = canvas.scrollView.contentOffset
        let inset = canvas.scrollView.contentInset

        post(keyboard: try dockedKeyboard(on: canvas))
        #expect(canvas.scrollView.zoomScale == zoom)
        #expect(canvas.scrollView.contentOffset == offset)
        #expect(canvas.scrollView.contentInset == inset)
        post(keyboard: nil)
        #expect(canvas.scrollView.contentOffset == offset)
        #expect(canvas.scrollView.contentInset == inset)
        _ = runtime.retireAll()
    }

    private func typing(at y: Double) throws -> (PagedCanvasController, PageCanvasController, TextEditingView) {
        let layer = textLayer("low on the page", x: 100, y: y)
        let runtime = hosted(reporter)
        let pages = descriptors(1)
        runtime.setPages(pages, seq: StructureSeq(1), answering: nil)
        installBlank(pages[0].id, on: runtime, layers: [layer])
        runtime.apply(CanvasEnvironment(tool: .text(.body, .leading), theme: .macaron, appearance: .light))
        runtime.setChromeInsets(UIEdgeInsets(top: 100, left: 0, bottom: 20, right: 0))
        let canvas = try #require(runtime.canvases[pages[0].id])
        canvas.view.layoutIfNeeded()
        guard case .text(let text) = layer.payload else { throw Unexpected.notText }
        canvas.tapped(at: CGPoint(x: text.rect.x + 5, y: text.rect.y + 5))
        runtime.beginTextEditing(on: pages[0].id, TextEditStart(layer: layer.id, text: text))
        let box = try #require(canvas.overlayView.subviews.compactMap { $0 as? TextEditingView }.first)
        #expect(box.isFirstResponder)
        return (runtime, canvas, box)
    }

    private enum Unexpected: Error { case notText }

    @Test("A text box the docked keyboard would cover is lifted clear of it, straight up, and comes back as the keyboard goes")
    func aLowBoxIsLifted() throws {
        let (runtime, canvas, box) = try typing(at: 700)
        let offset = canvas.scrollView.contentOffset
        let keyboard = try dockedKeyboard(on: canvas)
        post(keyboard: keyboard)

        let lifted = canvas.scrollView.contentOffset
        #expect(lifted.x == offset.x, "the page moved sideways")
        #expect(lifted.y > offset.y)
        let top = canvas.view.convert(CGPoint(x: 0, y: keyboard.minY), from: canvas.view.window!.windowScene!.screen.coordinateSpace).y
        let boxFoot = canvas.view.convert(box.bounds, from: box).maxY
        #expect(abs(boxFoot - (top - CanvasRoom.comfort)) < 0.5, "the box's foot is at \(boxFoot), the keyboard's top at \(top)")

        post(keyboard: nil)
        #expect(canvas.scrollView.contentOffset == offset)
        canvas.commitTextEditing()
        _ = runtime.retireAll()
    }

    @Test("A floating keyboard, and a hardware keyboard's bar, leave a low box where it is")
    func aFloatingKeyboardLiftsNothing() throws {
        let (runtime, canvas, _) = try typing(at: 700)
        let offset = canvas.scrollView.contentOffset
        let screen = try #require(canvas.view.window?.windowScene?.screen).bounds
        post(keyboard: CGRect(x: 200, y: screen.maxY - 300, width: 320, height: 250))
        #expect(canvas.scrollView.contentOffset == offset)
        post(keyboard: CGRect(x: 0, y: screen.maxY - 55, width: screen.width, height: 55))
        #expect(canvas.scrollView.contentOffset == offset)
        canvas.commitTextEditing()
        _ = runtime.retireAll()
    }

    @Test("A box whose start and end are off the screen opens, and is typed in at either end, with the page never moving sideways")
    func aWideBoxNeverScrollsSideways() throws {
        let layer = textLayer("A line of typed text that runs on well past both edges of the screen", x: 40, y: 200, width: 540)
        let runtime = hosted(reporter)
        let pages = descriptors(1)
        runtime.setPages(pages, seq: StructureSeq(1), answering: nil)
        installBlank(pages[0].id, on: runtime, layers: [layer])
        runtime.apply(CanvasEnvironment(tool: .text(.body, .leading), theme: .macaron, appearance: .light))
        runtime.setChromeInsets(UIEdgeInsets(top: 100, left: 0, bottom: 20, right: 0))
        let canvas = try #require(runtime.canvases[pages[0].id])
        canvas.view.layoutIfNeeded()
        // Zoomed in on the box's middle, so both its ends are off the screen.
        canvas.zoomForScreenshot(4)
        let offset = canvas.scrollView.contentOffset
        guard case .text(let text) = layer.payload else { throw Unexpected.notText }
        let start = canvas.view.convert(CGPoint(x: text.rect.x, y: text.rect.y), from: canvas.pageView)
        let end = canvas.view.convert(CGPoint(x: text.rect.x + text.rect.width, y: text.rect.y), from: canvas.pageView)
        #expect(start.x < 0 && end.x > canvas.view.bounds.maxX, "the box runs from \(start.x) to \(end.x)")

        let middle = canvas.pageView.convert(CGPoint(x: canvas.view.bounds.midX, y: start.y + 20), from: canvas.view)
        canvas.tapped(at: middle)
        runtime.beginTextEditing(on: pages[0].id, TextEditStart(layer: layer.id, text: text))
        let box = try #require(canvas.overlayView.subviews.compactMap { $0 as? TextEditingView }.first)
        #expect(box.isFirstResponder)
        func settle() { RunLoop.main.run(until: Date().addingTimeInterval(0.4)) }
        settle()
        #expect(canvas.scrollView.contentOffset.x == offset.x, "opening moved the page \(canvas.scrollView.contentOffset.x - offset.x) sideways")
        for location in [0, (box.text as NSString).length] {
            box.selectedRange = NSRange(location: location, length: 0)
            box.insertText("x")
            settle()
            #expect(canvas.scrollView.contentOffset.x == offset.x, "typing at \(location) moved the page \(canvas.scrollView.contentOffset.x - offset.x) sideways")
        }
        canvas.commitTextEditing()
        _ = runtime.retireAll()
    }

    @Test("A box in the clear stays where it is when the docked keyboard comes up")
    func aBoxInTheClearStays() throws {
        let (runtime, canvas, box) = try typing(at: 200)
        defer {
            canvas.commitTextEditing()
            _ = runtime.retireAll()
        }

        // A 400-point keyboard leaves too little room for this box in landscape.
        let keyboard = try dockedKeyboard(on: canvas, height: 250)
        let screen = try #require(canvas.view.window?.windowScene?.screen)
        let boxFrame = screen.coordinateSpace.convert(box.bounds, from: box)
        #expect(boxFrame.maxY < keyboard.minY - CanvasRoom.comfort)
        let offset = canvas.scrollView.contentOffset
        post(keyboard: keyboard)
        #expect(canvas.scrollView.contentOffset == offset)
    }
}
