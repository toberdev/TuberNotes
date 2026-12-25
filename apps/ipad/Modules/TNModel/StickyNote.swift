import CoreGraphics
import Foundation
import TNCore

/// A sticky note (`Docs/Contract.md`, *A sticky note holds what is written on
/// it*): a piece of paper of a size of its own, in points, that the layer's
/// transform puts on the page. What is typed on it is here; what is written on
/// it is the page's ink, which names the note (`InkHold`).
package struct StickyNote: Sendable, Equatable {
    package let width: Double
    package let height: Double
    package let color: RGBA8
    /// The words typed on it, their rect in the note's own points.
    package let text: TextLayer?
    /// Folded up into a strip as tall as a line.
    package let isFolded: Bool
    /// What is written on it while it is folded, which is off the page then
    /// and out of every tool's reach: each stroke where it is on the note.
    /// Never in the layer's record. It is filed under the note, as it is when
    /// the note is open.
    package let tucked: Ink

    package init(width: Double, height: Double, color: RGBA8, text: TextLayer? = nil, isFolded: Bool = false, tucked: Ink = Ink()) {
        TNPrecondition.require(isFolded || tucked.isEmpty, "ink tucked away on a note that is open")
        self.width = width
        self.height = height
        self.color = color
        self.text = text
        self.isFolded = isFolded
        self.tucked = tucked
    }

    package func with(
        width: Double? = nil, height: Double? = nil, color: RGBA8? = nil, text: TextLayer?? = nil, isFolded: Bool? = nil, tucked: Ink? = nil
    ) -> StickyNote {
        StickyNote(
            width: width ?? self.width, height: height ?? self.height, color: color ?? self.color, text: text ?? self.text,
            isFolded: isFolded ?? self.isFolded, tucked: tucked ?? self.tucked
        )
    }

    /// The shortest a side may be.
    package static let shortest = 44.0
    package static let sides = shortest...4096

    package var isValid: Bool {
        Self.sides.contains(width) && Self.sides.contains(height) && color.alpha == 0xFF
            && text.map { $0.isValid && $0.mode != .page && !$0.runs.allSatisfy(\.string.isEmpty) } ?? true
    }

    /// The five it comes in, yellow first.
    package static let papers = [
        NamedColor(name: "Yellow", color: RGBA8(red: 0xFF, green: 0xE8, blue: 0x8F, alpha: 0xFF)),
        NamedColor(name: "Green", color: RGBA8(red: 0xBF, green: 0xE3, blue: 0xD3, alpha: 0xFF)),
        NamedColor(name: "Blue", color: RGBA8(red: 0xBB, green: 0xD8, blue: 0xF2, alpha: 0xFF)),
        NamedColor(name: "Pink", color: RGBA8(red: 0xF9, green: 0xC6, blue: 0xC6, alpha: 0xFF)),
        NamedColor(name: "Purple", color: RGBA8(red: 0xDD, green: 0xD0, blue: 0xF7, alpha: 0xFF)),
    ]
    package static let colors = papers.map(\.color)

    /// As large as Insert makes one.
    package static func new(_ color: RGBA8) -> StickyNote { StickyNote(width: 168, height: 156, color: color) }

    /// From the paper's edge to the words typed on it.
    package static let margin = 14.0

    /// Where words go on paper `width` across.
    package static func column(on width: Double) -> PageRect {
        PageRect(x: margin, y: margin, width: width - 2 * margin, height: 1)
    }
}

/// `text` and `folded` are each absent when there is none and when it is
/// open, so there is one way to write each.
extension StickyNote: Codable {
    private enum Key: String, CodingKey { case size, color, text, folded }

    package init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: Key.self)
        let name = try values.decode(String.self, forKey: .color)
        let size = try values.decode([Double].self, forKey: .size)
        guard let color = RGBA8(hex: name), size.count == 2, try values.decodeIfPresent(Bool.self, forKey: .folded) != false else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "a sticky note of \(size), \(name)"))
        }
        self.init(
            width: size[0], height: size[1], color: color, text: try values.decodeIfPresent(TextLayer.self, forKey: .text),
            isFolded: values.contains(.folded)
        )
    }

    package func encode(to encoder: any Encoder) throws {
        var values = encoder.container(keyedBy: Key.self)
        try values.encode([width, height], forKey: .size)
        try values.encode(color.hex, forKey: .color)
        try values.encodeIfPresent(text, forKey: .text)
        if isFolded { try values.encode(true, forKey: .folded) }
    }
}

