import CoreGraphics
import Foundation
import TNCore

/// An arrow (`Docs/Contract.md`, *An arrow stays on what it points at*): two
/// ends, each on a side of a shape or loose on the page, and the way between
/// them worked out from those. It is kept in the page's points, with no
/// transform.
package struct ArrowLayer: Sendable, Equatable {
    package let from: ArrowEnd
    package let to: ArrowEnd
    package let route: ArrowRoute
    /// Whether it has a head at both ends. There is always one at `to`.
    package let isTwoHeaded: Bool
    package let color: RGBA8
    package let line: LineLook
    /// How much larger it is drawn than its own points: its line, its heads
    /// and its words. Not one on a board that was zoomed, or once a selection
    /// it was in has been made larger.
    package let scale: Double
    /// The words on it, their rect about its middle, in its own points.
    package let text: TextLayer?

    package init(
        from: ArrowEnd, to: ArrowEnd, route: ArrowRoute = .straight, isTwoHeaded: Bool = false, color: RGBA8, line: LineLook = .solid,
        scale: Double = 1, text: TextLayer? = nil
    ) {
        self.from = from
        self.to = to
        self.route = route
        self.isTwoHeaded = isTwoHeaded
        self.color = color
        self.line = line
        self.scale = scale
        self.text = text
    }

    package func with(
        from: ArrowEnd? = nil, to: ArrowEnd? = nil, route: ArrowRoute? = nil, isTwoHeaded: Bool? = nil, color: RGBA8? = nil, line: LineLook? = nil,
        scale: Double? = nil, text: TextLayer?? = nil
    ) -> ArrowLayer {
        ArrowLayer(
            from: from ?? self.from, to: to ?? self.to, route: route ?? self.route, isTwoHeaded: isTwoHeaded ?? self.isTwoHeaded,
            color: color ?? self.color, line: line ?? self.line, scale: scale ?? self.scale, text: text ?? self.text
        )
    }

    package static let scales = 1e-3...1e3

    package var isValid: Bool {
        from.isValid && to.isValid && color.alpha == 0xFF && Self.scales.contains(scale)
            && text.map { $0.isValid && $0.mode == .free && !$0.runs.allSatisfy(\.string.isEmpty) } ?? true
    }

    package func end(_ end: ArrowEnd.Which) -> ArrowEnd { end == .from ? from : to }

    package func with(_ end: ArrowEnd, at which: ArrowEnd.Which) -> ArrowLayer { which == .from ? with(from: end) : with(to: end) }

    /// The shapes it is on.
    package var held: [LayerID] { [from.hold?.layer, to.hold?.layer].compactMap(\.self) }

    /// What the line is broken by for words not typed yet.
    package static let gapForWords = PageRect(x: -20, y: -9, width: 40, height: 18)

    /// How wide words on one may be before they wrap.
    package static let widest = 160.0

    /// The words, or none yet, set as they are typed.
    package func typing() -> TextLayer {
        let column = PageRect(x: -Self.widest / 2, y: 0, width: Self.widest, height: 1)
        return text?.with(rect: column) ?? TextLayer(rect: column, runs: [], alignment: .center)
    }

    /// The arrow with `text` about its middle, in a rect as wide as the words.
    package func holding(_ text: TextLayer?) -> ArrowLayer {
        guard let text else { return with(text: .some(nil)) }
        let size = TextTypesetting.size(of: text, width: Self.widest), width = max(Double(size.width) + 2, 4), height = max(Double(size.height), 1)
        return with(text: .some(text.with(rect: PageRect(x: -width / 2, y: -height / 2, width: width, height: height))))
    }

    /// The new one's words' style.
    package static func words(from style: TextStyle, in color: RGBA8) -> TextStyle {
        TextStyle(font: style.font, size: 15, bold: false, italic: false, underline: false, color: color)
    }
}

