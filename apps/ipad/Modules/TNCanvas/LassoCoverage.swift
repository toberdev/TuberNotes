import CoreGraphics
import TNModel

/// What a lasso takes: everything any part of which is inside the boundary
/// the selection displays, or within `reach` page points of it.
///
/// A fill is the one thing a loop can lie wholly on without taking: drawn
/// round a word on a filled box, it is about the word. It takes the fill when
/// it crosses the fill's edge or goes round it, or when there is nothing
/// else (`fill(beneath:)`).
///
/// Worked out from the ink's own curve points, a disc at each and a band
/// between neighbours, against the loop's lines. The stroke's outline as a
/// path is the same shape, and Core Graphics can intersect two paths, but
/// that outline is hundreds of discs over each other and the time it takes
/// goes up with every crossing: a lasso round a page of handwriting held the
/// main thread as the Pencil lifted (the maintainer, 2026-12-22: "there's a
/// delay when I release freeform lasso").
struct LassoCoverage {
    let outline: CGPath
    private let reach: Double
    private let loop: LassoLoop
    private let bounds: CGRect

    init(outline: CGPath, reach: CGFloat) {
        self.outline = outline
        self.reach = Double(max(reach, 0))
        loop = LassoLoop(outline)
        bounds = outline.boundingBoxOfPath.insetBy(dx: -reach, dy: -reach)
    }

    func strokes(in ink: Ink) -> Set<StrokeID> {
        Set(ink.strokes.lazy.filter { bounds.intersects($0.bounds) && takes($0) }.map(\.id))
    }

    /// The topmost fill all of the region is on: what a loop on bare color
    /// takes.
    func fill(beneath ink: Ink) -> Set<StrokeID> {
        guard let point = loop.anyPoint else { return [] }
        return Set([ink.strokes.last { $0.isFill && $0.hasColor(at: point) }?.id].compactMap(\.self))
    }

    /// The topmost shape the region is inside of, which a loop that took
    /// nothing else is about.
    func shape(beneath layers: [Layer]) -> Layer? {
        guard let point = loop.anyPoint else { return nil }
        return layers.last { !$0.locked && $0.shape != nil && $0.isTouched(at: point) }
    }

    func layers(in layers: [Layer]) -> [LayerID] {
        layers.filter { !$0.locked && takes($0) }.map(\.id)
    }

    /// Whether all of the region is on `layer`, clear of its edge.
    func isOn(_ layer: Layer) -> Bool {
        let corners = Self.corners(of: layer)
        guard let point = loop.anyPoint, LassoLoop.isInside(point, convex: corners) else { return false }
        return !corners.indices.contains { loop.isNear(from: corners[$0], radius: 0, to: corners[($0 + 1) % corners.count], radius: 0, reach: 0) }
    }

    private static func corners(of layer: Layer) -> [CGPoint] {
        let affine = layer.placement.affine
        return [(0, 0), (1, 0), (1, 1), (0, 1)].map { CGPoint(x: $0.0, y: $0.1).applying(affine) }
    }

    /// Whether all of `layer` is in the region.
    func holds(_ layer: Layer) -> Bool {
        Self.corners(of: layer).allSatisfy(loop.contains)
    }

    /// Whether the region is on any of `layer`, locked or not. A shape is
    /// taken as a fill is, by its edge or from all round it, and an arrow by
    /// its line: the box round either is partly the page. A page on a board is
    /// what is written on, so only a loop round all of it is about it.
    func takes(_ layer: Layer) -> Bool {
        if layer.leaf != nil { return holds(layer) }
        if let outline = layer.shapeOutline { return takes(line: Self.points(of: outline), isClosed: true) }
        if let arrow = layer.arrow { return takes(line: arrow.course.points, isClosed: false) }
        return takes(Self.corners(of: layer))
    }

    private func takes(line points: [CGPoint], isClosed: Bool) -> Bool {
        guard let first = points.first, let last = points.last else { return false }
        if isClosed, loop.isNear(from: last, radius: 0, to: first, radius: 0, reach: reach) { return true }
        return loop.contains(first) || zip(points, points.dropFirst()).contains { loop.isNear(from: $0, radius: 0, to: $1, radius: 0, reach: reach) }
    }

    /// Along `path`, which is one closed line.
    private static func points(of path: CGPath) -> [CGPoint] {
        var points: [CGPoint] = []
        path.flattened(threshold: 0.2).applyWithBlock { element in
            if [.moveToPoint, .addLineToPoint].contains(element.pointee.type) { points.append(element.pointee.points[0]) }
        }
        return points
    }

    /// The part of the page `layer` is placed on, turned as it is.
    static func path(of layer: Layer) -> CGPath {
        var transform = layer.placement.affine
        return CGPath(rect: CGRect(x: 0, y: 0, width: 1, height: 1), transform: &transform)
    }

