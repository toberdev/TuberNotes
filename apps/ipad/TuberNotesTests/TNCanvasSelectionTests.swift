import CoreGraphics
import Testing
@testable import TNCanvas
@testable import TNModel
import UIKit

/// Objects on a hosted canvas: what a tap hits, the frame the lasso raises,
/// and the one report each move, delete or lock makes.
@Suite("Canvas selection")
@MainActor
final class TNCanvasSelectionTests: HostingSuite {
    @Test("Hit-testing by each layer's placement: topmost wins, a link is nothing, paper is a box")
    func textHitTesting() {
        let a = textLayer("a", x: 0, y: 0, width: 100, height: 100)
        let b = textLayer("b", x: 50, y: 50, width: 100, height: 100)
        let link = linkLayer(x: 300, y: 300)
        let layers = [a, b, link]
        #expect(PageCanvasController.textHit(at: CGPoint(x: 10, y: 10), layers: layers) == .edit(a.id))
        #expect(PageCanvasController.textHit(at: CGPoint(x: 75, y: 75), layers: layers) == .edit(b.id))
        #expect(PageCanvasController.textHit(at: CGPoint(x: 310, y: 310), layers: layers) == nil)
        #expect(PageCanvasController.textHit(at: CGPoint(x: 500, y: 500), layers: layers) == .create(PagePoint(x: 500, y: 500)))
        #expect(PageCanvasController.linkHit(at: CGPoint(x: 310, y: 310), layers: layers) == link.id)
        #expect(PageCanvasController.linkHit(at: CGPoint(x: 10, y: 10), layers: layers) == nil)
    }

    @Test("A tap near a link's small label means it, one on something else beside it doesn't, and the lasso picks it up the same")
    func aLinkIsNoSmallTarget() throws {
        let reporter = RecordingReporter()
        let link = linkLayer(x: 100, y: 300), beside = imageLayer(x: 100, y: 200)
        let shown = CGRect(x: 0, y: 0, width: 1, height: 1).applying(link.placement.affine)
        #expect(shown.height == 20 && shown.width < 60, "small on the page: \(shown)")
        func hit(_ x: CGFloat, _ y: CGFloat) -> LayerID? { PageCanvasController.linkHit(at: CGPoint(x: x, y: y), layers: [beside, link], reach: 22) }
        #expect(hit(shown.midX, shown.midY) == link.id)
        #expect(hit(shown.midX, shown.maxY + 11) == link.id && hit(shown.midX, shown.maxY + 14) == nil, "44 points of it")
        #expect(hit(shown.maxX + 9, shown.midY) == link.id && hit(shown.maxX + 14, shown.midY) == nil, "and the words after it are not it")
        #expect(hit(110, 279) == nil)

        let (runtime, _, canvas) = try livePage(reporter, layers: [beside, link])
        canvas.tapped(at: CGPoint(x: shown.midX, y: shown.maxY + 4))
        #expect(selectionFrame(on: canvas)?.layerID == link.id)
        #expect(selectionFrame(on: canvas).map { abs($0.bounds.width - shown.width) < 0.01 } == true, "framed as it is seen")
        canvas.tapped(at: CGPoint(x: 110, y: 275))
        #expect(selectionFrame(on: canvas)?.layerID == beside.id, "what is under the finger first")
        _ = runtime.retireAll()
    }

    @Test("A loop round one photo offers what a tap on it does, and Ask, and each does the same; round two, or a locked one, it does not")
    func aLoopRoundOnePhoto() throws {
        let reporter = RecordingReporter()
        let image = imageLayer(x: 100, y: 200), other = imageLayer(x: 100, y: 400)
        let (runtime, _, canvas) = try livePage(reporter, layers: [image, other])
        func loop(_ from: CGPoint, _ to: CGPoint) { canvas.finishLasso(.rectangle, through: [from, to]) }
        func loopOne() { loop(CGPoint(x: 60, y: 160), CGPoint(x: 260, y: 320)) }
        func offered() -> [Bool] {
            canvas.showSelectionBar()
            let offer = canvas.selectionBar?.offer
            return [offer?.crop, offer?.removeBackground, offer?.lock].map { $0 == true }
        }
        loopOne()
        #expect(offered() == [true, true, true] && canvas.selectionBar?.offer.ask == true)
        canvas.performSelectionAction(.crop)
        #expect(reporter.cropRequests.map(\.layer) == [image.id] && selectionFrame(on: canvas)?.layerID == image.id)

        loopOne()
        canvas.performSelectionAction(.removeBackground)
        #expect(reporter.backgroundRemovalRequests.map(\.layer) == [image.id])

        loopOne()
        canvas.performSelectionAction(.resize)
        #expect(offered() == [true, true, true], "with handles round it too")
        canvas.performSelectionAction(.lock)
        #expect(reporter.locks.map(\.layer) == [image.id] && reporter.locks.first?.locked == true)

        loop(CGPoint(x: 60, y: 160), CGPoint(x: 260, y: 520))
        #expect(offered() == [false, false, false])
        _ = runtime.retireAll()
    }

    @Test("A tap on an image with the lasso raises one frame at the layer's placement")
    func lassoTapSelectsAnImage() throws {
        let reporter = RecordingReporter()
        let image = imageLayer(x: 100, y: 200)
        let (runtime, _, canvas) = try livePage(reporter, layers: [image])

        canvas.tapped(at: centre(of: image))
        guard case .selected(let layer, _) = canvas.phase else {
            Issue.record("phase is \(canvas.phase)")
            return
        }
        #expect(layer == image.id)
        let selection = try #require(selectionFrame(on: canvas))
        #expect(canvas.overlayView.subviews.filter { $0 is LayerSelectionView }.count == 1)
        #expect(selection.frame.origin == CGPoint(x: image.transform.tx, y: image.transform.ty))
        #expect(selection.bounds.size == CGSize(width: 120, height: 80))
        _ = runtime.retireAll()
    }

    @Test("Save as element asks with what is selected, from its menu and from the chrome; whether anything is selected is told as it changes")
    func savesAsElement() throws {
        let reporter = RecordingReporter(), axes = textLayer("Axes", x: 100, y: 100), cell = textLayer("Cell", x: 100, y: 300)
        let (runtime, page, canvas) = try livePage(reporter, layers: [axes, cell])
        runtime.requestElement(on: page)
        #expect(reporter.elementsAsked.isEmpty && reporter.selecting.isEmpty, "nothing is selected")
        canvas.tapped(at: centre(of: axes))
        #expect(reporter.selecting.last == true)
        canvas.performSelectionAction(.saveElement)
        canvas.finishLasso(.rectangle, through: [CGPoint(x: 80, y: 80), CGPoint(x: 400, y: 400)])
        runtime.requestElement(on: page)
        #expect(reporter.elementsAsked == [.layer(axes.id), .region([], [axes.id, cell.id])])
        #expect(canvas.selection != nil, "it stays selected")
        canvas.performSelectionAction(.deselect)
        #expect(reporter.selecting.last == false)
        _ = runtime.retireAll()
    }

    @Test("Make a card in the menu asks with what is selected, ink or a thing on the page or a strip of tape, and leaves it selected")
    func makesACard() throws {
        let reporter = RecordingReporter(), words = textLayer("Cell", x: 100, y: 100)
        let strip = Layer(id: LayerID(), transform: .unitSquare(to: PageRect(x: 100, y: 300, width: 200, height: 30)), payload: .tape(TapeLayer(color: TapeLayer.papers[0].color)))
        let (runtime, page, canvas) = try livePage(reporter, layers: [words, strip])
        for layer in [words, strip] {
            canvas.finishLasso(.rectangle, through: [CGPoint(x: 80, y: layer.id == words.id ? 80 : 280), CGPoint(x: 400, y: layer.id == words.id ? 200 : 360)])
            #expect(canvas.selection?.layerIDs == [layer.id])
            // From its own menu, and from the menu bar.
            if layer.id == words.id { canvas.performSelectionAction(.makeCard) } else { runtime.requestCard(on: page) }
            #expect(reporter.cardsAsked.last?.layerIDs == [layer.id] && canvas.selection != nil)
        }
        canvas.performSelectionAction(.deselect)
        canvas.performSelectionAction(.makeCard)
        runtime.requestCard(on: page)
        #expect(reporter.cardsAsked.count == 2, "nothing is selected")
        _ = runtime.retireAll()
    }

