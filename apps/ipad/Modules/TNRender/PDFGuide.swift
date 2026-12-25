import CoreGraphics
import Foundation
import TNModel

/// Reads what a PDF says about finding a way round it: its outline, and the
/// links on its pages. Both are walked in the file's own dictionaries, with
/// CoreGraphics as everything about a PDF is, off the main actor and off the
/// renderer's, whose pages must not wait for them.
///
/// The file can be from anywhere. Everything here is read as though it were
/// wrong on purpose: a list that loops ends where it comes round, and depth,
/// length and count all stop somewhere.
///
/// Cache: the document read last, with its page and name tables. Owner: this
/// actor. Bound: one document, whose bytes are mapped. Evictor: the next PDF
/// read, and `forget`.
package actor PDFGuide {
    /// Far past any real outline; a file that goes on is cut short.
    package static let mostEntries = 20_000
    package static let deepestEntry = 32
    package static let longestTitle = 500
    package static let mostLinks = 4_000
    /// Entries of a name table, and how far down one goes.
    fileprivate static let mostNames = 200_000
    fileprivate static let deepestName = 64

    private var open: (asset: AssetRef, document: OpenPDF)?

    package init() {}

    /// The outline of `asset`, whose bytes are `data`, in reading order.
    /// Empty when it has none, or it does not read.
    package func outline(of asset: AssetRef, in data: @Sendable () async -> Data?) async -> [PDFOutlineEntry] {
        guard let document = await document(asset, in: data) else { return [] }
        return document.outline()
    }

    /// The links of each of `pages`, which are pages of `asset`. A page with
    /// none, or one that does not read, has an empty list.
    package func links(of asset: AssetRef, on pages: Set<Int>, in data: @Sendable () async -> Data?) async -> [PDFPlace: [PDFLink]] {
        let document = await document(asset, in: data)
        var links: [PDFPlace: [PDFLink]] = [:]
        for page in pages {
            links[PDFPlace(asset: asset, page: page)] = document?.links(on: page, of: asset) ?? []
        }
        return links
    }

    package func forget() { open = nil }

    /// The addresses links on `page` ask for, whatever they are, each with
    /// where it is from the page's top left. For a page this app has just had
    /// drawn (`PDFBinder`), whose links to other pages are addresses still.
    static func addresses(on page: CGPDFPage) -> [(area: CGRect, address: String)] {
        guard let marks = page.dictionary?.array("Annots") else { return [] }
        let top = page.getBoxRect(.mediaBox).height
        return (0..<min(CGPDFArrayGetCount(marks), mostLinks)).compactMap { position in
            var mark: CGPDFDictionaryRef?
            guard CGPDFArrayGetDictionary(marks, position, &mark), let mark, mark.name("Subtype") == "Link",
                  let action = mark.dictionary("A"), action.name("S") == "URI", let address = action.string("URI"),
                  let corners = mark.array("Rect")?.numbers(4) else { return nil }
            let area = CGRect(x: corners[0], y: corners[1], width: corners[2] - corners[0], height: corners[3] - corners[1]).standardized
            return (CGRect(x: area.minX, y: top - area.maxY, width: area.width, height: area.height), address)
        }
    }

    private func document(_ asset: AssetRef, in data: @Sendable () async -> Data?) async -> OpenPDF? {
        if let open, open.asset == asset { return open.document }
        guard let bytes = await data(), let read = OpenPDF(bytes) else { return nil }
        open = (asset, read)
        return read
    }
}

/// One PDF, and the two tables its destinations are looked up in, each built
/// the first time one is needed. The guide's alone.
private final class OpenPDF {
    private let document: CGPDFDocument
    /// The number of the page each page dictionary is, from 0.
    private lazy var numbers: [CGPDFDictionaryRef: Int] = {
        var numbers: [CGPDFDictionaryRef: Int] = [:]
        guard document.numberOfPages > 0 else { return numbers }
        for number in 1...document.numberOfPages {
            if let page = document.page(at: number)?.dictionary { numbers[page] = number - 1 }
        }
        return numbers
    }()
    private lazy var names = namedDestinations()