package enum ArrowRoute: String, Codable, Sendable, CaseIterable {
    case straight, curved, stepped

    package var name: String {
        switch self {
        case .straight: "Straight"
        case .curved: "Curved"
        case .stepped: "Stepped"
        }
    }
}

/// Where an arrow begins or ends.
package struct ArrowEnd: Sendable, Equatable {
    package enum Which: Sendable, CaseIterable {
        case from, to

        package var other: Which { self == .from ? .to : .from }
    }

    /// The side of a shape it is on.
    package struct Hold: Sendable, Equatable {
        package let layer: LayerID
        package let side: ShapeSide
        /// The way out of the shape there, in degrees clockwise from the right,
        /// so an arrow is drawn right with nothing else at hand.
        package let way: Double

        package init(layer: LayerID, side: ShapeSide, way: Double) {
            self.layer = layer
            self.side = side
            self.way = way
        }
    }

    package let at: PagePoint
    package let hold: Hold?

    package init(at: PagePoint, hold: Hold? = nil) {
        self.at = at
        self.hold = hold
    }

    /// On `side` of `shape`, where that is now. Nil for a layer that is none.
    package init?(on side: ShapeSide, of shape: Layer) {
        guard let port = shape.port(side) else { return nil }
        self.init(at: port.at, hold: Hold(layer: shape.id, side: side, way: port.way))
    }

    package var isValid: Bool {
        at.x.isFinite && at.y.isFinite && abs(at.x) <= PageSpaceTransform.maximumTranslation && abs(at.y) <= PageSpaceTransform.maximumTranslation
            && hold.map { $0.way.isFinite && abs($0.way) <= 180 } ?? true
    }

    /// Whether `other` is this end to within what adding up leaves over.
    fileprivate func isAlmost(_ other: ArrowEnd) -> Bool {
        guard abs(at.x - other.at.x) < 1e-6, abs(at.y - other.at.y) < 1e-6, let hold, let held = other.hold else { return false }
        return abs(remainder(hold.way - held.way, 360)) < 1e-6
    }

    /// Let go, where it is.
    package var loose: ArrowEnd { ArrowEnd(at: at) }
}

extension ArrowEnd: Codable {
    private enum Key: String, CodingKey { case at, layer, side, way }

    package init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: Key.self)
        let at = try values.decode([Double].self, forKey: .at)
        guard at.count == 2 else { throw DecodingError.dataCorruptedError(forKey: .at, in: values, debugDescription: "an arrow's end at \(at)") }
        var hold: Hold?
        if values.contains(.layer) || values.contains(.side) || values.contains(.way) {
            hold = Hold(
                layer: try values.decode(LayerID.self, forKey: .layer), side: try values.decode(ShapeSide.self, forKey: .side),
                way: try values.decode(Double.self, forKey: .way)
            )
        }
        self.init(at: PagePoint(x: at[0], y: at[1]), hold: hold)
    }

    package func encode(to encoder: any Encoder) throws {
        var values = encoder.container(keyedBy: Key.self)
        try values.encode([at.x, at.y], forKey: .at)
        guard let hold else { return }
        try values.encode(hold.layer, forKey: .layer)
        try values.encode(hold.side, forKey: .side)
        try values.encode(hold.way, forKey: .way)
    }
}

/// `route`, `heads`, `line`, `scale` and `text` are each absent when the
/// arrow is straight, has one head, is solid, is its own size and has nothing
/// written on it, so there is one way to write each.
extension ArrowLayer: Codable {
    private enum Key: String, CodingKey { case from, to, route, heads, color, line, scale, text }