    @Test("A whole element put on the page is selected as one, and a point of the canvas is a place on the page under it or none")
    func placesAnElement() throws {
        let reporter = RecordingReporter(), words = textLayer("Cell", x: 100, y: 300)
        let (runtime, page, canvas) = try livePage(reporter, layers: [], tool: .pen(testPen))
        let line = InkStroke.drawn(testPen, through: [CGPoint(x: 100, y: 340), CGPoint(x: 200, y: 340)])
        runtime.restoreInk(on: page, Ink(strokes: [line]), seq: InkSeq(1))
        runtime.selectInserted(.region([line.id], [words.id]), on: page)
        canvas.setLayers([words])
        #expect(canvas.selection == .region([line.id], [words.id]) && canvas.selectionBar != nil)

        runtime.view.layoutIfNeeded()
        let there = canvas.pageView.convert(CGPoint(x: 200, y: 200), to: runtime.view)
        let spot = try #require(runtime.place(at: there))
        #expect(spot.page == page && abs(spot.point.x - 200) < 0.01 && abs(spot.point.y - 200) < 0.01)
        #expect(runtime.place(at: canvas.pageView.convert(CGPoint(x: -3, y: 200), to: runtime.view)) == nil)
        _ = runtime.retireAll()
    }

    @Test("What Insert put on the page is selected once its composite is here, with any tool, unless something else was done first")
    func insertedIsSelected() throws {
        let reporter = RecordingReporter()
        let (runtime, page, canvas) = try livePage(reporter, layers: [], tool: .pen(testPen))
        let date = textLayer("2026-12-22", x: 48, y: 48)
        runtime.selectInserted(.layer(date.id), on: page)
        #expect(selectionFrame(on: canvas) == nil, "not here yet")
        canvas.setLayers([date])
        #expect(selectionFrame(on: canvas)?.layerID == date.id)
        #expect(canvas.selectionBar != nil, "and what can be done with it")

        // Writing beside it puts it down, and is written.
        penDown(on: canvas, at: CGPoint(x: 300, y: 500))
        #expect(canvas.isStrokeInFlight)
        guard case .idle = canvas.phase else {
            Issue.record("phase is \(canvas.phase)")
            return
        }
        penMoves(on: canvas, through: [CGPoint(x: 340, y: 500), CGPoint(x: 380, y: 520)])
        canvas.toolEnded([penSample(CGPoint(x: 400, y: 520), t: 0.1)])
        #expect(reporter.inkChanges.last?.ink.strokes.count == 1, "the stroke that put it down is ink")

        // A stroke between the insert and its picture keeps the page.
        let late = textLayer("4:58 PM", x: 48, y: 90)
        runtime.selectInserted(.layer(late.id), on: page)
        penDown(on: canvas, at: CGPoint(x: 300, y: 600))
        canvas.setLayers([date, late])
        #expect(selectionFrame(on: canvas) == nil && canvas.isStrokeInFlight)
        canvas.toolEnded([penSample(CGPoint(x: 400, y: 620), t: 0.1)])
        canvas.setLayers([date, late])
        #expect(selectionFrame(on: canvas) == nil)
        _ = runtime.retireAll()
    }

    @Test("The part of a page on the screen is what the chrome leaves clear of it, and the whole page is back in view after Zoom to fit")
    func shownPartAndFit() throws {
        let reporter = RecordingReporter()
        let (runtime, page, canvas) = try livePage(reporter, layers: [], tool: .pen(testPen))
        canvas.view.layoutIfNeeded()
        runtime.setChromeInsets(UIEdgeInsets(top: 100, left: 0, bottom: 0, right: 0), toolbar: .zero)
        let whole = try #require(runtime.shownPart(of: page))
        #expect(abs(whole.width - PageGeometry.letter.width) < 1 && abs(whole.height - PageGeometry.letter.height) < 1, "at the fit, all of it: \(whole)")

        let fit = canvas.scrollView.zoomScale
        canvas.scrollView.setZoomScale(fit * 3, animated: false)
        let part = try #require(runtime.shownPart(of: page))
        #expect(part.width < PageGeometry.letter.width / 2 && part.height < PageGeometry.letter.height / 2)
        #expect(part.x >= 0 && part.y >= 0 && part.x + part.width <= PageGeometry.letter.width + 0.01)

        runtime.zoomToFit()
        #expect(abs(canvas.scrollView.zoomScale - fit) < 0.0001)
        #expect(runtime.shownPart(of: page) == whole)
        #expect(runtime.shownPart(of: PageID()) == nil)
        _ = runtime.retireAll()
    }

    @Test("A tap on a text box with the lasso raises the same frame, on its rect, and does not open it")
    func lassoSelectsATextBox() throws {
        let reporter = RecordingReporter()
        let box = textLayer("hi", x: 100, y: 200)
        let (runtime, _, canvas) = try livePage(reporter, layers: [box])

        canvas.tapped(at: centre(of: box))
        let selection = try #require(selectionFrame(on: canvas))
        #expect(selection.layerID == box.id)
        #expect(canvas.overlayView.subviews.filter { $0 is LayerSelectionView }.count == 1)
        #expect(selection.frame.origin == CGPoint(x: 100, y: 200))
        #expect(selection.bounds.size == CGSize(width: 200, height: 60))
        #expect(selection.menuActions().map(\.title) == ["Lock", "Delete"])
        #expect(reporter.textEditRequests.isEmpty)
        _ = runtime.retireAll()
    }

    @Test("A tap on a link with the lasso raises the same frame, on its label, and does not follow it")
    func lassoSelectsALink() throws {
        let reporter = RecordingReporter()
        let link = linkLayer(x: 100, y: 200)
        let (runtime, _, canvas) = try livePage(reporter, layers: [link])

        canvas.tapped(at: centre(of: link))
        let selection = try #require(selectionFrame(on: canvas))
        #expect(selection.layerID == link.id)
        #expect(selection.frame.origin == CGPoint(x: 100, y: 210))
        #expect(selection.bounds.size == CGSize(width: link.placement.a, height: 20))
        #expect(selection.menuActions().map(\.title) == ["Lock", "Delete"])
        #expect(reporter.links.isEmpty)
        _ = runtime.retireAll()
    }

    @Test("Dragging a text box reports its new origin once, at the end, and the composite that answers places the frame there")
    func draggingATextBoxReportsItsNewOrigin() throws {
        let reporter = RecordingReporter()
        let box = textLayer("hi", x: 100, y: 200)
        let (runtime, page, canvas) = try livePage(reporter, layers: [box])
        canvas.tapped(at: centre(of: box))
        let selection = try #require(selectionFrame(on: canvas))

        selection.beginDrag(at: CGPoint(x: 100, y: 30))
        selection.continueDrag(to: CGPoint(x: 130, y: 70), by: CGPoint(x: 30, y: 40))
        #expect(reporter.moves.isEmpty, "nothing is reported while the finger is down")
        selection.endDrag()

        #expect(reporter.moves.count == 1)
        let move = try #require(reporter.moves.first)
        #expect(move.page == page && move.layer == box.id)
        #expect(move.origin == PagePoint(x: 130, y: 240))
        #expect(reporter.transforms.isEmpty, "a rect-placed layer reports no transform")

        let moved = Layer(id: box.id, transform: .identity, payload: .text(TextLayer(
            rect: PageRect(x: 130, y: 240, width: 200, height: 60),
            runs: [TextRun(string: "hi", style: .body)], alignment: .leading
        )))
        canvas.setLayers([moved])
        #expect(selection.frame.origin == CGPoint(x: 130, y: 240))
        #expect(selection.bounds.size == CGSize(width: 200, height: 60))
        _ = runtime.retireAll()
    }