    /// Four corners in order round: a side comes near the loop, or one of
    /// the two is wholly in the other.
    private func takes(_ corners: [CGPoint]) -> Bool {
        for (index, corner) in corners.enumerated() {
            if loop.isNear(from: corner, radius: 0, to: corners[(index + 1) % corners.count], radius: 0, reach: reach) { return true }
        }
        if loop.contains(corners[0]) { return true }
        guard let point = loop.anyPoint else { return false }
        return LassoLoop.isInside(point, convex: corners)
    }

    /// Whether the region goes round a fill, or over its outer edge: a hole in
    /// it is the edge of something else.
    private func takes(fill stroke: InkStroke) -> Bool {
        guard let ring = stroke.outerRing else { return false }
        var before = ring[ring.count - 1]
        for point in ring {
            if loop.isNear(from: before, radius: 0, to: point, radius: 0, reach: reach) {
                // An eraser may have been at this edge.
                return stroke.drawn.capsules.isEmpty || touches(stroke.outline)
            }
            before = point
        }
        return loop.contains(ring[0])
    }

    private func takes(_ stroke: InkStroke) -> Bool {
        if stroke.isFill { return takes(fill: stroke) }
        let shape = stroke.drawn
        let affine = stroke.transform.affine
        // How much the transform grows a disc. One that is stretched more one
        // way than the other makes an ellipse: the disc round it finds what
        // may be touched, and the path settles it.
        let (least, most) = Self.growth(of: affine)
        let isEven = most - least <= 1e-3 * most
        var isInDoubt = false
        for (index, piece) in shape.pieces.enumerated() {
            let cuts = shape.cuts?[index]
            // Whether a precise eraser has been at the ink of the point `k`.
            func isCarved(_ k: Int) -> Bool { (cuts?[k].count ?? 0) > 0 }
            var before: (point: CGPoint, radius: Double)?
            for (k, knot) in piece.enumerated() {
                let here = (point: CGPoint(x: Double(knot.x), y: Double(knot.y)).applying(affine), radius: Double(knot.r) * most)
                let from = before ?? here
                // The band to here goes with the point before, as it is drawn.
                if loop.isNear(from: from.point, radius: from.radius, to: here.point, radius: here.radius, reach: reach) {
                    if isEven, !isCarved(k), k == 0 || !isCarved(k - 1) { return true }
                    isInDoubt = true
                }
                before = here
            }
            // Never near the loop, a piece is all in it or all out of it.
            if !isInDoubt, let first = before?.point, loop.contains(first) { return true }
        }
        return isInDoubt && touches(stroke.outline)
    }

    /// The exact answer from the paths, for the ink an eraser has carved
    /// where the loop runs over it, and for ink stretched out of round.
    private func touches(_ path: CGPath) -> Bool {
        if outline.intersects(path, using: .winding) { return true }
        guard reach > 0 else { return false }
        return outline.copy(strokingWithWidth: 2 * reach, lineCap: .round, lineJoin: .round, miterLimit: 1)
            .intersects(path, using: .winding)
    }

    /// The least and the most `affine` stretches a length.
    private static func growth(of affine: CGAffineTransform) -> (least: Double, most: Double) {
        let sum = (affine.a * affine.a + affine.b * affine.b + affine.c * affine.c + affine.d * affine.d) / 2
        let area = affine.a * affine.d - affine.b * affine.c
        let spread = max(sum * sum - area * area, 0).squareRoot()
        return (max(sum - spread, 0).squareRoot(), (sum + spread).squareRoot())
    }
}

/// The lasso's loop as straight lines, sorted into squares of the page, so
/// that asking what is near a stroke looks at the few lines beside it.
private struct LassoLoop {
    private struct Line {
        var from: CGPoint
        var to: CGPoint
    }

    private var lines: [Line] = []
    private var origin = CGPoint.zero
    private var side: Double = 1
    private var columns = 0
    private var rows = 0
    private var squares: [[Int32]] = []

    var anyPoint: CGPoint? { lines.first?.from }

    init(_ path: CGPath) {
        var start = CGPoint.zero, last = CGPoint.zero
        var lines: [Line] = []
        path.flattened(threshold: 0.05).applyWithBlock { element in
            switch element.pointee.type {
            case .moveToPoint:
                start = element.pointee.points[0]
                last = start
            case .addLineToPoint:
                let next = element.pointee.points[0]
                if next != last { lines.append(Line(from: last, to: next)) }
                last = next
            case .closeSubpath:
                if start != last { lines.append(Line(from: last, to: start)) }
                last = start
            default:
                break
            }
        }
        self.lines = lines
        guard !lines.isEmpty else { return }
        let bounds = path.boundingBoxOfPath
        origin = bounds.origin
        // Small enough that a square holds a few lines, and never more than
        // 64 of them across.
        side = max(8, Double(max(bounds.width, bounds.height)) / 64)
        columns = Int(Double(bounds.width) / side) + 1
        rows = Int(Double(bounds.height) / side) + 1
        squares = Array(repeating: [], count: columns * rows)
        for (index, line) in lines.enumerated() {
            each(squareRound: line.from, line.to, by: 0) { squares[$0].append(Int32(index)) }
        }
    }

