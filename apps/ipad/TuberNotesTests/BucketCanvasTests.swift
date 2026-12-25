import CoreGraphics
import Foundation
import Synchronization
import Testing
@testable import TNCanvas
@testable import TNModel
import UIKit

private let blue = RGBA8(red: 0x1D, green: 0x6F, blue: 0xB8, alpha: 0xFF)
private let gold = RGBA8(red: 0xF2, green: 0xC2, blue: 0x00, alpha: 0xFF)

@MainActor
private func ring(_ x: Double, _ y: Double, _ radius: Double, at time: Int64 = 1000, _ kind: PenKind = .ball, mm: CGFloat = 1) -> InkStroke {
    var pen = InkEngine.defaults(kind, color: RGBA8(red: 0, green: 0, blue: 0, alpha: 255)).width(mm: mm)
    pen.stabilization = 0
    return InkStroke.drawn(pen, through: (0...90).map { step in
        let angle = Double(step) / 90 * 2 * .pi
        return CGPoint(x: x + radius * cos(angle), y: y + radius * sin(angle))
    }).renewed(at: time)
}

@MainActor
private func line(_ from: CGPoint, _ to: CGPoint, at time: Int64 = 2000) -> InkStroke {
    InkStroke.drawn(testPen, through: (0...20).map { CGPoint(x: from.x + (to.x - from.x) * Double($0) / 20, y: from.y + (to.y - from.y) * Double($0) / 20) }).renewed(at: time)
}

