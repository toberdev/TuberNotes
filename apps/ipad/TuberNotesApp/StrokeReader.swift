import CoreGraphics
import Foundation
import PencilKit
import TNModel
import TNRender

/// The system's stroke recognizer, in iOS 27 and later: the one use the app
/// has for PencilKit, whose strokes it reads and whose canvas it has no part
/// in (`Docs/Contract.md`, *Structure*). Offline, in the languages it knows,
/// and it does not say how sure it is.
struct StrokeReader: StrokeReading {
    /// How tall writing is made before it is read, in points: the median
    /// stroke. Under 9 the recognizer reads next to nothing, and from there
    /// to 90 it reads alike.
    static let readingHeight: CGFloat = 24
    /// Asked for a drawing it was just given, it now and then answers with
    /// nothing or with some of the lines, and answers in full when asked
    /// again.
    static let mostAsks = 4
    /// The readings of one line kept beside the first, best first.
    static let mostOthers = 3

    private let languages: [Locale.Language]
    let knowsEveryLanguage: Bool

    /// Nil where there is none: before iOS 27, and for a person who writes
    /// none of the languages it knows, whose words it would take for others.
    init?(languages: [Locale.Language]) {
        let known = Self.knownLanguages
        self.languages = languages.compactMap { asked in known.first { $0.isWrittenAs(asked) } }
        knowsEveryLanguage = self.languages.count == languages.count
        guard !self.languages.isEmpty else { return nil }
    }

    /// The languages it can be asked for, none before iOS 27.
    static var knownLanguages: [Locale.Language] {
        // Not in the SDK of an Xcode before 27, as nothing of it below is.
        #if compiler(>=6.4)
        guard #available(iOS 27, *) else { return [] }
        return Array(PKStrokeRecognizer.supportedLanguages)
        #else
        return []
        #endif
    }

    var version: String {
        #if compiler(>=6.4)
        guard #available(iOS 27, *) else { return "" }
        return "\(PKStrokeRecognizer.recognitionVersion)"
        #else
        return ""
        #endif
    }

    func read(_ ink: Ink, lines given: [[StrokeID]]) async throws -> StrokeReadout {
        #if compiler(>=6.4)
        guard #available(iOS 27, *) else { return StrokeReadout(given: given.map { _ in nil }, lines: [], unread: ink.strokes.count) }
        let scale = Self.scale(for: ink)
        let strokes = ink.strokes.map { Self.strokes(of: $0, scale: scale) }, drawing = PKDrawing(strokes: strokes.flatMap(\.self))
        let recognizer = PKStrokeRecognizer(preferredLanguages: languages)
        await recognizer.updateDrawing(drawing)
        // Read whole when two answers in a row agree, or one has every
        // stroke in it.
        var found: [Found] = []
        for ask in 1...Self.mostAsks {
            try Task.checkCancellation()
            let answer = await Self.found(by: recognizer)
            let isSettled = answer == found && ask > 1
            found = answer
            if isSettled || Set(answer.flatMap(\.strokes)).count == drawing.strokes.count { break }
            if ask < Self.mostAsks { try await Task.sleep(for: .milliseconds(80)) }
        }
        try Task.checkCancellation()
        let groups = Self.grouped(found)
        let places = await Self.places(of: Set(groups.flatMap { $0.text.split(separator: " ").map(String.init) }), by: recognizer)
        func line(_ group: Group, saying text: String? = nil, others: [String]? = nil, in bounds: CGRect? = nil) -> StrokeReadout.Line {
            StrokeReadout.Line(
                PageLine(
                    text: text ?? group.text, region: PageRect(bounds ?? group.bounds.applying(CGAffineTransform(scaleX: 1 / scale, y: 1 / scale))), kind: .handwriting,
                    words: text == nil ? Self.words(of: group, among: places).map { ($0.lowerBound / scale)...($0.upperBound / scale) } : [], others: others ?? group.others
                ),
                isFormula: group.isFormula
            )
        }
        guard !given.isEmpty else {
            return StrokeReadout(lines: groups.map { line($0) }, unread: drawing.strokes.count - groups.reduce(0) { $0 + $1.strokes.count })
        }

        // Its own readings are the better ones, in the language the line is
        // in and with what else it may say, so they are taken where it has
        // the same line. Where it has not, it is asked what those strokes say.
        var pieces: [StrokeID: [UUID]] = [:], left = drawing.strokes.map(\.id)[...]
        for (stroke, parts) in zip(ink.strokes, strokes) {
            pieces[stroke.id] = Array(left.prefix(parts.count))
            left = left.dropFirst(parts.count)
        }
        let bounds = Dictionary(uniqueKeysWithValues: ink.strokes.map { ($0.id, $0.bounds) })
        var said: [StrokeReadout.Line?] = [], covered: Set<UUID> = [], waits = Self.mostAsks - 1
        for strokes in given {
            let mine = Set(strokes.flatMap { pieces[$0] ?? [] }), place = strokes.reduce(CGRect.null) { $0.union(bounds[$1] ?? .null) }
            covered.formUnion(mine)
            let own = groups.first { $0.isOf(mine) }
            // A word it left out makes it shorter than what they all say.
            if let own, mine.isSubset(of: own.strokes) {
                said.append(line(own, in: place))
                continue
            }
            let asked = try await Self.text(of: mine, by: recognizer, waits: &waits)
            func words(_ text: String) -> Int { text.split { !$0.isLetter && !$0.isNumber }.count }
            if let own, asked.map({ words($0) <= words(own.text) }) ?? true {
                said.append(line(own, in: place))
            } else if let asked {
                said.append(own.map { line($0, saying: asked, others: [$0.text] + $0.others, in: place) } ?? StrokeReadout.Line(PageLine(text: asked, region: PageRect(place))))
            } else {
                said.append(nil)
            }
        }
        let rest = groups.filter { $0.strokes.isDisjoint(with: covered) }
        return StrokeReadout(
            given: said, lines: rest.map { line($0) }, unread: drawing.strokes.count - covered.count - rest.reduce(0) { $0 + $1.strokes.count }
        )
        #else
        return StrokeReadout(given: given.map { _ in nil }, lines: [], unread: ink.strokes.count)
        #endif
    }

