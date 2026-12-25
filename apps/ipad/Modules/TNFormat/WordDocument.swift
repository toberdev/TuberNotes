import Foundation

/// A Word document, as far as this app reads one itself: whether it is one,
/// and what it says that the system leaves out as it draws it (`WordMarkup`).
/// The system draws it (`OfficePrinter`, in the app).
///
/// A `.docx`, and the template and the one with macros that are the same file
/// by another name, is a zip of XML (ECMA-376). A `.doc`, from before 2007, is
/// a format of its own that is not read here, and an `.rtf` is read no further
/// than its paper: both come as the system has them, on pages. What a file is
/// is read from it and not from its name, since an `.rtf` is often called
/// `.doc`.
package struct WordDocument: Sendable {
    package let mimeType: String
    /// What the page the system makes is to be put right by.
    package let facts: WordFacts
    /// Its formulas, in the order of their marks.
    package let formulas: [Formula]
    /// The file, in pieces to be put one after another.
    package let pieces: [Data]

    package struct Formula: Sendable, Equatable {
        package let latex: String
        /// Its letters and signs as they are written, for when it can't be set.
        package let words: String
        /// In a line of words, and not in one of its own.
        package let isInline: Bool
    }

    /// What a link in it to another page of it goes to: this, and which page.
    package static let linkScheme = "page"

    /// Which page a link in it goes to, when it is to one.
    package func page(at address: String) -> Int? {
        address.hasPrefix("\(Self.linkScheme):") ? Int(address.dropFirst(Self.linkScheme.count + 1)) : nil
    }

    /// What a drawing of a document does without: the fonts in the file, which
    /// the system doesn't read, and what is beside its words.
    private static let notDrawn: Set<String> = [
        "font", "hyperlink", "attachedTemplate", "comments", "commentsExtended", "commentsIds", "commentsExtensible", "people", "glossaryDocument", "customXml",
        "webSettings", "vbaProject", "wordVbaData", "keyMapCustomizations", "video", "audio", "media",
    ]

    package init(_ data: Data) throws(OfficeFault) {
        guard data.count <= OfficeParts.maxFileBytes else { throw OfficeFault(.tooBig, .word) }
        if try OfficeParts.isOld(data, with: "WordDocument", .word) {
            guard !Self.isLocked(data) else { throw OfficeFault(.locked, .word) }
            (mimeType, facts, formulas, pieces) = ("application/msword", WordFacts(), [], [data])
        } else if data.starts(with: Data("{\\rtf".utf8)) {
            // By its older name, `text/rtf`, the system shows it as it is written.
            (mimeType, facts, formulas, pieces) = ("application/rtf", RichText.facts(data), [], [RichText.marked(data)])
        } else {
            let file = try OfficeParts(data, .word), marked = try WordMarkup(file)
            mimeType = "application/vnd.openxmlformats-officedocument.wordprocessingml.document"
            (facts, formulas) = (marked.facts, marked.formulas)
            let needed = try file.needed(by: file.main, but: Self.notDrawn).union(["[Content_Types].xml", "_rels/.rels"])
            pieces = try file.pieces(of: needed, changing: marked.changes)
        }
    }

    /// Whether an old document is encrypted, as its first part says ([MS-DOC]
    /// 2.5.2, `fEncrypted`): it begins a sector, and is the one that begins so.
    private static func isLocked(_ data: Data) -> Bool {
        for start in stride(from: data.startIndex + 512, to: data.endIndex - 12, by: 512) where data[start] == 0xEC && data[start + 1] == 0xA5 {
            return data[start + 11] & 0x01 != 0
        }
        return false
    }
}

/// Rich Text Format, as far as it says how big its paper is and where it ends
/// a page.
private enum RichText {
    static func facts(_ data: Data) -> WordFacts {
        var facts = WordFacts(), paper = WordFacts.Section()
        let head = String(decoding: data.prefix(1 << 20), as: UTF8.self)
        func points(_ name: String) -> Double? {
            head.firstMatch(of: try! Regex("\\\\\(name)(-?[0-9]+)(?![0-9])")).flatMap { $0.output[1].substring.flatMap { Double($0) } }.map { $0 / 20 }
        }
        paper.width = points("paperw") ?? paper.width
        paper.height = points("paperh") ?? paper.height
        paper.left = points("margl") ?? 90
        paper.right = points("margr") ?? 90
        paper.top = abs(points("margt") ?? 72)
        paper.bottom = abs(points("margb") ?? 72)
        facts.sections = [paper]
        return facts
    }

    /// With a mark in the words where a page ends: a break of one, a paragraph
    /// that begins one, or a section that does. At its end is one a hundred
    /// points high, which says how much larger than it is the system writes it.
    static func marked(_ data: Data) -> Data {
        let mark = written("b"), size = written("s", "\\fs200")
        var marked = Data(), at = data.startIndex, seen = data.startIndex
        while let found = data[seen...].firstRange(of: Data("\\".utf8)) {
            let word = data[found.upperBound...].prefix(16).prefix { 0x61...0x7A ~= $0 || 0x41...0x5A ~= $0 }
            // A backslash after one is a letter of the text.
            seen = word.isEmpty ? min(found.upperBound + 1, data.endIndex) : word.endIndex
            let isEnd = switch String(decoding: word, as: UTF8.self) {
            case "page": true
            case "pagebb": data[seen...].first != UInt8(ascii: "0")
            case "sect": !goesOn(data[seen...].prefix(2000))
            default: false
            }
            guard isEnd else { continue }
            marked += data[at..<found.lowerBound] + mark
            // A number after a word is the word's, and so is one space.
            seen = data[seen...].prefix { 0x30...0x39 ~= $0 }.endIndex
            if data[seen...].first == 0x20 { seen += 1 }
            at = seen
        }
        marked += data[at...]
        if let end = marked.lastIndex(of: UInt8(ascii: "}")) { marked.insert(contentsOf: size, at: end) }
        return marked
    }

    private static func written(_ mark: String, _ look: String = "") -> Data {
        Data("{\(look)\\uc0\\u\(code(SlideMarkup.open)) \(mark)\\u\(code(SlideMarkup.close)) }".utf8)
    }

    /// Whether the section `after` begins is on the page the last ended on.
    private static func goesOn(_ after: Data) -> Bool {
        guard let none = after.firstRange(of: Data("\\sbknone".utf8)) else { return false }
        return after[..<none.lowerBound].firstRange(of: Data("\\sect\\".utf8)) == nil && after[..<none.lowerBound].firstRange(of: Data("\\pard".utf8)) == nil
    }

    /// As RTF writes a letter past ASCII: a signed number of 16 bits.
    private static func code(_ letter: String) -> Int { Int(Int16(bitPattern: letter.utf16.first!)) }
}