/// Paint bucket on a hosted canvas: a tap by the Pencil and by a finger, what
/// it reports and when, and what the erasers and the lasso make of a fill.
@Suite("Canvas: paint bucket")
@MainActor
final class BucketCanvasTests: HostingSuite {
    private func page(_ reporter: RecordingReporter, _ strokes: [InkStroke], tool: CanvasTool = .bucket(blue), count: Int = 1)
        throws -> (PagedCanvasController, [PageDescriptor], PageCanvasController)
    {
        let runtime = hosted(reporter)
        runtime.apply(CanvasEnvironment(tool: tool, theme: .macaron, appearance: .light))
        let pages = descriptors(count)
        runtime.setPages(pages, seq: StructureSeq(1), answering: nil)
        for page in pages { installBlank(page.id, on: runtime) }
        // The page at its size on the glass, which a tap's place is told in.
        runtime.view.layoutIfNeeded()
        runtime.restoreInk(on: pages[0].id, Ink(strokes: strokes), seq: InkSeq(2))
        return (runtime, pages, try #require(runtime.canvases[pages[0].id]))
    }

    private func tap(_ canvas: PageCanvasController, _ x: Double, _ y: Double) {
        penDown(on: canvas, at: CGPoint(x: x, y: y))
        penUp(on: canvas, at: CGPoint(x: x + 1, y: y), t: 0.08)
    }

    private func fills(_ ink: Ink) -> [InkStroke] { ink.strokes.filter(\.isFill) }

    @Test("A tap of the Pencil fills the area it is in, in one report, under its lines, and the page is anyone's again")
    func aTapFills() async throws {
        let reporter = RecordingReporter()
        let (runtime, _, canvas) = try page(reporter, [ring(300, 300, 80)])
        tap(canvas, 300, 300)
        #expect(canvas.isStrokeInFlight, "an undo waits for the area to be found")
        try await waitUntil { !canvas.isStrokeInFlight }
        #expect(reporter.inkChanges.count == 1)
        let fill = try #require(fills(canvas.ink).first)
        #expect(canvas.ink.strokes.count == 2 && fill.pen == .fill(blue) && fill.hasColor(at: CGPoint(x: 360, y: 300)))
        #expect(reporter.inkChanges[0].ink == canvas.ink && reporter.nothingToFill.isEmpty)
        _ = runtime.retireAll()
        #expect(reporter.retired.first?.finalInk == canvas.ink)
    }

    @Test("Where nothing closes the place nothing is filled, and that is said where the tap was")
    func nothingCloses() async throws {
        let reporter = RecordingReporter()
        let (runtime, _, canvas) = try page(reporter, [ring(300, 300, 80)])
        for (x, y) in [(500.0, 500.0), (20, 20)] {
            tap(canvas, x, y)
            try await waitUntil { !canvas.isStrokeInFlight }
        }
        #expect(reporter.inkChanges.isEmpty && fills(canvas.ink).isEmpty)
        #expect(reporter.nothingToFill.count == 2)
        let place = canvas.pageView.convert(CGPoint(x: 500, y: 500), to: runtime.view)
        #expect(reporter.nothingToFill[0].contains(place) && reporter.nothingToFill[0].width == 48)
        _ = runtime.retireAll()
    }

    @Test("A finger fills as the Pencil does, and a drag, a hand beside the Pencil and a double tap do not")
    func aFinger() async throws {
        let reporter = RecordingReporter()
        let (runtime, _, canvas) = try page(reporter, [ring(300, 300, 80), ring(300, 500, 40)])
        canvas.tapped(at: CGPoint(x: 300, y: 300), withFinger: true)
        try await waitUntil { !canvas.isStrokeInFlight }
        #expect(fills(canvas.ink).count == 1)
        canvas.tapped(at: CGPoint(x: 300, y: 500))
        #expect(!canvas.isStrokeInFlight, "the Pencil's tap recognizer is not a second tap of its own")
        canvas.doubleTapped(at: CGPoint(x: 100, y: 100))
        #expect(reporter.textBoxRequests.isEmpty)

        // The Pencil drawn across the page is no tap.
        penDown(on: canvas, at: CGPoint(x: 300, y: 500))
        penMoves(on: canvas, through: (1...20).map { CGPoint(x: 300 + 4 * Double($0), y: 500) })
        #expect(canvas.isStrokeInFlight, "the Pencil is still down")
        penUp(on: canvas, at: CGPoint(x: 380, y: 500))
        #expect(!canvas.isStrokeInFlight)
        // And one the system takes back is none.
        penDown(on: canvas, at: CGPoint(x: 300, y: 500))
        canvas.toolCancelled()
        #expect(!canvas.isStrokeInFlight)
        try await Task.sleep(for: .milliseconds(150))
        #expect(fills(canvas.ink).count == 1 && reporter.inkChanges.count == 1)

        // A hand that comes down while the Pencil is there fills nothing.
        canvas.received(.began, real: [penSample(CGPoint(x: 30, y: 30))], pencil: true)
        canvas.received(.cancelled, real: [], pencil: true)
        canvas.fingerLanded = CACurrentMediaTime()
        canvas.tapped(at: CGPoint(x: 300, y: 500), withFinger: true)
        #expect(!canvas.isStrokeInFlight)
        _ = runtime.retireAll()
    }

    @Test("A tap on color takes the new color as one change in its place, and the same color changes nothing")
    func aTapOnColor() async throws {
        let reporter = RecordingReporter()
        let (runtime, _, canvas) = try page(reporter, [ring(300, 300, 80)])
        tap(canvas, 300, 300)
        try await waitUntil { !canvas.isStrokeInFlight }
        tap(canvas, 320, 300)
        try await waitUntil { !canvas.isStrokeInFlight }
        #expect(reporter.inkChanges.count == 1 && reporter.nothingToFill.isEmpty)
        runtime.apply(CanvasEnvironment(tool: .bucket(gold), theme: .macaron, appearance: .light))
        let before = try #require(fills(canvas.ink).first)
        tap(canvas, 320, 300)
        try await waitUntil { !canvas.isStrokeInFlight }
        let after = try #require(fills(canvas.ink).first)
        #expect(reporter.inkChanges.count == 2 && fills(canvas.ink).count == 1)
        #expect(after.pen == .fill(gold) && after.samples == before.samples && after.created == before.created)
        _ = runtime.retireAll()
    }

    @Test("Ten quick taps are ten fills, each reported, and a tool taken up between the taps and their fills is in hand at once")
    func tenTaps() async throws {
        let reporter = RecordingReporter()
        let rings = (0..<10).map { ring(60 + 110 * Double($0 % 5), 200 + 120 * Double($0 / 5), 40) }
        let (runtime, _, canvas) = try page(reporter, rings)
        for n in 0..<10 { tap(canvas, 60 + 110 * Double(n % 5), 200 + 120 * Double(n / 5)) }
        runtime.apply(testEnvironment)
        #expect(canvas.tool == testEnvironment.tool, "the pen does not wait")
        commitStroke(on: canvas, from: CGPoint(x: 100, y: 600), to: CGPoint(x: 300, y: 600))
        try await waitUntil { !canvas.isStrokeInFlight }
        #expect(fills(canvas.ink).count == 10 && canvas.ink.strokes.count == 21)
        #expect(reporter.inkChanges.count == 11 && reporter.inkChanges.last?.ink == canvas.ink)
        for (n, change) in reporter.inkChanges.enumerated().dropFirst() {
            #expect(change.ink.strokes.count == reporter.inkChanges[n - 1].ink.strokes.count + 1)
        }
        _ = runtime.retireAll()
    }

    @Test("A fill found while the Pencil writes lands when it lifts, after the stroke")
    func underTheNextStroke() async throws {
        let reporter = RecordingReporter()
        let (runtime, _, canvas) = try page(reporter, [ring(300, 300, 80)])
        tap(canvas, 300, 300)
        runtime.apply(testEnvironment)
        penDown(on: canvas, at: CGPoint(x: 100, y: 600))
        penMoves(on: canvas, through: (1..<20).map { CGPoint(x: 100 + Double($0) * 10, y: 600) })
        try await Task.sleep(for: .milliseconds(200))
        #expect(reporter.inkChanges.isEmpty && fills(canvas.ink).isEmpty)
        penUp(on: canvas, at: CGPoint(x: 300, y: 600))
        try await waitUntil { !canvas.isStrokeInFlight }
        #expect(reporter.inkChanges.map(\.ink.strokes.count) == [2, 3] && fills(canvas.ink).count == 1)
        _ = runtime.retireAll()
    }

    @Test("A page let go while its tap is being answered keeps the fill, and a Pencil still down on one that goes fills nothing")
    func whileThePageGoes() async throws {
        let reporter = RecordingReporter()
        let (runtime, pages, canvas) = try page(reporter, [ring(300, 300, 80)], count: 2)
        tap(canvas, 300, 300)
        #expect(canvas.retire() == .deferred)
        settle(runtime, at: 1)
        try await waitUntil { !canvas.isStrokeInFlight }
        #expect(reporter.inkChanges.count == 1 && reporter.inkChanges[0].page == pages[0].id && fills(reporter.inkChanges[0].ink).count == 1)
        settle(runtime, at: 0)
        let again = try #require(runtime.canvases[pages[0].id])
        penDown(on: again, at: CGPoint(x: 100, y: 600))
        again.endUntouchableToolUseNow("a test")
        #expect(!again.isStrokeInFlight)
        try await Task.sleep(for: .milliseconds(100))
        #expect(reporter.nothingToFill.isEmpty)
        _ = runtime.retireAll()
    }

    // MARK: The other tools

    private func filledPage(_ reporter: RecordingReporter, tool: CanvasTool, word: Bool = true) async throws
        -> (PagedCanvasController, PageCanvasController, circle: InkStroke, word: InkStroke, fill: InkStroke)
    {
        let circle = ring(300, 300, 80), word = line(CGPoint(x: 270, y: 300), CGPoint(x: 330, y: 300))
        let ink = Ink(strokes: [circle])
        guard case .area(let outline, let part) = ink.fillArea(at: CGPoint(x: 300, y: 300), zoom: 1, among: []) else { throw CancellationError() }
        let (filled, fill) = ink.adding(fill: blue, outline: outline, part: part, among: [], above: 1500)
        let (runtime, _, canvas) = try page(reporter, filled.strokes + [word], tool: tool)
        return (runtime, canvas, circle, word, fill)
    }

    @Test("The stroke eraser on a filled shape takes the word on it and leaves the color, takes the color with the line round it, and takes bare color by itself")
    func theStrokeEraser() async throws {
        let eraser = CanvasTool.eraser(CanvasEraser(.stroke, diameter: 20))
        do {
            let (runtime, canvas, circle, _, fill) = try await filledPage(RecordingReporter(), tool: eraser)
            commitStroke(on: canvas, from: CGPoint(x: 300, y: 270), to: CGPoint(x: 300, y: 320))
            #expect(canvas.ink.strokes.map(\.id) == [circle.id, fill.id])
            _ = runtime.retireAll()
        }
        do {
            let (runtime, canvas, _, word, _) = try await filledPage(RecordingReporter(), tool: eraser)
            commitStroke(on: canvas, from: CGPoint(x: 300, y: 240), to: CGPoint(x: 300, y: 210))
            #expect(canvas.ink.strokes.map(\.id) == [word.id])
            _ = runtime.retireAll()
        }
        do {
            let reporter = RecordingReporter()
            let (runtime, canvas, circle, word, _) = try await filledPage(reporter, tool: eraser)
            penDown(on: canvas, at: CGPoint(x: 300, y: 250))
            penMoves(on: canvas, through: [CGPoint(x: 310, y: 250)])
            #expect(canvas.ink.strokes.count == 3, "until the Pencil lifts it may yet be for a line")
            penUp(on: canvas, at: CGPoint(x: 320, y: 250))
            #expect(canvas.ink.strokes.map(\.id) == [circle.id, word.id] && reporter.inkChanges.count == 1)
            _ = runtime.retireAll()
        }
    }

    @Test("The other two erasers rub a fill out along their path, and one for highlighter only leaves it")
    func theRubbingErasers() async throws {
        for kind in [CanvasEraser.Kind.standard, .precision] {
            let (runtime, canvas, _, _, fill) = try await filledPage(RecordingReporter(), tool: .eraser(CanvasEraser(kind, diameter: 20)))
            commitStroke(on: canvas, from: CGPoint(x: 200, y: 260), to: CGPoint(x: 400, y: 260))
            let left = try #require(canvas.ink.strokes.first { $0.id == fill.id })
            #expect(!left.hasColor(at: CGPoint(x: 300, y: 260)) && left.hasColor(at: CGPoint(x: 300, y: 285)) && left.hasColor(at: CGPoint(x: 300, y: 235)), "\(kind)")
            // And paint bucket fills the place again.
            runtime.apply(CanvasEnvironment(tool: .bucket(gold), theme: .macaron, appearance: .light))
            let before = fills(canvas.ink).count
            if kind == .precision {
                tap(canvas, 300, 340)
                try await waitUntil { !canvas.isStrokeInFlight }
                #expect(fills(canvas.ink).count == before && fills(canvas.ink)[0].pen == .fill(gold))
            }
            _ = runtime.retireAll()
        }
        for kind in [CanvasEraser.Kind.stroke, .standard, .precision] {
            let reporter = RecordingReporter()
            let (runtime, canvas, _, _, _) = try await filledPage(reporter, tool: .eraser(CanvasEraser(kind, diameter: 20, highlighterOnly: true)))
            commitStroke(on: canvas, from: CGPoint(x: 260, y: 250), to: CGPoint(x: 340, y: 250))
            #expect(reporter.inkChanges.isEmpty || reporter.inkChanges[0].ink == canvas.ink && canvas.ink.strokes.count == 3 && canvas.ink.strokes.allSatisfy(\.mask.isEmpty))
            _ = runtime.retireAll()
        }
    }

    @Test("A lasso round a word on a fill takes the word, one round it all or over its edge takes the fill, and one on bare color takes the fill")
    func theLasso() async throws {
        let (runtime, canvas, circle, word, fill) = try await filledPage(RecordingReporter(), tool: .lasso(.freehand))
        func taken(_ rect: CGRect) -> Set<StrokeID> {
            let corners = [rect.origin, CGPoint(x: rect.maxX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.maxY), CGPoint(x: rect.minX, y: rect.maxY)]
            penDown(on: canvas, at: corners[0])
            penMoves(on: canvas, through: Array(corners.dropFirst()))
            penUp(on: canvas, at: corners[0])
            guard case .strokes(let frame) = canvas.phase else { return [] }
            return frame.strokes
        }
        #expect(taken(CGRect(x: 260, y: 285, width: 80, height: 30)) == [word.id])
        #expect(taken(CGRect(x: 200, y: 200, width: 200, height: 200)) == [circle.id, word.id, fill.id])
        #expect(taken(CGRect(x: 280, y: 200, width: 40, height: 50)) == [circle.id, fill.id])
        #expect(taken(CGRect(x: 280, y: 240, width: 40, height: 20)) == [fill.id])
        #expect(taken(CGRect(x: 420, y: 420, width: 40, height: 20)).isEmpty)
        _ = runtime.retireAll()
    }
}

/// What a frame shows of a fill, read back from the GPU.
@Suite("Canvas: fills on the glass")
@MainActor
final class FillPaintingTests: HostingSuite {
    private struct Glass {
        let renderer = InkRenderer()

