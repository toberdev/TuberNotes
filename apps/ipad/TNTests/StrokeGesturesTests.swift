import Foundation
import Testing
import UIKit
@testable import TNModel
@testable import TNEditor
@testable import TNNotebook

@Suite("Pen gestures: the scribble reading")
struct StrokeGesturesTests {
    @Test("A pen gestures record saved before the circle's hold was a choice reads as either, and one saved now keeps it")
    func theCircleHoldDecodes() throws {
        let old = #"{"isOn":true,"scribbleToErase":true,"scribbleTakesShapesAndHighlights":false,"circleToSelect":true}"#
        let read = try JSONDecoder().decode(PenGestures.self, from: Data(old.utf8))
        #expect(read == .builtIn)
        #expect(read.selectsWhileDrawing && read.selectsAfterDrawing)
        var after = PenGestures.builtIn
        after.circleHold = .afterDrawing
        let kept = try JSONDecoder().decode(PenGestures.self, from: JSONEncoder().encode(after))
        #expect(kept == after)
        #expect(!kept.selectsWhileDrawing && kept.selectsAfterDrawing)
        after.circleToSelect = false
        #expect(!after.selectsAfterDrawing, "circle to select off is either hold off")
    }

    @Test("Draw and hold saved before its shapes were a choice has them all, a family missing from a record is on, and each is its bit")
    func theShapesDecode() throws {
        let old = #"{"isOn":true,"hold":500}"#
        #expect(try JSONDecoder().decode(DrawAndHold.self, from: Data(old.utf8)) == .builtIn)
        let partial = #"{"isOn":true,"hold":750,"shapes":{"lines":false,"arcs":false}}"#
        let read = try JSONDecoder().decode(DrawAndHold.self, from: Data(partial.utf8))
        #expect(read.shapes == ShapeFamilies(lines: false, arcs: false))
        var chosen = DrawAndHold.builtIn
        chosen.shapes.circles = false
        #expect(try JSONDecoder().decode(DrawAndHold.self, from: JSONEncoder().encode(chosen)) == chosen)
        #expect(ShapeFamilies.all.bits == 0xFF)
        #expect(ShapeFamilies(lines: false, snapsAngles: false, arcs: false, rectangles: false, squares: false, ellipses: false, circles: false, polygons: false).bits == 0)
        #expect(ShapeFamilies(arcs: false).bits == 0xFF & ~4)
        #expect(ShapeFamilies(circles: false).bits == 0xFF & ~64)
    }

    @Test("Every stroke long enough to be a shape reads as one, with each family or none")
    func everyStrokeReads() throws {
        let shaft: [CGPoint] = stride(from: 320.0, through: 140, by: -3).map { CGPoint(x: 100, y: $0) }
        let hook: [CGPoint] = stride(from: Double.pi, through: 2 * Double.pi, by: 0.05).map { (a: Double) -> CGPoint in
            CGPoint(x: 135 + 35 * cos(a), y: 140 + 35 * sin(a))
        }
        let cane = shaft + hook
        #expect(try #require(HeldShape.read(cane)).kind == .curve, "a line into an arc")
        #expect(try #require(HeldShape.read(cane, families: ShapeFamilies(arcs: false))).kind == .polyline, "arcs off: lines alone")
        let none = ShapeFamilies(lines: false, snapsAngles: false, arcs: false, rectangles: false, squares: false, ellipses: false, circles: false, polygons: false)
        let ring: [CGPoint] = (0...60).map { (i: Int) -> CGPoint in
            let a = Double(i) / 60 * 2.1 * Double.pi
            return CGPoint(x: 100 + 50 * cos(a), y: 100 + 50 * sin(a))
        }
        #expect(try #require(HeldShape.read(ring)).kind == .circle)
        #expect(try #require(HeldShape.read(ring, families: ShapeFamilies(circles: false))).kind == .ellipse)
        #expect(try #require(HeldShape.read(ring, families: none)).isOpen == false, "every family off: a closed path still")
        #expect(HeldShape.read([CGPoint(x: 0, y: 0), CGPoint(x: 4, y: 3)]) == nil, "a dab is too short")
    }

    /// The reading of the last stroke, which is the one that just landed.
    func reading(_ strokes: [InkStroke], wide: Bool = false) -> ScribbleReading {
        ScribbleReading.measure(stroke: strokes.count - 1, in: strokes, takingShapesAndHighlights: wide)
    }

    /// Three short lines down the page, each a word's width.
    static func words() -> [InkStroke] {
        (0..<3).map { i in
            TestInk.line(from: CGPoint(x: 30, y: CGFloat(i) * 50), to: CGPoint(x: 90, y: CGFloat(i) * 50))
        }
    }

