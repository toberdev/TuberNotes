import CoreGraphics
import Foundation
import TNCore

/// A box, an oval, a diamond (`Docs/Contract.md`, *A shape is a thing with
/// words in it*): an outline of a size of its own, in points, that the layer's
/// transform puts on the page, filled or not, with words in its middle.
///
/// Nothing drawn becomes one by itself: a stroke that a hold straightened is
/// ink until a person asks (`InkStroke.asShape`).
package struct ShapeLayer: Sendable, Equatable {
    package let width: Double
    package let height: Double
    package let form: ShapeForm
    /// Nil for one that is seen through.
    package let fill: RGBA8?
    package let border: RGBA8
    package let line: LineLook
    /// The words in it, their rect in the shape's own points.
    package let text: TextLayer?

    package init(width: Double, height: Double, form: ShapeForm, fill: RGBA8?, border: RGBA8, line: LineLook = .solid, text: TextLayer? = nil) {
        self.width = width
        self.height = height
        self.form = form
        self.fill = fill
        self.border = border
        self.line = line
        self.text = text
    }

    package func with(
        width: Double? = nil, height: Double? = nil, form: ShapeForm? = nil, fill: RGBA8?? = nil, border: RGBA8? = nil, line: LineLook? = nil,
        text: TextLayer?? = nil
    ) -> ShapeLayer {
        ShapeLayer(
            width: width ?? self.width, height: height ?? self.height, form: form ?? self.form, fill: fill ?? self.fill, border: border ?? self.border,
            line: line ?? self.line, text: text ?? self.text
        )
    }

    /// The shortest a side may be.
    package static let shortest = 20.0
    package static let sides = shortest...8192

    package var isValid: Bool {
        Self.sides.contains(width) && Self.sides.contains(height) && fill?.alpha ?? 0xFF == 0xFF && border.alpha == 0xFF
            && text.map { $0.isValid && $0.mode == .free && !$0.runs.allSatisfy(\.string.isEmpty) } ?? true
    }

    /// The six a shape can be filled with, white first.
    package static let fills = [
        NamedColor(name: "White", color: RGBA8(red: 0xFF, green: 0xFF, blue: 0xFF, alpha: 0xFF)),
        NamedColor(name: "Yellow", color: RGBA8(red: 0xFF, green: 0xF1, blue: 0xC9, alpha: 0xFF)),
        NamedColor(name: "Blue", color: RGBA8(red: 0xDC, green: 0xE8, blue: 0xF4, alpha: 0xFF)),
        NamedColor(name: "Green", color: RGBA8(red: 0xDD, green: 0xF1, blue: 0xEA, alpha: 0xFF)),
        NamedColor(name: "Red", color: RGBA8(red: 0xFB, green: 0xE3, blue: 0xE3, alpha: 0xFF)),
        NamedColor(name: "Purple", color: RGBA8(red: 0xE9, green: 0xE2, blue: 0xFA, alpha: 0xFF)),
    ]
    /// The same six on a dark page. A pale color's own night twin is all but
    /// black, darker than the paper and like every other: these are a little
    /// lifted from it, each still its color, and dark enough for words.
    static let nightFills = [
        RGBA8(red: 0x30, green: 0x33, blue: 0x3A, alpha: 0xFF), RGBA8(red: 0x4A, green: 0x3D, blue: 0x16, alpha: 0xFF),
        RGBA8(red: 0x1A, green: 0x42, blue: 0x60, alpha: 0xFF), RGBA8(red: 0x1B, green: 0x4A, blue: 0x3B, alpha: 0xFF),
        RGBA8(red: 0x57, green: 0x29, blue: 0x2D, alpha: 0xFF), RGBA8(red: 0x4A, green: 0x32, blue: 0x68, alpha: 0xFF),
    ]
    /// The colors of a border, and of an arrow.
    package static let lines = [
        NamedColor(name: "Black", color: RGBA8(red: 0x1C, green: 0x20, blue: 0x24, alpha: 0xFF)),
        NamedColor(name: "Blue", color: RGBA8(red: 0x1D, green: 0x6F, blue: 0xB8, alpha: 0xFF)),
        NamedColor(name: "Red", color: RGBA8(red: 0xCE, green: 0x2C, blue: 0x31, alpha: 0xFF)),
        NamedColor(name: "Green", color: RGBA8(red: 0x1F, green: 0x9A, blue: 0x73, alpha: 0xFF)),
    ]

    /// How thick a border and an arrow are, in their own points.
    package static let weight = 2.0

    /// The words' style in a new one.
    package static func words(from style: TextStyle) -> TextStyle {
        TextStyle(font: style.font, size: 18, bold: false, italic: false, underline: false, color: lines[0].color)
    }
}

