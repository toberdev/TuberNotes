import CoreGraphics
import Foundation
import Testing
@testable import TNCanvas
@testable import TNModel
import UIKit

/// What a frame of the canvas shows where a layer is raised above some of
/// the ink, read back from the GPU.
@Suite("Canvas: layers between the ink")
@MainActor
final class RaisedLayerCanvasTests: HostingSuite {
    private enum Look: Equatable { case paper, ink, picture, other }

    /// A page 400 points square on a view its size, two pixels a point.
    private struct Glass {
        let renderer = InkRenderer()

        @MainActor init() {
            renderer.setPage(CGRect(x: 0, y: 0, width: 400, height: 400), paper: SIMD4(1, 1, 1, 1), outline: .zero, radius: 0, lineWidth: 0)
            renderer.setViewport(size: CGSize(width: 400, height: 400), pixels: (800, 800), zoom: 1, offset: .zero)
        }

        @MainActor func looks(_ points: (Double, Double)..., zoom: Double = 1) -> [Look] {
            let frame = renderer.pixels()
            return points.map { x, y in
                let at = (Int(y * zoom * 2) * frame.width + Int(x * zoom * 2)) * 4
                let (b, g, r) = (frame.bytes[at], frame.bytes[at + 1], frame.bytes[at + 2])
                return switch (r, g, b) {
                case (250..., 250..., 250...): .paper
                case (..<60, ..<60, ..<60): .ink
                case (200..., ..<60, ..<60): .picture
                default: .other
                }
            }
        }
    }

