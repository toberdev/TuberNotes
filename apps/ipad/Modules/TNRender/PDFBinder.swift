import CoreGraphics
import Foundation
import TNFormat
import TNModel

/// A PDF put together a page at a time from PDFs of one page, and written as
/// it is made, so that one of hundreds of slides is never in memory.
/// Everything on a page stays what it was: words, shapes and pictures.
///
/// Drawing a page into another PDF leaves its links behind, so they are
/// written again as the new file's own: one to an address as it was, and one
/// to another page of the same document to where that page is now. An actor,
/// so that a page of big pictures is written away from the main one.
package actor PDFBinder {
    private let context: CGContext
    private let output: Output
    private let pageCount: Int
    private var made = 0

    /// Nil when Core Graphics cannot write a PDF at all.
    package init?(to sink: ByteSink, pageCount: Int) {
        let output = Output(sink)
        var callbacks = CGDataConsumerCallbacks(
            putBytes: { output, bytes, count in Unmanaged<Output>.fromOpaque(output!).takeUnretainedValue().put(UnsafeRawBufferPointer(start: bytes, count: count)) },
            releaseConsumer: { Unmanaged<Output>.fromOpaque($0!).release() }
        )
        guard let consumer = CGDataConsumer(info: Unmanaged.passRetained(output).toOpaque(), cbks: &callbacks),
              let context = CGContext(consumer: consumer, mediaBox: nil, nil) else { return nil }
        self.output = output
        self.context = context
        self.pageCount = pageCount
    }

    /// Adds the one page of `data`, at its own size. `page` is which page of
    /// this file an address that is not a web one goes to, from 0. False when
    /// `data` is not a PDF of one page.
    package func add(_ data: Data, page: @Sendable (String) -> Int?) throws -> Bool {
        guard let source = PDFSource(data: data), source.pageCount == 1, let sheet = source.page(at: 0) else { return false }
        var box = sheet.getBoxRect(.mediaBox)
        context.beginPage(mediaBox: &box)
        context.drawPDFPage(sheet)
        let links = PDFGuide.addresses(on: sheet).compactMap { area, address -> (CGRect, PDFExportLinks.Target)? in
            if let address = WebAddress(address) { return (area, .address(address)) }
            return page(address).flatMap { $0 < pageCount ? (area, .page($0)) : nil }
        }
        PDFExportLinks.mark(links, PageGeometry(width: box.width, height: box.height), page: made, in: context)
        context.endPage()
        made += 1
        if let fault = output.fault { throw fault }
        return true
    }

    /// The file is whole. Nothing is added after it.
    package func finish() throws {
        context.closePDF()
        if let fault = output.fault { throw fault }
    }

    /// How many different pictures the one page of `data` draws.
    package static func pictureCount(in data: Data) -> Int {
        guard let page = PDFSource(data: data)?.page(at: 0) else { return 0 }
        // What a page says is there no longer than the page is.
        return withExtendedLifetime(page) { page.dictionary?.dictionary("Resources").map { pictureCount(in: $0, depth: 0) } ?? 0 }
    }

    /// Those named in `resources`, and in the drawings and the patterns named
    /// there, which can name more.
    private static func pictureCount(in resources: CGPDFDictionaryRef, depth: Int) -> Int {
        guard depth < 8 else { return 0 }
        var count = 0
        for kind in ["XObject", "Pattern"] {
            guard let named = resources.dictionary(kind) else { continue }
            CGPDFDictionaryApplyBlock(named, { _, object, _ in
                var stream: CGPDFStreamRef?
                guard CGPDFObjectGetValue(object, .stream, &stream), let stream, let says = CGPDFStreamGetDictionary(stream) else { return true }
                if says.name("Subtype") == "Image" { count += 1 } else if let inside = says.dictionary("Resources") { count += pictureCount(in: inside, depth: depth + 1) }
                return true
            }, nil)
        }
        return count
    }

    private final class Output {
        private let sink: ByteSink
        /// The first write that failed. Core Graphics goes on without saying.
        private(set) var fault: (any Error)?

        init(_ sink: ByteSink) { self.sink = sink }

        func put(_ bytes: UnsafeRawBufferPointer) -> Int {
            guard fault == nil else { return 0 }
            do { try sink.append(Data(bytes)) } catch {
                fault = error
                return 0
            }
            return bytes.count
        }
    }
}