        @MainActor init(zoom: Double = 1, offset: CGPoint = .zero) {
            renderer.setPage(CGRect(x: 0, y: 0, width: 400, height: 400), paper: SIMD4(1, 1, 1, 1), outline: .zero, radius: 0, lineWidth: 0)
            renderer.setViewport(size: CGSize(width: 400, height: 400), pixels: (800, 800), zoom: zoom, offset: offset)
        }

        @MainActor func colors(_ points: (Double, Double)..., zoom: Double = 1) -> [RGBA8] {
            let frame = renderer.pixels()
            return points.map { x, y in
                let at = (Int(y * zoom * 2) * frame.width + Int(x * zoom * 2)) * 4
                return RGBA8(red: frame.bytes[at + 2], green: frame.bytes[at + 1], blue: frame.bytes[at], alpha: frame.bytes[at + 3])
            }
        }
    }

    private static let white = RGBA8(red: 255, green: 255, blue: 255, alpha: 255), black = RGBA8(red: 0, green: 0, blue: 0, alpha: 255)

    /// `strokes` and a fill where a tap at `point` puts it.
    static func filled(_ strokes: [InkStroke], at point: CGPoint, _ color: RGBA8 = blue, among times: [Int64] = [], above: Int64 = 9000) throws -> (Ink, InkStroke) {
        let ink = Ink(strokes: strokes)
        guard case .area(let outline, let part) = ink.fillArea(at: point, zoom: 1, among: times) else { throw CancellationError() }
        let (next, fill) = ink.adding(fill: color, outline: outline, part: part, among: times, above: above)
        return (next, fill)
    }

