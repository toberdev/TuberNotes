import CoreGraphics
import Foundation
import TNCore

/// What one of a person's saved elements holds (`Docs/Contract.md`, *An
/// element is a copy to put down again*): layers and ink as a page holds them,
/// on nothing, the box round them at the origin.
package struct ElementDrawing: Sendable, Equatable {
    package let ink: Ink
    package let layers: [Layer]

    package init(ink: Ink, layers: [Layer]) {
        self.ink = ink
        self.layers = layers
    }

    /// A copy of part of a page or a board, `scale` times as large, as it
    /// looks by itself: an arrow is let go by a shape that is not in it, and a
    /// link to a page of `notebook` says which notebook that is in. Nil when
    /// there is nothing in it, or it can't be made that size.
    package init?(_ ink: Ink, _ layers: [Layer], from notebook: NotebookID, scale: Double) {
        let ids = Dictionary(uniqueKeysWithValues: layers.map { ($0.id, $0.id) })
        let alone = layers.map { layer -> Layer in
            guard case .link(let link) = layer.payload, case .internalPage(let page) = link.target else { return layer.joined(to: ids) }
            return Layer(id: layer.id, transform: layer.transform, payload: .link(link.with(target: .externalPage(notebook: notebook, page: page))), raised: layer.raised)
        }
        let box = Self.box(round: ink, alone)
        guard !box.isNull, let there = ElementDrawing(ink: ink, layers: alone).moved(by: CGAffineTransform(
            a: scale, b: 0, c: 0, d: scale, tx: -box.minX * scale, ty: -box.minY * scale
        )) else { return nil }
        self = there
    }

    package static func box(round ink: Ink, _ layers: [Layer]) -> CGRect {
        layers.reduce(ink.bounds) { box, layer in
            [(0.0, 0.0), (1.0, 0.0), (1.0, 1.0), (0.0, 1.0)].reduce(box) { box, corner in
                let at = layer.placement.apply(x: corner.0, y: corner.1)
                return box.union(CGRect(x: at.x, y: at.y, width: 0, height: 0))
            }
        }
    }

    package var box: CGRect { Self.box(round: ink, layers) }

    /// Nil past what a stroke or a layer can hold. Ink on a note goes with the
    /// note. Its ink is in the order it is read back in, so a drawing is the
    /// same before it is saved as after.
    package func moved(by move: CGAffineTransform) -> ElementDrawing? {
        let carried = layers.compactMap { $0.moved(by: PageSpaceTransform(move)) }
        let loose = ink.strokes.filter { $0.hold == nil }.compactMap { $0.transformed(by: move) }
        let onNotes = ink.strokes.filter { $0.hold != nil }
        guard carried.count == layers.count, loose.count + onNotes.count == ink.strokes.count else { return nil }
        let settled = Ink(strokes: loose + onNotes).settled(on: carried), filed = settled.filed(among: carried)
        let whole = Ink.gathered(own: filed.own, held: filed.held, carried, tasks: settled.tasks(among: carried))
        return ElementDrawing(ink: whole.ink, layers: whole.layers)
    }

    /// The words written on it, which it is called by until it is named.
    package var words: String? {
        layers.lazy.compactMap { layer -> String? in
            if case .text(let text) = layer.payload { return text.string }
            if let table = layer.table { return table.typed }
            return layer.words?.text.string
        }.map { $0.split(whereSeparator: \.isWhitespace).prefix(4).joined(separator: " ") }.first { !$0.isEmpty }
    }
}
