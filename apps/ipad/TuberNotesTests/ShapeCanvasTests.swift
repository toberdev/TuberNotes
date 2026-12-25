import CoreGraphics
import Foundation
import Testing
@testable import TNCanvas
@testable import TNFormat
@testable import TNModel
@testable import TNRender
import UIKit

@MainActor
private func box(
    _ x: Double, _ y: Double, _ width: Double = 160, _ height: Double = 80, form: ShapeForm = .rounded, fill: RGBA8? = ShapeLayer.fills[0].color,
    text: String? = nil, locked: Bool = false, raised: Int64 = 5_000
) -> Layer {
    let shape = Layer(
        id: LayerID(), transform: .unitSquare(to: PageRect(x: x, y: y, width: width, height: height)),
        payload: .shape(ShapeLayer(width: width, height: height, form: form, fill: fill, border: ShapeLayer.lines[0].color)), locked: locked, raised: raised
    )
    return text.flatMap { shape.holding(words($0)) } ?? shape
}

private func words(_ string: String) -> TextLayer {
    TextLayer(rect: PageRect(x: 0, y: 0, width: 100, height: 20), runs: [TextRun(string: string, style: ShapeLayer.words(from: .body))], alignment: .center)
}

private func arrow(_ from: ArrowEnd, _ to: ArrowEnd, _ look: ArrowLook = ArrowLook(), raised: Int64 = 6_000) -> Layer {
    Layer(id: LayerID(), transform: .identity, payload: .arrow(ArrowLayer(from: from, to: to, look)), raised: raised)
}

private func at(_ x: Double, _ y: Double) -> ArrowEnd { ArrowEnd(at: PagePoint(x: x, y: y)) }

/// Shapes and arrows on a hosted canvas: what a tap and a loop take, what the
/// dots and the corners do, and what follows what.
@Suite("Canvas: shapes and arrows")
@MainActor
final class ShapeCanvasTests: HostingSuite {
    private func bar(_ canvas: PageCanvasController) -> [String] { canvas.selectionBar?.buttons.compactMap(\.accessibilityLabel) ?? [] }

    /// A drag of what is selected from one point of the page to another, by
    /// way of the middle between the two.
    private func drag(_ canvas: PageCanvasController, from: CGPoint, to: CGPoint, lets: Bool = true) throws {
        let frame = try #require(selectionFrame(on: canvas)), host = canvas.overlayView
        frame.layoutIfNeeded()
        var last = from
        frame.beginDrag(at: frame.convert(from, from: host), toward: CGPoint(x: to.x - from.x, y: to.y - from.y))
        for next in [CGPoint(x: (from.x + to.x) / 2, y: (from.y + to.y) / 2), to] {
            let a = frame.convert(last, from: host), b = frame.convert(next, from: host)
            frame.continueDrag(to: b, by: CGPoint(x: b.x - a.x, y: b.y - a.y))
            last = next
        }
        if lets { frame.endDrag() }
    }

    // MARK: Taking one

    @Test("A tap takes a shape by its color or its edge, what an open one's middle shows before it, and an arrow by its line, never by the box round that")
    func taps() throws {
        let reporter = RecordingReporter(), under = imageLayer(x: 120, y: 120, width: 60, height: 30), open = box(100, 100, fill: nil), filled = box(100, 300)
        let line = arrow(at(300, 100), at(500, 300))
        let (runtime, _, canvas) = try livePage(reporter, layers: [under, open, filled, line])
        runtime.view.layoutIfNeeded()
        canvas.tapped(at: CGPoint(x: 150, y: 135))
        #expect(canvas.selection == .layer(under.id))
        canvas.tapped(at: CGPoint(x: 230, y: 140))
        #expect(canvas.selection == .layer(open.id), "with nothing else there, its middle is it")
        canvas.tapped(at: CGPoint(x: 103, y: 150))
        #expect(canvas.selection == .layer(open.id))
        canvas.tapped(at: CGPoint(x: 180, y: 340))
        #expect(canvas.selection == .layer(filled.id))
        let offered = bar(canvas)
        #expect(offered == ["Add text", "Duplicate", "Lock", "Delete", "More"])
        canvas.tapped(at: CGPoint(x: 404, y: 200))
        #expect(canvas.selection == .layer(line.id))
        canvas.tapped(at: CGPoint(x: 470, y: 130))
        #expect(canvas.selection == nil, "in the box round the arrow, and nowhere near it")
        _ = runtime.retireAll()
    }

