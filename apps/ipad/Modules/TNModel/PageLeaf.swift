import CoreGraphics
import Foundation
import TNCore

/// A page of paper lying on a board (`Docs/Contract.md`, *A page on a board is
/// a sheet of its paper*): the page's own size, upright, and what was under its
/// ink. What was on the page lies over it, as things of the board's own.
package struct PageLeaf: Sendable, Hashable {
    package let width: Double
    package let height: Double
    /// Always a drawn one. A photo or a PDF page is what a blank one prints.
    package let paper: PageTemplate

    package init(width: Double, height: Double, paper: PageTemplate) {
        self.width = width
        self.height = height
        self.paper = paper
    }

    /// The paper under a page. Dark paper is white by day and night paper by
    /// night, as the board round it is: the ink on it is drawn as the board's.
    package init(_ record: PageRecord) {
        let upright = record.geometry.upright
        let paper: PageTemplate = switch record.paper.byDay {
        case .drawn(let template): template
        case .image(let asset): PageTemplate.blank.with(artwork: TemplateArtwork(asset: asset, keepsColors: true))
        case .pdf(let asset, let index): PageTemplate.blank.with(artwork: TemplateArtwork(asset: asset, sourcePageIndex: index, keepsColors: true))
        }
        self.init(width: upright.width, height: upright.height, paper: paper)
    }

    package var geometry: PageGeometry { PageGeometry(width: width, height: height) }

    package var isValid: Bool { geometry.isWithinBounds }

    package func with(asset: AssetRef) -> PageLeaf {
        guard let artwork = paper.artwork else { return self }
        return PageLeaf(
            width: width, height: height,
            paper: paper.with(artwork: TemplateArtwork(asset: asset, sourcePageIndex: artwork.sourcePageIndex, keepsColors: artwork.keepsColors))
        )
    }

    /// The paper as a board of `appearance` shows it. The ink on it is the
    /// board's, so by night all of it is dark: a color a person mixed is
    /// darkened as a sticky note's is, and what is printed on it is turned
    /// over.
    package func paper(on appearance: PageAppearance) -> PageTemplate {
        guard appearance.isDark else { return paper }
        var night = paper
        if case .custom(let color) = paper.color { night = night.with(color: .custom(StickyLook.paper(color, on: appearance))) }
        if let artwork = paper.artwork, artwork.keepsColors {
            night = night.with(artwork: TemplateArtwork(asset: artwork.asset, sourcePageIndex: artwork.sourcePageIndex))
        }
        return night
    }
}

extension PageLeaf: Codable {
    private enum Key: String, CodingKey { case size, paper }

    package init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: Key.self)
        let size = try values.decode([Double].self, forKey: .size)
        guard size.count == 2 else {
            throw DecodingError.dataCorruptedError(forKey: .size, in: values, debugDescription: "a page of \(size)")
        }
        self.init(width: size[0], height: size[1], paper: try values.decode(PageTemplate.self, forKey: .paper))
    }

    package func encode(to encoder: any Encoder) throws {
        var values = encoder.container(keyedBy: Key.self)
        try values.encode([width, height], forKey: .size)
        try values.encode(paper, forKey: .paper)
    }
}

/// How a page on a board stands off it, in the page's own points.
package enum LeafLook {
    package static let shadows: [(drop: Double, blur: Double, opacity: Double)] = [(1, 3, 0.10), (6, 18, 0.10)]
    /// How round the corners are: paper on a desk, and not a card.
    package static let radius = 6.0
    /// How far past the paper they reach.
    package static let reach = 26.0
    /// The line round it, all there is to tell night paper from a night board.
    package static func edge(on appearance: PageAppearance) -> RGBA8 {
        appearance.isDark ? RGBA8(red: 0xFF, green: 0xFF, blue: 0xFF, alpha: 0x30) : RGBA8(red: 0, green: 0, blue: 0, alpha: 0x1C)
    }
}

extension Layer {
    package var leaf: PageLeaf? { if case .leaf(let leaf) = payload { leaf } else { nil } }

