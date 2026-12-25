import CoreGraphics
import Foundation

/// How far a page has been rotated from the way its paper lies upright, in
/// quarter turns clockwise. No case for none: an unrotated page has no
/// rotation, in memory as in its record (`Docs/Contract.md`, *A page is
/// rotated whole, by quarter turns*).
package enum PageRotation: Int, Codable, Sendable, CaseIterable {
    case clockwise = 90
    case half = 180
    case counterclockwise = 270

    /// A rotation of `degrees` clockwise, `nil` when that comes round to
    /// none.
    private static func turned(_ degrees: Int) -> PageRotation? { PageRotation(rawValue: degrees % 360) }

    /// This one and then `next`: `nil` when the two come round to upright.
    package func then(_ next: PageRotation) -> PageRotation? { Self.turned(rawValue + next.rawValue) }

    package var inverse: PageRotation {
        switch self {
        case .clockwise: .counterclockwise
        case .half: .half
        case .counterclockwise: .clockwise
        }
    }

    /// Whether a page rotated so is as wide as it was tall.
    package var swapsEdges: Bool { self != .half }

    /// What takes a point of a page `width` by `height` to where it lies
    /// once the page is rotated. The corner that comes to the top left is
    /// the new origin, and y runs down, so every number is whole when the
    /// edges are.
    package func transform(width: Double, height: Double) -> PageSpaceTransform {
        switch self {
        case .clockwise: PageSpaceTransform(a: 0, b: 1, c: -1, d: 0, tx: height, ty: 0)
        case .half: PageSpaceTransform(a: -1, b: 0, c: 0, d: -1, tx: width, ty: height)
        case .counterclockwise: PageSpaceTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: width)
        }
    }
}

extension Layer {
    /// The layer on a page that has been rotated, `move` being where the
    /// rotation takes a point (`PageRotation.transform`) and `page` the page
    /// after it. An image, a PDF clipping, tape, a sticky note, a shape, an arrow, a sheet or a table goes
    /// round with the page. A text
    /// box, a link and a note are upright rects and stay so: the middle goes
    /// where the page takes it, and one that would cross an edge is moved in
    /// from it. What a note points at goes round with the rest. Nil for a
    /// placement past what the format holds.
    package func rotated(by move: PageSpaceTransform, onto page: PageGeometry) -> Layer? {
        guard let moved = moved(by: move) else { return nil }
        func inside(_ rect: PageRect) -> PageRect {
            func along(_ start: Double, _ size: Double, _ edge: Double) -> Double {
                size <= edge ? min(max(start, 0), edge - size) : (edge - size) / 2
            }
            return PageRect(x: along(rect.x, rect.width, page.width), y: along(rect.y, rect.height, page.height), width: rect.width, height: rect.height)
        }
        let payload: LayerPayload = switch moved.payload {
        case .image, .pdf, .tape, .sticky, .shape, .arrow, .leaf, .table: moved.payload
        case .text(let text): .text(text.with(rect: inside(text.rect)))
        case .link(let link): .link(LinkLayer(rect: inside(link.rect), target: link.target))
        case .note(let note): .note(NoteLayer(rect: inside(note.rect), anchor: note.anchor.rotated(by: move), text: note.text))
        }
        return Layer(id: id, transform: moved.transform, payload: payload, locked: locked, raised: raised)
    }
}

extension PageRect {
    /// The rect a quarter turn takes this one to, which is upright again.
    package func rotated(by move: PageSpaceTransform) -> PageRect {
        let rect = CGRect(x: x, y: y, width: width, height: height).applying(move.affine)
        return PageRect(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height)
    }
}