    package init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: Key.self)
        let route = try values.decodeIfPresent(ArrowRoute.self, forKey: .route), scale = try values.decodeIfPresent(Double.self, forKey: .scale)
        let heads = try values.decodeIfPresent(Int.self, forKey: .heads)
        guard route != .straight, scale != 1, heads ?? 2 == 2 else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "an arrow spells out what is written as nothing"))
        }
        self.init(
            from: try values.decode(ArrowEnd.self, forKey: .from), to: try values.decode(ArrowEnd.self, forKey: .to), route: route ?? .straight,
            isTwoHeaded: heads == 2, color: try values.requiredColor(.color), line: try values.line(.line), scale: scale ?? 1,
            text: try values.decodeIfPresent(TextLayer.self, forKey: .text)
        )
    }

    package func encode(to encoder: any Encoder) throws {
        var values = encoder.container(keyedBy: Key.self)
        try values.encode(from, forKey: .from)
        try values.encode(to, forKey: .to)
        if route != .straight { try values.encode(route, forKey: .route) }
        if isTwoHeaded { try values.encode(2, forKey: .heads) }
        try values.encode(color.hex, forKey: .color)
        if line != .solid { try values.encode(line, forKey: .line) }
        if scale != 1 { try values.encode(scale, forKey: .scale) }
        try values.encodeIfPresent(text, forKey: .text)
    }
}

// MARK: - The way it goes