    @Test("A text box's or a link's frame has no handle and no knob, and a drag from its corner moves it whole")
    func rectPlacedSelectionsShowNoResizeHandles() throws {
        let reporter = RecordingReporter()
        let box = textLayer("hi", x: 100, y: 100), link = linkLayer(x: 100, y: 400), image = imageLayer(x: 300, y: 600)
        let (runtime, _, canvas) = try livePage(reporter, layers: [box, link, image])

        canvas.tapped(at: centre(of: image))
        #expect(selectionFrame(on: canvas)?.subviews.contains { !$0.isHidden } == true, "an image's frame has its handles")

        for layer in [box, link] {
            canvas.tapped(at: centre(of: layer))
            let selection = try #require(selectionFrame(on: canvas))
            #expect(selection.layerID == layer.id)
            canvas.view.layoutIfNeeded()
            #expect(selection.subviews.filter { !$0.isHidden }.isEmpty, "no handle, no knob")
            let size = selection.bounds.size
            #expect(!selection.point(inside: CGPoint(x: size.width + 5, y: size.height + 5), with: nil), "no corner handle")
            #expect(!selection.point(inside: CGPoint(x: size.width / 2, y: -31), with: nil), "no rotate knob")

            // The bottom-right corner, where an image's handle would scale it.
            selection.beginDrag(at: CGPoint(x: size.width, y: size.height))
            selection.continueDrag(to: CGPoint(x: size.width - 60, y: size.height - 40), by: CGPoint(x: -60, y: -40))
            selection.endDrag()
            let extents = selection.working.unitExtents
            #expect(extents.width == size.width && extents.height == size.height, "the size is kept")
            #expect(reporter.moves.last?.layer == layer.id)
            #expect(reporter.moves.last?.origin == PagePoint(x: layer.placement.tx - 60, y: layer.placement.ty - 40))
        }
        #expect(reporter.moves.count == 2)
        #expect(reporter.transforms.isEmpty)
        _ = runtime.retireAll()
    }

    @Test("The same tap with a pen selects nothing: a Pencil over a photo writes on it")
    func aPenSelectsNothing() throws {
        let reporter = RecordingReporter()
        let image = imageLayer(x: 100, y: 200)
        let (runtime, _, canvas) = try livePage(reporter, layers: [image], tool: .pen(testPen))

        canvas.tapped(at: centre(of: image))
        if case .idle = canvas.phase {} else { Issue.record("phase is \(canvas.phase)") }
        #expect(selectionFrame(on: canvas) == nil)
        _ = runtime.retireAll()
    }

    @Test("A tap on paper clears the selection; a tap on a second image replaces the frame")
    func tapsClearAndReplace() throws {
        let reporter = RecordingReporter()
        let first = imageLayer(x: 40, y: 40)
        let second = imageLayer(x: 300, y: 400)
        let (runtime, _, canvas) = try livePage(reporter, layers: [first, second])

        canvas.tapped(at: centre(of: first))
        #expect(selectionFrame(on: canvas)?.layerID == first.id)

        canvas.tapped(at: centre(of: second))
        #expect(canvas.overlayView.subviews.filter { $0 is LayerSelectionView }.count == 1)
        #expect(selectionFrame(on: canvas)?.layerID == second.id)

        canvas.tapped(at: CGPoint(x: 580, y: 760))
        if case .idle = canvas.phase {} else { Issue.record("phase is \(canvas.phase)") }
        #expect(selectionFrame(on: canvas) == nil)
        _ = runtime.retireAll()
    }

    @Test("A move reports the whole transform once, at the drag's end, and nothing before it")
    func aMoveReportsOnceAtTheEnd() throws {
        let reporter = RecordingReporter()
        let image = imageLayer(x: 100, y: 200)
        let (runtime, page, canvas) = try livePage(reporter, layers: [image])
        canvas.tapped(at: centre(of: image))
        let selection = try #require(selectionFrame(on: canvas))

        selection.beginDrag(at: CGPoint(x: 60, y: 40))
        selection.continueDrag(to: CGPoint(x: 90, y: 80), by: CGPoint(x: 30, y: 40))
        #expect(reporter.transforms.isEmpty, "nothing is reported while the finger is down")
        #expect(selection.working.tx == 130 && selection.working.ty == 240)

        selection.endDrag()
        #expect(reporter.transforms.count == 1)
        let reported = try #require(reporter.transforms.first)
        #expect(reported.page == page && reported.layer == image.id)
        #expect(reported.transform.tx == 130 && reported.transform.ty == 240)
        #expect(reported.transform.a == image.transform.a && reported.transform.d == image.transform.d)
        _ = runtime.retireAll()
    }

    @Test("A refusal puts the frame back where the notebook holds the layer")
    func aRefusalRestoresTheAcceptedPlacement() throws {
        let reporter = RecordingReporter()
        reporter.transformOutcome = .refused(reason: "off the page")
        let image = imageLayer(x: 100, y: 200)
        let (runtime, _, canvas) = try livePage(reporter, layers: [image])
        canvas.tapped(at: centre(of: image))
        let selection = try #require(selectionFrame(on: canvas))

        selection.beginDrag(at: CGPoint(x: 60, y: 40))
        selection.continueDrag(to: CGPoint(x: 60, y: 40), by: CGPoint(x: 200, y: 200))
        #expect(selection.working.tx == 300)
        selection.endDrag()
        #expect(selection.working == image.transform)
        #expect(selection.frame.origin == CGPoint(x: 100, y: 200))
        _ = runtime.retireAll()
    }

    @Test("A composite restates the frame, clears it when the layer is gone, and leaves a drag in flight alone")
    func setLayersRestatesTheFrame() throws {
        let reporter = RecordingReporter()
        let image = imageLayer(x: 100, y: 200)
        let (runtime, _, canvas) = try livePage(reporter, layers: [image])
        canvas.tapped(at: centre(of: image))
        let selection = try #require(selectionFrame(on: canvas))

        let moved = image.withTransform(.placing(sourceWidth: 120, sourceHeight: 80, at: (300, 500), scale: 1))
        canvas.setLayers([moved])
        #expect(selection.working.tx == 300 && selection.working.ty == 500)
        #expect(selection.frame.origin == CGPoint(x: 300, y: 500))

        selection.beginDrag(at: CGPoint(x: 60, y: 40))
        selection.continueDrag(to: CGPoint(x: 70, y: 40), by: CGPoint(x: 10, y: 0))
        canvas.setLayers([image])
        #expect(selection.accepted == image.transform, "the notebook's value is recorded")
        #expect(selection.working.tx == 310, "the drag is not interrupted")
        selection.endDrag()

        canvas.setLayers([])
        if case .idle = canvas.phase {} else { Issue.record("phase is \(canvas.phase)") }
        #expect(selectionFrame(on: canvas) == nil)
        _ = runtime.retireAll()
    }

    @Test("A corner scale is uniform and cannot take either extent below eight points")
    func aCornerScaleIsUniformAndFloored() throws {
        let reporter = RecordingReporter()
        let image = imageLayer(x: 100, y: 200)
        let (runtime, _, canvas) = try livePage(reporter, layers: [image])
        canvas.tapped(at: centre(of: image))
        let selection = try #require(selectionFrame(on: canvas))

        selection.scale(fromCorner: .bottomRight, to: CGPoint(x: 160, y: 240))
        let half = selection.working.unitExtents
        #expect(abs(half.width - 60) < 1e-9 && abs(half.height - 40) < 1e-9)
        #expect(abs(half.width / half.height - 1.5) < 1e-9, "the ratio is kept")
        #expect(selection.working.tx == 100 && selection.working.ty == 200, "the opposite corner stays")

        selection.scale(fromCorner: .bottomRight, to: CGPoint(x: 100, y: 200))
        let floored = selection.working.unitExtents
        #expect(floored.height >= LayerSelectionView.minimumExtent)
        #expect(abs(floored.width / floored.height - 1.5) < 1e-9)
        _ = runtime.retireAll()
    }

