import CoreGraphics
import Foundation
import Testing
@testable import TNCanvas
@testable import TNModel
import UIKit

private let yellow = TapeLayer.colors[0]

@MainActor
private func line(_ y: Double, from x: Double = 50, to end: Double = 250, at time: Int64 = 1_000) -> InkStroke {
    let pen = InkEngine.defaults(.ball, color: RGBA8(red: 0, green: 0, blue: 0, alpha: 255)).width(mm: 3)
    return InkStroke.drawn(pen, through: (0...10).map { CGPoint(x: x + (end - x) * Double($0) / 10, y: y) }).renewed(at: time)
}

@MainActor
private func ring(_ x: Double, _ y: Double, _ radius: Double) -> InkStroke {
    InkStroke.drawn(testPen, through: (0...90).map { step in
        let angle = Double(step) / 90 * 2 * .pi
        return CGPoint(x: x + radius * cos(angle), y: y + radius * sin(angle))
    }).renewed(at: 1_000)
}

@MainActor
private func strip(_ rect: CGRect) -> Layer {
    Layer(
        id: LayerID(), transform: .unitSquare(to: PageRect(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height)),
        payload: .tape(TapeLayer(color: yellow)), raised: 5_000
    )
}

/// The page's plies on the canvas (`Docs/Contract.md`, *A page can be in
/// plies*): the frame one is drawn in, read back from the GPU, and what a hand
/// reaches on the others.
@Suite("Canvas: plies")
@MainActor
final class PlyCanvasTests: HostingSuite {
    /// A page 400 points square on a view its size, two pixels a point.
    private struct Glass {
        let renderer = InkRenderer()

        @MainActor init() {
            renderer.setPage(CGRect(x: 0, y: 0, width: 400, height: 400), paper: SIMD4(1, 1, 1, 1), outline: .zero, radius: 0, lineWidth: 0)
            renderer.setViewport(size: CGSize(width: 400, height: 400), pixels: (800, 800), zoom: 1, offset: .zero)
        }

        @MainActor func shades(_ points: (Double, Double)..., zoom: Double = 1) -> [(r: Int, g: Int)] {
            let frame = renderer.pixels()
            return points.map { x, y in
                let at = (Int(y * zoom * 2) * frame.width + Int(x * zoom * 2)) * 4
                return (Int(frame.bytes[at + 2]), Int(frame.bytes[at + 1]))
            }
        }
    }