/// The way an arrow goes: its line, its heads and its middle, on the page.
package struct ArrowCourse {
    /// The line, short of the heads.
    package let line: CGPath
    /// The heads, to be filled.
    package let heads: CGPath
    /// All of the way as points close enough to be a line, for what touches
    /// it.
    package let points: [CGPoint]
    /// Halfway along.
    package let middle: CGPoint

    /// From a shape's edge to the arrow, a head's length and half its width,
    /// how far a stepped one goes before it turns, and the round of a turn,
    /// all in the arrow's own points.
    package static let gap = 3.0, head = (length: 11.0, half: 5.0), step = 18.0, turn = 8.0

    package init(_ arrow: ArrowLayer) {
        let scale = arrow.scale
        func start(_ end: ArrowEnd) -> CGPoint {
            let at = CGPoint(x: end.at.x, y: end.at.y)
            guard let out = end.out else { return at }
            return CGPoint(x: at.x + out.dx * Self.gap * scale, y: at.y + out.dy * Self.gap * scale)
        }
        let a = start(arrow.from), b = start(arrow.to)
        var way = Self.way(arrow, from: a, to: b, scale: scale)
        points = Self.flattened(way)
        middle = Self.halfway(points)

        let total = Self.length(points), head = min(Self.head.length * scale, total / (arrow.isTwoHeaded ? 2 : 1))
        let heads = CGMutablePath()
        func addHead(at tip: CGPoint, _ along: [CGPoint]) {
            guard head > 0, let back = Self.point(head, along: along) else { return }
            let length = hypot(tip.x - back.x, tip.y - back.y)
            guard length > 0 else { return }
            let way = CGVector(dx: (tip.x - back.x) / length, dy: (tip.y - back.y) / length), half = Self.head.half * scale * head / (Self.head.length * scale)
            heads.move(to: tip)
            heads.addLine(to: CGPoint(x: back.x - way.dy * half, y: back.y + way.dx * half))
            heads.addLine(to: CGPoint(x: back.x + way.dy * half, y: back.y - way.dx * half))
            heads.closeSubpath()
        }
        addHead(at: b, points.reversed())
        if arrow.isTwoHeaded { addHead(at: a, points) }
        self.heads = heads

        // The line stops inside its head, whose point its round end would
        // blunt.
        let short = head * 0.7
        way = Self.trimmed(way, end: short)
        if arrow.isTwoHeaded { way = Self.trimmed(way, start: short) }
        line = Self.path(way, turn: Self.turn * scale)
    }

    private enum Way {
        case lines([CGPoint])
        case curve(CGPoint, CGPoint, CGPoint, CGPoint)
    }

    private static func way(_ arrow: ArrowLayer, from a: CGPoint, to b: CGPoint, scale: Double) -> Way {
        let far = hypot(b.x - a.x, b.y - a.y)
        // A loose end faces the other one, the way that is farther.
        func facing(_ here: CGPoint, _ there: CGPoint) -> CGVector {
            let x = there.x - here.x, y = there.y - here.y
            return abs(x) >= abs(y) ? CGVector(dx: x < 0 ? -1 : 1, dy: 0) : CGVector(dx: 0, dy: y < 0 ? -1 : 1)
        }
        switch arrow.route {
        case .straight:
            return .lines([a, b])
        case .curved:
            let out = arrow.from.out ?? facing(a, b), into = arrow.to.out ?? facing(b, a)
            let reach = min(max(far * 0.45, 28 * scale), 240 * scale)
            return .curve(
                a, CGPoint(x: a.x + out.dx * reach, y: a.y + out.dy * reach), CGPoint(x: b.x + into.dx * reach, y: b.y + into.dy * reach), b
            )
        case .stepped:
            let out = square(arrow.from.out ?? facing(a, b)), into = square(arrow.to.out ?? facing(b, a))
            return .lines(steps(from: a, out, to: b, into, step: min(step * scale, max(far / 3, 4 * scale))))
        }
    }

    /// The nearest of the four ways along the page's own sides.
    private static func square(_ way: CGVector) -> CGVector {
        abs(way.dx) >= abs(way.dy) ? CGVector(dx: way.dx < 0 ? -1 : 1, dy: 0) : CGVector(dx: 0, dy: way.dy < 0 ? -1 : 1)
    }

    /// Along the page's sides from `a`, out of its shape first, and into `b`
    /// the way it faces: the way with the fewest turns, then the shortest,
    /// that never doubles back on itself.
    private static func steps(from a: CGPoint, _ out: CGVector, to b: CGPoint, _ into: CGVector, step: Double) -> [CGPoint] {
        let first = CGPoint(x: a.x + out.dx * step, y: a.y + out.dy * step), last = CGPoint(x: b.x + into.dx * step, y: b.y + into.dy * step)
        let x = (first.x + last.x) / 2, y = (first.y + last.y) / 2
        // Round the outside, for two that face away from each other.
        let left = min(first.x, last.x), right = max(first.x, last.x), top = min(first.y, last.y), foot = max(first.y, last.y)
        let between: [[CGPoint]] = [
            [], [CGPoint(x: last.x, y: first.y)], [CGPoint(x: first.x, y: last.y)],
            [CGPoint(x: x, y: first.y), CGPoint(x: x, y: last.y)], [CGPoint(x: first.x, y: y), CGPoint(x: last.x, y: y)],
            [CGPoint(x: left - step, y: first.y), CGPoint(x: left - step, y: last.y)], [CGPoint(x: right + step, y: first.y), CGPoint(x: right + step, y: last.y)],
            [CGPoint(x: first.x, y: top - step), CGPoint(x: last.x, y: top - step)], [CGPoint(x: first.x, y: foot + step), CGPoint(x: last.x, y: foot + step)],
        ]
        func cost(_ points: [CGPoint]) -> Double {
            var cost = 0.0
            for index in 1..<points.count {
                let way = CGVector(dx: points[index].x - points[index - 1].x, dy: points[index].y - points[index - 1].y)
                cost += abs(way.dx) + abs(way.dy)
                if abs(way.dx) > 0.01, abs(way.dy) > 0.01 { cost += 1e7 }
                guard index > 1 else { continue }
                let before = CGVector(dx: points[index - 1].x - points[index - 2].x, dy: points[index - 1].y - points[index - 2].y)
                let along = before.dx * way.dx + before.dy * way.dy, across = before.dx * way.dy - before.dy * way.dx
                if along < -0.01 { cost += 1e6 } else if abs(across) > 0.01 { cost += 40 * step }
            }
            return cost
        }
        let ways = between.map { tidied([a, first] + $0 + [last, b]) }
        return ways.min { cost($0) < cost($1) } ?? [a, b]
    }

    /// Without points that are where the last one is, or on the way between
    /// two others.
    private static func tidied(_ points: [CGPoint]) -> [CGPoint] {
        var kept: [CGPoint] = []
        for point in points {
            if let last = kept.last, hypot(point.x - last.x, point.y - last.y) < 0.01 { continue }
            if kept.count > 1 {
                let a = kept[kept.count - 2], b = kept[kept.count - 1]
                let first = CGVector(dx: b.x - a.x, dy: b.y - a.y), next = CGVector(dx: point.x - b.x, dy: point.y - b.y)
                if abs(first.dx * next.dy - first.dy * next.dx) < 0.01, first.dx * next.dx + first.dy * next.dy > 0 { kept.removeLast() }
            }
            kept.append(point)
        }
        return kept.count > 1 ? kept : [points[0], points[points.count - 1]]
    }

    private static func flattened(_ way: Way) -> [CGPoint] {
        switch way {
        case .lines(let points): points
        case .curve(let a, let b, let c, let d): (0...32).map { point(Double($0) / 32, a, b, c, d) }
        }
    }

    private static func point(_ t: Double, _ a: CGPoint, _ b: CGPoint, _ c: CGPoint, _ d: CGPoint) -> CGPoint {
        let s = 1 - t, w = (s * s * s, 3 * s * s * t, 3 * s * t * t, t * t * t)
        return CGPoint(x: w.0 * a.x + w.1 * b.x + w.2 * c.x + w.3 * d.x, y: w.0 * a.y + w.1 * b.y + w.2 * c.y + w.3 * d.y)
    }

    private static func length(_ points: [CGPoint]) -> Double {
        zip(points, points.dropFirst()).reduce(0) { $0 + hypot($1.1.x - $1.0.x, $1.1.y - $1.0.y) }
    }

    /// The point `distance` along, or the last.
    private static func point(_ distance: Double, along points: [CGPoint]) -> CGPoint? {
        var left = distance
        for (a, b) in zip(points, points.dropFirst()) {
            let length = hypot(b.x - a.x, b.y - a.y)
            if length >= left, length > 0 { return CGPoint(x: a.x + (b.x - a.x) * left / length, y: a.y + (b.y - a.y) * left / length) }
            left -= length
        }
        return points.last
    }

    private static func halfway(_ points: [CGPoint]) -> CGPoint { point(length(points) / 2, along: points) ?? points[0] }

    private static func trimmed(_ way: Way, start: Double) -> Way {
        switch way {
        case .lines(let points): .lines(trimmed(points.reversed(), end: start).reversed())
        case .curve(let a, let b, let c, let d):
            if case .curve(let a, let b, let c, let d) = trimmed(.curve(d, c, b, a), end: start) { .curve(d, c, b, a) } else { way }
        }
    }

    private static func trimmed(_ points: [CGPoint], end: Double) -> [CGPoint] {
        var points = points, left = end
        while points.count > 2, let last = points.last {
            let before = points[points.count - 2], length = hypot(last.x - before.x, last.y - before.y)
            guard length <= left else { break }
            left -= length
            points.removeLast()
        }
        if let cut = point(left, along: points.reversed()) { points[points.count - 1] = cut }
        return points
    }

    private static func trimmed(_ way: Way, end: Double) -> Way {
        guard end > 0 else { return way }
        switch way {
        case .lines(let points): return .lines(trimmed(points, end: end))
        case .curve(let a, let b, let c, let d):
            // Back along the curve by its own length, then cut there.
            var t = 1.0, last = d, gone = 0.0
            while t > 0, gone < end {
                t -= 1.0 / 256
                let next = point(max(t, 0), a, b, c, d)
                gone += hypot(next.x - last.x, next.y - last.y)
                last = next
            }
            let at = max(t, 0)
            func mix(_ p: CGPoint, _ q: CGPoint) -> CGPoint { CGPoint(x: p.x + (q.x - p.x) * at, y: p.y + (q.y - p.y) * at) }
            let ab = mix(a, b), bc = mix(b, c), cd = mix(c, d), abc = mix(ab, bc), bcd = mix(bc, cd)
            return .curve(a, ab, abc, mix(abc, bcd))
        }
    }

    private static func path(_ way: Way, turn: Double) -> CGPath {
        let path = CGMutablePath()
        switch way {
        case .curve(let a, let b, let c, let d):
            path.move(to: a)
            path.addCurve(to: d, control1: b, control2: c)
        case .lines(let points):
            path.move(to: points[0])
            for index in points.indices.dropFirst().dropLast() {
                let (a, b, c) = (points[index - 1], points[index], points[index + 1])
                let room = min(hypot(b.x - a.x, b.y - a.y), hypot(c.x - b.x, c.y - b.y)) / 2
                path.addArc(tangent1End: b, tangent2End: c, radius: min(turn, room))
            }
            path.addLine(to: points[points.count - 1])
        }
        return path
    }
}

