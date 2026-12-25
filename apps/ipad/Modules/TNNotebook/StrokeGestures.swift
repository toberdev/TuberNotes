import Foundation
import CoreGraphics
import TNModel
import TNCore

/// Pen gestures, for the whole app: shapes drawn with a pen that do
/// something instead of staying as ink. A scribble over ink erases it; a
/// loop around ink, held, selects it. Saved by the workspace under a key of
/// its own and told to every editor, which asks it for every stroke that
/// lands and tells its runtime the circle's part with the tool
/// (`Docs/Contract.md`, *Pen gestures act only on the ink under them*).
///
/// Not the Pencil's own double tap and squeeze, which are `PencilBindings`:
/// those are the hardware's, these are what the tip draws.
package struct PenGestures: Codable, Equatable, Sendable {
    /// The one switch over all of them.
    package var isOn: Bool
    package var scribbleToErase: Bool
    /// Whether a scribble takes highlights and the shapes draw and hold
    /// made, as well as writing.
    package var scribbleTakesShapesAndHighlights: Bool
    package var circleToSelect: Bool
    /// When a circle round ink selects it: held at the end while it is
    /// drawn, pressed and held on once it has landed, or either.
    package var circleHold: CircleHold

    package init(
        isOn: Bool, scribbleToErase: Bool, scribbleTakesShapesAndHighlights: Bool, circleToSelect: Bool,
        circleHold: CircleHold = .either
    ) {
        self.isOn = isOn
        self.scribbleToErase = scribbleToErase
        self.scribbleTakesShapesAndHighlights = scribbleTakesShapesAndHighlights
        self.circleToSelect = circleToSelect
        self.circleHold = circleHold
    }

    /// A record saved before the circle's hold was a choice reads as
    /// either, the built-in.
    package init(from decoder: any Decoder) throws {
        let record = try decoder.container(keyedBy: CodingKeys.self)
        isOn = try record.decode(Bool.self, forKey: .isOn)
        scribbleToErase = try record.decode(Bool.self, forKey: .scribbleToErase)
        scribbleTakesShapesAndHighlights = try record.decode(Bool.self, forKey: .scribbleTakesShapesAndHighlights)
        circleToSelect = try record.decode(Bool.self, forKey: .circleToSelect)
        circleHold = try record.decodeIfPresent(CircleHold.self, forKey: .circleHold) ?? .either
    }

    /// How a fresh install comes: on, writing only, a circle selecting by
    /// either hold.
    package static let builtIn = PenGestures(
        isOn: true, scribbleToErase: true, scribbleTakesShapesAndHighlights: false, circleToSelect: true
    )

    /// Nothing at all: what an eraser's or a lasso's report runs under.
    package static let off = PenGestures(
        isOn: false, scribbleToErase: false, scribbleTakesShapesAndHighlights: false, circleToSelect: false
    )

    /// Each gesture is on or off by itself. One turned on under the switch
    /// that was once over them both leaves the other as it was, which was off.
    package var erasesByScribble: Bool {
        get { isOn && scribbleToErase }
        set { self = with(scribble: newValue, circle: selectsByCircle) }
    }
    package var selectsByCircle: Bool {
        get { isOn && circleToSelect }
        set { self = with(scribble: erasesByScribble, circle: newValue) }
    }

    private func with(scribble: Bool, circle: Bool) -> PenGestures {
        PenGestures(
            isOn: true, scribbleToErase: scribble, scribbleTakesShapesAndHighlights: scribbleTakesShapesAndHighlights, circleToSelect: circle,
            circleHold: circleHold
        )
    }
    /// A circle round ink selects it when the Pencil rests at its end,
    /// before it lifts.
    package var selectsWhileDrawing: Bool { selectsByCircle && circleHold != .afterDrawing }
    /// A circle round ink that has landed selects it when the Pencil is
    /// pressed and held on it.
    package var selectsAfterDrawing: Bool { selectsByCircle && circleHold != .whileDrawing }
}