    /// What some strokes of the drawing say, whatever lines it has them in.
    /// `waits` is how many times more it may be waited for, over the whole of
    /// a page: a page of what it can't read is not to take a second a line.
    #if compiler(>=6.4)
    @available(iOS 27, *)
    private static func text(of strokes: Set<UUID>, by recognizer: PKStrokeRecognizer, waits: inout Int) async throws -> String? {
        guard !strokes.isEmpty else { return nil }
        while true {
            try Task.checkCancellation()
            let text = (await recognizer.recognizedText(strokeIDs: strokes) ?? "").split(whereSeparator: \.isWhitespace).joined(separator: " ")
            if !text.isEmpty { return text }
            guard waits > 0 else { return nil }
            waits -= 1
            try await Task.sleep(for: .milliseconds(80))
        }
    }
    #endif

    // MARK: Strokes as PencilKit has them

    static func scale(for ink: Ink) -> CGFloat {
        let heights = ink.strokes.map(\.bounds.height).filter { $0 > 0 }.sorted()
        guard !heights.isEmpty else { return 1 }
        return min(max(readingHeight / heights[heights.count / 2], 0.05), 20)
    }

    /// `ink` as a drawing, `scale` times its size: where the pen went and
    /// when, which is all that is read. A stroke an eraser went over is what
    /// it left, a stroke each, its times made up, since the ink left does
    /// not say when it was drawn.
    @available(iOS 27, *)
    static func drawing(of ink: Ink, scale: CGFloat) -> PKDrawing { PKDrawing(strokes: ink.strokes.flatMap { strokes(of: $0, scale: scale) }) }

    @available(iOS 27, *)
    private static func strokes(of stroke: InkStroke, scale: CGFloat) -> [PKStroke] {
        let grow = CGAffineTransform(scaleX: scale, y: scale)
        func point(_ place: CGPoint, at time: TimeInterval) -> PKStrokePoint {
            PKStrokePoint(location: place.applying(grow), timeOffset: time, size: CGSize(width: 2, height: 2), opacity: 1, force: 1, azimuth: 0, altitude: .pi / 2)
        }
        let began = Date(timeIntervalSince1970: Double(stroke.created) / 1000)
        if stroke.mask.isEmpty {
            let affine = stroke.transform.affine
            let points = stroke.samples.map { point($0.point.applying(affine), at: Double($0.t) / 10_000) }
            return [PKStroke(ink: PKInk(.pen), path: PKStrokePath(controlPoints: points, creationDate: began))]
        }
        return stroke.pageLines.map { line in
            PKStroke(ink: PKInk(.pen), path: PKStrokePath(controlPoints: line.enumerated().map { point($1, at: Double($0) / 240) }, creationDate: began))
        }
    }

    // MARK: Lines out of what it finds