extension ArrowEnd {
    /// The way out of the shape it is on, a length of one.
    fileprivate var out: CGVector? {
        hold.map { CGVector(dx: cos($0.way * .pi / 180), dy: sin($0.way * .pi / 180)) }
    }
}

extension ArrowLayer {
    package var course: ArrowCourse { ArrowCourse(self) }

    /// From its words' points to the page's, `middle` being halfway along.
    package func wordsToPage(_ middle: CGPoint) -> CGAffineTransform {
        CGAffineTransform(a: scale, b: 0, c: 0, d: scale, tx: middle.x, ty: middle.y)
    }

    /// Everything it is drawn on.
    package var bounds: CGRect {
        let course = course
        var box = course.points.reduce(CGRect.null) { $0.union(CGRect(origin: $1, size: .zero)) }.union(course.heads.boundingBoxOfPath)
        if let text { box = box.union(text.rect.rect.applying(wordsToPage(course.middle))) }
        let half = ShapeLayer.weight * scale / 2
        return box.insetBy(dx: -half, dy: -half)
    }

    /// How far `point` is from it, its words being on it all over.
    package func distance(to point: CGPoint) -> Double {
        let course = course
        if let text {
            let box = text.rect.rect.applying(wordsToPage(course.middle))
            if box.contains(point) { return 0 }
        }
        return zip(course.points, course.points.dropFirst()).map { point.distance(from: $0, to: $1) }.min() ?? .infinity
    }

