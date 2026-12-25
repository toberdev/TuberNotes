import CoreGraphics
import Testing
@testable import TNCanvas
@testable import TNModel
import UIKit

/// What the page actions and their preferences ask of the canvas: a page
/// going round, a drag that lines up or does not, and a pull that adds a
/// page or does not.
@Suite("Canvas: page actions")
@MainActor
final class PageActionsCanvasTests: HostingSuite {
    private func environment(scrolling: PageScrolling = .builtIn, linesUp: Bool = true) -> CanvasEnvironment {
        CanvasEnvironment(tool: .lasso(.freehand), theme: .macaron, appearance: .light, scrolling: scrolling, linesUp: linesUp)
    }

    @Test("A rotated page lets its selection go, takes its new shape at once and goes round to it, and a Pencil ends that")
    func aPageGoesRound() async throws {
        let reporter = RecordingReporter()
        let image = imageLayer(x: 100, y: 200)
        let (runtime, page, canvas) = try livePage(reporter, layers: [image])
        defer { _ = runtime.retireAll() }
        try await waitUntil { canvas.surface.hasDrawn }
        canvas.tapped(at: centre(of: image))
        #expect(selectionFrame(on: canvas) != nil)
        let views = runtime.view.subviews.count

        runtime.willRotate(page, by: .clockwise)
        #expect(selectionFrame(on: canvas) == nil, "its frame was where the image lay")
        let geometry = PageGeometry.letter.rotated(by: .clockwise)
        runtime.setPages([PageDescriptor(id: page, geometry: geometry)], seq: StructureSeq(9), answering: nil)
        let lies = canvas.pageFrame(in: runtime.view)
        #expect(lies.width > lies.height && runtime.canvases[page] === canvas)
        #expect(canvas.view.layer.mask != nil, "the page is under the picture going round")
        #expect(runtime.view.subviews.count == views + 1)

        penDown(on: canvas)
        #expect(canvas.view.layer.mask == nil && canvas.isStrokeInFlight, "the stroke is seen from its first point")
        penUp(on: canvas)
        try await waitUntil { runtime.view.subviews.count == views }

        runtime.willRotate(page, by: .counterclockwise)
        runtime.setPages([PageDescriptor(id: page, geometry: .letter)], seq: StructureSeq(10), answering: nil)
        try await waitUntil { canvas.view.layer.mask == nil && runtime.view.subviews.count == views }
    }

    @Test("With Line up items off, a drag goes only where it is taken")
    func liningUpCanBeOff() throws {
        let reporter = RecordingReporter()
        let image = imageLayer(x: 100, y: 200)
        let (runtime, _, canvas) = try livePage(reporter, layers: [image])
        defer { _ = runtime.retireAll() }
        canvas.tapped(at: centre(of: image))
        let selection = try #require(selectionFrame(on: canvas))
        // Its middle is two points short of the page's, which is at 306.
        func drag() -> Double {
            selection.adopt(image.transform)
            selection.layoutIfNeeded()
            selection.beginDrag(at: CGPoint(x: 60, y: 40))
            selection.continueDrag(to: CGPoint(x: 204, y: 40), by: CGPoint(x: 144, y: 0))
            defer { selection.endDrag() }
            return selection.working.tx
        }
        #expect(abs(drag() - 246) < 1e-6)
        runtime.apply(environment(linesUp: false))
        #expect(abs(drag() - 244) < 1e-6)
        runtime.apply(environment())
        #expect(abs(drag() - 246) < 1e-6)
    }

    @Test("With Pull to add page off, a pull past either end shows nothing and asks for nothing", arguments: PageScrolling.allCases)
    func thePullCanBeOff(_ scrolling: PageScrolling) throws {
        let reporter = RecordingReporter()
        let runtime = hosted(reporter)
        defer { _ = runtime.retireAll() }
        var off = scrolling
        off.pullsToAddPage = false
        runtime.setPages(descriptors(2), seq: StructureSeq(1), answering: nil)
        for scrolling in [scrolling, off, scrolling] {
            runtime.apply(environment(scrolling: scrolling))
            runtime.view.layoutIfNeeded()
            for (points, end) in [(-400.0, NotebookEnd.start), (400, .end)] {
                reporter.boundaries.removeAll()
                runtime.holdPull(points)
                #expect((runtime.pullIndicator.alpha > 0) == scrolling.pullsToAddPage)
                runtime.scrollViewDidEndDragging(runtime.scrollView, willDecelerate: true)
                #expect(reporter.boundaries == (scrolling.pullsToAddPage ? [end] : []))
            }
        }
    }
}
