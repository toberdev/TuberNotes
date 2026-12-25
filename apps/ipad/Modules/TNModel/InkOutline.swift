import CoreGraphics

extension InkStroke {
    /// The stroke as one path on the page: a counter-clockwise circle at
    /// every curve point and a counter-clockwise quad between neighbours,
    /// less a precise cut's capsules where one carves the line, which is
    /// the shape the canvas carves at each sample. A fill is its rings, less
    /// the capsules that cut it, wound so that it fills either way.
    package var outline: CGPath {
        let shape = drawn
        if let area = shape.area { return Self.path(of: area, less: shape.capsules, moved: transform.affine) }
        let whole = CGMutablePath()
        // Only the points a capsule reaches take part in the subtraction, so
        // a long stroke with one small cut costs that cut.
        let carved = CGMutablePath()
        for (index, piece) in shape.pieces.enumerated() {
            let cuts = shape.cuts?[index]
            var previous: InkKnot?
            for (k, knot) in piece.enumerated() {
                let path = (cuts?[k].count ?? 0) > 0 ? carved : whole
                if cuts?[k].covered != true { Self.addDisc(knot, in: path) }
                // The quad to here belongs with the point before, as the
                // canvas carves it with that point's capsules.
                if let previous {
                    let before = (cuts?[k - 1].count ?? 0) > 0 ? carved : whole
                    Self.addQuad(from: previous, to: knot, in: before)
                }
                previous = knot
            }
        }
        let path = CGMutablePath()
        path.addPath(whole)
        if !carved.isEmpty {
            let capsules = CGMutablePath()
            for capsule in shape.capsules { Self.addCapsule(capsule, in: capsules) }
            path.addPath(carved.subtracting(capsules, using: .winding))
        }
        var affine = transform.affine
        return path.copy(using: &affine) ?? path
    }

    /// The outline in parts of at most `partLength` curve points, which fill
    /// to the same ink. Core Graphics slows with the square of how often one
    /// path crosses itself: a highlighter scribbled back and forth, 4,000
    /// curve points in two square inches, took 95 seconds to fill whole.
    ///
    /// Each part begins on the point the last one ended on, so there is no
    /// seam, and where they meet they paint twice, so the fill must be
    /// opaque. A stroke with a precise cut is one part, as is a short one.
    package var outlineParts: [CGPath] {
        let shape = drawn
        guard shape.area == nil, shape.cuts == nil, shape.pieces.contains(where: { $0.count > Self.partLength }) else { return [outline] }
        var affine = transform.affine
        var parts: [CGPath] = []
        for piece in shape.pieces where !piece.isEmpty {
            for start in stride(from: 0, to: max(piece.count - 1, 1), by: Self.partLength) {
                let path = CGMutablePath()
                let knots = piece[start...min(start + Self.partLength, piece.count - 1)]
                for knot in knots { Self.addDisc(knot, in: path) }
                for (a, b) in zip(knots, knots.dropFirst()) { Self.addQuad(from: a, to: b, in: path) }
                parts.append(path.copy(using: &affine) ?? path)
            }
        }
        return parts
    }

    static let partLength = 64

    private static func path(of area: FilledArea, less capsules: [EraseCapsule], moved affine: CGAffineTransform) -> CGPath {
        let rings = CGMutablePath()
        for ring in area.rings {
            rings.addLines(between: ring.map { CGPoint(x: Double($0.x), y: Double($0.y)) })
            rings.closeSubpath()
        }
        // An odd number of rings round a place is inside; wound as this
        // leaves them, so is any number but none.
        var path = rings.normalized(using: .evenOdd)
        if !capsules.isEmpty {
            let cut = CGMutablePath()
            for capsule in capsules { Self.addCapsule(capsule, in: cut) }
            path = path.subtracting(cut, using: .winding)
        }
        var affine = affine
        return path.copy(using: &affine) ?? path
    }

    /// The outline for a file, in parts as `outlineParts` are, within
    /// `leanSlack` of it: a ribbon through the curve points it takes to
    /// draw the line that closely, and a disc only at an end and at a turn
    /// a ribbon cannot make. A disc at every curve point is 54 KB a stroke
    /// in a PDF. A stroke with a precise cut is its whole outline.
    package var leanOutlineParts: [CGPath] {
        let shape = drawn
        guard shape.area == nil, shape.cuts == nil else { return [outline] }
        var affine = transform.affine
        var parts: [CGPath] = []
        for piece in shape.pieces where !piece.isEmpty {
            let knots = Self.thinned(piece)
            for start in stride(from: 0, to: max(knots.count - 1, 1), by: Self.partLength) {
                let path = CGMutablePath()
                Self.addRibbon(knots[start...min(start + Self.partLength, knots.count - 1)], in: path)
                parts.append(path.copy(using: &affine) ?? path)
            }
        }
        return parts
    }

    /// The line of each part of the ink that is left, in the stroke's own
    /// coordinates, through the curve points it takes to draw it within
    /// `leanSlack`: what another app is given to go on with. A precise cut
    /// ends a line where it took all of its width, and where it took less the
    /// line is as wide as it was.
    package var leanLines: [[InkKnot]] {
        let shape = drawn
        guard let cuts = shape.cuts else { return shape.pieces.filter { !$0.isEmpty }.map(Self.thinned) }
        return zip(shape.pieces, cuts).flatMap { piece, cuts in
            zip(piece, cuts).split { $0.1.covered }.map { Self.thinned($0.map(\.0)) }
        }
    }

    /// Page points: a third of a pixel at 1,200 dots an inch.
    static let leanSlack = 0.02