    /// The arrow as `move`, a change of the page, takes it. An end on a shape
    /// goes with the shape and is put there after (`[Layer].joined`).
    package func moved(by move: PageSpaceTransform) -> ArrowLayer {
        func end(_ end: ArrowEnd) -> ArrowEnd {
            let at = move.apply(x: end.at.x, y: end.at.y)
            return ArrowEnd(at: PagePoint(x: at.x, y: at.y), hold: end.hold)
        }
        // A move alone is no change of size, whatever the sums come to.
        let size = move.uniformScale
        return with(from: end(from), to: end(to), scale: abs(size - 1) < 1e-9 ? scale : scale * size)
    }

    /// The arrow of a copy, on the copies of the shapes it was on: an end
    /// whose shape was not copied is loose, where it is.
    package func copied(onto layers: [LayerID: LayerID]) -> ArrowLayer {
        func end(_ end: ArrowEnd) -> ArrowEnd {
            guard let hold = end.hold else { return end }
            return ArrowEnd(at: end.at, hold: layers[hold.layer].map { ArrowEnd.Hold(layer: $0, side: hold.side, way: hold.way) })
        }
        return with(from: end(from), to: end(to))
    }
}

extension CGPoint {
    func distance(from a: CGPoint, to b: CGPoint) -> Double {
        let way = CGVector(dx: b.x - a.x, dy: b.y - a.y), length = way.dx * way.dx + way.dy * way.dy
        let t = length > 0 ? min(max(((x - a.x) * way.dx + (y - a.y) * way.dy) / length, 0), 1) : 0
        return hypot(x - a.x - way.dx * t, y - a.y - way.dy * t)
    }
}