/// When circle to select takes what a circle goes round.
package enum CircleHold: String, Codable, CaseIterable, Sendable {
    case whileDrawing, afterDrawing, either
}

/// The walk of a committed path the readings need: its points on the page,
/// and the length along them. A reading's own thresholds stay with the
/// reading; this is only the sampling.
package enum Sampled {
    static let distance = StrokeWalk.spacing

    /// The line on the page, every `distance` along it: a stroke the lasso
    /// moved carries a transform that a fresh one does not, and only the
    /// ink the mask left is on the page, so the walk is of the engine's
    /// curve points, which are both.
    package static func points(of stroke: InkStroke) -> [CGPoint] {
        points(along: stroke.pagePoints)
    }

    /// The stroke as the hand drew it, on the page: its own samples through
    /// its transform, every `distance` along them. A gesture's shape is read
    /// from these and not from the drawn curve, whose fit rounds a cusp a
    /// little differently in each brush version; the stroke that just
    /// landed has no mask to honour.
    package static func path(of stroke: InkStroke) -> [CGPoint] {
        let affine = stroke.transform.affine
        return points(along: stroke.samples.map { $0.point.applying(affine) })
    }

    static func points(along curve: [CGPoint]) -> [CGPoint] { StrokeWalk.points(along: curve, every: distance) }
    static func length(along points: [CGPoint]) -> CGFloat { StrokeWalk.length(along: points) }
    static func bounds(of points: [CGPoint]) -> CGRect { StrokeWalk.bounds(of: points) }
}

