import Foundation

/// A PowerPoint deck, as far as this app reads one itself: whether it is one,
/// which of its slides are shown, and each of those as a deck of its own. The
/// system draws them (`OfficePrinter`, in the app).
///
/// A `.pptx`, and the show and the template that are the same file by another
/// name, is a zip of XML (ECMA-376). A `.ppt`, from before 2007, is a format
/// of its own that is not read here: it is drawn whole, and its slides are
/// counted then.
///
/// **One slide at a time.** Given a whole deck, the system's converter draws
/// shapes of slides it has done with on later ones, a few times in most decks
/// and never the same twice (iPadOS 27.0). It has nothing to mix up in a deck
/// of one slide, which also holds only what that slide needs: a lecture is
/// mostly videos, which nothing here draws.
package struct SlideDeck: Sendable {
    package struct Slide: Sendable, Equatable {
        /// Which it is in the deck, from 1, hidden ones counted.
        package let number: Int
        /// Its part, by its path in the zip.
        package let part: String
    }

    /// The slides that are shown, in order. Nil for a `.ppt`.
    package let slides: [Slide]?
    /// How many it hides, which are left out.
    package let hiddenCount: Int
    package let mimeType: String
    private let source: Source

    private enum Source {
        case whole(Data)
        case parts(DeckParts)
    }

    package init(_ data: Data) throws(OfficeFault) {
        guard data.count <= OfficeParts.maxFileBytes else { throw OfficeFault(.tooBig, .powerPoint) }
        if try OfficeParts.isOld(data, with: "PowerPoint Document", .powerPoint) {
            // One with a password says so in the record of who used it last
            // ([MS-PPT] 2.3.2, `headerToken`).
            if data.range(of: Data([0x14, 0x00, 0x00, 0x00, 0xDF, 0xC4, 0xD1, 0xF3])) != nil { throw OfficeFault(.locked, .powerPoint) }
            slides = nil
            hiddenCount = 0
            mimeType = "application/vnd.ms-powerpoint"
            source = .whole(data)
            return
        }
        let parts = try DeckParts(OfficeParts(data, .powerPoint))
        var shown: [Slide] = []
        for (index, part) in parts.slides.enumerated() where try parts.isShown(part) { shown.append(Slide(number: index + 1, part: part)) }
        guard !shown.isEmpty else { throw OfficeFault(.empty, .powerPoint) }
        slides = shown
        hiddenCount = parts.slides.count - shown.count
        mimeType = "application/vnd.openxmlformats-officedocument.presentationml.presentation"
        source = .parts(parts)
    }

    /// How many decks it is drawn as: one for each slide, or one for a `.ppt`.
    package var drawingCount: Int { slides?.count ?? 1 }

    /// One of them, a file in pieces to be put one after another.
    package func drawing(_ index: Int) throws(OfficeFault) -> [Data] {
        switch source {
        case .whole(let data): [data]
        case .parts(let parts): try parts.alone(slides![index].number - 1)
        }
    }

    /// Which drawing a link in one of them goes to, when it is to another slide
    /// that is shown.
    package func slide(at address: String) -> Int? {
        guard address.hasPrefix("\(SlideMarkup.linkScheme):"), let number = Int(address.dropFirst(SlideMarkup.linkScheme.count + 1)) else { return nil }
        return slides?.firstIndex { $0.number == number }
    }
}

/// The slides a deck lists, and what each of them needs.
private struct DeckParts: Sendable {
    /// Every slide the deck lists, in order, hidden ones too.
    let slides: [String]
    private let file: OfficeParts
    /// The deck's own XML either side of the list of slides.
    private let list: (before: Substring, slides: [Substring], after: Substring)
    /// What every slide of it needs.
    private let shared: Set<String>

    /// Both of the names the format goes by: the first edition's and ISO's.
    private static let namespaces = [
        "http://schemas.openxmlformats.org/presentationml/2006/main", "http://purl.oclc.org/ooxml/presentationml/main",
    ]
    /// What a drawing of a slide does without: the notes, sound and video, whose
    /// still is a picture of its own, what a link goes to, and the fonts in
    /// the file, which the system doesn't read.
    private static let notDrawn: Set<String> = ["slide", "notesSlide", "video", "audio", "media", "hyperlink", "font"]

