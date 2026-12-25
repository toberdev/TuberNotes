import Foundation
import TNCore
import TNModel
import TNRender

/// What a person looks for on their pages, as they typed it. Case, accents
/// and the width of a letter don't count, and a dash is a space. It is found
/// as it stands: at the start of a word, or anywhere in one when it is three
/// letters or more. Several words are found together first, and where they
/// are not together, on the pages that have them all.
///
/// The assistant's search is another thing over the same words: it is asked
/// in a model's words, so it takes one word for another and ranks what it
/// finds (`PageSearch`).
package struct FindQuery: Sendable, Equatable {
    let whole: [UInt8]
    /// Its words, each once, when it has more than one.
    let terms: [[UInt8]]

    /// Nil for too little to look for: nothing, or one letter, which every
    /// page has. One Chinese or Japanese character is a word.
    package init?(_ typed: String) {
        var folded = FoldedText.fold(typed)
        while folded.last == FoldedText.space { folded.removeLast() }
        guard let first = String(decoding: folded, as: UTF8.self).unicodeScalars.first,
              folded.count > 1, folded.count > first.utf8.count || first.properties.isIdeographic
        else { return nil }
        whole = folded
        var terms: [[UInt8]] = []
        for term in folded.split(separator: FoldedText.space).map(Array.init) where !terms.contains(term) { terms.append(term) }
        self.terms = terms.count > 1 ? terms : []
    }
}

/// One place on a page with what was looked for.
package struct PageMatch: Sendable, Equatable, Identifiable {
    /// One line of it, and where in that line.
    package struct Part: Sendable, Equatable {
        /// The line's place among its page's.
        package let index: Int
        package let line: PageLine
        /// The words it was found in: the line's own, or one of the other
        /// ways the line may read.
        package let text: String
        /// The characters of `text` that match, in order and apart.
        package let ranges: [Range<Int>]
        /// The words of `text` they are in, for each.
        let words: [Range<Int>]

        /// Where the words that match are on the page.
        package var regions: [PageRect] { words.map { line.region(of: $0, in: text) } }
    }

    package let notebook: NotebookID
    package let page: PageID
    /// From 1, as the person counts.
    package let number: Int
    /// The line it is on, or the two a word or a phrase is broken over.
    package let parts: [Part]
    /// How many times it is on this page in writing of this kind.
    package var count: Int

    package var kind: PageLine.Kind { parts[0].line.kind }
    package var regions: [PageRect] { parts.flatMap(\.regions) }

    package struct ID: Hashable, Sendable {
        let page: PageID
        let line: Int
        let place: Int
    }
    package var id: ID { ID(page: page, line: parts[0].index, place: parts[0].ranges[0].lowerBound) }
}

/// What was found in one notebook.
package struct NotebookMatches: Sendable, Equatable {
    package let notebook: NotebookID
    /// Down the notebook.
    package var matches: [PageMatch]
    /// How many pages have it in each kind of writing, shown or not.
    package var pages: [PageLine.Kind: Int]
    /// How many pages are not read yet, or not since they changed.
    package var unread: Int
}

extension PageLine {
    /// Where the words `range` of `text`, one of the ways the line reads,
    /// are: as the line says, or as far along it as they are along `text`.
    func region(of range: Range<Int>, in text: String) -> PageRect {
        let parts = text.split(separator: " ")
        guard !range.isEmpty, range.upperBound <= parts.count else { return region }
        if words.count == parts.count {
            let left = words[range.lowerBound].lowerBound, right = words[range].map(\.upperBound).max()!
            return PageRect(x: left, y: region.y, width: max(1, right - left), height: region.height)
        }
        let whole = Double(max(1, text.count))
        let before = parts[..<range.lowerBound].reduce(0) { $0 + $1.count + 1 }
        let length = parts[range].reduce(-1) { $0 + $1.count + 1 }
        return PageRect(
            x: region.x + region.width * Double(before) / whole, y: region.y,
            width: max(1, region.width * Double(length) / whole), height: region.height
        )
    }
}

/// A notebook's words folded into one run of bytes, so that a search is one
/// scan of it: a page's lines one after another with a space between, so
/// what is broken over two is whole, then the other ways each may read.
struct FoldedText: Sendable {
    static let space = UInt8(ascii: " ")
    private static let end = UInt8(ascii: "\n")

    /// Where a line, or another way it may read, starts.
    private struct Start {
        let offset: Int32
        let page: Int32
        let line: Int32
        /// 0 for the line's own words, else which of its others.
        let reading: Int8
        let kind: PageLine.Kind
    }

    /// One place it was found, over the starts it reaches.
    struct Hit {
        fileprivate var starts: Range<Int>
        fileprivate var bytes: [Range<Int>]
        let page: Int
        fileprivate(set) var line: Int
        fileprivate(set) var kind: PageLine.Kind

        /// The places of `other` too, when it is on the very same line, so a
        /// line is shown with each of them marked.
        mutating func join(_ other: Hit) {
            if starts == other.starts, starts.count == 1 { bytes += other.bytes }
        }
    }

