import CoreGraphics
import CoreText
import Foundation
import TNCore
import TNFormat
import TNModel
import Vision

/// One line of the words on a page, and where it is, in page points.
package struct PageLine: Sendable, Equatable {
    /// What the words are written with.
    package enum Kind: Sendable, Equatable, CaseIterable {
        case handwriting, typed, pdf
        /// In a photo or a scan put on the page.
        case picture
    }

    package let text: String
    package let region: PageRect
    package let kind: Kind
    /// Where each of its words is, from side to side, as many as `text` has
    /// between spaces; empty for a line that does not say.
    package let words: [ClosedRange<Double>]
    /// What the line may say instead, best first: how handwriting was also
    /// read. A search looks here too, and nothing shows it.
    package let others: [String]

    package init(text: String, region: PageRect, kind: Kind = .handwriting, words: [ClosedRange<Double>] = [], others: [String] = []) {
        self.text = text
        self.region = region
        self.kind = kind
        self.words = words
        self.others = others
    }

    package func with(kind: Kind) -> PageLine {
        PageLine(text: text, region: region, kind: kind, words: words, others: others)
    }
}

/// Reads the words in a picture of a page, or of part of one. A seam because
/// what the recognizer makes of a hand is not a test's to rely on.
package protocol TextRecognizing: Sendable {
    /// The lines in `picture`, which shows `region` of a page, in reading
    /// order.
    func lines(in picture: CGImage, showing region: PageRect) async throws -> [PageLine]
}

/// The system's recognizer, for handwriting and print, on this iPad.
package struct TextRecognizer: TextRecognizing {
    private let languages: [Locale.Language]

    /// `languages` in the order the person writes them most; it notices the
    /// others it knows for itself. One it does not know is left out, since a
    /// request that names one is refused.
    package init(languages: [Locale.Language] = []) {
        let known = languages.isEmpty ? [] : Self.knownLanguages
        self.languages = languages.compactMap { asked in known.first { $0.isWrittenAs(asked) } }
    }

    /// Every language it reads.
    package static var knownLanguages: [Locale.Language] {
        var request = RecognizeTextRequest()
        request.recognitionLevel = .accurate
        return request.supportedRecognitionLanguages
    }

    package func lines(in picture: CGImage, showing region: PageRect) async throws -> [PageLine] {
        var request = RecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.automaticallyDetectsLanguage = true
        if !languages.isEmpty { request.recognitionLanguages = languages }
        return try await request.perform(on: picture).compactMap { line in
            guard let read = line.topCandidates(1).first, !read.string.isEmpty else { return nil }
            // Vision's box is a fraction of the picture, y up.
            let box = line.boundingBox.cgRect
            let words = read.string.split(whereSeparator: \.isWhitespace).compactMap { word -> ClosedRange<Double>? in
                guard let part = read.boundingBox(for: word.startIndex..<word.endIndex)?.boundingBox.cgRect else { return nil }
                return (region.x + part.minX * region.width)...(region.x + part.maxX * region.width)
            }
            return PageLine(
                text: read.string,
                region: PageRect(
                    x: region.x + box.minX * region.width, y: region.y + (1 - box.maxY) * region.height,
                    width: box.width * region.width, height: box.height * region.height
                ),
                words: words
            )
        }
    }
}

extension Locale.Language {
    /// The language and how it is written, whatever country it is of.
    package var written: String { Locale.Language(languageCode: languageCode, script: script).minimalIdentifier }

    package func isWrittenAs(_ other: Locale.Language) -> Bool { written == other.written }
}

/// Handwriting read from the movement of the pen, on this iPad. A seam
/// because what it makes of a hand is not a test's to rely on, because an
/// iPad on iOS 26 has none, and because the one framework that does it,
/// PencilKit, is the app's to import.
package protocol StrokeReading: Sendable {
    /// What it reads with, which goes into a page's revision: a page read by
    /// another one is read again.
    var version: String { get }
    /// Whether it knows every language the person writes. One it does not
    /// know it takes for one it does, so the picture is looked at as well.
    var knowsEveryLanguage: Bool { get }
    /// The lines written in `ink`, in reading order. `lines` are the strokes
    /// of each it is known to have, and those are read as they are, whatever
    /// the reader itself would take for one.
    func read(_ ink: Ink, lines: [[StrokeID]]) async throws -> StrokeReadout
}

