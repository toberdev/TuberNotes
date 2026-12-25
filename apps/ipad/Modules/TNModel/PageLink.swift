import CoreGraphics
import Foundation

/// How a link to a page looks, in one place for the renderer and for what a
/// tap and the selection's frame find (`Docs/Contract.md`, *Links and tabs*):
/// a small label that says where it goes, at half the height of the rect it
/// was given and from its leading edge, as wide as its words.
package enum LinkLook {
    /// How much of the rect's height the label is.
    package static let share = 0.5
    /// The least rect a new link has.
    package static let room = (width: 160.0, height: 44.0)
    /// The label's own size, which every one is drawn at and scaled from: type
    /// is not as wide for its height at one size as it is at another, so words
    /// measured at any other would be cut, or leave a gap.
    package static let height = 22.0
    /// The longest label on a board, of its height: half a page's width on
    /// one the size of a page. On a page it is half the page.
    package static let longest = 14.0

    // Of the label's own height.
    package static let mark = 13.0 / height, lead = 6.0 / height, gap = 3.5 / height, trail = 8.0 / height
    /// What is behind the words, little enough to read what is under it.
    package static let wash: CGFloat = 0.13

    package static let style = TextStyle(font: .system, size: 12.5, bold: false, italic: false, underline: false, color: TextStyle.linkBlue)

    /// Two links of a chain, `size` across, from its top left `corner`.
    package static func chain(at corner: CGPoint, size: CGFloat) -> CGPath {
        let path = CGMutablePath(), fit = CGAffineTransform(translationX: corner.x, y: corner.y).scaledBy(x: size / 24, y: size / 24)
        for half in [CGAffineTransform.identity, CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: 24, ty: 24)] {
            let turn = half.concatenating(fit)
            path.move(to: CGPoint(x: 10.6, y: 13.4), transform: turn)
            path.addArc(center: CGPoint(x: 13.35, y: 10.635), radius: 3.9, startAngle: 2.353, endAngle: 0.788, clockwise: true, transform: turn)
            path.addLine(to: CGPoint(x: 19, y: 10.5), transform: turn)
            path.addArc(center: CGPoint(x: 16.25, y: 7.75), radius: 3.889, startAngle: .pi / 4, endAngle: -3 * .pi / 4, clockwise: true, transform: turn)
            path.addLine(to: CGPoint(x: 12.2, y: 6.3), transform: turn)
        }
        return path
    }
}

/// What a link says, how wide that is for each point of its height, and the
/// page it is on.
package struct LinkLabel: Sendable, Equatable {
    package let words: String
    package let width: Double
    /// How wide the page is, or nil for a board, which has no edge near.
    package let page: Double?

    /// Before anything has said where the link goes.
    package static let unnamed = LinkLabel("Link", on: .board)

    package init(_ words: String, on geometry: PageGeometry) {
        self.words = words
        page = geometry.isBoard ? nil : geometry.width
        width = TextTypesetting.width(of: words, in: LinkLook.style) / LinkLook.height + LinkLook.lead + LinkLook.mark + LinkLook.gap + LinkLook.trail
    }
}

extension LinkLayer {
    /// Where the label is drawn: what is seen, tapped and framed of the link.
    /// Past the end of a rect too short for its words, as far as half the page
    /// lets it, and back from the page's edge.
    package var shown: PageRect {
        let height = rect.height * LinkLook.share, longest = label.page.map { $0 / 2 } ?? height * LinkLook.longest
        let width = min(height * label.width, max(rect.width, longest))
        let x = label.page.map { min(rect.x, max(0, $0 - width)) } ?? rect.x
        return PageRect(x: x, y: rect.y + (rect.height - height) / 2, width: width, height: height)
    }

    /// The same link with its rect beginning where the label is seen to.
    package var settled: LinkLayer { with(rect: rect.moved(to: PagePoint(x: shown.x, y: rect.y))) }

    /// The rect that has its label's corner at `corner`.
    package func moved(showing corner: PagePoint) -> LinkLayer {
        with(rect: rect.moved(to: PagePoint(x: corner.x, y: corner.y - (shown.y - rect.y))))
    }

    package func with(rect: PageRect) -> LinkLayer { LinkLayer(rect: rect, target: target, label: label) }
    package func with(target: LinkTarget) -> LinkLayer { LinkLayer(rect: rect, target: target) }
    package func with(label: LinkLabel) -> LinkLayer { LinkLayer(rect: rect, target: target, label: label) }
}

extension Layer {
    /// As it is kept: a link without what it says.
    package var unnamed: Layer {
        guard case .link(let link) = payload else { return self }
        return Layer(id: id, transform: transform, payload: .link(link.with(target: link.target)), locked: locked, raised: raised)
    }
}

extension [Layer] {
    /// The layers of a page of `geometry` with each link saying what `words`
    /// has for where it goes.
    package func naming(on geometry: PageGeometry, _ words: (LinkTarget) -> String) -> [Layer] {
        guard contains(where: { $0.payload.kind == .link }) else { return self }
        return map { layer in
            guard case .link(let link) = layer.payload else { return layer }
            return Layer(
                id: layer.id, transform: layer.transform, payload: .link(link.with(label: LinkLabel(words(link.target), on: geometry))),
                locked: layer.locked, raised: layer.raised
            )
        }
    }
}

extension LinkTarget {
    /// Where a link in the notebook of `index` goes, in the words it says on
    /// the page. `names` has the notebooks this iPad knows.
    package func words(in index: NotebookIndex, names: [NotebookID: String]) -> String {
        switch self {
        case .internalPage(let page):
            if let position = index.pages.firstIndex(where: { $0.id == page }) { return "Page \(position + 1)" }
            return index.trash.contains { $0.id == page } ? "Deleted page" : "Missing page"
        case .externalPage(let notebook, _):
            return names[notebook] ?? "Another notebook"
        }
    }
}
