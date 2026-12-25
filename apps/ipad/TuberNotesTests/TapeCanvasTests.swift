import CoreGraphics
import Foundation
import Testing
@testable import TNCanvas
@testable import TNModel
import UIKit

private let yellow = TapeLayer.colors[0]

@MainActor
private func strip(_ rect: CGRect, isLifted: Bool = false, locked: Bool = false, raised: Int64 = 5_000) -> Layer {
    Layer(
        id: LayerID(), transform: .unitSquare(to: PageRect(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height)),
        payload: .tape(TapeLayer(color: yellow, isLifted: isLifted)), locked: locked, raised: raised
    )
}

@MainActor
private func line(_ y: Double, from x: Double, to end: Double, at time: Int64 = 1_000) -> InkStroke {
    InkStroke.drawn(testPen, through: (0...20).map { CGPoint(x: x + (end - x) * Double($0) / 20, y: y) }).renewed(at: time)
}

/// Tape on a hosted canvas: what a drag lays, what a tap does with each tool
/// in hand, and what the other tools can't reach under it.
@Suite("Canvas: tape")
@MainActor
final class TapeCanvasTests: HostingSuite {
    private func page(_ reporter: RecordingReporter, _ strokes: [InkStroke] = [], layers: [Layer] = [], tool: CanvasTool = .tape(yellow)) throws
        -> (PagedCanvasController, PageID, PageCanvasController)
    {
        let (runtime, page, canvas) = try livePage(reporter, layers: layers, tool: tool)
        runtime.view.layoutIfNeeded()
        if !strokes.isEmpty { runtime.restoreInk(on: page, Ink(strokes: strokes), seq: InkSeq(2)) }
        return (runtime, page, canvas)
    }

    private func tap(_ canvas: PageCanvasController, _ x: Double, _ y: Double) {
        penDown(on: canvas, at: CGPoint(x: x, y: y))
        penUp(on: canvas, at: CGPoint(x: x + 1, y: y), t: 0.08)
    }

    private func strips(_ canvas: PageCanvasController) -> [UIView] {
        canvas.overlayView.subviews.filter { $0.backgroundColor == yellow.uiColor }
    }

    @Test("A drag lays one strip where it went, shown from the moment it is one, and it stays until the page's picture has it")
    func aDrag() throws {
        let reporter = RecordingReporter()
        let (runtime, _, canvas) = try page(reporter)
        penDown(on: canvas, at: CGPoint(x: 100, y: 200))
        penMoves(on: canvas, through: [CGPoint(x: 101, y: 200)])
        #expect(strips(canvas).isEmpty, "still a tap")
        penMoves(on: canvas, through: (1...10).map { CGPoint(x: 100 + 10 * Double($0), y: 200) }, from: 0.02)
        #expect(strips(canvas).count == 1 && reporter.tapesLaid.isEmpty)
        penUp(on: canvas, at: CGPoint(x: 220, y: 200))
        #expect(reporter.tapesLaid.map(\.rect) == [PageRect(x: 100, y: 186, width: 120, height: 28)] && reporter.inkChanges.isEmpty)
        #expect(!canvas.isStrokeInFlight && strips(canvas).count == 1, "it does not blink")
        canvas.setLayers([strip(CGRect(x: 100, y: 186, width: 120, height: 28))])
        _ = runtime.retireAll()
    }

    @Test("A strip the page would not take is gone again, and so is one the system took the Pencil from")
    func refused() throws {
        let reporter = RecordingReporter()
        reporter.takesTape = false
        let (runtime, _, canvas) = try page(reporter)
        commitStroke(on: canvas, from: CGPoint(x: 100, y: 200), to: CGPoint(x: 220, y: 200))
        #expect(reporter.tapesLaid.count == 1 && strips(canvas).isEmpty)
        penDown(on: canvas, at: CGPoint(x: 100, y: 200))
        penMoves(on: canvas, through: (1...10).map { CGPoint(x: 100 + 10 * Double($0), y: 200) })
        #expect(strips(canvas).count == 1)
        canvas.toolCancelled()
        #expect(reporter.tapesLaid.count == 1 && strips(canvas).isEmpty)
        _ = runtime.retireAll()
    }