    init?(_ data: Data) {
        guard let provider = CGDataProvider(data: data as CFData), let document = CGPDFDocument(provider),
              document.isUnlocked || document.unlockWithPassword("")
        else { return nil }
        self.document = document
    }

    // MARK: The outline

    func outline() -> [PDFOutlineEntry] {
        guard let root = document.catalog?.dictionary("Outlines"), let first = root.dictionary("First") else { return [] }
        var entries: [PDFOutlineEntry] = []
        // An entry met twice is a list that loops, and is passed over.
        var met: Set<CGPDFDictionaryRef> = [root]
        // What is still to be read, the next of it last. Not a call for each
        // depth: a file can be deeper than the stack is.
        var waiting: [(entry: CGPDFDictionaryRef, depth: Int)] = [(first, 0)]
        while let (entry, depth) = waiting.popLast(), entries.count < PDFGuide.mostEntries {
            guard met.insert(entry).inserted else { continue }
            entries.append(PDFOutlineEntry(title: title(of: entry), depth: depth, page: destination(of: entry)))
            if let next = entry.dictionary("Next") { waiting.append((next, depth)) }
            // Deeper than anyone could follow, an entry's own are left out.
            if depth + 1 < PDFGuide.deepestEntry, let inner = entry.dictionary("First") { waiting.append((inner, depth + 1)) }
        }
        return entries
    }

    /// The title on one line. The marks that turn the words after them round
    /// are left out, since a title that forgets to turn back would turn its
    /// row's; words that run right to left say so themselves.
    private func title(of entry: CGPDFDictionaryRef) -> String {
        guard let written = entry.string("Title") else { return "" }
        let turns: Set<UInt32> = Set(0x202A...0x202E).union(0x2066...0x2069).union([0xFEFF])
        let read = written.unicodeScalars.lazy.filter { !turns.contains($0.value) }.map { $0.properties.generalCategory == .control ? " " : $0 }
        let words = String(String.UnicodeScalarView(read)).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return words.count > PDFGuide.longestTitle ? words.prefix(PDFGuide.longestTitle) + "…" : words
    }

    // MARK: Destinations

    /// The page an entry or a link goes to in this PDF: its destination, or
    /// a "go to" action's. An action that opens another file, runs a script
    /// or a program, is none.
    private func destination(of holder: CGPDFDictionaryRef) -> Int? {
        if let place = holder.object("Dest") { return page(at: place) }
        guard let action = holder.dictionary("A"), action.name("S") == "GoTo", let place = action.object("D") else { return nil }
        return page(at: place)
    }

    private func page(at place: CGPDFObjectRef) -> Int? {
        switch place.kind {
        case .array: return place.array.flatMap(page(in:))
        // A name for a place, whose value is the place or holds it as `D`.
        case .name, .string:
            guard let name = place.nameBytes, let named = names[name] else { return nil }
            if let list = named.array { return page(in: list) }
            return named.dictionary?.array("D").flatMap(page(in:))
        case .dictionary: return place.dictionary?.array("D").flatMap(page(in:))
        default: return nil
        }
    }

    /// The page an explicit destination names, which is its first element:
    /// the page itself, or, from some writers, its number.
    private func page(in place: CGPDFArrayRef) -> Int? {
        var dictionary: CGPDFDictionaryRef?
        if CGPDFArrayGetDictionary(place, 0, &dictionary), let dictionary { return numbers[dictionary] }
        var number: CGPDFInteger = 0
        guard CGPDFArrayGetInteger(place, 0, &number), number >= 0, number < document.numberOfPages else { return nil }
        return number
    }

