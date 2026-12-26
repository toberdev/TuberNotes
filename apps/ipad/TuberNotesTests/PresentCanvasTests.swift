import CoreGraphics
import Foundation
import Metal
import QuartzCore
import Synchronization
import Testing
@testable import TNCanvas
@testable import TNModel
import UIKit

/// The page as an audience has it, the laser, and where My notes are written,
/// each through the entry points the Pencil and the editor have
/// (`Docs/Contract.md`, *Presenting*).
@Suite("Presenting on the canvas", .serialized)
@MainActor
final class PresentCanvasTests: HostingSuite {
    private static let red = RGBA8(red: 0xE6, green: 0x23, blue: 0x2E, alpha: 0xFF)

    private func environment(_ tool: CanvasTool = .pen(testPen), _ audience: AudienceSetup? = AudienceSetup(showsWholePage: true, isBlank: false), reading: Bool = false, aside: CanvasTool? = nil) -> CanvasEnvironment {
        CanvasEnvironment(tool: tool, theme: .macaron, appearance: .light, isReading: reading, audience: audience, asideTool: aside)
    }

    private func picture(_ color: UIColor = .white) -> Composite {
        let image = UIGraphicsImageRenderer(size: CGSize(width: 61, height: 79)).image { context in
            color.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 61, height: 79))
        }
        return Composite(image: image.cgImage!)
    }

    /// `count` pages with their pictures, the first of them being read, and the
    /// other screen beside them in the same window.
    private func presented(_ reporter: RecordingReporter, _ count: Int = 1, pictured: Bool = true, size: CGSize = CGSize(width: 640, height: 360)) -> (PagedCanvasController, [PageID], AudienceView) {
        let runtime = hosted(reporter), pages = descriptors(count)
        runtime.setPages(pages, seq: StructureSeq(1), answering: nil)
        for page in pages {
            runtime.installContent(.editable(id: page.id, ink: strokeDrawing(strokes: 3), layers: [], composite: pictured ? picture() : nil, inkSeq: InkSeq(1)))
        }
        let screen = runtime.audienceView(frames: 60) as! AudienceView
        screen.frame = CGRect(origin: CGPoint(x: 40, y: 700), size: size)
        runtime.view.window!.addSubview(screen)
        return (runtime, pages.map(\.id), screen)
    }

    private struct Pixels {
        let bytes: [UInt8], width: Int, height: Int
        /// How many are like `color`, and the middle of them, as shares of the
        /// picture.
        func like(_ color: (r: Int, g: Int, b: Int), within: Int = 60) -> (count: Int, at: CGPoint) {
            var sum = CGPoint.zero, count = 0
            for y in 0..<height {
                for x in 0..<width {
                    let at = (y * width + x) * 4
                    guard bytes[at + 3] > 200, abs(Int(bytes[at + 2]) - color.r) < within, abs(Int(bytes[at + 1]) - color.g) < within, abs(Int(bytes[at]) - color.b) < within else { continue }
                    sum.x += CGFloat(x)
                    sum.y += CGFloat(y)
                    count += 1
                }
            }
            guard count > 0 else { return (0, .zero) }
            return (count, CGPoint(x: sum.x / CGFloat(count * width), y: sum.y / CGFloat(count * height)))
        }
    }

    private func pixels(_ canvas: PageCanvasController, _ screen: AudienceView? = nil) throws -> Pixels {
        let glass = try screen.map { try #require($0.surfaceForTesting).glass }
        let read = canvas.surface.renderer.pixels(of: glass)
        return Pixels(bytes: read.bytes, width: read.width, height: read.height)
    }

    /// What the canvas said of itself, but for which pages it is ready for.
    private func told(_ reporter: RecordingReporter) -> [String] { reporter.sequence.filter { $0 != "windowChanged" } }

    private func onScreen(_ screen: AudienceView, _ page: PageID) async throws {
        try await waitUntil { screen.page == page }
    }

    // MARK: What is there

    @Test("It is black until the page's picture is there, shows the page, and goes black again in the same pass; put away, the page has nothing left of it")
    func comesAndGoes() async throws {
        let reporter = RecordingReporter()
        let (runtime, pages, screen) = presented(reporter, pictured: false)
        let canvas = try #require(runtime.canvases[pages[0]])
        #expect(screen.page == nil, "nothing is presented")
        runtime.apply(environment())
        for _ in 0..<20 { await hop() }
        #expect(screen.page == nil && screen.backgroundColor == .black && canvas.surface.renderer.audienceCount == 0, "ink that something may lie on is not shown before it")
        runtime.updateComposite(on: pages[0], picture(), layers: [])
        try await onScreen(screen, pages[0])
        #expect(try pixels(canvas, screen).like((0, 0, 0)).count > 100, "its ink")

        runtime.apply(environment(.pen(testPen), AudienceSetup(showsWholePage: true, isBlank: true)))
        #expect(screen.page == nil && screen.subviews.isEmpty && canvas.surface.renderer.audienceCount == 0)
        runtime.apply(environment())
        try await onScreen(screen, pages[0])
        runtime.apply(environment(.pen(testPen), nil))
        #expect(screen.page == nil && canvas.surface.renderer.audienceCount == 0 && !canvas.hasAudience)
        #expect(told(reporter).isEmpty)
        _ = runtime.retireAll()
    }

    @Test("The whole page stands still while it is moved and zoomed on the iPad, and only the page follows it there")
    func follows() async throws {
        let reporter = RecordingReporter()
        let (runtime, pages, screen) = presented(reporter)
        let canvas = try #require(runtime.canvases[pages[0]]), renderer = canvas.surface.renderer
        runtime.apply(environment())
        try await onScreen(screen, pages[0])
        func camera() throws -> AudienceCamera {
            let glass = try #require(screen.surfaceForTesting).glass
            return try #require(renderer.camera(of: glass))
        }
        let whole = try camera()
        #expect(abs(whole.zoom - 360 / 792) < 0.001 && abs(whole.centre.x - 306) < 0.1)
        canvas.scrollView.setZoomScale(canvas.scrollView.minimumZoomScale * 3, animated: false)
        canvas.scrollView.contentOffset.y += 60
        try await Task.sleep(for: .milliseconds(200))
        #expect(try camera() == whole)
        runtime.apply(environment(.pen(testPen), AudienceSetup(showsWholePage: false, isBlank: false)))
        let goal = try #require(runtime.audienceCamera(of: canvas, in: screen.bounds.size, whole: false))
        #expect(goal.zoom > whole.zoom * 1.2)
        try await waitUntil { (try? camera()) == goal }
        _ = runtime.retireAll()
    }

    @Test("The other screen asks for no frames once nothing has changed for a while, and has the next stroke all the same")
    func restsBetweenChanges() async throws {
        let reporter = RecordingReporter()
        let (runtime, pages, screen) = presented(reporter)
        let canvas = try #require(runtime.canvases[pages[0]]), renderer = canvas.surface.renderer
        runtime.apply(environment())
        try await onScreen(screen, pages[0])
        let glass = try #require(screen.surfaceForTesting).glass
        try await waitUntil { renderer.isResting(glass) }
        #expect(!renderer.isResting(canvas.surface.glass))
        penDown(on: canvas, at: CGPoint(x: 100, y: 500))
        penMoves(on: canvas, through: (1..<30).map { CGPoint(x: 100 + Double($0) * 12, y: 500) })
        #expect(!renderer.isResting(glass))
        penUp(on: canvas, at: CGPoint(x: 460, y: 500))
        // It rests again only once it has drawn the stroke.
        try await waitUntil { renderer.isResting(glass) }
        _ = runtime.retireAll()
    }

    @Test("Ink is there as it is drawn; the point under a hovering pen and the eraser's ring are the iPad's alone; the laser is on both")
    func whatIsThere() async throws {
        let reporter = RecordingReporter()
        let (runtime, pages, screen) = presented(reporter)
        let canvas = try #require(runtime.canvases[pages[0]]), renderer = canvas.surface.renderer
        runtime.apply(environment())
        try await onScreen(screen, pages[0])
        let before = try pixels(canvas, screen).like((0, 0, 0)).count
        penDown(on: canvas, at: CGPoint(x: 100, y: 500))
        penMoves(on: canvas, through: (1..<30).map { CGPoint(x: 100 + Double($0) * 12, y: 500) })
        #expect(try pixels(canvas, screen).like((0, 0, 0)).count > before, "before the Pencil lifts")
        penUp(on: canvas, at: CGPoint(x: 460, y: 500))

        let quiet = try pixels(canvas, screen).bytes
        renderer.setHover(InkRenderer.Spot(centre: SIMD2(300, 640), radius: 20, color: SIMD4(0, 0, 1, 1)))
        #expect(try pixels(canvas).like((0, 0, 255)).count > 100)
        #expect(try pixels(canvas, screen).bytes == quiet)
        renderer.setHover(nil)

        runtime.apply(environment(.laser(Self.red)))
        canvas.point(.began, at: [penSample(CGPoint(x: 306, y: 640))])
        // It comes on over a moment.
        try await Task.sleep(for: .seconds(LaserTrail.goes + 0.05))
        let here = try pixels(canvas).like((0xE6, 0x23, 0x2E)), there = try pixels(canvas, screen).like((0xE6, 0x23, 0x2E))
        #expect(here.count > 50 && there.count > 5)
        #expect(abs(there.at.x - 0.5) < 0.02 && abs(there.at.y - 640 / 792) < 0.02, "\(there)")
        canvas.point(.cancelled, at: [])
        _ = runtime.retireAll()
    }

    @Test("A page turned comes in once it is drawn, and nothing of the last one is kept; an audience of two each has it")
    func turns() async throws {
        let reporter = RecordingReporter()
        let (runtime, pages, screen) = presented(reporter, 3)
        let small = runtime.audienceView(frames: 30) as! AudienceView
        small.frame = CGRect(x: 40, y: 500, width: 288, height: 162)
        runtime.view.window!.addSubview(small)
        runtime.apply(environment())
        try await onScreen(screen, pages[0])
        try await onScreen(small, pages[0])
        settle(runtime, at: 1)
        try await onScreen(screen, pages[1])
        try await onScreen(small, pages[1])
        try await waitUntil { screen.subviews.count == 1 && small.subviews.count == 1 }
        #expect(runtime.canvases[pages[0]].map { $0.surface.renderer.audienceCount } ?? 0 == 0)
        #expect(runtime.canvases[pages[1]]?.surface.renderer.audienceCount == 2)
        _ = runtime.retireAll()
        #expect(screen.page == nil && small.page == nil)
    }

    @Test("Words are there as they are typed, though the box they are in is the iPad's")
    func typing() async throws {
        let reporter = RecordingReporter()
        let (runtime, pages, screen) = presented(reporter)
        let canvas = try #require(runtime.canvases[pages[0]])
        runtime.apply(environment(.text(TextTyping.builtIn.style, .leading)))
        try await onScreen(screen, pages[0])
        let before = try pixels(canvas, screen).bytes
        let layer = textLayer("Osmosis goes one way", x: 100, y: 500, width: 400)
        guard case .text(let text) = layer.payload else { return }
        runtime.beginTextEditing(on: pages[0], TextEditStart(layer: layer.id, text: text, caret: 0))
        try await waitUntil { (try? pixels(canvas, screen).bytes != before) == true }
        _ = runtime.retireAll()
    }

    @Test("A layer over the one written on is over the ink and the words typed there too, and stays with the page as the view moves")
    func plies() async throws {
        let reporter = RecordingReporter()
        let (runtime, pages, screen) = presented(reporter)
        let canvas = try #require(runtime.canvases[pages[0]])
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        // The middle third of the page, both ways.
        let over = UIGraphicsImageRenderer(size: CGSize(width: 60, height: 78), format: format).image { context in
            UIColor(red: 0, green: 0, blue: 1, alpha: 1).setFill()
            context.fill(CGRect(x: 20, y: 26, width: 20, height: 26))
        }
        runtime.updateComposite(on: pages[0], Composite(image: picture().image, over: over.cgImage), layers: [])
        runtime.apply(environment(.text(TextTyping.builtIn.style, .leading)))
        try await onScreen(screen, pages[0])
        func blue() throws -> (count: Int, at: CGPoint) { try pixels(canvas, screen).like((0, 0, 255)) }
        let whole = try blue()
        #expect(whole.count > 1_000 && abs(whole.at.x - 0.5) < 0.02 && abs(whole.at.y - 0.5) < 0.02)

        let layer = textLayer("Osmosis goes one way, and one way only", x: 210, y: 380, width: 190)
        guard case .text(let text) = layer.payload else { return }
        let before = try pixels(canvas, screen).bytes
        runtime.beginTextEditing(on: pages[0], TextEditStart(layer: layer.id, text: text, caret: 0))
        try await Task.sleep(for: .milliseconds(400))
        #expect(try pixels(canvas, screen).bytes == before, "the words are beneath it")

        canvas.scrollView.setZoomScale(canvas.scrollView.minimumZoomScale * 2, animated: false)
        runtime.apply(environment(.text(TextTyping.builtIn.style, .leading), AudienceSetup(showsWholePage: false, isBlank: false)))
        let glass = try #require(screen.surfaceForTesting).glass, page = canvas.geometry.rect
        // The keyboard can move the page once more.
        func isThere() -> Bool { canvas.surface.renderer.camera(of: glass) == runtime.audienceCamera(of: canvas, in: screen.bounds.size, whole: false) }
        try await waitUntil { isThere() }
        try await Task.sleep(for: .milliseconds(500))
        try await waitUntil { isThere() }
        let goal = try #require(canvas.surface.renderer.camera(of: glass)), origin = goal.origin(in: screen.bounds.size)
        let there = CGRect(x: page.width / 3, y: page.height / 3, width: page.width / 3, height: page.height / 3)
            .applying(CGAffineTransform(a: goal.zoom, b: 0, c: 0, d: goal.zoom, tx: origin.x, ty: origin.y)).intersection(screen.bounds)
        let moved = try blue()
        #expect(abs(moved.at.x - there.midX / screen.bounds.width) < 0.02 && abs(moved.at.y - there.midY / screen.bounds.height) < 0.02)
        _ = runtime.retireAll()
    }

    @Test("A frame the system gave out before the view took another size is left alone, and drawn in the next")
    func staleFrame() throws {
        let renderer = InkRenderer(), glass = renderer.openAudience()
        let size = CGSize(width: 320, height: 180)
        renderer.look(glass, from: .whole(CGRect(x: 0, y: 0, width: 612, height: 792), in: size), size: size, pixels: (640, 360), atOnce: true)
        #expect(!renderer.renderIfOwed(into: try StaleDrawable(renderer.device, width: 576, height: 324), for: glass))
        renderer.dropAudience(glass)
    }

    // MARK: The laser

    @Test("It reports nothing, leaves the ink and the undo alone, holds nothing back, and its light is gone soon after")
    func laser() async throws {
        let reporter = RecordingReporter()
        let (runtime, pages, _) = presented(reporter)
        let canvas = try #require(runtime.canvases[pages[0]]), renderer = canvas.surface.renderer, ink = canvas.ink
        try await waitUntil { renderer.pixels().width > 100 }
        let now = Mutex(100.0)
        renderer.setClock { now.withLock { $0 } }
        runtime.apply(environment(.laser(Self.red)))
        canvas.point(.began, at: [penSample(CGPoint(x: 100, y: 200))])
        #expect(renderer.isLaserLit && !canvas.isStrokeInFlight && !runtime.isStrokeInFlight)
        canvas.point(.moved, at: (1..<40).map { penSample(CGPoint(x: 100 + $0 * 5, y: 200)) })
        canvas.point(.ended, at: [])
        #expect(renderer.isLaserLit, "it goes in its own time")
        now.withLock { $0 += LaserTrail.stays + LaserTrail.fades + 0.01 }
        _ = renderer.pixels()
        #expect(!renderer.isLaserLit)
        #expect(canvas.ink == ink && reporter.inkChanges.isEmpty && told(reporter).isEmpty)
        // A page open to read has it too, and only it.
        runtime.apply(environment(.laser(Self.red), reading: true))
        canvas.point(.began, at: [penSample(CGPoint(x: 100, y: 200))])
        #expect(renderer.isLaserLit)
        // Another tool in hand puts it out.
        runtime.apply(environment(.pen(testPen)))
        canvas.point(.moved, at: [penSample(CGPoint(x: 100, y: 240))])
        now.withLock { $0 += LaserTrail.stays + LaserTrail.fades + 0.01 }
        _ = renderer.pixels()
        #expect(!renderer.isLaserLit)
        _ = runtime.retireAll()
    }

    @Test("The Pencil points with it, and so does one finger, whether or not the notebook is open to read; with any other tool in hand no finger does")
    func whoPoints() throws {
        let reporter = RecordingReporter()
        let (runtime, pages, _) = presented(reporter)
        let canvas = try #require(runtime.canvases[pages[0]]), pencil = NSNumber(value: UITouch.TouchType.pencil.rawValue)
        let inputs = canvas.scrollView.gestureRecognizers?.compactMap { $0 as? InkInputRecognizer } ?? []
        let pen = try #require(inputs.first), finger = try #require(inputs.last)
        #expect(pen !== finger && finger.allowedTouchTypes == [NSNumber(value: UITouch.TouchType.direct.rawValue)])
        for reading in [false, true] {
            runtime.apply(environment(.laser(Self.red), reading: reading))
            #expect(pen.isEnabled)
            #if !targetEnvironment(simulator)
            // In a simulator a finger is the Pencil.
            #expect(finger.isEnabled)
            #endif
            #expect(!runtime.scrollView.panGestureRecognizer.allowedTouchTypes.contains(pencil), "it points, and moves nothing")
            #expect(canvas.scrollView.panGestureRecognizer.minimumNumberOfTouches == 2)
            runtime.apply(environment(.pen(testPen), reading: reading))
            #expect(pen.isEnabled == !reading && !finger.isEnabled)
        }
        _ = runtime.retireAll()
    }

    // MARK: My notes

    private func aside(_ runtime: PagedCanvasController, width: CGFloat = 720) -> AsideCanvas {
        let view = runtime.asideView() as! AsideCanvas
        view.frame = CGRect(x: 20, y: 40, width: width, height: 200)
        runtime.view.window!.addSubview(view)
        view.layoutIfNeeded()
        return view
    }

    private func write(_ view: AsideCanvas, from: CGPoint, to: CGPoint) {
        view.took(.began, [penSample(from)])
        let step = CGPoint(x: (to.x - from.x) / 12, y: (to.y - from.y) / 12)
        for n in 1..<12 {
            let at = CGPoint(x: from.x + step.x * CGFloat(n), y: from.y + step.y * CGFloat(n))
            view.took(.moved, [penSample(at, t: Double(n) / 100)])
        }
        view.took(.ended, [penSample(to, t: 0.2)])
    }

    @Test("They are written in with the pen and rubbed out with the eraser, reported at each lift beside their own page, and are on no part of the page or of what an audience has")
    func aside() async throws {
        let reporter = RecordingReporter()
        let (runtime, pages, screen) = presented(reporter, 2)
        runtime.apply(environment(aside: .pen(testPen)))
        try await onScreen(screen, pages[0])
        let canvas = try #require(runtime.canvases[pages[0]]), page = try pixels(canvas).bytes, shown = try pixels(canvas, screen).bytes
        let view = aside(runtime)
        write(view, from: CGPoint(x: 20, y: 20), to: CGPoint(x: 200, y: 24))
        #expect(reporter.asides.isEmpty, "nothing is written before what is there is known")
        runtime.installAside(Ink(), beside: pages[0])
        write(view, from: CGPoint(x: 20, y: 20), to: CGPoint(x: 200, y: 24))
        write(view, from: CGPoint(x: 20, y: 60), to: CGPoint(x: 200, y: 64))
        #expect(reporter.asides.map(\.page) == [pages[0], pages[0]] && reporter.asides.map(\.ink.strokes.count) == [1, 2])
        #expect(reporter.inkChanges.isEmpty)
        #expect(try pixels(canvas).bytes == page && pixels(canvas, screen).bytes == shown)

        runtime.apply(environment(.laser(Self.red), aside: .eraser(CanvasEraser(.stroke, diameter: 20))))
        write(view, from: CGPoint(x: 100, y: 10), to: CGPoint(x: 100, y: 40))
        #expect(reporter.asides.last?.ink.strokes.count == 1)

        // A tap that puts a menu away is no dot there either.
        let root = try #require(view.window?.rootViewController), before = reporter.asides.count
        runtime.apply(environment(aside: .pen(testPen)))
        root.present(UIViewController(), animated: false)
        view.took(.began, [penSample(CGPoint(x: 300, y: 100))])
        view.took(.ended, [penSample(CGPoint(x: 301, y: 100), t: 0.05)])
        #expect(reporter.asides.count == before && !view.isStrokeInFlight)
        root.dismiss(animated: false)

        // A page turned under the Pencil: the line lands beside the page it was
        // begun beside.
        runtime.apply(environment(aside: .pen(testPen)))
        view.took(.began, [penSample(CGPoint(x: 20, y: 100))])
        view.took(.moved, [penSample(CGPoint(x: 90, y: 100), t: 0.1)])
        runtime.installAside(nil, beside: pages[1])
        #expect(reporter.asides.last?.page == pages[0] && reporter.asides.last?.ink.strokes.count == 2)
        runtime.installAside(strokeDrawing(strokes: 1), beside: pages[1])
        write(view, from: CGPoint(x: 20, y: 20), to: CGPoint(x: 200, y: 24))
        #expect(reporter.asides.last?.page == pages[1] && reporter.asides.last?.ink.strokes.count == 2)

        // Open to read, they are there to read.
        let written = reporter.asides.count
        runtime.apply(environment(reading: true, aside: .pen(testPen)))
        write(view, from: CGPoint(x: 20, y: 140), to: CGPoint(x: 200, y: 140))
        #expect(reporter.asides.count == written)
        _ = runtime.retireAll()
        write(view, from: CGPoint(x: 20, y: 140), to: CGPoint(x: 200, y: 140))
        #expect(reporter.asides.count == written)
    }

    @Test("What was written in a wide window is all there in a narrow one, and the paper is always longer than what is on it")
    func asideWidths() throws {
        let reporter = RecordingReporter()
        let (runtime, pages, _) = presented(reporter), view = aside(runtime)
        runtime.apply(environment(aside: .pen(testPen)))
        runtime.installAside(strokeDrawing(strokes: 30), beside: pages[0])
        let scroll = try #require(view.subviews.compactMap { $0 as? UIScrollView }.first)
        for width in [1100.0, 720, 358, 300] {
            view.frame.size.width = width
            view.layoutIfNeeded()
            let zoom = width / AsideCanvas.width
            #expect(abs(scroll.contentSize.width - width) < 0.5)
            #expect(scroll.contentSize.height >= (view.ink.bounds.maxY + 40) * zoom, "\(width)")
        }
        _ = runtime.retireAll()
    }

    // MARK: Anything at any time

    @Test("Nothing done in any order leaves an audience a page it may not have, reports the laser, or keeps a view that has gone", arguments: [1, 2, 3, 4, 5, 6] as [UInt64])
    func anything(seed: UInt64) async throws {
        var state = seed &* 0x9E37_79B9_7F4A_7C15
        func roll(_ below: Int) -> Int {
            state ^= state << 13; state ^= state >> 7; state ^= state << 17
            return Int(state % UInt64(below))
        }
        let reporter = RecordingReporter()
        let (runtime, pages, screen) = presented(reporter, 4)
        var setup: AudienceSetup?, tool = CanvasTool.pen(testPen), reading = false, extra: AudienceView?, ink = 0
        let view = aside(runtime)
        runtime.installAside(Ink(), beside: pages[0])
        for step in 0..<220 {
            switch roll(13) {
            case 0: setup = AudienceSetup(showsWholePage: roll(2) == 0, isBlank: roll(3) == 0)
            case 1: setup = nil
            case 2: tool = [.pen(testPen), .laser(Self.red), .eraser(CanvasEraser(.standard, diameter: 14)), .lasso(.freehand), .tape(TapeLayer.colors[0])][roll(5)]
            case 3: reading.toggle()
            case 4: settle(runtime, at: roll(4))
            case 5: runtime.updateComposite(on: pages[roll(4)], picture(roll(2) == 0 ? .white : .yellow), layers: [])
            case 6: if let extra { extra.removeFromSuperview() } else { runtime.view.window!.addSubview(screen) }
            case 7:
                let made = runtime.audienceView(frames: 30) as! AudienceView
                made.frame = CGRect(x: 0, y: 0, width: 100 + roll(400), height: 80 + roll(200))
                runtime.view.window!.addSubview(made)
                extra?.removeFromSuperview()
                extra = made
            case 8: screen.frame.size = CGSize(width: roll(700), height: roll(400))
            case 9:
                guard let canvas = runtime.currentPageID.flatMap({ runtime.canvases[$0] }) else { break }
                let phase: InkInputRecognizer.Phase = [.began, .moved, .ended, .cancelled][roll(4)]
                canvas.point(phase, at: [penSample(CGPoint(x: roll(600), y: roll(700)))])
            case 10:
                if tool == .pen(testPen), !reading, let canvas = runtime.currentPageID.flatMap({ runtime.canvases[$0] }) {
                    commitStroke(on: canvas, from: CGPoint(x: roll(500), y: roll(700)), to: CGPoint(x: roll(500), y: roll(700)))
                    ink += 1
                }
            case 11: runtime.installAside(roll(3) == 0 ? nil : strokeDrawing(strokes: roll(4)), beside: pages[roll(4)])
            default: view.took([.began, .moved, .ended, .cancelled][roll(4)], [penSample(CGPoint(x: roll(700), y: roll(190)))])
            }
            runtime.apply(environment(tool, setup, reading: reading, aside: roll(4) == 0 ? nil : .pen(testPen)))
            if setup == nil || setup?.isBlank == true {
                #expect(screen.page == nil && screen.subviews.isEmpty && extra?.subviews.isEmpty != false, "step \(step)")
                #expect(runtime.canvases.values.allSatisfy { $0.surface.renderer.audienceCount == 0 }, "step \(step)")
            } else if let page = screen.page {
                // The last page stays up after its canvas has gone, until the
                // next one is drawn.
                #expect(runtime.canvases[page]?.hasPicture ?? true, "step \(step)")
            }
            if roll(6) == 0 { try await Task.sleep(for: .milliseconds(roll(40))) }
        }
        #expect(reporter.inkChanges.count == ink, "the laser and My notes are no ink of the page's")
        _ = runtime.retireAll()
        #expect(screen.page == nil && extra?.page == nil)
        extra?.removeFromSuperview()
    }
}

/// A frame of another size than the view, as one is that was given out just
/// before the view was laid out again.
private final class StaleDrawable: NSObject, CAMetalDrawable {
    let texture: any MTLTexture
    let layer = CAMetalLayer()
    let presentedTime: CFTimeInterval = 0
    let drawableID = 0

    init(_ device: any MTLDevice, width: Int, height: Int) throws {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: InkRenderer.pixelFormat, width: width, height: height, mipmapped: false)
        descriptor.usage = .renderTarget
        descriptor.storageMode = .private
        texture = try #require(device.makeTexture(descriptor: descriptor))
    }

    func present() {}
    func present(at presentationTime: CFTimeInterval) {}
    func present(afterMinimumDuration duration: CFTimeInterval) {}
    func addPresentedHandler(_ block: @escaping MTLDrawablePresentedHandler) {}
}