    @Test("With the tape in hand the Pencil's tap lifts a strip, and another puts it back; a slip of the nib is a tap still")
    func aTap() throws {
        let reporter = RecordingReporter()
        let down = strip(CGRect(x: 100, y: 200, width: 120, height: 28))
        let (runtime, _, canvas) = try page(reporter, layers: [down])
        tap(canvas, 150, 214)
        #expect(reporter.tapesFlipped.map(\.layers) == [[down.id]] && reporter.tapesFlipped[0].isLifted && reporter.tapesLaid.isEmpty)
        // Before the notebook answers, a second tap goes by where it is headed.
        tap(canvas, 150, 214)
        #expect(reporter.tapesFlipped.last?.isLifted == false)
        canvas.setLayers([down].lifting([down.id]))
        penDown(on: canvas, at: CGPoint(x: 150, y: 214))
        penMoves(on: canvas, through: [CGPoint(x: 156, y: 214)])
        penUp(on: canvas, at: CGPoint(x: 158, y: 214), t: 0.1)
        #expect(reporter.tapesFlipped.count == 3 && reporter.tapesLaid.isEmpty)
        tap(canvas, 400, 500)
        #expect(reporter.tapesFlipped.count == 3, "bare paper")
        _ = runtime.retireAll()
    }

    @Test("Writing over tape is writing: a pen's dot on a strip is ink, and a finger lifts it")
    func withThePen() throws {
        let reporter = RecordingReporter()
        let down = strip(CGRect(x: 100, y: 200, width: 120, height: 28))
        let (runtime, _, canvas) = try page(reporter, layers: [down], tool: testEnvironment.tool)
        tap(canvas, 150, 214)
        canvas.tapped(at: CGPoint(x: 150, y: 214))
        #expect(reporter.inkChanges.count == 1 && reporter.tapesFlipped.isEmpty)
        canvas.tapped(at: CGPoint(x: 150, y: 214), withFinger: true)
        #expect(reporter.tapesFlipped.count == 1 && reporter.tapesFlipped[0].isLifted)
        // A palm that lands while the Pencil is there lifts nothing.
        canvas.received(.began, real: [penSample(CGPoint(x: 30, y: 30))], pencil: true)
        canvas.received(.cancelled, real: [], pencil: true)
        canvas.fingerLanded = CACurrentMediaTime()
        canvas.tapped(at: CGPoint(x: 150, y: 214), withFinger: true)
        #expect(reporter.tapesFlipped.count == 1)
        _ = runtime.retireAll()
    }

    @Test("The text tool lifts a strip at a tap and opens the words under a lifted one; a double tap on tape makes no box")
    func withText() throws {
        let reporter = RecordingReporter()
        let words = textLayer("the answer", x: 100, y: 200, width: 120, height: 28).withRaised(1_000)
        let down = strip(CGRect(x: 90, y: 200, width: 200, height: 28)), tool = CanvasTool.text(.body, .leading)
        let (runtime, _, canvas) = try page(reporter, layers: [words, down], tool: tool)
        canvas.tapped(at: CGPoint(x: 150, y: 214))
        #expect(reporter.tapesFlipped.count == 1 && reporter.textEditRequests.isEmpty)
        canvas.doubleTapped(at: CGPoint(x: 150, y: 214))
        #expect(reporter.textBoxRequests.isEmpty)
        canvas.setLayers([words, down].lifting([down.id]))
        canvas.tapped(at: CGPoint(x: 270, y: 214))
        #expect(reporter.tapesFlipped.map(\.isLifted) == [true, false], "nothing to type in there, so it goes back")
        _ = runtime.retireAll()
    }