    /// Every named place: the catalog's own dictionary of them, and the tree
    /// that took its place.
    private func namedDestinations() -> [Data: CGPDFObjectRef] {
        var found: [Data: CGPDFObjectRef] = [:]
        if let old = document.catalog?.dictionary("Dests") {
            CGPDFDictionaryApplyBlock(old, { key, value, _ in
                found[Data(bytes: key, count: strlen(key))] = value
                return true
            }, nil)
        }
        guard let root = document.catalog?.dictionary("Names")?.dictionary("Dests") else { return found }
        var met: Set<CGPDFDictionaryRef> = []
        var waiting: [(node: CGPDFDictionaryRef, depth: Int)] = [(root, 0)]
        while let (node, depth) = waiting.popLast(), found.count < PDFGuide.mostNames {
            guard met.insert(node).inserted else { continue }
            if let pairs = node.array("Names") {
                for index in stride(from: 0, to: CGPDFArrayGetCount(pairs) - 1, by: 2) {
                    var name: CGPDFStringRef?, value: CGPDFObjectRef?
                    guard CGPDFArrayGetString(pairs, index, &name), let name, CGPDFArrayGetObject(pairs, index + 1, &value), let value,
                          let bytes = CGPDFStringGetBytePtr(name)
                    else { continue }
                    found[Data(bytes: bytes, count: CGPDFStringGetLength(name))] = value
                }
            }
            guard depth < PDFGuide.deepestName, let kids = node.array("Kids") else { continue }
            for index in 0..<CGPDFArrayGetCount(kids) {
                var kid: CGPDFDictionaryRef?
                if CGPDFArrayGetDictionary(kids, index, &kid), let kid { waiting.append((kid, depth + 1)) }
            }
        }
        return found
    }

    // MARK: Links

    func links(on index: Int, of asset: AssetRef) -> [PDFLink] {
        guard index >= 0, index < document.numberOfPages, let page = document.page(at: index + 1),
              let marks = page.dictionary?.array("Annots")
        else { return [] }
        var links: [PDFLink] = []
        for position in 0..<CGPDFArrayGetCount(marks) where links.count < PDFGuide.mostLinks {
            var mark: CGPDFDictionaryRef?
            guard CGPDFArrayGetDictionary(marks, position, &mark), let mark, mark.name("Subtype") == "Link",
                  !mark.isHiddenMark, let target = target(of: mark, in: asset)
            else { continue }
            let areas = areas(of: mark, on: page)
            if !areas.isEmpty { links.append(PDFLink(areas: areas, target: target)) }
        }
        return links
    }

    private func target(of mark: CGPDFDictionaryRef, in asset: AssetRef) -> PageLinkTarget? {
        if let action = mark.dictionary("A"), action.name("S") == "URI" {
            return action.string("URI").flatMap(WebAddress.init(_:)).map(PageLinkTarget.address)
        }
        return destination(of: mark).map { .pdf(PDFPlace(asset: asset, page: $0)) }
    }

    /// Where a link is on the page as it is displayed: the quadrilaterals
    /// round its words, when it has them inside its rectangle, or the
    /// rectangle.
    private func areas(of mark: CGPDFDictionaryRef, on page: CGPDFPage) -> [CGRect] {
        guard let whole = mark.array("Rect").flatMap({ rect(from: $0, at: 0, corners: 2) }) else { return [] }
        var pieces: [CGRect] = []
        if let quads = mark.array("QuadPoints") {
            for start in stride(from: 0, to: min(CGPDFArrayGetCount(quads), 8 * 64) - 7, by: 8) {
                if let piece = rect(from: quads, at: start, corners: 4), whole.insetBy(dx: -1, dy: -1).contains(piece) { pieces.append(piece) }
            }
        }
        let square = PageGeometry(width: 1, height: 1)
        return (pieces.isEmpty ? [whole] : pieces).compactMap { piece in
            guard let shown = PDFSource.region(of: piece, on: page, filling: square) else { return nil }
            let area = CGRect(x: shown.x, y: shown.y, width: shown.width, height: shown.height).intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
            return area.isNull || area.isEmpty ? nil : area
        }
    }