    @Test("A zigzag over two of three words takes those two")
    func zigzagOverTwoOfThree() {
        let scribble = TestInk.zigzag(over: CGRect(x: 20, y: -10, width: 80, height: 70), turns: 4)
        let read = reading(Self.words() + [scribble])
        #expect(read.turns >= ScribbleReading.minimumTurns)
        #expect(read.folding >= ScribbleReading.minimumFolding)
        #expect(read.reversals >= ScribbleReading.minimumReversals)
        #expect(read.shape == .scribble)
        #expect(read.subject == IndexSet([0, 1]))
    }

    @Test("A long line the scribble covers less than half of stays")
    func aLongLineOnlyPartlyUnder() {
        let long = TestInk.line(from: CGPoint(x: 0, y: 0), to: CGPoint(x: 300, y: 0))
        let word = TestInk.line(from: CGPoint(x: 30, y: 20), to: CGPoint(x: 90, y: 20))
        let scribble = TestInk.zigzag(over: CGRect(x: 20, y: -8, width: 80, height: 36), turns: 4)
        #expect(reading([long, word, scribble]).subject == IndexSet([1]))
    }

    @Test("A w is ink: at most its two cusps for turns, and the page is never looked at")
    func theLetterW() {
        let line = TestInk.line(from: CGPoint(x: 0, y: 30), to: CGPoint(x: 60, y: 30))
        let read = reading([line, TestInk.w(in: CGRect(x: 0, y: 0, width: 60, height: 60))])
        #expect((1...2).contains(read.turns))
        #expect(read.hits == nil)
        #expect(read.subject == nil)
    }

    @Test("Two loops around a line turn gently: no turns, no hit test")
    func doubleLoop() {
        let line = TestInk.line(from: CGPoint(x: 0, y: 50), to: CGPoint(x: 100, y: 50))
        let read = reading([line, TestInk.loops(around: CGRect(x: 0, y: 40, width: 100, height: 20), count: 2)])
        #expect(read.turns == 0)
        #expect(read.hits == nil)
    }

    @Test("A zigzag over blank paper is a scribble with nothing under it")
    func zigzagOverBlankPaper() {
        let read = reading([TestInk.zigzag(over: CGRect(x: 20, y: -10, width: 80, height: 70), turns: 4)])
        #expect(read.isScribble)
        #expect(read.hits == IndexSet())
        #expect(read.subject == nil)
    }

    @Test("Three passes are not a scribble: a z, or an equals drawn in one stroke")
    func threePasses() {
        let line = TestInk.line(from: CGPoint(x: 0, y: 10), to: CGPoint(x: 60, y: 10))
        let read = reading([line, TestInk.zigzag(over: CGRect(x: 0, y: 0, width: 60, height: 20), turns: 2)])
        #expect(read.reversals < ScribbleReading.minimumReversals)
        #expect(read.hits == nil)
    }

    @Test("A zigzag whose box meets a stroke it never comes near takes nothing")
    func boundsMeetButInkDoesNot() {
        let diagonal = TestInk.line(from: CGPoint(x: 100, y: 0), to: CGPoint(x: 0, y: 100))
        let scribble = TestInk.zigzag(over: CGRect(x: 0, y: 0, width: 30, height: 30), turns: 4)
        #expect(diagonal.bounds.intersects(scribble.bounds))
        #expect(reading([diagonal, scribble]).subject == nil)
    }

    @Test("A moved word is taken where it now is, not where it was")
    func movedWord() {
        let moved = TestInk.line(from: CGPoint(x: 30, y: 0), to: CGPoint(x: 90, y: 0), transform: CGAffineTransform(translationX: 0, y: 200))
        #expect(reading([moved, TestInk.zigzag(over: CGRect(x: 20, y: 190, width: 80, height: 20), turns: 4)]).subject == IndexSet([0]))
        #expect(reading([moved, TestInk.zigzag(over: CGRect(x: 20, y: -10, width: 80, height: 20), turns: 4)]).subject == nil)
    }

    @Test("A masked word is judged by the ink still on the page")
    func maskedWord() {
        // Erased from x = 60 on: the ink left runs from 30 to about 54.
        let masked = TestInk.erased(
            TestInk.line(from: CGPoint(x: 30, y: 0), to: CGPoint(x: 120, y: 0)),
            along: [CGPoint(x: 60, y: 0), CGPoint(x: 130, y: 0)], radius: 6
        )
        let overErased = reading([masked, TestInk.zigzag(over: CGRect(x: 64, y: -10, width: 50, height: 20), turns: 4)])
        #expect(overErased.subject == nil)
        let overInk = reading([masked, TestInk.zigzag(over: CGRect(x: 20, y: -10, width: 45, height: 20), turns: 4)])
        #expect(overInk.subject == IndexSet([0]))
    }

    @Test("A highlight under the scribble stays unless the option takes highlights")
    func highlightsNeedTheOption() {
        let highlight = TestInk.line(from: CGPoint(x: 30, y: 10), to: CGPoint(x: 90, y: 10), width: 14, kind: .highlighter)
        let word = TestInk.line(from: CGPoint(x: 30, y: 10), to: CGPoint(x: 90, y: 10))
        let scribble = TestInk.zigzag(over: CGRect(x: 20, y: 0, width: 80, height: 20), turns: 4)
        #expect(reading([highlight, word, scribble]).subject == IndexSet([1]))
        #expect(reading([highlight, word, scribble], wide: true).subject == IndexSet([0, 1]))
    }