    @Test("With a pen a finger picks up a filled shape and an arrow, the Pencil writes over either, and the middle of an open one is the page")
    func withAPen() throws {
        let reporter = RecordingReporter(), filled = box(100, 100), open = box(100, 300, fill: nil)
        let (runtime, _, canvas) = try livePage(reporter, layers: [filled, open], tool: testEnvironment.tool)
        canvas.tapped(at: CGPoint(x: 180, y: 140), withFinger: true)
        #expect(canvas.selection == .layer(filled.id) && selectionFrame(on: canvas)?.takesInk?() == true)
        penDown(on: canvas, at: CGPoint(x: 180, y: 140))
        penUp(on: canvas, at: CGPoint(x: 200, y: 140), t: 0.05)
        #expect(canvas.selection == nil && reporter.inkChanges.last?.ink.strokes.last?.hold == nil, "what is written on one is the page's")
        canvas.tapped(at: CGPoint(x: 180, y: 340), withFinger: true)
        #expect(canvas.selection == nil)
        _ = runtime.retireAll()
    }

    @Test("A loop in a shape is about what is in it, and takes the shape when that is nothing, or when it goes round it or over its edge; an arrow by its line")
    func loops() throws {
        let reporter = RecordingReporter(), shape = box(100, 100), line = arrow(at(300, 100), at(500, 300)), ink = TestLine.across(140, from: 130, to: 200)
        let (runtime, page, canvas) = try livePage(reporter, layers: [shape, line], tool: .lasso(.rectangle))
        runtime.restoreInk(on: page, Ink(strokes: [ink]), seq: InkSeq(2))
        func loop(_ x: Double, _ y: Double, _ toX: Double, _ toY: Double) { canvas.finishLasso(.rectangle, through: [CGPoint(x: x, y: y), CGPoint(x: toX, y: toY)]) }
        loop(120, 125, 210, 155)
        #expect(canvas.selection?.strokeIDs == [ink.id] && canvas.selection?.layerIDs == [])
        loop(215, 110, 250, 170)
        #expect(canvas.selection?.layerIDs == [shape.id])
        loop(80, 80, 280, 200)
        #expect(canvas.selection?.strokeIDs == [ink.id] && canvas.selection?.layerIDs == [shape.id])
        loop(90, 110, 115, 130)
        #expect(canvas.selection?.layerIDs == [shape.id])
        loop(440, 110, 490, 160)
        #expect(canvas.selection?.isEmpty ?? true, "the empty corner of its box: \(String(describing: canvas.selection))")
        loop(380, 180, 420, 220)
        #expect(canvas.selection?.layerIDs == [line.id])
        _ = runtime.retireAll()
    }

    @Test("The card is told of one shape or arrow at rest, by a tap or a loop, where it is, and that it is gone, and of nothing else")
    func theCard() throws {
        let reporter = RecordingReporter(), shape = box(100, 100), line = arrow(at(300, 200), at(500, 300)), image = imageLayer(x: 100, y: 400)
        let (runtime, page, canvas) = try livePage(reporter, layers: [shape, line, image])
        canvas.tapped(at: centre(of: shape))
        #expect(reporter.styled.last??.layer == shape && reporter.styled.last??.isLow == false)
        canvas.tapped(at: CGPoint(x: 400, y: 250))
        #expect(reporter.styled.last??.layer == line)
        canvas.tapped(at: centre(of: image))
        #expect(reporter.styled.last! == nil)
        canvas.finishLasso(.rectangle, through: [CGPoint(x: 80, y: 80), CGPoint(x: 280, y: 190)])
        #expect(reporter.styled.last??.layer == shape)
        let count = reporter.styled.count
        let red = try #require(shape.changed(.fill(ShapeLayer.fills[4].color)))
        canvas.setLayers([red, line, image])
        canvas.tapped(at: centre(of: shape))
        #expect(reporter.styled.last??.layer == red && reporter.styled.count > count)
        canvas.setLayers([red.withLock(true), line, image])
        #expect(reporter.styled.last! == nil, "locked, it is not changed")
        _ = (runtime.retireAll(), page)
    }