    @Test("Where the touch lands decides what the drag is, once, at its start")
    func theCornerDecidesTheDrag() throws {
        let reporter = RecordingReporter()
        let image = imageLayer(x: 100, y: 200)
        let (runtime, _, canvas) = try livePage(reporter, layers: [image])
        canvas.tapped(at: centre(of: image))
        let selection = try #require(selectionFrame(on: canvas))
        canvas.view.layoutIfNeeded()

        // The bottom-right corner of the bounds, which its handle straddles.
        selection.beginDrag(at: CGPoint(x: 120, y: 80))
        selection.continueDrag(to: CGPoint(x: 60, y: 40), by: CGPoint(x: -60, y: -40))
        let extents = selection.working.unitExtents
        #expect(abs(extents.width - 60) < 1e-9 && abs(extents.height - 40) < 1e-9, "a corner scales")
        #expect(selection.working.tx == 100 && selection.working.ty == 200)
        selection.endDrag()
        #expect(reporter.transforms.count == 1)
        _ = runtime.retireAll()
    }

    @Test("A quarter turn rotates about the centre and leaves it where it was")
    func aQuarterTurnKeepsTheCentre() throws {
        let reporter = RecordingReporter()
        let image = imageLayer(x: 100, y: 200)
        let (runtime, _, canvas) = try livePage(reporter, layers: [image])
        canvas.tapped(at: centre(of: image))
        let selection = try #require(selectionFrame(on: canvas))
        let before = selection.pageCentre

        selection.rotate(to: .pi / 2)
        #expect(selection.working.b > 0 && selection.working.c < 0)
        #expect(abs(selection.working.a) < 1e-9 && abs(selection.working.d) < 1e-9)
        #expect(abs(selection.pageCentre.x - before.x) < 1e-9)
        #expect(abs(selection.pageCentre.y - before.y) < 1e-9)
        let extents = selection.working.unitExtents
        #expect(abs(extents.width - 120) < 1e-9 && abs(extents.height - 80) < 1e-9)
        _ = runtime.retireAll()
    }

    @Test("A rotated image is hit by its own shape, not by the box around it")
    func aRotatedImageIsHitByItsOwnShape() throws {
        let reporter = RecordingReporter()
        let eighth = Double.pi / 4
        let turn = PageSpaceTransform(a: cos(eighth), b: sin(eighth), c: -sin(eighth), d: cos(eighth), tx: 0, ty: 0)
        let turned = Layer(
            id: LayerID(),
            transform: PageSpaceTransform.placing(sourceWidth: 120, sourceHeight: 80, at: (0, 0), scale: 1)
                .concatenating(turn)
                .concatenating(.translation(x: 300, y: 200)),
            payload: .image(ImageLayer(
                asset: AssetRef(id: AssetID(), format: .heic),
                naturalSize: PixelSize(width: 120, height: 80)
            ))
        )
        let (runtime, _, canvas) = try livePage(reporter, layers: [turned])

        canvas.tapped(at: centre(of: turned))
        #expect(selectionFrame(on: canvas)?.layerID == turned.id)

        // The top-left of the axis-aligned box around a diamond is outside
        // the diamond. A `CGRect.contains` would select here.
        let corners = [(0.0, 0.0), (1.0, 0.0), (0.0, 1.0), (1.0, 1.0)].map { turned.transform.apply(x: $0.0, y: $0.1) }
        let boxCorner = CGPoint(
            x: corners.map(\.x).min()! + 0.5,
            y: corners.map(\.y).min()! + 0.5
        )
        canvas.tapped(at: boxCorner)
        #expect(selectionFrame(on: canvas) == nil, "a point the box admits and the shape does not clears the selection")
        _ = runtime.retireAll()
    }

    @Test("The text tool takes the frame down, and so does retiring, which reports only its ink")
    func aToolChangeAndARetireDropTheFrame() throws {
        let reporter = RecordingReporter()
        let image = imageLayer(x: 100, y: 200)
        let (runtime, _, canvas) = try livePage(reporter, layers: [image])

        canvas.tapped(at: centre(of: image))
        #expect(selectionFrame(on: canvas) != nil)
        runtime.apply(CanvasEnvironment(tool: .text(.body, .leading), theme: .macaron, appearance: .light))
        if case .idle = canvas.phase {} else { Issue.record("phase is \(canvas.phase)") }
        #expect(selectionFrame(on: canvas) == nil)

        runtime.apply(CanvasEnvironment(tool: .lasso(.freehand), theme: .macaron, appearance: .light))
        canvas.tapped(at: centre(of: image))
        #expect(selectionFrame(on: canvas) != nil)
        _ = runtime.retireAll()
        #expect(reporter.transforms.isEmpty, "a selection is not a value, so a retire reports none of it")
        #expect(reporter.retired.count == 1)
    }

    @Test("Delete from the frame's menu is one report, and the frame waits for the composite")
    func deleteIsOneReport() throws {
        let reporter = RecordingReporter()
        let image = imageLayer(x: 100, y: 200)
        let (runtime, page, canvas) = try livePage(reporter, layers: [image])
        canvas.tapped(at: centre(of: image))
        let selection = try #require(selectionFrame(on: canvas))

        selection.deleteRequested()
        #expect(reporter.deletes.count == 1)
        #expect(reporter.deletes.first?.page == page && reporter.deletes.first?.layer == image.id)
        #expect(selectionFrame(on: canvas) != nil, "the frame stays until the composite without the layer lands")

        canvas.setLayers([])
        #expect(selectionFrame(on: canvas) == nil)
        _ = runtime.retireAll()
    }

    @Test("Lock from the frame's menu is one report; the composite that answers takes the handles down and the drag with them")
    func lockIsOneReportAndTheCompositeLocksTheFrame() throws {
        let reporter = RecordingReporter()
        let image = imageLayer(x: 100, y: 200)
        let (runtime, page, canvas) = try livePage(reporter, layers: [image])
        canvas.tapped(at: centre(of: image))
        let selection = try #require(selectionFrame(on: canvas))
        #expect(!selection.isLocked)
        #expect(selection.menuActions().map(\.title) == ["Crop", "Remove background", "Lock", "Delete"])
        selection.removeBackgroundRequested()
        #expect(reporter.backgroundRemovalRequests.first?.page == page)
        #expect(reporter.backgroundRemovalRequests.first?.layer == image.id)
        canvas.performSelectionAction(.crop)
        #expect(reporter.cropRequests.map(\.layer) == [image.id])

        selection.lockRequested(true)
        #expect(reporter.locks.count == 1)
        #expect(reporter.locks.first?.page == page && reporter.locks.first?.layer == image.id)
        #expect(reporter.locks.first?.locked == true)
        #expect(!selection.isLocked, "the frame waits for the composite, as it does for a delete")

        canvas.setLayers([image.withLock(true)])
        #expect(selection.isLocked)
        #expect(selectionFrame(on: canvas) === selection, "the same frame, restated")
        #expect(selection.menuActions().map(\.title) == ["Unlock"])
        selection.removeBackgroundRequested()
        #expect(reporter.backgroundRemovalRequests.count == 1)
        selection.cropRequested()
        #expect(reporter.cropRequests.count == 1)
        #expect(!selection.panRecognizer.isEnabled)
        canvas.view.layoutIfNeeded()
        #expect(!selection.point(inside: CGPoint(x: 60, y: -30), with: nil), "the knob is gone")
        #expect(selection.point(inside: CGPoint(x: 60, y: 40), with: nil), "the border still takes the tap that opens the menu")
        selection.beginDrag(at: CGPoint(x: 60, y: 40))
        selection.continueDrag(to: CGPoint(x: 90, y: 80), by: CGPoint(x: 30, y: 40))
        selection.endDrag()
        #expect(selection.working == image.transform, "a locked frame does not start a drag")
        #expect(reporter.transforms.isEmpty)

        selection.lockRequested(false)
        #expect(reporter.locks.count == 2 && reporter.locks.last?.locked == false)
        canvas.setLayers([image])
        #expect(!selection.isLocked)
        #expect(selection.menuActions().map(\.title) == ["Crop", "Remove background", "Lock", "Delete"])
        #expect(selection.panRecognizer.isEnabled)
        _ = runtime.retireAll()
    }

