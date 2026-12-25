import CoreGraphics
import Foundation
import Testing
@testable import TNCanvas
@testable import TNFormat
@testable import TNModel
@testable import TNRender
import UIKit

private let yellow = StickyNote.colors[0]

@MainActor
private func note(_ x: Double, _ y: Double, width: Double = 200, height: Double = 160, text: TextLayer? = nil, locked: Bool = false, raised: Int64 = 5_000) -> Layer {
    Layer(
        id: LayerID(), transform: .unitSquare(to: PageRect(x: x, y: y, width: width, height: height)),
        payload: .sticky(StickyNote(width: width, height: height, color: yellow, text: text)), locked: locked, raised: raised
    )
}

@MainActor
private func line(_ y: Double, from x: Double, to end: Double, at time: Int64 = 6_000, _ kind: PenKind = .ball) -> InkStroke {
    let pen = InkEngine.defaults(kind, color: RGBA8(red: 0, green: 0, blue: 0, alpha: 255)).width(mm: 2)
    return InkStroke.drawn(pen, through: (0...20).map { CGPoint(x: x + (end - x) * Double($0) / 20, y: y) }).renewed(at: time)
}

private func words(_ string: String, on width: Double = 200) -> TextLayer {
    TextLayer(rect: StickyNote.column(on: width), runs: [TextRun(string: string, style: .body)], alignment: .leading)
}

/// Sticky notes on a hosted canvas: whose a stroke is as it lands, what a tap
/// and a loop take, and what goes along when one is dragged.
@Suite("Canvas: sticky notes")
@MainActor
final class StickyCanvasTests: HostingSuite {
    private func page(_ reporter: RecordingReporter, _ strokes: [InkStroke] = [], layers: [Layer], tool: CanvasTool = testEnvironment.tool) throws
        -> (PagedCanvasController, PageID, PageCanvasController)
    {
        let (runtime, page, canvas) = try livePage(reporter, layers: layers, tool: tool)
        runtime.view.layoutIfNeeded()
        if !strokes.isEmpty { runtime.restoreInk(on: page, Ink(strokes: strokes), seq: InkSeq(2)) }
        return (runtime, page, canvas)
    }

    private func bar(_ canvas: PageCanvasController) -> [String] { canvas.selectionBar?.buttons.compactMap(\.accessibilityLabel) ?? [] }

    // MARK: Writing

