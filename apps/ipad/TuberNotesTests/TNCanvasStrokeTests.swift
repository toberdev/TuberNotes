import CoreGraphics
import Testing
@testable import TNCanvas
@testable import TNModel
import UIKit

/// A use in flight on a hosted canvas: what waits for it to end, and the
/// ink it reports. The Pencil is driven through the canvas's own entry
/// points, the ones its recognizer calls, with samples in page points.
@Suite("Canvas strokes: a use in flight and the ink it reports")
@MainActor
final class TNCanvasStrokeTests: HostingSuite {
    /// A hosted runtime with `count` pages, `tool` in hand, and the first
    /// page's canvas.
    private func pages(
        _ reporter: RecordingReporter, _ count: Int = 1, tool: CanvasTool = .pen(testPen)
    ) throws -> (PagedCanvasController, [PageDescriptor], PageCanvasController) {
        let runtime = hosted(reporter)
        runtime.apply(CanvasEnvironment(tool: tool, theme: .macaron, appearance: .light))
        let pages = descriptors(count)
        runtime.setPages(pages, seq: StructureSeq(1), answering: nil)
        for page in pages { installBlank(page.id, on: runtime) }
        return (runtime, pages, try #require(runtime.canvases[pages[0].id]))
    }

    // MARK: - Installs and restores

    @Test("A restore is an install, not an edit: the canvas holds it and nothing is reported")
    func aRestoreIsNotReported() throws {
        let reporter = RecordingReporter()
        let (runtime, pages, canvas) = try self.pages(reporter)
        let restored = strokeDrawing(strokes: 2)

        runtime.restoreInk(on: pages[0].id, restored, seq: InkSeq(7))

        #expect(reporter.inkChanges.isEmpty)
        #expect(canvas.ink == restored)
        #expect(canvas.inkSeq == InkSeq(7))
        _ = runtime.retireAll()
        #expect(reporter.retired.first?.finalInk == restored)
    }

    // MARK: - The pen

    @Test("A pen stroke is one stroke more, reported once, when the Pencil lifts")
    func aPenStrokeIsReportedOnceAtTheLift() throws {
        let reporter = RecordingReporter()
        let (runtime, _, canvas) = try pages(reporter)

        penDown(on: canvas)
        #expect(canvas.isStrokeInFlight)
        penMoves(on: canvas, through: (1..<20).map { CGPoint(x: 100 + Double($0) * 10, y: 300) })
        #expect(reporter.inkChanges.isEmpty, "nothing is reported under the Pencil")
        penUp(on: canvas)

        #expect(!canvas.isStrokeInFlight)
        #expect(reporter.inkChanges.count == 1)
        let first = try #require(reporter.inkChanges.last?.ink.strokes.first)
        #expect(reporter.inkChanges.last?.ink.strokes.count == 1)
        #expect(first.pen == testPen)
        #expect(first.isVisible)
        #expect(first.bounds.contains(CGPoint(x: 200, y: 300)))

        commitStroke(on: canvas, from: CGPoint(x: 100, y: 400), to: CGPoint(x: 300, y: 400))
        #expect(reporter.inkChanges.count == 2)
        let ink = try #require(reporter.inkChanges.last?.ink)
        #expect(ink.strokes.count == 2)
        #expect(ink.strokes[0] === first, "the stroke already kept is the same stroke, not a copy")
        #expect(ink.strokes[0].id != ink.strokes[1].id)
        _ = runtime.retireAll()
    }

    @Test("A stroke the canvas keeps is drawn again from its record as it was drawn")
    func aKeptStrokeRoundTrips() throws {
        let reporter = RecordingReporter()
        let (runtime, _, canvas) = try pages(reporter)
        commitStroke(on: canvas)
        let ink = try #require(reporter.inkChanges.last?.ink)
        let read = try InkEngine.decode(InkEngine.encode(ink)).get()
        #expect(read == ink)
        #expect(read.strokes[0].drawn.pieces == ink.strokes[0].drawn.pieces)
        _ = runtime.retireAll()
    }

    @Test("A cancelled stroke keeps nothing and reports nothing")
    func aCancelledStrokeKeepsNothing() throws {
        let reporter = RecordingReporter()
        let (runtime, _, canvas) = try pages(reporter)
        penDown(on: canvas)
        penMoves(on: canvas, through: [CGPoint(x: 150, y: 300), CGPoint(x: 200, y: 300)])
        canvas.toolCancelled()
        #expect(!canvas.isStrokeInFlight)
        #expect(reporter.inkChanges.isEmpty)
        #expect(canvas.ink.isEmpty)
        _ = runtime.retireAll()
    }

    @Test("The text tool draws nothing: the Pencil is off and a touch begins no use")
    func theTextToolDrawsNothing() throws {
        let reporter = RecordingReporter()
        let (runtime, _, canvas) = try pages(reporter, tool: .text(.body, .leading))
        #expect(!canvas.pencilIsEnabled)
        penDown(on: canvas)
        #expect(!canvas.isStrokeInFlight)
        _ = runtime.retireAll()
    }

    @Test("A restore that answers the ink report lands inside it, and the stroke ends once")
    func restoreFromInsideTheInkReportLands() throws {
        let reporter = RecordingReporter()
        let (runtime, pages, canvas) = try self.pages(reporter, 2)
        // Page 2's canvas is dropped and its content pushed again under the
        // stroke: the canvas the deferred window refresh builds is how the
        // stroke's end is observed here.
        let restored = strokeDrawing(strokes: 2)
        penDown(on: canvas)
        installBlank(pages[1].id, on: runtime)

        reporter.onInkChanged = { [weak runtime, weak reporter] page, _ in
            reporter?.onInkChanged = nil
            runtime?.restoreInk(on: page, restored, seq: InkSeq(7))
        }
        penMoves(on: canvas, through: [CGPoint(x: 200, y: 300)])
        penUp(on: canvas)

        #expect(reporter.inkChanges.count == 1)
        #expect(reporter.inkChanges.first?.ink.strokes.count == 1)
        #expect(canvas.ink == restored)
        #expect(runtime.canvases[pages[1].id] != nil)
        #expect(!canvas.isStrokeInFlight)
        #expect(runtime.retire(pages[0].id) == .retired, "nothing is left waiting on a second stroke end")
        #expect(reporter.retired.first?.finalInk == restored)
        _ = runtime.retireAll()
    }

    // A restore during a stroke is not here: it traps. Undo is ignored and
    // no gesture runs while a stroke is in flight, which CanvasLifecycleTests
    // and EditorBindingTests prove.
    @Test("A composite that arrives during a stroke lands when it ends, with its hit rects, and the stroke is reported once")
    func compositeWaitsForTheStroke() throws {
        let reporter = RecordingReporter()
        let (runtime, pages, canvas) = try self.pages(reporter)
        penDown(on: canvas)

        let box = textLayer("hi", x: 100, y: 100)
        let composite = Composite(image: try solidImage())
        runtime.updateComposite(on: pages[0].id, composite, layers: [box])
        #expect(canvas.backdrop !== composite.image, "the canvas is not touched under the stroke")

        penMoves(on: canvas, through: [CGPoint(x: 200, y: 300)])
        penUp(on: canvas)

        #expect(canvas.backdrop === composite.image)
        #expect(reporter.inkChanges.count == 1)
        #expect(reporter.inkChanges.first?.ink.strokes.count == 1)
        runtime.apply(CanvasEnvironment(tool: .text(.body, .leading), theme: .macaron, appearance: .light))
        canvas.tapped(at: CGPoint(x: 110, y: 110))
        #expect(reporter.textEditRequests.map(\.layer) == [box.id], "the hit rects landed with the picture")
        _ = runtime.retireAll()
    }

    @Test("A composite and a restore for page B land under a stroke on page A; page A's composite still waits")
    func neighbourStrokeHoldsNothing() throws {
        let reporter = RecordingReporter()
        let (runtime, pages, a) = try self.pages(reporter, 2)
        let b = try #require(runtime.canvases[pages[1].id])
        penDown(on: a)

        let box = textLayer("hi", x: 100, y: 100)
        let compositeB = Composite(image: try solidImage())
        let compositeA = Composite(image: try solidImage())
        runtime.updateComposite(on: pages[1].id, compositeB, layers: [box])
        runtime.restoreInk(on: pages[1].id, strokeDrawing(strokes: 3), seq: InkSeq(7))
        runtime.updateComposite(on: pages[0].id, compositeA, layers: [])
        #expect(b.backdrop === compositeB.image, "b's picture is not held by a's stroke")
        #expect(b.ink.strokes.count == 3, "b's restore is not held by a's stroke")
        #expect(a.backdrop !== compositeA.image, "a's picture waits for a's stroke")

        penUp(on: a)
        #expect(a.backdrop === compositeA.image, "a's picture landed when a's stroke ended")
        #expect(a.ink.strokes.count == 1, "nothing was restored over a's stroke")
        _ = runtime.retireAll()
    }

    // MARK: - The erasers

    @Test("The stroke eraser takes every stroke it touches, and one report says so")
    func theStrokeEraserTakesWholeStrokes() throws {
        let reporter = RecordingReporter()
        let (runtime, pages, canvas) = try self.pages(reporter, tool: .eraser(CanvasEraser(.stroke, diameter: 4)))
        runtime.restoreInk(on: pages[0].id, strokeDrawing(strokes: 3), seq: InkSeq(2))
        let kept = canvas.ink.strokes[2]

        // Down through the first two lines, at y 40 and 60, short of the third.
        penDown(on: canvas, at: CGPoint(x: 200, y: 30))
        penMoves(on: canvas, through: stride(from: 34.0, through: 66, by: 4).map { CGPoint(x: 200, y: $0) })
        #expect(reporter.inkChanges.isEmpty)
        penUp(on: canvas, at: CGPoint(x: 200, y: 68))

        #expect(reporter.inkChanges.count == 1)
        #expect(reporter.inkChanges.last?.ink.strokes.map(\.id) == [kept.id])
        _ = runtime.retireAll()
    }

    @Test("The stroke eraser's size is how far it reaches")
    func theStrokeEraserReachesItsSize() throws {
        func taken(by diameter: Double) throws -> Int {
            let reporter = RecordingReporter()
            let (runtime, pages, canvas) = try self.pages(reporter, tool: .eraser(CanvasEraser(.stroke, diameter: diameter)))
            runtime.restoreInk(on: pages[0].id, strokeDrawing(strokes: 3), seq: InkSeq(2))
            defer { _ = runtime.retireAll() }
            // Along y 50, between the first two lines, 10 points from each.
            commitStroke(on: canvas, from: CGPoint(x: 100, y: 50), to: CGPoint(x: 300, y: 50))
            return 3 - (reporter.inkChanges.last?.ink.strokes.count ?? 3)
        }
        #expect(try taken(by: 4) == 0, "a small stroke eraser between two lines touches neither")
        #expect(try taken(by: 30) == 2, "a large one takes both, and not the third, 30 points away")
    }

    @Test("The standard eraser masks the ink under it with one area per stroke a drag, and leaves the rest")
    func theStandardEraserMasks() throws {
        let reporter = RecordingReporter()
        let (runtime, pages, canvas) = try self.pages(reporter, tool: .eraser(CanvasEraser(.standard, diameter: 20)))
        runtime.restoreInk(on: pages[0].id, strokeDrawing(strokes: 1), seq: InkSeq(2))
        let original = canvas.ink.strokes[0]

        penDown(on: canvas, at: CGPoint(x: 180, y: 20))
        penMoves(on: canvas, through: stride(from: 24.0, through: 56, by: 4).map { CGPoint(x: 180 + ($0 - 20) / 10, y: $0) })
        penUp(on: canvas, at: CGPoint(x: 184, y: 60))

        #expect(reporter.inkChanges.count == 1)
        let cut = try #require(reporter.inkChanges.last?.ink.strokes.first)
        #expect(cut.id == original.id, "a mask, not a split: the stroke is the same stroke")
        #expect(cut.mask.filter { $0.radius > 1 }.count == 1, "one area for the whole drag")
        #expect(cut.mask.count > 1 && cut.mask.dropFirst().allSatisfy { $0.radius == 1 }, "and its bites past the circle, at the smallest radius")
        #expect(cut.mask.allSatisfy { $0.kind == .standard })
        #expect(cut.mask.first?.radius == UInt32(10 * StrokeSample.positionUnits), "the area is the eraser's size")
        #expect(cut.samples == original.samples)
        #expect(cut.drawn.pieces.count == 2, "the line is cut in two")
        #expect(cut.drawn.cuts == nil, "Standard carves nothing: its pieces end where the line does")

        // The whole line, erased: the stroke goes.
        penDown(on: canvas, at: CGPoint(x: 20, y: 40))
        penMoves(on: canvas, through: stride(from: 30.0, through: 340, by: 5).map { CGPoint(x: $0, y: 40) })
        penUp(on: canvas, at: CGPoint(x: 345, y: 40))
        #expect(reporter.inkChanges.count == 2)
        #expect(reporter.inkChanges.last?.ink.isEmpty == true)
        _ = runtime.retireAll()
    }

    @Test("The precision eraser records a cut along its outline, and keeps the line up to it")
    func thePrecisionEraserCutsAlongItsOutline() throws {
        // The same drag down through the line with each eraser at the same
        // size: Standard takes every point whose round end it touches, so its
        // gap is wider than the eraser; Precision keeps points inside the
        // outline to carry the line to it, and carves them there.
        func erase(_ kind: CanvasEraser.Kind) throws -> InkStroke {
            let reporter = RecordingReporter()
            let (runtime, pages, canvas) = try self.pages(reporter, tool: .eraser(CanvasEraser(kind, diameter: 20)))
            runtime.restoreInk(on: pages[0].id, strokeDrawing(strokes: 1), seq: InkSeq(2))
            penDown(on: canvas, at: CGPoint(x: 180, y: 20))
            penMoves(on: canvas, through: stride(from: 22.0, through: 58, by: 2).map { CGPoint(x: 180, y: $0) })
            penUp(on: canvas, at: CGPoint(x: 180, y: 60))
            defer { _ = runtime.retireAll() }
            #expect(reporter.inkChanges.count == 1)
            return try #require(reporter.inkChanges.last?.ink.strokes.first)
        }
        func gap(_ stroke: InkStroke) -> Double {
            let pieces = stroke.drawn.pieces.sorted { ($0.first?.x ?? 0) < ($1.first?.x ?? 0) }
            guard pieces.count == 2, let left = pieces[0].last, let right = pieces[1].first else { return .nan }
            return Double(right.x - left.x)
        }
        let standard = try erase(.standard)
        let precise = try erase(.precision)
        #expect(precise.mask.first?.kind == .precise)
        #expect(precise.mask.count == 1, "one cut for the whole drag")
        let cuts = try #require(precise.drawn.cuts, "a precise erase carves")
        #expect(cuts.joined().contains { $0.count > 0 }, "the points at the cut's edge are carved")
        #expect(!precise.drawn.capsules.isEmpty)
        #expect(standard.drawn.pieces.count == 2 && precise.drawn.pieces.count == 2, "both cut the line in two")
        #expect(gap(standard) > 20, "Standard's gap is wider than the eraser: \(gap(standard))")
        #expect(gap(precise) < 20, "Precision's line reaches inside the outline, to be carved there: \(gap(precise))")
    }

    /// The gap a standard eraser of `diameter` leaves when it touches the
    /// line along y = 40 at x = 180, with `others` on the page, and the two
    /// pieces' ends either side of it.
    private func bite(diameter: Double, with others: [InkStroke] = []) throws -> (left: Double, right: Double) {
        let reporter = RecordingReporter()
        let (runtime, pages, canvas) = try self.pages(reporter, tool: .eraser(CanvasEraser(.standard, diameter: diameter)))
        defer { _ = runtime.retireAll() }
        let line = InkStroke.drawn(testPen, through: (0..<8).map { CGPoint(x: Double($0) * 40 + 40, y: 40) })
        runtime.restoreInk(on: pages[0].id, Ink(strokes: [line] + others), seq: InkSeq(2))
        // A dab on the line, from just above it to just below.
        penDown(on: canvas, at: CGPoint(x: 180, y: 38))
        penUp(on: canvas, at: CGPoint(x: 180, y: 42), t: 0.02)
        let cut = try #require(reporter.inkChanges.last?.ink.strokes.first { $0.id == line.id })
        let pieces = cut.drawn.pieces.sorted { ($0.first?.x ?? 0) < ($1.first?.x ?? 0) }
        try #require(pieces.count == 2, "the line is cut in two: \(pieces.count)")
        return (Double(try #require(pieces[0].last).x), Double(try #require(pieces[1].first).x))
    }

    @Test("The standard eraser takes as much of the line again as its radius, past each place it cut")
    func theStandardEraserBitesPastItsCircle() throws {
        let (left, right) = try bite(diameter: 20)
        // The circle alone reaches 170 to 190, and the line's round ends a
        // little past that; the bite goes on ten more either way.
        #expect(left < 162 && left > 154, "the left piece ends a radius past the circle: \(left)")
        #expect(right > 198 && right < 206, "the right piece starts a radius past it: \(right)")
    }

    @Test("A bite stops where the line meets other writing, and a highlight does not stop it")
    func aBiteStopsAtOtherInk() throws {
        let crossing = InkStroke.drawn(testPen, through: [CGPoint(x: 197, y: 10), CGPoint(x: 197, y: 70)])
        let (_, stopped) = try bite(diameter: 20, with: [crossing])
        #expect(stopped < 197 && stopped > 192, "the bite stops short of the crossing line: \(stopped)")
        let highlight = InkStroke.drawn(Self.highlighter, through: [CGPoint(x: 197, y: 10), CGPoint(x: 197, y: 70)])
        let (_, through) = try bite(diameter: 20, with: [highlight])
        #expect(through > 198, "writing stops at writing, not at a highlight: \(through)")
    }

    @Test("An eraser is a size on the glass: zoomed in it reaches less of the page, at every mode")
    func anEraserIsASizeOnTheGlass() throws {
        // Two lines 10 points either side of the drag, at y 40 and 60. The
        // eraser is sized to reach 12 page points at the fitted zoom; at
        // twice the zoom the same eraser reaches 6, and touches neither.
        for kind in [CanvasEraser.Kind.stroke, .standard, .precision] {
            var taken: [Int] = []
            var fit: CGFloat = 0
            for factor in [1.0, 2.0] {
                let reporter = RecordingReporter()
                let (runtime, pages, canvas) = try self.pages(reporter)
                defer { _ = runtime.retireAll() }
                // Laid out, so the zoom range is the page's in the window.
                runtime.view.layoutIfNeeded()
                canvas.view.layoutIfNeeded()
                if fit == 0 { fit = canvas.scrollView.minimumZoomScale }
                canvas.scrollView.setZoomScale(fit * factor, animated: false)
                let zoom = Double(canvas.scrollView.zoomScale)
                #expect(abs(zoom - Double(fit) * factor) < 1e-6, "the zoom took")
                runtime.apply(CanvasEnvironment(tool: .eraser(CanvasEraser(kind, diameter: 24 * Double(fit))), theme: .macaron, appearance: .light))
                runtime.restoreInk(on: pages[0].id, strokeDrawing(strokes: 2), seq: InkSeq(2))
                commitStroke(on: canvas, from: CGPoint(x: 100, y: 50), to: CGPoint(x: 300, y: 50))
                let after = reporter.inkChanges.last?.ink ?? strokeDrawing(strokes: 2)
                taken.append(after.strokes.filter { $0.mask.isEmpty }.count == 2 && after.strokes.count == 2 ? 0 : 2)
                if kind != .stroke, let area = after.strokes.first?.mask.first {
                    // The mask's radius is the same figure: half the size on
                    // the glass, over the zoom, in 1/1024 point.
                    let expected = 24 * Double(fit) / 2 / zoom * StrokeSample.positionUnits
                    #expect(abs(Double(area.radius) - expected) <= 1, "\(kind) at \(factor)x: radius \(area.radius), expected \(expected)")
                }
            }
            #expect(taken == [2, 0], "\(kind): fitted it takes both lines, at twice the zoom neither: \(taken)")
        }
    }

    @Test("The reach is half the size on the glass over the zoom")
    func theReachIsHalfTheSizeOverTheZoom() {
        let eraser = CanvasEraser(.standard, diameter: 14)
        #expect(eraser.reach(atZoom: 1) == 7)
        #expect(eraser.reach(atZoom: 2) == 3.5)
        #expect(eraser.reach(atZoom: 0.5) == 14)
    }

    @Test("Erase highlighter only takes highlights and leaves writing, with every eraser")
    func eraseHighlighterOnly() throws {
        for kind in [CanvasEraser.Kind.stroke, .standard, .precision] {
            let reporter = RecordingReporter()
            let (runtime, pages, canvas) = try self.pages(reporter, tool: .eraser(CanvasEraser(kind, diameter: 20, highlighterOnly: true)))
            defer { _ = runtime.retireAll() }
            let writing = InkStroke.drawn(testPen, through: (0..<8).map { CGPoint(x: Double($0) * 40 + 40, y: 40) })
            let highlight = InkStroke.drawn(Self.highlighter, through: (0..<8).map { CGPoint(x: Double($0) * 40 + 40, y: 40) })
            runtime.restoreInk(on: pages[0].id, Ink(strokes: [highlight, writing]), seq: InkSeq(2))
            commitStroke(on: canvas, from: CGPoint(x: 180, y: 20), to: CGPoint(x: 180, y: 60))
            let after = try #require(reporter.inkChanges.last?.ink, "\(kind) took nothing")
            #expect(after.strokes.contains { $0 == writing }, "\(kind) left the writing as it was")
            #expect(!after.strokes.contains { $0 == highlight }, "\(kind) took or cut the highlight")
        }
    }

    @Test("A fast drag is one sweep from where the Pencil was to where it is: no gap between samples")
    func aFastDragLeavesNoGap() throws {
        for kind in [CanvasEraser.Kind.stroke, .standard, .precision] {
            let reporter = RecordingReporter()
            let (runtime, pages, canvas) = try self.pages(reporter, tool: .eraser(CanvasEraser(kind, diameter: 6)))
            defer { _ = runtime.retireAll() }
            // Two lines 40 points apart, crossed by one jump of 120 points
            // between two samples.
            runtime.restoreInk(on: pages[0].id, Ink(strokes: [180.0, 220].map { x in
                InkStroke.drawn(testPen, through: stride(from: 0.0, through: 300, by: 10).map { CGPoint(x: x, y: $0) })
            }), seq: InkSeq(2))
            penDown(on: canvas, at: CGPoint(x: 140, y: 150))
            canvas.toolMoved([penSample(CGPoint(x: 260, y: 150), t: 0.004)])
            penUp(on: canvas, at: CGPoint(x: 260, y: 150), t: 0.008)
            let after = try #require(reporter.inkChanges.last?.ink)
            if kind == .stroke {
                #expect(after.isEmpty, "both lines the jump crossed are gone")
            } else {
                #expect(after.strokes.allSatisfy { $0.drawn.pieces.count == 2 }, "\(kind) cut both lines the jump crossed")
            }
        }
    }

    @Test("A cancelled erase puts back exactly the ink it began with, and reports nothing")
    func aCancelledErasePutsItBack() throws {
        let reporter = RecordingReporter()
        let (runtime, pages, canvas) = try self.pages(reporter, tool: .eraser(CanvasEraser(.standard, diameter: 20)))
        defer { _ = runtime.retireAll() }
        let drawing = strokeDrawing(strokes: 3)
        runtime.restoreInk(on: pages[0].id, drawing, seq: InkSeq(2))
        penDown(on: canvas, at: CGPoint(x: 180, y: 20))
        penMoves(on: canvas, through: stride(from: 24.0, through: 90, by: 4).map { CGPoint(x: 180, y: $0) })
        #expect(canvas.ink != drawing, "the drag took ink as it went")
        canvas.toolCancelled()
        #expect(canvas.ink == drawing)
        #expect(reporter.inkChanges.isEmpty)
    }

    // MARK: - Circle to select

    /// Two words, and a third further down the page.
    private static func words() -> Ink {
        Ink(strokes: [40.0, 60, 200].map { y in
            InkStroke.drawn(testPen, through: stride(from: 140.0, through: 220, by: 10).map { CGPoint(x: $0, y: y) })
        })
    }

    /// A ring round the first two of `words()`, drawn and then held still
    /// for `rest` seconds, a point either way.
    private func ring(on canvas: PageCanvasController, rest: Double, lift: Bool = true) {
        let ring = (0...80).map { i -> CGPoint in
            let a = Double(i) / 80 * 2.1 * .pi
            return CGPoint(x: 180 + 75 * cos(a), y: 50 + 42 * sin(a))
        }
        penDown(on: canvas, at: ring[0])
        penMoves(on: canvas, through: Array(ring.dropFirst()))
        let end = ring[ring.count - 1]
        let start = Double(ring.count) * 0.01
        for i in 0..<Int(rest / 0.1) {
            canvas.toolMoved([penSample(CGPoint(x: end.x + Double(i % 2), y: end.y), t: start + Double(i) * 0.1)])
        }
        if lift { penUp(on: canvas, at: end, t: start + rest + 0.05) }
    }

    @Test("A ring held round writing selects it, draws nothing and reports nothing")
    func aHeldRingSelects() throws {
        let reporter = RecordingReporter()
        let (runtime, pages, canvas) = try self.pages(reporter, tool: .pen(testPen, hold: PenHold(seconds: 0.5, shapes: true, selects: true)))
        defer { _ = runtime.retireAll() }
        runtime.restoreInk(on: pages[0].id, Self.words(), seq: InkSeq(2))
        let ids = canvas.ink.strokes.map(\.id)
        ring(on: canvas, rest: 0.8)
        #expect(reporter.inkChanges.isEmpty, "a selection is not ink")
        #expect(canvas.ink.strokes.map(\.id) == ids, "the ring drew nothing")
        guard case .strokes(let frame) = canvas.phase else {
            Issue.record("the ring raised no frame: \(canvas.phase)"); return
        }
        #expect(frame.strokes == Set(ids.prefix(2)))
    }

    @Test("A ring round writing that lifts without the hold is ink")
    func aRingWithoutTheHoldIsInk() throws {
        let reporter = RecordingReporter()
        let (runtime, pages, canvas) = try self.pages(reporter, tool: .pen(testPen, hold: PenHold(seconds: 0.5, shapes: true, selects: true)))
        defer { _ = runtime.retireAll() }
        runtime.restoreInk(on: pages[0].id, Self.words(), seq: InkSeq(2))
        ring(on: canvas, rest: 0.2)
        #expect(reporter.inkChanges.last?.ink.strokes.count == 4)
    }

    @Test("A ring held round nothing is draw and hold's circle; with circle to select off, a ring round writing is too")
    func aRingRoundNothingIsAShape() throws {
        for (selects, drawing) in [(true, Ink()), (false, Self.words())] {
            let reporter = RecordingReporter()
            let (runtime, pages, canvas) = try self.pages(reporter, tool: .pen(testPen, hold: PenHold(seconds: 0.5, shapes: true, selects: selects)))
            defer { _ = runtime.retireAll() }
            runtime.restoreInk(on: pages[0].id, drawing, seq: InkSeq(2))
            ring(on: canvas, rest: 0.8)
            let change = try #require(reporter.inkChanges.last, "selects \(selects): nothing landed")
            #expect(reporter.drawnStrokes[reporter.inkChanges.count - 1] != nil, "selects \(selects): the hold made the ring a shape")
            #expect(change.ink.strokes.count == drawing.strokes.count + 1)
        }
    }

    @Test("With draw and hold off, a ring held round nothing stays as drawn")
    func circleToSelectAloneMakesNoShape() throws {
        let reporter = RecordingReporter()
        let (runtime, _, canvas) = try self.pages(reporter, tool: .pen(testPen, hold: PenHold(seconds: 0.5, shapes: false, selects: true)))
        defer { _ = runtime.retireAll() }
        ring(on: canvas, rest: 0.8)
        let change = try #require(reporter.inkChanges.last)
        #expect(reporter.drawnStrokes[reporter.inkChanges.count - 1] == nil)
        #expect(change.ink.strokes.count == 1)
    }

    @Test("A ring held round writing and then cancelled leaves the page as it was")
    func aCancelledRing() throws {
        let reporter = RecordingReporter()
        let (runtime, pages, canvas) = try self.pages(reporter, tool: .pen(testPen, hold: PenHold(seconds: 0.5, shapes: true, selects: true)))
        defer { _ = runtime.retireAll() }
        let drawing = Self.words()
        runtime.restoreInk(on: pages[0].id, drawing, seq: InkSeq(2))
        ring(on: canvas, rest: 0.8, lift: false)
        canvas.toolCancelled()
        #expect(canvas.ink == drawing)
        #expect(reporter.inkChanges.isEmpty)
        if case .strokes = canvas.phase { Issue.record("a cancelled ring selected") }
    }

    // MARK: - Circle to select after drawing

    /// A ring round the first two of `words()` that has landed, running
    /// `turns` round from the right.
    private static func landedRing(turns: Double = 1.05) -> InkStroke {
        InkStroke.drawn(testPen, through: (0...80).map { i -> CGPoint in
            let a = Double(i) / 80 * turns * 2 * .pi
            return CGPoint(x: 180 + 75 * cos(a), y: 50 + 42 * sin(a))
        })
    }

    /// The Pencil pressed at `point` and held for `seconds`, a third of a
    /// point either way, then on through `after` and lifted.
    private func press(at point: CGPoint, for seconds: Double, after: [CGPoint] = [], on canvas: PageCanvasController) {
        penDown(on: canvas, at: point)
        var t = 0.0
        while t < seconds {
            t += 0.05
            canvas.toolMoved([penSample(CGPoint(x: point.x + (Int(t * 20) % 2 == 0 ? 0.3 : -0.3), y: point.y), t: t)])
        }
        penMoves(on: canvas, through: after, from: t + 0.01)
        penUp(on: canvas, at: after.last ?? point, t: t + Double(after.count) * 0.01 + 0.02)
    }

    private func pressing(_ reporter: RecordingReporter, ring: InkStroke?, selectsByPress: Bool = true) throws -> (PagedCanvasController, PageCanvasController, RecordingFeel, Ink) {
        let (runtime, pages, canvas) = try self.pages(reporter, tool: .pen(testPen, hold: PenHold(
            seconds: 0.5, shapes: true, selects: true, selectsByPress: selectsByPress
        )))
        var drawing = Self.words()
        if let ring { drawing.strokes.append(ring) }
        runtime.restoreInk(on: pages[0].id, drawing, seq: InkSeq(2))
        let feel = RecordingFeel()
        canvas.feel = feel
        return (runtime, canvas, feel, drawing)
    }

    /// Where the pressed ring's line passes: its right-hand side.
    private static let onTheRing = CGPoint(x: 255, y: 50)

    @Test("Pressed and held on a ring round writing, the ring becomes the lasso: what it goes round is selected and the ring goes, in one change")
    func aPressedRingSelects() throws {
        let reporter = RecordingReporter()
        let ring = Self.landedRing()
        let (runtime, canvas, feel, drawing) = try pressing(reporter, ring: ring)
        defer { _ = runtime.retireAll() }
        press(at: Self.onTheRing, for: 1, on: canvas)
        let change = try #require(reporter.inkChanges.last, "the ring did not go")
        #expect(reporter.inkChanges.count == 1, "one change, one undo")
        #expect(change.ink.strokes.map(\.id) == drawing.strokes.dropLast().map(\.id), "only the ring went, and no dot landed")
        guard case .strokes(let frame) = canvas.phase else {
            Issue.record("the press raised no frame: \(canvas.phase)"); return
        }
        #expect(frame.strokes == Set(drawing.strokes.prefix(2).map(\.id)))
        #expect(feel.selections.count == 1, "the Pencil clicks once as the ring becomes the lasso")
        #expect(feel.snaps.isEmpty)
    }

    @Test("A press on a ring lifted before the lasso has gone round leaves the ring as ink and draws no dot")
    func anEarlyLiftLeavesTheRing() throws {
        let reporter = RecordingReporter()
        let (runtime, canvas, feel, drawing) = try pressing(reporter, ring: Self.landedRing())
        defer { _ = runtime.retireAll() }
        press(at: Self.onTheRing, for: RingPress.waits + RingPress.turns / 2, on: canvas)
        #expect(reporter.inkChanges.isEmpty)
        #expect(canvas.ink == drawing)
        if case .strokes = canvas.phase { Issue.record("an early lift selected") }
        #expect(feel.selections.isEmpty)
    }

    @Test("A press on a ring that moves away before the lasso has gone round is a stroke")
    func aPressThatMovesIsInk() throws {
        let reporter = RecordingReporter()
        let (runtime, canvas, _, drawing) = try pressing(reporter, ring: Self.landedRing())
        defer { _ = runtime.retireAll() }
        let away = stride(from: 4.0, through: 80, by: 4).map { CGPoint(x: Self.onTheRing.x + $0, y: Self.onTheRing.y + $0) }
        press(at: Self.onTheRing, for: 0.4, after: away, on: canvas)
        let change = try #require(reporter.inkChanges.last)
        #expect(change.ink.strokes.count == drawing.strokes.count + 1, "the stroke landed and the ring stayed")
        if case .strokes = canvas.phase { Issue.record("a press that moved selected") }
    }

    @Test("A ring most of the way round is pressed into the lasso; an arc a third open, a word and a ring round nothing are only pressed on")
    func whatAPressTakes() throws {
        for turns in [0.85, 0.9] {
            let reporter = RecordingReporter()
            let (runtime, canvas, _, _) = try pressing(reporter, ring: Self.landedRing(turns: turns))
            defer { _ = runtime.retireAll() }
            press(at: Self.onTheRing, for: 1, on: canvas)
            guard case .strokes = canvas.phase else { Issue.record("a ring \(turns) round was not pressed into the lasso"); continue }
        }
        let arc = Self.landedRing(turns: 0.65)
        let roundNothing = InkStroke.drawn(testPen, through: (0...80).map { i -> CGPoint in
            let a = Double(i) / 80 * 1.05 * 2 * .pi
            return CGPoint(x: 180 + 75 * cos(a), y: 500 + 42 * sin(a))
        })
        let cases: [(String, InkStroke?, CGPoint)] = [
            ("an arc", arc, Self.onTheRing),
            ("a word", nil, CGPoint(x: 180, y: 40)),
            ("a ring round nothing", roundNothing, CGPoint(x: 255, y: 500)),
        ]
        for (name, ring, point) in cases {
            let reporter = RecordingReporter()
            let (runtime, canvas, feel, drawing) = try pressing(reporter, ring: ring)
            defer { _ = runtime.retireAll() }
            press(at: point, for: 1, on: canvas)
            if case .strokes = canvas.phase { Issue.record("a press on \(name) selected") }
            #expect(feel.selections.isEmpty, "\(name)")
            let change = try #require(reporter.inkChanges.last, "\(name): the press drew nothing")
            #expect(change.ink.strokes.count == drawing.strokes.count + 1, "\(name): the press is a dot, and nothing went")
        }
    }

    @Test("With circle to select after drawing off, a press on a ring is a dot")
    func pressOff() throws {
        let reporter = RecordingReporter()
        let (runtime, canvas, _, drawing) = try pressing(reporter, ring: Self.landedRing(), selectsByPress: false)
        defer { _ = runtime.retireAll() }
        press(at: Self.onTheRing, for: 1, on: canvas)
        if case .strokes = canvas.phase { Issue.record("the press selected with the mode off") }
        #expect(reporter.inkChanges.last?.ink.strokes.count == drawing.strokes.count + 1)
    }

    @Test("A press on a ring cancelled after it became the lasso puts the ring back and reports nothing")
    func aCancelledPress() throws {
        let reporter = RecordingReporter()
        let (runtime, canvas, _, drawing) = try pressing(reporter, ring: Self.landedRing())
        defer { _ = runtime.retireAll() }
        penDown(on: canvas, at: Self.onTheRing)
        for i in 1...20 { canvas.toolMoved([penSample(Self.onTheRing, t: Double(i) * 0.05)]) }
        canvas.toolCancelled()
        #expect(canvas.ink == drawing)
        #expect(reporter.inkChanges.isEmpty)
        if case .strokes = canvas.phase { Issue.record("a cancelled press selected") }
    }

    @Test("A press lands without aiming: 20 screen points off the ring's line it still turns the ring, and the Pencil may drift 8")
    func aPressIsForgiving() throws {
        let reporter = RecordingReporter()
        let (runtime, canvas, _, drawing) = try pressing(reporter, ring: Self.landedRing())
        defer { _ = runtime.retireAll() }
        let zoom = Double(canvas.scrollView.zoomScale)
        // Outside the ring, 20 screen points beyond its edge.
        let off = CGPoint(x: Self.onTheRing.x + 20 / zoom + testPen.widthPoints / 2, y: Self.onTheRing.y)
        penDown(on: canvas, at: off)
        for i in 1...20 {
            // Wandering, as a held nib does: out to 8 screen points and back.
            let wander = 8 / zoom * sin(Double(i) / 20 * .pi)
            canvas.toolMoved([penSample(CGPoint(x: off.x + wander, y: off.y + wander / 2), t: Double(i) * 0.05)])
        }
        penUp(on: canvas, at: off, t: 1.05)
        guard case .strokes(let frame) = canvas.phase else {
            Issue.record("a press 20 points off the line did nothing: \(canvas.phase)"); return
        }
        #expect(frame.strokes == Set(drawing.strokes.prefix(2).map(\.id)))
        #expect(RingPress.drift == 12 && PageCanvasController.pressReach == 24)
    }

    @Test("A press 30 screen points off the ring's line is ink")
    func aPressTooFarIsInk() throws {
        let reporter = RecordingReporter()
        let (runtime, canvas, _, drawing) = try pressing(reporter, ring: Self.landedRing())
        defer { _ = runtime.retireAll() }
        let zoom = Double(canvas.scrollView.zoomScale)
        press(at: CGPoint(x: Self.onTheRing.x + 30 / zoom + testPen.widthPoints / 2, y: Self.onTheRing.y), for: 1, on: canvas)
        if case .strokes = canvas.phase { Issue.record("a press far off the line selected") }
        #expect(reporter.inkChanges.last?.ink.strokes.count == drawing.strokes.count + 1)
    }

    @Test("A selection circle to select made goes at the next pen touch or tap off it, which draws nothing, by either hold")
    func aGestureSelectionIsDismissed() throws {
        for byPress in [true, false] {
            let reporter = RecordingReporter()
            let (runtime, canvas, _, _) = try pressing(reporter, ring: byPress ? Self.landedRing() : nil)
            defer { _ = runtime.retireAll() }
            if byPress { press(at: Self.onTheRing, for: 1, on: canvas) } else { ring(on: canvas, rest: 0.8) }
            guard case .strokes = canvas.phase else { Issue.record("by press \(byPress): nothing was selected"); continue }
            let changes = reporter.inkChanges.count
            penDown(on: canvas, at: CGPoint(x: 400, y: 600))
            penMoves(on: canvas, through: [CGPoint(x: 410, y: 610), CGPoint(x: 420, y: 620)])
            penUp(on: canvas, at: CGPoint(x: 420, y: 620), t: 0.1)
            if case .strokes = canvas.phase { Issue.record("by press \(byPress): a pen touch off the selection left it up") }
            #expect(reporter.inkChanges.count == changes, "by press \(byPress): the touch that took it down drew nothing")
            commitStroke(on: canvas, from: CGPoint(x: 400, y: 600), to: CGPoint(x: 500, y: 600))
            #expect(reporter.inkChanges.count == changes + 1, "by press \(byPress): the next touch writes")
        }
        let reporter = RecordingReporter()
        let (runtime, canvas, _, _) = try pressing(reporter, ring: Self.landedRing())
        defer { _ = runtime.retireAll() }
        press(at: Self.onTheRing, for: 1, on: canvas)
        guard case .strokes = canvas.phase else { Issue.record("nothing was selected"); return }
        canvas.tapped(at: CGPoint(x: 400, y: 600))
        if case .strokes = canvas.phase { Issue.record("a tap off the selection left it up") }
    }

    @Test("Every hold that acts clicks: three snaps are three clicks, on one kept generator tied to the view the Pencil's touches arrive on")
    func everyHoldClicks() throws {
        let reporter = RecordingReporter()
        let (runtime, _, canvas) = try self.pages(reporter, tool: .pen(testPen, hold: PenHold(seconds: 0.5, shapes: true, selects: true)))
        defer { _ = runtime.retireAll() }
        let feel = RecordingFeel()
        canvas.feel = feel
        for _ in 0..<3 { hold(Self.wobbly, on: canvas) }
        #expect(feel.snaps.count == 3)
        #expect(feel.prepared == 3, "readied as each stroke came down")
        let pencil = PencilFeel(touches: canvas.scrollView, page: canvas.pageView)
        let generator = pencil.generator
        for _ in 0..<3 {
            pencil.prepare()
            pencil.snapped(at: CGPoint(x: 100, y: 100))
            pencil.selected(at: CGPoint(x: 100, y: 100))
        }
        #expect(pencil.generator === generator, "one generator, kept")
        #expect(generator.view === canvas.scrollView && canvas.scrollView.window != nil,
                "tied to the view the Pencil's touches arrive on, in the window")
    }

    @Test("The Pencil clicks when draw and hold snaps a line, and when a ring held while drawing becomes the lasso")
    func theHoldsClick() throws {
        let reporter = RecordingReporter()
        let (runtime, pages, canvas) = try self.pages(reporter, tool: .pen(testPen, hold: PenHold(seconds: 0.5, shapes: true, selects: true)))
        defer { _ = runtime.retireAll() }
        let feel = RecordingFeel()
        canvas.feel = feel
        hold(Self.wobbly, on: canvas)
        #expect(feel.snaps.count == 1, "the line snapped with one click")
        #expect(feel.prepared >= 1, "the click was readied when the Pencil came down")
        runtime.restoreInk(on: pages[0].id, Self.words(), seq: InkSeq(3))
        ring(on: canvas, rest: 0.8)
        #expect(feel.selections.count == 1, "the ring became the lasso with one click")
        #expect(feel.snaps.count == 1)
    }

    @Test("An eraser drag over bare paper reports nothing")
    func anEraserOverNothingReportsNothing() throws {
        let reporter = RecordingReporter()
        let (runtime, pages, canvas) = try self.pages(reporter, tool: .eraser(CanvasEraser(.standard, diameter: 20)))
        runtime.restoreInk(on: pages[0].id, strokeDrawing(strokes: 1), seq: InkSeq(2))
        commitStroke(on: canvas, from: CGPoint(x: 100, y: 500), to: CGPoint(x: 300, y: 500))
        for kind in [CanvasEraser.Kind.stroke, .precision] {
            runtime.apply(CanvasEnvironment(tool: .eraser(CanvasEraser(kind, diameter: 20)), theme: .macaron, appearance: .light))
            commitStroke(on: canvas, from: CGPoint(x: 100, y: 500), to: CGPoint(x: 300, y: 500))
        }
        #expect(reporter.inkChanges.isEmpty)
        #expect(canvas.ink.strokes.count == 1)
        _ = runtime.retireAll()
    }

    // MARK: - The lasso

    private func lasso(_ points: [CGPoint], on canvas: PageCanvasController) {
        penDown(on: canvas, at: points[0])
        penMoves(on: canvas, through: Array(points.dropFirst()))
        penUp(on: canvas, at: points[0])
    }

    @Test("The lasso selects the strokes it closes around; a drag moves them, reported once; Delete removes them")
    func theLassoSelectsMovesAndDeletes() throws {
        let reporter = RecordingReporter()
        let (runtime, pages, canvas) = try self.pages(reporter, tool: .lasso(.freehand))
        runtime.restoreInk(on: pages[0].id, strokeDrawing(strokes: 3), seq: InkSeq(2))
        let ids = canvas.ink.strokes.map(\.id)

        lasso([CGPoint(x: 20, y: 30), CGPoint(x: 340, y: 30), CGPoint(x: 340, y: 70), CGPoint(x: 20, y: 70)], on: canvas)
        #expect(reporter.inkChanges.isEmpty, "a selection is not ink")
        guard case .strokes(let frame) = canvas.phase else {
            Issue.record("the lasso raised no frame: \(canvas.phase)"); _ = runtime.retireAll(); return
        }
        #expect(frame.strokes == Set(ids.prefix(2)))

        let before = canvas.ink.strokes.map(\.bounds)
        canvas.moveSelection(frame.strokes, by: CGVector(dx: 10, dy: 200))
        #expect(reporter.inkChanges.count == 1)
        let moved = try #require(reporter.inkChanges.last?.ink)
        #expect(moved.strokes.map(\.id) == ids, "a move keeps every stroke, in order")
        #expect(abs(moved.strokes[0].bounds.minY - (before[0].minY + 200)) < 0.01)
        #expect(abs(moved.strokes[1].bounds.minX - (before[1].minX + 10)) < 0.01)
        #expect(moved.strokes[2] == canvas.ink.strokes[2] && moved.strokes[2].bounds == before[2])

        frame.deleteRequested()
        #expect(reporter.inkChanges.count == 2)
        #expect(reporter.inkChanges.last?.ink.strokes.map(\.id) == [ids[2]])
        if case .strokes = canvas.phase { Issue.record("the frame stayed up over nothing") }
        _ = runtime.retireAll()
    }

    @Test("A selection's menu has Ask, which reports the frame on the page and changes nothing")
    func theSelectionAsks() throws {
        let reporter = RecordingReporter()
        let (runtime, pages, canvas) = try self.pages(reporter, tool: .lasso(.freehand))
        runtime.restoreInk(on: pages[0].id, strokeDrawing(strokes: 3), seq: InkSeq(2))
        lasso([CGPoint(x: 20, y: 30), CGPoint(x: 340, y: 30), CGPoint(x: 340, y: 70), CGPoint(x: 20, y: 70)], on: canvas)
        guard case .strokes(let frame) = canvas.phase else {
            Issue.record("the lasso raised no frame: \(canvas.phase)"); _ = runtime.retireAll(); return
        }
        #expect(canvas.selectionBar?.accessibilityIdentifier == "Selection toolbar", "the lift brings the toolbar")
        frame.onMenuRequested?()
        #expect(canvas.selectionBar == nil, "a tap puts it away")
        frame.onMenuRequested?()
        #expect(canvas.selectionBar != nil, "and another brings it back")
        frame.onDragged?(CGVector(dx: 4, dy: 0))
        #expect(canvas.selectionBar == nil, "a drag has the page to itself")
        frame.onDragEnded?(.zero)
        #expect(canvas.selectionBar != nil)
        canvas.performSelectionAction(.ask)
        #expect(canvas.selectionBar == nil, "the question has its place")
        #expect(reporter.asks.count == 1)
        let asked = try #require(reporter.asks.first)
        #expect(asked.page == pages[0].id)
        #expect(asked.region == PageRect(x: 20, y: 30, width: 320, height: 40), "the drawn region in page points")
        #expect(reporter.inkChanges.isEmpty, "an Ask is not ink")
        guard case .strokes = canvas.phase else {
            Issue.record("the Ask put the selection down"); _ = runtime.retireAll(); return
        }
        _ = runtime.retireAll()
    }

    @Test("Lasso overlap includes a sliver of visible ink, with optional reach beyond the boundary")
    func theLassoTakesWhatItTouches() throws {
        let ink = strokeDrawing(strokes: 1)
        let stroke = try #require(ink.strokes.first)
        let bound = stroke.bounds
        let touches = CGRect(x: bound.midX, y: bound.minY, width: 1, height: 0.5)
        let nearby = CGRect(x: bound.midX, y: bound.minY - 2, width: 1, height: 1)
        #expect(LassoCoverage(outline: CGPath(rect: touches, transform: nil), reach: 0).strokes(in: ink) == [stroke.id])
        let outline = CGPath(rect: nearby, transform: nil)
        #expect(LassoCoverage(outline: outline, reach: 0).strokes(in: ink).isEmpty)
        #expect(LassoCoverage(outline: outline, reach: 2).strokes(in: ink) == [stroke.id])
    }

    @Test("Both lasso shapes leave an empty region up and open its toolbar when tapped")
    func anEmptyLassoStaysVisible() throws {
        for shape in LassoShape.allCases {
            let reporter = RecordingReporter()
            let (runtime, _, canvas) = try self.pages(reporter, tool: .lasso(shape))
            defer { _ = runtime.retireAll() }
            let first = CGPoint(x: 120, y: 150)
            let middle = CGPoint(x: 120, y: 240)
            let last = CGPoint(x: 260, y: 260)
            penDown(on: canvas, at: first)
            penMoves(on: canvas, through: [middle])
            penUp(on: canvas, at: last)
            guard case .strokes(let frame) = canvas.phase else {
                Issue.record("an empty \(shape) lasso disappeared")
                continue
            }
            #expect(frame.isEmpty)
            #expect(frame.regionOnPage == CGRect(x: 120, y: 150, width: 140, height: 110))
            #expect(canvas.selectionBar == nil)
            frame.onMenuRequested?()
            #expect(canvas.selectionBar != nil)
            #expect(reporter.inkChanges.isEmpty)
            canvas.tapped(at: CGPoint(x: 550, y: 600))
            #expect(canvas.selectionBar == nil)
            if case .strokes = canvas.phase { Issue.record("tapping away left the lasso visible") }
        }
    }

    @Test("The temporary lasso starts on Pencil contact and stays latched after release")
    func temporaryLassoOnlyTakesOnePencilUse() throws {
        let reporter = RecordingReporter()
        let (runtime, pages, canvas) = try self.pages(reporter, tool: .pen(testPen))
        defer { _ = runtime.retireAll() }
        let drawing = strokeDrawing(strokes: 1)
        runtime.restoreInk(on: pages[0].id, drawing, seq: InkSeq(2))
        let first = CGPoint(x: 100, y: 30)
        let last = CGPoint(x: 110, y: 50)

        _ = runtime.setTemporaryTool(.lasso(.freehand))
        #expect(!runtime.setTemporaryTool(nil), "a release before contact leaves the pen armed for ink")
        commitStroke(on: canvas, from: CGPoint(x: 100, y: 500), to: CGPoint(x: 240, y: 500))
        #expect(reporter.inkChanges.count == 1)

        _ = runtime.setTemporaryTool(.lasso(.rectangle))
        penDown(on: canvas, at: first)
        _ = runtime.setTemporaryTool(.lasso(.freehand))
        #expect(canvas.temporaryTool == nil, "repeated squeeze input cannot arm a second lasso")
        #expect(runtime.setTemporaryTool(nil), "the tip used the squeeze")
        penMoves(on: canvas, through: [CGPoint(x: 200, y: 90)])
        penUp(on: canvas, at: last)
        guard case .strokes(let frame) = canvas.phase else {
            Issue.record("releasing the squeeze interrupted the lasso")
            return
        }
        #expect(frame.strokes == Set(drawing.strokes.map(\.id)))
        #expect(frame.regionOnPage == CGRect(x: 100, y: 30, width: 10, height: 20))
        #expect(reporter.inkChanges.count == 1, "the lasso never added ink")
        commitStroke(on: canvas, from: CGPoint(x: 100, y: 600), to: CGPoint(x: 240, y: 600))
        #expect(reporter.inkChanges.count == 2, "the next touch writes")
    }

    @Test("A loop by hand stays as the selection's outline and survives an ink restore")
    func aFreehandLoopOutlinesTheSelection() throws {
        let reporter = RecordingReporter()
        let (runtime, pages, canvas) = try self.pages(reporter, tool: .lasso(.freehand))
        runtime.restoreInk(on: pages[0].id, strokeDrawing(strokes: 1), seq: InkSeq(2))
        // A loop by hand round the line, its ends a little apart.
        let loop = stride(from: 0.0, to: 2 * .pi * 0.95, by: 0.1).map { CGPoint(x: 180 + 170 * cos($0), y: 40 + 22 * sin($0)) }
        lasso(loop, on: canvas)
        guard case .strokes(let frame) = canvas.phase else {
            Issue.record("the loop raised no frame: \(canvas.phase)"); _ = runtime.retireAll(); return
        }
        let outline = try #require(frame.outlineOnPage, "a loop by hand is the outline")
        let box = outline.boundingBoxOfPath
        let drawn = CGMutablePath()
        drawn.addLines(between: loop)
        #expect(abs(box.minX - drawn.boundingBoxOfPath.minX) < 0.001)
        #expect(abs(box.minY - drawn.boundingBoxOfPath.minY) < 0.001)
        #expect(abs(box.maxX - drawn.boundingBoxOfPath.maxX) < 0.001)
        #expect(abs(box.maxY - drawn.boundingBoxOfPath.maxY) < 0.001)
        #expect(outline.contains(CGPoint(x: 180, y: 40)) && outline.contains(CGPoint(x: 335, y: 40)), "closed, the gap between its ends included")
        #expect(frame.frame.contains(box), "a drag anywhere in the loop moves the strokes")
        runtime.restoreInk(on: pages[0].id, canvas.ink, seq: InkSeq(3))
        guard case .strokes(let again) = canvas.phase else {
            Issue.record("the restore put the selection down"); _ = runtime.retireAll(); return
        }
        #expect(again.outlineOnPage != nil, "the loop comes back round the same strokes")
        _ = runtime.retireAll()
    }

    @Test("The rectangle lasso drags a box from corner to corner and takes what it closes around")
    func theRectangleLassoTakesItsBox() throws {
        let reporter = RecordingReporter()
        let (runtime, pages, canvas) = try self.pages(reporter, tool: .lasso(.rectangle))
        runtime.restoreInk(on: pages[0].id, strokeDrawing(strokes: 3), seq: InkSeq(2))
        let ids = canvas.ink.strokes.map(\.id)
        // From above the first line to between the second and the third: the
        // path wanders, and only its ends make the box.
        penDown(on: canvas, at: CGPoint(x: 20, y: 30))
        penMoves(on: canvas, through: [CGPoint(x: 200, y: 90), CGPoint(x: 100, y: 10), CGPoint(x: 340, y: 50)])
        penUp(on: canvas, at: CGPoint(x: 345, y: 68))
        guard case .strokes(let frame) = canvas.phase else {
            Issue.record("the box raised no frame: \(canvas.phase)"); _ = runtime.retireAll(); return
        }
        #expect(frame.strokes == [ids[0], ids[1]])
        #expect(frame.outlineOnPage?.boundingBoxOfPath == CGRect(x: 20, y: 30, width: 325, height: 38))
        #expect(reporter.inkChanges.isEmpty, "a selection is not ink")
        _ = runtime.retireAll()
    }

    @Test("A lasso round print on a PDF page, or a locked picture, takes nothing and comes up with Ask")
    func aLassoRoundPrintAsks() throws {
        let locked = imageLayer(x: 100, y: 300, width: 200, height: 200).withLock(true)
        let rows: [(String, PageGround, [Layer], CGFloat, Bool)] = [
            ("print", .picture, [], 40, true),
            ("a locked picture", .color(.white), [locked], 300, true),
            ("a page with nothing there", .color(.white), [locked], 40, false),
        ]
        for (name, ground, layers, y, comesUp) in rows {
            let reporter = RecordingReporter()
            let runtime = hosted(reporter)
            defer { _ = runtime.retireAll() }
            runtime.apply(CanvasEnvironment(tool: .lasso(.freehand), theme: .macaron, appearance: .light))
            let page = PageDescriptor(id: PageID(), geometry: .letter, ground: ground)
            runtime.setPages([page], seq: StructureSeq(1), answering: nil)
            installBlank(page.id, on: runtime, layers: layers)
            let canvas = try #require(runtime.canvases[page.id])
            lasso([CGPoint(x: 120, y: y), CGPoint(x: 260, y: y), CGPoint(x: 260, y: y + 60), CGPoint(x: 120, y: y + 60)], on: canvas)
            guard case .strokes(let frame) = canvas.phase else { Issue.record("\(name): no region"); continue }
            #expect(frame.isEmpty, "\(name)")
            #expect((canvas.selectionBar != nil) == comesUp, "\(name)")
            if !comesUp { frame.onMenuRequested?() }
            #expect(canvas.selectionBar?.buttons.first?.accessibilityLabel == "Ask", "\(name)")
            canvas.performSelectionAction(.ask)
            #expect(reporter.asks.map(\.region) == [PageRect(x: 120, y: Double(y), width: 140, height: 60)], "\(name)")
            #expect(canvas.selectionBar == nil, "\(name)")
        }
    }

    // MARK: - The highlighter's straight line

    private static let highlighter = InkEngine.defaults(.highlighter, color: RGBA8(red: 0xFF, green: 0xD6, blue: 0x0A, alpha: 0xFF))

    /// A stroke through `points`, a hundredth of a second apart, and the
    /// stroke the page kept.
    private func draw(_ points: [CGPoint], on canvas: PageCanvasController, reporter: RecordingReporter) throws -> InkStroke {
        penDown(on: canvas, at: points[0])
        penMoves(on: canvas, through: Array(points.dropFirst().dropLast()))
        penUp(on: canvas, at: points[points.count - 1], t: Double(points.count) * 0.01)
        return try #require(reporter.inkChanges.last?.ink.strokes.last)
    }

    @Test("A highlighter stroke close to straight lands as the line between its ends")
    func aNearlyStraightHighlightLandsStraight() throws {
        let reporter = RecordingReporter()
        let (runtime, pages, canvas) = try self.pages(reporter, tool: .pen(Self.highlighter, straightens: true, hold: PenHold(seconds: 0.5, shapes: false)))
        defer { _ = runtime.retireAll() }
        _ = pages
        // Across 200 points, wobbling two either side.
        let wobbly = stride(from: 0.0, through: 200, by: 4).map { CGPoint(x: 100 + $0, y: 300 + 2 * sin($0 / 9)) }
        let kept = try draw(wobbly, on: canvas, reporter: reporter)
        #expect(kept.samples.count == 2, "only its ends")
        let (first, last) = try (#require(kept.samples.first).point, #require(kept.samples.last).point)
        #expect(abs(first.x - 100) < 0.01 && abs(first.y - wobbly[0].y) < 0.01, "its first real sample: \(first)")
        #expect(abs(last.x - 300) < 0.01 && abs(last.y - wobbly[wobbly.count - 1].y) < 0.01, "its last real sample: \(last)")
        #expect(kept.pen == Self.highlighter)
    }

    @Test("A curved highlighter stroke, a scrub and a dab keep every sample")
    func aCurveIsLeftAlone() throws {
        let reporter = RecordingReporter()
        let (runtime, _, canvas) = try self.pages(reporter, tool: .pen(Self.highlighter, straightens: true, hold: PenHold(seconds: 0.5, shapes: false)))
        defer { _ = runtime.retireAll() }
        // A shallow arc, bowing 20 points over 200: a curve meant.
        let arc = stride(from: 0.0, through: 200, by: 4).map { CGPoint(x: 100 + $0, y: 400 - 20 * sin($0 / 200 * .pi)) }
        #expect(try draw(arc, on: canvas, reporter: reporter).samples.count > 2)
        // Back and forth over one word, which lies along a line.
        let scrub = (stride(from: 0.0, through: 80, by: 4).map { $0 } + stride(from: 80.0, through: 20, by: -4).map { $0 }).map { CGPoint(x: 100 + $0, y: 500) }
        #expect(try draw(scrub, on: canvas, reporter: reporter).samples.count > 2)
        let dab = stride(from: 0.0, through: 8, by: 1).map { CGPoint(x: 100 + $0, y: 600) }
        #expect(try draw(dab, on: canvas, reporter: reporter).samples.count > 2)
    }

    @Test("With the switch off, and for every other pen, a straight stroke keeps every sample")
    func noSwitchNoStraightLine() throws {
        let reporter = RecordingReporter()
        let (runtime, _, canvas) = try self.pages(reporter, tool: .pen(Self.highlighter, straightens: false))
        defer { _ = runtime.retireAll() }
        let line = stride(from: 0.0, through: 200, by: 4).map { CGPoint(x: 100 + $0, y: 300 + 2 * sin($0 / 9)) }
        #expect(try draw(line, on: canvas, reporter: reporter).samples.count > 2)
        runtime.apply(testEnvironment)
        #expect(try draw(line.map { CGPoint(x: $0.x, y: $0.y + 100) }, on: canvas, reporter: reporter).samples.count > 2)
    }

    @Test("Holding still at the end straightens any highlighter stroke, and its end follows the Pencil")
    func holdingStraightens() throws {
        let reporter = RecordingReporter()
        let (runtime, _, canvas) = try self.pages(reporter, tool: .pen(Self.highlighter, straightens: true, hold: PenHold(seconds: 0.5, shapes: false)))
        defer { _ = runtime.retireAll() }
        // An arc, then the Pencil resting at its end for over half a second,
        // a point either way, then on to where it lifts.
        let arc = stride(from: 0.0, through: 200, by: 4).map { CGPoint(x: 100 + $0, y: 400 - 40 * sin($0 / 200 * .pi)) }
        penDown(on: canvas, at: arc[0])
        penMoves(on: canvas, through: Array(arc.dropFirst()))
        let end = arc[arc.count - 1]
        let rest = arc.count
        for i in 0..<7 {
            canvas.toolMoved([penSample(CGPoint(x: end.x + Double(i % 2), y: end.y), t: Double(rest) * 0.01 + Double(i) * 0.1)])
        }
        penMoves(on: canvas, through: [CGPoint(x: 310, y: 410), CGPoint(x: 320, y: 420)], from: Double(rest) * 0.01 + 0.8)
        penUp(on: canvas, at: CGPoint(x: 330, y: 430), t: Double(rest) * 0.01 + 0.9)
        let kept = try #require(reporter.inkChanges.last?.ink.strokes.last)
        #expect(kept.samples.count == 2)
        #expect(kept.samples.last.map { abs($0.point.x - 330) < 0.01 && abs($0.point.y - 430) < 0.01 } == true, "the end followed the Pencil")
    }

    @Test("Resting where it landed is a dot, not a line: the stroke drawn after stays as drawn")
    func restingAtTheStartStraightensNothing() throws {
        let reporter = RecordingReporter()
        let (runtime, _, canvas) = try self.pages(reporter, tool: .pen(Self.highlighter, straightens: true, hold: PenHold(seconds: 0.5, shapes: false)))
        defer { _ = runtime.retireAll() }
        let start = CGPoint(x: 100, y: 400)
        penDown(on: canvas, at: start)
        for i in 1..<8 { canvas.toolMoved([penSample(start, t: Double(i) * 0.1)]) }
        let arc = stride(from: 4.0, through: 200, by: 4).map { CGPoint(x: 100 + $0, y: 400 - 40 * sin($0 / 200 * .pi)) }
        penMoves(on: canvas, through: arc, from: 0.8)
        penUp(on: canvas, at: CGPoint(x: 300, y: 400), t: 0.8 + Double(arc.count) * 0.01)
        #expect(try #require(reporter.inkChanges.last?.ink.strokes.last).samples.count > 2)
    }

    @Test("What reads as straight, by the thresholds the canvas holds")
    func theStraightLineThresholds() {
        func line(_ length: Double, bow: Double) -> [CGPoint] {
            stride(from: 0.0, through: length, by: 2).map { CGPoint(x: $0, y: bow * sin($0 / length * .pi)) }
        }
        #expect(StraightLine.isClose(line(200, bow: 9)), "a bow of 0.045 of its length")
        #expect(!StraightLine.isClose(line(200, bow: 12)), "a bow of 0.06")
        #expect(StraightLine.isClose(line(20, bow: 1.4)), "a short line's hand wobble")
        #expect(!StraightLine.isClose(line(12, bow: 0)), "shorter than a line")
        // A 45° arc bows 0.10 of its chord and stays a curve.
        let arc = stride(from: -22.5, through: 22.5, by: 1.0).map { degrees -> CGPoint in
            let a = degrees * .pi / 180
            return CGPoint(x: 300 * sin(a), y: 300 * cos(a))
        }
        #expect(!StraightLine.isClose(arc))
    }

    // MARK: - Draw and hold

    /// A stroke through `points`, a hundredth of a second apart, then the
    /// Pencil resting at its end for `rest` seconds, a point either way, and
    /// on through `after` to where it lifts.
    private func hold(_ points: [CGPoint], rest: Double = 0.7, after: [CGPoint] = [], on canvas: PageCanvasController) {
        penDown(on: canvas, at: points[0])
        penMoves(on: canvas, through: Array(points.dropFirst()))
        let end = points[points.count - 1]
        var t = Double(points.count) * 0.01
        for i in 0...Int((rest * 10).rounded()) {
            canvas.toolMoved([penSample(CGPoint(x: end.x + Double(i % 2), y: end.y), t: t + Double(i) * 0.1)])
        }
        t += rest + 0.1
        penMoves(on: canvas, through: after, from: t)
        penUp(on: canvas, at: after.last ?? end, t: t + Double(after.count) * 0.01)
    }

    /// How far `point` lies from the line through `a` and `b`.
    private func off(_ point: CGPoint, _ a: CGPoint, _ b: CGPoint) -> Double {
        abs((b.x - a.x) * (point.y - a.y) - (b.y - a.y) * (point.x - a.x)) / hypot(b.x - a.x, b.y - a.y)
    }

    private static let wobbly = stride(from: 0.0, through: 200, by: 4).map { CGPoint(x: 100 + $0, y: 300 + 2 * sin($0 / 9)) }

    @Test("A pen stroke held still at its end becomes its line, and the report carries it as drawn")
    func aHeldPenLineIsALine() throws {
        let reporter = RecordingReporter()
        let (runtime, _, canvas) = try self.pages(reporter, tool: .pen(testPen, hold: PenHold(seconds: 0.5)))
        defer { _ = runtime.retireAll() }
        hold(Self.wobbly, after: [CGPoint(x: 310, y: 320), CGPoint(x: 320, y: 340)], on: canvas)
        #expect(reporter.inkChanges.count == 1, "one report, when the Pencil lifts")
        let kept = try #require(reporter.inkChanges.last?.ink.strokes.last)
        let drawn = try #require(reporter.drawnStrokes[0], "the stroke as the hand drew it rides the report")
        #expect(kept.id != drawn.id, "each under an identity of its own")
        #expect(kept.pen == testPen && drawn.pen == testPen)
        let a = try #require(kept.samples.first).point, b = try #require(kept.samples.last).point
        #expect(hypot(a.x - 100, a.y - 300) < 3, "it starts where the hand did: \(a)")
        #expect(hypot(b.x - 320, b.y - 340) < 0.5, "its end followed the Pencil to the lift: \(b)")
        #expect(kept.samples.allSatisfy { off($0.point, a, b) < 0.5 }, "every sample on the line")
        let first = try #require(drawn.samples.first).point, last = try #require(drawn.samples.last).point
        #expect(drawn.samples.contains { off($0.point, first, last) > 1 }, "the stroke as drawn keeps its wobble")
        #expect(hypot(last.x - 300, last.y - 300) < 4, "and ends where the hold began: \(last)")
    }

    @Test("A circle drawn and held is a circle, and stays as it was read while the Pencil moves on")
    func aHeldCircleIsACircle() throws {
        let reporter = RecordingReporter()
        let (runtime, _, canvas) = try self.pages(reporter, tool: .pen(testPen, hold: PenHold(seconds: 0.5)))
        defer { _ = runtime.retireAll() }
        let centre = CGPoint(x: 300, y: 400)
        let circle = stride(from: 0.0, through: 2 * .pi + 0.3, by: 0.05).map { a in
            let r = 80 + 2 * sin(5 * a)
            return CGPoint(x: centre.x + r * cos(a), y: centre.y + r * sin(a))
        }
        hold(circle, after: [CGPoint(x: 500, y: 600), CGPoint(x: 520, y: 620)], on: canvas)
        let kept = try #require(reporter.inkChanges.last?.ink.strokes.last)
        #expect(reporter.drawnStrokes[0] != nil)
        let radii = kept.samples.map { hypot($0.point.x - centre.x, $0.point.y - centre.y) }
        #expect(radii.allSatisfy { abs($0 - 80) < 3 }, "every sample on the circle: \(radii.min() ?? 0) to \(radii.max() ?? 0)")
    }

    @Test("With draw and hold off, a held pen stroke stays as drawn")
    func drawAndHoldOff() throws {
        let reporter = RecordingReporter()
        let (runtime, _, canvas) = try self.pages(reporter, tool: .pen(testPen))
        defer { _ = runtime.retireAll() }
        hold(Self.wobbly, on: canvas)
        let kept = try #require(reporter.inkChanges.last?.ink.strokes.last)
        #expect(reporter.drawnStrokes.isEmpty)
        let a = try #require(kept.samples.first).point, b = try #require(kept.samples.last).point
        #expect(kept.samples.contains { off($0.point, a, b) > 1 }, "the wobble is kept")
    }

    /// A candy cane: up a shaft, over the top, and a little way down.
    private static let cane: [CGPoint] = {
        let shaft: [CGPoint] = stride(from: 320.0, through: 140, by: -3).map { (y: Double) -> CGPoint in CGPoint(x: 100 + sin(y / 7), y: y) }
        let hook: [CGPoint] = stride(from: Double.pi, through: 2 * Double.pi, by: 0.05).map { (a: Double) -> CGPoint in
            CGPoint(x: 135 + 35 * cos(a), y: 140 + 35 * sin(a))
        }
        let down: [CGPoint] = stride(from: 140.0, through: 170, by: 3).map { (y: Double) -> CGPoint in CGPoint(x: 170, y: y) }
        return shaft + hook + down.dropFirst()
    }()

    @Test("A candy cane held still snaps to its line and arc, with every shape or with arcs off, and the Pencil clicks")
    func aHeldCandyCaneSnaps() throws {
        for families in [ShapeFamilies.all, ShapeFamilies(arcs: false), ShapeFamilies(lines: false, arcs: false, rectangles: false, ellipses: false, polygons: false)] {
            let reporter = RecordingReporter()
            let (runtime, _, canvas) = try self.pages(reporter, tool: .pen(testPen, hold: PenHold(seconds: 0.5, families: families)))
            defer { _ = runtime.retireAll() }
            let feel = RecordingFeel()
            canvas.feel = feel
            hold(Self.cane, on: canvas)
            let kept = try #require(reporter.inkChanges.last?.ink.strokes.last)
            #expect(kept.isHeldShape, "\(families): the hold made it a shape")
            #expect(reporter.drawnStrokes[0] != nil, "the cane as drawn rides the report")
            #expect(feel.snaps.count == 1, "one click")
            let off: [Double] = kept.samples.map { (sample: StrokeSample) -> Double in
                Self.cane.map { (p: CGPoint) -> Double in hypot(p.x - sample.point.x, p.y - sample.point.y) }.min() ?? 0
            }
            #expect((off.max() ?? 0) < 8, "\(families): the shape keeps to the cane: \(off.max() ?? 0)")
        }
    }

    @Test("Six held lines, each landing 15 points off the last one's end, are one closed hexagon whose corners are drawn fused")
    func aHeldHexagonJoins() throws {
        let fountain = InkEngine.defaults(.fountain, color: RGBA8(red: 0x18, green: 0x30, blue: 0x4A, alpha: 0xFF))
        let reporter = RecordingReporter()
        let (runtime, _, canvas) = try self.pages(reporter, tool: .pen(fountain, hold: PenHold(seconds: 0.5)))
        defer { _ = runtime.retireAll() }
        try #require(ShapeJoin.reach / Double(canvas.scrollView.zoomScale) > 15 * 2.squareRoot() / 2 + 1,
                     "a 15-point miss is within reach at this zoom: \(canvas.scrollView.zoomScale)")
        let corners = drawHeldHexagon(on: canvas)
        #expect(reporter.inkChanges.count == 6)
        let strokes = canvas.ink.strokes
        try #require(strokes.count == 1, "the six lines are one stroke: \(strokes.count)")
        let hexagon = strokes[0]
        #expect(hexagon.isHeldShape)
        #expect(ShapeJoin.ends(of: hexagon) == nil, "closed: its last point runs back over its first side")
        // Each corner is one point of the stroke, near where it was aimed,
        // and the pen draws it at full width: no taper and no notch.
        let points = ShapeJoin.points(of: hexagon)
        let knots = hexagon.drawn.pieces.flatMap { $0 }
        #expect(hexagon.drawn.pieces.count == 1, "one body of ink, no gap")
        let full = knots.map(\.r).sorted()[knots.count / 2]
        for corner in corners {
            let nearest = try #require(points.min { hypot($0.x - corner.x, $0.y - corner.y) < hypot($1.x - corner.x, $1.y - corner.y) })
            #expect(hypot(nearest.x - corner.x, nearest.y - corner.y) < 16, "a corner near \(corner): \(nearest)")
            let there = knots.filter { hypot(Double($0.x) - nearest.x, Double($0.y) - nearest.y) < 2 }
            #expect(!there.isEmpty && there.allSatisfy { $0.r > 0.85 * full }, "drawn at full width round \(nearest)")
        }
        let drawn = try #require(reporter.drawnStrokes[5])
        #expect(!drawn.isHeldShape, "the last line as the hand drew it rides the report")
    }

    @Test("A held line whose start lands near a shape of another pen meets it but stays a stroke of its own")
    func aHeldLineMeetsAnotherPensShape() throws {
        let reporter = RecordingReporter()
        let (runtime, _, canvas) = try self.pages(reporter, tool: .pen(testPen, hold: PenHold(seconds: 0.5)))
        defer { _ = runtime.retireAll() }
        hold(Self.wobbly, on: canvas)
        let first = try #require(canvas.ink.strokes.last)
        let end = try #require(ShapeJoin.ends(of: first)).1
        let red = InkEngine.defaults(.ball, color: RGBA8(red: 0xC4, green: 0x29, blue: 0x29, alpha: 0xFF))
        runtime.apply(CanvasEnvironment(tool: .pen(red, hold: PenHold(seconds: 0.5)), theme: .macaron, appearance: .light))
        hold(stride(from: 0.0, through: 150, by: 4).map { CGPoint(x: end.x + 10, y: end.y + 12 + $0) }, on: canvas)
        #expect(canvas.ink.strokes.count == 2)
        let second = try #require(canvas.ink.strokes.last)
        let start = try #require(ShapeJoin.ends(of: second)).0
        #expect(hypot(start.x - end.x, start.y - end.y) < 0.01, "it starts on the first one's end: \(start) \(end)")
    }

    @Test("A scribble held still snaps to the lines and arcs that follow it")
    func aHeldScribbleSnaps() throws {
        let reporter = RecordingReporter()
        let (runtime, _, canvas) = try self.pages(reporter, tool: .pen(testPen, hold: PenHold(seconds: 0.5)))
        defer { _ = runtime.retireAll() }
        var state: UInt32 = 7
        func next() -> Double {
            state = state &* 1_664_525 &+ 1_013_904_223
            return Double(state >> 8) / Double(1 << 24)
        }
        var (x, y, heading) = (300.0, 300.0, 0.0)
        let scribble = (0..<400).map { _ -> CGPoint in
            heading += (next() - 0.5) * 1.6
            x += cos(heading) * 1.5
            y += sin(heading) * 1.5
            return CGPoint(x: x, y: y)
        }
        hold(scribble, on: canvas)
        #expect(reporter.drawnStrokes[0] != nil, "it turned, so the scribble as drawn rides the report")
        #expect(try #require(reporter.inkChanges.last?.ink.strokes.last).isHeldShape)
    }

    @Test("A dab held still stays a dot: a stroke too short to be a shape")
    func aHeldDabStays() throws {
        let reporter = RecordingReporter()
        let (runtime, _, canvas) = try self.pages(reporter, tool: .pen(testPen, hold: PenHold(seconds: 0.5)))
        defer { _ = runtime.retireAll() }
        hold([CGPoint(x: 300, y: 300), CGPoint(x: 303, y: 302), CGPoint(x: 305, y: 303)], on: canvas)
        #expect(reporter.drawnStrokes.isEmpty)
        #expect(try !#require(reporter.inkChanges.last?.ink.strokes.last).isHeldShape)
    }

    @Test("A restore keeps the selection around the strokes it still has")
    func aRestoreKeepsTheSelection() throws {
        let reporter = RecordingReporter()
        let (runtime, pages, canvas) = try self.pages(reporter, tool: .lasso(.freehand))
        runtime.restoreInk(on: pages[0].id, strokeDrawing(strokes: 2), seq: InkSeq(2))
        canvas.selectStrokes(Set(canvas.ink.strokes.map(\.id)))
        runtime.restoreInk(on: pages[0].id, Ink(strokes: [canvas.ink.strokes[1]]), seq: InkSeq(3))
        guard case .strokes(let frame) = canvas.phase else {
            Issue.record("the selection went with one of its strokes"); _ = runtime.retireAll(); return
        }
        #expect(frame.strokes == [canvas.ink.strokes[0].id])
        runtime.restoreInk(on: pages[0].id, Ink(), seq: InkSeq(4))
        if case .strokes = canvas.phase { Issue.record("the selection outlived its strokes") }
        _ = runtime.retireAll()
    }

    @Test("Any tool but the lasso puts the selection down")
    func anotherToolPutsTheSelectionDown() throws {
        let reporter = RecordingReporter()
        let (runtime, pages, canvas) = try self.pages(reporter, tool: .lasso(.freehand))
        runtime.restoreInk(on: pages[0].id, strokeDrawing(strokes: 1), seq: InkSeq(2))
        canvas.selectStrokes(Set(canvas.ink.strokes.map(\.id)))
        runtime.apply(CanvasEnvironment(tool: .lasso(.freehand), theme: .macaron, appearance: .light))
        guard case .strokes = canvas.phase else {
            Issue.record("lasso to lasso dropped the selection"); _ = runtime.retireAll(); return
        }
        runtime.apply(testEnvironment)
        if case .strokes = canvas.phase { Issue.record("the pen kept the lasso's selection") }
        _ = runtime.retireAll()
    }

    // MARK: - The tool use

    /// Two pages on page 0, a use begun on page 0 with `tool` in hand, and
    /// page 1's content installed under it, where it waits: the canvas the
    /// install builds is how a test sees the use end.
    private func aUseWithAnInstallWaiting(on runtime: PagedCanvasController, tool: CanvasTool) throws -> (PageCanvasController, PageID) {
        let pages = descriptors(2)
        runtime.apply(CanvasEnvironment(tool: tool, theme: .macaron, appearance: .light))
        runtime.setPages(pages, seq: StructureSeq(1), answering: nil)
        installBlank(pages[0].id, on: runtime)
        let canvas = try #require(runtime.canvases[pages[0].id])
        penDown(on: canvas)
        installBlank(pages[1].id, on: runtime)
        #expect(runtime.canvases[pages[1].id] == nil, "the install waits for the use")
        return (canvas, pages[1].id)
    }

    @Test("A lasso pass that selects nothing ends at the lift, and the install it held builds")
    func aLassoOverNothingEndsAtTheLift() throws {
        let reporter = RecordingReporter()
        let runtime = hosted(reporter)
        let (canvas, waiting) = try aUseWithAnInstallWaiting(on: runtime, tool: .lasso(.freehand))
        penUp(on: canvas)
        #expect(!canvas.isStrokeInFlight)
        #expect(runtime.canvases[waiting] != nil)
        #expect(reporter.inkChanges.isEmpty)
        _ = runtime.retireAll()
    }

    @Test("A use still drawing when the runtime leaves the window ends there, keeps nothing, and what waited for it runs")
    func aToolUseEndsWhenTheRuntimeLeavesTheWindow() async throws {
        let reporter = RecordingReporter()
        let runtime = PagedCanvasController(reporter: reporter, environment: testEnvironment)
        let window = host(runtime)
        let (canvas, waiting) = try aUseWithAnInstallWaiting(on: runtime, tool: .pen(testPen))

        window.rootViewController = UIViewController()
        try await waitUntil { !canvas.isStrokeInFlight }
        #expect(runtime.canvases[waiting] != nil)
        #expect(reporter.inkChanges.isEmpty, "a cancelled stroke is not kept")
        _ = runtime.retireAll()
    }

    @Test("A use still drawing when the app leaves the foreground ends a turn later, and what waited for it runs")
    func aToolUseEndsWhenTheAppLeavesTheForeground() async throws {
        let reporter = RecordingReporter()
        let runtime = hosted(reporter)
        let (canvas, waiting) = try aUseWithAnInstallWaiting(on: runtime, tool: .pen(testPen))

        runtime.endToolUses()
        #expect(canvas.isStrokeInFlight, "UIKit's own cancel has the turn first")
        try await waitUntil { !canvas.isStrokeInFlight }
        #expect(runtime.canvases[waiting] != nil)
        _ = runtime.retireAll()
    }

    @Test("A tool told during a stroke reaches the other canvases at once, and that canvas when the stroke ends")
    func aToolToldMidStrokeWaitsForTheStroke() throws {
        let reporter = RecordingReporter()
        let (runtime, pages, a) = try self.pages(reporter, 2)
        let b = try #require(runtime.canvases[pages[1].id])
        penDown(on: a)

        runtime.apply(CanvasEnvironment(tool: .text(.body, .leading), theme: .macaron, appearance: .light))
        #expect(!b.pencilIsEnabled)
        #expect(a.pencilIsEnabled, "the stroke keeps the tool it began with")

        penUp(on: a)
        #expect(!a.pencilIsEnabled)
        #expect(reporter.inkChanges.last?.ink.strokes.count == 1, "the stroke was reported before the tool changed")
        _ = runtime.retireAll()
    }

    @Test("A tap that puts a menu away leaves no dot, the next tap is a dot, and a stroke writes whatever is up")
    func aTapThatClosesIsNoDot() throws {
        let reporter = RecordingReporter()
        let (runtime, _, canvas) = try livePage(reporter, layers: [], tool: .pen(testPen, straightens: false, hold: nil))
        defer { _ = runtime.retireAll() }
        func tap(_ x: Double) {
            penDown(on: canvas, at: CGPoint(x: x, y: 300))
            penMoves(on: canvas, through: [CGPoint(x: x + 1, y: 301)])
            penUp(on: canvas, at: CGPoint(x: x + 1, y: 301), t: 0.05)
        }
        let root = try #require(canvas.view.window?.rootViewController)
        root.present(UIViewController(), animated: false)
        tap(100)
        #expect(reporter.inkChanges.isEmpty && canvas.ink.strokes.isEmpty && !canvas.isStrokeInFlight, "it only puts it away")
        tap(200)
        #expect(canvas.ink.strokes.count == 1, "the menu is still going, and this dot is meant")
        root.dismiss(animated: false)

        root.present(UIViewController(), animated: false)
        commitStroke(on: canvas)
        #expect(canvas.ink.strokes.count == 2, "a stroke is a stroke")
        let first = try #require(canvas.ink.strokes.last?.samples.first)
        #expect(abs(first.point.x - 100) < 0.1, "from where it began")
        // Round and back to where it began, as an o is.
        root.dismiss(animated: false)
        root.present(UIViewController(), animated: false)
        penDown(on: canvas, at: CGPoint(x: 400, y: 300))
        penMoves(on: canvas, through: [CGPoint(x: 420, y: 310), CGPoint(x: 410, y: 330), CGPoint(x: 400, y: 301)])
        penUp(on: canvas, at: CGPoint(x: 400, y: 300))
        #expect(canvas.ink.strokes.count == 3)
        root.dismiss(animated: false)
    }

    @Test("A lasso slashed through bare paper leaves nothing, and a loop round it stays to ask or paste")
    func aSlashRoundNothingGoes() throws {
        let (runtime, _, canvas) = try livePage(RecordingReporter(), layers: [])
        defer { _ = runtime.retireAll() }
        canvas.finishLasso(.freehand, through: (0..<30).map { CGPoint(x: 100 + 8 * Double($0), y: 200 + 6 * Double($0)) })
        guard case .idle = canvas.phase else { Issue.record("the slash stayed"); return }
        canvas.finishLasso(.freehand, through: (0..<30).map { CGPoint(x: 300 + 60 * cos(Double($0) / 5), y: 300 + 40 * sin(Double($0) / 5)) })
        guard case .strokes(let frame) = canvas.phase else { Issue.record("the loop went"); return }
        #expect(frame.isEmpty)
    }

    @Test("The page doesn't move from under a stroke when the chrome does: it goes where the chrome is once the Pencil is up")
    func theChromeWaitsForTheStroke() throws {
        let (runtime, _, canvas) = try livePage(RecordingReporter(), layers: [], tool: .pen(testPen, straightens: false, hold: nil))
        defer { _ = runtime.retireAll() }
        canvas.view.layoutIfNeeded()
        func place() -> CGPoint { canvas.pageView.convert(CGPoint(x: 100, y: 300), to: runtime.view) }
        let before = place()
        penDown(on: canvas)
        runtime.setChromeInsets(UIEdgeInsets(top: 156, left: 300, bottom: 20, right: 0))
        #expect(place() == before, "it moved under the Pencil")
        penUp(on: canvas)
        #expect(place() != before, "and never went")
        // One that comes back while it is drawn has nothing to do after.
        let after = place()
        penDown(on: canvas)
        runtime.setChromeInsets(.zero)
        runtime.setChromeInsets(UIEdgeInsets(top: 156, left: 300, bottom: 20, right: 0))
        penUp(on: canvas)
        #expect(place() == after)
    }

    private func solidImage() throws -> CGImage {
        let context = try #require(CGContext(
            data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 16,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(UIColor.red.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
        return try #require(context.makeImage())
    }
}

/// What the Pencil was told to feel, in order of kind.
@MainActor
final class RecordingFeel: CanvasFeel {
    private(set) var prepared = 0
    private(set) var snaps: [CGPoint] = []
    private(set) var selections: [CGPoint] = []

    func prepare() { prepared += 1 }
    func snapped(at point: CGPoint) { snaps.append(point) }
    func selected(at point: CGPoint) { selections.append(point) }
}