    /// The box round `corners` points written one after another.
    private func rect(from numbers: CGPDFArrayRef, at start: Int, corners: Int) -> CGRect? {
        var points: [CGPoint] = []
        for corner in 0..<corners {
            var x: CGPDFReal = 0, y: CGPDFReal = 0
            guard CGPDFArrayGetNumber(numbers, start + corner * 2, &x), CGPDFArrayGetNumber(numbers, start + corner * 2 + 1, &y), x.isFinite, y.isFinite
            else { return nil }
            points.append(CGPoint(x: x, y: y))
        }
        let xs = points.map(\.x), ys = points.map(\.y)
        let box = CGRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!)
        return box.width > 0 && box.height > 0 ? box : nil
    }
}

// The dictionaries' C interface, one line each.

extension CGPDFDictionaryRef {
    func object(_ key: String) -> CGPDFObjectRef? {
        var value: CGPDFObjectRef?
        return CGPDFDictionaryGetObject(self, key, &value) ? value : nil
    }

    func dictionary(_ key: String) -> CGPDFDictionaryRef? {
        var value: CGPDFDictionaryRef?
        return CGPDFDictionaryGetDictionary(self, key, &value) ? value : nil
    }

    func array(_ key: String) -> CGPDFArrayRef? {
        var value: CGPDFArrayRef?
        return CGPDFDictionaryGetArray(self, key, &value) ? value : nil
    }

    func stream(_ key: String) -> CGPDFStreamRef? {
        var value: CGPDFStreamRef?
        return CGPDFDictionaryGetStream(self, key, &value) ? value : nil
    }

    /// Something put on a page that is hidden, or not to be shown on a screen.
    var isHiddenMark: Bool {
        var flags: CGPDFInteger = 0
        return CGPDFDictionaryGetInteger(self, "F", &flags) && flags & (1 << 1 | 1 << 5) != 0
    }

    func name(_ key: String) -> String? {
        var value: UnsafePointer<CChar>?
        return CGPDFDictionaryGetName(self, key, &value) ? value.flatMap { String(validatingCString: $0) } : nil
    }

    /// A string the PDF means as words, in whichever of its encodings.
    func string(_ key: String) -> String? {
        var value: CGPDFStringRef?
        guard CGPDFDictionaryGetString(self, key, &value), let value else { return nil }
        return CGPDFStringCopyTextString(value) as String?
    }
}

extension CGPDFArrayRef {
    /// `count` numbers, or nil when any is missing or no number.
    func numbers(_ count: Int, from start: Int = 0) -> [CGFloat]? {
        var numbers: [CGFloat] = []
        for index in start..<start + count {
            var number: CGPDFReal = 0
            guard CGPDFArrayGetNumber(self, index, &number), number.isFinite else { return nil }
            numbers.append(number)
        }
        return numbers
    }
}

private extension CGPDFObjectRef {
    var kind: CGPDFObjectType { CGPDFObjectGetType(self) }

    var array: CGPDFArrayRef? {
        var value: CGPDFArrayRef?
        return CGPDFObjectGetValue(self, .array, &value) ? value : nil
    }

    var dictionary: CGPDFDictionaryRef? {
        var value: CGPDFDictionaryRef?
        return CGPDFObjectGetValue(self, .dictionary, &value) ? value : nil
    }

    /// A name's or a string's own bytes: what a table of named places is
    /// keyed by, whatever encoding it was written in.
    var nameBytes: Data? {
        if kind == .name {
            var value: UnsafePointer<CChar>?
            guard CGPDFObjectGetValue(self, .name, &value), let value else { return nil }
            return Data(bytes: value, count: strlen(value))
        }
        var value: CGPDFStringRef?
        guard CGPDFObjectGetValue(self, .string, &value), let value, let bytes = CGPDFStringGetBytePtr(value) else { return nil }
        return Data(bytes: bytes, count: CGPDFStringGetLength(value))
    }
}