    /// The squares the box round `a` and `b`, grown by `margin`, covers.
    private func each(squareRound a: CGPoint, _ b: CGPoint, by margin: Double, _ body: (Int) -> Void) {
        guard let (across, down) = squares(round: a, b, by: margin) else { return }
        for row in down { for column in across { body(row * columns + column) } }
    }

    private func squares(round a: CGPoint, _ b: CGPoint, by margin: Double) -> (ClosedRange<Int>, ClosedRange<Int>)? {
        func range(_ low: Double, _ high: Double, _ count: Int) -> ClosedRange<Int>? {
            let first = (low / side).rounded(.down), last = (high / side).rounded(.down)
            guard last >= 0, first < Double(count) else { return nil }
            return Int(max(first, 0))...Int(min(last, Double(count - 1)))
        }
        guard let across = range(min(a.x, b.x) - margin - origin.x, max(a.x, b.x) + margin - origin.x, columns),
              let down = range(min(a.y, b.y) - margin - origin.y, max(a.y, b.y) + margin - origin.y, rows)
        else { return nil }
        return (across, down)
    }

    /// Whether the loop comes within `reach` of a band of ink: a disc at each
    /// end and what is between them.
    func isNear(from a: CGPoint, radius ra: Double, to b: CGPoint, radius rb: Double, reach: Double) -> Bool {
        guard !lines.isEmpty, let (across, down) = squares(round: a, b, by: max(ra, rb) + reach) else { return false }
        for row in down {
            for column in across {
                for index in squares[row * columns + column] {
                    let line = lines[Int(index)]
                    if Self.cross(a, b, line.from, line.to)
                        || Self.isWithin(ra + reach, ra + reach, of: a, line.from, line.to)
                        || Self.isWithin(rb + reach, rb + reach, of: b, line.from, line.to)
                        || Self.isWithin(ra + reach, rb + reach, of: line.from, a, b)
                        || Self.isWithin(ra + reach, rb + reach, of: line.to, a, b)
                    { return true }
                }
            }
        }
        return false
    }

    /// Whether the loop goes round `point`, however often.
    func contains(_ point: CGPoint) -> Bool {
        var turns = 0
        for line in lines {
            let side = (line.to.x - line.from.x) * (point.y - line.from.y) - (point.x - line.from.x) * (line.to.y - line.from.y)
            if line.from.y <= point.y {
                if line.to.y > point.y, side > 0 { turns += 1 }
            } else if line.to.y <= point.y, side < 0 {
                turns -= 1
            }
        }
        return turns != 0
    }

    static func isInside(_ point: CGPoint, convex corners: [CGPoint]) -> Bool {
        var isLeft = false, isRight = false
        for (index, a) in corners.enumerated() {
            let b = corners[(index + 1) % corners.count]
            let side = (b.x - a.x) * (point.y - a.y) - (point.x - a.x) * (b.y - a.y)
            if side > 0 { isLeft = true }
            if side < 0 { isRight = true }
        }
        return !(isLeft && isRight)
    }

    /// Whether `point` is as near the line from `a` to `b` as `near` at the
    /// one end and `far` at the other.
    private static func isWithin(_ near: Double, _ far: Double, of point: CGPoint, _ a: CGPoint, _ b: CGPoint) -> Bool {
        let dx = Double(b.x - a.x), dy = Double(b.y - a.y)
        let px = Double(point.x - a.x), py = Double(point.y - a.y)
        let span = dx * dx + dy * dy
        let along = span > 0 ? max(0, min(1, (px * dx + py * dy) / span)) : 0
        let x = px - along * dx, y = py - along * dy
        let allowed = near + along * (far - near)
        return x * x + y * y <= allowed * allowed
    }

    private static func cross(_ a: CGPoint, _ b: CGPoint, _ c: CGPoint, _ d: CGPoint) -> Bool {
        func side(_ p: CGPoint, _ q: CGPoint, _ r: CGPoint) -> CGFloat { (q.x - p.x) * (r.y - p.y) - (r.x - p.x) * (q.y - p.y) }
        return side(a, b, c) * side(a, b, d) < 0 && side(c, d, a) * side(c, d, b) < 0
    }
}