    @Test("Its color is flat to the line, no paper shows beside the line and none past it, at every zoom")
    func toTheLine() throws {
        let (ink, _) = try Self.filled([ring(200, 200, 60)], at: CGPoint(x: 200, y: 200))
        for zoom in [0.25, 0.5, 1, 3.7, 12] {
            // The right of the ring in the middle of the glass.
            let glass = Glass(zoom: zoom, offset: CGPoint(x: 200 - 260 * zoom, y: 200 - 200 * zoom))
            glass.renderer.setInk(ink)
            // From the fill out over the line, a pixel at a time: color, then
            // the line, then paper, and never paper before the line.
            let frame = glass.renderer.pixels()
            var past = false
            for x in max(0, 400 - Int(40 * zoom * 2))..<min(frame.width, 400 + Int(30 * zoom * 2)) {
                let at = (400 * frame.width + x) * 4
                let red = Int(frame.bytes[at + 2]), blueness = Int(frame.bytes[at])
                if red < 20, blueness < 60 { past = true }
                if !past { #expect(red <= 0x1D + 2, "paper beside the line at \(x), zoom \(zoom)") }
                if past { #expect(blueness - red < 60, "color past the line at \(x), zoom \(zoom)") }
            }
            #expect(past)
            let last = (400 * frame.width + min(frame.width - 1, 400 + Int(20 * zoom * 2))) * 4
            #expect(frame.bytes[last + 1] == 255, "and paper after it, zoom \(zoom)")
        }
    }

    @Test("A hole stays paper, a cut is cut out, and a page with no fill holds nothing for them")
    func holesAndCuts() throws {
        let glass = Glass()
        glass.renderer.setInk(Ink(strokes: [ring(200, 200, 80), ring(200, 200, 30)]))
        _ = glass.colors((0, 0))
        #expect(!glass.renderer.holdsFills)
        let (ink, fill) = try Self.filled([ring(200, 200, 80), ring(200, 200, 30)], at: CGPoint(x: 200, y: 145))
        glass.renderer.setInk(ink)
        #expect(glass.colors((200, 145), (200, 200), (255, 200)) == [blue, Self.white, blue])
        #expect(glass.renderer.holdsFills)
        let units = StrokeSample.positionUnits
        let cut = fill.erasing(EraseArea(
            radius: UInt32(8 * units), places: [EraseArea.Place(x: Int32(150 * units), y: Int32(145 * units)), EraseArea.Place(x: Int32(250 * units), y: Int32(145 * units))],
            kind: .precise
        ), replacingLast: false)
        glass.renderer.setInk(Ink(strokes: ink.strokes.map { $0.id == fill.id ? cut : $0 }))
        #expect(glass.colors((200, 145), (200, 156), (200, 134), (255, 200)) == [Self.white, blue, blue, blue])
        glass.renderer.setInk(Ink(strokes: [ring(200, 200, 80)]))
        #expect(glass.colors((200, 145)) == [Self.white] && !glass.renderer.holdsFills)
    }

    @Test("It is under a highlight and every line, a newer fill is over an older, and one dragged goes with its lines")
    func theLayers() throws {
        let marker = InkStroke.drawn(InkEngine.defaults(.highlighter, color: gold).width(mm: 5), through: (0...20).map { CGPoint(x: 160 + 4 * Double($0), y: 220) }).renewed(at: 500)
        let (ink, fill) = try Self.filled([marker, ring(200, 200, 60)], at: CGPoint(x: 200, y: 180))
        let glass = Glass()
        glass.renderer.setInk(ink)
        let seen = glass.colors((200, 180), (200, 220))
        #expect(seen[0] == blue && seen[1] != blue && seen[1] != Self.white, "an older highlight is over it")
        glass.renderer.setInk(ink, hidden: Set(ink.strokes.map(\.id)))
        glass.renderer.setFloating(ink.strokes)
        glass.renderer.moveFloating(by: CGAffineTransform(translationX: 100, y: 40))
        #expect(glass.colors((200, 180), (300, 220), (360, 240)) == [Self.white, blue, Self.black])
        glass.renderer.setFloating([])
        let newer = fill.recolored(gold).renewed(at: 9500)
        glass.renderer.setInk(Ink(strokes: ink.strokes + [newer]))
        #expect(glass.colors((200, 180)) == [gold])
    }

    @Test("Dark paper draws it in the night twin a thumbnail does")
    func onDarkPaper() throws {
        let glass = Glass()
        glass.renderer.setAppearance(.dark)
        let (ink, fill) = try Self.filled([ring(200, 200, 60)], at: CGPoint(x: 200, y: 200))
        glass.renderer.setInk(ink)
        #expect(glass.colors((200, 200)) == [PageAppearance.dark.draws(fill.pen)])
    }

    private static func picture(_ time: Int64) throws -> RaisedPicture {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = try #require(UIGraphicsImageRenderer(size: CGSize(width: 100, height: 60), format: format).image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 100, height: 60))
        }.cgImage)
        return RaisedPicture(raised: time, image: image, rect: PageRect(x: 150, y: 200, width: 100, height: 60))
    }

