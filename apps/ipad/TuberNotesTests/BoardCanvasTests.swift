import CoreGraphics
import Foundation
import Testing
@testable import TNCanvas
@testable import TNEditor
@testable import TNModel
import UIKit

/// A whiteboard's boards on the runtime: one at a time, each at its camera.
@Suite("Canvas: boards", .serialized)
@MainActor
final class BoardCanvasTests: HostingSuite {
    private func boards(_ count: Int) -> [PageDescriptor] {
        (0..<count).map { _ in PageDescriptor(id: PageID(), geometry: .board, board: .dotted) }
    }

    /// A runtime of boards, told their cameras before it has a viewport, as
    /// the binding tells it.
    private func opened(_ reporter: RecordingReporter, _ boards: [PageDescriptor], camera: BoardCamera? = nil) -> PagedCanvasController {
        let runtime = PagedCanvasController(reporter: reporter, environment: testEnvironment)
        runtime.setPages(boards, seq: StructureSeq(1), answering: nil)
        if let camera { runtime.setCamera(camera, on: boards[0].id) }
        runtime.scroll(to: boards[0].id)
        host(runtime)
        installBlank(boards[0].id, on: runtime)
        runtime.view.layoutIfNeeded()
        return runtime
    }

    /// The point of the board in the middle of the clear area.
    private func middle(_ canvas: PageCanvasController) -> CGPoint {
        canvas.view.convert(CGPoint(x: canvas.view.bounds.midX, y: canvas.view.bounds.midY), to: canvas.pageView)
    }

    @Test("A board opens at its camera, zooms from 10% to the deepest zoom, and is never fitted")
    func opensAtItsCamera() throws {
        let reporter = RecordingReporter()
        let boards = boards(1), camera = BoardCamera(centre: CGPoint(x: -3_000, y: 1_500), zoom: 0.5)
        let runtime = opened(reporter, boards, camera: camera)
        let canvas = try #require(runtime.canvases[boards[0].id])
        #expect(canvas.zoomScale == 0.5)
        #expect(abs(middle(canvas).x + 3_000) < 1 && abs(middle(canvas).y - 1_500) < 1)
        #expect(abs(canvas.scrollView.minimumZoomScale - 0.1) < 0.0001)
        let ceiling = ZoomCap.maximumZoomScale(displayScale: Double(canvas.view.window?.screen.scale ?? 0))
        #expect(abs(canvas.scrollView.maximumZoomScale - ceiling) < 0.001)
        _ = runtime.retireAll()
    }

    @Test("A resize keeps the zoom and what is in the middle")
    func aResizeKeepsThePlace() throws {
        let reporter = RecordingReporter()
        let boards = boards(1)
        let runtime = opened(reporter, boards, camera: BoardCamera(centre: CGPoint(x: 700, y: -400), zoom: 2))
        let canvas = try #require(runtime.canvases[boards[0].id])
        runtime.view.window?.frame.size = CGSize(width: 520, height: 900)
        runtime.view.window?.layoutIfNeeded()
        #expect(canvas.zoomScale == 2)
        #expect(abs(middle(canvas).x - 700) < 1 && abs(middle(canvas).y + 400) < 1)
        _ = runtime.retireAll()
    }

    @Test("Ink is reported where the Pencil is on the board, left of its middle and above it too")
    func inkLandsWhereItIsDrawn() throws {
        let reporter = RecordingReporter()
        let boards = boards(1)
        let runtime = opened(reporter, boards, camera: BoardCamera(centre: CGPoint(x: -500, y: -500), zoom: 1))
        runtime.poseStroke(on: boards[0].id, through: (0..<8).map { CGPoint(x: -540 + Double($0) * 10, y: -500) })
        let bounds = try #require(runtime.canvases[boards[0].id]?.ink.strokes.first?.bounds)
        #expect(abs(bounds.minX + 540) < 4 && abs(bounds.midY + 500) < 4)
        _ = runtime.retireAll()
    }