    /// The page point a point of the sheet is at. The identity for a layer
    /// that is none.
    package var leafToPage: CGAffineTransform {
        guard let leaf else { return .identity }
        return CGAffineTransform(scaleX: 1 / leaf.width, y: 1 / leaf.height).concatenating(transform.affine)
    }
}

extension LayerPayload {
    /// The same naming `asset` in place of the one it names; itself for one
    /// that names none.
    package func naming(_ asset: AssetRef) -> LayerPayload {
        switch self {
        case .image(let image): .image(image.with(asset: asset))
        case .pdf(let pdf): .pdf(PDFLayer(asset: asset, sourcePageIndex: pdf.sourcePageIndex, sourceExtent: pdf.sourceExtent))
        case .leaf(let leaf): .leaf(leaf.with(asset: asset))
        case .link, .text, .note, .tape, .sticky, .shape, .arrow, .table: self
        }
    }
}

extension [Layer] {
    /// Whether a page among the layers `moved`, which were as `before` has
    /// them, has come to lie on anything that is in neither them nor `strokes`.
    /// What it was over or under already keeps its place.
    package func isCovering(with moved: Set<LayerID>, from before: [Layer], _ ink: Ink, besides strokes: Set<StrokeID>) -> Bool {
        func box(_ layer: Layer) -> CGRect { CGRect(x: 0, y: 0, width: 1, height: 1).applying(layer.placement.affine) }
        let was = Dictionary(before.lazy.filter { $0.leaf != nil && moved.contains($0.id) }.map { ($0.id, box($0)) }) { first, _ in first }
        guard !was.isEmpty else { return false }
        let leaves = compactMap { layer in was[layer.id].map { (from: $0, to: box(layer)) } }
        func isUnder(_ box: CGRect) -> Bool { leaves.contains { $0.to.intersects(box) && !$0.from.intersects(box) } }
        return contains { !moved.contains($0.id) && isUnder(box($0)) }
            || ink.strokes.contains { stroke in
                !strokes.contains(stroke.id) && !(stroke.hold.map { moved.contains($0.layer) } ?? false) && isUnder(stroke.bounds)
            }
    }

    /// What goes with the page at `position` when it is taken up: every stroke
    /// and layer over it with its middle on it, but for what is on another
    /// page lying over it there. One that is locked stays where it is, and what
    /// is written on a sticky note goes with the note.
    package func contents(ofLeafAt position: Int, _ ink: Ink) -> (strokes: Set<StrokeID>, layers: [LayerID]) {
        let page = self[position], over = self[(position + 1)...]
        let others = over.enumerated().filter { $0.element.leaf != nil }.map { (at: position + 1 + $0.offset, layer: $0.element) }
        /// `at` is where in the stack it is, or nil for ink, which `raised` places.
        func isOn(_ middle: CGPoint, beneath: (Layer, Int) -> Bool) -> Bool {
            let point = PagePoint(x: middle.x, y: middle.y)
            guard page.transform.contains(point) else { return false }
            return !others.contains { beneath($0.layer, $0.at) && $0.layer.transform.contains(point) }
        }
        var taken: [LayerID] = []
        for (offset, layer) in over.enumerated() where layer.leaf == nil && !layer.locked {
            let at = position + 1 + offset, middle = layer.placement.apply(x: 0.5, y: 0.5)
            if isOn(CGPoint(x: middle.x, y: middle.y), beneath: { $1 < at }) { taken.append(layer.id) }
        }
        let notes = Set(filter(\.holdsInk).map(\.id))
        let own = page.raised ?? .min
        let strokes = ink.strokes.lazy.filter { stroke in
            guard stroke.order >= own, !(stroke.hold.map { notes.contains($0.layer) } ?? false) else { return false }
            let bounds = stroke.bounds
            return isOn(CGPoint(x: bounds.midX, y: bounds.midY)) { other, _ in (other.raised ?? .min) <= stroke.order }
        }
        return (Set(strokes.map(\.id)), taken)
    }
}