    @Test("A locked image ignores taps and loops, and a finger press offers only Unlock")
    func aLockedImageNeedsAPress() throws {
        let reporter = RecordingReporter()
        let image = imageLayer(x: 100, y: 200).withLock(true)
        let (runtime, _, canvas) = try livePage(reporter, layers: [image])

        canvas.tapped(at: centre(of: image))
        #expect(selectionFrame(on: canvas) == nil)
        canvas.finishLasso(.rectangle, through: [CGPoint(x: 50, y: 150), CGPoint(x: 250, y: 310)])
        #expect(selectionFrame(on: canvas) == nil)
        canvas.pressImage(at: centre(of: image))
        let selection = try #require(selectionFrame(on: canvas))
        #expect(selection.layerID == image.id)
        #expect(selection.isLocked)
        #expect(selection.menuActions().map(\.title) == ["Unlock"])
        #expect(!selection.panRecognizer.isEnabled)
        #expect(selection.frame.origin == CGPoint(x: 100, y: 200))
        _ = runtime.retireAll()
    }

    @Test("A finger tap can move an image with the pen active; a Pencil tap leaves it alone")
    func fingerTapLetsAnImageMove() throws {
        let reporter = RecordingReporter()
        let image = imageLayer(x: 100, y: 200)
        let (runtime, page, canvas) = try livePage(reporter, layers: [image], tool: .pen(testPen))
        defer { _ = runtime.retireAll() }

        canvas.tapped(at: centre(of: image))
        #expect(selectionFrame(on: canvas) == nil)
        canvas.tapped(at: centre(of: image), withFinger: true)
        let selection = try #require(selectionFrame(on: canvas))
        selection.beginDrag(at: CGPoint(x: 60, y: 40))
        selection.continueDrag(to: CGPoint(x: 90, y: 55), by: CGPoint(x: 30, y: 15))
        selection.endDrag()
        #expect(reporter.transforms.count == 1)
        #expect(reporter.transforms.first?.page == page && reporter.transforms.first?.layer == image.id)
    }

    @Test("A lasso selects all touched unlocked layers and ink without snapping to their bounds")
    func lassoLoopSelectsMixedContent() throws {
        let reporter = RecordingReporter()
        let image = imageLayer(x: 100, y: 200)
        let text = textLayer("Text", x: 155, y: 210, width: 180, height: 40)
        let locked = imageLayer(x: 100, y: 200).withLock(true)
        let (runtime, page, canvas) = try livePage(reporter, layers: [image, text, locked])
        defer { _ = runtime.retireAll() }
        let ink = Ink(strokes: strokeDrawing(strokes: 1).strokes.compactMap {
            $0.transformed(by: CGAffineTransform(translationX: 0, y: 170))
        })
        runtime.restoreInk(on: page, ink, seq: InkSeq(2))

        canvas.finishLasso(.rectangle, through: [CGPoint(x: 150, y: 205), CGPoint(x: 160, y: 216)])
        guard case .strokes(let region) = canvas.phase else { Issue.record("no lasso region"); return }
        #expect(region.layers == [image.id, text.id])
        #expect(region.strokes == Set(ink.strokes.map(\.id)))
        #expect(region.regionOnPage == CGRect(x: 150, y: 205, width: 10, height: 11))
        #expect(canvas.copyableSelection == .region(region.strokes, [image.id, text.id]))
    }

    @Test("Duplicate selects the copies in a box round what they draw, once their composite has landed, and Undo takes the box away")
    func duplicateSnapsToTheCopies() throws {
        let reporter = RecordingReporter()
        let image = imageLayer(x: 100, y: 200)
        let (runtime, page, canvas) = try livePage(reporter, layers: [image])
        defer { _ = runtime.retireAll() }
        let ink = strokeDrawing(strokes: 1)
        runtime.restoreInk(on: page, ink, seq: InkSeq(2))
        // A loop much larger than what it takes, so a box that fits shows.
        canvas.finishLasso(.rectangle, through: [CGPoint(x: 10, y: 10), CGPoint(x: 600, y: 500)])
        guard case .strokes(let region) = canvas.phase else { Issue.record("no lasso region"); return }

        var copies: (stroke: InkStroke, layer: Layer)?
        reporter.onSelectionEdited = { _, _, edit in
            guard case .duplicate(let offset) = edit,
                  let stroke = ink.strokes[0].transformed(by: offset.affine)?.renewed(at: 1), let layer = image.copied().moved(by: offset)
            else { return .refused(reason: "not a duplicate") }
            copies = (stroke, layer)
            runtime.restoreInk(on: page, Ink(strokes: ink.strokes + [stroke]), seq: InkSeq(3))
            return .accepted(.region([stroke.id], [layer.id]))
        }
        canvas.performSelectionAction(.duplicate)
        let made = try #require(copies)
        guard case .strokes(let waiting) = canvas.phase else { Issue.record("the originals were let go"); return }
        #expect(waiting === region, "the copied image is not on the page yet")

        canvas.setLayers([image, made.layer])
        guard case .strokes(let snapped) = canvas.phase else { Issue.record("no box round the copies"); return }
        #expect(snapped.selection == .region([made.stroke.id], [made.layer.id]))
        let content = made.stroke.bounds.union(LassoCoverage.path(of: made.layer).boundingBoxOfPath)
        #expect(snapped.outlineOnPage == nil)
        #expect(abs(snapped.boundsOnPage.minX - content.minX) < 0.001 && abs(snapped.boundsOnPage.maxX - content.maxX) < 0.001)
        #expect(abs(snapped.boundsOnPage.minY - content.minY) < 0.001 && abs(snapped.boundsOnPage.maxY - content.maxY) < 0.001)

        runtime.restoreInk(on: page, ink, seq: InkSeq(4))
        canvas.setLayers([image])
        guard case .idle = canvas.phase else { Issue.record("an empty box was left behind"); return }
    }

    @Test("Copies still on their way do not take the selection from what the person did next")
    func lateCopiesDoNotTakeTheSelection() throws {
        let reporter = RecordingReporter()
        let image = imageLayer(x: 100, y: 200)
        let (runtime, _, canvas) = try livePage(reporter, layers: [image])
        defer { _ = runtime.retireAll() }
        let copy = image.copied()
        reporter.onSelectionEdited = { _, _, _ in .accepted(.layer(copy.id)) }
        canvas.tapped(at: CGPoint(x: 150, y: 250))
        canvas.performSelectionAction(.duplicate)
        canvas.performSelectionAction(.deselect)
        canvas.setLayers([image, copy])
        guard case .idle = canvas.phase else { Issue.record("the copy took the selection"); return }
    }

