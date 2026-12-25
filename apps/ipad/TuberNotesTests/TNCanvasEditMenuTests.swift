import CoreGraphics
import Testing
@testable import TNCanvas
@testable import TNModel
import UIKit

/// The edit menu on a hosted runtime: who is first responder, what the
/// menu offers in each state, and what Copy, Cut and Paste report. A named
/// pasteboard of the test's own stands where the general one stands.
///
/// Whether the three-finger tap's bar, the menu bar and the keyboard reach
/// the runtime on an iPad is device evidence; what is
/// here is what each would find when it asks.
@Suite("The edit menu")
@MainActor
final class TNCanvasEditMenuTests: HostingSuite {
    private let copy = #selector(UIResponderStandardEditActions.copy(_:))
    private let cut = #selector(UIResponderStandardEditActions.cut(_:))
    private let paste = #selector(UIResponderStandardEditActions.paste(_:))

    private var boards: [UIPasteboard] = []

    isolated deinit {
        for board in boards { UIPasteboard.remove(withName: board.name) }
    }

    /// One hosted page with `ink` and `layers`, the tool applied, and a
    /// pasteboard nobody else writes.
    private func page(
        _ reporter: RecordingReporter, ink: Ink = Ink(), layers: [Layer] = [], tool: CanvasTool = .lasso(.freehand)
    ) throws -> (PagedCanvasController, PageID, PageCanvasController, UIPasteboard) {
        let board = UIPasteboard.withUniqueName()
        boards.append(board)
        let runtime = PagedCanvasController(reporter: reporter, environment: testEnvironment, pasteboard: board)
        host(runtime)
        let pages = descriptors(1)
        runtime.setPages(pages, seq: StructureSeq(1), answering: nil)
        runtime.installContent(.editable(id: pages[0].id, ink: ink, layers: layers, composite: nil, inkSeq: InkSeq(1)))
        runtime.apply(CanvasEnvironment(tool: tool, theme: .macaron, appearance: .light))
        let canvas = try #require(runtime.canvases[pages[0].id])
        return (runtime, pages[0].id, canvas, board)
    }

    private func offers(_ runtime: PagedCanvasController) -> (copy: Bool, cut: Bool, paste: Bool) {
        (
            runtime.canPerformAction(copy, withSender: nil),
            runtime.canPerformAction(cut, withSender: nil),
            runtime.canPerformAction(paste, withSender: nil)
        )
    }

    // MARK: - Delete and Escape

    private func keys(_ runtime: PagedCanvasController) -> [String?] { (runtime.keyCommands ?? []).map(\.input) }

    @Test("Delete takes what is selected and Escape puts it down, and neither is there with nothing to do")
    func deleteAndEscape() throws {
        let reporter = RecordingReporter()
        let image = imageLayer(x: 100, y: 200)
        let (runtime, _, canvas, _) = try page(reporter, layers: [image])
        #expect(keys(runtime).isEmpty)
        #expect(!runtime.canPerformAction(#selector(UIResponderStandardEditActions.delete(_:)), withSender: nil))

        canvas.tapped(at: CGPoint(x: 160, y: 240))
        // Each arrow, with Shift and without.
        let arrows: [String?] = [UIKeyCommand.inputUpArrow, UIKeyCommand.inputDownArrow, UIKeyCommand.inputLeftArrow, UIKeyCommand.inputRightArrow].flatMap { [$0, $0] }
        let all: [String?] = [UIKeyCommand.inputDelete] + arrows + [UIKeyCommand.inputEscape]
        #expect(keys(runtime) == all)
        runtime.putDown(nil)
        guard case .idle = canvas.phase else { Issue.record("still up"); return }
        #expect(reporter.deletes.isEmpty)

        canvas.tapped(at: CGPoint(x: 160, y: 240))
        runtime.delete(nil)
        #expect(reporter.deletes.map(\.layer) == [image.id])

        // Under a stroke there is nothing for them.
        penDown(on: canvas, at: CGPoint(x: 400, y: 500))
        #expect(keys(runtime).isEmpty)
        canvas.toolEnded([penSample(CGPoint(x: 410, y: 510), t: 0.1)])
        _ = runtime.retireAll()
    }