/// What was made of a page's strokes.
package struct StrokeReadout: Sendable, Equatable {
    package struct Line: Sendable, Equatable {
        package let line: PageLine
        /// Taken for a formula. The reader runs the words beside one
        /// together, so what they say is asked of the page's picture.
        package let isFormula: Bool

        package init(_ line: PageLine, isFormula: Bool = false) {
            self.line = line
            self.isFormula = isFormula
        }
    }

    /// What each line it was given says, nil for one it could not read.
    package let given: [Line?]
    /// The lines it found in the rest.
    package let lines: [Line]
    /// The strokes in no line: a drawing, or writing it could not read.
    package let unread: Int

    package init(given: [Line?] = [], lines: [Line], unread: Int) {
        self.given = given
        self.lines = lines
        self.unread = unread
    }
}

/// A line of some handwriting, with its strokes.
package struct WrittenLine: Sendable, Equatable {
    /// Nil where nothing could read it.
    package let line: PageLine?
    package let strokes: [StrokeID]
    /// How many lines were left blank over it.
    package let blanks: Int

    package init(_ line: PageLine?, strokes: [StrokeID], blanks: Int = 0) {
        self.line = line
        self.strokes = strokes
        self.blanks = blanks
    }
}

/// Reads the words a PDF page carries as text. A seam because the one
/// framework that does it, PDFKit, is the app's to import.
package protocol PDFTextReading: Sendable {
    /// The lines of page `index`, from zero, of the PDF `data`, which is
    /// `asset`, where they lie on a notebook page of `geometry` the PDF
    /// fills. Empty for a page with no text, as a scan has none.
    func lines(ofPage index: Int, in data: Data, asset: AssetRef, filling geometry: PageGeometry) async -> [PageLine]

    /// Where the words `range` of `line` are, across the notebook page, for
    /// a line this reader gave of that PDF page. Asked for the one line a
    /// search opened at: a textbook's lines are kept without it.
    func place(of range: Range<Int>, in line: PageLine, ofPage index: Int, in data: Data, asset: AssetRef, filling geometry: PageGeometry) async -> ClosedRange<Double>?
}

extension PDFTextReading {
    package func place(of range: Range<Int>, in line: PageLine, ofPage index: Int, in data: Data, asset: AssetRef, filling geometry: PageGeometry) async -> ClosedRange<Double>? { nil }
}

package enum PageReadingFault: Error, Sendable, Equatable {
    /// The page, or an asset it is made of, does not read.
    case unreadable
}

