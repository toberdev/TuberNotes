import CoreGraphics
import Foundation
import Testing
@testable import TNCanvas
@testable import TNModel
@testable import TNNotebook
import UIKit

/// The ruler: its edges, its angle and what fingers do to it as arithmetic,
/// and then over real pages, with strokes driven through the canvas's own
/// entry points (`Docs/Contract.md`, *The ruler lies on the page, and a line
/// begun at its edge runs along it*).
@Suite("The ruler: its edges, its angle and the fingers on it")
struct RulerArithmeticTests {
    private func ruler(_ degrees: Double = 0, at middle: CGPoint = CGPoint(x: 400, y: 500)) -> Ruler {
        Ruler(middle: middle, turn: -degrees * .pi / 180, length: 600)
    }

    @Test("A line begins at the nearer edge, from on the ruler or just outside it, and not further off or past its ends")
    func whichEdge() throws {
        let level = ruler()
        let above = try #require(level.edge(at: CGPoint(x: 400, y: 500 - 44 - 17)))
        #expect(abs(above.point.y - 456) < 0.001 && above.out.dy < 0)
        let below = try #require(level.edge(at: CGPoint(x: 200, y: 500 + 44 + 17)))
        #expect(abs(below.point.y - 544) < 0.001 && below.out.dy > 0)
        #expect(try #require(level.edge(at: CGPoint(x: 400, y: 495))).out.dy < 0)
        #expect(try #require(level.edge(at: CGPoint(x: 400, y: 505))).out.dy > 0)
        #expect(level.edge(at: CGPoint(x: 400, y: 500 - 44 - 19)) == nil)
        #expect(level.edge(at: CGPoint(x: 400 + 301, y: 456)) == nil)
        #expect(level.edge(at: CGPoint(x: 400 - 299, y: 456)) != nil)
    }

    @Test("Every point goes straight across onto one line half the pen's width off the edge, with its time, force and tilt")
    func pointsGoStraightAcross() throws {
        let turned = ruler(24)
        let edge = try #require(turned.edge(at: turned.measuredMiddle))
        let origin = CGPoint(x: 30, y: -80)
        let line = RulerLine(edge, halfWidth: 2, zoom: 2, origin: origin)
        for step in 0..<40 {
            var sample = penSample(CGPoint(x: Double(step) * 9, y: 300 - Double(step) * 4 + sin(Double(step)) * 9), t: Double(step))
            sample.force = Float(step) / 40
            let moved = line.takes(sample)
            #expect(moved.t == sample.t && moved.force == sample.force && moved.altitude == sample.altitude && moved.azimuth == sample.azimuth)
            // Half the pen off the edge on the page, so twice that on glass at
            // twice the size.
            let glass = CGPoint(x: Double(moved.x) * 2 + origin.x, y: Double(moved.y) * 2 + origin.y)
            #expect(abs(turned.place(of: glass).y - (-44 - 4)) < 0.01)
            // And no further along than it was.
            let was = CGPoint(x: Double(sample.x) * 2 + origin.x, y: Double(sample.y) * 2 + origin.y)
            #expect(abs(turned.place(of: glass).x - turned.place(of: was).x) < 0.01)
        }
    }

    @Test("On a board the line stops at the board's edge")
    func boardsEdge() throws {
        let level = ruler(45)
        let edge = try #require(level.edge(at: level.measuredMiddle))
        let board = CGRect(x: 0, y: 0, width: 500, height: 500)
        let line = RulerLine(edge, halfWidth: 1, zoom: 1, origin: .zero, limit: board)
        for far in [-5000.0, -300, 0, 300, 5000] {
            let at = line.nearest(to: CGPoint(x: 400 + far, y: 456 - far))
            #expect(board.insetBy(dx: -0.01, dy: -0.01).contains(at))
        }
    }