    @Test("In a text box Escape closes it with its words, and Delete is the box's own")
    func escapeInAText() throws {
        let reporter = RecordingReporter()
        let box = textLayer("hi", x: 100, y: 100)
        let (runtime, page, canvas, _) = try page(reporter, layers: [box], tool: .text(.body, .leading))
        canvas.tapped(at: CGPoint(x: 105, y: 105))
        guard case .text(let text) = box.payload else { return }
        runtime.beginTextEditing(on: page, TextEditStart(layer: box.id, text: text))
        #expect(!runtime.isFirstResponder)
        #expect(keys(runtime) == [UIKeyCommand.inputEscape])
        runtime.putDown(nil)
        #expect(reporter.textEditsEnded.map(\.text.string) == ["hi"])
        #expect(keys(runtime).isEmpty)
        _ = runtime.retireAll()
    }

    // MARK: - First responder

    @Test("The runtime answers the menu once a page is touched, gives way to an open box, and takes the menu back when the box closes")
    func firstResponderFollowsTheTextBox() throws {
        let reporter = RecordingReporter()
        let box = textLayer("hi", x: 100, y: 100)
        let (runtime, page, canvas, _) = try page(reporter, layers: [box])
        #expect(runtime.canBecomeFirstResponder)
        canvas.tapped(at: CGPoint(x: 400, y: 600))
        #expect(runtime.isFirstResponder, "a tap on paper gives the runtime the menu")

        runtime.apply(CanvasEnvironment(tool: .text(.body, .leading), theme: .macaron, appearance: .light))
        canvas.tapped(at: CGPoint(x: 105, y: 105))
        #expect(reporter.textEditRequests.map(\.layer) == [box.id])
        guard case .text(let text) = box.payload else { return }
        runtime.beginTextEditing(on: page, TextEditStart(layer: box.id, text: text))
        let overlay = try #require(canvas.overlayView.subviews.compactMap { $0 as? TextEditingView }.first)
        #expect(overlay.isFirstResponder, "the open box types")
        #expect(!runtime.isFirstResponder)

        runtime.commitTextEditing()
        #expect(!overlay.isFirstResponder)
        #expect(runtime.isFirstResponder, "the box closed, and the runtime has the menu again")
        _ = runtime.retireAll()
    }

    @Test("The runtime takes the menu when it comes on screen")
    func theRuntimeTakesTheMenuOnScreen() throws {
        let reporter = RecordingReporter()
        let runtime = hosted(reporter)
        #expect(runtime.isFirstResponder)
        _ = runtime.retireAll()
    }

    @Test("The runtime never takes the menu from a field being typed in, and takes it once the field lets go")
    func aFieldBeingTypedInKeepsIt() throws {
        let reporter = RecordingReporter()
        let (runtime, _, canvas, _) = try page(reporter, tool: .pen(testPen))
        let window = try #require(runtime.view.window)
        let field = UITextField(frame: CGRect(x: 0, y: 0, width: 200, height: 40))
        window.addSubview(field)
        defer { field.removeFromSuperview() }
        #expect(field.becomeFirstResponder())

        canvas.tapped(at: CGPoint(x: 400, y: 600))
        #expect(field.isFirstResponder, "a tap on the page leaves the field typing")
        commitStroke(on: canvas)
        #expect(field.isFirstResponder, "so does a stroke")
        #expect(!runtime.isFirstResponder)

        field.resignFirstResponder()
        commitStroke(on: canvas)
        #expect(runtime.isFirstResponder, "with nothing typing, the stroke's end gives the runtime the menu")
        _ = runtime.retireAll()
    }

    @Test("The runtime is the responder Undo and Redo reach")
    func theFirstResponderUndoesWithTheNotebook() throws {
        let reporter = RecordingReporter()
        let (runtime, _, canvas, _) = try page(reporter)
        canvas.tapped(at: CGPoint(x: 400, y: 600))
        #expect(runtime.isFirstResponder)
        runtime.setUndoAvailability(canUndo: true, canRedo: false)
        let manager = try #require(runtime.undoManager)
        #expect(manager.canUndo && !manager.canRedo)
        manager.undo()
        #expect(reporter.undoRequests == 1, "the bar's Undo is the notebook's")
        _ = runtime.retireAll()
    }

    // MARK: - Copy and Cut