/// Every word on a page: what is typed as it was typed, a PDF's as the PDF
/// has it, and handwriting, photos and scans by recognizing them. The
/// assistant's own notes are left out, because they are not the person's.
///
/// Handwriting is read a line at a time, by the lines `HandwrittenLines` finds
/// in it, from its strokes where the iPad can and from a picture where it
/// can't. The two are good at different things: strokes at a running hand,
/// whose letters a picture only shows, and a picture at the words beside a
/// formula, which the stroke reader runs together. So a picture is made too,
/// of the lines the strokes left something on.
package struct PageReader: Sendable {
    /// Raised when a page would now read differently, so what was read
    /// before is read again: it is part of what every page was read with.
    package static let version: UInt64 = 3

    /// The fewest letters a PDF page has that is read as text. A scan may
    /// carry a stamp or a page number, and its words are in its picture.
    static let fewestPDFLetters = 24
    /// How many strokes in no line are a page to look at again, when they
    /// are also a quarter of it. An underline and an arrow are not.
    static let mostUnreadStrokes = 6

    private let recognizer: any TextRecognizing
    private let pdf: any PDFTextReading
    private let strokes: (any StrokeReading)?
    /// Everything that decides how a page reads but the page: this reader,
    /// the one under it, and the person's languages.
    package let signature: String

    /// `strokes` is nil where the iPad has no reader of them, or none for
    /// `languages`.
    package init(
        recognizer: any TextRecognizing, pdf: any PDFTextReading, strokes: (any StrokeReading)? = nil, languages: [Locale.Language] = []
    ) {
        self.recognizer = recognizer
        self.pdf = pdf
        self.strokes = strokes
        signature = ([String(Self.version), strokes?.version ?? "-"] + languages.map(\.minimalIdentifier)).joined(separator: " ")
    }

    /// Where `range` of the words of a PDF's line is, across the page.
    package func place(of range: Range<Int>, in line: PageLine, ofPage index: Int, asset: AssetRef, assets: any AssetReading, filling geometry: PageGeometry) async -> ClosedRange<Double>? {
        guard let data = try? await assets.readAsset(asset) else { return nil }
        return await pdf.place(of: range, in: line, ofPage: index, in: data, asset: asset, filling: geometry)
    }

    /// The page's lines in reading order. Runs in the caller's task and off
    /// the main actor; `renderer` is one of the reader's own over `assets`,
    /// never the one the canvas is waiting on.
    package func lines(
        geometry: PageGeometry, paper: Paper, layers: [Layer], ink: Ink, assets: any AssetReading, renderer: Renderer
    ) async throws -> [PageLine] {
        var printed: [PageLine] = []
        // Ruling and a colored ground are nothing to read, and only make
        // the writing on them harder to.
        var ground = Paper.drawn(.blank)
        switch paper {
        case .drawn: break
        case .image: ground = paper
        case .pdf(let asset, let index):
            guard let data = try? await assets.readAsset(asset) else { throw PageReadingFault.unreadable }
            printed = await pdf.lines(ofPage: index, in: data, asset: asset, filling: geometry).map { $0.with(kind: .pdf) }
            if printed.reduce(0, { $0 + $1.text.count(where: \.isLetter) }) < Self.fewestPDFLetters {
                printed = []
                ground = paper
            }
        }
        try Task.checkCancellation()
        let pictures = layers.filter { layer in
            switch layer.payload {
            case .image, .pdf: true
            case .text, .link, .note, .tape, .sticky, .shape, .arrow, .leaf, .table: false
            }
        }
        // The highlighter marks words and writes none, and a fill is no line.
        func writing(in ink: Ink) -> Ink { Ink(strokes: ink.strokes.filter { !$0.pen.kind.isHighlighter && !$0.isFill && $0.isVisible }) }
        // What is on a sticky note is read as it lies on the note, by itself:
        // the note may be turned, folded, or over other writing.
        let filed = ink.filed(among: layers), writing = writing(in: filed.own)
        var noted: [[PageLine]] = []
        for layer in layers {
            if let table = TablePlaces(layer) {
                noted.append(try await lines(in: table, filed.held.mapValues(writing(in:)), by: renderer))
                continue
            }
            guard let held = filed.held[InkHolder(layer: layer.id)].map(writing(in:)), !held.isEmpty else { continue }
            noted.append(try await handwriting(in: held, by: renderer).map { $0.on(layer) })
        }
        // A page lying on a board has the words its paper has.
        for layer in layers {
            guard let leaf = layer.leaf, let artwork = leaf.paper.artwork else { continue }
            var lines: [PageLine] = []
            if let index = artwork.sourcePageIndex {
                guard let data = try? await assets.readAsset(artwork.asset) else { throw PageReadingFault.unreadable }
                lines = await pdf.lines(ofPage: index, in: data, asset: artwork.asset, filling: leaf.geometry).map { $0.with(kind: .picture).on(layer.leafToPage) }
                try Task.checkCancellation()
            }
            if lines.reduce(0, { $0 + $1.text.count(where: \.isLetter) }) < Self.fewestPDFLetters {
                lines = try await look(at: Renderer.reach(of: layer), [layer], Ink(), by: renderer).map { $0.with(kind: .picture) }
            }
            noted.append(lines)
        }
        // A photo or a scan without the ink on it, so neither hides the
        // other's words and each word is known for what it is.
        var pictured: [PageLine] = [], written: [PageLine] = []
        if geometry.isBoard {
            for layer in pictures {
                pictured += try await look(at: Renderer.reach(of: layer), [layer], Ink(), by: renderer).map { $0.with(kind: .picture) }
            }
            // A board has no edges and its writing no one size, so it is
            // read a clump at a time.
            for clump in WritingClumps.clumps(of: writing.strokes) {
                written += try await handwriting(in: clump.ink, by: renderer)
            }
        } else {
            let whole = PageRect(x: 0, y: 0, width: geometry.width, height: geometry.height)
            func look(at paper: Paper, _ layers: [Layer], _ ink: Ink) async throws -> [PageLine] {
                try await read(await renderer.reading(geometry: geometry, paper: paper, layers: layers, ink: ink), showing: whole)
            }
            if ground.isAsset || !pictures.isEmpty {
                let kind: PageLine.Kind = if case .pdf = ground { .pdf } else { .picture }
                pictured = try await look(at: ground, pictures, Ink()).map { $0.with(kind: kind) }
            }
            if !writing.isEmpty { written = try await handwriting(in: writing, by: renderer) }
        }
        let typed = layers.compactMap(Self.typed) + noted
        return printed + (written.isEmpty ? Self.placing(typed, among: pictured) : Self.placing(typed + [pictured], among: written))
    }

    /// What is in a table, a row after another: what is typed in the row's
    /// cells, and then the row's handwriting, read as it lies on the table.
    private func lines(in places: TablePlaces, _ held: [InkHolder: Ink], by renderer: Renderer) async throws -> [PageLine] {
        var lines: [PageLine] = []
        for row in places.table.rows.indices {
            var written: [InkStroke] = []
            for column in places.table.columns.indices {
                if let text = places.table.text(row, column) { lines += Self.typed(text).map { $0.on(places.toPage(row, column)) } }
                let across = CGAffineTransform(translationX: places.across[column], y: 0)
                written += (held[InkHolder(layer: places.layer, cell: places.table.cell(row, column))]?.strokes ?? []).compactMap { $0.transformed(by: across) }
            }
            guard !written.isEmpty else { continue }
            lines += try await handwriting(in: Ink(strokes: written), by: renderer).map { $0.on(places.toPage(row, 0)) }
        }
        return lines
    }

    /// The words of a table a row after another, what is written in a cell
    /// after what is typed there. Empty for a cell with none, or whose writing
    /// can't be read.
    package func words(of table: Layer, _ ink: Ink) async throws -> [[String]] {
        guard let places = TablePlaces(table) else { return [] }
        let held = ink.filed(among: [table]).held, renderer = Renderer(assets: NoInkAssets())
        var rows: [[String]] = []
        for row in places.table.rows.indices {
            var words: [String] = []
            for column in places.table.columns.indices {
                let cell = places.table.cell(row, column), writing = (held[InkHolder(layer: table.id, cell: cell)]?.strokes ?? []).filter(\.writes)
                let read = writing.isEmpty ? [] : try await handwriting(in: Ink(strokes: writing), by: renderer).map(\.text)
                words.append(([places.table.rows[row].words[cell.column]?.string].compactMap(\.self) + read).joined(separator: " "))
            }
            rows.append(words)
        }
        return rows
    }

    /// Every line written in `ink`, a part of a page or a board, in the order
    /// they are read, those that could not be read among them.
    package func lines(writtenIn ink: Ink, onBoard isBoard: Bool) async throws -> [WrittenLine] {
        let writing = ink.strokes.filter(\.writes)
        guard !writing.isEmpty else { return [] }
        let renderer = Renderer(assets: NoInkAssets())
        var lines: [WrittenLine] = []
        for ink in isBoard ? WritingClumps.clumps(of: writing).map(\.ink) : [Ink(strokes: writing)] {
            if let found = HandwrittenLines(ink.strokes.map(WritingMark.init)) {
                lines += try await read(ink, as: found, by: renderer).lines
            } else {
                // One word, or writing that runs down the page: as the
                // readers have it, each stroke with the line it is nearest.
                let read = try await handwriting(in: ink, by: renderer)
                let nearest = Dictionary(grouping: ink.strokes) { stroke in
                    read.indices.min { abs(read[$0].region.rect.midY - stroke.bounds.midY) < abs(read[$1].region.rect.midY - stroke.bounds.midY) }
                }
                lines += read.indices.map { WrittenLine(read[$0], strokes: nearest[$0]?.map(\.id) ?? []) }
            }
        }
        return lines
    }

    // MARK: A line at a time

    /// Each line of `ink` that was found by where its strokes are, and then
    /// what else the reader of strokes found in it.
    ///
    /// The readers take lines apart badly where they climb into each other,
    /// and that is what `found` is good at. So the reader of strokes is asked
    /// for those lines, and the one of pictures is shown them level and well
    /// apart: for the lines the first could not read, or whose words it ran
    /// together, as it does beside a formula, or in a language it does not
    /// know; and for all of them where there is no reader of strokes.
    private func read(_ ink: Ink, as found: HandwrittenLines, by renderer: Renderer) async throws -> (lines: [WrittenLine], rest: StrokeReadout?) {
        let order = found.inReadingOrder
        let own = order.map { $0.line.words.flatMap(\.marks).sorted().map { ink.strokes[$0] } }
        let readout = try await strokes?.read(ink, lines: own.map { $0.map(\.id) })
        try Task.checkCancellation()
        var said = order.indices.map { n in readout?.given[n]?.line.placed(on: order[n].line, runsLeft: found.runsLeft) }
        let isSure = order.indices.map { n in
            strokes?.knowsEveryLanguage == true && readout?.given[n].map { !$0.isFormula && !$0.line.isRunTogether(in: order[n].line) } == true
        }
        let doubtful = order.indices.filter { !isSure[$0] }
        if !doubtful.isEmpty {
            let seen = try await look(at: doubtful.map { order[$0].line }, of: found, in: ink, by: renderer)
            for (n, seen) in zip(doubtful, seen) {
                guard let seen else { continue }
                guard let read = readout?.given[n]?.line else { said[n] = seen; continue }
                let isOther = !read.text.hasOtherLetters && seen.text.hasOtherLetters
                guard isOther || readout?.given[n]?.isFormula == true || read.isRunTogether(in: order[n].line) else { continue }
                said[n] = PageLine(text: seen.text, region: seen.region, words: seen.words, others: isOther ? [] : [read.text] + read.others)
            }
        }
        return (order.indices.map { WrittenLine(said[$0], strokes: own[$0].map(\.id), blanks: order[$0].blanks) }, readout)
    }

    /// `lines` as the reader of pictures has them, each made level and set
    /// apart from the next, and where they are on the page.
    private func look(at lines: [HandwrittenLines.Line], of found: HandwrittenLines, in ink: Ink, by renderer: Renderer) async throws -> [PageLine?] {
        let level = found.levelled(lines)
        let strokes = level.flatMap { $0.flatMap { word in word.marks.compactMap { ink.strokes[$0].transformed(by: word.move) } } }
        guard !strokes.isEmpty else { return lines.map { _ in nil } }
        let picture = Ink(strokes: strokes)
        let seen = Dictionary(grouping: try await look(at: picture.bounds.insetBy(dx: -12, dy: -12), [], picture, by: renderer)) { found.line(at: $0.region.rect.midY, of: lines.count) }
        return lines.indices.map { n in
            guard let parts = seen[n]?.sorted(by: { found.runsLeft ? $0.region.x > $1.region.x : $0.region.x < $1.region.x }) else { return nil }
            let text = parts.map(\.text).joined(separator: " ")
            guard text.contains(where: { $0.isLetter || $0.isNumber }) else { return nil }
            let ends = level[n].map { word in word.marks.reduce(CGRect.null) { $0.union(ink.strokes[$1].bounds.applying(word.move)) } }
            /// Where something `x` along the level line is on the page.
            func back(_ x: Double) -> Double {
                guard let word = ends.indices.min(by: { max(ends[$0].minX - x, x - ends[$0].maxX) < max(ends[$1].minX - x, x - ends[$1].maxX) }) else { return x }
                return CGPoint(x: x, y: found.foot(of: n)).applying(level[n][word].move.inverted()).x
            }
            func back(_ word: ClosedRange<Double>) -> ClosedRange<Double> {
                let ends = [back(word.lowerBound), back(word.upperBound)]
                return min(ends[0], ends[1])...max(ends[0], ends[1])
            }
            let isPlaced = parts.allSatisfy { !$0.words.isEmpty }
            return PageLine(text: text, region: PageRect(lines[n].box), words: isPlaced ? parts.flatMap(\.words).map(back) : [])
        }
    }

    /// `ink` alone, black on white, large enough to be read.
    package static func picture(of ink: Ink) async -> CGImage? {
        let black = Ink(strokes: ink.strokes.map { $0.recolored(.black) })
        guard !black.bounds.isNull else { return nil }
        return await Renderer(assets: NoInkAssets()).reading(part: black.bounds.insetBy(dx: -12, dy: -12), layers: [], ink: black)
    }

    /// Part of a board, its pictures or its ink.
    private func look(at part: CGRect, _ layers: [Layer], _ ink: Ink, by renderer: Renderer) async throws -> [PageLine] {
        guard part.width > 0, part.height > 0 else { return [] }
        return try await read(await renderer.reading(part: part, layers: layers, ink: ink), showing: PageRect(part))
    }

    private func read(_ picture: CGImage?, showing region: PageRect) async throws -> [PageLine] {
        try Task.checkCancellation()
        guard let picture else { throw PageReadingFault.unreadable }
        let lines = try await recognizer.lines(in: picture, showing: region)
        try Task.checkCancellation()
        return lines
    }

    /// `ink` a line at a time, and what stands on no line, such as the labels
    /// of a drawing, from its strokes, and from its picture for as much as
    /// they do not give.
    private func handwriting(in ink: Ink, by renderer: Renderer) async throws -> [PageLine] {
        var lines: [PageLine] = [], rest = ink, read: StrokeReadout?
        if let found = HandwrittenLines(ink.strokes.map(WritingMark.init)) {
            let (written, readout) = try await self.read(ink, as: found, by: renderer)
            let own = Set(written.flatMap(\.strokes))
            (lines, rest, read) = (written.compactMap(\.line), Ink(strokes: ink.strokes.filter { !own.contains($0.id) }), readout)
        } else {
            read = try await strokes?.read(ink, lines: [])
        }
        try Task.checkCancellation()
        guard !rest.isEmpty else { return lines }
        let others = read?.lines ?? []
        if let read, let strokes, strokes.knowsEveryLanguage, !others.contains(where: \.isFormula), !(others.isEmpty && lines.isEmpty),
           read.unread <= Self.mostUnreadStrokes || read.unread * 4 <= ink.strokes.count {
            return Self.placing(others.map { [$0.line] }, among: lines)
        }
        let seen = try await look(at: rest.bounds.insetBy(dx: -12, dy: -12), [], rest, by: renderer)
        return Self.placing(Self.joining(others, with: seen).map { [$0] }, among: lines)
    }

    /// The lines of both: the strokes' where they read words, the picture's
    /// for a line they took for a formula, with the formula kept beside it,
    /// the picture's alone for one it sees in letters of another kind, and
    /// the picture's where they have no line.
    static func joining(_ read: [StrokeReadout.Line], with seen: [PageLine]) -> [PageLine] {
        var over: [Int: [PageLine]] = [:], alone: [PageLine] = []
        for line in seen {
            if let n = read.firstIndex(where: { $0.line.isBeside(line) }) { over[n, default: []].append(line) } else { alone.append(line) }
        }
        let lines = read.enumerated().map { n, read -> PageLine in
            guard let parts = over[n]?.sorted(by: { $0.region.x < $1.region.x }) else { return read.line }
            let isOther = !read.line.text.hasOtherLetters && parts.contains { $0.text.hasOtherLetters }
            guard read.isFormula || isOther else { return read.line }
            let isPlaced = parts.allSatisfy { !$0.words.isEmpty }
            return PageLine(
                text: parts.map(\.text).joined(separator: " "), region: PageRect(parts.reduce(read.line.region.rect) { $0.union($1.region.rect) }),
                kind: .handwriting, words: isPlaced ? parts.flatMap(\.words) : [], others: isOther ? [] : [read.line.text] + read.line.others
            )
        }
        return placing(alone.map { [$0] }, among: lines)
    }

    /// A text box's lines, a sticky note's, a shape's or an arrow's, broken where the page breaks
    /// them; nil for a layer that has none.
    static func typed(_ layer: Layer) -> [PageLine]? {
        if let note = layer.sticky { return note.text.map { typed($0).map { $0.on(layer) } } }
        guard let words = layer.words else { return nil }
        return typed(words.text).map { $0.on(words.toPage) }
    }

    private static func typed(_ text: TextLayer) -> [PageLine] {
        let attributed = TextTypesetting.attributed(text.runs, alignment: text.alignment, appearance: .light)
        let string = attributed.string as NSString
        return TextTypesetting.placedLines(attributed, width: text.rect.width).compactMap { placed in
            let range = CTLineGetStringRange(placed.line)
            let words = string.substring(with: NSRange(location: range.location, length: range.length))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !words.isEmpty else { return nil }
            var ascent: CGFloat = 0, descent: CGFloat = 0
            let width = CTLineGetTypographicBounds(placed.line, &ascent, &descent, nil)
            let left = text.rect.x + placed.x
            return PageLine(
                text: words, region: PageRect(x: left, y: text.rect.y + placed.baseline - ascent, width: width, height: ascent + descent), kind: .typed,
                words: string.wordRanges(in: range).map { word in
                    let edges = [word.location, word.location + word.length].map { left + CTLineGetOffsetForStringIndex(placed.line, $0, nil) }
                    return min(edges[0], edges[1])...max(edges[0], edges[1])
                }
            )
        }
    }

    /// Each box before the first written line that starts below its top, so
    /// a page of both reads from the top down.
    static func placing(_ boxes: [[PageLine]], among written: [PageLine]) -> [PageLine] {
        var lines: [PageLine] = []
        var waiting = boxes.filter { !$0.isEmpty }.sorted { ($0[0].region.y, $0[0].region.x) < ($1[0].region.y, $1[0].region.x) }[...]
        for line in written {
            while let box = waiting.first, box[0].region.y < line.region.y {
                lines += box
                waiting = waiting.dropFirst()
            }
            lines.append(line)
        }
        return lines + waiting.joined()
    }
}