    @Test("A loop on a board offers Ask, for what is there and for nothing, and asks about where it is")
    func aLoopIsAskedAbout() throws {
        let reporter = RecordingReporter()
        let boards = boards(1)
        let runtime = opened(reporter, boards, camera: BoardCamera(centre: CGPoint(x: -500, y: -500), zoom: 1))
        let canvas = try #require(runtime.canvases[boards[0].id])
        canvas.finishLasso(.rectangle, through: [CGPoint(x: -600, y: -560), CGPoint(x: -460, y: -500)])
        canvas.showSelectionBar()
        #expect(canvas.selectionBar?.offer.ask == true)
        canvas.performSelectionAction(.ask)
        #expect(reporter.asks.map(\.region) == [PageRect(x: -600, y: -560, width: 140, height: 60)])
        _ = runtime.retireAll()
    }

    @Test("At rest a board holds no canvas and no page, and is looked at from the same place when it is up again")
    func restsAndComesBack() throws {
        let reporter = RecordingReporter()
        let boards = boards(1), camera = BoardCamera(centre: CGPoint(x: 700, y: -400), zoom: 2)
        let runtime = opened(reporter, boards, camera: camera)
        runtime.setResting(true)
        #expect(runtime.canvases.isEmpty && runtime.isResting)
        runtime.unload(boards[0].id)
        runtime.setResting(false)
        installBlank(boards[0].id, on: runtime)
        runtime.view.layoutIfNeeded()
        let canvas = try #require(runtime.canvases[boards[0].id])
        #expect(canvas.zoomScale == 2)
        #expect(abs(middle(canvas).x - 700) < 1 && abs(middle(canvas).y + 400) < 1)
        _ = runtime.retireAll()
    }

    @Test("A page zoomed into is where it was after a rest, and one at its fit is at its fit")
    func aPageKeepsItsPlace() throws {
        let reporter = RecordingReporter(), page = PageDescriptor(id: PageID(), geometry: .letter)
        let runtime = PagedCanvasController(reporter: reporter, environment: testEnvironment)
        runtime.setPages([page], seq: StructureSeq(1), answering: nil)
        runtime.scroll(to: page.id)
        host(runtime)
        @MainActor func up() throws -> PageCanvasController {
            installBlank(page.id, on: runtime)
            runtime.view.layoutIfNeeded()
            return try #require(runtime.canvases[page.id])
        }
        @MainActor func rested() throws -> PageCanvasController {
            runtime.setResting(true)
            #expect(runtime.canvases.isEmpty)
            runtime.unload(page.id)
            runtime.setResting(false)
            return try up()
        }
        let first = try up(), fit = first.zoomScale
        let again = try rested()
        #expect(again.zoomScale == fit && again.scrollView.contentOffset == first.scrollView.contentOffset)
        again.scrollView.zoomScale = fit * 2.5
        again.view.layoutIfNeeded()
        again.scrollView.contentOffset = CGPoint(x: 200, y: 700)
        let seen = middle(again)
        let back = try rested()
        #expect(abs(back.zoomScale - fit * 2.5) < 0.01)
        #expect(abs(middle(back).x - seen.x) < 1 && abs(middle(back).y - seen.y) < 1, "\(middle(back)), not \(seen)")
        _ = runtime.retireAll()
    }

    @Test("A pan's end reports the camera, and the board opens there again after another was up")
    func theCameraIsReportedAndKept() async throws {
        let reporter = RecordingReporter()
        let boards = boards(2)
        let runtime = opened(reporter, boards)
        let first = try #require(runtime.canvases[boards[0].id])
        first.scrollView.contentOffset.x += 250
        first.scrollViewDidEndDragging(first.scrollView, willDecelerate: false)
        let left = try #require(reporter.cameras.last)
        #expect(left.board == boards[0].id && abs(left.camera.centre.x - 250) < 1)

        runtime.scroll(to: boards[1].id)
        installBlank(boards[1].id, on: runtime)
        try await waitUntil { runtime.currentPageID == boards[1].id }
        #expect(Set(runtime.canvases.keys) == [boards[1].id], "one board is held at a time")
        runtime.scroll(to: boards[0].id)
        installBlank(boards[0].id, on: runtime)
        try await waitUntil { runtime.currentPageID == boards[0].id }
        let again = try #require(runtime.canvases[boards[0].id])
        runtime.view.layoutIfNeeded()
        #expect(abs(middle(again).x - 250) < 1)
        _ = runtime.retireAll()
    }