    @Test("Copy and Cut follow the selection and respect its lock")
    func copyAndCutFollowTheSelection() throws {
        let reporter = RecordingReporter()
        let text = textLayer("words", x: 60, y: 300)
        var locked = textLayer("kept", x: 60, y: 420)
        locked = locked.withLock(true)
        let image = imageLayer(x: 300, y: 300)
        let link = linkLayer(x: 300, y: 500)
        let note = Layer(id: LayerID(), transform: .identity, payload: .note(NoteLayer(
            rect: PageRect(x: 300, y: 620, width: 200, height: 40),
            anchor: PageRect(x: 300, y: 680, width: 100, height: 20),
            text: "a note"
        )))
        let ink = strokeDrawing(strokes: 2)
        let (runtime, _, canvas, _) = try page(reporter, ink: ink, layers: [text, locked, image, link, note])

        #expect(!offers(runtime).copy && !offers(runtime).cut, "nothing selected")

        canvas.selectStrokes(Set(ink.strokes.map(\.id)))
        #expect(offers(runtime).copy && offers(runtime).cut, "strokes")

        canvas.tapped(at: centre(of: text))
        #expect(offers(runtime).copy && offers(runtime).cut, "a text box")
        canvas.tapped(at: centre(of: locked))
        #expect(offers(runtime).copy && !offers(runtime).cut, "a locked box copies and is never cut")
        canvas.tapped(at: centre(of: note))
        #expect(offers(runtime).copy && offers(runtime).cut, "a note")
        canvas.tapped(at: centre(of: image))
        #expect(offers(runtime).copy && offers(runtime).cut, "an image")
        canvas.tapped(at: centre(of: link))
        #expect(offers(runtime).copy && offers(runtime).cut, "a link")
        _ = runtime.retireAll()
    }

    @Test("Copy reports the selection and leaves it; Cut reports it and then deletes it as the selection's Delete does")
    func copyAndCutReport() throws {
        let reporter = RecordingReporter()
        let text = textLayer("words", x: 60, y: 600)
        let ink = strokeDrawing(strokes: 3)
        let (runtime, page, canvas, _) = try page(reporter, ink: ink, layers: [text])
        let chosen = Set(ink.strokes.prefix(2).map(\.id))
        canvas.selectStrokes(chosen)

        runtime.copy(nil)
        #expect(reporter.copies.count == 1)
        #expect(reporter.copies.first?.page == page)
        #expect(reporter.copies.first?.selection == .strokes(chosen))
        #expect(reporter.inkChanges.isEmpty, "a copy changes nothing")
        if case .strokes = canvas.phase {} else { Issue.record("the selection stays up after a copy: \(canvas.phase)") }

        var copiesWhenTheInkMoved: Int?
        reporter.onInkChanged = { _, _ in copiesWhenTheInkMoved = reporter.copies.count }
        runtime.cut(nil)
        #expect(copiesWhenTheInkMoved == 2, "the copy is reported before the delete")
        #expect(reporter.copies.last?.selection == .strokes(chosen))
        #expect(reporter.inkChanges.last?.ink.strokes.map(\.id) == [ink.strokes[2].id], "the cut strokes are gone")
        if case .idle = canvas.phase {} else { Issue.record("a cut takes the selection down: \(canvas.phase)") }

        canvas.tapped(at: centre(of: text))
        runtime.cut(nil)
        #expect(Array(reporter.sequence.suffix(2)) == ["copyRequested", "layerDeleteRequested"])
        #expect(reporter.copies.last?.selection == .layer(text.id))
        #expect(reporter.deletes.last?.layer == text.id)
        _ = runtime.retireAll()
    }

    // MARK: - Paste