/// What ink alone is drawn from.
private struct NoInkAssets: AssetReading {
    func readAsset(_ ref: AssetRef) async throws(FormatFault) -> Data { throw .invalidWrite("ink names no \(ref.fileName)") }
}

extension PageLine {
    /// The line of a sticky note's, which is in the note's points, where it is
    /// on the page: at the note's strip, for one that is folded.
    fileprivate func on(_ note: Layer) -> PageLine {
        if note.sticky?.isFolded == true { return PageLine(text: text, region: PageRect(CGRect(x: 0, y: 0, width: 1, height: 1).applying(note.placement.affine)), kind: kind, others: others) }
        return on(note.paperToPage)
    }

    fileprivate func on(_ toPage: CGAffineTransform) -> PageLine {
        guard !toPage.isIdentity else { return self }
        let level = abs(toPage.b) < 0.01 * abs(toPage.a)
        return PageLine(
            text: text, region: PageRect(region.rect.applying(toPage)), kind: kind,
            words: level && toPage.a > 0 ? words.map { ($0.lowerBound * toPage.a + toPage.tx)...($0.upperBound * toPage.a + toPage.tx) } : [], others: others
        )
    }

    /// Whether the reader ran the words of `line` together, as it does with
    /// those beside a formula: it has half as many as stand apart, or fewer.
    fileprivate func isRunTogether(in line: HandwrittenLines.Line) -> Bool {
        line.words.count >= 3 && text.split(whereSeparator: \.isWhitespace).count * 2 <= line.words.count
    }