    @Test("Resize frames what the lasso took; a corner scales ink and layers in one edit, and the frame stays for the next")
    func resizingALasso() throws {
        let reporter = RecordingReporter()
        let image = imageLayer(x: 100, y: 200)
        let (runtime, page, canvas) = try livePage(reporter, layers: [image])
        defer { _ = runtime.retireAll() }
        let ink = strokeDrawing(strokes: 1)
        runtime.restoreInk(on: page, ink, seq: InkSeq(2))
        canvas.finishLasso(.rectangle, through: [CGPoint(x: 5, y: 5), CGPoint(x: 600, y: 500)])
        canvas.performSelectionAction(.resize)
        guard case .resizing(let items, let frame) = canvas.phase else { Issue.record("no frame to resize by"); return }
        #expect(items.selection == .region([ink.strokes[0].id], [image.id]))
        let content = ink.strokes[0].bounds.union(LassoCoverage.path(of: image).boundingBoxOfPath)
        let box = CGRect(x: 0, y: 0, width: 1, height: 1).applying(frame.accepted.affine)
        #expect(box.insetBy(dx: LassoSelectionView.margin, dy: LassoSelectionView.margin).equalTo(content, within: 0.001))
        #expect(canvas.selectionBar != nil && canvas.copyableSelection == items.selection)

        var edits: [PageSpaceTransform] = []
        reporter.onSelectionEdited = { _, selection, edit in
            guard case .transform(let move) = edit else { return .refused(reason: "not a move") }
            edits.append(move)
            let moved = ink.strokes[0].transformed(by: move.affine)
            runtime.restoreInk(on: page, Ink(strokes: [moved ?? ink.strokes[0]]), seq: InkSeq(3))
            return .accepted(selection)
        }
        canvas.view.layoutIfNeeded()
        let corner = CGPoint(x: frame.bounds.maxX, y: frame.bounds.maxY)
        frame.beginDrag(at: corner)
        frame.continueDrag(to: CGPoint(x: corner.x / 2, y: corner.y / 2), by: CGPoint(x: -corner.x / 2, y: -corner.y / 2))
        #expect(edits.isEmpty && canvas.selectionBar == nil, "the page follows, and nothing is said until the lift")
        frame.endDrag()
        let move = try #require(edits.first)
        #expect(edits.count == 1)
        #expect(abs(move.a - 0.5) < 1e-6 && abs(move.d - 0.5) < 1e-6 && abs(move.b) < 1e-9)
        #expect(CGPoint(x: box.minX, y: box.minY).applying(move.affine).distance(to: box.origin) < 1e-6, "the far corner stays")
        guard case .resizing(let after, let same) = canvas.phase, same === frame else { Issue.record("the frame left"); return }
        #expect(frame.accepted == frame.working && canvas.selectionBar != nil)

        // The composite brings the layer where the edit put it, which is no
        // news; an Undo brings both back, and the frame goes round them.
        canvas.setLayers(after.layers)
        #expect(frame.accepted == frame.working)
        runtime.restoreInk(on: page, ink, seq: InkSeq(4))
        canvas.setLayers([image])
        let back = CGRect(x: 0, y: 0, width: 1, height: 1).applying(frame.accepted.affine)
        #expect(back.equalTo(box, within: 0.001))

        canvas.tapped(at: CGPoint(x: 550, y: 700))
        guard case .idle = canvas.phase else { Issue.record("a tap off the frame left it up"); return }
        #expect(canvas.selectionBar == nil)
    }

    @Test("A turn comes to rest upright within three degrees of it, and stays where the hand has it otherwise")
    func aTurnSettlesUpright() throws {
        let reporter = RecordingReporter()
        let image = imageLayer(x: 100, y: 200)
        let (runtime, _, canvas) = try livePage(reporter, layers: [image])
        defer { _ = runtime.retireAll() }
        canvas.tapped(at: centre(of: image))
        let frame = try #require(selectionFrame(on: canvas))
        canvas.view.layoutIfNeeded()
        var settled = 0
        frame.onSettled = { settled += 1 }
        for (degrees, expected) in [(20.0, 20.0), (88.5, 90), (91, 90), (95, 95), (1, 0)] {
            frame.adopt(image.transform)
            frame.layoutIfNeeded()
            let knob = CGPoint(x: frame.occupied.midX, y: frame.occupied.maxY - 10)
            frame.beginDrag(at: knob)
            let middle = CGPoint(x: frame.bounds.midX, y: frame.bounds.midY)
            let turn = CGAffineTransform(translationX: middle.x, y: middle.y).rotated(by: degrees * .pi / 180).translatedBy(x: -middle.x, y: -middle.y)
            frame.continueDrag(to: knob.applying(turn), by: .zero)
            #expect(abs(frame.rotation * 180 / .pi - expected) < 1e-6, "\(degrees) degrees came to \(frame.rotation * 180 / .pi)")
            frame.endDrag()
        }
        #expect(settled == 2, "a click for each turn that came upright from a slant")
    }

    @Test("Color hands over what the selection is in, and each color picked keeps the recolored strokes selected")
    func coloringKeepsTheSelection() throws {
        let reporter = RecordingReporter()
        let (runtime, page, canvas) = try livePage(reporter, layers: [])
        defer { _ = runtime.retireAll() }
        var ink = strokeDrawing(strokes: 2)
        runtime.restoreInk(on: page, ink, seq: InkSeq(2))
        canvas.selectStrokes(Set(ink.strokes.map(\.id)))
        guard case .strokes(let frame) = canvas.phase else { Issue.record("nothing selected"); return }
        canvas.performSelectionAction(.colors)
        let request = try #require(reporter.colorRequests.first)
        #expect(request.held.kept == [ink.strokes[0].pen.color] && !request.held.areHighlights)

        var seq = 3
        reporter.onSelectionEdited = { _, selection, edit in
            guard case .recolor(let color, _) = edit else { return .refused(reason: "not a color") }
            ink.strokes = ink.strokes.map { selection.strokeIDs.contains($0.id) ? $0.recolored(color) : $0 }
            runtime.restoreInk(on: page, ink, seq: InkSeq(UInt64(seq)))
            seq += 1
            return .accepted(.region(Set(ink.strokes.map(\.id)), []))
        }
        for color in [RGBA8(red: 200, green: 30, blue: 30, alpha: 255), RGBA8(red: 20, green: 90, blue: 200, alpha: 255)] {
            request.choose(SelectionColor(ink: color, highlight: color))
            guard case .strokes(let same) = canvas.phase, same === frame else { Issue.record("the box blinked"); return }
            #expect(same.strokes == Set(ink.strokes.map(\.id)))
            #expect(canvas.selectedColors.kept == [color] && canvas.selectionBar != nil)
        }

        // The tap that puts the menu or the choices away reaches the page
        // too, and only the next one is the page's.
        let menu = MenuButton()
        canvas.selectionBar?.menu(of: menu, isOut: true)
        canvas.tapped(at: CGPoint(x: 550, y: 700))
        guard case .strokes = canvas.phase else { Issue.record("closing the menu dropped the selection"); return }
        canvas.selectionBar?.menu(of: menu, isOut: false)
        let root = try #require(canvas.view.window?.rootViewController)
        root.present(UIViewController(), animated: false)
        canvas.tapped(at: CGPoint(x: 550, y: 700))
        guard case .strokes = canvas.phase else { Issue.record("putting the choices away dropped the selection"); return }
        root.dismiss(animated: false)
        canvas.tapped(at: CGPoint(x: 550, y: 700))
        if case .strokes = canvas.phase { Issue.record("the page never got its tap back") }
    }

    @Test("The toolbar's buttons follow what is selected, and a narrow window drops the ones More has")
    func theToolbarFollowsTheSelection() {
        func names(_ offer: SelectionBar.Offer, width: CGFloat = 600) -> [String] {
            let bar = SelectionBar(offer: offer, theme: .macaron, availableWidth: width) { _ in }
            #expect(bar.bounds.width <= width)
            return bar.buttons.compactMap(\.accessibilityLabel)
        }
        let ink = RGBA8(red: 0, green: 0, blue: 0, alpha: 255)
        let lasso = SelectionBar.Offer(subject: .items, ask: true, colors: [ink], resize: true, copy: true, cut: true)
        #expect(names(lasso) == ["Ask", "Color", "Resize", "Cut", "Duplicate", "Delete", "More"])
        #expect(names(lasso, width: 260) == ["Ask", "Color", "Resize", "Cut", "More"])
        #expect(names(SelectionBar.Offer(subject: .resizing, copy: true, cut: true)) == ["Cut", "Copy", "Duplicate", "Delete", "More"])
        #expect(names(SelectionBar.Offer(subject: .items, copy: true, cut: true)) == ["Cut", "Duplicate", "Delete", "More"])
        #expect(names(SelectionBar.Offer(subject: .nothing, paste: true)) == ["Paste", "Deselect"])
        #expect(names(SelectionBar.Offer(subject: .nothing, ask: true, paste: true)) == ["Ask", "Paste", "Deselect"])
        #expect(names(SelectionBar.Offer(subject: .note)) == ["Keep as text", "Dismiss"])
    }

