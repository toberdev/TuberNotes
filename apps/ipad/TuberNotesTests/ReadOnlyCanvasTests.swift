import CoreGraphics
import Testing
@testable import TNCanvas
@testable import TNModel
@testable import TuberNotes
import UIKit

/// A canvas told its notebook is open to read only: what moves the pages,
/// what a tap does, and what is not there any more.
@Suite("Canvas runtime: read only")
@MainActor
final class ReadOnlyCanvasTests: HostingSuite {
    private func environment(
        _ tool: CanvasTool, isReading: Bool = true, double: FingerDoubleTapEffect = .typeHere
    ) -> CanvasEnvironment {
        var taps = FingerTaps.builtIn
        taps.double = double
        return CanvasEnvironment(tool: tool, theme: .slate, appearance: .light, fingerTaps: taps, tipHolds: true, isReading: isReading)
    }

    private let tools: [CanvasTool] = [
        .pen(testPen), .bucket(.black), .eraser(CanvasEraser(.stroke, diameter: 30)), .lasso(.freehand), .text(.body, .leading), .tape(TapeLayer.colors[0]),
    ]

    private func live(_ reporter: RecordingReporter, layers: [Layer] = [], _ environment: CanvasEnvironment) throws -> (PagedCanvasController, PageCanvasController) {
        let runtime = hosted(reporter)
        let pages = descriptors(1)
        runtime.setPages(pages, seq: StructureSeq(1), answering: nil)
        runtime.installContent(.editable(id: pages[0].id, ink: strokeDrawing(strokes: 2), layers: layers, composite: nil, inkSeq: InkSeq(1)))
        runtime.apply(environment)
        return (runtime, try #require(runtime.canvases[pages[0].id]))
    }

    private func ink(of canvas: PageCanvasController) throws -> InkInputRecognizer {
        try #require(canvas.scrollView.gestureRecognizers?.compactMap { $0 as? InkInputRecognizer }.first)
    }

    private let pencil = NSNumber(value: UITouch.TouchType.pencil.rawValue)

    @Test("The Pencil makes no ink and moves the pages, whatever the tool, and is the tool's again after")
    func thePencilScrolls() throws {
        for tool in tools {
            let reporter = RecordingReporter()
            let (runtime, canvas) = try live(reporter, environment(tool, isReading: false))
            let drew = try ink(of: canvas).isEnabled
            #expect(!runtime.scrollView.panGestureRecognizer.allowedTouchTypes.contains(pencil))
            runtime.apply(environment(tool))
            #expect(try !ink(of: canvas).isEnabled)
            #expect(runtime.scrollView.panGestureRecognizer.allowedTouchTypes.contains(pencil))
            #expect(canvas.scrollView.panGestureRecognizer.minimumNumberOfTouches == 1)
            #expect(CanvasTouches.navigating(isReading: true).contains(pencil) && !CanvasTouches.navigating(isReading: false).contains(pencil))
            // Another tool taken meanwhile is only held.
            runtime.apply(environment(.pen(testPen)))
            #expect(try !ink(of: canvas).isEnabled)
            runtime.apply(environment(tool))
            runtime.apply(environment(tool, isReading: false))
            #expect(try ink(of: canvas).isEnabled == drew)
            #expect(!runtime.scrollView.panGestureRecognizer.allowedTouchTypes.contains(pencil))
            _ = runtime.retireAll()
        }
    }

    @Test("A canvas built while it is on is one more to read")
    func builtReading() throws {
        let reporter = RecordingReporter()
        let runtime = hosted(reporter)
        runtime.apply(environment(.pen(testPen)))
        let pages = descriptors(3)
        runtime.setPages(pages, seq: StructureSeq(1), answering: nil)
        for page in pages { installBlank(page.id, on: runtime) }
        #expect(!runtime.canvases.isEmpty)
        for canvas in runtime.canvases.values {
            #expect(canvas.isReading)
            #expect(try !ink(of: canvas).isEnabled)
        }
        _ = runtime.retireAll()
    }

    @Test("A tap opens a link, a finger's or the Pencil's, and picks up, types in and ticks nothing", arguments: [true, false])
    func taps(withFinger: Bool) throws {
        let image = imageLayer(x: 100, y: 200), link = linkLayer(x: 300, y: 500), words = textLayer("words", x: 60, y: 600)
        for tool in tools {
            let reporter = RecordingReporter()
            let (runtime, canvas) = try live(reporter, layers: [image, link, words], environment(tool))
            for layer in [image, words] {
                canvas.tapped(at: centre(of: layer), withFinger: withFinger)
                canvas.doubleTapped(at: centre(of: layer))
                canvas.pressImage(at: centre(of: layer))
            }
            canvas.tapped(at: CGPoint(x: 500, y: 100), withFinger: withFinger)
            canvas.doubleTapped(at: CGPoint(x: 500, y: 100))
            guard case .idle = canvas.phase else { Issue.record("\(tool) picked something up"); return }
            #expect(reporter.links.isEmpty && reporter.textBoxRequests.isEmpty && reporter.textEditRequests.isEmpty && reporter.ticks.isEmpty)
            canvas.tapped(at: centre(of: link), withFinger: withFinger)
            #expect(reporter.links.map(\.layer) == [link.id])
            #expect(reporter.inkChanges.isEmpty && reporter.nothingToFill.isEmpty && !canvas.isStrokeInFlight)
            _ = runtime.retireAll()
        }
    }

    @Test("A tap lifts a strip of tape and puts it back, a finger's or the Pencil's, whatever tool was in hand, and nothing picks one up", arguments: [true, false])
    func tapes(withFinger: Bool) throws {
        let strip = Layer(
            id: LayerID(), transform: .unitSquare(to: PageRect(x: 100, y: 200, width: 200, height: 40)),
            payload: .tape(TapeLayer(color: TapeLayer.colors[0])), raised: 5_000
        )
        for tool in tools {
            let reporter = RecordingReporter()
            let (runtime, canvas) = try live(reporter, layers: [strip], environment(tool, double: .fitPage))
            canvas.tapped(at: centre(of: strip), withFinger: withFinger)
            #expect(reporter.tapesFlipped.map(\.isLifted) == [true], "\(tool)")
            canvas.tapped(at: centre(of: strip), withFinger: withFinger)
            #expect(reporter.tapesFlipped.map(\.isLifted) == [true, false])
            canvas.pressImage(at: centre(of: strip))
            guard case .idle = canvas.phase else { Issue.record("\(tool) picked it up"); return }
            canvas.liftTapes(true)
            #expect(reporter.tapesFlipped.last?.layers == [strip.id] && reporter.tapesLaid.isEmpty && reporter.inkChanges.isEmpty)
            _ = runtime.retireAll()
        }
    }

    @Test("A sticky note is only looked at: it isn't picked up, typed on, folded or opened", arguments: [true, false])
    func stickies(withFinger: Bool) throws {
        let words = TextLayer(rect: StickyNote.column(on: 168), runs: [TextRun(string: "milk", style: .body)], alignment: .leading)
        func note(_ y: Double, isFolded: Bool) -> Layer {
            Layer(
                id: LayerID(), transform: .unitSquare(to: PageRect(x: 100, y: y, width: 168, height: 156)),
                payload: .sticky(StickyNote(width: 168, height: 156, color: StickyNote.colors[0], text: words, isFolded: isFolded)), raised: 5_000
            )
        }
        for tool in tools {
            let reporter = RecordingReporter()
            let (runtime, canvas) = try live(reporter, layers: [note(100, isFolded: false), note(400, isFolded: true)], environment(tool))
            for y in [180.0, 415] {
                let place = CGPoint(x: 180, y: y)
                canvas.tapped(at: place, withFinger: withFinger)
                canvas.doubleTapped(at: place)
                canvas.pressImage(at: place)
            }
            guard case .idle = canvas.phase else { Issue.record("\(tool) picked something up"); return }
            #expect(canvas.overlayView.subviews.isEmpty)
            _ = runtime.retireAll()
            #expect(reporter.folds.isEmpty && reporter.textBoxRequests.isEmpty && reporter.textEditRequests.isEmpty && reporter.inkChanges.isEmpty)
        }
    }

    @Test("A table is only looked at: it isn't picked up, typed in or written in", arguments: [true, false])
    func tables(withFinger: Bool) throws {
        let table = Layer(
            id: LayerID(), transform: .translation(x: 100, y: 100), payload: .table(.new(rows: 3, columns: 3, room: 500)), raised: 5_000
        )
        for tool in tools {
            let reporter = RecordingReporter()
            let (runtime, canvas) = try live(reporter, layers: [table], environment(tool))
            for place in [CGPoint(x: 180, y: 180), CGPoint(x: 180, y: 95)] {
                canvas.tapped(at: place, withFinger: withFinger)
                canvas.doubleTapped(at: place)
                canvas.pressImage(at: place)
            }
            guard case .idle = canvas.phase else { Issue.record("\(tool) picked it up"); return }
            #expect(canvas.overlayView.subviews.isEmpty)
            _ = runtime.retireAll()
            #expect(reporter.tableEdits.isEmpty && reporter.cellsTyped.isEmpty && reporter.textBoxRequests.isEmpty && reporter.inkChanges.isEmpty)
        }
    }

    @Test("A shape and an arrow are only looked at: neither is picked up or typed in, and no card comes up", arguments: [true, false])
    func shapes(withFinger: Bool) throws {
        let shape = Layer(
            id: LayerID(), transform: .unitSquare(to: PageRect(x: 100, y: 100, width: 160, height: 80)),
            payload: .shape(ShapeLayer(width: 160, height: 80, form: .rounded, fill: ShapeLayer.fills[0].color, border: ShapeLayer.lines[0].color)), raised: 5_000
        )
        let arrow = Layer(id: LayerID(), transform: .identity, payload: .arrow(ArrowLayer(
            from: ArrowEnd(on: .bottom, of: shape)!, to: ArrowEnd(at: PagePoint(x: 180, y: 400)), ArrowLook()
        )), raised: 5_001)
        for tool in tools {
            let reporter = RecordingReporter()
            let (runtime, canvas) = try live(reporter, layers: [shape, arrow], environment(tool))
            for y in [140.0, 300] {
                let place = CGPoint(x: 180, y: y)
                canvas.tapped(at: place, withFinger: withFinger)
                canvas.doubleTapped(at: place)
                canvas.pressImage(at: place)
            }
            guard case .idle = canvas.phase else { Issue.record("\(tool) picked something up"); return }
            #expect(canvas.overlayView.subviews.isEmpty)
            _ = runtime.retireAll()
            #expect(reporter.styled.allSatisfy { $0 == nil } && reporter.arrows.isEmpty && reporter.textBoxRequests.isEmpty && reporter.textEditRequests.isEmpty)
        }
    }

    @Test("A link in a PDF opens under the Pencil too, and a hold on it asks first")
    func pdfLinks() throws {
        let reporter = RecordingReporter()
        let (runtime, canvas) = try live(reporter, environment(.lasso(.freehand)))
        let place = PDFPlace(asset: AssetRef(id: AssetID(), format: .pdf), page: 0)
        let site = PageLinkTarget.address(try #require(WebAddress("https://example.com")))
        runtime.setLinks(PageLinks(paper: place, links: [place: [PDFLink(areas: [CGRect(x: 0.25, y: 0.1, width: 0.25, height: 0.1)], target: site)]]), on: canvas.pageID)
        let on = CGPoint(x: 612 * 0.375, y: 792 * 0.15)
        canvas.tapped(at: on)
        canvas.pressImage(at: on)
        #expect(reporter.touches.map(\.touch) == [.tap, .hold])
        _ = runtime.retireAll()
    }

    @Test("A double tap fits the page where that is what it does")
    func fits() throws {
        let reporter = RecordingReporter()
        let (runtime, canvas) = try live(reporter, environment(.lasso(.freehand), double: .fitPage))
        canvas.view.layoutIfNeeded()
        let fit = canvas.scrollView.zoomScale
        canvas.scrollView.setZoomScale(fit * 3, animated: false)
        canvas.doubleTapped(at: CGPoint(x: 300, y: 300))
        #expect(abs(canvas.scrollView.zoomScale - fit) < 0.0001)
        _ = runtime.retireAll()
    }

    @Test("What was selected is put down as it comes on, and the box being typed in is committed")
    func putsDown() throws {
        let image = imageLayer(x: 100, y: 200)
        let reporter = RecordingReporter()
        let (runtime, canvas) = try live(reporter, layers: [image], environment(.lasso(.freehand), isReading: false))
        canvas.tapped(at: centre(of: image))
        #expect(selectionFrame(on: canvas) != nil)
        runtime.apply(environment(.lasso(.freehand)))
        guard case .idle = canvas.phase else { Issue.record("still selected"); return }

        runtime.apply(environment(.text(.body, .leading), isReading: false))
        let words = textLayer("words", x: 60, y: 600)
        canvas.setLayers([image, words])
        canvas.tapped(at: centre(of: words))
        guard case .text(let text) = words.payload else { return }
        runtime.beginTextEditing(on: canvas.pageID, TextEditStart(layer: words.id, text: text))
        #expect(reporter.textEditsEnded.isEmpty)
        runtime.apply(environment(.text(.body, .leading)))
        #expect(reporter.textEditsEnded.map(\.layer) == [words.id])
        _ = runtime.retireAll()
    }

    @Test("No key, menu or tap of two or three fingers edits, and the Pencil held still does nothing")
    func menus() throws {
        let board = UIPasteboard.withUniqueName()
        defer { UIPasteboard.remove(withName: board.name) }
        board.string = "words"
        let reporter = RecordingReporter()
        let runtime = PagedCanvasController(reporter: reporter, environment: testEnvironment, pasteboard: board)
        host(runtime)
        let pages = descriptors(1)
        runtime.setPages(pages, seq: StructureSeq(1), answering: nil)
        installBlank(pages[0].id, on: runtime)
        let paste = #selector(UIResponderStandardEditActions.paste(_:))
        runtime.apply(environment(.pen(testPen), isReading: false))
        // Another test's text field may be typing, and the canvas leaves it be.
        runtime.becomeFirstResponder()
        #expect(runtime.canPerformAction(paste, withSender: nil) && !runtime.canvasEditActions().isEmpty)
        let undoTap = try #require(runtime.view.gestureRecognizers?.first { $0 is TwoFingerTapRecognizer })
        let tipHold = try #require(runtime.view.gestureRecognizers?.first { $0 is TipHoldRecognizer })
        #expect(undoTap.isEnabled && tipHold.isEnabled)
        runtime.apply(environment(.pen(testPen)))
        #expect(!runtime.canPerformAction(paste, withSender: nil) && runtime.canvasEditActions().isEmpty)
        #expect((runtime.keyCommands ?? []).isEmpty)
        #expect(!undoTap.isEnabled && !tipHold.isEnabled)
        runtime.paste(nil)
        runtime.cut(nil)
        runtime.delete(nil)
        #expect(reporter.pastes.isEmpty && reporter.copies.isEmpty && reporter.deletes.isEmpty && reporter.undoRequests == 0)
        _ = runtime.retireAll()
    }
}