    /// With its words where those of `line` are, if it does not say and has as
    /// many.
    fileprivate func placed(on line: HandwrittenLines.Line, runsLeft: Bool) -> PageLine {
        guard words.isEmpty, text.split(whereSeparator: \.isWhitespace).count == line.words.count else { return self }
        let places = line.words.map { Double($0.box.minX)...Double($0.box.maxX) }
        return PageLine(text: text, region: region, kind: kind, words: runsLeft ? places.reversed() : places, others: others)
    }

    /// Whether `other` is the same line of the page: level with it, and over
    /// or under half of the shorter of the two.
    fileprivate func isBeside(_ other: PageLine) -> Bool {
        let a = region.rect, b = other.region.rect
        let up = min(a.maxY, b.maxY) - max(a.minY, b.minY), across = min(a.maxX, b.maxX) - max(a.minX, b.minX)
        return up * 2 > min(a.height, b.height) && across * 2 > min(a.width, b.width)
    }
}

extension String {
    /// Whether it has a letter that is not a Latin one.
    fileprivate var hasOtherLetters: Bool {
        unicodeScalars.contains { $0.value > 0x24F && !(0x1E00...0x1EFF).contains($0.value) && $0.properties.isAlphabetic }
    }
}

extension NSString {
    /// The stretches of `range` with no space in them.
    fileprivate func wordRanges(in range: CFRange) -> [NSRange] {
        var words: [NSRange] = []
        var start = range.location
        let end = range.location + range.length
        while start < end {
            let gap = rangeOfCharacter(from: .whitespacesAndNewlines, options: [], range: NSRange(location: start, length: end - start))
            let stop = gap.location == NSNotFound ? end : gap.location
            if stop > start { words.append(NSRange(location: start, length: stop - start)) }
            start = gap.location == NSNotFound ? end : gap.location + gap.length
        }
        return words
    }
}