    @Test("A dragged box lines up with the nearest edge or middle in reach, and a word counts as one thing")
    func liningUp() {
        let word = [CGRect(x: 300, y: 100, width: 10, height: 30), CGRect(x: 316, y: 110, width: 40, height: 20)]
        #expect(AlignmentGuides.words(of: word) == [CGRect(x: 300, y: 100, width: 56, height: 30)])
        #expect(AlignmentGuides.words(of: word + [CGRect(x: 400, y: 100, width: 2, height: 2)]).count == 1, "a dot is not one")

        let guides = AlignmentGuides(page: CGSize(width: 600, height: 800), items: [CGRect(x: 50, y: 500, width: 100, height: 60)], strokes: word)
        let near = guides.align(CGRect(x: 100, y: 97, width: 80, height: 60), within: 5)
        #expect(near.shift == CGVector(dx: 0, dy: 3))
        #expect(near.lines == [.init(from: CGPoint(x: 100, y: 100), to: CGPoint(x: 356, y: 100))])
        let page = guides.align(CGRect(x: 262, y: 300, width: 80, height: 40), within: 5)
        #expect(page.shift == CGVector(dx: -2, dy: 0), "the page's middle")
        let far = guides.align(CGRect(x: 200, y: 300, width: 80, height: 40), within: 5)
        #expect(far.shift == .zero && far.lines.isEmpty)
    }

    @Test("The selection bar waits for its menu to close before it leaves")
    func theBarOutlivesItsMenu() throws {
        let host = UIView()
        let bar = SelectionBar(offer: SelectionBar.Offer(subject: .items), theme: .macaron, availableWidth: 600) { _ in }
        host.addSubview(bar)
        let opener = MenuButton()
        bar.menu(of: opener, isOut: true)
        bar.dismiss()
        #expect(bar.isLeaving && bar.superview === host && !bar.isUserInteractionEnabled)
        #expect(!bar.hasLeft, "the menu's glass still has its button to close into")
        bar.menu(of: opener, isOut: false)
        #expect(bar.hasLeft)
    }