    @Test("One stroke round a box offers to be one, and becomes what is selected; two strokes and a line do not")
    func outOfInk() throws {
        let reporter = RecordingReporter()
        var points = (0..<20).map { CGPoint(x: 100 + 8 * Double($0), y: 100) }
        points += (0..<20).map { CGPoint(x: 260, y: 100 + 5 * Double($0)) }
        points += (0..<20).map { CGPoint(x: 260 - 8 * Double($0), y: 200) }
        points += (0...20).map { CGPoint(x: 100, y: 200 - 5 * Double($0)) }
        let drawn = InkStroke.drawn(testPen, through: points)
        let line = TestLine.across(140, from: 130, to: 200)
        let (runtime, page, canvas) = try livePage(reporter, layers: [], tool: .lasso(.rectangle))
        runtime.restoreInk(on: page, Ink(strokes: [drawn, line]), seq: InkSeq(2))
        func loop(_ x: Double, _ y: Double, _ toX: Double, _ toY: Double) { canvas.finishLasso(.rectangle, through: [CGPoint(x: x, y: y), CGPoint(x: toX, y: toY)]) }
        loop(80, 80, 280, 220)
        #expect(canvas.selectionBar?.offer.toShape == false)
        loop(120, 130, 210, 150)
        #expect(canvas.selection?.strokeIDs == [line.id] && canvas.selectionBar?.offer.toShape == false)
        runtime.restoreInk(on: page, Ink(strokes: [drawn]), seq: InkSeq(3))
        loop(80, 80, 280, 220)
        #expect(canvas.selectionBar?.offer.toShape == true)
        let made = try #require(drawn.asShape(scale: 1))
        reporter.onSelectionEdited = { _, _, edit in
            guard case .toShape = edit else { return .refused(reason: "another") }
            runtime.restoreInk(on: page, Ink(), seq: InkSeq(4))
            return .accepted(.layer(made.id))
        }
        canvas.performSelectionAction(.toShape)
        canvas.setLayers([made])
        #expect(canvas.selection == .layer(made.id) && reporter.styled.last??.layer == made)
        _ = runtime.retireAll()
    }

    // MARK: Dots and corners