    @Test("Paste is offered when the pasteboard holds strokes, an image or text, and only on a page with a canvas and no tool use open")
    func pasteFollowsThePasteboard() throws {
        let reporter = RecordingReporter()
        let (runtime, _, canvas, board) = try page(reporter, tool: .pen(testPen))
        board.items = []
        #expect(!offers(runtime).paste, "an empty pasteboard")
        #expect(runtime.canvasEditActions().isEmpty)
        board.string = "words"
        #expect(offers(runtime).paste, "text")
        #expect(runtime.canvasEditActions().map(\.title) == ["Paste"])
        let nativePaste = UICommand(title: "Paste", action: paste)
        let suggested = UIMenu(options: .displayInline, children: [nativePaste])
        #expect(runtime.canvasEditActions(suggested: [suggested]).first === nativePaste)
        board.items = []
        board.image = UIGraphicsImageRenderer(size: CGSize(width: 4, height: 4)).image { _ in }
        #expect(offers(runtime).paste, "an image")
        board.setItems([[Clipboard.strokesType: Data([1, 2, 3])]], options: [:])
        #expect(offers(runtime).paste, "strokes copied here")
        board.setItems([["com.example.unknown": Data([1])]], options: [:])
        #expect(!offers(runtime).paste, "a kind nothing here places")

        board.string = "words"
        penDown(on: canvas)
        #expect(!offers(runtime).paste, "a stroke in flight")
        #expect(runtime.canvasEditActions().isEmpty)
        penUp(on: canvas)
        #expect(offers(runtime).paste)

        runtime.apply(CanvasEnvironment(tool: .text(.body, .leading), theme: .macaron, appearance: .light))
        canvas.tapped(at: CGPoint(x: 400, y: 600))
        #expect(canvas.isOpeningTextBox)
        #expect(!offers(runtime).paste, "a box still opening")
        #expect(runtime.canvasEditActions().isEmpty)
        _ = runtime.retireAll()
    }

    @Test("A page with no canvas offers nothing")
    func aPlaceholderOffersNothing() throws {
        let reporter = RecordingReporter()
        let board = UIPasteboard.withUniqueName()
        boards.append(board)
        board.string = "words"
        let runtime = PagedCanvasController(reporter: reporter, environment: testEnvironment, pasteboard: board)
        host(runtime)
        let pages = descriptors(1)
        runtime.setPages(pages, seq: StructureSeq(1), answering: nil)
        runtime.installContent(.placeholder(id: pages[0].id, faults: [.pageFileUnreadable("refused by the test")]))
        #expect(runtime.canvases.isEmpty)
        let offered = offers(runtime)
        #expect(!offered.copy && !offered.cut && !offered.paste)
        runtime.paste(nil)
        #expect(reporter.pastes.isEmpty)
        _ = runtime.retireAll()
    }

    @Test("Paste reports the middle of the part of the page on screen, kept on the page")
    func pasteLandsInTheMiddleOfWhatIsShown() throws {
        let reporter = RecordingReporter()
        let (runtime, page, canvas, board) = try page(reporter)
        board.string = "words"
        let letter = PageGeometry.letter

        runtime.paste(nil)
        let whole = try #require(reporter.pastes.last)
        #expect(whole.page == page)
        #expect(abs(whole.point.x - letter.width / 2) < 0.5 && abs(whole.point.y - letter.height / 2) < 0.5,
                "at fit the whole page shows, so its middle: \(whole.point)")