    private var bytes: [UInt8] = []
    private var starts: [Start] = []
    /// Where each page's bytes start, and the end of the last's.
    private var pages: [Int] = [0]

    var size: Int { bytes.count + starts.count * MemoryLayout<Start>.stride + pages.count * 8 }

    init(_ pages: [[PageLine]]) {
        for (page, lines) in pages.enumerated() {
            for (n, line) in lines.enumerated() {
                starts.append(Start(offset: Int32(bytes.count), page: Int32(page), line: Int32(n), reading: 0, kind: line.kind))
                bytes += Self.fold(line.text)
                // A word broken over two lines is one word.
                let isBroken = line.text.last.map { "-\u{AD}\u{2010}".contains($0) } == true && lines.indices.contains(n + 1)
                    && lines[n + 1].text.first?.isLowercase == true
                while bytes.last == Self.space { bytes.removeLast() }
                if !isBroken { bytes.append(Self.space) }
            }
            for (n, line) in lines.enumerated() {
                for (m, other) in line.others.enumerated() {
                    bytes.append(Self.end)
                    starts.append(Start(offset: Int32(bytes.count), page: Int32(page), line: Int32(n), reading: Int8(m + 1), kind: line.kind))
                    bytes += Self.fold(other)
                }
            }
            bytes.append(Self.end)
            self.pages.append(bytes.count)
        }
    }

    // MARK: Folding

    /// `text` without case, accents or width, its dashes and white space as
    /// one space, and none to begin with. One character at a time, so that a
    /// place in it is a place in `text` (`characters(in:of:)`).
    static func fold(_ text: String) -> [UInt8] {
        var bytes: [UInt8] = []
        bytes.reserveCapacity(text.utf8.count)
        if let plain = text.utf8.withContiguousStorageIfAvailable({ utf8 -> Bool in
            guard utf8.allSatisfy({ $0 < 0x80 }) else { return false }
            for byte in utf8 {
                switch byte {
                case UInt8(ascii: "A")...UInt8(ascii: "Z"): bytes.append(byte + 32)
                case UInt8(ascii: "-"), 0...32: if bytes.last != space, !bytes.isEmpty { bytes.append(space) }
                default: bytes.append(byte)
                }
            }
            return true
        }), plain { return bytes }
        for character in text { append(character, to: &bytes) }
        return bytes
    }

