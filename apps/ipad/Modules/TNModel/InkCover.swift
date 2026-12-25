import CoreGraphics
import Foundation

/// Something on a page put there over what is under it: a strip of tape
/// that is down, a sticky note or a table. Ink under one is out of an eraser's, a scribble's and the
/// lasso's reach (`Docs/Contract.md`, *Each eraser does one thing to ink*).
///
/// Every answer is about ink beneath the cover in the page's order. What was
/// written since lies on it, and so does what is written on a note.
package struct InkCover: Sendable, Equatable {
    package let layer: LayerID
    private let placement: PageSpaceTransform
    private let raised: Int64
    private let corners: [CGPoint]
    private let bounds: CGRect

    /// Nil for a layer that hides nothing, and for one beneath all the ink.
    /// `overAll`, it is on a ply above the ink's.
    init?(_ layer: Layer, overAll: Bool = false) {
        guard layer.hides, let raised = overAll ? .max : layer.raised else { return nil }
        self.layer = layer.id
        self.raised = raised
        let placement = layer.placement
        self.placement = placement
        corners = [(0.0, 0.0), (1.0, 0.0), (1.0, 1.0), (0.0, 1.0)].map {
            let corner = placement.apply(x: $0.0, y: $0.1)
            return CGPoint(x: corner.x, y: corner.y)
        }
        bounds = corners.reduce(CGRect.null) { $0.union(CGRect(origin: $1, size: .zero)) }
    }

    package func contains(_ point: CGPoint) -> Bool { placement.contains(PagePoint(x: point.x, y: point.y)) }

    /// Whether any of `stroke` may be under it.
    package func covers(_ stroke: InkStroke) -> Bool { stroke.order < raised && bounds.intersects(stroke.bounds) }

    /// Whether all of `stroke` is under it.
    package func hides(_ stroke: InkStroke) -> Bool {
        guard covers(stroke), bounds.contains(stroke.bounds) else { return false }
        let box = stroke.bounds
        return [
            CGPoint(x: box.minX, y: box.minY), CGPoint(x: box.maxX, y: box.minY), CGPoint(x: box.maxX, y: box.maxY), CGPoint(x: box.minX, y: box.maxY),
        ].allSatisfy(contains)
    }

    /// How far it is from the line from `a` to `b`: 0 where the line meets it.
    package func distance(from a: CGPoint, to b: CGPoint) -> Double {
        if contains(a) || contains(b) { return 0 }
        let line = EraserSweep(from: a, to: b, radius: 1)
        var nearest = Double.infinity
        for (n, corner) in corners.enumerated() {
            let next = corners[(n + 1) % corners.count]
            if Self.cross(a, b, corner, next) { return 0 }
            let side = EraserSweep(from: corner, to: next, radius: 1)
            nearest = min(nearest, line.distance(to: corner), side.distance(to: a), side.distance(to: b))
        }
        return nearest
    }

    private static func cross(_ a: CGPoint, _ b: CGPoint, _ c: CGPoint, _ d: CGPoint) -> Bool {
        func side(_ p: CGPoint, _ q: CGPoint, _ r: CGPoint) -> CGFloat { (q.x - p.x) * (r.y - p.y) - (r.x - p.x) * (q.y - p.y) }
        return side(a, b, c) * side(a, b, d) < 0 && side(c, d, a) * side(c, d, b) < 0
    }
}

extension [Layer] {
    /// What on the page hides the ink under it, bottom to top.
    package var covers: [InkCover] { covers(under: .none) }

    /// The same with the page's plies over these.
    package func covers(under beside: Beside) -> [InkCover] {
        compactMap { InkCover($0) } + beside.above.flatMap(\.content.layers).compactMap { InkCover($0, overAll: true) }
    }
}

extension [InkCover] {
    /// Whether any of them has all of `stroke` under it.
    package func hide(_ stroke: InkStroke) -> Bool { contains { $0.hides(stroke) } }

    /// How far a tool that reaches `reach` either side of the line from `a`
    /// to `b` may reach for `stroke`: up to the nearest thing it is under,
    /// and 0 on top of one.
    package func reach(_ reach: Double, from a: CGPoint, to b: CGPoint, for stroke: InkStroke) -> Double {
        reduce(reach) { $1.covers(stroke) ? Swift.min($0, $1.distance(from: a, to: b)) : $0 }
    }
}
