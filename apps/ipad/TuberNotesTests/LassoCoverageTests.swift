import CoreGraphics
import QuartzCore
import Testing
@testable import TNCanvas
@testable import TNModel

/// The lasso's own arithmetic against the paths it stands in for: the
/// stroke's outline, which is the shape the page draws, and Core Graphics'
/// intersection of it with the loop.
@Suite("Lasso: what a loop takes")
@MainActor
struct LassoCoverageTests {
    private struct Dice: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    /// A hand's loop: closed, uneven, and as many points as a Pencil gives.
    private static func loop(around centre: CGPoint, across: Double, points: Int, using dice: inout Dice) -> CGPath {
        let phase = Double.random(in: 0...6, using: &dice), lobes = Double(Int.random(in: 2...5, using: &dice))
        let path = CGMutablePath()
        path.addLines(between: (0..<points).map { index in
            let turn = Double(index) / Double(points) * 2 * .pi
            let radius = across / 2 * (1 + 0.25 * sin(turn * lobes + phase))
            return CGPoint(x: centre.x + radius * cos(turn), y: centre.y + 0.7 * radius * sin(turn))
        })
        path.closeSubpath()
        return path
    }

    private static func scribbles(_ count: Int, points: Int, using dice: inout Dice) -> [InkStroke] {
        (0..<count).map { index in
            let x = Double.random(in: 60...300, using: &dice), y = Double.random(in: 60...300, using: &dice)
            var stroke = InkStroke.drawn(testPen, through: (0..<points).map { k in
                CGPoint(x: x + Double(k) * 3, y: y + 9 * sin(Double(k) * 0.9))
            })
            switch index % 4 {
            case 1:
                // Turned and grown, as Resize leaves it.
                stroke = stroke.transformed(by: CGAffineTransform(rotationAngle: 0.3).scaledBy(x: 1.2, y: 1.2)) ?? stroke
            case 2:
                // Stretched out of round.
                stroke = stroke.transformed(by: CGAffineTransform(scaleX: 1.3, y: 0.8)) ?? stroke
            case 3:
                let bite = EraseArea.Place(x: Int32((x + 12) * 1024), y: Int32(y * 1024))
                stroke = stroke.erasing(EraseArea(radius: 6 * 1024, places: [bite], kind: .precise), replacingLast: false)
            default: break
            }
            return stroke
        }
    }

    /// The answer the paths give.
    private static func exact(_ outline: CGPath, reach: Double, in ink: Ink) -> Set<StrokeID> {
        let edge = reach > 0 ? outline.copy(strokingWithWidth: 2 * reach, lineCap: .round, lineJoin: .round, miterLimit: 1) : nil
        return Set(ink.strokes.filter { stroke in
            let drawn = stroke.outline
            return outline.intersects(drawn, using: .winding) || edge?.intersects(drawn, using: .winding) == true
        }.map(\.id))
    }

    @Test("A loop takes the strokes the outlines say it touches, plain, turned, stretched and carved")
    func matchesThePaths() {
        var dice = Dice(state: 7)
        var taken = 0, left = 0
        for round in 0..<12 {
            let ink = Ink(strokes: Self.scribbles(12, points: 9, using: &dice))
            let centre = CGPoint(x: Double.random(in: 150...240, using: &dice), y: Double.random(in: 150...240, using: &dice))
            let outline = Self.loop(around: centre, across: Double.random(in: 60...300, using: &dice), points: 60, using: &dice)
            for reach in [0.0, 8] {
                // Within a quarter of a point of the edge either may be right.
                let ours = LassoCoverage(outline: outline, reach: reach).strokes(in: ink)
                #expect(ours.isSubset(of: Self.exact(outline, reach: reach + 0.25, in: ink)), "round \(round), reach \(reach): took too much")
                let wider = LassoCoverage(outline: outline, reach: reach + 0.25).strokes(in: ink)
                #expect(Self.exact(outline, reach: reach, in: ink).isSubset(of: wider), "round \(round), reach \(reach): left something out")
                taken += ours.count
                left += ink.strokes.count - ours.count
            }
        }
        #expect(taken > 40 && left > 40, "the loops have to take some and leave some: \(taken), \(left)")
    }

    @Test("A loop takes a layer it crosses, one inside it, and one it is inside")
    func layers() {
        let layer = textLayer("Words", x: 100, y: 100, width: 100, height: 40)
        func takes(_ rect: CGRect, reach: Double = 0) -> Bool {
            LassoCoverage(outline: CGPath(rect: rect, transform: nil), reach: reach).layers(in: [layer]) == [layer.id]
        }
        #expect(takes(CGRect(x: 50, y: 50, width: 80, height: 80)), "crossed")
        #expect(takes(CGRect(x: 50, y: 50, width: 300, height: 300)), "inside")
        #expect(takes(CGRect(x: 140, y: 110, width: 10, height: 10)), "round the loop")
        #expect(!takes(CGRect(x: 10, y: 10, width: 60, height: 60)))
        #expect(!takes(CGRect(x: 204, y: 100, width: 20, height: 20)))
        #expect(takes(CGRect(x: 204, y: 100, width: 20, height: 20), reach: 6), "within reach")
    }

    @Test("The lift waits on nothing a person could notice, on a full page of writing")
    func isQuick() {
        var strokes: [InkStroke] = []
        for row in 0..<30 {
            for column in 0..<10 {
                strokes.append(InkStroke.drawn(testPen, through: (0...60).map { k in
                    let turn = Double(k) / 60 * 14 * .pi
                    return CGPoint(x: 20 + Double(column) * 58 + Double(k) / 60 * 50 + 4 * cos(turn), y: 30 + Double(row) * 24 + 7 * sin(turn))
                }))
            }
        }
        let ink = Ink(strokes: strokes)
        // The page has been drawn by the time anything on it is lassoed.
        for stroke in ink.strokes { _ = stroke.bounds }
        var dice = Dice(state: 3)
        let outline = Self.loop(around: CGPoint(x: 300, y: 380), across: 480, points: 500, using: &dice)
        let began = CACurrentMediaTime()
        let taken = LassoCoverage(outline: outline, reach: 4).strokes(in: ink)
        let took = CACurrentMediaTime() - began
        #expect(taken.count > 80 && taken.count < 300)
        // Generous: a debug build on a loaded simulator, where it takes
        // 0.07 s. The paths took 0.34 s for 20 of these strokes.
        #expect(took < 0.25, "\(took) s for \(taken.count) of \(ink.strokes.count) strokes")
    }
}