/// `fill`, `line` and `text` are each absent when there is none, when the
/// border is solid, and when nothing is written, so there is one way to write
/// each.
extension ShapeLayer: Codable {
    private enum Key: String, CodingKey { case size, form, fill, border, line, text }

    package init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: Key.self)
        let size = try values.decode([Double].self, forKey: .size)
        guard size.count == 2 else { throw DecodingError.dataCorruptedError(forKey: .size, in: values, debugDescription: "a shape of \(size)") }
        self.init(
            width: size[0], height: size[1], form: try values.decode(ShapeForm.self, forKey: .form), fill: try values.color(.fill),
            border: try values.requiredColor(.border), line: try values.line(.line), text: try values.decodeIfPresent(TextLayer.self, forKey: .text)
        )
    }

    package func encode(to encoder: any Encoder) throws {
        var values = encoder.container(keyedBy: Key.self)
        try values.encode([width, height], forKey: .size)
        try values.encode(form, forKey: .form)
        try values.encodeIfPresent(fill?.hex, forKey: .fill)
        try values.encode(border.hex, forKey: .border)
        if line != .solid { try values.encode(line, forKey: .line) }
        try values.encodeIfPresent(text, forKey: .text)
    }
}

extension KeyedDecodingContainer {
    func color(_ key: Key) throws -> RGBA8? {
        guard let name = try decodeIfPresent(String.self, forKey: key) else { return nil }
        guard let color = RGBA8(hex: name) else {
            throw DecodingError.dataCorruptedError(forKey: key, in: self, debugDescription: "a color is not #RRGGBBAA: \(name)")
        }
        return color
    }

    func requiredColor(_ key: Key) throws -> RGBA8 {
        guard let color = try color(key) else {
            throw DecodingError.keyNotFound(key, .init(codingPath: codingPath, debugDescription: "no color"))
        }
        return color
    }

    /// Solid is written as nothing, and one written out is refused.
    func line(_ key: Key) throws -> LineLook {
        guard let line = try decodeIfPresent(LineLook.self, forKey: key) else { return .solid }
        guard line != .solid else { throw DecodingError.dataCorruptedError(forKey: key, in: self, debugDescription: "a solid line is written as none") }
        return line
    }
}

/// How a border, an arrow or a pen's line is drawn.
package enum LineLook: String, Codable, Sendable, CaseIterable {
    case solid, dashed, dotted

    package var name: String {
        switch self {
        case .solid: "Solid"
        case .dashed: "Dashed"
        case .dotted: "Dotted"
        }
    }

    /// The dash for a line `weight` thick, drawn with round ends, which make
    /// a dot of a length of nothing.
    package func dashes(for weight: Double) -> [CGFloat] {
        switch self {
        case .solid: []
        case .dashed: [3 * weight, 3 * weight]
        case .dotted: [0, 2.25 * weight]
        }
    }
}

