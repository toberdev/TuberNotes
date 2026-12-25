import CoreGraphics
import Testing
import TNModel
@testable import TNCanvas

@Suite("The light round a lasso that is being asked about")
@MainActor
struct LassoLightTests {
    private func points(_ path: CGPath) -> [CGPoint] {
        var points: [CGPoint] = []
        path.applyWithBlock { points.append($0.pointee.points[0]) }
        return points
    }

    @Test("It goes clockwise round the loop, whichever way the loop was drawn")
    func clockwise() {
        let corners = [CGPoint(x: 0, y: 0), CGPoint(x: 90, y: 0), CGPoint(x: 90, y: 30), CGPoint(x: 0, y: 30)]
        for drawn in [corners, Array(corners.reversed())] {
            let path = CGMutablePath()
            path.addLines(between: drawn)
            path.closeSubpath()
            let round = points(LassoLight.twiceRound(path))
            #expect(round.count == 9)
            #expect(round[0] == round[4] && round[4] == round[8])
            let area = zip(round.prefix(4), round[1...4]).reduce(0) { $0 + $1.0.x * $1.1.y - $1.1.x * $1.0.y }
            #expect(area > 0)
        }
    }

    @Test("Its strokes run into each other, and never come to an end of the line")
    func strokes() {
        let parts = (0..<20).map { LassoLight.part($0, of: 20) }
        #expect(parts[0].lowerBound == 0)
        for (one, next) in zip(parts, parts.dropFirst()) { #expect(abs(one.upperBound - next.lowerBound) < 1e-9) }
        #expect(parts[19].upperBound + 0.5 < 1)
    }

    @Test("A lasso shows it while its question is worked on, and its own line again after")
    func frame() {
        let frame = LassoSelectionView(
            strokes: [], layers: [], around: CGRect(x: 0, y: 0, width: 200, height: 60), outline: nil, theme: .slate, fromCircle: false
        )
        #expect(!frame.isWorking && frame.accessibilityValue == nil)
        frame.isWorking = true
        #expect(frame.accessibilityValue == "Ask is working on it")
        frame.isWorking = false
        #expect(frame.accessibilityValue == nil)
    }
}
