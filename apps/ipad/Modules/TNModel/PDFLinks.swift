import CoreGraphics
import Foundation

/// A page of a PDF a notebook holds.
package struct PDFPlace: Hashable, Sendable {
    package let asset: AssetRef
    /// From 0, as a paper and a clipping say it.
    package let page: Int

    package init(asset: AssetRef, page: Int) {
        self.asset = asset
        self.page = page
    }
}

/// Where a link that is not a link layer goes: out of the app, or to another
/// page of the PDF it is in.
package enum PageLinkTarget: Hashable, Sendable {
    case address(WebAddress)
    case pdf(PDFPlace)
}

/// A link in a PDF page: where it is and where it goes.
package struct PDFLink: Equatable, Sendable {
    /// On the PDF page as it is displayed, taken as a unit square with y
    /// down, which is what a clipping's placement and a paper's page map
    /// from. One for each line of its words, when the PDF says.
    package let areas: [CGRect]
    package let target: PageLinkTarget

    package init(areas: [CGRect], target: PageLinkTarget) {
        self.areas = areas
        self.target = target
    }
}

/// The links of every PDF on one notebook page, as the canvas is told them.
package struct PageLinks: Equatable, Sendable {
    /// The PDF page the notebook page's paper is, when it is one.
    package let paper: PDFPlace?
    /// By the PDF page they are in, the paper's and each clipping's: a
    /// clipping that is moved, cut or brought back by an undo has its links
    /// without the canvas being told again.
    package let links: [PDFPlace: [PDFLink]]

    package static let none = PageLinks(paper: nil, links: [:])

    package init(paper: PDFPlace?, links: [PDFPlace: [PDFLink]]) {
        self.paper = paper
        self.links = links
    }
}

/// A link a finger touched on a page: where it goes, and enough about where
/// it is to show that beside it and to change it.
package struct TouchedLink: Equatable, Sendable {
    package enum Origin: Equatable, Sendable {
        /// Words typed in the app.
        case words(TypedLink)
        /// A PDF's own, in `area` of one of its pages as `PDFLink` has it.
        case pdf(PDFPlace, area: CGRect)
    }

    package let target: PageLinkTarget
    package let origin: Origin
    /// Where it is on the canvas.
    package let frame: CGRect

    package init(target: PageLinkTarget, origin: Origin, frame: CGRect) {
        self.target = target
        self.origin = origin
        self.frame = frame
    }

    package func at(_ frame: CGRect) -> TouchedLink { TouchedLink(target: target, origin: origin, frame: frame) }
}

/// Linked words in a text layer: the words that open one address together,
/// counted from the first such in the text.
package struct TypedLink: Equatable, Sendable {
    package let layer: LayerID
    /// The cell they are in, for a table.
    package let cell: TableCell?
    package let stretch: Int
    package let words: String

    package init(layer: LayerID, cell: TableCell? = nil, stretch: Int, words: String) {
        self.layer = layer
        self.cell = cell
        self.stretch = stretch
        self.words = words
    }
}

/// What a finger did to a link, or chose about it.
package enum LinkTouch: Sendable, Equatable {
    /// Tapped it, held it, or picked one of these from the menu of the text
    /// it is in.
    case tap, hold, open, copy, edit
}

extension Array where Element == PDFLink {
    /// The link at `point`, on the unit square, the last drawn of two that
    /// lie over one another. One right under the finger before one it missed
    /// by no more than `reach`, across and down, and the nearest of those.
    package func link(at point: CGPoint, within reach: CGSize = .zero) -> (link: PDFLink, area: CGRect)? {
        for link in reversed() {
            if let area = link.areas.first(where: { $0.contains(point) }) { return (link, area) }
        }
        guard reach.width > 0, reach.height > 0 else { return nil }
        var nearest: (link: PDFLink, area: CGRect, distance: CGFloat)?
        for link in reversed() {
            for area in link.areas {
                let across = Swift.max(area.minX - point.x, point.x - area.maxX, 0) / reach.width
                let down = Swift.max(area.minY - point.y, point.y - area.maxY, 0) / reach.height
                let distance = hypot(across, down)
                if distance <= 1, distance < nearest?.distance ?? .infinity { nearest = (link, area, distance) }
            }
        }
        return nearest.map { ($0.link, $0.area) }
    }
}

extension PageGeometry {
    /// What takes the unit square that asset paper fills to where it lies on
    /// the page: across the upright page, then round with it.
    package var paperPlacement: PageSpaceTransform {
        let laid = PageSpaceTransform(a: upright.width, b: 0, c: 0, d: upright.height, tx: 0, ty: 0)
        guard let rotation else { return laid }
        return laid.concatenating(rotation.transform(width: upright.width, height: upright.height))
    }
}

/// One line of a PDF's outline.
package struct PDFOutlineEntry: Equatable, Sendable {
    /// As the PDF has it, on one line. Empty when it has none.
    package let title: String
    /// How far in it is: 0 for the outermost.
    package let depth: Int
    /// The page it goes to, from 0; nil when the PDF names none it has.
    package let page: Int?

    package init(title: String, depth: Int, page: Int?) {
        self.title = title
        self.depth = depth
        self.page = page
    }
}