    @Test("A shape draw and hold made stays unless the option takes shapes")
    func shapesNeedTheOption() throws {
        let ring = try #require(HeldShape.read(TestInk.polyline(
            (0...24).map { i in
                let a = Double(i) / 24 * 2 * .pi
                return CGPoint(x: 60 + 30 * cos(a), y: 10 + 30 * sin(a))
            }, spacing: 2, cusps: 1
        )))
        let pen = TestInk.pen()
        let like = PenSample(x: 0, y: 0, t: 1000, force: PenSample.ordinaryForce, altitude: 1.1, azimuth: 0, roll: 0)
        let shape = try #require(ring.stroke(pen, like: like).finish(id: StrokeID(), created: Date()))
        #expect(shape.isHeldShape)
        #expect(!TestInk.line(from: .zero, to: CGPoint(x: 50, y: 0)).isHeldShape, "a hand's samples are not a second apart")
        let word = TestInk.line(from: CGPoint(x: 40, y: 10), to: CGPoint(x: 80, y: 10))
        let scribble = TestInk.zigzag(over: CGRect(x: 25, y: -25, width: 70, height: 70), turns: 6)
        #expect(reading([shape, word, scribble]).subject == IndexSet([1]))
        #expect(reading([shape, word, scribble], wide: true).subject == IndexSet([0, 1]))
    }

    @Test("A highlighter scrubbed back and forth is a highlight, not a scribble")
    func aHighlighterScribble() {
        var points = TestInk.polyline([CGPoint(x: 20, y: 0), CGPoint(x: 100, y: 4), CGPoint(x: 20, y: 8), CGPoint(x: 100, y: 12), CGPoint(x: 20, y: 16), CGPoint(x: 100, y: 20)])
        points.append(CGPoint(x: 20, y: 24))
        let highlight = TestInk.stroke(points, width: 14, kind: .highlighter)
        #expect(reading(Self.words() + [highlight]).hits == nil)
    }
}

@Suite("Pen gestures: the $Q recogniser")
struct PointCloudTests {
    @Test("A cloud is its own nearest: distance zero to itself, more to anything else")
    func selfDistance() throws {
        let circle = try #require(PointCloud(Template.ellipse(width: 1, height: 1)))
        let zigzag = try #require(PointCloud(Template.zigzag(width: 3, height: 1, passes: 6)))
        #expect(circle.distance(to: circle) < 1e-9)
        #expect(circle.distance(to: zigzag) > 1)
    }

    @Test("A circle reads the same drawn either way and from any start")
    func articulationInvariant() throws {
        let forward = Template.ellipse(width: 2, height: 1)
        let backward = Array(forward.reversed())
        let rotated = Array(forward[20...] + forward[..<20])
        for path in [forward, backward, rotated] {
            #expect(StrokeShapeClass.classify(path)?.shape == .circle)
        }
    }

    @Test("Each template's own shape, drawn a little differently, reads as its class")
    func classes() {
        #expect(StrokeShapeClass.classify(Template.zigzag(width: 3.2, height: 1.1, passes: 7))?.shape == .scribble)
        #expect(StrokeShapeClass.classify(Template.rectangle(width: 2, height: 1.2))?.shape == .rectangle)
        #expect(StrokeShapeClass.classify([CGPoint(x: 0, y: 0), CGPoint(x: 5, y: 0.3)])?.shape == .line)
        #expect(StrokeShapeClass.classify(Template.ellipse(width: 3, height: 1.2))?.shape == .circle)
    }

    @Test("A point, or a stroke with no length, has no cloud")
    func noLength() {
        #expect(PointCloud([CGPoint(x: 1, y: 1)]) == nil)
        #expect(PointCloud([CGPoint(x: 1, y: 1), CGPoint(x: 1, y: 1)]) == nil)
    }

    @Test("A loop round a word reads as a circle; a rectangle, a line and a scribble do not")
    func circleReading() {
        let loop = Template.ellipse(width: 120, height: 40, turns: 1.08).map { CGPoint(x: $0.x + 200, y: $0.y + 100) }
        #expect(CircleReading.isCircle(loop))
        #expect(!CircleReading.isCircle(TestInk.polyline(Template.rectangle(width: 120, height: 40), cusps: 1)))
        #expect(!CircleReading.isCircle(TestInk.polyline([CGPoint(x: 0, y: 0), CGPoint(x: 120, y: 0)])))
        #expect(!CircleReading.isCircle(TestInk.polyline(Template.zigzag(width: 120, height: 30, passes: 6), cusps: 1)))
        // Open: three quarters of a ring is an arc, never a loop.
        let arc = Template.ellipse(width: 120, height: 40, turns: 0.75)
        #expect(!CircleReading.isCircle(arc))
    }
}