/// What was measured about one stroke, whether or not it was a scribble
/// over ink. One place for the numbers, so the device tuning edits
/// constants and not logic, and the debug log prints all of them.
///
/// A scribble is read in two steps. Its shape: back and forth along its
/// long side, each pass running most of the way across, with sharp turns
/// at the ends and the path folded many times into its box, and nearer a
/// scribble than a rectangle, a line or an equals sign by the $Q
/// recogniser; it turns sharply, so it is not compared with the circles. Every figure is
/// there to keep writing out: `mmm` and `www` turn sharply and fold, but
/// run along their long side and never back; `zzz` comes back, a letter's
/// width of a word's; an `e`, an `o`, a `0` or an `8` comes back across
/// its whole width, but turns gently. Then the page: only a stroke at
/// least `minimumCovered` of which lies under the scribble's outline goes,
/// so a stroke the scribble only grazes stays. Taking a person's writing
/// is the worst thing a gesture can do, so every threshold leans to ink.
package struct ScribbleReading: Equatable, Sendable {
    /// Sharp turns along the path: a heading change of more than
    /// `turnAngle` between one sampled segment and the next.
    package static let minimumTurns = 3
    package static let turnAngle: CGFloat = 2 * .pi / 3
    /// Path length over bounding-box diagonal.
    package static let minimumFolding: CGFloat = 2.5
    /// Times the path turns back along its long side, each after running at
    /// least `reversalSpan` of the box that way: three is four passes.
    package static let minimumReversals = 3
    package static let reversalSpan: CGFloat = 0.6
    /// Points across the scribble's long side, at the least: a scratch-out
    /// is never smaller than a letter, and a letter in small handwriting
    /// turns as sharply as one.
    package static let shortestScribble: CGFloat = 10
    /// A scribble taller than it is wide needs more: handwriting is tall
    /// strokes up and down moving along, so a narrow `w` is a four-pass
    /// zigzag on its side and a small `lll` a six-pass one. Upright, a
    /// scribble needs five passes and this many points of height, which is
    /// taller than an `lll` in writing of a notebook's size.
    package static let uprightTurns = 4
    package static let shortestUpright: CGFloat = 28
    /// The share of a stroke's walked points that must lie under the
    /// scribble's outline for the scribble to take it.
    package static let minimumCovered: CGFloat = 0.5
    /// Points, on the page, on top of the scribble's half width.
    package static let hitSlack: CGFloat = 4

    /// A segment shorter than this says nothing about heading.
    private static let shortestSegment: CGFloat = 1

    package let turns: Int
    package let folding: CGFloat
    package let reversals: Int
    /// The nearest of the recogniser's classes; nil for a stroke with no
    /// length, or one the cheaper figures already refused.
    package let shape: StrokeShapeClass?
    /// Nil when the shape failed and the page was never looked at.
    package let hits: IndexSet?

    /// `hits` when it is non-empty; nil is ink. Indexes the drawing the
    /// reading was taken from and never includes the stroke itself.
    package var subject: IndexSet? {
        guard let hits, !hits.isEmpty else { return nil }
        return hits
    }

    /// Whether the stroke is shaped like a scribble, ink under it or not:
    /// the recogniser only runs once every cheaper figure has passed.
    package var isScribble: Bool { shape == .scribble }

    /// `index` is the stroke that just landed, always the last one, because
    /// the canvas appends. What is under one of `covers` is not under the
    /// scribble. Pure: no state, no clock, no tool.
    package static func measure(
        stroke index: Int,
        in strokes: [InkStroke],
        under covers: [InkCover] = [],
        takingShapesAndHighlights: Bool = false
    ) -> ScribbleReading {
        TNPrecondition.require(
            strokes.indices.contains(index),
            "a scribble reading was asked for stroke \(index) of a drawing with \(strokes.count) strokes"
        )
        let scribble = strokes[index]
        let samples = Sampled.path(of: scribble)
        let turns = sharpTurns(along: samples)
        let box = Sampled.bounds(of: samples)
        let diagonal = hypot(box.width, box.height)
        let folding = diagonal > 0 ? Sampled.length(along: samples) / diagonal : 0
        let reversals = Self.reversals(along: samples, in: box)
        // A highlight scrubbed back and forth is a highlight: only a pen
        // scribbles.
        let upright = box.height > box.width
        guard !scribble.pen.kind.isHighlighter, max(box.width, box.height) >= shortestScribble,
              turns >= minimumTurns, folding >= minimumFolding, reversals >= minimumReversals,
              !upright || (turns >= uprightTurns && box.height >= shortestUpright) else {
            return ScribbleReading(turns: turns, folding: folding, reversals: reversals, shape: nil, hits: nil)
        }
        let shape = StrokeShapeClass.classify(samples, among: [.scribble, .rectangle, .line, .equals])?.shape
        guard shape == .scribble else {
            return ScribbleReading(turns: turns, folding: folding, reversals: reversals, shape: shape, hits: nil)
        }
        let outline = Outline(hullOf: samples, reach: hitSlack + scribble.halfWidth)
        var hits = IndexSet()
        for (candidate, stroke) in strokes.enumerated() where candidate != index && !stroke.isFill {
            if !takingShapesAndHighlights, stroke.pen.kind.isHighlighter || stroke.isHeldShape { continue }
            guard stroke.bounds.intersects(outline.bounds) else { continue }
            let points = Sampled.points(of: stroke)
            guard !points.isEmpty else { continue }
            let over = covers.filter { $0.covers(stroke) }
            let covered = points.lazy.filter { point in outline.covers(point) && !over.contains { $0.contains(point) } }.count
            if CGFloat(covered) >= minimumCovered * CGFloat(points.count) { hits.insert(candidate) }
        }
        // A fill goes with the lines round it, and is never what was
        // scratched out.
        let fills = Ink(strokes: strokes).fills(goingWith: hits.map { strokes[$0] })
        if !fills.isEmpty { hits.formUnion(IndexSet(strokes.indices.filter { fills.contains(strokes[$0].id) })) }
        return ScribbleReading(turns: turns, folding: folding, reversals: reversals, shape: shape, hits: hits)
    }

    private static func sharpTurns(along points: [CGPoint]) -> Int {
        var turns = 0
        var previous: CGFloat?
        for (a, b) in zip(points, points.dropFirst()) {
            let delta = CGPoint(x: b.x - a.x, y: b.y - a.y)
            guard hypot(delta.x, delta.y) >= shortestSegment else { continue }
            let heading = atan2(delta.y, delta.x)
            if let previous, abs(shortestAngle(from: previous, to: heading)) > turnAngle { turns += 1 }
            previous = heading
        }
        return turns
    }

    private static func shortestAngle(from: CGFloat, to: CGFloat) -> CGFloat {
        var difference = to - from
        while difference > .pi { difference -= 2 * .pi }
        while difference < -.pi { difference += 2 * .pi }
        return difference
    }

    /// How many times the path turned back along the box's long side after
    /// running at least `reversalSpan` of it one way.
    private static func reversals(along points: [CGPoint], in box: CGRect) -> Int {
        let horizontal = box.width >= box.height
        let extent = horizontal ? box.width : box.height
        guard extent > 0, let first = points.first else { return 0 }
        let span = reversalSpan * extent
        var low = horizontal ? first.x : first.y
        var high = low
        // +1 running up the axis, -1 down, 0 not yet run far enough.
        var direction = 0
        var count = 0
        for point in points.dropFirst() {
            let at = horizontal ? point.x : point.y
            switch direction {
            case 0:
                high = max(high, at)
                low = min(low, at)
                if high - low >= span { direction = at == high ? 1 : -1; low = at; high = at }
            case 1:
                high = max(high, at)
                if high - at >= span { count += 1; direction = -1; low = at }
            default:
                low = min(low, at)
                if at - low >= span { count += 1; direction = 1; high = at }
            }
        }
        return count
    }
}