    @Test("What is begun on a note lands on it, over its edge too, and what is begun beside it is the page's; a fill tapped on one is on it")
    func writing() async throws {
        let reporter = RecordingReporter(), paper = note(100, 200)
        let (runtime, page, canvas) = try page(reporter, layers: [paper])
        commitStroke(on: canvas, from: CGPoint(x: 150, y: 250), to: CGPoint(x: 420, y: 250))
        commitStroke(on: canvas, from: CGPoint(x: 50, y: 300), to: CGPoint(x: 250, y: 300))
        let strokes = try #require(reporter.inkChanges.last?.ink.strokes)
        #expect(strokes.map { $0.hold?.layer } == [paper.id, nil])
        #expect(abs(strokes[0].bounds.maxX - 420) < 3, "nothing is cut at the edge")
        canvas.setLayers([paper, note(150, 220, raised: 9_000)])
        commitStroke(on: canvas, from: CGPoint(x: 120, y: 250), to: CGPoint(x: 300, y: 250))
        #expect(reporter.inkChanges.last?.ink.strokes.last?.hold == nil, "it runs onto what lies over the note")

        let ring = InkStroke.drawn(testPen, through: (0...40).map { n in
            let a = Double(n) / 40 * 2 * .pi
            return CGPoint(x: 200 + 40 * cos(a), y: 280 + 40 * sin(a))
        }).renewed(at: 6_000)
        canvas.setLayers([paper])
        runtime.restoreInk(on: page, Ink(strokes: [try #require(ring.held(by: paper))]), seq: InkSeq(9))
        runtime.apply(CanvasEnvironment(tool: .bucket(yellow), theme: .macaron, appearance: .light))
        canvas.tapped(at: CGPoint(x: 200, y: 280), withFinger: true)
        try await waitUntil { canvas.ink.strokes.contains(where: \.isFill) }
        #expect(canvas.ink.strokes.count == 2 && canvas.ink.strokes.allSatisfy { $0.hold?.layer == paper.id } && canvas.ink.strokes.contains(where: \.isFill))
        _ = runtime.retireAll()
    }

    @Test("An eraser takes what is on a note and nothing from under it")
    func erasing() throws {
        let reporter = RecordingReporter(), paper = note(100, 200)
        let under = line(250, from: 120, to: 280, at: 1_000), on = try #require(line(250, from: 120, to: 280).held(by: paper))
        let (runtime, _, canvas) = try page(reporter, [under, on], layers: [paper], tool: .eraser(CanvasEraser(.standard, diameter: 20)))
        commitStroke(on: canvas, from: CGPoint(x: 180, y: 220), to: CGPoint(x: 180, y: 280))
        let left = canvas.ink.strokes
        #expect(left.first == under && left.dropFirst().allSatisfy { $0.hold?.layer == paper.id && $0 != on } && left.count > 1)
        _ = runtime.retireAll()
    }

    // MARK: Taps

    @Test("With a pen in hand a finger picks a note up and the Pencil writes on it, picked up or not; a locked one is only written on")
    func taps() throws {
        let reporter = RecordingReporter(), paper = note(100, 200), held = note(100, 400, locked: true)
        let (runtime, _, canvas) = try page(reporter, layers: [paper, held])
        canvas.tapped(at: CGPoint(x: 200, y: 280), withFinger: true)
        #expect(canvas.selection == .layer(paper.id))
        #expect(bar(canvas) == ["Yellow", "Green", "Blue", "Pink", "Purple", "Type", "Fold", "Lock", "Delete", "More"])
        let frame = try #require(selectionFrame(on: canvas))
        #expect(frame.takesInk?() == true && frame.paper == CGSize(width: 200, height: 160))
        penDown(on: canvas, at: CGPoint(x: 200, y: 280))
        #expect(canvas.selection == nil, "writing puts its frame down")
        penUp(on: canvas, at: CGPoint(x: 201, y: 280), t: 0.05)
        #expect(reporter.inkChanges.last?.ink.strokes.last?.hold?.layer == paper.id)
        canvas.tapped(at: CGPoint(x: 200, y: 480), withFinger: true)
        #expect(canvas.selection == nil)
        // A hand that rests while the Pencil is there picks nothing up.
        canvas.received(.began, real: [penSample(CGPoint(x: 30, y: 30))], pencil: true)
        canvas.received(.cancelled, real: [], pencil: true)
        canvas.fingerLanded = CACurrentMediaTime()
        canvas.tapped(at: CGPoint(x: 200, y: 280), withFinger: true)
        #expect(canvas.selection == nil)
        _ = runtime.retireAll()
    }

    @Test("A folded note opens at a tap, with a finger whatever is in hand and with the Pencil when that does not mark; writing at once finds it open")
    func opening() async throws {
        let reporter = RecordingReporter(), paper = note(100, 200)
        let folded = try #require(paper.folded(true, Ink())).layer
        let (runtime, _, canvas) = try page(reporter, layers: [folded])
        canvas.tapped(at: CGPoint(x: 200, y: 215))
        #expect(reporter.folds.isEmpty, "the pen's own dot is a dot")
        canvas.tapped(at: CGPoint(x: 200, y: 215), withFinger: true)
        #expect(canvas.overlayView.subviews.contains { $0.backgroundColor != nil })
        try await waitUntil { reporter.folds.count == 1 }
        #expect(reporter.folds[0].layer == folded.id && !reporter.folds[0].isFolded)
        canvas.setLayers([paper])
        try await waitUntil { canvas.overlayView.subviews.isEmpty }

        canvas.setLayers([folded])
        canvas.tapped(at: CGPoint(x: 200, y: 215), withFinger: true)
        #expect(reporter.folds.count == 1)
        penDown(on: canvas, at: CGPoint(x: 200, y: 280))
        #expect(reporter.folds.count == 2 && canvas.overlayView.subviews.isEmpty, "told before the stroke begins, and out of its way")
        penUp(on: canvas, at: CGPoint(x: 220, y: 280), t: 0.05)

        runtime.apply(CanvasEnvironment(tool: .text(.body, .leading), theme: .macaron, appearance: .light))
        canvas.tapped(at: CGPoint(x: 200, y: 215))
        #expect(reporter.textBoxRequests.isEmpty && reporter.textEditRequests.isEmpty)
        try await waitUntil { reporter.folds.count == 3 }
        canvas.setLayers([folded])
        canvas.tapped(at: CGPoint(x: 200, y: 215), withFinger: true)
        _ = runtime.retireAll()
        #expect(reporter.folds.count == 3, "a page that goes in the middle of it keeps the note folded")
        #expect(canvas.overlayView.subviews.isEmpty)
    }

    @Test("A note out of Insert, and the copy of one, is picked up when the page's picture has it")
    func arriving() throws {
        let reporter = RecordingReporter(), paper = note(100, 200), copy = note(140, 240)
        let (runtime, _, canvas) = try page(reporter, layers: [])
        canvas.selectInserted(.layer(paper.id))
        #expect(canvas.selection == nil)
        canvas.setLayers([paper])
        #expect(canvas.selection == .layer(paper.id) && bar(canvas).contains("Type"))
        canvas.performSelectionAction(.lock)
        canvas.setLayers([paper.withLock(true)])
        #expect(canvas.selection == .layer(paper.id) && canvas.selectionBar == nil)
        canvas.setLayers([paper])
        #expect(bar(canvas).contains("Type"), "unlocked, its toolbar is back")
        canvas.selectInserted(.layer(copy.id))
        canvas.setLayers([paper, copy])
        #expect(canvas.selection == .layer(copy.id))
        _ = runtime.retireAll()
    }

    @Test("Fold and Open are the bar's too, and a folded note picked up only moves")
    func folding() throws {
        let reporter = RecordingReporter(), paper = note(100, 200)
        let (runtime, _, canvas) = try page(reporter, layers: [paper], tool: .lasso(.freehand))
        canvas.tapped(at: CGPoint(x: 200, y: 280))
        canvas.performSelectionAction(.fold(true))
        #expect(reporter.folds.map(\.isFolded) == [true] && canvas.selection == nil)
        let folded = try #require(paper.folded(true, Ink())).layer
        canvas.setLayers([folded])
        canvas.pressImage(at: CGPoint(x: 200, y: 215))
        let frame = try #require(selectionFrame(on: canvas))
        #expect(frame.movesOnly && frame.paper == nil && canvas.selection == .layer(folded.id))
        canvas.showSelectionBar()
        #expect(bar(canvas) == ["Open", "Duplicate", "Delete", "More"])
        frame.beginDrag(at: CGPoint(x: 100, y: 10))
        frame.continueDrag(to: CGPoint(x: 130, y: 10), by: CGPoint(x: 30, y: 0))
        frame.endDrag()
        #expect(reporter.moves.last?.origin == PagePoint(x: 130, y: 200))
        // Opened some other way, as by an undo, its frame goes.
        canvas.setLayers([paper])
        #expect(canvas.selection == nil)
        _ = runtime.retireAll()
    }

    // MARK: The lasso

    @Test("A loop drawn on a note is about what is on it, one on its bare paper takes the note, and one round it takes the note with its ink")
    func loops() throws {
        let reporter = RecordingReporter(), paper = note(100, 200), picture = imageLayer(x: 120, y: 220)
        let under = line(250, from: 120, to: 200, at: 1_000), on = try #require(line(250, from: 120, to: 200).held(by: paper)), beside = line(500, from: 120, to: 200)
        let (runtime, _, canvas) = try page(reporter, [under, on, beside], layers: [picture, paper], tool: .lasso(.rectangle))
        canvas.finishLasso(.rectangle, through: [CGPoint(x: 110, y: 235), CGPoint(x: 220, y: 265)])
        #expect(canvas.selection?.strokeIDs == [on.id] && canvas.selection?.layerIDs.isEmpty == true)
        canvas.finishLasso(.rectangle, through: [CGPoint(x: 110, y: 300), CGPoint(x: 220, y: 340)])
        #expect(canvas.selection == .layer(paper.id))
        canvas.finishLasso(.rectangle, through: [CGPoint(x: 80, y: 180), CGPoint(x: 320, y: 380)])
        #expect(canvas.selection?.strokeIDs == [] && Set(canvas.selection?.layerIDs ?? []) == [paper.id, picture.id], "what is under it stays")
        canvas.setLayers([paper])
        canvas.finishLasso(.rectangle, through: [CGPoint(x: 80, y: 180), CGPoint(x: 320, y: 380)])
        #expect(canvas.selection == .layer(paper.id), "a note by itself has its own toolbar")
        canvas.finishLasso(.rectangle, through: [CGPoint(x: 80, y: 180), CGPoint(x: 320, y: 520)])
        #expect(canvas.selection == .region([beside.id], [paper.id]))
        _ = runtime.retireAll()
    }

    @Test("Ink the lasso lets go of on a note is the note's, and off it the page's")
    func dropping() throws {
        let reporter = RecordingReporter(), paper = note(100, 200)
        let on = try #require(line(250, from: 120, to: 200).held(by: paper)), beside = line(500, from: 120, to: 200)
        let (runtime, _, canvas) = try page(reporter, [on, beside], layers: [paper], tool: .lasso(.rectangle))
        canvas.moveSelection([beside.id], by: CGVector(dx: 0, dy: -200))
        #expect(reporter.inkChanges.last?.ink.strokes.map { $0.hold?.layer } == [paper.id, paper.id])
        canvas.moveSelection([on.id], by: CGVector(dx: 0, dy: 300))
        #expect(reporter.inkChanges.last?.ink.strokes.map { $0.hold?.layer } == [nil, paper.id])
        _ = runtime.retireAll()
    }

    // MARK: Typing

    @Test("Type opens the note's own column, in its points and turned with it, and makes room when the words reach the foot")
    func typing() throws {
        let reporter = RecordingReporter()
        let turned = try #require(note(100, 200, text: words("milk")).moved(by: PageSpaceTransform(CGAffineTransform(translationX: 40, y: -30).rotated(by: 0.2).scaledBy(x: 1.5, y: 1.5))))
        let (runtime, page, canvas) = try page(reporter, layers: [turned], tool: .lasso(.freehand))
        canvas.tapped(at: centre(of: turned))
        canvas.performSelectionAction(.type)
        #expect(reporter.textEditRequests.map(\.layer) == [turned.id] && canvas.selection == nil)
        runtime.beginTextEditing(on: page, try #require(TextEditStart(turned, typing: nil)))
        guard case .editing(_, let view) = canvas.phase else { Issue.record("not typing"); return }
        #expect(view.frame.origin == CGPoint(x: 14, y: 14) && view.frame.width == 172)
        let corner = view.convert(CGPoint.zero, to: canvas.overlayView), wanted = CGPoint(x: 14, y: 14).applying(turned.paperToPage)
        #expect(hypot(corner.x - wanted.x, corner.y - wanted.y) < 0.01)
        #expect(view.subviews.allSatisfy { !($0 is TextGrip) || $0.isHidden }, "its paper says how wide it is")
        let point = CGPoint(x: 20, y: 20).applying(turned.paperToPage)
        #expect(canvas.overlayView.hitTest(point, with: nil)?.isDescendant(of: view) == true, "\(point) \(view.convert(point, from: canvas.overlayView)) \(view.bounds) \(String(describing: canvas.overlayView.hitTest(point, with: nil)))")
        view.insertText(String(repeating: "\neggs", count: 12))
        #expect(view.subviews.allSatisfy { !($0 is TextGrip) || $0.isHidden }, "nor once there are words")
        #expect(!reporter.rooms.isEmpty && reporter.rooms.allSatisfy { $0.distance > 0 })
        #expect(view.frame.origin == CGPoint(x: 14, y: 14), "it never climbs")
        canvas.tapped(at: CGPoint(x: 560, y: 760))
        #expect(reporter.textEditsEnded.last?.text.rect.x == 14 && reporter.textEditsEnded.last?.text.rect.width == 172)
        runtime.endTextEditing(on: page, layer: turned.id)
        #expect(canvas.overlayView.subviews.isEmpty)
        _ = runtime.retireAll()
    }

    @Test("The text tool types on a note at a tap, and not on a locked one")
    func theTextTool() throws {
        let reporter = RecordingReporter(), paper = note(100, 200), held = note(100, 400, locked: true)
        let (runtime, _, canvas) = try page(reporter, layers: [paper, held], tool: .text(.body, .leading))
        canvas.tapped(at: CGPoint(x: 200, y: 480))
        #expect(reporter.textEditRequests.isEmpty && reporter.textBoxRequests.isEmpty)
        canvas.tapped(at: CGPoint(x: 200, y: 280))
        #expect(reporter.textEditRequests.map(\.layer) == [paper.id])
        _ = runtime.retireAll()
    }

    // MARK: Its frame

    @Test("A note's frame follows its corners, a pulled side leaves it 44 points at the least, and the bar is one button of colors where it is narrow")
    func theFrame() {
        let paper = note(100, 200)
        let frame = LayerSelectionView(
            layer: paper.id, transform: paper.placement, locked: false, movesOnly: false, hasSides: true, paper: paper.paperSize, theme: .macaron, appearance: .light
        )
        frame.layoutIfNeeded()
        #expect(frame.grips.count == 5)
        frame.stretch(fromSide: .right, to: CGPoint(x: 0, y: 280))
        #expect(abs(frame.working.unitExtents.width - 44) < 1e-9 && frame.working.unitExtents.height == 160)
        #expect(paper.stretched(to: frame.working)?.sticky?.width == 44)

        let papers = SelectionBar.Offer.Paper(colors: StickyNote.papers, chosen: StickyNote.colors[1])
        let bar = SelectionBar(offer: .init(subject: .sticky(papers, types: true), copy: true, cut: true, lock: true), theme: .macaron, availableWidth: 300) { _ in }
        #expect(bar.buttons.compactMap(\.accessibilityLabel) == ["Color", "Type", "Fold", "Lock", "Delete", "More"] && bar.bounds.width <= 300)
        #expect(bar.buttons.allSatisfy { $0.bounds.width >= 44 && $0.bounds.height >= 44 })
        let onABoard = SelectionBar(offer: .init(subject: .sticky(papers, types: false), copy: true, cut: true, lock: true), theme: .macaron, availableWidth: 900) { _ in }
        #expect(!onABoard.buttons.compactMap(\.accessibilityLabel).contains("Type"))
    }

    // MARK: Moving

    private enum Look: Equatable { case page, paper, ink, other }

    @MainActor private struct Glass {
        let renderer = InkRenderer()

        init() {
            renderer.setPage(CGRect(x: 0, y: 0, width: 400, height: 400), paper: SIMD4(1, 1, 1, 1), outline: .zero, radius: 0, lineWidth: 0)
            renderer.setViewport(size: CGSize(width: 400, height: 400), pixels: (800, 800), zoom: 1, offset: .zero)
        }

        func looks(_ points: (Double, Double)...) -> [Look] {
            let frame = renderer.pixels()
            return points.map { x, y in
                let at = (Int(y * 2) * frame.width + Int(x * 2)) * 4
                let (b, g, r) = (frame.bytes[at], frame.bytes[at + 1], frame.bytes[at + 2])
                return switch (r, g, b) {
                case (250..., 250..., 250...): .page
                case (..<60, ..<60, ..<60): .ink
                case (240..., 220...240, ..<160): .paper
                default: .other
                }
            }
        }
    }

    private struct NoAssets: AssetReading {
        func readAsset(_ ref: AssetRef) async throws(FormatFault) -> Data { throw .invalidWrite("none") }
    }

    @Test("Dragged, a note takes its ink along at its own place in the order, under what lies over it; a pulled side stretches none of what is on it")
    func dragging() async throws {
        let paper = note(50, 50, width: 100, height: 100), over = note(200, 50, width: 100, height: 100, raised: 9_000), layers = [paper, over]
        let on = try #require(line(100, from: 60, to: 140, at: 9_500).held(by: paper))
        let renderer = Renderer(assets: NoAssets()), glass = Glass()
        let whole = try #require(await renderer.composite(geometry: PageGeometry(width: 400, height: 400), paper: .drawn(.blank), layers: layers, scale: 2, appearance: .light))
        glass.renderer.setInk(Ink(strokes: [on]))
        glass.renderer.setBackdrop(whole.image, raised: whole.raised)
        #expect(glass.looks((100, 100), (100, 70), (180, 100), (250, 100)) == [.ink, .paper, .page, .paper])

        let moving = try #require(await renderer.movingLayers(
            [paper.id], geometry: PageGeometry(width: 400, height: 400), paper: .drawn(.blank), layers: layers, scale: 2, appearance: .light, notes: 1
        ))
        glass.renderer.setMoving(moving)
        glass.renderer.setInk(Ink(strokes: [on]), hidden: [on.id])
        glass.renderer.setFloating([on])
        let move = CGAffineTransform(translationX: 100, y: 0)
        glass.renderer.moveFloating(by: move)
        glass.renderer.moveLayers(by: move)
        // Half of it is under the other note now, ink and all.
        #expect(glass.looks((100, 100), (100, 70), (180, 100), (180, 70), (220, 100), (240, 100)) == [.page, .page, .ink, .paper, .paper, .paper])

        // The right side pulled 40 out, with a mark drawn 20 from the left.
        glass.renderer.setFloating([])
        glass.renderer.setInk(Ink(strokes: [on]))
        let marked = note(50, 50, width: 100, height: 100, text: TextLayer(
            rect: PageRect(x: 14, y: 14, width: 72, height: 40), runs: [TextRun(string: "\u{2588}", style: TextStyle(font: .system, size: 24, bold: false, italic: false, underline: false, color: RGBA8(red: 0, green: 0, blue: 0, alpha: 255)))], alignment: .leading
        ))
        let picture = try #require(await renderer.movingLayers(
            [marked.id], geometry: PageGeometry(width: 400, height: 400), paper: .drawn(.blank), layers: [marked], scale: 2, appearance: .light, notes: 1
        ))
        glass.renderer.setMoving(picture)
        glass.renderer.setBackdrop(whole.image, raised: whole.raised)
        let pulled = PageSpaceTransform.unitSquare(to: PageRect(x: 50, y: 50, width: 140, height: 100))
        glass.renderer.moveLayers(by: marked.placement.affine.inverted().concatenating(pulled.affine))
        let looks = glass.looks((70, 76), (92, 76), (180, 60), (180, 140), (195, 100), (100, 100))
        #expect(looks[0] == .ink && looks[1] == .paper, "the words are the size they were: \(looks)")
        #expect(looks[2] == .paper && looks[3] == .paper && looks[4] != .paper && looks[5] == .ink)
    }
}