/// The writing on a board in the clumps it was written in. Two clumps may be
/// a wall apart and one ten times the size of the other, and each is read at
/// the size its own writing is.
enum WritingClumps {
    struct Clump {
        let ink: Ink
        /// What is around it, with a margin.
        let region: CGRect
    }

    /// Strokes with less than a few lines between them are one clump. A
    /// stroke as long as a paragraph is wide is a frame or an arrow, which
    /// would join what it is drawn round, and it is left out.
    static func clumps(of strokes: [InkStroke]) -> [Clump] {
        let sizes = strokes.map { max($0.bounds.width, $0.bounds.height) }.filter { $0 > 0 }.sorted()
        guard !sizes.isEmpty else { return [] }
        let median = max(sizes[sizes.count / 2], 1), cell = median * 4
        struct Cell: Hashable { let x: Int, y: Int }
        func cells(_ rect: CGRect) -> [Cell] {
            (Int((rect.minX / cell).rounded(.down))...Int((rect.maxX / cell).rounded(.down))).flatMap { x in
                (Int((rect.minY / cell).rounded(.down))...Int((rect.maxY / cell).rounded(.down))).map { Cell(x: x, y: $0) }
            }
        }
        var written: [Cell: [Int]] = [:]
        let kept = strokes.filter { max($0.bounds.width, $0.bounds.height) < median * 40 }
        for (n, stroke) in kept.enumerated() {
            for cell in cells(stroke.bounds) { written[cell, default: []].append(n) }
        }
        var clump = [Int?](repeating: nil, count: kept.count), count = 0
        for start in kept.indices where clump[start] == nil {
            var next = [start]
            clump[start] = count
            while let n = next.popLast() {
                for near in cells(kept[n].bounds.insetBy(dx: -cell / 2, dy: -cell / 2)) {
                    for other in written.removeValue(forKey: near) ?? [] where clump[other] == nil {
                        clump[other] = count
                        next.append(other)
                    }
                }
            }
            count += 1
        }
        return Dictionary(grouping: kept.indices, by: { clump[$0]! }).sorted { $0.key < $1.key }.map { _, members in
            let ink = Ink(strokes: members.map { kept[$0] })
            return Clump(ink: ink, region: ink.bounds.insetBy(dx: -median, dy: -median))
        }
    }
}