    @Test("A photo raised over a filled shape covers the color with the shape, and a fill made then stays under the photo")
    func beneathAPhoto() throws {
        let red = RGBA8(red: 255, green: 0, blue: 0, alpha: 255)
        let (ink, fill) = try Self.filled([ring(200, 200, 60, at: 1000)], at: CGPoint(x: 200, y: 200), among: [5000])
        #expect(fill.created == 4999)
        let glass = Glass()
        glass.renderer.setInk(ink)
        glass.renderer.setBackdrop(nil, raised: [try Self.picture(5000)])
        glass.renderer.land(fill, over: nil, from: CGPoint(x: 200, y: 180))
        glass.renderer.setInk(ink)
        #expect(!glass.renderer.isLanding, "what a photo covers does not spread over it")
        #expect(glass.colors((200, 180), (200, 230), (300, 300)) == [blue, red, Self.white])
        glass.renderer.setBackdrop(nil, raised: [try Self.picture(500)])
        #expect(glass.colors((200, 180), (200, 230)) == [blue, blue])
    }

    @Test("It spreads from the tap over what was there, is whole when it has landed, and an undo or a rotation of the page to dark ends it at once")
    func spreading() throws {
        let now = Mutex(100.0)
        let glass = Glass()
        glass.renderer.setClock { now.withLock { $0 } }
        let circle = ring(200, 200, 100)
        let (ink, fill) = try Self.filled([circle], at: CGPoint(x: 120, y: 200))
        glass.renderer.land(fill, over: nil, from: CGPoint(x: 120, y: 200))
        glass.renderer.setInk(ink)
        #expect(glass.colors((125, 200), (280, 200)) == [Self.white, Self.white], "nothing at its first frame")
        now.withLock { $0 += 0.06 }
        #expect(glass.colors((125, 200), (290, 200)) == [blue, Self.white])
        now.withLock { $0 += FillLanding.duration }
        #expect(glass.colors((125, 200), (290, 200)) == [blue, blue] && !glass.renderer.isLanding)

        let recolored = fill.recolored(gold)
        let next = Ink(strokes: [circle, recolored])
        glass.renderer.land(recolored, over: blue, from: CGPoint(x: 280, y: 200))
        glass.renderer.setInk(next)
        _ = glass.colors((0, 0))
        now.withLock { $0 += 0.06 }
        #expect(glass.colors((280, 200), (110, 200)) == [gold, blue], "the old color until the new one comes")
        glass.renderer.setInk(ink)
        #expect(!glass.renderer.isLanding && glass.colors((280, 200), (110, 200)) == [blue, blue])

        glass.renderer.land(recolored, over: blue, from: CGPoint(x: 280, y: 200))
        glass.renderer.setInk(next)
        #expect(glass.renderer.isLanding)
        glass.renderer.setAppearance(.dark)
        glass.renderer.setInk(next)
        #expect(!glass.renderer.isLanding && glass.colors((110, 200)) == [PageAppearance.dark.draws(recolored.pen)])
    }