    @Test("The lasso takes a strip at a tap to change it, and a lifted one is out of its way")
    func withTheLasso() throws {
        let reporter = RecordingReporter()
        let down = strip(CGRect(x: 100, y: 200, width: 120, height: 28)), picture = imageLayer(x: 90, y: 190)
        let (runtime, _, canvas) = try page(reporter, layers: [picture, down], tool: .lasso(.freehand))
        canvas.tapped(at: CGPoint(x: 150, y: 214), withFinger: true)
        #expect(reporter.tapesFlipped.isEmpty && canvas.selection == .layer(down.id))
        let names = canvas.selectionBar?.buttons.compactMap(\.accessibilityLabel)
        #expect(names == ["Yellow", "Blue", "Red", "Show", "Duplicate", "Delete", "More"])
        #expect(canvas.selectionBar?.buttons[0].accessibilityTraits.contains(.selected) == true)
        #expect(canvas.selectionBar?.buttons.allSatisfy { $0.bounds.width >= 44 && $0.bounds.height >= 44 } == true)
        canvas.performSelectionAction(.lift(true))
        #expect(reporter.tapesFlipped.count == 1 && canvas.selectionBar != nil)
        canvas.setLayers([picture, down].lifting([down.id]))
        #expect(canvas.selectionBar?.buttons.compactMap(\.accessibilityLabel).contains("Hide") == true, "its button turns over with it")
        var edits: [SelectionEdit] = []
        reporter.onSelectionEdited = { _, selection, edit in edits.append(edit); return .accepted(selection) }
        canvas.performSelectionAction(.paper(TapeLayer.colors[1]))
        if case .recolor(let color, _)? = edits.first { #expect(color == TapeLayer.colors[1]) } else { Issue.record("no color") }
        canvas.putDown()
        canvas.tapped(at: CGPoint(x: 150, y: 214), withFinger: true)
        #expect(canvas.selection == .layer(picture.id), "what a lifted strip hid is what is tapped")
        canvas.tapped(at: CGPoint(x: 215, y: 204), withFinger: true)
        #expect(canvas.selection == .layer(down.id), "and the strip where it hid nothing")
        _ = runtime.retireAll()
    }

    @Test("A bar with no room for the colors puts them in one button's menu")
    func aNarrowBar() {
        let paper = SelectionBar.Offer.Paper(colors: TapeLayer.papers, chosen: TapeLayer.colors[2])
        let offer = SelectionBar.Offer(subject: .tape(paper, isLifted: false), copy: true, cut: true, lock: true)
        let bar = SelectionBar(offer: offer, theme: .macaron, availableWidth: 288) { _ in }
        #expect(bar.buttons.compactMap(\.accessibilityLabel) == ["Color", "Show", "Duplicate", "Delete", "More"])
        #expect(bar.buttons[0].accessibilityValue == "Red" && bar.buttons[0].menu?.children.map(\.title) == ["Yellow", "Blue", "Red"])
        #expect(bar.bounds.width <= 288)
    }

    // MARK: Under it

    @Test("No eraser takes ink from under a strip, and each takes what was written on it", arguments: [CanvasEraser.Kind.stroke, .standard, .precision])
    func theErasers(mode: CanvasEraser.Kind) throws {
        let reporter = RecordingReporter()
        let under = line(214, from: 110, to: 210), over = line(214, from: 110, to: 210, at: 6_000)
        let down = strip(CGRect(x: 100, y: 200, width: 120, height: 28))
        let (runtime, page, canvas) = try page(reporter, [under], layers: [down], tool: .eraser(CanvasEraser(mode, diameter: 20)))
        commitStroke(on: canvas, from: CGPoint(x: 80, y: 214), to: CGPoint(x: 240, y: 214))
        #expect(canvas.ink.strokes == [under] && reporter.inkChanges.isEmpty)
        runtime.restoreInk(on: page, Ink(strokes: [under, over]), seq: InkSeq(3))
        commitStroke(on: canvas, from: CGPoint(x: 80, y: 214), to: CGPoint(x: 240, y: 214))
        #expect(canvas.ink.strokes.first == under)
        #expect(!canvas.ink.strokes.dropFirst().contains { $0.isVisible })
        // Lifted, it is on the page like anything else.
        canvas.setLayers([down].lifting([down.id]))
        commitStroke(on: canvas, from: CGPoint(x: 80, y: 214), to: CGPoint(x: 240, y: 214))
        #expect(!canvas.ink.strokes.contains { $0.isVisible })
        _ = runtime.retireAll()
    }

    @Test("A stroke that runs out from under a strip is erased up to the edge of it")
    func anEdge() throws {
        let reporter = RecordingReporter()
        let across = line(214, from: 110, to: 400)
        let (runtime, _, canvas) = try page(
            reporter, [across], layers: [strip(CGRect(x: 100, y: 200, width: 120, height: 28))], tool: .eraser(CanvasEraser(.standard, diameter: 20))
        )
        commitStroke(on: canvas, from: CGPoint(x: 80, y: 214), to: CGPoint(x: 420, y: 214))
        let left = try #require(canvas.ink.strokes.first)
        func isInk(at x: Double) -> Bool {
            !LassoCoverage(outline: CGPath(rect: CGRect(x: x - 1, y: 212, width: 2, height: 4), transform: nil), reach: 0).strokes(in: canvas.ink).isEmpty
        }
        #expect(left.isVisible && isInk(at: 150) && isInk(at: 208))
        #expect(!isInk(at: 230) && !isInk(at: 260) && !isInk(at: 390))
        _ = runtime.retireAll()
    }

    @Test("A loop round writing leaves what tape hides, and one that goes round the whole strip takes both")
    func theLoop() throws {
        let reporter = RecordingReporter()
        let hidden = line(214, from: 110, to: 210), seen = line(260, from: 110, to: 210)
        let down = strip(CGRect(x: 100, y: 200, width: 120, height: 28))
        let (runtime, _, canvas) = try page(reporter, [hidden, seen], layers: [down], tool: .lasso(.rectangle))
        canvas.finishLasso(.rectangle, through: [CGPoint(x: 105, y: 210), CGPoint(x: 215, y: 280)])
        #expect(canvas.selection?.strokeIDs == [seen.id])
        canvas.putDown()
        canvas.finishLasso(.rectangle, through: [CGPoint(x: 80, y: 180), CGPoint(x: 240, y: 280)])
        #expect(canvas.selection == .region([hidden.id, seen.id], [down.id]))
        _ = runtime.retireAll()
    }

    // MARK: Every strip at once

    @Test("Showing every answer lifts what is down and leaves what is lifted, in one report, and covering them puts all back")
    func allAtOnce() throws {
        let reporter = RecordingReporter()
        let one = strip(CGRect(x: 100, y: 200, width: 120, height: 28)), two = strip(CGRect(x: 100, y: 300, width: 120, height: 28), locked: true)
        let three = strip(CGRect(x: 100, y: 400, width: 120, height: 28))
        let (runtime, page, canvas) = try page(reporter, layers: [one, two, three].lifting([three.id]))
        runtime.liftTapes(true, on: page)
        #expect(reporter.tapesFlipped.map(\.layers) == [[one.id, two.id]], "a lock holds a strip in place, not down")
        canvas.setLayers([one, two, three].lifting([one.id, two.id, three.id]))
        runtime.liftTapes(true, on: page)
        #expect(reporter.tapesFlipped.count == 1, "nothing left to lift")
        runtime.liftTapes(false, on: page)
        #expect(reporter.tapesFlipped.last?.layers == [one.id, two.id, three.id] && reporter.tapesFlipped.last?.isLifted == false)
        _ = canvas
        _ = runtime.retireAll()
    }
}