    @Test("Image side grips keep the opposite edge fixed and the rotate target extends past the visible knob")
    func imageSideGripsAndRotationTarget() throws {
        let reporter = RecordingReporter()
        let image = imageLayer(x: 100, y: 200)
        let (runtime, _, canvas) = try livePage(reporter, layers: [image])
        defer { _ = runtime.retireAll() }
        canvas.tapped(at: centre(of: image))
        let selection = try #require(selectionFrame(on: canvas))
        selection.setZoom(1)
        selection.layoutIfNeeded()

        #expect(selection.point(inside: CGPoint(x: 141, y: 40), with: nil), "44 points across, whatever is drawn")
        #expect(selection.point(inside: CGPoint(x: -14, y: -14), with: nil), "and at a corner")
        selection.beginDrag(at: CGPoint(x: 128, y: 40))
        selection.continueDrag(to: CGPoint(x: 158, y: 50), by: CGPoint(x: 30, y: 10))
        #expect(selection.working.unitExtents.width == 150)
        #expect(selection.working.unitExtents.height == 80)
        #expect(selection.working.tx == 100 && selection.working.ty == 200)
        selection.endDrag()
        selection.adopt(image.transform)
        selection.layoutIfNeeded()

        // A 24-point circle, and a finger 25 points from its middle has it.
        #expect(selection.point(inside: CGPoint(x: 60, y: 135), with: nil))
        let centre = selection.pageCentre
        selection.beginDrag(at: CGPoint(x: 60, y: 135))
        selection.continueDrag(to: CGPoint(x: 130, y: 90), by: CGPoint(x: 70, y: -45))
        #expect(abs(selection.rotation) > 0.5)
        #expect(abs(selection.pageCentre.x - centre.x) < 1e-9 && abs(selection.pageCentre.y - centre.y) < 1e-9)
        selection.endDrag()
        selection.layoutIfNeeded()
        selection.removeBackgroundRequested()
        let placement = try #require(reporter.backgroundRemovalRequests.last?.placement)
        #expect(abs(placement.b) > 1 && abs(placement.c) > 1)
        #expect(CGPoint.zero.applying(placement) == selection.convert(.zero as CGPoint, to: nil))
        #expect(CGPoint(x: 1, y: 1).applying(placement) == selection.convert(
            CGPoint(x: selection.bounds.maxX, y: selection.bounds.maxY), to: nil))
        selection.beginDrag(at: CGPoint(x: -80, y: 40))
        #expect(!selection.isDragging)
    }

    @Test("Between the rotate control and the side above it, the way the drag goes says which was meant")
    func theDragSaysWhichHandle() throws {
        let reporter = RecordingReporter()
        let image = imageLayer(x: 100, y: 200)
        let (runtime, _, canvas) = try livePage(reporter, layers: [image])
        defer { _ = runtime.retireAll() }
        canvas.tapped(at: centre(of: image))
        let selection = try #require(selectionFrame(on: canvas))
        selection.setZoom(1)
        selection.layoutIfNeeded()

        func drag(from start: CGPoint, by way: CGPoint) -> (width: Double, height: Double, angle: Double, moved: Bool) {
            selection.beginDrag(at: start, toward: way)
            selection.continueDrag(to: CGPoint(x: start.x + way.x, y: start.y + way.y), by: way)
            defer {
                selection.endDrag()
                selection.adopt(image.transform)
                selection.layoutIfNeeded()
            }
            let size = selection.working.unitExtents
            return (size.width, size.height, abs(selection.rotation), selection.working.tx != 100 || selection.working.ty != 200)
        }
        // The box is 120 by 80. Halfway from its foot to the rotate control:
        let between = CGPoint(x: 60, y: 99)
        #expect(drag(from: between, by: CGPoint(x: 30, y: 0)).angle > 0.1, "sideways turns it")
        let pulled = drag(from: between, by: CGPoint(x: 0, y: 30))
        #expect(pulled.height > 105 && pulled.angle == 0, "down stretches it")
        // A finger that landed 40 points off the corner, pulling out from it.
        let wide = drag(from: CGPoint(x: 148, y: 108), by: CGPoint(x: 24, y: 16))
        #expect(wide.width > 130 && abs(wide.width / wide.height - 1.5) < 0.01 && wide.angle == 0)
        // Well inside, whichever way it goes, it moves.
        for way in [CGPoint(x: 20, y: 0), CGPoint(x: 0, y: 20), CGPoint(x: -20, y: -14)] {
            let result = drag(from: CGPoint(x: 60, y: 40), by: way)
            #expect(result.moved && result.width == 120 && result.height == 80 && result.angle == 0)
        }
    }

    @Test("The Pencil writes where a finger still has the handle, and a selection at the page's edge has its handles past it")
    func whoseTouchItIs() throws {
        let reporter = RecordingReporter()
        let image = imageLayer(x: 0, y: 200)
        let (runtime, _, canvas) = try livePage(reporter, layers: [image])
        defer { _ = runtime.retireAll() }
        canvas.tapped(at: centre(of: image))
        let selection = try #require(selectionFrame(on: canvas))
        selection.setZoom(1)
        selection.layoutIfNeeded()
        let near = CGPoint(x: -20, y: 40), off = CGPoint(x: -36, y: 40), stray = CGPoint(x: -50, y: 40)
        #expect(selection.takes(near, within: .pencil) && selection.takes(near, within: .finger))
        #expect(!selection.takes(off, within: .pencil) && selection.takes(off, within: .finger))
        #expect(!selection.takes(stray, within: .finger))

        #expect(selection.convert(off, to: canvas.pageView).x < 0, "past the page")
        #expect(canvas.pageView.hitTest(selection.convert(off, to: canvas.pageView), with: nil)?.isDescendant(of: selection) == true)
        #expect(canvas.pageView.hitTest(selection.convert(stray, to: canvas.pageView), with: nil) == nil)
    }

    @Test("A selection at a page's foot has its rotate control over the next page, which still takes the Pencil beside it")
    func handlesOverTheNextPage() throws {
        let reporter = RecordingReporter()
        let runtime = hosted(reporter, scrolling: PageScrolling(direction: .vertical, turning: .continuous))
        defer { _ = runtime.retireAll() }
        let pages = descriptors(2)
        runtime.setPages(pages, seq: StructureSeq(1), answering: nil)
        let image = imageLayer(x: 100, y: 710)
        installBlank(pages[0].id, on: runtime, layers: [image])
        installBlank(pages[1].id, on: runtime)
        runtime.apply(CanvasEnvironment(tool: .lasso(.freehand), theme: .macaron, appearance: .light, scrolling: PageScrolling(direction: .vertical, turning: .continuous)))
        runtime.view.layoutIfNeeded()
        runtime.scrollView.contentOffset.y += 300
        runtime.view.layoutIfNeeded()
        let canvas = try #require(runtime.canvases[pages[0].id]), next = try #require(runtime.canvases[pages[1].id])
        canvas.tapped(at: centre(of: image))
        let selection = try #require(selectionFrame(on: canvas)), zoom = runtime.scrollView.zoomScale
        let knob = selection.convert(CGPoint(x: selection.grips[0].midX, y: selection.grips[0].midY), to: runtime.scrollView)
        #expect(runtime.canvasView(under: knob) === canvas.view)
        #expect(runtime.canvasView(under: knob)?.hitTest(runtime.scrollView.convert(knob, to: canvas.view), with: nil)?.isDescendant(of: selection) == true)
        let beside = CGPoint(x: knob.x, y: knob.y + 40)
        #expect(next.pageView.bounds.contains(runtime.scrollView.convert(beside, to: next.pageView)), "over the next page, at \(zoom)")
        #expect(runtime.canvasView(under: beside) === next.view)
    }

    @Test("The toolbar never covers the rotate control, wherever the selection is, however it is turned and however big")
    func theToolbarLeavesTheRotateControl() throws {
        let reporter = RecordingReporter()
        for size in [CGSize(width: 120, height: 80), CGSize(width: 420, height: 500), CGSize(width: 590, height: 780)] {
            for middle in [CGPoint(x: 306, y: 396), CGPoint(x: 306, y: 740), CGPoint(x: 60, y: 60), CGPoint(x: 590, y: 700)] {
                for turn in stride(from: 0.0, to: 360, by: 45) {
                    let placement = CGAffineTransform(translationX: middle.x, y: middle.y).rotated(by: turn * .pi / 180)
                        .scaledBy(x: size.width, y: size.height).translatedBy(x: -0.5, y: -0.5)
                    let image = Layer(
                        id: LayerID(),
                        transform: PageSpaceTransform(a: placement.a, b: placement.b, c: placement.c, d: placement.d, tx: placement.tx, ty: placement.ty),
                        payload: imageLayer(x: 0, y: 0).payload
                    )
                    // A host of its own, gone before the next: this one keeps
                    // its windows to its end, and 96 pages' canvases are 6 GB.
                    try autoreleasepool {
                        let host = HostingSuite(), (runtime, _, canvas) = try host.livePage(reporter, layers: [image])
                        defer { _ = runtime.retireAll() }
                        canvas.view.layoutIfNeeded()
                        canvas.tapped(at: CGPoint(x: min(max(middle.x, 1), 611), y: min(max(middle.y, 1), 791)))
                        // As it goes up, with no layout pass in between.
                        let bar = try #require(canvas.selectionBar), selection = try #require(selectionFrame(on: canvas))
                        guard !bar.isHidden else { return }
                        let knob = canvas.view.convert(selection.grips[0], from: selection)
                        #expect(!bar.frame.intersects(knob), "\(size) at \(middle), turned \(turn)")
                        #expect(canvas.view.bounds.contains(bar.frame))
                    }
                }
            }
        }
    }

    @Test("The matching preview moves real image pixels and is retired when the new composite lands")
    func movingAnImageShowsItsPixels() throws {
        let reporter = RecordingReporter()
        let image = imageLayer(x: 100, y: 200)
        let (runtime, _, canvas) = try livePage(reporter, layers: [image])
        defer { _ = runtime.retireAll() }
        canvas.tapped(at: centre(of: image))
        let requested = try #require(reporter.movingLayersRequests.last)
        let selection = try #require(selectionFrame(on: canvas))
        let renderer = canvas.surface.renderer
        let pixel = try #require(UIGraphicsImageRenderer(size: CGSize(width: 4, height: 4)).image { _ in }.cgImage)
        let moving = [MovingLayers(image: pixel, rest: image.placement, below: pixel, above: nil)]
        canvas.installMovingLayers(moving, answering: UUID())
        selection.beginDrag(at: CGPoint(x: 60, y: 40))
        selection.continueDrag(to: CGPoint(x: 65, y: 40), by: CGPoint(x: 5, y: 0))
        #expect(!renderer.showsMovingLayers)
        canvas.installMovingLayers(moving, answering: requested.request)
        #expect(renderer.showsMovingLayers)
        selection.endDrag()
        #expect(renderer.showsMovingLayers)
        canvas.updateComposite(Composite(image: pixel))
        #expect(!renderer.showsMovingLayers)
    }

    @Test("What a lasso took moves together: its layers follow a drag of the outline and of the resize frame, and one let go stays put until the composite")
    func aLassosLayersFollowTheDrag() throws {
        let reporter = RecordingReporter()
        let image = imageLayer(x: 100, y: 200)
        let text = textLayer("Text", x: 155, y: 210, width: 180, height: 40)
        let (runtime, page, canvas) = try livePage(reporter, layers: [image, text])
        defer { _ = runtime.retireAll() }
        let renderer = canvas.surface.renderer
        let pixel = try #require(UIGraphicsImageRenderer(size: CGSize(width: 4, height: 4)).image { _ in }.cgImage)
        let moving = [MovingLayers(image: pixel, rest: image.placement, below: pixel, above: nil)]
        canvas.finishLasso(.rectangle, through: [CGPoint(x: 150, y: 205), CGPoint(x: 160, y: 216)])
        guard case .strokes(let region) = canvas.phase else { Issue.record("no lasso region"); return }
        let asked = try #require(reporter.movingLayersRequests.last)
        #expect(asked.page == page && asked.layers == [image.id, text.id])
        canvas.installMovingLayers(moving, answering: asked.request)
        #expect(!renderer.showsMovingLayers, "at rest the page's own picture shows them")
        region.onDragged?(CGVector(dx: 30, dy: 0))
        #expect(renderer.showsMovingLayers)
        reporter.onSelectionEdited = { _, _, _ in .refused(reason: "off the page") }
        region.onDragEnded?(CGVector(dx: 30, dy: 0))
        #expect(!renderer.showsMovingLayers, "refused, they are back")
        reporter.onSelectionEdited = { _, selection, _ in .accepted(selection) }
        region.onDragged?(CGVector(dx: 30, dy: 0))
        region.onDragEnded?(CGVector(dx: 30, dy: 0))
        #expect(renderer.showsMovingLayers)
        canvas.updateComposite(Composite(image: pixel))
        #expect(!renderer.showsMovingLayers)
        #expect(reporter.movingLayersRequests.count == 2, "the new picture is asked for apart")

        canvas.performSelectionAction(.resize)
        guard case .resizing(_, let frame) = canvas.phase else { Issue.record("no frame"); return }
        canvas.view.layoutIfNeeded()
        canvas.installMovingLayers(moving, answering: try #require(reporter.movingLayersRequests.last).request)
        frame.beginDrag(at: CGPoint(x: frame.bounds.maxX, y: frame.bounds.maxY))
        frame.continueDrag(to: CGPoint(x: frame.bounds.maxX + 20, y: frame.bounds.maxY + 20), by: CGPoint(x: 20, y: 20))
        #expect(renderer.showsMovingLayers)
        frame.endDrag()
        canvas.tapped(at: CGPoint(x: 550, y: 700))
        #expect(!renderer.showsMovingLayers && canvas.selectionBar == nil)
    }
}

private extension CGRect {
    func equalTo(_ other: CGRect, within slack: CGFloat) -> Bool {
        abs(minX - other.minX) < slack && abs(maxX - other.maxX) < slack && abs(minY - other.minY) < slack && abs(maxY - other.maxY) < slack
    }
}

private extension CGPoint {
    func distance(to other: CGPoint) -> CGFloat { hypot(x - other.x, y - other.y) }
}
