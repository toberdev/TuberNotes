import CoreGraphics
import TNModel

/// Where a shape a hold made meets the open shapes already on the page.
/// Its start goes once, as it is read, onto the nearest end of one within
/// `reach`, and its end onto one as the Pencil passes near it, so lines
/// drawn one after another share their corners exactly. At the lift the
/// shape and the same pen's shapes it met become one stroke, so the pen
/// draws each meeting as one corner and not two ends, tapered or capped;
/// one whose end met its own start closes (the maintainer's hexagon of
/// 20 December 2026: "you have to be precisely on the terminal of the last
/// line or else it wont snap", and the corners did not look fused).
struct ShapeJoin {
    /// One end of an open shape on the page.
    struct End: Equatable {
        let stroke: StrokeID
        let point: CGPoint
        /// The stroke's first sample, not its last.
        let isFirst: Bool
    }

    /// How near a shape's end must come to another's to meet it, in
    /// screen points: generous, as a Pencil that lands 15 points off a
    /// corner was aiming at it.
    static let reach: Double = 22

    /// The ends the shape may meet: of every open shape a hold made.
    let ends: [End]
    /// The end the shape's start met, and the one its end is on now.
    private(set) var start: End?
    private(set) var end: End?

    init(ink: Ink) {
        ends = ink.strokes.flatMap { stroke -> [End] in
            guard let (first, last) = Self.ends(of: stroke) else { return [] }
            return [End(stroke: stroke.id, point: first, isFirst: true), End(stroke: stroke.id, point: last, isFirst: false)]
        }
    }

    /// A stroke's points on the page.
    static func points(of stroke: InkStroke) -> [CGPoint] {
        let affine = stroke.transform.affine
        return stroke.samples.map { $0.point.applying(affine) }
    }

    /// Where an open shape a hold made begins and ends on the page; nil for
    /// a hand's stroke, an erased one, or a closed shape, whose last point
    /// runs back over its first side.
    static func ends(of stroke: InkStroke) -> (CGPoint, CGPoint)? {
        guard stroke.isHeldShape, stroke.mask.isEmpty else { return nil }
        let points = points(of: stroke)
        guard points.count >= 2, let first = points.first, let last = points.last else { return nil }
        let side = points.prefix(max(2, points.count / 3))
        let back = zip(side, side.dropFirst()).map { distance(last, toSegment: $0, $1) }.min() ?? .infinity
        return back <= 0.5 ? nil : (first, last)
    }

    private static func distance(_ p: CGPoint, toSegment a: CGPoint, _ b: CGPoint) -> Double {
        let (dx, dy) = (b.x - a.x, b.y - a.y)
        let squared = max(dx * dx + dy * dy, 1e-12)
        let t = min(max(((p.x - a.x) * dx + (p.y - a.y) * dy) / squared, 0), 1)
        return hypot(p.x - (a.x + t * dx), p.y - (a.y + t * dy))
    }

    private func nearest(to point: CGPoint, within reach: Double, besides: End?) -> End? {
        ends.filter { $0 != besides && hypot($0.point.x - point.x, $0.point.y - point.y) <= reach }
            .min { hypot($0.point.x - point.x, $0.point.y - point.y) < hypot($1.point.x - point.x, $1.point.y - point.y) }
    }

    /// The shape was just read: its start goes onto the nearest end within
    /// `reach` page points, once, and its end too if one is that near.
    mutating func meet(_ shape: HeldShape, within reach: Double) {
        guard let (from, _) = shape.ends else { return }
        start = nearest(to: from, within: reach, besides: nil)
        if let start { shape.meet(start: true, at: start.point) }
        follow(shape, within: reach)
    }

    /// The shape's end moved with the Pencil: onto the nearest end within
    /// `reach`, other than the one its start met, or off it.
    mutating func follow(_ shape: HeldShape, within reach: Double) {
        guard let (_, to) = shape.ends else { return }
        end = nearest(to: to, within: reach, besides: start)
        if let end { shape.meet(start: false, at: end.point) }
    }

    /// The shape joined with the strokes of `pen` it met in `ink`, at the
    /// lift: the one its start met runs into it, the one its end met runs
    /// on from it, and one met at both ends closes it. The strokes it took
    /// in, which the page no longer keeps on their own.
    func join(_ shape: HeldShape, pen: Pen, in ink: Ink) -> Set<StrokeID> {
        func stroke(_ end: End?) -> InkStroke? {
            guard let end else { return nil }
            return ink.strokes.first { $0.id == end.stroke && $0.pen == pen }
        }
        let before = stroke(start), after = stroke(end)
        let closes = before != nil && start?.stroke == end?.stroke
        // Before ends where the shape starts; after starts where it ends.
        let leading = before.map { start?.isFirst == true ? Self.points(of: $0).reversed() : Self.points(of: $0) } ?? []
        let trailing = closes ? [] : after.map { end?.isFirst == true ? Self.points(of: $0) : Self.points(of: $0).reversed() } ?? []
        guard !leading.isEmpty || !trailing.isEmpty else { return [] }
        shape.join(before: leading, after: trailing, closes: closes)
        return Set([before?.id, closes ? nil : after?.id].compactMap { $0 })
    }
}