    /// `piece` without the points that lie, in place and in width, within
    /// `leanSlack` of the straight line between those that are left.
    private static func thinned(_ piece: [InkKnot]) -> [InkKnot] {
        guard piece.count > 2 else { return piece }
        var kept = [piece[0]], from = 0
        while from < piece.count - 1 {
            var to = from + 1
            while to + 1 < piece.count, to - from < 32, isStraight(piece[from...(to + 1)]) { to += 1 }
            kept.append(piece[to])
            from = to
        }
        return kept
    }

    private static func isStraight(_ knots: ArraySlice<InkKnot>) -> Bool {
        guard let a = knots.first, let b = knots.last else { return true }
        let dx = Double(b.x - a.x), dy = Double(b.y - a.y), length = dx * dx + dy * dy
        guard length > 0 else { return false }
        return knots.dropFirst().dropLast().allSatisfy { knot in
            let x = Double(knot.x - a.x), y = Double(knot.y - a.y)
            let t = (x * dx + y * dy) / length
            guard t >= 0, t <= 1 else { return false }
            return hypot(x - t * dx, y - t * dy) < leanSlack && abs(Double(knot.r - a.r) - t * Double(b.r - a.r)) < leanSlack
        }
    }

    /// One polygon along each stretch of `knots` that turns gently enough,
    /// wound as the discs are, and a disc wherever one starts or ends.
    private static func addRibbon(_ knots: ArraySlice<InkKnot>, in path: CGMutablePath) {
        let points = Array(knots)
        addDisc(points[0], in: path)
        var right: [CGPoint] = [], left: [CGPoint] = []
        func side(_ knot: InkKnot, _ direction: (x: Double, y: Double), _ reach: Double) {
            let x = Double(knot.x), y = Double(knot.y)
            right.append(CGPoint(x: x + direction.y * reach, y: y - direction.x * reach))
            left.append(CGPoint(x: x - direction.y * reach, y: y + direction.x * reach))
        }
        func finish() {
            if right.count > 1 {
                path.addLines(between: right + left.reversed())
                path.closeSubpath()
            }
            right = []
            left = []
        }
        var before: (x: Double, y: Double, length: Double)?
        for (i, (a, b)) in zip(points, points.dropFirst()).enumerated() {
            let dx = Double(b.x - a.x), dy = Double(b.y - a.y), length = hypot(dx, dy)
            guard length > 1e-6 else {
                // Two widths at one place.
                if let last = before { side(a, (last.x, last.y), Double(a.r)) }
                finish()
                if i > 0 { addDisc(a, in: path) }
                before = nil
                continue
            }
            let way = (x: dx / length, y: dy / length, length: length)
            if let last = before {
                let r = Double(a.r), cosine = last.x * way.x + last.y * way.y
                // The corner's half angle: the ribbon's outside runs past
                // the disc's by r·θ²/8, and its inside must not fold over.
                let half = acos(max(-1, min(1, cosine))) / 2
                if r * half * half / 2 < leanSlack, half < 0.5, r * tan(half) < min(last.length, length) / 2 {
                    let middle = hypot(last.x + way.x, last.y + way.y)
                    side(a, ((last.x + way.x) / middle, (last.y + way.y) / middle), r / cos(half))
                } else {
                    side(a, (last.x, last.y), r)
                    finish()
                    addDisc(a, in: path)
                    side(a, (way.x, way.y), r)
                }
            } else {
                side(a, (way.x, way.y), Double(a.r))
            }
            before = way
        }
        if let last = points.last, points.count > 1 {
            if let way = before { side(last, (way.x, way.y), Double(last.r)) }
            finish()
            addDisc(last, in: path)
        }
    }

    private static func addDisc(_ knot: InkKnot, in path: CGMutablePath) {
        let centre = CGPoint(x: Double(knot.x), y: Double(knot.y))
        path.move(to: CGPoint(x: centre.x + Double(knot.r), y: centre.y))
        path.addArc(center: centre, radius: Double(knot.r), startAngle: 0, endAngle: 2 * .pi, clockwise: false)
        path.closeSubpath()
    }

    /// A capsule wound as the stroke is, so capsules that overlap add up
    /// and the union is what is subtracted.
    private static func addCapsule(_ capsule: EraseCapsule, in path: CGMutablePath) {
        let a = InkKnot(x: capsule.ax, y: capsule.ay, r: capsule.r)
        let b = InkKnot(x: capsule.bx, y: capsule.by, r: capsule.r)
        Self.addDisc(a, in: path)
        Self.addDisc(b, in: path)
        Self.addQuad(from: a, to: b, in: path)
    }

    private static func addQuad(from a: InkKnot, to b: InkKnot, in path: CGMutablePath) {
        let (dx, dy) = (Double(b.x - a.x), Double(b.y - a.y))
        let length = hypot(dx, dy)
        guard length > 1e-6 else { return }
        let (nx, ny) = (-dy / length, dx / length)
        var corners = [
            CGPoint(x: Double(a.x) + nx * Double(a.r), y: Double(a.y) + ny * Double(a.r)),
            CGPoint(x: Double(b.x) + nx * Double(b.r), y: Double(b.y) + ny * Double(b.r)),
            CGPoint(x: Double(b.x) - nx * Double(b.r), y: Double(b.y) - ny * Double(b.r)),
            CGPoint(x: Double(a.x) - nx * Double(a.r), y: Double(a.y) - ny * Double(a.r)),
        ]
        // The same winding as the circles: a positive signed area, which is
        // what a counter-clockwise arc encloses.
        let area = zip(corners, corners.dropFirst() + [corners[0]]).reduce(0) { $0 + $1.0.x * $1.1.y - $1.1.x * $1.0.y }
        if area < 0 { corners.reverse() }
        path.addLines(between: corners)
        path.closeSubpath()
    }
}