    @Test("A board not up opens on what an undo changed there, and where it was left when that shows it")
    func revealOnAnotherBoard() async throws {
        let reporter = RecordingReporter()
        let boards = boards(3)
        let runtime = opened(reporter, boards)
        for (board, rect, x) in [(boards[1], CGRect(x: 100, y: 20, width: 50, height: 50), 0.0), (boards[2], CGRect(x: 7_000, y: 20, width: 50, height: 50), 7_025)] {
            runtime.reveal(rect, on: board.id)
            runtime.scroll(to: board.id)
            installBlank(board.id, on: runtime)
            try await waitUntil { runtime.currentPageID == board.id }
            runtime.view.layoutIfNeeded()
            #expect(abs(middle(try #require(runtime.canvases[board.id])).x - x) < 1)
        }
        _ = runtime.retireAll()
    }

    @Test("What an undo changed is brought on the screen, and what is there already moves nothing")
    func revealMovesOnlyWhenItMust() throws {
        let reporter = RecordingReporter()
        let boards = boards(1)
        let runtime = opened(reporter, boards)
        let canvas = try #require(runtime.canvases[boards[0].id])
        runtime.reveal(CGRect(x: -50, y: -50, width: 100, height: 100), on: boards[0].id)
        #expect(abs(middle(canvas).x) < 1 && canvas.zoomScale == 1)
        runtime.reveal(CGRect(x: 8_000, y: 2_000, width: 100, height: 100), on: boards[0].id)
        #expect(abs(middle(canvas).x - 8_050) < 1 && abs(middle(canvas).y - 2_050) < 1 && canvas.zoomScale == 1)
        // Wider than the screen: let out until it fits.
        runtime.reveal(CGRect(x: 0, y: 0, width: 4_000, height: 100), on: boards[0].id)
        #expect(canvas.zoomScale < 1 && canvas.zoomScale > 0.1)
        _ = runtime.retireAll()
    }

    @Test("The pill says the zoom as it changes, takes it to 100% where it is, and fits the ink")
    func thePill() throws {
        let reporter = RecordingReporter()
        let boards = boards(1)
        let runtime = opened(reporter, boards, camera: BoardCamera(centre: CGPoint(x: 400, y: 0), zoom: 0.5))
        let canvas = try #require(runtime.canvases[boards[0].id]), pill = runtime.zoomPill
        #expect(pill.superview === runtime.view && pill.percent.accessibilityValue == "50%")
        canvas.scrollView.zoomScale = 0.254
        #expect(pill.percent.accessibilityValue == "25%")
        let centre = canvas.camera.centre
        pill.percent.sendActions(for: .primaryActionTriggered)
        #expect(canvas.zoomScale == 1 && pill.percent.accessibilityValue == "100%")
        #expect(abs(middle(canvas).x - centre.x) < 1 && abs(middle(canvas).y - centre.y) < 1)

        // Nothing written: back to where a board opens.
        pill.fit.sendActions(for: .primaryActionTriggered)
        #expect(abs(middle(canvas).x) < 1 && canvas.zoomScale == 1)
        runtime.poseStroke(on: boards[0].id, through: (0..<8).map { CGPoint(x: Double($0) * 40, y: 20) })
        runtime.poseStroke(on: boards[0].id, through: (0..<8).map { CGPoint(x: 5_000 + Double($0) * 40, y: 3_000) })
        pill.fit.sendActions(for: .primaryActionTriggered)
        let shown = canvas.pageView.convert(canvas.view.bounds, from: canvas.view)
        #expect(canvas.ink.strokes.count == 2 && canvas.ink.strokes.allSatisfy { shown.contains($0.bounds) })
        #expect(canvas.zoomScale < 1)
        _ = runtime.retireAll()
    }

    @Test("The pill sits in the corner the chrome leaves, and a finger has 44 points of it")
    func thePillsPlace() throws {
        let reporter = RecordingReporter()
        let boards = boards(1)
        let runtime = opened(reporter, boards)
        runtime.setChromeInsets(UIEdgeInsets(top: 80, left: 60, bottom: 20, right: 0))
        let pill = runtime.zoomPill
        #expect(pill.frame.minX == 76 && pill.frame.maxY == runtime.view.bounds.height - 36)
        #expect(pill.hitTest(CGPoint(x: 10, y: -2), with: nil) === pill.percent)
        #expect(pill.hitTest(CGPoint(x: pill.bounds.maxX - 5, y: 41), with: nil) === pill.fit)
        _ = runtime.retireAll()
    }

