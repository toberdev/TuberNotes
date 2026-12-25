import CoreGraphics
import TNModel
import UIKit

/// The light that travels round a lasso while its question is worked on: the
/// one round the Ask pane's composer (`AskBeam`), along the loop as it was
/// drawn. It is a run of short strokes of the loop's own line, one ink after
/// another, so it is as long and as fast on any part of a loop of any shape.
/// Core Animation moves them by itself: nothing of the app's runs for a
/// frame of it.
final class LassoLight: CALayer {
    /// The falloff and the line itself, widest first, as strokes of their
    /// own from the back of the light to its front.
    private var runs: [[CAShapeLayer]] = []
    private static let looks: [(width: CGFloat, opacity: Double)] = [(7, 0.10), (4.5, 0.16), (2, 1)]
    private static let steps = 20
    /// How long once round takes, and how much of the way round is lit.
    private static let lap: TimeInterval = 3
    static let length = 0.42

    init(theme: Theme) {
        super.init()
        runs = Self.looks.map { _ in (0..<Self.steps).map { _ in stroke() } }
        actions = Self.still
        apply(theme)
    }

    /// Core Animation's own copy, for what is on the screen.
    override init(layer: Any) { super.init(layer: layer) }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("LassoLight is created in code only") }

    private static var still: [String: any CAAction] {
        ["path": NSNull(), "bounds": NSNull(), "position": NSNull(), "lineWidth": NSNull(), "strokeColor": NSNull()]
    }

    private func stroke() -> CAShapeLayer {
        let stroke = CAShapeLayer()
        stroke.fillColor = nil
        stroke.lineJoin = .round
        stroke.actions = Self.still
        addSublayer(stroke)
        return stroke
    }

    func apply(_ theme: Theme) {
        for (strokes, look) in zip(runs, Self.looks) {
            for (index, stroke) in strokes.enumerated() {
                let along = (Double(index) + 0.5) / Double(strokes.count)
                stroke.strokeColor = Self.ink(along, of: theme.lights).withAlphaComponent(Self.glow(along) * look.opacity).cgColor
            }
        }
    }

    /// Gone at the back, bright near the front.
    private static func glow(_ along: Double) -> Double { min(1, along / 0.7) * min(1, (1 - along) / 0.12) }

    private static func ink(_ along: Double, of lights: [RGBA8]) -> UIColor {
        guard lights.count > 1 else { return lights[0].uiColor }
        let at = along * Double(lights.count - 1), index = min(Int(at), lights.count - 2)
        return Theme.mix(lights[index], toward: lights[index + 1], at - Double(index)).uiColor
    }

    /// The loop, in the layer's own points, at the page's zoom.
    func lay(along path: CGPath, zoom: CGFloat) {
        let twice = Self.twiceRound(path)
        for (strokes, look) in zip(runs, Self.looks) {
            for (index, stroke) in strokes.enumerated() {
                stroke.contentsScale = contentsScale
                stroke.path = twice
                stroke.lineWidth = look.width / zoom
                let part = Self.part(index, of: strokes.count)
                stroke.strokeStart = part.lowerBound
                stroke.strokeEnd = part.upperBound
                guard stroke.animation(forKey: "round") == nil else { continue }
                stroke.add(Self.round(from: part), forKey: "round")
            }
        }
    }

    /// Where stroke `index` starts out, as a part of the path twice round.
    static func part(_ index: Int, of count: Int) -> ClosedRange<CGFloat> {
        let step = CGFloat(length) / 2 / CGFloat(count)
        return CGFloat(index) * step...CGFloat(index + 1) * step
    }

    /// Once round is half of the path twice round, so a stroke never comes
    /// to an end of it.
    private static func round(from part: ClosedRange<CGFloat>) -> CAAnimation {
        let moves = [("strokeStart", part.lowerBound), ("strokeEnd", part.upperBound)].map { key, from in
            let move = CABasicAnimation(keyPath: key)
            move.fromValue = from
            move.toValue = from + 0.5
            return move
        }
        let group = CAAnimationGroup()
        group.animations = moves
        group.duration = lap
        group.repeatCount = .infinity
        // Kept through the app going away and coming back.
        group.isRemovedOnCompletion = false
        return group
    }

    /// `path`'s loop as one line that goes round it twice, clockwise.
    static func twiceRound(_ path: CGPath) -> CGPath {
        var corners: [CGPoint] = []
        path.flattened(threshold: 0.5).applyWithBlock { element in
            switch element.pointee.type {
            case .moveToPoint, .addLineToPoint:
                if corners.last != element.pointee.points[0] { corners.append(element.pointee.points[0]) }
            default: break
            }
        }
        if corners.count > 1, corners.first == corners.last { corners.removeLast() }
        guard let first = corners.first, corners.count > 2 else { return path }
        let turned = zip(corners, corners.dropFirst() + [first]).reduce(0) { $0 + $1.0.x * $1.1.y - $1.1.x * $1.0.y }
        // The page's y goes down, so clockwise is positive.
        if turned < 0 { corners.reverse() }
        let twice = CGMutablePath()
        twice.addLines(between: corners + corners + [corners[0]])
        return twice
    }
}