    private static func fill(_ color: UIColor, _ size: CGSize = CGSize(width: 100, height: 100)) throws -> CGImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        return try #require(UIGraphicsImageRenderer(size: size, format: format).image { context in
            color.setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }.cgImage)
    }

    private static func line(_ y: Double, at time: Int64, _ kind: PenKind = .ball) -> InkStroke {
        let pen = InkEngine.defaults(kind, color: RGBA8(red: 0, green: 0, blue: 0, alpha: 255)).width(mm: 3)
        return InkStroke.drawn(pen, through: (0...10).map { CGPoint(x: 50 + 20 * Double($0), y: y) }).renewed(at: time)
    }

    private static func raised(_ time: Int64, _ rect: PageRect = PageRect(x: 100, y: 100, width: 100, height: 100)) throws -> RaisedPicture {
        RaisedPicture(raised: time, image: try fill(.red), rect: rect)
    }

    @Test("A raised picture covers the ink older than it and lies beneath the ink since, at any zoom")
    func theFrameKeepsTheOrder() throws {
        let glass = Glass()
        let paper = try Self.fill(.white)
        glass.renderer.setInk(Ink(strokes: [Self.line(130, at: 10), Self.line(170, at: 30)]))
        glass.renderer.setBackdrop(paper)
        #expect(glass.looks((70, 130), (150, 130), (150, 170), (150, 150)) == [.ink, .ink, .ink, .paper])
        #expect(!glass.renderer.holdsUnder, "a page with nothing raised holds no more than it did")

        glass.renderer.setBackdrop(paper, raised: [try Self.raised(20)])
        #expect(glass.looks((70, 130), (150, 130), (150, 170), (150, 150), (250, 150)) == [.ink, .picture, .ink, .picture, .paper])
        #expect(glass.renderer.holdsUnder)
        glass.renderer.setViewport(size: CGSize(width: 400, height: 400), pixels: (800, 800), zoom: 1.5, offset: .zero)
        #expect(glass.looks((70, 130), (150, 130), (150, 170), (150, 150), (250, 150), zoom: 1.5) == [.ink, .picture, .ink, .picture, .paper])

        // Raised again, over both; then sent back, under both.
        glass.renderer.setBackdrop(paper, raised: [try Self.raised(40)])
        #expect(glass.looks((150, 130), (150, 170), zoom: 1.5) == [.picture, .picture])
        glass.renderer.setBackdrop(paper)
        #expect(glass.looks((150, 130), (150, 170), zoom: 1.5) == [.ink, .ink])
        #expect(!glass.renderer.holdsUnder)
    }

    @Test("Ink between two raised pictures is over the lower one and under the upper one")
    func twoRaisedPictures() throws {
        let glass = Glass()
        glass.renderer.setInk(Ink(strokes: [Self.line(120, at: 10), Self.line(150, at: 30), Self.line(180, at: 50)]))
        glass.renderer.setBackdrop(try Self.fill(.white), raised: [
            try Self.raised(20), try Self.raised(40, PageRect(x: 150, y: 100, width: 100, height: 100)),
        ])
        #expect(glass.looks((120, 120), (120, 150), (120, 180)) == [.picture, .ink, .ink])
        #expect(glass.looks((180, 120), (180, 150), (180, 180)) == [.picture, .picture, .ink])
        // An erase of the line between them shows the lower one again.
        glass.renderer.setInk(Ink(strokes: [Self.line(120, at: 10), Self.line(180, at: 50)]))
        #expect(glass.looks((120, 150), (70, 150)) == [.picture, .paper])
    }

    @Test("A stroke under the Pencil is on a raised picture as it is drawn and once it is kept")
    func theLiveStrokeIsOnTop() throws {
        let glass = Glass()
        glass.renderer.setInk(Ink())
        glass.renderer.setBackdrop(try Self.fill(.white), raised: [try Self.raised(20)])
        glass.renderer.begin(LiveStroke(pen: testPen))
        glass.renderer.add((0...20).map { penSample(CGPoint(x: 60 + 10 * Double($0), y: 150), t: 0.01 * Double($0)) })
        #expect(glass.looks((150, 150), (150, 130)) == [.ink, .picture])
        let stroke = try #require(glass.renderer.finish(id: StrokeID(), created: Date()))
        glass.renderer.setInk(Ink(strokes: [stroke]))
        #expect(glass.looks((150, 150), (150, 130)) == [.ink, .picture])
    }

    @Test("A highlight beneath a raised picture is hidden by it, and one above it tints it as it tints the paper")
    func highlightsKeepTheOrder() throws {
        let glass = Glass()
        glass.renderer.setInk(Ink(strokes: [Self.line(130, at: 10, .highlighter), Self.line(170, at: 30, .highlighter)]))
        glass.renderer.setBackdrop(try Self.fill(.white), raised: [try Self.raised(20)])
        #expect(glass.looks((150, 130), (150, 170), (150, 150)) == [.picture, .other, .picture])
        let frame = glass.renderer.pixels()
        func red(_ y: Int) -> UInt8 { frame.bytes[(y * 2 * frame.width + 140) * 4 + 2] }
        #expect(red(130) == red(170), "on the paper beside it the two are one opacity")
        #expect(red(130) < 250)
    }

    @Test("The sharper picture is drawn where it reaches, and goes when the zoom no longer needs it")
    func theDetailIsDrawn() throws {
        let glass = Glass()
        let paper = try Self.fill(.white), raised = try Self.raised(20)
        glass.renderer.setInk(Ink())
        let view = PageView(rect: PageRect(x: 100, y: 100, width: 50, height: 100), scale: 2)
        let sharp = RaisedPicture(raised: 20, image: try Self.fill(.black), rect: view.rect)
        glass.renderer.setBackdrop(paper, raised: [raised], detail: CompositeDetail(image: paper, raised: [sharp], view: view))
        #expect(glass.looks((120, 150), (180, 150)) == [.ink, .picture])
        glass.renderer.dropDetail()
        #expect(glass.looks((120, 150), (180, 150)) == [.picture, .picture])
    }

    @Test("A raised image moves in its own place in the ink")
    func theMovingImageKeepsItsPlace() throws {
        let glass = Glass()
        glass.renderer.setInk(Ink(strokes: [Self.line(130, at: 10), Self.line(170, at: 30)]))
        glass.renderer.setBackdrop(try Self.fill(.white), raised: [try Self.raised(20)])
        let rest = PageSpaceTransform(a: 100, b: 0, c: 0, d: 100, tx: 100, ty: 100)
        glass.renderer.setMoving([MovingLayers(image: try Self.fill(.red), rest: rest, below: nil, above: nil, raised: 20)])
        glass.renderer.moveLayers(by: CGAffineTransform(translationX: 80, y: 0))
        #expect(glass.renderer.showsMovingLayers)
        #expect(glass.looks((120, 130), (120, 150)) == [.ink, .paper], "gone from where it was")
        #expect(glass.looks((230, 130), (230, 170), (230, 150)) == [.picture, .ink, .picture])
        glass.renderer.moveLayers(by: nil)
        #expect(glass.looks((150, 130), (230, 130)) == [.picture, .ink])
    }

    @Test("A stroke drawn on a page is later than its raised layers, whatever the clock says")
    func aNewStrokeIsAboveWhatIsRaised() throws {
        let reporter = RecordingReporter()
        let ahead = Int64(Date().timeIntervalSince1970 * 1000) + 3_600_000
        let (runtime, _, canvas) = try livePage(reporter, layers: [imageLayer(x: 100, y: 200).withRaised(ahead)], tool: .pen(testPen))
        defer { _ = runtime.retireAll() }
        commitStroke(on: canvas)
        let drawn = try #require(reporter.inkChanges.last?.ink.strokes.last)
        #expect(drawn.created > ahead)
    }

    @Test("A tap takes the topmost layer: a raised one over those beneath the ink")
    func aTapTakesTheRaisedLayer() throws {
        let reporter = RecordingReporter()
        let raised = imageLayer(x: 100, y: 200).withRaised(5), beneath = imageLayer(x: 100, y: 200)
        let (runtime, _, canvas) = try livePage(reporter, layers: [raised, beneath].stacked)
        defer { _ = runtime.retireAll() }
        canvas.tapped(at: centre(of: raised))
        #expect(selectionFrame(on: canvas)?.layerID == raised.id)
    }

    @Test("Ink moved in the order stays selected as the strokes it is now, in the same outline")
    func frontKeepsTheSelection() throws {
        let reporter = RecordingReporter()
        let (runtime, page, canvas) = try livePage(reporter, layers: [])
        defer { _ = runtime.retireAll() }
        let ink = strokeDrawing(strokes: 2)
        runtime.restoreInk(on: page, ink, seq: InkSeq(2))
        canvas.finishLasso(.rectangle, through: [CGPoint(x: 10, y: 30), CGPoint(x: 600, y: 50)])
        guard case .strokes(let region) = canvas.phase else { Issue.record("no lasso region"); return }
        #expect(region.strokes == [ink.strokes[0].id])
        let bounds = region.boundsOnPage
        var moved: StrokeID?
        reporter.onSelectionEdited = { _, selection, edit in
            guard case .bringToFront = edit, let result = PageStack.bringToFront(selection.strokeIDs, [], ink: ink, layers: []) else {
                return .refused(reason: "not to the front")
            }
            moved = result.strokes.first
            runtime.restoreInk(on: page, result.ink, seq: InkSeq(3))
            return .accepted(.region(result.strokes, []))
        }
        canvas.performSelectionAction(.front)
        guard case .strokes(let after) = canvas.phase else { Issue.record("the selection was let go"); return }
        #expect(after.strokes == Set([try #require(moved)]))
        #expect(after.boundsOnPage == bounds)
    }
}
