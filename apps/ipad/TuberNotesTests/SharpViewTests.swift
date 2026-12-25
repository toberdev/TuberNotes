import CoreGraphics
import Testing
@testable import TNCanvas
@testable import TNModel
import UIKit

/// When the canvas asks for its composite again at the screen's pixels
/// (`SharpView`), and that the pixels it asks for follow the zoom.
@Suite("Sharp view: typed text follows the zoom")
@MainActor
final class SharpViewTests: HostingSuite {
    /// Held for the whole test: a runtime keeps its reporter unowned.
    private let reporter = RecordingReporter()
    private let letter = PageGeometry.letter

    private func decide(zoom: Double, visible: CGRect, held: PageView? = nil, asked: PageView? = nil) -> SharpView.Decision {
        SharpView.decide(visible: visible, page: letter, zoom: zoom, displayScale: 2, compositeScale: 2, held: held, asked: asked)
    }

    @Test("The scale asked for is the zoom times the display's, from just past the composite's to the deepest zoom")
    func theScaleFollowsTheZoom() throws {
        let viewport = CGSize(width: 834, height: 1194)
        for zoom in [1.3, 3, 6, ZoomCap.maximumZoomScale(displayScale: 2)] {
            let visible = CGRect(x: 100, y: 100, width: viewport.width / zoom, height: viewport.height / zoom)
            guard case .ask(let view) = decide(zoom: zoom, visible: visible) else {
                Issue.record("nothing asked at zoom \(zoom)")
                continue
            }
            #expect(view.scale == zoom * 2)
            let reach = CGRect(x: view.rect.x, y: view.rect.y, width: view.rect.width, height: view.rect.height)
            #expect(reach.contains(visible.intersection(CGRect(x: 0, y: 0, width: 612, height: 792))))
        }
    }

    @Test("Where the composite has the pixels already, nothing is asked, and a detail held goes")
    func theCompositeIsEnough() {
        let whole = CGRect(x: 0, y: 0, width: 612, height: 792)
        #expect(decide(zoom: 1, visible: whole) == .keep)
        #expect(decide(zoom: 1.05, visible: whole) == .keep, "a tenth under the screen's pixels draws nothing")
        let held = PageView(rect: PageRect(x: 0, y: 0, width: 612, height: 792), scale: 6)
        #expect(decide(zoom: 1, visible: whole, held: held) == .giveUp)
        #expect(decide(zoom: 1, visible: whole, asked: held) == .giveUp)
    }

    @Test("A detail that holds the view at its pixels serves; a pan past it, a zoom in or far out asks again")
    func aDetailServesUntilTheViewLeavesIt() throws {
        let visible = CGRect(x: 100, y: 100, width: 200, height: 300)
        guard case .ask(let view) = decide(zoom: 3, visible: visible) else { Issue.record("nothing asked"); return }
        #expect(decide(zoom: 3, visible: visible, held: view) == .keep)
        #expect(decide(zoom: 3, visible: visible.offsetBy(dx: 10, dy: 10), held: view) == .keep, "the margin holds a short pan")
        #expect(decide(zoom: 3, visible: visible, asked: view) == .keep, "the one on its way serves")
        #expect(decide(zoom: 3, visible: visible.offsetBy(dx: 200, dy: 0), held: view) != .keep)
        #expect(decide(zoom: 4, visible: visible.insetBy(dx: 20, dy: 30), held: view) != .keep)
        #expect(decide(zoom: 1.4, visible: visible.insetBy(dx: -100, dy: -100), held: view) != .keep)
    }

    @Test("The rect asked for stays on the page, in whole points")
    func theReachStaysOnThePage() throws {
        guard case .ask(let view) = decide(zoom: 4, visible: CGRect(x: -40.5, y: 600.25, width: 208.5, height: 298.5)) else {
            Issue.record("nothing asked"); return
        }
        #expect(view.rect.x >= 0 && view.rect.y >= 0)
        #expect(view.rect.x + view.rect.width <= 612 && view.rect.y + view.rect.height <= 792)
        #expect(view.rect.x == view.rect.x.rounded() && view.rect.width == view.rect.width.rounded())
    }

    // MARK: - Hosted

    private func blankComposite() -> Composite {
        let context = CGContext(data: nil, width: 1224, height: 1584, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        return Composite(image: context.makeImage()!)
    }

    @Test("A pinch that comes to rest asks for the view at the zoom times the screen's scale, and the detail it gets is drawn")
    func aSettledZoomAsksAtItsScale() throws {
        let runtime = hosted(reporter)
        let pages = descriptors(1)
        runtime.setPages(pages, seq: StructureSeq(1), answering: nil)
        let page = pages[0].id
        runtime.installContent(.editable(id: page, ink: Ink(), layers: [], composite: blankComposite(), inkSeq: InkSeq(1)))
        let canvas = try #require(runtime.canvases[page])
        canvas.view.layoutIfNeeded()
        let display = Double(canvas.traitCollection.displayScale)

        for ratio in [3.0, .infinity] {
            canvas.zoomForScreenshot(ratio)
            let asked = try #require(reporter.views.last?.1, "a view at \(ratio) times the fit")
            #expect(reporter.views.last?.0 == page)
            #expect(abs(asked.scale - Double(canvas.scrollView.zoomScale) * display) < 1e-9)
            #expect(canvas.askedView == asked)
        }
        let deepest = try #require(reporter.views.last?.1)
        #expect(abs(deepest.scale - ZoomCap.maximumZoomScale(displayScale: display) * display) < 1e-9)

        // The answer lands; settling where it reaches asks nothing more.
        let detail = CompositeDetail(image: blankComposite().image, view: deepest)
        let count = reporter.views.count
        runtime.updateComposite(on: page, Composite(image: canvas.backdrop!, detail: detail), layers: [])
        #expect(canvas.detailView == deepest)
        canvas.scrollViewDidEndZooming(canvas.scrollView, with: canvas.pageView, atScale: canvas.scrollView.zoomScale)
        #expect(reporter.views.count == count)
        _ = runtime.retireAll()
    }
}