        runtime.view.layoutIfNeeded()
        canvas.view.layoutIfNeeded()
        let zoom = canvas.scrollView.minimumZoomScale * 2
        #expect(zoom > 2, "the fit is the page's, laid out in the window")
        canvas.scrollView.setZoomScale(zoom, animated: false)
        canvas.scrollView.setContentOffset(.zero, animated: false)
        canvas.view.layoutIfNeeded()
        runtime.paste(nil)
        let corner = try #require(reporter.pastes.last?.point)
        let shown = runtime.view.bounds.size
        #expect(abs(corner.x - Double(shown.width / zoom / 2)) < 0.5 && abs(corner.y - Double(shown.height / zoom / 2)) < 0.5,
                "zoomed on the top left, the middle of what shows: \(corner)")

        canvas.scrollView.setContentOffset(CGPoint(x: -5000, y: -5000), animated: false)
        runtime.paste(nil)
        let sprung = try #require(reporter.pastes.last?.point)
        #expect(sprung == PagePoint(x: 0, y: 0), "a page sprung off screen takes the paste at its nearest corner: \(sprung)")
        _ = runtime.retireAll()
    }

    @Test("Paste goes in a loop drawn round bare paper while it is on the screen, and never on what a loop took")
    func pasteLandsInTheLoop() throws {
        let reporter = RecordingReporter()
        let image = imageLayer(x: 100, y: 200)
        let (runtime, _, canvas, board) = try page(reporter, layers: [image])
        board.string = "words"
        canvas.finishLasso(.rectangle, through: [CGPoint(x: 400, y: 600), CGPoint(x: 500, y: 700)])
        #expect(canvas.selection == nil, "round bare paper")
        canvas.performSelectionAction(.paste)
        #expect(reporter.pastes.last?.point == PagePoint(x: 450, y: 650))
        // Off the page's edge, the middle of what is on it.
        canvas.finishLasso(.rectangle, through: [CGPoint(x: 500, y: 700), CGPoint(x: PageGeometry.letter.width + 50, y: 740)])
        runtime.paste(nil)
        #expect(reporter.pastes.last?.point == PagePoint(x: (500 + PageGeometry.letter.width) / 2, y: 720))

        let middle = PagePoint(x: PageGeometry.letter.width / 2, y: PageGeometry.letter.height / 2)
        func isMiddle(_ point: PagePoint?) -> Bool { point.map { abs($0.x - middle.x) < 0.5 && abs($0.y - middle.y) < 0.5 } ?? false }
        canvas.finishLasso(.rectangle, through: [CGPoint(x: 90, y: 190), CGPoint(x: 230, y: 290)])
        #expect(canvas.selection != nil)
        canvas.performSelectionAction(.paste)
        #expect(isMiddle(reporter.pastes.last?.point), "it would lie on the photo")

        canvas.finishLasso(.rectangle, through: [CGPoint(x: 400, y: 600), CGPoint(x: 500, y: 700)])
        canvas.view.layoutIfNeeded()
        canvas.scrollView.setZoomScale(canvas.scrollView.minimumZoomScale * 3, animated: false)
        canvas.scrollView.setContentOffset(.zero, animated: false)
        canvas.view.layoutIfNeeded()
        runtime.paste(nil)
        let shown = try #require(reporter.pastes.last?.point)
        #expect(shown.x < 300 && shown.y < 400, "a loop scrolled away has no say: \(shown)")
        _ = runtime.retireAll()
    }

    @Test("Paste from the edit menu lands at the tap it came up from, and the next one doesn't")
    func pasteLandsAtTheTap() throws {
        let reporter = RecordingReporter()
        let (runtime, _, canvas, board) = try page(reporter)
        board.string = "words"
        runtime.view.layoutIfNeeded()
        let spot = canvas.pageView.convert(CGPoint(x: 120, y: 640), to: runtime.view)
        runtime.showCanvasEditMenu(at: spot)
        runtime.paste(nil)
        let tapped = try #require(reporter.pastes.last?.point)
        #expect(abs(tapped.x - 120) < 0.5 && abs(tapped.y - 640) < 0.5)
        let gone = Leaving()
        runtime.editMenuInteraction(
            UIEditMenuInteraction(delegate: nil), willDismissMenuFor: UIEditMenuConfiguration(identifier: nil, sourcePoint: spot), animator: gone
        )
        runtime.paste(nil)
        #expect(reporter.pastes.last?.point == tapped, "the row's own command may come as the menu goes")
        gone.completions.forEach { $0() }
        runtime.paste(nil)
        let next = try #require(reporter.pastes.last?.point)
        #expect(abs(next.y - PageGeometry.letter.height / 2) < 0.5)
        _ = runtime.retireAll()
    }

    private final class Leaving: NSObject, UIEditMenuInteractionAnimating {
        var completions: [() -> Void] = []
        func addAnimations(_ animations: @escaping () -> Void) {}
        func addCompletion(_ completion: @escaping () -> Void) { completions.append(completion) }
    }

    @Test("A page zoomed under the chrome takes the paste in the part clear of it")
    func pasteLandsClearOfTheChrome() throws {
        let reporter = RecordingReporter()
        let (runtime, _, canvas, board) = try page(reporter)
        board.string = "words"
        let top: CGFloat = 120
        runtime.setChromeInsets(UIEdgeInsets(top: top, left: 0, bottom: 0, right: 0))
        runtime.view.layoutIfNeeded()
        canvas.view.layoutIfNeeded()

        let zoom = canvas.scrollView.minimumZoomScale * 2
        canvas.scrollView.setZoomScale(zoom, animated: false)
        canvas.scrollView.setContentOffset(.zero, animated: false)
        canvas.view.layoutIfNeeded()
        runtime.paste(nil)
        let point = try #require(reporter.pastes.last?.point)
        let shown = runtime.view.bounds.size
        #expect(abs(point.x - Double(shown.width / zoom / 2)) < 0.5,
                "across, the middle of what shows: \(point)")
        #expect(abs(point.y - Double((top + shown.height) / zoom / 2)) < 0.5,
                "down, the middle of what shows below the chrome, not under it: \(point)")
        _ = runtime.retireAll()
    }
}