    private static func picture(_ color: UIColor, in part: CGRect) throws -> CGImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        return try #require(UIGraphicsImageRenderer(size: CGSize(width: 400, height: 400), format: format).image { context in
            color.setFill()
            context.fill(part)
        }.cgImage)
    }

    // MARK: The frame

    @Test("Those above lie over the ink and over the stroke under the Pencil, at any zoom, and a page with none above holds nothing for them")
    func above() throws {
        let glass = Glass(), paper = try Self.picture(.white, in: CGRect(x: 0, y: 0, width: 400, height: 400))
        glass.renderer.setInk(Ink(strokes: [line(100)]))
        glass.renderer.setBackdrop(paper)
        _ = glass.shades((100, 100))
        #expect(!glass.renderer.holdsCover)
        let over = try Self.picture(.red, in: CGRect(x: 150, y: 50, width: 60, height: 200))
        glass.renderer.setBackdrop(paper, over: over)
        var seen = glass.shades((100, 100), (180, 100), (180, 150), (300, 100))
        #expect(seen[0].r < 60 && seen[1] == (255, seen[1].g) && seen[1].g < 60 && seen[2].g < 60 && seen[3].g > 250)
        #expect(glass.renderer.holdsCover)
        glass.renderer.begin(LiveStroke(pen: testPen))
        glass.renderer.add((0...20).map { penSample(CGPoint(x: 60 + 10 * Double($0), y: 200), t: 0.01 * Double($0)) })
        seen = glass.shades((100, 200), (180, 200))
        #expect(seen[0].r < 60 && seen[1].r > 200, "drawn, and beneath what is over it")
        glass.renderer.cancel()
        glass.renderer.setViewport(size: CGSize(width: 400, height: 400), pixels: (800, 800), zoom: 1.5, offset: .zero)
        seen = glass.shades((100, 100), (180, 100), zoom: 1.5)
        #expect(seen[0].r < 60 && seen[1].r > 200)
        glass.renderer.setBackdrop(paper)
        seen = glass.shades((100, 100), (180, 100), zoom: 1.5)
        #expect(seen[0].r < 60 && seen[1].r < 60 && !glass.renderer.holdsCover)
    }

    @Test("Ink on one that is seen through is thinned as one picture, no darker where lines cross, and the stroke under the Pencil with it")
    func seenThrough() throws {
        let glass = Glass(), paper = try Self.picture(.white, in: CGRect(x: 0, y: 0, width: 400, height: 400))
        let across = line(100), down = InkStroke.drawn(across.pen, through: (0...10).map { CGPoint(x: 150, y: 50 + 10 * Double($0)) }).renewed(at: 2_000)
        glass.renderer.setInk(Ink(strokes: [across, down]))
        glass.renderer.setBackdrop(paper, opacity: 0.4)
        var seen = glass.shades((100, 100), (150, 100), (150, 70), (300, 300))
        #expect(seen[..<3].allSatisfy { abs($0.r - 153) < 8 } && seen[3].r > 250, "\(seen)")
        glass.renderer.begin(LiveStroke(pen: across.pen))
        glass.renderer.add((0...20).map { penSample(CGPoint(x: 60 + 10 * Double($0), y: 250), t: 0.01 * Double($0)) })
        seen = glass.shades((150, 250))
        #expect(abs(seen[0].r - 153) < 8, "\(seen)")
        let stroke = try #require(glass.renderer.finish(id: StrokeID(), created: Date()))
        glass.renderer.setInk(Ink(strokes: [across, down, stroke]))
        #expect(glass.shades((150, 250)).allSatisfy { abs($0.r - 153) < 8 }, "and no other when it is kept")
    }

    // MARK: What a hand reaches

    private func page(_ reporter: RecordingReporter, own: [InkStroke] = [], layers: [Layer] = [], above: PlyContent? = nil, below: PlyContent? = nil, tool: CanvasTool) throws
        -> (PagedCanvasController, PageID, PageCanvasController)
    {
        let (runtime, page, canvas) = try livePage(reporter, layers: layers, tool: tool)
        runtime.view.layoutIfNeeded()
        let beside = Beside(below: [below].compactMap(\.self).map { .init(content: $0, opacity: 1) }, above: [above].compactMap(\.self).map { .init(content: $0, opacity: 1) }, opacity: 1)
        runtime.restoreInk(on: page, Ink(strokes: own), seq: InkSeq(2))
        canvas.setLayers(layers, beside: beside)
        return (runtime, page, canvas)
    }

    private func tap(_ canvas: PageCanvasController, _ x: Double, _ y: Double) {
        penDown(on: canvas, at: CGPoint(x: x, y: y))
        penUp(on: canvas, at: CGPoint(x: x + 1, y: y), t: 0.08)
    }

    @Test("The lasso takes nothing of another ply, by a tap or a loop round it; a finger follows a link and lifts a strip on any")
    func reaching() throws {
        let reporter = RecordingReporter()
        let own = strip(CGRect(x: 100, y: 200, width: 120, height: 28)), under = strip(CGRect(x: 100, y: 300, width: 120, height: 28)), link = linkLayer(x: 300, y: 200)
        let (runtime, _, canvas) = try page(
            reporter, own: [line(400)], layers: [own], above: PlyContent(layers: [link]), below: PlyContent(ink: Ink(strokes: [line(500)]), layers: [under]), tool: .lasso(.freehand)
        )
        for (x, y) in [(150.0, 314.0), (150, 500)] {
            canvas.tapped(at: CGPoint(x: x, y: y))
            #expect(canvas.selection == nil, "at \(x), \(y)")
        }
        penDown(on: canvas, at: CGPoint(x: 20, y: 170))
        penMoves(on: canvas, through: [CGPoint(x: 500, y: 170), CGPoint(x: 500, y: 560), CGPoint(x: 20, y: 560), CGPoint(x: 20, y: 180)])
        penUp(on: canvas, at: CGPoint(x: 20, y: 171))
        #expect(canvas.selection?.layerIDs == [own.id] && canvas.selection?.strokeIDs.count == 1)
        canvas.performSelectionAction(.deselect)
        runtime.apply(testEnvironment)
        canvas.tapped(at: CGPoint(x: 350, y: 220), withFinger: true)
        #expect(reporter.links.map(\.layer) == [link.id])
        canvas.tapped(at: CGPoint(x: 150, y: 314), withFinger: true)
        #expect(reporter.tapesFlipped.map(\.layers) == [[under.id]])
        _ = runtime.retireAll()
    }

    @Test("No eraser reaches ink under a strip on a ply above, nor any ink of another")
    func erasing() throws {
        let reporter = RecordingReporter(), mine = line(214, from: 100, to: 400), other = line(300)
        let (runtime, _, canvas) = try page(
            reporter, own: [mine], above: PlyContent(layers: [strip(CGRect(x: 90, y: 200, width: 100, height: 28))]), below: PlyContent(ink: Ink(strokes: [other])),
            tool: .eraser(CanvasEraser(.stroke, diameter: 12))
        )
        commitStroke(on: canvas, from: CGPoint(x: 140, y: 190), to: CGPoint(x: 140, y: 240))
        commitStroke(on: canvas, from: CGPoint(x: 140, y: 280), to: CGPoint(x: 140, y: 320))
        #expect(canvas.ink.strokes == [mine])
        commitStroke(on: canvas, from: CGPoint(x: 300, y: 190), to: CGPoint(x: 300, y: 240))
        #expect(canvas.ink.strokes.isEmpty)
        _ = runtime.retireAll()
    }

    @Test("Paint bucket goes up to the lines of every ply in sight, and the color is on the one written on")
    func filling() async throws {
        let reporter = RecordingReporter()
        let (runtime, _, canvas) = try page(reporter, below: PlyContent(ink: Ink(strokes: [ring(300, 300, 80)])), tool: .bucket(yellow))
        tap(canvas, 300, 300)
        try await waitUntil { !canvas.isStrokeInFlight }
        #expect(canvas.ink.strokes.count == 1 && canvas.ink.strokes[0].isFill && reporter.nothingToFill.isEmpty)
        #expect(canvas.ink.strokes[0].hasColor(at: CGPoint(x: 360, y: 300)) && !canvas.ink.strokes[0].hasColor(at: CGPoint(x: 400, y: 300)))
        _ = runtime.retireAll()
    }

    // MARK: Move to layer

    @Test("More has the page's other layers from the top, those that take nothing dimmed with why; a page with none has no such row")
    func movingToAnother() throws {
        let reporter = RecordingReporter(), own = strip(CGRect(x: 100, y: 200, width: 120, height: 28))
        let (runtime, _, canvas) = try page(reporter, layers: [own], tool: .lasso(.freehand))
        canvas.tapped(at: CGPoint(x: 150, y: 214))
        func more() -> [UIMenuElement] { canvas.selectionBar?.buttons.first { $0.accessibilityLabel == "More" }?.menu?.children.flatMap { ($0 as? UIMenu)?.children ?? [] } ?? [] }
        #expect(!more().isEmpty && !more().contains { $0.title == "Move to layer" })
        canvas.performSelectionAction(.deselect)
        reporter.plies = [Ply(id: PlyID(), name: "Labels"), Ply(id: PlyID(), name: "Outline", isLocked: true), Ply(id: PlyID(), name: "Color", isHidden: true)]
        canvas.tapped(at: CGPoint(x: 150, y: 214))
        let row = try #require(more().first { $0.title == "Move to layer" } as? UIMenu), items = row.children.compactMap { $0 as? UIAction }
        #expect(items.map(\.title) == ["Labels", "Outline", "Color"] && items.map(\.subtitle) == [nil, "Locked", "Hidden"])
        #expect(items.map { $0.attributes.contains(.disabled) } == [false, true, true])
        canvas.performSelectionAction(.move(reporter.plies[0].id))
        #expect(reporter.moved.map(\.ply) == [reporter.plies[0].id] && reporter.moved[0].selection == .layer(own.id))
        _ = runtime.retireAll()
    }

    @Test("When another ply is written on, what was selected is let go of, the ink there is the ink that is erased, and the one left is still drawn until a picture has it")
    func crossing() throws {
        let reporter = RecordingReporter(), one = line(100), two = line(300)
        let (runtime, page, canvas) = try page(reporter, own: [one], tool: .lasso(.freehand))
        penDown(on: canvas, at: CGPoint(x: 20, y: 60))
        penMoves(on: canvas, through: [CGPoint(x: 400, y: 60), CGPoint(x: 400, y: 140), CGPoint(x: 20, y: 140)])
        penUp(on: canvas, at: CGPoint(x: 20, y: 61))
        #expect(canvas.selection?.strokeIDs == [one.id])
        let bare = PageRevision(ink: Ink(strokes: [one]), layers: []), added = try #require(bare.editing(.add, on: page))
        let now = PageRevision(ink: Ink(strokes: [two]), layers: [], plies: added.plies)
        runtime.restoreInk(on: page, now.ink, seq: InkSeq(3), crossing: PlyCrossing(to: now, over: .none))
        #expect(canvas.selection == nil && canvas.ink.strokes == [two])
        #expect(canvas.crossing?.drawn(canvas.ink).strokes.map(\.id) == [one.id, two.id])
        runtime.apply(CanvasEnvironment(tool: .eraser(CanvasEraser(.stroke, diameter: 12)), theme: .macaron, appearance: .light))
        commitStroke(on: canvas, from: CGPoint(x: 100, y: 60), to: CGPoint(x: 100, y: 140))
        #expect(canvas.ink.strokes == [two], "another ply's")
        // The picture that has it: the canvas draws its own and no more.
        runtime.updateComposite(on: page, Composite(image: try Self.picture(.white, in: .zero)), layers: [], beside: now.beside)
        #expect(canvas.crossing == nil)
        _ = runtime.retireAll()
        #expect(reporter.retired.first?.finalInk == nil || reporter.retired.first?.finalInk == now.ink)
    }
}