    @Test("Layers beneath the ink are drawn where they lie over the ground, and one moves alone")
    func layersAreDrawn() throws {
        let reporter = RecordingReporter()
        let boards = boards(1)
        let runtime = opened(reporter, boards)
        let canvas = try #require(runtime.canvases[boards[0].id])
        let ids = [LayerID(), LayerID()], places = [CGPoint(x: -120, y: 0), CGPoint(x: 80, y: 0)]
        let red = UIGraphicsImageRenderer(size: CGSize(width: 40, height: 40)).image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 40, height: 40))
        }.cgImage!
        let pictures = zip(ids, places).map { id, place in
            RaisedPicture(raised: RaisedPicture.beneath, image: red, rect: PageRect(x: place.x, y: place.y, width: 40, height: 40), layer: id)
        }
        let renderer = canvas.surface.renderer
        renderer.setBackdrop(nil, raised: pictures)
        func isRed(_ point: CGPoint) -> Bool {
            let shown = canvas.pageView.convert(point, to: canvas.view), frame = renderer.pixels()
            let scale = CGFloat(frame.width) / canvas.view.bounds.width
            let at = (Int(shown.y * scale) * frame.width + Int(shown.x * scale)) * 4
            return frame.bytes[at + 2] > 200 && frame.bytes[at + 1] < 80
        }
        #expect(isRed(CGPoint(x: -100, y: 20)) && isRed(CGPoint(x: 100, y: 20)))
        #expect(!isRed(CGPoint(x: 0, y: 20)))
        renderer.setMoving([MovingLayers(
            image: red, rest: PageSpaceTransform(a: 40, b: 0, c: 0, d: 40, tx: 80, ty: 0), below: nil, above: nil,
            raised: RaisedPicture.beneath, layer: ids[1]
        )])
        renderer.moveLayers(by: CGAffineTransform(translationX: 0, y: 100))
        #expect(isRed(CGPoint(x: -100, y: 20)) && !isRed(CGPoint(x: 100, y: 20)) && isRed(CGPoint(x: 100, y: 120)))
        _ = runtime.retireAll()
    }

    @Test("Marks of a board's own are drawn where it says, at every zoom, and stay there under another ground")
    func marksOfItsOwn() throws {
        let spacing = 150.0 / 11, marks = try #require(BoardGround.Marks(spacing: spacing, origin: CGPoint(x: 5, y: 9)))
        let board = PageDescriptor(id: PageID(), geometry: .board, board: BoardGround(.dotted, marks: marks))
        let reporter = RecordingReporter()
        for zoom in [0.8, 1, 4] {
            let runtime = opened(reporter, [board], camera: BoardCamera(centre: CGPoint(x: 40_000, y: -30_000), zoom: zoom))
            let canvas = try #require(runtime.canvases[board.id]), renderer = canvas.surface.renderer
            func green(_ across: Double, _ down: Double) -> Int {
                // The mark so many steps from the one at the board's own origin.
                let point = CGPoint(x: 5 + (across + 2_933) * spacing, y: 9 + (down - 2_200) * spacing)
                let shown = canvas.pageView.convert(point, to: canvas.view), frame = renderer.pixels()
                let scale = CGFloat(frame.width) / canvas.view.bounds.width
                return Int(frame.bytes[(Int(shown.y * scale) * frame.width + Int(shown.x * scale)) * 4 + 1])
            }
            for (across, down) in [(0.0, 0.0), (3, -2), (-4, 1)] {
                #expect(green(across, down) < green(across + 0.5, down + 0.5) - 8, "no dot at \(zoom)")
            }
            canvas.setBoardGround(BoardGround(.grid, marks: marks))
            #expect(green(0, 0.5) < green(0.5, 0.5) - 8 && green(0.5, 0) < green(0.5, 0.5) - 8, "no lines at \(zoom)")
            _ = runtime.retireAll()
        }
    }

    @Test("A lasso selection on a board is asked to be exported")
    func aSelectionIsExported() throws {
        let reporter = RecordingReporter()
        let boards = boards(1)
        let runtime = opened(reporter, boards)
        let canvas = try #require(runtime.canvases[boards[0].id])
        let ink = Ink(strokes: [.drawn(InkKind.fountain.pen(InkPreset(.fountain, color: .black, width: .medium)), through: (0..<20).map { CGPoint(x: Double($0) * 5 - 50, y: 0) })])
        runtime.restoreInk(on: boards[0].id, ink, seq: InkSeq(2))
        canvas.finishLasso(.rectangle, through: [CGPoint(x: -80, y: -40), CGPoint(x: 80, y: 40)])
        canvas.performSelectionAction(.export)
        #expect(reporter.sequence.last == "exportRequested")
        _ = runtime.retireAll()
    }

    @Test("Ink off the screen is passed over, and there when the camera comes to it")
    func inkOffScreenIsPassedOver() throws {
        let reporter = RecordingReporter()
        let boards = boards(1)
        let runtime = opened(reporter, boards)
        let canvas = try #require(runtime.canvases[boards[0].id])
        let pen = InkKind.fountain.pen(InkPreset(.fountain, color: .black, width: .thick))
        // Twenty places, two thousand points apart, 200 strokes in each.
        let ink = Ink(strokes: (0..<20).flatMap { place in
            (0..<200).map { row in
                InkStroke.drawn(pen, through: (0..<8).map { CGPoint(x: Double(place) * 2_000 + Double($0) * 10 - 35, y: Double(row) - 100) })
            }
        })
        runtime.restoreInk(on: boards[0].id, ink, seq: InkSeq(2))
        let renderer = canvas.surface.renderer
        for place in [0, 7, 19] {
            runtime.reveal(CGRect(x: Double(place) * 2_000 - 40, y: -100, width: 80, height: 200), on: boards[0].id)
            canvas.view.layoutIfNeeded()
            let runs = renderer.runsShown
            #expect(runs.drawn > 0 && runs.drawn * 5 < runs.kept, "\(runs.drawn) of \(runs.kept) runs")
            let shown = canvas.pageView.convert(CGPoint(x: Double(place) * 2_000, y: 0), to: canvas.view), frame = renderer.pixels()
            let scale = CGFloat(frame.width) / canvas.view.bounds.width
            #expect(frame.bytes[(Int(shown.y * scale) * frame.width + Int(shown.x * scale)) * 4 + 1] < 80)
        }
        _ = runtime.retireAll()
    }

    // MARK: A page lying on one

    private static func sheet(_ x: Double, _ y: Double, raised: Int64? = nil, locked: Bool = false) -> Layer {
        Layer(
            id: LayerID(), transform: .unitSquare(to: PageRect(x: x, y: y, width: 400, height: 300)),
            payload: .leaf(PageLeaf(width: 400, height: 300, paper: .lined)), locked: locked, raised: raised
        )
    }

    private func written(_ x: Double, _ y: Double, at time: Int64) -> InkStroke {
        InkStroke.drawn(InkKind.fountain.pen(InkPreset(.fountain, color: .black, width: .medium)), through: (0..<10).map { CGPoint(x: x + Double($0) * 8, y: y) }).renewed(at: time)
    }

    @Test("A tap on a page's bare paper takes it up with all that is on it, one on its writing or a photo takes that, a loop on it takes what is in the loop, and one round it all of it")
    func aPageIsTakenUp() throws {
        let reporter = RecordingReporter(), boards = boards(1), runtime = opened(reporter, boards)
        let canvas = try #require(runtime.canvases[boards[0].id])
        let page = Self.sheet(-200, -150), photo = imageLayer(x: 60, y: 60, width: 80, height: 60), beside = written(230, 0, at: 3_000)
        let on = [written(-160, -100, at: 1_000), written(-160, -60, at: 2_000)]
        runtime.installContent(.editable(id: boards[0].id, ink: Ink(strokes: on + [beside]), layers: [page, photo], composite: nil, inkSeq: InkSeq(2)))
        runtime.apply(CanvasEnvironment(tool: .lasso(.freehand), theme: .macaron, appearance: .light))
        func taken() -> (strokes: Set<StrokeID>, layers: Set<LayerID>)? { canvas.selection.map { ($0.strokeIDs, Set($0.layerIDs)) } }

        canvas.tapped(at: CGPoint(x: -20, y: 100))
        #expect(taken()?.strokes == Set(on.map(\.id)) && taken()?.layers == [page.id, photo.id])
        canvas.performSelectionAction(.deselect)
        canvas.tapped(at: CGPoint(x: 100, y: 90))
        #expect(taken()?.strokes.isEmpty == true && taken()?.layers == [photo.id])
        canvas.performSelectionAction(.deselect)
        // Beside the page, nothing.
        canvas.tapped(at: CGPoint(x: -20, y: 400))
        #expect(taken() == nil)

        canvas.finishLasso(.rectangle, through: [CGPoint(x: -180, y: -120), CGPoint(x: -60, y: -80)])
        #expect(taken()?.strokes == [on[0].id] && taken()?.layers.isEmpty == true, "the page under the writing was taken")
        canvas.performSelectionAction(.deselect)
        canvas.finishLasso(.rectangle, through: [CGPoint(x: -215, y: -165), CGPoint(x: 215, y: 165)])
        #expect(taken()?.strokes == Set(on.map(\.id)) && taken()?.layers == [page.id, photo.id])
        canvas.performSelectionAction(.deselect)

        // With a pen in hand a page is only what is written on.
        runtime.apply(testEnvironment)
        canvas.tapped(at: CGPoint(x: -20, y: 100), withFinger: true)
        #expect(taken() == nil)
        canvas.pressImage(at: CGPoint(x: -20, y: 100))
        #expect(taken() == nil)
        _ = runtime.retireAll()
    }

    @Test("A locked page is held where it is, writing on it can still be taken, and the bar of a page with writing on it locks the paper")
    func aPageIsLocked() throws {
        let reporter = RecordingReporter(), boards = boards(1), runtime = opened(reporter, boards)
        let canvas = try #require(runtime.canvases[boards[0].id])
        let page = Self.sheet(-200, -150, locked: true), on = written(-160, -100, at: 1_000)
        runtime.installContent(.editable(id: boards[0].id, ink: Ink(strokes: [on]), layers: [page], composite: nil, inkSeq: InkSeq(2)))
        runtime.apply(CanvasEnvironment(tool: .lasso(.freehand), theme: .macaron, appearance: .light))
        canvas.tapped(at: CGPoint(x: -20, y: 100))
        let locked = try #require(selectionFrame(on: canvas))
        #expect(locked.isLocked && canvas.selection?.strokeIDs.isEmpty != false)
        locked.lockRequested(false)
        #expect(reporter.locks.last?.layer == page.id && reporter.locks.last?.locked == false)
        canvas.performSelectionAction(.deselect)
        canvas.finishLasso(.rectangle, through: [CGPoint(x: -215, y: -165), CGPoint(x: 215, y: 165)])
        #expect(canvas.selection?.strokeIDs == [on.id] && canvas.selection?.layerIDs.isEmpty == true)
        canvas.performSelectionAction(.deselect)

        runtime.installContent(.editable(id: boards[0].id, ink: Ink(strokes: [on]), layers: [page.withLock(false)], composite: nil, inkSeq: InkSeq(3)))
        canvas.tapped(at: CGPoint(x: -20, y: 100))
        #expect(canvas.selection?.strokeIDs == [on.id])
        canvas.performSelectionAction(.lock)
        #expect(reporter.locks.last?.layer == page.id && reporter.locks.last?.locked == true)
        _ = runtime.retireAll()
    }

    @Test("A finger's double tap on a board, on a page or off one, types nothing")
    func aDoubleTapTypesNothing() throws {
        let reporter = RecordingReporter(), boards = boards(1), runtime = opened(reporter, boards)
        let canvas = try #require(runtime.canvases[boards[0].id])
        installBlank(boards[0].id, on: runtime, layers: [Self.sheet(-200, -150)])
        for point in [CGPoint(x: -20, y: 100), CGPoint(x: 0, y: 500)] { canvas.doubleTapped(at: point) }
        #expect(reporter.textBoxRequests.isEmpty)
        _ = runtime.retireAll()
    }
}