    @Test("From a dot an arrow is drawn: onto the nearest side of the shape it is let go on, and loose anywhere else; a touch that slipped draws none")
    func drawing() throws {
        let reporter = RecordingReporter(), a = box(100, 100), b = box(400, 300)
        let (runtime, _, canvas) = try livePage(reporter, layers: [a, b])
        runtime.apply(CanvasEnvironment(tool: .lasso(.freehand), theme: .macaron, appearance: .light, arrows: ArrowLook(route: .curved)))
        canvas.tapped(at: centre(of: a))
        try drag(canvas, from: CGPoint(x: 262, y: 141), to: CGPoint(x: 410, y: 335))
        #expect(reporter.arrows == [.new(ArrowLayer(from: ArrowEnd(on: .right, of: a)!, to: ArrowEnd(on: .left, of: b)!, ArrowLook(route: .curved)))])
        #expect(reporter.transforms.isEmpty && canvas.overlayView.layer.sublayers?.contains { $0 is CAShapeLayer } == true, "it is there until the page has it")
        let made = Layer(id: try #require(reporter.arrowMade), transform: .identity, payload: .arrow(ArrowLayer(from: ArrowEnd(on: .right, of: a)!, to: ArrowEnd(on: .left, of: b)!, ArrowLook())), raised: 7_000)
        canvas.setLayers([a, b, made])
        #expect(canvas.selection == .layer(made.id), "and then it is what is selected")

        canvas.tapped(at: centre(of: a))
        try drag(canvas, from: CGPoint(x: 180, y: 180), to: CGPoint(x: 182, y: 400))
        guard case .new(let loose)? = reporter.arrows.last else { Issue.record("none was drawn"); return }
        #expect(loose.from.hold?.side == .bottom && loose.to == at(180, 400) || loose.to == at(182, 400))
        canvas.setLayers([a, b, made])
        canvas.tapped(at: centre(of: a))
        try drag(canvas, from: CGPoint(x: 262, y: 140), to: CGPoint(x: 270, y: 142))
        #expect(reporter.arrows.count == 2 && canvas.selection == .layer(a.id))
        // Back on itself is nowhere to go, and is let go loose in it.
        try drag(canvas, from: CGPoint(x: 262, y: 140), to: CGPoint(x: 180, y: 140))
        if case .new(let back)? = reporter.arrows.last, reporter.arrows.count == 3 { #expect(back.to.hold == nil) }
        _ = runtime.retireAll()
    }

    @Test("An arrow's end is pulled off a shape and onto another; pulled by its line it moves only with both ends loose")
    func pulling() throws {
        let reporter = RecordingReporter(), a = box(100, 100), b = box(400, 300)
        let line = arrow(ArrowEnd(on: .right, of: a)!, at(500, 120)), loose = arrow(at(100, 500), at(300, 500))
        let (runtime, _, canvas) = try livePage(reporter, layers: [a, b, line, loose])
        canvas.tapped(at: CGPoint(x: 380, y: 130))
        #expect(canvas.selection == .layer(line.id))
        try drag(canvas, from: CGPoint(x: 498, y: 122), to: CGPoint(x: 482, y: 296))
        #expect(reporter.arrows == [.end(line.id, .to, ArrowEnd(on: .top, of: b)!)])
        try drag(canvas, from: CGPoint(x: 380, y: 130), to: CGPoint(x: 380, y: 200))
        #expect(reporter.moves.isEmpty && reporter.arrows.count == 1, "it goes where its shape goes")
        canvas.setLayers([a, b, line, loose])
        canvas.tapped(at: CGPoint(x: 200, y: 502))
        try drag(canvas, from: CGPoint(x: 200, y: 500), to: CGPoint(x: 230, y: 560))
        let moved = try #require(reporter.moves.last)
        #expect(moved.layer == loose.id && abs(moved.origin.x - loose.placement.tx - 30) < 6 && abs(moved.origin.y - loose.placement.ty - 60) < 6)
        _ = runtime.retireAll()
    }

    @Test("A corner reshapes a shape either way at once, no shorter than its words, the corner opposite fixed; a square is easy to make")
    func corners() throws {
        let reporter = RecordingReporter(), shape = box(100, 100, text: "Citric acid cycle")
        let (runtime, _, canvas) = try livePage(reporter, layers: [shape])
        canvas.tapped(at: centre(of: shape))
        let frame = try #require(selectionFrame(on: canvas))
        #expect(frame.grips.count == 5)
        try drag(canvas, from: CGPoint(x: 260, y: 180), to: CGPoint(x: 360, y: 200))
        var last = try #require(reporter.transforms.last?.transform)
        #expect(abs(last.a - 260) < 1e-6 && abs(last.d - 100) < 1e-6 && last.tx == 100 && last.ty == 100)
        canvas.setLayers([try #require(shape.reshaped(to: last))])
        try drag(canvas, from: CGPoint(x: 100, y: 100), to: CGPoint(x: 290, y: 195))
        last = try #require(reporter.transforms.last?.transform)
        #expect(abs(last.tx + last.a - 360) < 1e-6 && abs(last.ty + last.d - 200) < 1e-6 && last.d > 60, "its words need three lines: \(last)")
        let plain = box(100, 400, 100, 60)
        canvas.setLayers([plain])
        canvas.tapped(at: centre(of: plain))
        try drag(canvas, from: CGPoint(x: 200, y: 460), to: CGPoint(x: 240, y: 538))
        last = try #require(reporter.transforms.last?.transform)
        #expect(abs(last.a - last.d) < 1e-6 && abs(last.a - 140) < 1e-6)
        _ = runtime.retireAll()
    }

    @Test("Every dot, corner and end is a finger's width to the touch, on a small shape too, and its middle still moves it")
    func targets() throws {
        let reporter = RecordingReporter(), small = box(300, 300, 40, 40), line = arrow(at(100, 500), at(300, 500))
        let (runtime, _, canvas) = try livePage(reporter, layers: [small, line])
        canvas.tapped(at: centre(of: small))
        let held = try #require(selectionFrame(on: canvas)), zoom = held.zoom
        for unit in [(0.5, 0.0), (1.0, 0.5), (0.5, 1.0), (0.0, 0.5), (0.0, 0.0), (1.0, 1.0)] {
            let out = CGPoint(x: 40 * unit.0 + (unit.0 - 0.5) * 60 / zoom, y: 40 * unit.1 + (unit.1 - 0.5) * 60 / zoom)
            #expect(held.takes(out, within: .finger), "\(unit)")
        }
        try drag(canvas, from: CGPoint(x: 320, y: 320), to: CGPoint(x: 420, y: 330))
        #expect(reporter.transforms.count == 1 && reporter.arrows.isEmpty)
        canvas.setLayers([small, line])
        canvas.tapped(at: CGPoint(x: 200, y: 500))
        let round = try #require(selectionFrame(on: canvas))
        #expect(round.grips.count == 2 && round.takes(round.convert(CGPoint(x: 100 - 30 / zoom, y: 500), from: canvas.overlayView), within: .finger))
        _ = runtime.retireAll()
    }

    // MARK: Following

    @Test("While a shape is dragged its arrow is drawn following it, and the drawing goes when the page has it or the drag is refused")
    func following() async throws {
        let reporter = RecordingReporter(), a = box(100, 100), b = box(400, 300, raised: 5_001), line = arrow(ArrowEnd(on: .right, of: a)!, ArrowEnd(on: .left, of: b)!)
        let (runtime, page, canvas) = try livePage(reporter, layers: [a, b, line])
        canvas.tapped(at: centre(of: a))
        let renderer = Renderer(assets: NoAssets()), asked = try #require(reporter.movingLayersRequests.last)
        let moving = try #require(await renderer.movingLayers(
            [a.id], without: [line.id], geometry: .letter, paper: .drawn(.blank), layers: [a, b, line], scale: 2, appearance: .light, notes: 1
        ))
        runtime.installMovingLayers(moving, on: page, answering: asked.request)
        func drawn() -> [CAShapeLayer] { canvas.overlayView.layer.sublayers?.compactMap { $0 as? CAShapeLayer }.filter { $0.strokeColor != nil && $0.lineWidth == ShapeLayer.weight } ?? [] }
        #expect(drawn().isEmpty)
        try drag(canvas, from: centre(of: a), to: CGPoint(x: 180, y: 600), lets: false)
        let path = try #require(drawn().first?.path)
        #expect(path.boundingBoxOfPath.maxY > 580 && path.boundingBoxOfPath.minX > 255)
        reporter.transformOutcome = .refused(reason: "no")
        selectionFrame(on: canvas)?.endDrag()
        #expect(drawn().isEmpty)
        _ = runtime.retireAll()
    }

    private struct NoAssets: AssetReading {
        func readAsset(_ ref: AssetRef) async throws(FormatFault) -> Data { throw .invalidWrite("none") }
    }

    // MARK: Typing

    @Test("Words are typed in the middle of a shape and grow it when they reach its edge, and about the middle of an arrow; the text tool types in any box")
    func typing() throws {
        let reporter = RecordingReporter(), shape = box(100, 100, text: "Glucose"), open = box(100, 300, fill: nil)
        let (runtime, page, canvas) = try livePage(reporter, layers: [shape, open])
        canvas.tapped(at: centre(of: shape))
        #expect(bar(canvas).first == "Edit text")
        canvas.performSelectionAction(.type)
        #expect(reporter.textEditRequests.map(\.layer) == [shape.id] && canvas.selection == nil && reporter.styled.last! == nil)
        runtime.beginTextEditing(on: page, try #require(TextEditStart(shape, typing: nil)))
        guard case .editing(_, let view) = canvas.phase else { Issue.record("not typing"); return }
        #expect(abs(view.frame.midY - 40) < 0.6 && view.frame.width == 144 && view.subviews.allSatisfy { !($0 is TextGrip) || $0.isHidden })
        view.insertText("\n\nand\n\nmore")
        let grown = reporter.rooms.reduce(80) { $0 + $1.distance }
        #expect(grown > 90 && abs(view.frame.midY - grown / 2) < 1 && view.frame.height <= grown, "\(grown) \(view.frame)")
        canvas.tapped(at: CGPoint(x: 560, y: 760))
        runtime.endTextEditing(on: page, layer: shape.id)

        runtime.apply(CanvasEnvironment(tool: .text(.body, .leading), theme: .macaron, appearance: .light))
        canvas.tapped(at: CGPoint(x: 180, y: 340))
        #expect(reporter.textEditRequests.last?.layer == open.id && reporter.textBoxRequests.isEmpty)
        let line = arrow(at(100, 500), at(300, 500))
        runtime.beginTextEditing(on: page, try #require(TextEditStart(line, typing: nil)))
        guard case .editing(_, let on) = canvas.phase else { Issue.record("not typing"); return }
        on.insertText("no oxygen")
        let middle = on.convert(CGPoint(x: on.bounds.midX, y: on.bounds.midY), to: canvas.overlayView)
        #expect(hypot(middle.x - 200, middle.y - 500) < 1)
        _ = runtime.retireAll()
    }

    // MARK: Drawn while it is pulled

    @Test("A shape being pulled is drawn at the size it has, its border as heavy as ever")
    func pulled() throws {
        let shape = box(100, 100), wide = try #require(shape.reshaped(to: .unitSquare(to: PageRect(x: 100, y: 100, width: 480, height: 80))))
        for layer in [shape, wide] {
            let (image, rect) = try #require(ShapeDrawing.picture(of: layer, appearance: .light, scale: 2))
            #expect(abs(Double(image.width) - 2 * rect.width) < 1.5 && abs(rect.width - layer.placement.a - 4) < 1)
            let border = (0..<16).filter { pixel(image, x: $0, y: image.height / 2).r < 0x80 && pixel(image, x: $0, y: image.height / 2).a > 0x80 }.count
            #expect(border == 4, "2 points at 2 pixels each: \(border)")
        }
    }

    // MARK: The card's room

    @Test("The page can be scrolled clear of a card at its foot or its head, and is not moved as one comes; it goes back when the card has gone and no hand is on it", arguments: [true, false])
    func cardRoom(isPaged: Bool) async throws {
        let reporter = RecordingReporter(), scrolling = isPaged ? PageScrolling.builtIn : PageScrolling(direction: .vertical, turning: .continuous)
        let runtime = hosted(reporter, scrolling: scrolling), pages = descriptors(1), shape = box(100, 100)
        runtime.setPages(pages, seq: StructureSeq(1), answering: nil)
        runtime.apply(CanvasEnvironment(tool: .lasso(.freehand), theme: .macaron, appearance: .light, scrolling: scrolling))
        installBlank(pages[0].id, on: runtime, layers: [shape])
        runtime.view.layoutIfNeeded()
        let canvas = try #require(runtime.canvases[pages[0].id]), scroll = isPaged ? canvas.scrollView : runtime.scrollView
        /// Where the page's top and its foot are on the glass.
        func ends() -> (top: CGFloat, foot: CGFloat) {
            let rect = runtime.view.convert(canvas.pageView.bounds, from: canvas.pageView)
            return (rect.minY, rect.maxY)
        }
        func low() -> CGFloat { scroll.contentSize.height + scroll.contentInset.bottom - scroll.bounds.height }
        let height = runtime.view.bounds.height, rest = scroll.contentOffset, at = ends()

        runtime.setCardCover(UIEdgeInsets(top: 0, left: 0, bottom: 260, right: 0))
        #expect(scroll.contentOffset == rest, "nothing moves")
        scroll.contentOffset.y = low()
        runtime.view.layoutIfNeeded()
        #expect(ends().foot <= height - 259, "the last of the page is over it: \(ends())")
        let up = scroll.contentOffset

        // Put down by the start of a loop, it stays where it is under the
        // Pencil, and goes back once that has left.
        penDown(on: canvas)
        runtime.setCardCover(.zero)
        try await Task.sleep(for: .seconds(PagedCanvasController.coverPause * 2))
        #expect(scroll.contentOffset == up)
        penMoves(on: canvas, through: [CGPoint(x: 130, y: 320), CGPoint(x: 100, y: 340)])
        penUp(on: canvas, at: CGPoint(x: 100, y: 300))
        try await waitUntil { abs(scroll.contentOffset.y - rest.y) < 1 }
        #expect(abs(ends().top - at.top) < 1)

        // The same at its head, where it rests no lower.
        runtime.setCardCover(UIEdgeInsets(top: 300, left: 0, bottom: 0, right: 0))
        #expect(abs(scroll.contentOffset.y - rest.y) < 1)
        scroll.contentOffset.y = -scroll.contentInset.top
        runtime.view.layoutIfNeeded()
        #expect(ends().top >= 299, "the first of the page is under it: \(ends())")
        // Gone to the foot, there is room at both ends until it has settled.
        runtime.setCardCover(UIEdgeInsets(top: 0, left: 0, bottom: 260, right: 0))
        #expect(ends().top >= 299)
        try await waitUntil { abs(scroll.contentOffset.y - rest.y) < 1 }
        #expect(low() > scroll.contentOffset.y + 100)
        runtime.setCardCover(.zero)
        try await waitUntil { abs(low() - rest.y) < 1 || low() < rest.y }
        #expect(abs(ends().top - at.top) < 1)
        _ = runtime.retireAll()
    }

    @Test("Where the card is decides nothing about where it goes, and the shape's toolbar keeps clear of it")
    func cardStays() async throws {
        let reporter = RecordingReporter(), shape = box(200, 440)
        let (runtime, _, canvas) = try livePage(reporter, layers: [shape])
        runtime.view.layoutIfNeeded()
        canvas.tapped(at: centre(of: shape))
        let told = try #require(reporter.styled.last ?? nil), count = reporter.styled.count
        for cover in [UIEdgeInsets(top: 0, left: 0, bottom: 300, right: 0), UIEdgeInsets(top: 360, left: 0, bottom: 0, right: 0), .zero] {
            runtime.setCardCover(cover)
            canvas.setLayers([shape])
            #expect(reporter.styled.count == count && reporter.styled.last == .some(told))
            guard cover != .zero, let bar = canvas.selectionBar, !bar.isHidden else { continue }
            let clear = CGRect(x: 0, y: cover.top, width: runtime.view.bounds.width, height: runtime.view.bounds.height - cover.top - cover.bottom)
            #expect(clear.contains(bar.convert(bar.bounds, to: runtime.view)), "\(cover): \(bar.frame)")
        }
        _ = runtime.retireAll()
    }
}

private func pixel(_ image: CGImage, x: Int, y: Int) -> (r: UInt8, g: UInt8, b: UInt8, a: UInt8) {
    let data = image.dataProvider!.data! as Data, offset = y * image.bytesPerRow + x * 4
    return (data[offset], data[offset + 1], data[offset + 2], data[offset + 3])
}

private enum TestLine {
    static func across(_ y: Double, from x: Double, to end: Double) -> InkStroke {
        InkStroke.drawn(testPen, through: (0...20).map { CGPoint(x: x + (end - x) * Double($0) / 20, y: y) }).renewed(at: 6_000)
    }
}

private extension CanvasSelection {
    var isEmpty: Bool { strokeIDs.isEmpty && layerIDs.isEmpty }
}