/// The convex hull of a scribble's points, `reach` wider all round: the
/// part of the page the scribble covers.
private struct Outline {
    let hull: [CGPoint]
    let reach: CGFloat
    let bounds: CGRect

    init(hullOf points: [CGPoint], reach: CGFloat) {
        hull = Self.hull(points)
        self.reach = reach
        bounds = Sampled.bounds(of: hull).insetBy(dx: -reach, dy: -reach)
    }

    func covers(_ point: CGPoint) -> Bool {
        guard bounds.contains(point) else { return false }
        if hull.count >= 3, contains(point) { return true }
        let squared = reach * reach
        for (a, b) in zip(hull, hull.dropFirst() + hull.prefix(1)) where Self.squaredDistance(point, a, b) <= squared {
            return true
        }
        return false
    }

    /// Counter-clockwise hull: inside is to the left of every edge.
    private func contains(_ point: CGPoint) -> Bool {
        for (a, b) in zip(hull, hull.dropFirst() + hull.prefix(1)) where Self.cross(a, b, point) < 0 { return false }
        return true
    }

    private static func cross(_ o: CGPoint, _ a: CGPoint, _ b: CGPoint) -> CGFloat {
        (a.x - o.x) * (b.y - o.y) - (a.y - o.y) * (b.x - o.x)
    }

    private static func squaredDistance(_ p: CGPoint, _ a: CGPoint, _ b: CGPoint) -> CGFloat {
        let ab = CGPoint(x: b.x - a.x, y: b.y - a.y)
        let length = ab.x * ab.x + ab.y * ab.y
        let t = length > 0 ? max(0, min(1, ((p.x - a.x) * ab.x + (p.y - a.y) * ab.y) / length)) : 0
        let dx = a.x + t * ab.x - p.x
        let dy = a.y + t * ab.y - p.y
        return dx * dx + dy * dy
    }

    /// Andrew's monotone chain.
    private static func hull(_ points: [CGPoint]) -> [CGPoint] {
        let sorted = points.sorted { $0.x != $1.x ? $0.x < $1.x : $0.y < $1.y }
        guard sorted.count >= 3 else { return sorted }
        var lower: [CGPoint] = []
        for p in sorted {
            while lower.count >= 2, cross(lower[lower.count - 2], lower[lower.count - 1], p) <= 0 { lower.removeLast() }
            lower.append(p)
        }
        var upper: [CGPoint] = []
        for p in sorted.reversed() {
            while upper.count >= 2, cross(upper[upper.count - 2], upper[upper.count - 1], p) <= 0 { upper.removeLast() }
            upper.append(p)
        }
        return Array(lower.dropLast() + upper.dropLast())
    }
}
