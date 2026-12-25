import CoreGraphics
import Foundation
import PDFKit
import TNModel
import TNRender

/// The text a PDF page carries, line by line, through PDFKit: the one use
/// the app has for it. Off the main actor, and one document at a time.
///
/// Cache: the document read last. Owner: this actor. Bound: one document,
/// whose bytes are mapped. Evictor: the next PDF read.
actor PDFWords: PDFTextReading {
    private var open: (asset: AssetRef, document: PDFDocument)?

    func lines(ofPage index: Int, in data: Data, asset: AssetRef, filling geometry: PageGeometry) -> [PageLine] {
        guard let page = page(index, in: data, asset: asset) else { return [] }
        return Self.lines(of: page, filling: geometry).map(\.line)
    }

    func place(of range: Range<Int>, in line: PageLine, ofPage index: Int, in data: Data, asset: AssetRef, filling geometry: PageGeometry) -> ClosedRange<Double>? {
        guard let page = page(index, in: data, asset: asset), let drawn = page.pageRef else { return nil }
        // The index keeps a line in whole points and its spaces as one, so
        // the line is the one with its words nearest to where it was.
        let words = line.text.split(separator: " ")
        let same = Self.lines(of: page, filling: geometry).filter { $0.line.text.split(whereSeparator: \.isWhitespace) == words }
        guard let found = same.min(by: { abs($0.line.region.y - line.region.y) < abs($1.line.region.y - line.region.y) }),
              found.selection.numberOfTextRanges(on: page) == 1, words.indices.contains(range.lowerBound), range.upperBound <= words.count, !range.isEmpty
        else { return nil }
        let text = found.line.text, start = found.selection.range(at: 0, on: page).location
        let parts = text.split(whereSeparator: \.isWhitespace)[range]
        let stretch = NSRange(parts.first!.startIndex..<parts.last!.endIndex, in: text)
        guard let shown = page.selection(for: NSRange(location: start + stretch.location, length: stretch.length)),
              let place = PDFSource.region(of: shown.bounds(for: page), on: drawn, filling: geometry), place.width > 0
        else { return nil }
        return place.x...(place.x + place.width)
    }

    private func page(_ index: Int, in data: Data, asset: AssetRef) -> PDFPage? {
        if open?.asset != asset { open = PDFDocument(data: data).map { (asset, $0) } }
        guard let document = open?.document, index >= 0, index < document.pageCount else { return nil }
        return document.page(at: index)
    }

    private static func lines(of page: PDFPage, filling geometry: PageGeometry) -> [(line: PageLine, selection: PDFSelection)] {
        guard let drawn = page.pageRef, let words = page.selection(for: page.bounds(for: .cropBox)) else { return [] }
        return words.selectionsByLine().compactMap { line in
            guard let text = line.string, let region = PDFSource.region(of: line.bounds(for: page), on: drawn, filling: geometry) else { return nil }
            return (PageLine(text: text, region: region, kind: .pdf), line)
        }
    }
}

extension PDFWords {
    /// The words printed in `area` of a page, which is in the page as it is
    /// displayed, taken as a unit square: what a link there looks like. The
    /// document is opened for this and let go.
    static func words(in area: CGRect, ofPage index: Int, of data: Data) async -> String? {
        guard let document = PDFDocument(data: data), index >= 0, index < document.pageCount, let page = document.page(at: index),
              let drawn = page.pageRef, let place = PDFSource.place(of: area, on: drawn)
        else { return nil }
        // Off its edges, which can touch the lines above and below.
        return page.selection(for: place.insetBy(dx: 1, dy: place.height / 5))?.string
    }
}