    /// One reading of one stretch of writing.
    struct Found: Equatable {
        /// Its place among the readings: the recognizer gives a line's best
        /// first, and the lines down the page.
        let order: Int
        let text: String
        let bounds: CGRect
        let strokes: Set<UUID>
    }

    struct Group: Equatable {
        var bounds: CGRect
        var strokes: Set<UUID>
        var readings: [Found]

        /// Whether it is the line of `line`: nearly all of either is of both.
        func isOf(_ line: Set<UUID>) -> Bool { strokes.intersection(line).count * 10 >= 8 * max(strokes.count, line.count) }

        private var plain: [String] { readings.map(\.text).filter { !StrokeReader.isSpelledOut($0) } }
        var isFormula: Bool { readings.contains { StrokeReader.isSpelledOut($0.text) } }
        var text: String { plain.first ?? readings[0].text.split(separator: " ").filter { !$0.hasPrefix("\\") }.joined() }
        var others: [String] {
            var seen: Set<String> = [text.lowercased()]
            return Array(plain.dropFirst().filter { seen.insert($0.lowercased()).inserted }.prefix(StrokeReader.mostOthers))
        }
    }

    /// Everything it reads, and where. The one list it gives has no places,
    /// so each line of it is searched for. On the recognizer's own actor,
    /// which its results do not leave.
    #if compiler(>=6.4)
    @available(iOS 27, *)
    private static func found(by recognizer: isolated PKStrokeRecognizer) async -> [Found] {
        var found: [Found] = [], seen: Set<Substring> = []
        for line in (await recognizer.indexableContent ?? "").split(separator: "\n") where seen.insert(line).inserted {
            for hit in await recognizer.search(String(line)) {
                found.append(Found(order: seen.count, text: String(line), bounds: hit.bounds, strokes: hit.strokes))
            }
        }
        return found
    }
    #endif

    /// The readings of each line together. A reading as short as a word is
    /// found inside other lines too, and there it is no line.
    static func grouped(_ found: [Found]) -> [Group] {
        var groups: [Group] = []
        for reading in found.enumerated().sorted(by: { ($1.element.strokes.count, $0.offset) < ($0.element.strokes.count, $1.offset) }).map(\.element) where !reading.strokes.isEmpty {
            if let n = groups.firstIndex(where: { !$0.strokes.isDisjoint(with: reading.strokes) }) {
                guard reading.strokes.intersection(groups[n].strokes).count * 10 >= groups[n].strokes.count * 7 else { continue }
                groups[n].readings.append(reading)
                groups[n].bounds = groups[n].bounds.union(reading.bounds)
            } else {
                groups.append(Group(bounds: reading.bounds, strokes: reading.strokes, readings: [reading]))
            }
        }
        for n in groups.indices { groups[n].readings.sort { $0.order < $1.order } }
        return groups.sorted { ($0.readings[0].order, $0.bounds.minY) < ($1.readings[0].order, $1.bounds.minY) }
    }

    /// A formula is given as its symbols, a space between, some of them
    /// commands: `f \left( x \right) = 2 x`.
    static func isSpelledOut(_ text: String) -> Bool {
        let parts = text.split(separator: " ")
        return parts.count > 2 && parts.count { $0.count == 1 || $0.hasPrefix("\\") } * 10 >= parts.count * 6
    }

    #if compiler(>=6.4)
    @available(iOS 27, *)
    private static func places(of words: Set<String>, by recognizer: isolated PKStrokeRecognizer) async -> [String: [Found]] {
        var places: [String: [Found]] = [:]
        for word in words {
            places[word] = await recognizer.search(word, fullWordsOnly: true, caseMatchingOnly: true).map {
                Found(order: 0, text: word, bounds: $0.bounds, strokes: $0.strokes)
            }
        }
        return places
    }
    #endif

    /// Where each word of the line is, from side to side, or none when one
    /// of them is not found.
    static func words(of group: Group, among places: [String: [Found]]) -> [ClosedRange<Double>] {
        var used: [String: Int] = [:]
        var words: [ClosedRange<Double>] = []
        for word in group.text.split(separator: " ").map(String.init) {
            let here = (places[word] ?? []).filter { $0.strokes.isSubset(of: group.strokes) }.sorted { $0.bounds.minX < $1.bounds.minX }
            let n = used[word, default: 0]
            guard here.indices.contains(n) else { return [] }
            used[word] = n + 1
            words.append(here[n].bounds.minX...here[n].bounds.maxX)
        }
        return zip(words, words.dropFirst()).allSatisfy({ $0.lowerBound <= $1.lowerBound }) ? words : []
    }
}
