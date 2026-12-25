import CoreGraphics
import Foundation
import TNCore

/// What a mask left of a fill, in the stroke's own coordinates: the rings of
/// its outline, each closed. A place is inside when it is inside an odd
/// number of them. The shape's capsules are what the erasers cut from it.
package struct FilledArea: Sendable, Equatable {
    package let rings: [[SIMD2<Float>]]
    /// Which ring is the one round all of it; the others are holes.
    package let outer: Int

    package init(rings: [[SIMD2<Float>]]) {
        TNPrecondition.require(!rings.isEmpty && rings.allSatisfy { $0.count >= 3 }, "an area of \(rings.map(\.count)) points a ring")
        self.rings = rings
        outer = rings.indices.max { Self.size(rings[$0]) < Self.size(rings[$1]) } ?? 0
    }

    /// Twice the area a ring closes.
    private static func size(_ ring: [SIMD2<Float>]) -> Double {
        var area = 0.0
        for (a, b) in zip(ring, ring.dropFirst() + ring.prefix(1)) { area += Double(a.x) * Double(b.y) - Double(b.x) * Double(a.y) }
        return abs(area)
    }
}

extension Pen {
    /// What a fill is kept with in a pen's place: its color. A fill has no
    /// line, so what a line is made of has one value (`Docs/Format.md`).
    package static func fill(_ color: RGBA8) -> Pen {
        Pen(kind: .fill, color: color, widthMicrometres: 1, tipSharpness: 0, pressureSensitivity: 0, tipFlatness: 0, stabilization: 0)
    }
}

extension InkStroke {
    /// An area painted one color: a stroke whose samples are the area's
    /// outline (`crates/tubercore/src/fill.rs`).
    package static func fill(_ color: RGBA8, outline: [StrokeSample], id: StrokeID = StrokeID(), created: Int64) -> InkStroke {
        InkStroke(id: id, pen: .fill(color), brushVersion: InkEngine.brushVersion, created: created, transform: .identity, samples: outline, mask: [])
    }

    package var isFill: Bool { pen.kind == .fill }

    /// Whether a fill's color is at `point` on the page; false for a line.
    package func hasColor(at point: CGPoint) -> Bool {
        let shape = drawn
        guard let area = shape.area, shape.bounds.contains(point) else { return false }
        let own = point.applying(transform.affine.inverted())
        var isInside = false
        for ring in area.rings {
            var a = ring[ring.count - 1]
            for b in ring {
                if (Double(a.y) > own.y) != (Double(b.y) > own.y),
                   own.x < Double(a.x) + (own.y - Double(a.y)) / Double(b.y - a.y) * Double(b.x - a.x) { isInside.toggle() }
                a = b
            }
        }
        return isInside && !shape.capsules.contains { capsule in
            EraserSweep(
                from: CGPoint(x: Double(capsule.ax), y: Double(capsule.ay)), to: CGPoint(x: Double(capsule.bx), y: Double(capsule.by)),
                radius: Double(capsule.r)
            ).distance(to: own) < Double(capsule.r)
        }
    }

    /// The ring round a fill on the page, closed; nil for a line and for a
    /// fill with nothing left.
    package var outerRing: [CGPoint]? {
        guard let area = drawn.area else { return nil }
        let affine = transform.affine
        return area.rings[area.outer].map { CGPoint(x: Double($0.x), y: Double($0.y)).applying(affine) }
    }

    /// The share of a fill's outline that `lines` run along: how much of
    /// what closes it they are.
    package func share(closedBy lines: [InkStroke]) -> Double {
        guard let ring = outerRing else { return 0 }
        let near = lines.filter { !$0.isFill && !$0.pen.kind.isHighlighter && $0.bounds.intersects(bounds) }
        guard !near.isEmpty else { return 0 }
        var whole = 0.0, closed = 0.0
        for (a, b) in zip(ring, ring.dropFirst() + ring.prefix(1)) {
            let length = hypot(b.x - a.x, b.y - a.y)
            whole += length
            let middle = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
            let sweep = EraserSweep(from: middle, to: middle, radius: Self.alongSlack)
            if near.contains(where: { $0.touches(sweep) }) { closed += length }
        }
        return whole > 0 ? closed / whole : 0
    }

    /// How far off a line's ink the outline it closes may be, in page points:
    /// the outline is under the line, but for one moved a hair since.
    private static let alongSlack = 0.5
}

extension Ink {
    /// The fills that go with `lines`, which an eraser or a scribble takes:
    /// those at least half of whose outline runs under them
    /// (`Docs/Contract.md`, *Each eraser does one thing to ink*).
    package func fills(goingWith lines: [InkStroke]) -> Set<StrokeID> {
        guard !lines.isEmpty else { return [] }
        return Set(strokes.lazy.filter { $0.isFill && $0.isVisible && $0.share(closedBy: lines) >= 0.5 }.map(\.id))
    }

    /// The ink with a new fill put where it lies in the page's order: on top,
    /// or just beneath the lowest layer raised at `times` that a line round
    /// it is beneath.
    package func adding(fill color: RGBA8, outline: [StrokeSample], part: Int, among times: [Int64], above top: Int64) -> (ink: Ink, fill: InkStroke) {
        let created = part < times.count ? times[part] - 1 : top
        let fill = InkStroke.fill(color, outline: outline, created: created)
        var next = strokes
        next.insert(fill, at: next.lastIndex { $0.created <= created }.map { $0 + 1 } ?? 0)
        return (Ink(strokes: next), fill)
    }
}

/// What a tap of paint bucket found (`find_fill` in `fill.rs`).
package enum FillAnswer: Sendable, Equatable {
    /// Nothing closes the place.
    case nothing
    /// An area, its outline as a fill's samples, and the lowest stretch of
    /// the page's order a line round it is in.
    case area([StrokeSample], part: Int)
    /// The color tapped is a fill there already, with no line since to part it.
    case fill(StrokeID)
}

extension Ink {
    /// The area a tap at `point` on the page fills, where it is seen at
    /// `zoom` screen points a page point and layers raised at `times` lie
    /// among the ink. Takes from a millisecond or two to a frame or more, so
    /// it is asked off the main thread. The lines `beside` it, on the page's
    /// other plies, close a place too, and none of the fills there is an answer.
    package func fillArea(at point: CGPoint, zoom: Double, among times: [Int64], beside: Ink = Ink()) -> FillAnswer {
        // Highlights are a wash over writing, and close nothing.
        let edges = strokes.filter { !$0.pen.kind.isHighlighter && $0.isVisible }
        let others = beside.strokes.filter { !$0.pen.kind.isHighlighter && !$0.isFill && $0.isVisible }
        return InkEngine.fillArea(
            at: point, zoom: zoom, among: edges.map { ($0, PageStack.part(of: $0.order, among: times)) } + others.map { ($0, times.count) }
        )
    }
}