/// The outlines there are, in the order they are offered.
package enum ShapeForm: String, Codable, Sendable, CaseIterable {
    case rounded, rectangle, oval, diamond, triangle, parallelogram, hexagon, star

    package var name: String {
        switch self {
        case .rounded: "Rounded box"
        case .rectangle: "Box"
        case .oval: "Oval"
        case .diamond: "Diamond"
        case .triangle: "Triangle"
        case .parallelogram: "Parallelogram"
        case .hexagon: "Hexagon"
        case .star: "Star"
        }
    }

    /// As large as a new one is.
    package var size: CGSize {
        switch self {
        case .rounded, .rectangle, .parallelogram: CGSize(width: 160, height: 80)
        case .oval: CGSize(width: 160, height: 100)
        case .diamond: CGSize(width: 160, height: 120)
        case .hexagon: CGSize(width: 160, height: 100)
        case .triangle: CGSize(width: 140, height: 120)
        case .star: CGSize(width: 140, height: 134)
        }
    }

    private static let round = 14.0, sharp = 1.0

    /// How far a slanted side leans, and how far in a hexagon's sides begin.
    private func lean(_ size: CGSize) -> Double { min(size.width * (self == .hexagon ? 0.2 : 0.18), size.height / 2) }

    /// Its corners in order, for those that have them.
    private func corners(_ size: CGSize) -> [CGPoint] {
        let (w, h) = (Double(size.width), Double(size.height)), lean = lean(size)
        switch self {
        case .rounded, .rectangle: return [(0, 0), (w, 0), (w, h), (0, h)].map { CGPoint(x: $0.0, y: $0.1) }
        case .oval: return []
        case .diamond: return [(w / 2, 0), (w, h / 2), (w / 2, h), (0, h / 2)].map { CGPoint(x: $0.0, y: $0.1) }
        case .triangle: return [(w / 2, 0), (w, h), (0, h)].map { CGPoint(x: $0.0, y: $0.1) }
        case .parallelogram: return [(lean, 0), (w, 0), (w - lean, h), (0, h)].map { CGPoint(x: $0.0, y: $0.1) }
        case .hexagon: return [(lean, 0), (w - lean, 0), (w, h / 2), (w - lean, h), (lean, h), (0, h / 2)].map { CGPoint(x: $0.0, y: $0.1) }
        case .star:
            // Its five points touch the box it is in.
            let points = (0..<10).map { n -> (Double, Double) in
                let angle = Double(n) * Double.pi / 5 - Double.pi / 2, radius = n.isMultiple(of: 2) ? 1.0 : 0.46
                return (cos(angle) * radius, sin(angle) * radius)
            }
            let side = cos(Double.pi / 10), foot = sin(3 * Double.pi / 10)
            return points.map { CGPoint(x: ($0.0 + side) / (2 * side) * w, y: ($0.1 + 1) / (1 + foot) * h) }
        }
    }

    /// The outline of one as large as `size`, from its top left corner.
    package func outline(_ size: CGSize, by transform: CGAffineTransform = .identity) -> CGPath {
        let path = CGMutablePath()
        guard self != .oval else {
            path.addEllipse(in: CGRect(origin: .zero, size: size), transform: transform)
            return path
        }
        let corners = corners(size), short = min(size.width, size.height)
        let radius = min(self == .rounded ? Self.round : Self.sharp, short / 2)
        let last = corners[corners.count - 1]
        path.move(to: CGPoint(x: (last.x + corners[0].x) / 2, y: (last.y + corners[0].y) / 2), transform: transform)
        for (index, corner) in corners.enumerated() {
            path.addArc(tangent1End: corner, tangent2End: corners[(index + 1) % corners.count], radius: radius, transform: transform)
        }
        path.closeSubpath()
        return path
    }

    /// Where an arrow meets one of its sides: the outline there, in its own
    /// points.
    package func port(_ side: ShapeSide, _ size: CGSize) -> CGPoint {
        let (w, h) = (Double(size.width), Double(size.height)), lean = lean(size)
        let middle = CGPoint(x: side.unit.x * w, y: side.unit.y * h)
        switch (self, side) {
        case (.triangle, .left): return CGPoint(x: w / 4, y: h / 2)
        case (.triangle, .right): return CGPoint(x: 3 * w / 4, y: h / 2)
        case (.parallelogram, .left): return CGPoint(x: lean / 2, y: h / 2)
        case (.parallelogram, .right): return CGPoint(x: w - lean / 2, y: h / 2)
        case (.star, .left): return corners(size)[8]
        case (.star, .right): return corners(size)[2]
        case (.star, .bottom): return corners(size)[5]
        default: return middle
        }
    }

    /// Where the words go, in its own points: a box of the outline's middle,
    /// clear of its edge.
    package func room(_ size: CGSize) -> CGRect {
        let (w, h) = (Double(size.width), Double(size.height)), lean = lean(size)
        let box = switch self {
        case .rounded, .rectangle: CGRect(x: 0, y: 0, width: w, height: h)
        case .oval: CGRect(x: 0.13 * w, y: 0.13 * h, width: 0.74 * w, height: 0.74 * h)
        case .diamond: CGRect(x: 0.2 * w, y: 0.2 * h, width: 0.6 * w, height: 0.6 * h)
        case .triangle: CGRect(x: 0.22 * w, y: 0.42 * h, width: 0.56 * w, height: 0.55 * h)
        case .parallelogram: CGRect(x: lean, y: 0, width: w - 2 * lean, height: h)
        case .hexagon: CGRect(x: lean * 0.6, y: 0, width: w - 1.2 * lean, height: h)
        case .star: CGRect(x: 0.24 * w, y: 0.34 * h, width: 0.52 * w, height: 0.42 * h)
        }
        let inset = min(8, box.width / 6, box.height / 6)
        return box.insetBy(dx: inset, dy: inset)
    }

    /// How tall one `width` across has to be for words `height` tall, if it is
    /// `least` tall otherwise.
    package func height(holding height: Double, width: Double, least: Double) -> Double {
        var tall = least
        // The room is all but in proportion to the height, so this is there
        // in two or three steps.
        for _ in 0..<24 {
            let room = Double(room(CGSize(width: width, height: tall)).height)
            if room >= height - 0.01 { return tall }
            tall = min(max(tall * height / max(room, 1), tall + 1), ShapeLayer.sides.upperBound)
        }
        return tall
    }
}