extension Layer {
    package var arrow: ArrowLayer? { if case .arrow(let arrow) = payload { arrow } else { nil } }

    package func with(_ arrow: ArrowLayer) -> Layer {
        Layer(id: id, transform: transform, payload: .arrow(arrow), locked: locked, raised: raised)
    }

    /// The layer with its arrow's ends on the copies of what they were on.
    package func joined(to copies: [LayerID: LayerID]) -> Layer { arrow.map { with($0.copied(onto: copies)) } ?? self }
}

extension Layer {
    /// Whether `point` is on what is seen of it, or within `reach` of an
    /// arrow, which is a line: the box round one is mostly the page.
    package func isTouched(at point: CGPoint, reach: Double = 0) -> Bool {
        if let arrow { return arrow.distance(to: point) <= max(reach, ShapeLayer.weight * arrow.scale / 2) }
        guard placement.contains(PagePoint(x: point.x, y: point.y)) else { return false }
        return shapeOutline?.contains(point) ?? true
    }

    /// Whether `point` is on a part of a shape that shows what is under it:
    /// the middle of one with no fill, away from its border and its words.
    package func isSeenThrough(at point: CGPoint, reach: Double = 0) -> Bool {
        guard let shape, shape.fill == nil, let outline = shapeOutline else { return false }
        if let text = shape.text {
            let own = point.applying(shapeToPage.inverted())
            if text.rect.rect.contains(own) { return false }
        }
        let border = outline.copy(strokingWithWidth: 2 * max(reach, ShapeLayer.weight * shapeScale), lineCap: .round, lineJoin: .round, miterLimit: 1)
        return !border.contains(point)
    }
}

extension [Layer] {
    /// The layers of a copy of them, each arrow on the copies of the shapes it
    /// was on. `copies` are theirs, in order.
    package func joined(into copies: [Layer]) -> [Layer] {
        let ids = Dictionary(uniqueKeysWithValues: Swift.zip(self, copies).map { ($0.id, $1.id) })
        return copies.map { $0.joined(to: ids) }
    }

    /// The layers with each arrow's ends where the shapes they are on are now.
    /// One whose shape is not there is let go, where it was. What a page's
    /// layers are after any edit of them.
    package var joined: [Layer] {
        guard contains(where: { $0.arrow?.held.isEmpty == false }) else { return self }
        let shapes = Dictionary(uniqueKeysWithValues: lazy.filter { $0.shape != nil }.map { ($0.id, $0) })
        return map { layer in
            guard let arrow = layer.arrow, !arrow.held.isEmpty else { return layer }
            func end(_ end: ArrowEnd) -> ArrowEnd {
                guard let hold = end.hold else { return end }
                guard let now = shapes[hold.layer].flatMap({ ArrowEnd(on: hold.side, of: $0) }) else { return end.loose }
                // What two sums make of one place is no change to keep.
                return now.isAlmost(end) ? end : now
            }
            let next = arrow.with(from: end(arrow.from), to: end(arrow.to))
            return next == arrow ? layer : layer.with(next)
        }
    }

    /// The arrows that change their way when `moving` goes: each on something
    /// that is, but for one that goes whole, with both its ends.
    package func arrowsFollowing(_ moving: Set<LayerID>) -> Set<LayerID> {
        Set(lazy.filter { layer in
            guard let arrow = layer.arrow else { return false }
            let ends = [arrow.from, arrow.to].map { end in end.hold.map { moving.contains($0.layer) } }
            // Going itself, it is whole when no end stays behind on a shape;
            // staying, when no end is taken.
            return moving.contains(layer.id) ? ends.contains(false) : ends.contains(true)
        }.map(\.id))
    }
}