    private static func append(_ character: Character, to bytes: inout [UInt8]) {
        switch character {
        case "-", "\u{2010}", "\u{2011}", "\u{2012}", "\u{2013}", "\u{2014}", "\u{2212}", "\u{AD}":
            if bytes.last != space, !bytes.isEmpty { bytes.append(space) }
        case "\u{2018}", "\u{2019}", "\u{2032}": bytes.append(UInt8(ascii: "'"))
        case "\u{201C}", "\u{201D}", "\u{2033}": bytes.append(UInt8(ascii: "\""))
        case _ where character.isWhitespace:
            if bytes.last != space, !bytes.isEmpty { bytes.append(space) }
        case _ where character.isASCII: bytes += character.lowercased().utf8
        case _ where character.unicodeScalars.allSatisfy(\.properties.isIdeographic): bytes += character.utf8
        default: bytes += String(character).folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil).utf8
        }
    }

    /// The characters of `text` the bytes `range` of it folded are from.
    private static func characters(in range: Range<Int>, of text: String) -> Range<Int>? {
        var bytes: [UInt8] = []
        var first: Int?, last = 0
        for (n, character) in text.enumerated() {
            let before = bytes.count
            append(character, to: &bytes)
            if bytes.count > range.lowerBound, before < range.upperBound, bytes.count > before {
                if first == nil { first = n }
                last = n + 1
            }
        }
        return first.map { $0..<last }
    }

    // MARK: Finding

    /// Every place `query` is, down the notebook, each line of a page once
    /// for each place in it, and no line twice for reading two ways.
    func hits(for query: FindQuery) -> [Hit] {
        let together = places(of: query.whole).map { hit(at: $0) }
        guard !query.terms.isEmpty else { return Self.distinct(together) }
        // The pages with every word, but not together.
        let found = Set(together.map(\.page))
        var byPage: [Int: [Int: [Range<Int>]]] = [:]
        for (n, term) in query.terms.enumerated() {
            for place in places(of: term, anywhere: false) {
                let page = self.page(at: place.lowerBound)
                guard !found.contains(page), n == 0 || byPage[page]?.count == n || byPage[page]?[n] != nil else { continue }
                byPage[page, default: [:]][n, default: []].append(place)
            }
            byPage = byPage.filter { $0.value.count == n + 1 }
        }
        // Shown by the line with most of them.
        let apart = byPage.values.compactMap { terms -> Hit? in
            var lines: [Int: (terms: Set<Int>, places: [Range<Int>])] = [:]
            for (n, places) in terms {
                for place in places {
                    let start = self.start(at: place.lowerBound)
                    lines[start, default: ([], [])].terms.insert(n)
                    lines[start]?.places.append(place)
                }
            }
            guard let best = lines.min(by: { ($1.value.terms.count, $0.key) < ($0.value.terms.count, $1.key) }) else { return nil }
            var hit = hit(at: best.value.places[0])
            hit.starts = best.key..<best.key + 1
            hit.bytes = best.value.places.sorted { $0.lowerBound < $1.lowerBound }
            return hit
        }
        return Self.distinct((together + apart).sorted { ($0.page, $0.starts.lowerBound, $0.bytes[0].lowerBound) < ($1.page, $1.starts.lowerBound, $1.bytes[0].lowerBound) })
    }

    /// A line's own words come before the other ways it may read, so what is
    /// found in them stands and the same line read another way does not.
    private static func distinct(_ hits: [Hit]) -> [Hit] {
        var readings: [SIMD2<Int>: Int] = [:]
        let kept = hits.filter { hit in
            let line = SIMD2(hit.page, hit.line)
            let reading = readings[line, default: hit.starts.lowerBound]
            readings[line] = reading
            return reading == hit.starts.lowerBound
        }
        return kept.sorted { ($0.page, $0.line, $0.bytes[0].lowerBound) < ($1.page, $1.line, $1.bytes[0].lowerBound) }
    }

    private func places(of needle: [UInt8], anywhere: Bool? = nil) -> [Range<Int>] {
        let anywhere = anywhere ?? (needle.count > 2)
        var places: [Range<Int>] = []
        bytes.withUnsafeBufferPointer { bytes in
            needle.withUnsafeBufferPointer { needle in
                guard let base = bytes.baseAddress, let first = needle.baseAddress, !needle.isEmpty else { return }
                var from = 0
                while from + needle.count <= bytes.count, let found = memmem(base + from, bytes.count - from, first, needle.count) {
                    let place = UnsafePointer(found.assumingMemoryBound(to: UInt8.self)) - base
                    if anywhere || place == 0 || !Self.isInWord(bytes[place - 1]) || first[0] >= 0x80 {
                        places.append(place..<place + needle.count)
                        from = place + needle.count
                    } else {
                        from = place + 1
                    }
                }
            }
        }
        return places
    }

    private static func isInWord(_ byte: UInt8) -> Bool {
        switch byte {
        case UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "0")...UInt8(ascii: "9"), 0x80...: true
        default: false
        }
    }

    private func start(at offset: Int) -> Int {
        var low = 0, high = starts.count
        while high - low > 1 {
            let middle = (low + high) / 2
            if starts[middle].offset <= offset { low = middle } else { high = middle }
        }
        return low
    }

    private func page(at offset: Int) -> Int { Int(starts[start(at: offset)].page) }

    private func hit(at place: Range<Int>) -> Hit {
        let first = start(at: place.lowerBound), last = start(at: place.upperBound - 1)
        return Hit(starts: first..<last + 1, bytes: [place], page: Int(starts[first].page), line: Int(starts[first].line), kind: starts[first].kind)
    }

    /// Whether `lines` still has the lines `hit` is on, as they were.
    func fits(_ hit: Hit, _ lines: [PageLine]) -> Bool {
        hit.starts.allSatisfy { n in
            let start = starts[n]
            guard lines.indices.contains(Int(start.line)) else { return false }
            let line = lines[Int(start.line)]
            guard start.reading == 0 || line.others.count >= start.reading else { return false }
            var words = Self.fold(start.reading == 0 ? line.text : line.others[Int(start.reading) - 1])
            while words.last == Self.space { words.removeLast() }
            let from = Int(start.offset)
            return from + words.count <= bytes.count && bytes[from..<from + words.count].elementsEqual(words)
        }
    }

    /// The match a hit is, over the lines of its page.
    func parts(of hit: Hit, in lines: [PageLine]) -> [PageMatch.Part] {
        hit.starts.compactMap { n in
            let start = starts[n], offset = Int(start.offset)
            let line = lines[Int(start.line)]
            let text = start.reading == 0 ? line.text : line.others[Int(start.reading) - 1]
            let next = starts.indices.contains(n + 1) ? Int(starts[n + 1].offset) : bytes.count
            let ranges = hit.bytes.compactMap { bytes -> Range<Int>? in
                let part = bytes.clamped(to: offset..<next)
                return part.isEmpty ? nil : Self.characters(in: part.lowerBound - offset..<part.upperBound - offset, of: text)
            }
            guard !ranges.isEmpty else { return nil }
            return PageMatch.Part(index: Int(start.line), line: line, text: text, ranges: ranges, words: ranges.map { Self.words(in: $0, of: text) })
        }
    }

    /// Which words of `text`, counted between its spaces, `range` is in.
    private static func words(in range: Range<Int>, of text: String) -> Range<Int> {
        var word = 0, first = 0, last = 0
        for (n, character) in text.enumerated() {
            if n == range.lowerBound { first = word }
            if n < range.upperBound, character != " " { last = word }
            if character == " " { word += 1 }
        }
        return first..<max(first, last) + 1
    }
}
