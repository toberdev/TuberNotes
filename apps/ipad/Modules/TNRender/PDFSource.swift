import CoreGraphics
import Foundation
import TNFormat
import TNModel

/// A PDF opened with `CGPDFDocument`, never PDFKit: a page count and a page
/// box do not need a document view stack.
package struct PDFSource: @unchecked Sendable {
    private let document: CGPDFDocument

    package init?(data: Data) {
        guard let provider = CGDataProvider(data: data as CFData), let document = CGPDFDocument(provider) else { return nil }
        self.document = document
    }

    package var pageCount: Int { document.numberOfPages }

    /// A page of ours for each of its pages, at its size and with it as its
    /// paper, once `asset` is what these bytes are kept as. A page with no
    /// box or outside the bounds refuses them all, naming it: a worksheet
    /// handed in a page short is worse than a refusal.
    package func records(on asset: AssetRef) throws(FormatFault) -> [PageRecord] {
        var records: [PageRecord] = []
        for index in 0..<pageCount {
            guard let page = page(at: index), let extent = Self.displayExtent(of: page) else {
                throw .invalidWrite("PDF page \(index + 1) has no page box")
            }
            let geometry = PageGeometry(width: extent.width, height: extent.height)
            guard geometry.isWithinBounds else { throw .invalidWrite("PDF page \(index + 1) is outside the page bounds") }
            records.append(PageRecord(id: PageID(), geometry: geometry, paper: .pdf(asset, sourcePageIndex: index)))
        }
        return records
    }

    /// Zero-based, as every durable index is.
    package func page(at index: Int) -> CGPDFPage? {
        guard index >= 0, index < document.numberOfPages else { return nil }
        return document.page(at: index + 1)
    }

    /// The displayed source rectangle: crop box, else media box, with the
    /// page's rotation normalized. Recorded at import as `sourceExtent` and
    /// re-derived at render; disagreement refuses the layer.
    package static func displayExtent(of page: CGPDFPage) -> SourceExtent? {
        var box = page.getBoxRect(.cropBox)
        if box.isNull || box.isEmpty { box = page.getBoxRect(.mediaBox) }
        guard !box.isNull, !box.isEmpty else { return nil }
        let rotation = ((Int(page.rotationAngle) % 360) + 360) % 360
        let rotated = rotation == 90 || rotation == 270
        return SourceExtent(
            x: box.minX, y: box.minY,
            width: rotated ? box.height : box.width,
            height: rotated ? box.width : box.height,
            rotation: rotation
        )
    }

    /// Where `rect`, in the PDF page's own space, lies on a notebook page the
    /// PDF fills: through the transform `draw` uses, so the words read off a
    /// page and the page as it is drawn cannot disagree about a place.
    package static func region(of rect: CGRect, on page: CGPDFPage, filling geometry: PageGeometry) -> PageRect? {
        guard let extent = displayExtent(of: page) else { return nil }
        let target = CGRect(x: 0, y: 0, width: extent.width, height: extent.height)
        let shown = rect.applying(page.getDrawingTransform(.cropBox, rect: target, rotate: 0, preserveAspectRatio: true))
        let across = geometry.width / extent.width, down = geometry.height / extent.height
        return PageRect(
            x: shown.minX * across, y: (extent.height - shown.maxY) * down,
            width: shown.width * across, height: shown.height * down
        )
    }

    /// The other way round: where `area` of the page as it is displayed,
    /// taken as a unit square, is in the PDF page's own space.
    package static func place(of area: CGRect, on page: CGPDFPage) -> CGRect? {
        guard let extent = displayExtent(of: page) else { return nil }
        let target = CGRect(x: 0, y: 0, width: extent.width, height: extent.height)
        let drawing = page.getDrawingTransform(.cropBox, rect: target, rotate: 0, preserveAspectRatio: true)
        guard abs(drawing.a * drawing.d - drawing.b * drawing.c) > 1e-9 else { return nil }
        return CGRect(
            x: area.minX * extent.width, y: (1 - area.maxY) * extent.height, width: area.width * extent.width, height: area.height * extent.height
        ).applying(drawing.inverted())
    }

    /// Draws the page into a context whose current transform maps the
    /// unit square to the page's placement, upright and y-down, with what
    /// someone put on it in another app (`PDFNotes`).
    package static func draw(_ page: CGPDFPage, extent: SourceExtent, in context: CGContext) {
        context.saveGState()
        // The unit square is the displayed extent; PDF space is y-up.
        context.scaleBy(x: 1 / extent.width, y: 1 / extent.height)
        context.translateBy(x: 0, y: extent.height)
        context.scaleBy(x: 1, y: -1)
        let target = CGRect(x: 0, y: 0, width: extent.width, height: extent.height)
        context.concatenate(page.getDrawingTransform(.cropBox, rect: target, rotate: 0, preserveAspectRatio: true))
        context.drawPDFPage(page)
        PDFNotes.draw(on: page, in: context)
        context.restoreGState()
    }

    /// One page as a PDF of its own, upright and with nothing outside its
    /// box, and how large it is. Nil for a page with no box.
    package func single(page index: Int) -> (data: Data, geometry: PageGeometry)? {
        guard let page = page(at: index), let extent = Self.displayExtent(of: page) else { return nil }
        let output = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: extent.width, height: extent.height)
        guard let consumer = CGDataConsumer(data: output), let context = CGContext(consumer: consumer, mediaBox: &box, nil) else { return nil }
        context.beginPage(mediaBox: &box)
        context.translateBy(x: 0, y: box.height)
        context.scaleBy(x: box.width, y: -box.height)
        Self.draw(page, extent: extent, in: context)
        context.endPage()
        context.closePDF()
        return (output as Data, PageGeometry(width: extent.width, height: extent.height))
    }
}
