import CoreGraphics
import Foundation
import TNFormat
import TNModel

/// The links of an exported PDF, written as the PDF's own: what opens on a
/// page here opens in the file.
///
/// Typed words go to their address, a link layer to its page when that is in
/// the export, and what a PDF brought with it to where it went, an inside
/// jump to the page that has its place now. A link whose page was left out
/// is drawn and goes nowhere. One under something opaque is left out, as a
/// finger could not reach it here. The PDF of a PowerPoint deck or a Word
/// document is marked the same way (`PDFBinder`).
struct PDFExportLinks {
    enum Target: Equatable {
        case address(WebAddress)
        /// A page of the export, from 0.
        case page(Int)
    }

    private let pages: [PageID: Int]
    private let places: [PDFPlace: Int]
    private let guide = PDFGuide()
    private let assets: any AssetReading

    /// `records`: every page of the export, in order. Nil when there are
    /// none, for a document that is not a notebook's.
    init?(_ records: [PageRecord], assets: any AssetReading) {
        guard !records.isEmpty else { return nil }
        self.assets = assets
        pages = Dictionary(records.enumerated().map { ($1.id, $0) }) { first, _ in first }
        places = Dictionary(records.enumerated().compactMap { index, record in
            if case .pdf(let asset, let page) = record.paper { (PDFPlace(asset: asset, page: page), index) } else { nil }
        }) { first, _ in first }
    }

    private static func name(of page: Int) -> CFString { "page-\(page + 1)" as CFString }

    /// Marks page `index`, which `context` is on, with its links and as a
    /// place to go to. A PDF's rectangles are from the page's foot, in its
    /// own points, whatever the context's transform is.
    static func mark(_ links: [(CGRect, Target)], _ geometry: PageGeometry, page index: Int, in context: CGContext) {
        context.addDestination(name(of: index), at: CGPoint(x: 0, y: geometry.height))
        for (area, target) in links {
            let rect = CGRect(x: area.minX, y: geometry.height - area.maxY, width: area.width, height: area.height)
            switch target {
            case .address(let address): context.setURL(address.url as CFURL, for: rect)
            case .page(let page): context.setDestination(name(of: page), for: rect)
            }
        }
    }

    /// The links of one page, each with its place on it.
    func links(_ geometry: PageGeometry, paper: Paper?, layers: [Layer]) async -> [(CGRect, Target)] {
        var found: [(CGRect, Target)] = []
        func add(_ area: CGRect, _ target: Target?, under above: ArraySlice<Layer>) {
            let middle = PagePoint(x: area.midX, y: area.midY)
            guard let target, !above.contains(where: { $0.placement.contains(middle) }) else { return }
            found.append((area.intersection(geometry.rect), target))
        }
        if case .pdf(let asset, let page)? = paper {
            for (area, target) in await links(of: PDFPlace(asset: asset, page: page), at: geometry.paperPlacement) { add(area, target, under: layers[...]) }
        }
        for (index, layer) in layers.enumerated() {
            let above = layers[(index + 1)...]
            switch layer.payload {
            case .text, .sticky, .shape, .arrow, .table:
                for words in layer.passages {
                    for link in TextTypesetting.links(in: words.text, of: layer.id) { add(link.frame.applying(words.toPage), .address(link.address), under: above) }
                }
            case .link(let link):
                guard case .internalPage(let page) = link.target else { continue }
                add(CGRect(x: 0, y: 0, width: 1, height: 1).applying(layer.placement.affine), pages[page].map(Target.page), under: above)
            case .pdf(let clipping):
                let place = PDFPlace(asset: clipping.asset, page: clipping.sourcePageIndex)
                for (area, target) in await links(of: place, at: layer.placement) { add(area, target, under: above) }
            case .image, .note, .tape, .leaf: break
            }
        }
        return found.filter { !$0.0.isNull && !$0.0.isEmpty }
    }

    private func links(of place: PDFPlace, at placement: PageSpaceTransform) async -> [(CGRect, Target?)] {
        let assets = assets
        let own = await guide.links(of: place.asset, on: [place.page]) { try? await assets.readAsset(place.asset) }[place] ?? []
        return own.flatMap { link in
            let target: Target? = switch link.target {
            case .address(let address): .address(address)
            case .pdf(let to): places[to].map(Target.page)
            }
            return link.areas.map { ($0.applying(placement.affine), target) }
        }
    }
}