    @Test("What fills cost a frame and a change of the page, beside the same page without", .enabled(if: ProcessInfo.processInfo.environment["TN_BENCH"] != nil))
    func cost() throws {
        let rings = (0..<300).map { ring(20 + 24 * Double($0 % 16), 20 + 19 * Double($0 / 16), 8) }
        var ink = Ink(strokes: rings)
        let bare = ink
        for n in 0..<300 {
            guard case .area(let outline, _) = bare.fillArea(at: CGPoint(x: 20 + 24 * Double(n % 16), y: 20 + 19 * Double(n / 16)), zoom: 1, among: []) else { continue }
            ink = ink.adding(fill: n.isMultiple(of: 2) ? blue : gold, outline: outline, part: 0, among: [], above: 9000 + Int64(n)).ink
        }
        #expect(ink.strokes.count == 600)
        for (name, page) in [("without", bare), ("with 300 fills", ink)] {
            let glass = Glass()
            glass.renderer.setInk(page)
            _ = glass.renderer.pixels()
            let clock = ContinuousClock()
            let still = clock.measure { for _ in 0..<20 { _ = glass.renderer.pixels() } } / 20
            var zoom = 1.0
            let moving = clock.measure {
                for _ in 0..<20 {
                    zoom += 0.01
                    glass.renderer.setViewport(size: CGSize(width: 400, height: 400), pixels: (800, 800), zoom: zoom, offset: .zero)
                    _ = glass.renderer.pixels()
                }
            } / 20
            print("FILL frame \(name): still \(still), zooming \(moving)")
        }
    }
}