/// How a sticky note looks, in one place for the renderer and the canvas. The
/// numbers are in the note's own points.
package enum StickyLook {
    package static let radius = 5.0
    /// The corner at the bottom right, where paper that has been stuck down
    /// curls.
    package static let curl = 17.0
    /// Two shadows: one close under the paper, and the soft one it stands
    /// off the page by.
    package static let shadows: [(drop: Double, blur: Double, opacity: Double)] = [(0.75, 1.5, 0.12), (6, 14, 0.14)]
    /// How far past the paper they reach.
    package static let reach = 22.0

    /// The strip a folded note is.
    package static let foldedHeight = 34.0
    package static let foldedRadius = 9.0
    package static let foldedInset = 10.0
    package static let foldedIcon = 14.0

    /// The paper as `page` draws it. On a dark page, dark enough that ink
    /// reads on it as it does on the page beside it.
    package static func paper(_ color: RGBA8, on page: PageAppearance) -> RGBA8 {
        page.isDark ? Theme.mix(color, toward: .black, 0.62) : color
    }

    /// The same, for a folded one: paler, so what is folded away stands back.
    package static func folded(_ color: RGBA8, on page: PageAppearance) -> RGBA8 {
        page.isDark ? Theme.mix(color, toward: .black, 0.72) : Theme.mix(color, toward: .white, 0.55)
    }

    /// The paper's edge, `width` by `height`.
    package static func outline(
        width: Double, height: Double, radius: Double = radius, curl: Double = curl, by transform: CGAffineTransform = .identity
    ) -> CGPath {
        let short = min(width, height) / 2
        let round = min(radius, short), curl = min(curl, short)
        let path = CGMutablePath()
        path.move(to: CGPoint(x: round, y: 0), transform: transform)
        path.addArc(tangent1End: CGPoint(x: width, y: 0), tangent2End: CGPoint(x: width, y: height), radius: round, transform: transform)
        path.addArc(tangent1End: CGPoint(x: width, y: height), tangent2End: CGPoint(x: 0, y: height), radius: curl, transform: transform)
        path.addArc(tangent1End: CGPoint(x: 0, y: height), tangent2End: CGPoint(x: 0, y: 0), radius: round, transform: transform)
        path.addArc(tangent1End: CGPoint(x: 0, y: 0), tangent2End: CGPoint(x: width, y: 0), radius: round, transform: transform)
        path.closeSubpath()
        return path
    }
}

extension Layer {
    package var sticky: StickyNote? { if case .sticky(let note) = payload { note } else { nil } }

    /// An open note's paper in its own points.
    package var paperSize: CGSize? { sticky.flatMap { $0.isFolded ? nil : CGSize(width: $0.width, height: $0.height) } }

    /// The words typed on it that are in sight, and where a point of them is
    /// on the page: a text box's, an open sticky note's, a shape's or an
    /// arrow's.
    package var words: (text: TextLayer, toPage: CGAffineTransform)? {
        switch payload {
        case .text(let text): (text, .identity)
        case .sticky(let note) where !note.isFolded: note.text.map { ($0, paperToPage) }
        case .shape(let shape): shape.text.map { ($0, shapeToPage) }
        case .arrow(let arrow): arrow.text.map { ($0, arrow.wordsToPage(arrow.course.middle)) }
        default: nil
        }
    }

    /// The layer with another note in its place; nil for a layer that is none.
    package func with(_ note: StickyNote, at transform: PageSpaceTransform? = nil) -> Layer {
        Layer(id: id, transform: transform ?? self.transform, payload: .sticky(note), locked: locked, raised: raised)
    }

    /// The page point a point of the note's own paper is at, or a point of a
    /// table's own. The identity for a layer that is neither.
    package var paperToPage: CGAffineTransform {
        if table != nil { return transform.affine }
        guard let note = sticky else { return .identity }
        return CGAffineTransform(scaleX: 1 / note.width, y: 1 / note.height).concatenating(transform.affine)
    }

    /// How much larger the note is on the page than its own points.
    package var paperScale: Double {
        let affine = paperToPage
        return sqrt(abs(affine.a * affine.d - affine.b * affine.c))
    }

    /// Where a folded note's strip is: upright at the corner the open note's
    /// box has at the top left, and as wide as its paper.
    static func strip(of note: StickyNote, at transform: PageSpaceTransform) -> PageRect {
        let box = CGRect(x: 0, y: 0, width: 1, height: 1).applying(transform.affine)
        let scale = sqrt(abs(transform.determinant) / (note.width * note.height))
        return PageRect(x: box.minX, y: box.minY, width: note.width * scale, height: StickyLook.foldedHeight * scale)
    }

    /// The note placed where a hand has pulled its frame. A corner makes all
    /// of it larger or smaller; a side makes the paper longer or shorter, and
    /// leaves what is on it its size. Nil past what the format holds.
    package func stretched(to placement: PageSpaceTransform) -> Layer? {
        guard let note = sticky, !note.isFolded else { return nil }
        let was = transform.unitExtents, now = placement.unitExtents
        let across = now.width / was.width, down = now.height / was.height
        guard across.isFinite, down.isFinite, across > 0, down > 0 else { return nil }
        let isWhole = abs(across - down) <= 1e-6 * max(across, down)
        let next = isWhole ? self.with(note, at: placement) : self.with(note.with(width: note.width * across, height: note.height * down), at: placement)
        return try? next.validated()
    }

    /// The note with its paper `width` by `height`, its top left corner where
    /// it was.
    package func with(paper width: Double, _ height: Double, text: TextLayer?) -> Layer {
        guard let note = sticky else { TNPrecondition.fail("paper for layer \(id), which is no note") }
        let next = PageSpaceTransform(CGAffineTransform(scaleX: width / note.width, y: height / note.height).concatenating(transform.affine))
        return with(note.with(width: width, height: height, text: .some(text)), at: next)
    }

    /// How far the note's paper is turned on the page.
    package var paperTurn: Double {
        let affine = paperToPage
        return atan2(affine.b, affine.a)
    }

    /// The one way a note is folded up or opened: with the ink that is on it.
    /// Nil when it is so already.
    package func folded(_ isFolded: Bool, _ ink: Ink) -> (layer: Layer, ink: Ink)? {
        guard let note = sticky, note.isFolded != isFolded else { return nil }
        if isFolded {
            let (kept, tucked) = (ink.strokes.filter { $0.hold?.layer != id }, ink.strokes.filter { $0.hold?.layer == id })
            return (with(note.with(isFolded: true, tucked: Ink(strokes: tucked.map(\.filed)))), Ink(strokes: kept))
        }
        let open = with(note.with(isFolded: false, tucked: Ink()))
        return (open, Ink(strokes: ink.strokes + note.tucked.strokes.map { $0.placed(on: open.paper!) }).inOrder)
    }
}