/// A side of a shape, as the shape itself is turned.
package enum ShapeSide: String, Codable, Sendable, CaseIterable {
    case top, right, bottom, left

    package var unit: CGPoint {
        switch self {
        case .top: CGPoint(x: 0.5, y: 0)
        case .right: CGPoint(x: 1, y: 0.5)
        case .bottom: CGPoint(x: 0.5, y: 1)
        case .left: CGPoint(x: 0, y: 0.5)
        }
    }

    /// Straight out of it.
    package var out: CGVector { CGVector(dx: 2 * unit.x - 1, dy: 2 * unit.y - 1) }

    package var name: String { rawValue }
}

extension Layer {
    package var shape: ShapeLayer? { if case .shape(let shape) = payload { shape } else { nil } }

    package func with(_ shape: ShapeLayer, at transform: PageSpaceTransform? = nil) -> Layer {
        Layer(id: id, transform: transform ?? self.transform, payload: .shape(shape), locked: locked, raised: raised)
    }

    /// The page point a point of the shape's own is at.
    package var shapeToPage: CGAffineTransform {
        guard let shape else { return .identity }
        return CGAffineTransform(scaleX: 1 / shape.width, y: 1 / shape.height).concatenating(transform.affine)
    }

    /// How much larger the shape is on the page than its own points.
    package var shapeScale: Double {
        let affine = shapeToPage
        return sqrt(abs(affine.a * affine.d - affine.b * affine.c))
    }

    /// Where an arrow meets `side` of the shape on the page, and the way out
    /// of it there, in degrees clockwise from the right.
    package func port(_ side: ShapeSide) -> (at: PagePoint, way: Double)? {
        guard let shape else { return nil }
        let toPage = shapeToPage, at = shape.form.port(side, CGSize(width: shape.width, height: shape.height)).applying(toPage), out = side.out
        let way = CGVector(dx: toPage.a * out.dx + toPage.c * out.dy, dy: toPage.b * out.dx + toPage.d * out.dy)
        return (PagePoint(x: at.x, y: at.y), atan2(way.dy, way.dx) * 180 / .pi)
    }

    /// The side of the shape nearest `point`, and how far that is.
    package func side(nearest point: CGPoint) -> (side: ShapeSide, distance: Double)? {
        ShapeSide.allCases.compactMap { side in port(side).map { (side, hypot($0.at.x - point.x, $0.at.y - point.y)) } }.min { $0.1 < $1.1 }
    }

    /// The outline on the page.
    package var shapeOutline: CGPath? {
        shape.map { $0.form.outline(CGSize(width: $0.width, height: $0.height), by: shapeToPage) }
    }

    /// The shape where a hand has pulled its frame to: longer or shorter, with
    /// its words and its border the size they are. Nil past what the format
    /// holds.
    package func reshaped(to placement: PageSpaceTransform) -> Layer? {
        guard let shape else { return nil }
        let was = transform.unitExtents, now = placement.unitExtents
        let across = now.width / was.width, down = now.height / was.height
        guard across.isFinite, down.isFinite, across > 0, down > 0 else { return nil }
        // One only moved or turned is the size it was, to the last bit.
        guard abs(across - 1) > 1e-9 || abs(down - 1) > 1e-9 else { return try? with(shape, at: placement).validated() }
        let pulled = shape.with(width: shape.width * across, height: shape.height * down)
        return try? with(pulled, at: placement).holding(pulled.text)?.validated()
    }

    /// The shape with `text` in it, taller from its top edge if it has no room
    /// for that. Nil for a layer that is none.
    package func holding(_ text: TextLayer?) -> Layer? {
        guard let shape else { return nil }
        let next = shape.holding(text)
        let taller = CGAffineTransform(scaleX: 1, y: next.height / shape.height).concatenating(transform.affine)
        return with(next, at: next.height == shape.height ? transform : PageSpaceTransform(taller))
    }
}

extension ShapeLayer {
    /// `text` in the middle of the shape as it is.
    private func set(_ text: TextLayer) -> TextLayer {
        let room = form.room(CGSize(width: width, height: height))
        let tall = Double(TextTypesetting.size(of: text, width: room.width).height)
        return text.with(rect: PageRect(x: room.minX, y: room.midY - tall / 2, width: room.width, height: tall))
    }

    /// The shape with `text` in it, and taller if it has no room for that.
    fileprivate func holding(_ text: TextLayer?) -> ShapeLayer {
        guard let text else { return with(text: .some(nil)) }
        let room = form.room(CGSize(width: width, height: height))
        let tall = Double(TextTypesetting.size(of: text, width: room.width).height)
        let grown = with(height: form.height(holding: tall, width: width, least: height))
        return grown.with(text: .some(grown.set(text)))
    }

    /// The words, or none yet, for typing them.
    package func typing() -> TextLayer {
        let room = form.room(CGSize(width: width, height: height))
        return text ?? TextLayer(rect: PageRect(x: room.minX, y: room.midY, width: room.width, height: 1), runs: [], alignment: .center)
    }
}
