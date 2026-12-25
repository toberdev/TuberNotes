import CoreGraphics
import Foundation
import TNCore

/// A strip of tape over an answer (`Docs/Contract.md`, *Tape hides what is
/// under it until it is tapped*). Its transform puts it on the page, as a
/// picture's does, so there is nothing to keep but its color.
package struct TapeLayer: Sendable, Equatable {
    package let color: RGBA8
    /// Whether the strip is lifted off what it hides. The open notebook's
    /// and never the page's: set on the layers the screen is drawn from
    /// (`[Layer].lifting`), and never written or read with one.
    package let isLifted: Bool

    package init(color: RGBA8, isLifted: Bool = false) {
        self.color = color
        self.isLifted = isLifted
    }

    /// Tape that can be seen through hides nothing.
    package var isValid: Bool { color.alpha == 0xFF }

    /// The three the tool offers, yellow first.
    package static let papers = [
        NamedColor(name: "Yellow", color: RGBA8(red: 0xF2, green: 0xC1, blue: 0x4E, alpha: 0xFF)),
        NamedColor(name: "Blue", color: RGBA8(red: 0x7F, green: 0xB6, blue: 0xE8, alpha: 0xFF)),
        NamedColor(name: "Red", color: RGBA8(red: 0xF0, green: 0x8A, blue: 0x8A, alpha: 0xFF)),
    ]
    package static let colors = papers.map(\.color)
}

/// A color something of paper comes in, and what it is called.
package struct NamedColor: Sendable, Equatable {
    package let name: String
    package let color: RGBA8

    package init(name: String, color: RGBA8) {
        self.name = name
        self.color = color
    }
}

extension TapeLayer: Codable {
    private enum Key: String, CodingKey { case color }

    package init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: Key.self)
        let name = try values.decode(String.self, forKey: .color)
        guard let color = RGBA8(hex: name) else {
            throw DecodingError.dataCorruptedError(forKey: .color, in: values, debugDescription: "a tape's color is not #RRGGBBAA: \(name)")
        }
        self.init(color: color)
    }

    package func encode(to encoder: any Encoder) throws {
        var values = encoder.container(keyedBy: Key.self)
        try values.encode(color.hex, forKey: .color)
    }
}

/// How a strip of tape looks, in one place for the renderer and the canvas's
/// picture of one as it is drawn.
package enum TapeLook {
    package static let radius: Double = 3.5
    /// What a lifted strip leaves of its color over what it hid.
    package static let wash: Double = 0.14
    package static let edgeWidth: Double = 1
    package static let dashes: [CGFloat] = [3, 2.5]

    /// The line round a lifted strip: its color, dark enough to be seen on
    /// white paper, and as it is on dark.
    package static func edge(_ color: RGBA8, on page: PageAppearance) -> RGBA8 {
        page.isDark ? color : Theme.mix(color, toward: .black, 0.28)
    }

    /// The corners of a strip placed by `placement`, in the unit square: as
    /// round one way as the other, however long it is.
    package static func outline(of placement: PageSpaceTransform) -> CGPath {
        let size = placement.unitExtents
        guard size.width > 0, size.height > 0 else { return CGMutablePath() }
        let round = min(radius, size.width / 2, size.height / 2)
        var toPage = CGAffineTransform(scaleX: 1 / size.width, y: 1 / size.height).concatenating(placement.affine)
        return CGPath(
            roundedRect: CGRect(x: 0, y: 0, width: size.width, height: size.height), cornerWidth: round, cornerHeight: round, transform: &toPage
        )
    }
}

/// The strip a drag of the tape lays: from where it began to where it is, a
/// line tall, and a line more for each one the drag has gone down or up.
package struct TapeStrip: Sendable, Equatable {
    /// How tall a line is.
    package let line: Double

    /// On paper with lines `spacing` apart, as tall as one, or as the fewest
    /// that are tall enough to write on. Elsewhere, as tall as a line of
    /// writing; a board has no size of its own, so there it is as tall on the
    /// screen.
    package init(lines spacing: Double?, onBoardAt zoom: Double? = nil) {
        if let spacing {
            line = min(spacing * max(1, (20 / spacing).rounded(.up)), 60)
        } else {
            line = 28 / (zoom ?? 1)
        }
    }

    /// How far a drag goes before it is a strip and not a tap, in screen
    /// points.
    package static let shortest = 8.0

    package func rect(from start: CGPoint, to end: CGPoint) -> PageRect {
        let more = (abs(end.y - start.y) / line).rounded()
        // One line is as level as the hand meant it: halfway up what little
        // the drag climbed.
        let middle = more == 0 ? (start.y + end.y) / 2 : start.y + (end.y < start.y ? -1 : 1) * more * line / 2
        let height = line * (1 + more), width = max(abs(end.x - start.x), line / 2)
        return PageRect(x: end.x < start.x ? start.x - width : start.x, y: middle - height / 2, width: width, height: height)
    }
}

extension Layer {
    package var tape: TapeLayer? { if case .tape(let tape) = payload { tape } else { nil } }

    /// Whether it hides the ink under it: a strip of tape that is down, a
    /// sticky note or a table.
    package var hides: Bool { tape.map { !$0.isLifted } ?? holdsInk }
}

extension [Layer] {
    /// The layers as the screen shows them, the strips named lifted.
    package func lifting(_ lifted: Set<LayerID>) -> [Layer] {
        guard !lifted.isEmpty else { return self }
        return map { layer in
            guard lifted.contains(layer.id), let tape = layer.tape, !tape.isLifted else { return layer }
            return Layer(
                id: layer.id, transform: layer.transform, payload: .tape(TapeLayer(color: tape.color, isLifted: true)),
                locked: layer.locked, raised: layer.raised
            )
        }
    }
}