    init(_ file: OfficeParts) throws(OfficeFault) {
        self.file = file
        let xml = try file.read(file.main), reader = SlideListReader()
        guard reader.read(xml), let root = reader.root else { throw Self.damaged }
        // A Word file is a zip of XML too.
        guard root.name == "presentation", Self.namespaces.contains(root.namespace) else { throw OfficeFault(.notOne, .powerPoint) }
        let relations = try file.relations(of: file.main)
        var slides: [String] = []
        for id in reader.slides {
            guard let slide = relations[id], slide.kind == "slide" else { throw Self.damaged }
            slides.append(slide.target)
        }
        self.slides = slides
        list = SlideMarkup.list(in: String(decoding: xml, as: UTF8.self))
        guard slides.isEmpty || list.slides.count == slides.count else { throw Self.damaged }
        shared = try file.needed(by: file.main, but: Self.notDrawn).union(["[Content_Types].xml", "_rels/.rels"])
    }

    func isShown(_ slide: String) throws(OfficeFault) -> Bool {
        guard let root = RootReader().read(try file.read(slide)) else { throw Self.damaged }
        return !["0", "false"].contains(root.attributes["show"] ?? "")
    }

    /// A deck of the one slide, with what the system's converter gets wrong in
    /// it seen to (`SlideMarkup`).
    func alone(_ index: Int) throws(OfficeFault) -> [Data] {
        let slide = slides[index], needed = try file.needed(by: slide, but: Self.notDrawn).union(shared)
        var changes = [file.main: Data((list.before + list.slides[index] + list.after).utf8)]
        for name in needed where name.hasSuffix(".xml") && name != file.main {
            let xml = String(decoding: try file.read(name), as: UTF8.self)
            let mended = SlideMarkup.plainLetters(name == slide ? SlideMarkup.marked(SlideMarkup.plainLinks(xml)) : xml)
            if mended != xml { changes[name] = Data(mended.utf8) }
        }
        let links = OfficeParts.relationsPart(of: slide)
        if needed.contains(links) {
            let folder = OfficeParts.folder(of: slide)
            changes[links] = Data(SlideMarkup.outward(String(decoding: try file.read(links), as: UTF8.self)) { target in
                slides.firstIndex(of: OfficeParts.place(target, from: folder)).map { $0 + 1 }
            }.utf8)
        }
        return try file.pieces(of: needed, changing: changes)
    }

    private static let damaged = OfficeFault(.damaged, .powerPoint)
}

// MARK: Reading its XML

/// An element as it opens.
private struct Opening {
    let name: String
    let namespace: String
    let attributes: [String: String]
}

/// Reads no further than the outermost element.
private final class RootReader: NSObject, XMLParserDelegate {
    private var root: Opening?

    func read(_ xml: Data) -> Opening? {
        let parser = XMLParser(data: xml)
        parser.shouldProcessNamespaces = true
        parser.delegate = self
        parser.parse()
        return root
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String]) {
        root = Opening(name: name, namespace: namespaceURI ?? "", attributes: attributes)
        parser.abortParsing()
    }
}

private final class SlideListReader: NSObject, XMLParserDelegate {
    private(set) var root: Opening?
    /// The name each slide's relation has, in order.
    private(set) var slides: [String] = []
    private var depth = 0
    private var isInList = false
    /// What the relations' namespace is called here, which is nearly always `r`.
    private var prefixes: Set<String> = []

    func read(_ xml: Data) -> Bool {
        let parser = XMLParser(data: xml)
        parser.shouldProcessNamespaces = true
        parser.shouldReportNamespacePrefixes = true
        parser.delegate = self
        return parser.parse()
    }

    func parser(_ parser: XMLParser, didStartMappingPrefix prefix: String, toURI uri: String) {
        if uri.hasSuffix("/relationships") { prefixes.insert(prefix) }
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String]) {
        depth += 1
        switch depth {
        case 1: root = Opening(name: name, namespace: namespaceURI ?? "", attributes: attributes)
        // A section has a list of the same name, further in.
        case 2: isInList = name == "sldIdLst"
        case 3 where isInList && name == "sldId":
            if let id = prefixes.lazy.compactMap({ attributes["\($0):id"] }).first { slides.append(id) }
        default: break
        }
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) { depth -= 1 }
}