    @Test("Its angle is read from level, counterclockwise, under 180", arguments: [
        (0.0, 0), (24, 24), (90, 90), (135, 135), (180, 0), (-10, 170), (179.7, 0), (204, 24), (-90, 90),
    ])
    func angle(_ turned: Double, _ read: Int) { #expect(ruler(turned).degrees == read) }

    @Test("Asked for an angle, it turns the short way round its own middle")
    func turnsTheShortWay() {
        for start in stride(from: -200.0, through: 380, by: 17) {
            for wanted in CanvasRuler.angles {
                let from = ruler(start), to = from.turned(to: wanted)
                #expect(to.degrees == wanted)
                #expect(to.middle == from.middle)
                #expect(abs(to.turn - from.turn) <= .pi / 2 + 0.0001)
            }
        }
    }

    @Test("Its numbers are the right way up at every angle")
    func numbersReadUpright() {
        #expect(!ruler(0).readsUpsideDown)
        #expect(!ruler(89).readsUpsideDown)
        #expect(!ruler(90).readsUpsideDown)
        #expect(ruler(91).readsUpsideDown)
        #expect(ruler(180).readsUpsideDown)
        #expect(ruler(270).readsUpsideDown)
        #expect(!ruler(271).readsUpsideDown)
    }

    @Test("It is held at every 15 degrees, more firmly at the quarters and the eighths, and nowhere else")
    func stops() {
        func stop(_ degrees: Double) -> Double? { Ruler.stop(near: degrees * .pi / 180).map { ($0 * 180 / .pi).rounded() } }
        #expect(stop(1.7) == 0)
        #expect(stop(44) == nil || stop(44) == 45)
        #expect(stop(46.7) == 45)
        #expect(stop(31) == 30)
        #expect(stop(31.3) == nil)
        #expect(stop(24) == nil)
        #expect(stop(-88.5) == -90)
    }

    @Test("One finger slides it by as much as the finger goes once it means it, and lifting leaves it there")
    func oneFinger() throws {
        let start = ruler(24)
        var grip = RulerGrip(start)
        grip.land(1, at: CGPoint(x: 100, y: 100), on: start)
        grip.move(1, to: CGPoint(x: 104, y: 100))
        do { let taken = grip.take(); #expect(taken == nil, "a tap moves nothing") }
        #expect(!grip.hasMoved)
        grip.move(1, to: CGPoint(x: 110, y: 100))
        do { let taken = grip.take(); #expect(taken == nil, "it goes from here, not from where the finger landed") }
        grip.move(1, to: CGPoint(x: 130, y: 90))
        let taken = grip.take()
        let next = try #require(taken).ruler
        #expect(next.middle == CGPoint(x: 420, y: 490))
        #expect(next.turn == start.turn)
    }

    @Test("Two fingers turn it and it stays under both; the one left goes on sliding it with no jump")
    func twoFingers() throws {
        var now = ruler()
        var grip = RulerGrip(now)
        let left = CGPoint(x: 200, y: 500), right = CGPoint(x: 600, y: 500)
        grip.land(1, at: left, on: now)
        grip.land(2, at: right, on: now)
        grip.move(2, to: CGPoint(x: 600, y: 490))
        do { let taken = grip.take(); #expect(taken == nil) }
        let to = CGPoint(x: 560, y: 330)
        grip.move(2, to: to)
        let before = now
        let turned = grip.take()
        now = try #require(turned).ruler
        // Under the finger that stayed, the same part of the ruler, up to what
        // the fingers' coming closer took.
        #expect(abs(before.place(of: left).y - now.place(of: left).y) < 3)
        #expect((20...24).contains(now.degrees))
        grip.lift(1, from: now)
        grip.move(2, to: CGPoint(x: to.x + 10, y: to.y))
        let taken = grip.take()
        let slid = try #require(taken).ruler
        #expect(abs(slid.middle.x - now.middle.x - 10) < 0.001 && slid.turn == now.turn)
    }

    @Test("Turning past a stop holds there and then lets go to where the fingers are")
    func holdsAtAStop() throws {
        let start = ruler(40)
        var grip = RulerGrip(start)
        func on(_ degrees: Double) -> CGPoint { CGPoint(x: 400 + 200 * cos(degrees * .pi / 180), y: 500 - 200 * sin(degrees * .pi / 180)) }
        grip.land(1, at: CGPoint(x: 400, y: 500), on: start)
        grip.land(2, at: on(40), on: start)
        grip.move(2, to: on(42))
        do { let taken = grip.take(); #expect(taken == nil) }
        var seen: [Int] = []
        for degrees in stride(from: 42.0, through: 50, by: 0.25) {
            grip.move(2, to: on(degrees))
            let taken = grip.take()
            let next = try #require(taken)
            if next.stop != nil { #expect(next.ruler.degrees == 45) }
            seen.append(next.ruler.degrees)
        }
        // Two degrees went on the finger's first few points.
        #expect(seen.first == 40 && seen.last == 48 && seen.filter { $0 == 45 }.count > 10)
    }

    @Test("A finger that was on it while the Pencil drew has further to go before it moves it")
    func restingFinger() {
        let start = ruler()
        var grip = RulerGrip(start)
        grip.land(1, at: CGPoint(x: 300, y: 500), on: start)
        grip.move(1, to: CGPoint(x: 312, y: 500))
        grip.hold(start)
        grip.move(1, to: CGPoint(x: 330, y: 500))
        do { let taken = grip.take(); #expect(taken == nil) }
        grip.move(1, to: CGPoint(x: 340, y: 500))
        _ = grip.take()
        grip.move(1, to: CGPoint(x: 345, y: 500))
        let taken = grip.take()
        #expect(taken?.ruler.middle.x == 405)
    }

    @Test("Its marks are the page's inches and centimeters at every zoom, never too close to read", arguments: [
        RulerMarks.Unit.inches, .centimeters,
    ])
    func marks(_ unit: RulerMarks.Unit) throws {
        let points = unit == .inches ? 72.0 : 72 / 2.54
        for zoom in [0.02, 0.1, 0.3, 0.7, 1, 1.4, 2.5, 6, 12] {
            let marks = RulerMarks(unit, zoom: zoom, length: 700).marks
            #expect(marks.first?.number == 0)
            #expect(marks.count <= 160)
            for (one, next) in zip(marks, marks.dropFirst()) { #expect(next.at - one.at >= 6.99 || marks.count <= 2) }
            for mark in marks {
                guard let number = mark.number else { continue }
                #expect(abs(mark.at - RulerMarks.margin - Double(number) * points * zoom) < 0.01)
                #expect(mark.at <= 700 - RulerMarks.margin + 0.01)
            }
        }
    }

    @Test("A line gone over along the edge is never read as a scribble, at any angle", arguments: [0.0, 24, 45, 90, 133])
    func neverAScribble(_ degrees: Double) throws {
        let turned = ruler(degrees)
        let line = RulerLine(try #require(turned.edge(at: turned.measuredMiddle)), halfWidth: 1, zoom: 1, origin: .zero)
        for (passes, length) in [(4, 120.0), (6, 60), (9, 200), (12, 30)] {
            var t = 0.0
            let samples = (0..<passes).flatMap { pass in
                (0..<12).map { step -> PenSample in
                    t += 1.0 / 120
                    let along = Double(pass.isMultiple(of: 2) ? step : 11 - step) / 11 * length
                    let at = CGPoint(
                        x: turned.measuredMiddle.x + turned.along.dx * along + sin(t * 90) * 3,
                        y: turned.measuredMiddle.y + turned.along.dy * along + cos(t * 70) * 3
                    )
                    return line.takes(penSample(at, t: t))
                }
            }
            let written = InkStroke.drawn(testPen, through: [turned.measuredMiddle, CGPoint(x: turned.measuredMiddle.x + 8, y: turned.measuredMiddle.y + 6)])
            let live = LiveStroke(pen: testPen)
            live.add(samples)
            let stroke = try #require(live.finish(id: StrokeID(), created: Date()))
            let reading = ScribbleReading.measure(stroke: 1, in: [written, stroke])
            #expect(reading.shape != .scribble, "\(passes) passes of \(length) at \(degrees): \(reading)")
            #expect(reading.subject == nil)
        }
    }
}

@Suite("The ruler over pages")
@MainActor
final class RulerCanvasTests: HostingSuite {
    private func pages(
        _ reporter: RecordingReporter, _ count: Int = 1, tool: CanvasTool = .pen(testPen), scrolling: PageScrolling = .builtIn
    ) throws -> (PagedCanvasController, [PageDescriptor], PageCanvasController, CanvasRuler) {
        let runtime = hosted(reporter, scrolling: scrolling)
        let pages = descriptors(count)
        runtime.setPages(pages, seq: StructureSeq(1), answering: nil)
        for page in pages { installBlank(page.id, on: runtime) }
        tell(runtime, tool: tool, scrolling: scrolling)
        let canvas = try #require(runtime.canvases[pages[0].id])
        return (runtime, pages, canvas, try #require(runtime.ruler))
    }

    private func tell(_ runtime: PagedCanvasController, tool: CanvasTool = .pen(testPen), scrolling: PageScrolling = .builtIn, out: Bool = true) {
        runtime.apply(CanvasEnvironment(tool: tool, theme: .macaron, appearance: .light, scrolling: scrolling, isRulerOut: out))
    }

    /// The page point under a point of the glass.
    private func onPage(_ glass: CGPoint, _ runtime: PagedCanvasController, _ page: PageDescriptor) throws -> CGPoint {
        let place = try #require(runtime.placeOnGlass(of: page.id))
        return CGPoint(x: (glass.x - place.origin.x) / place.zoom, y: (glass.y - place.origin.y) / place.zoom)
    }

    /// The ruler turned to `degrees`, where it lies.
    private func turn(_ ruler: CanvasRuler, _ degrees: Int) { ruler.turn(to: degrees) }

    private func draw(_ canvas: PageCanvasController, _ points: [CGPoint]) {
        canvas.toolBegan([penSample(points[0])])
        for (index, point) in points.enumerated().dropFirst() { canvas.toolMoved([penSample(point, t: Double(index) / 120)]) }
        canvas.toolEnded([])
    }

    @Test("A stroke begun at the edge lands on it whole, wherever the hand went, and is ordinary ink with one report", arguments: [0, 30, 45, 90])
    func lineRunsAlongTheEdge(_ degrees: Int) throws {
        let reporter = RecordingReporter()
        let (runtime, pages, canvas, ruler) = try pages(reporter)
        turn(ruler, degrees)
        let start = try onPage(ruler.ruler.measuredMiddle, runtime, pages[0])
        let along = ruler.ruler.along, across = ruler.ruler.across
        draw(canvas, (0..<30).map { step in
            let far = Double(step) * 6, off = sin(Double(step)) * 25
            return CGPoint(x: start.x + along.dx * far + across.dx * off, y: start.y + along.dy * far + across.dy * off)
        })
        #expect(reporter.inkChanges.count == 1)
        let stroke = try #require(reporter.inkChanges.last?.ink.strokes.first)
        #expect(stroke.pen == testPen)
        #expect(stroke.samples.count > 20)
        let zoom = try #require(runtime.placeOnGlass(of: pages[0].id)).zoom
        let half = testPen.widthPoints / 2
        for sample in stroke.samples {
            let off = (sample.point.x - start.x) * across.dx + (sample.point.y - start.y) * across.dy
            #expect(abs(off + half) < 0.02 / zoom + 0.01)
        }
        _ = runtime.retireAll()
    }

    @Test("On a sticky note a line runs along it as on the page, and is the note's")
    func onANote() throws {
        let reporter = RecordingReporter()
        let (runtime, pages, canvas, ruler) = try pages(reporter)
        let start = try onPage(ruler.ruler.measuredMiddle, runtime, pages[0])
        let note = Layer(
            id: LayerID(), transform: .unitSquare(to: PageRect(x: start.x - 40, y: start.y - 78, width: 168, height: 156)),
            payload: .sticky(.new(StickyNote.colors[0])), raised: 5_000
        )
        canvas.setLayers([note])
        draw(canvas, (0..<20).map { CGPoint(x: start.x + Double($0) * 5, y: start.y + sin(Double($0)) * 20) })
        let stroke = try #require(reporter.inkChanges.last?.ink.strokes.last)
        #expect(stroke.hold?.layer == note.id && stroke.bounds.height < testPen.widthPoints + 0.1)
        _ = runtime.retireAll()
    }

    @Test("A stroke begun away from it, another tool, and any stroke once it is away are the hand's own")
    func elsewhereIsUntouched() throws {
        let reporter = RecordingReporter()
        let (runtime, pages, canvas, ruler) = try pages(reporter)
        let far = CGPoint(x: ruler.ruler.middle.x, y: ruler.ruler.middle.y - 44 - 30)
        let start = try onPage(far, runtime, pages[0])
        // Through the ruler, from outside it.
        let across = (0..<20).map { CGPoint(x: start.x + Double($0), y: start.y + Double($0) * 8) }
        draw(canvas, across)
        let through = try #require(reporter.inkChanges.last?.ink.strokes.last)
        #expect(through.bounds.height > 120)

        let edge = try onPage(ruler.ruler.measuredMiddle, runtime, pages[0])
        tell(runtime, out: false)
        #expect(!ruler.isOut)
        draw(canvas, (0..<20).map { CGPoint(x: edge.x + Double($0), y: edge.y + Double($0) * 8) })
        let after = try #require(reporter.inkChanges.last?.ink.strokes.last)
        #expect(after.bounds.height > 120)
        _ = runtime.retireAll()
    }

    @Test("The highlighter's line runs along it too, and no hold or straightening touches a ruler's line")
    func noHoldAtTheEdge() async throws {
        let reporter = RecordingReporter()
        let marker = InkEngine.defaults(.highlighter, color: RGBA8(red: 255, green: 220, blue: 0, alpha: 255))
        let (runtime, pages, canvas, ruler) = try pages(
            reporter, tool: .pen(marker, straightens: true, hold: PenHold(seconds: 0.05, selects: true, selectsByPress: true))
        )
        turn(ruler, 0)
        let start = try onPage(ruler.ruler.measuredMiddle, runtime, pages[0])
        canvas.toolBegan([penSample(start)])
        for step in 1..<20 { canvas.toolMoved([penSample(CGPoint(x: start.x + Double(step) * 5, y: start.y - 4), t: Double(step) / 120)]) }
        try await Task.sleep(for: .milliseconds(200))
        canvas.toolMoved([penSample(CGPoint(x: start.x + 95, y: start.y - 4), t: 0.4)])
        canvas.toolEnded([])
        let change = try #require(reporter.inkChanges.last)
        #expect(reporter.drawnStrokes.isEmpty, "nothing turned it")
        let stroke = try #require(change.ink.strokes.first)
        #expect(!stroke.isHeldShape)
        #expect(stroke.samples.allSatisfy { abs($0.point.y - (start.y - marker.widthPoints / 2)) < 0.05 })
        _ = runtime.retireAll()
    }

    @Test("Fingers move and turn it; none does while the Pencil is on the page")
    func fingersAndThePencil() throws {
        let reporter = RecordingReporter()
        let (runtime, pages, canvas, ruler) = try pages(reporter)
        let start = ruler.ruler
        ruler.land(1, at: start.middle)
        #expect(ruler.isHeld)
        ruler.move(1, to: CGPoint(x: start.middle.x + 10, y: start.middle.y))
        ruler.follow()
        ruler.move(1, to: CGPoint(x: start.middle.x + 10, y: start.middle.y + 60))
        ruler.follow()
        #expect(ruler.ruler.middle == CGPoint(x: start.middle.x, y: start.middle.y + 60))

        let held = ruler.ruler
        let edge = try onPage(held.measuredMiddle, runtime, pages[0])
        canvas.toolBegan([penSample(edge)])
        ruler.move(1, to: CGPoint(x: start.middle.x + 90, y: start.middle.y + 160))
        ruler.follow()
        #expect(ruler.ruler == held)
        canvas.toolMoved([penSample(CGPoint(x: edge.x + 100, y: edge.y + 9), t: 0.1)])
        canvas.toolEnded([])
        // Still down, a little further: it is resting there.
        ruler.move(1, to: CGPoint(x: start.middle.x + 100, y: start.middle.y + 170))
        ruler.follow()
        #expect(ruler.ruler == held)
        ruler.lift(1)
        #expect(!ruler.isHeld)
        #expect(ruler.ruler == held)
        _ = runtime.retireAll()
    }

    @Test("A pan and a zoom carry it by its measured edge, and its marks open out with the page")
    func goesWithThePage() throws {
        let reporter = RecordingReporter()
        let (runtime, pages, canvas, ruler) = try pages(reporter)
        turn(ruler, 30)
        let point = try onPage(ruler.ruler.measuredMiddle, runtime, pages[0])
        canvas.zoomForScreenshot(2.5)
        let place = try #require(runtime.placeOnGlass(of: pages[0].id))
        let now = try onPage(ruler.ruler.measuredMiddle, runtime, pages[0])
        let glass = CGPoint(x: place.origin.x + point.x * place.zoom, y: place.origin.y + point.y * place.zoom)
        // On the same page point, unless that has gone past the window.
        if runtime.rulerWindow.insetBy(dx: 50, dy: 50).contains(glass) {
            #expect(hypot(now.x - point.x, now.y - point.y) < 0.5)
        }
        #expect(ruler.ruler.degrees == 30)
        canvas.scrollView.contentOffset.y += 40
        let after = try onPage(ruler.ruler.measuredMiddle, runtime, pages[0])
        #expect(hypot(after.x - now.x, after.y - now.y) < 0.5)
        _ = runtime.retireAll()
    }

    @Test("It is pushed along rather than lost, however far the page goes")
    func neverLost() throws {
        let reporter = RecordingReporter()
        let (runtime, _, canvas, ruler) = try pages(reporter)
        canvas.zoomForScreenshot(4)
        for step in 0..<60 {
            canvas.scrollView.contentOffset = CGPoint(x: Double(step) * 37, y: Double(step * 61 % 2000))
            #expect(runtime.rulerWindow.insetBy(dx: -0.01, dy: -0.01).contains(ruler.ruler.middle))
        }
        ruler.land(1, at: ruler.ruler.middle)
        ruler.move(1, to: CGPoint(x: -9000, y: 9000))
        ruler.follow()
        ruler.move(1, to: CGPoint(x: -9900, y: 9900))
        ruler.follow()
        #expect(runtime.rulerWindow.insetBy(dx: -0.01, dy: -0.01).contains(ruler.ruler.middle))
        ruler.lift(1)
        _ = runtime.retireAll()
    }

    @Test("Pages turned one at a time go by under it, and a line along it lands on the page in front")
    func turningPages() throws {
        let reporter = RecordingReporter()
        let (runtime, pages, _, ruler) = try pages(reporter, 3)
        turn(ruler, 45)
        let lay = ruler.ruler
        runtime.scroll(to: pages[1].id)
        runtime.scrollView.setContentOffset(runtime.restingOffset(at: 1), animated: false)
        runtime.scrollViewDidEndDecelerating(runtime.scrollView)
        #expect(runtime.currentPageID == pages[1].id)
        #expect(ruler.ruler == lay)
        let canvas = try #require(runtime.canvases[pages[1].id])
        let start = try onPage(lay.measuredMiddle, runtime, pages[1])
        draw(canvas, (0..<10).map { CGPoint(x: start.x + Double($0) * 9, y: start.y) })
        let stroke = try #require(reporter.inkChanges.last?.ink.strokes.first)
        #expect(stroke.bounds.height > 30, "along a ruler at 45 degrees")
        _ = runtime.retireAll()
    }

    @Test("In one long scroll it goes with the page it lies on")
    func inAStrip() throws {
        let reporter = RecordingReporter()
        var scrolling = PageScrolling.builtIn
        scrolling.turning = .continuous
        scrolling.direction = .vertical
        let (runtime, pages, _, ruler) = try pages(reporter, 4, scrolling: scrolling)
        let page = try #require(runtime.pageUnderRuler(at: ruler.ruler.measuredMiddle))
        let descriptor = try #require(pages.first { $0.id == page })
        let before = try onPage(ruler.ruler.measuredMiddle, runtime, descriptor)
        let was = ruler.ruler.middle.y
        runtime.scrollView.contentOffset.y += 120
        #expect(abs(ruler.ruler.middle.y - (was - 120)) < 0.5)
        let after = try onPage(ruler.ruler.measuredMiddle, runtime, descriptor)
        #expect(hypot(after.x - before.x, after.y - before.y) < 0.5)
        _ = runtime.retireAll()
    }

    @Test("A finger on it is its own, one beside it is the page's, and one that is half of a pinch is the page's")
    func whoseTouch() throws {
        let reporter = RecordingReporter()
        let (runtime, _, _, ruler) = try pages(reporter)
        let on = ruler.ruler.middle
        #expect(ruler.takes(on, at: 10))
        #expect(!ruler.takes(CGPoint(x: on.x, y: on.y + 60), at: 10))
        ruler.land(1, at: on)
        #expect(ruler.takes(CGPoint(x: on.x, y: on.y + 80), at: 10.1), "a second finger beside it turns it")
        ruler.lift(1)
        tell(runtime, out: false)
        _ = runtime.retireAll()
    }

    @Test("It comes back where it was left, turned as it was, and its menu puts it away through the editor")
    func comesBack() throws {
        let reporter = RecordingReporter()
        let (runtime, _, _, ruler) = try pages(reporter)
        ruler.turn(to: 60)
        ruler.land(1, at: ruler.ruler.middle)
        for _ in 0..<2 {
            ruler.move(1, to: CGPoint(x: ruler.ruler.middle.x + 30, y: ruler.ruler.middle.y - 20))
            ruler.follow()
        }
        ruler.lift(1)
        let left = ruler.ruler
        ruler.view.putAway()
        #expect(reporter.rulersPutAway == 1)
        #expect(ruler.isOut, "until the editor says so")
        tell(runtime, out: false)
        #expect(!ruler.isOut)
        tell(runtime, out: true)
        #expect(runtime.ruler === ruler)
        #expect(ruler.ruler == left)
        #expect(ruler.actions.map(\.title) == ["0°", "30°", "45°", "60°", "90°", "Put away ruler"])
        _ = runtime.retireAll()
    }
}
