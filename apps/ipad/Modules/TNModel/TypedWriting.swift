import CoreGraphics
import Foundation

/// Handwriting that has been read, and what it takes to put typed words where
/// it is: where its lines are, how tall its letters are, and its colors.
package struct TypedWriting: Sendable, Equatable {
    /// A line of it as a reader has it.
    package struct Read: Sendable {
        /// Nil where nothing could read it.
        package let text: String?
        package let region: CGRect
        package let strokes: [StrokeID]
        /// How many lines were left blank over it.
        package let blanks: Int

        package init(_ text: String?, in region: CGRect, strokes: [StrokeID], blanks: Int = 0) {
            self.text = text
            self.region = region
            self.strokes = strokes
            self.blanks = blanks
        }
    }

    package struct Line: Sendable, Equatable {
        /// Nil where it could not be read. It stays on the page as it was
        /// written, and its place among the words stays empty.
        package let text: String?
        /// What most of the line is written in.
        package let color: RGBA8
        package let strokes: [StrokeID]
        /// What it stands on.
        let foot: Double
        /// A checklist's, for the first line of a task.
        package let kind: TextParagraph
    }

    /// In reading order.
    package let lines: [Line]
    /// Each line of `words`: which of `lines` it is, or a blank one.
    private let rows: [Int?]
    /// The height of a small letter.
    package let unit: Double
    /// The left of them all.
    package let left: Double

    package var words: String { rows.map { $0.flatMap { lines[$0].text } ?? "" }.joined(separator: "\n") }
    package var unread: Int { lines.count { $0.text == nil } }

    /// `read` is what the lines say, in reading order. Nil when none of them
    /// says anything.
    package init?(_ read: [Read], of ink: [InkStroke]) {
        let writing = ink.filter(\.writes)
        let read = read.map { line in
            (line, text: line.text.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.flatMap { $0.isEmpty ? nil : $0 })
        }
        guard read.contains(where: { $0.text != nil }), !writing.isEmpty else { return nil }
        let found = HandwrittenLines(writing.map(WritingMark.init))
        var foots: [StrokeID: Double] = [:]
        for line in found?.lines ?? [] {
            for word in line.words { for mark in word.marks { foots[writing[mark].id] = line.foot(at: (line.left + line.right) / 2) } }
        }
        let byID = Dictionary(uniqueKeysWithValues: writing.map { ($0.id, $0) })
        // Each task is a row where its circle is, or its first word when a
        // circle beside another column is nearer that one's lines.
        var kinds: [Int: TextParagraph] = [:]
        for circle in ink where circle.task?.part == .circle {
            let task = circle.task!.id, own = read.indices.filter { n in read[n].0.strokes.contains { byID[$0]?.task?.id == task } }
            func off(_ n: Int) -> Double { abs(read[n].0.region.midY - circle.bounds.midY) }
            guard let row = own.min(by: { off($0) < off($1) }) else { continue }
            kinds[row] = ink.contains { $0.id == task.check } ? .done : .todo
        }
        lines = read.enumerated().map { n, read in
            let (line, text) = read, own = line.strokes.compactMap { byID[$0] }
            return Line(
                text: text, color: Self.color(of: own.isEmpty ? writing : own, in: own.isEmpty ? line.region : .infinite), strokes: line.strokes,
                foot: line.strokes.lazy.compactMap { foots[$0] }.first ?? line.region.maxY, kind: kinds[n] ?? .body
            )
        }
        rows = read.indices.flatMap { n in Array(repeating: nil, count: n == 0 ? 0 : read[n].0.blanks) + [n] }
        unit = found?.unit ?? read[0].0.region.height / 2.2
        left = read.map { Double($0.0.region.minX) }.min() ?? 0
    }

    /// `words` a line at a time, with which of the writing's lines each is as
    /// long as there are as many as there were.
    private func paired(_ words: String) -> [(text: Substring, line: Line?)] {
        let texts = words.split(separator: "\n", omittingEmptySubsequences: false)
        return texts.enumerated().map { n, text in (text, texts.count == rows.count ? rows[n].map { lines[$0] } : nil) }
    }

    /// The strokes `words` take the place of: those of the lines that were
    /// read, and of one that was not once its words are typed in. A drawing
    /// among the writing, an arrow across it and a highlight are not among
    /// them.
    package func strokes(saying words: String) -> [StrokeID] {
        let typed = Set(paired(words).flatMap { row in row.text.allSatisfy(\.isWhitespace) ? [] : row.line?.strokes ?? [] })
        return lines.flatMap { line in line.text != nil || !typed.isDisjoint(with: line.strokes) ? line.strokes : [] }
    }

    /// What the first of `words` stands on, and, where a line stays on the page
    /// as it was written between two of them, how far apart the lines were
    /// written: the words are put as far apart, for it to stand in its gap.
    private func place(of words: String) -> (foot: Double, apart: Double?) {
        let rows = paired(words), typed = rows.indices.filter { !rows[$0].text.allSatisfy(\.isWhitespace) }
        guard let first = typed.first, let last = typed.last else { return (lines[0].foot, nil) }
        guard let top = rows[first].line else { return ((lines.first { $0.text != nil } ?? lines[0]).foot, nil) }
        guard rows[first...last].contains(where: { $0.line?.text == nil && $0.line != nil && $0.text.allSatisfy(\.isWhitespace) }), let foot = rows[last].line?.foot else { return (top.foot, nil) }
        let apart = (foot - top.foot) / Double(last - first)
        return (top.foot, PageTemplate.spacings.contains(apart) ? apart : nil)
    }

    /// The color most of the ink over `region` is in, by how long its lines
    /// are.
    package static func color(of writing: [InkStroke], in region: CGRect) -> RGBA8 {
        var lengths: [RGBA8: Double] = [:]
        func add(_ strokes: some Sequence<InkStroke>) {
            for stroke in strokes { lengths[stroke.pen.color, default: 0] += max(stroke.bounds.width, stroke.bounds.height) }
        }
        add(writing.lazy.filter { region.contains(CGPoint(x: $0.bounds.midX, y: $0.bounds.midY)) })
        if lengths.isEmpty { add(writing) }
        return lengths.max { ($0.value, $1.key.hex) < ($1.value, $0.key.hex) }?.key ?? .black
    }

    /// `words` as a text box where the writing was, as tall as it, a line for
    /// each of its lines, in `font`. Smaller where a line would not fit
    /// between its left and the edge of the page, and on ruled paper where
    /// it is only a little too tall to stand between the rules.
    package func box(saying words: String, font: TextFont, rules: (first: Double, spacing: Double)?, on page: PageGeometry) -> TextLayer {
        let margin = 8.0, widest = max(page.width - left - margin, min(120, page.width - 2 * margin))
        let place = place(of: words), words = words.trimmingCharacters(in: .whitespacesAndNewlines)
        let apart = rules.map { rules in
            let apart = max(1, ((place.apart ?? 0) / rules.spacing).rounded()) * rules.spacing
            return PageTemplate.spacings.contains(apart) ? apart : rules.spacing
        } ?? place.apart
        let size = size(of: words, font: font, scale: 1, spacing: apart, widest: widest)
        let style = TextStyle.body.with(font: font, size: size)
        let spacing = apart.flatMap { TextTypesetting.lineHeight(of: style) <= $0 ? $0 : nil }
        let made = text(words, font: font, size: size, spacing: spacing, in: TextLayer.newBox)
        let fitted = TextTypesetting.size(of: made, width: widest)
        let descent = TextTypesetting.descent(of: style)
        let top: Double = if let spacing {
            // On the rule the writing stood nearest.
            (rules.map { $0.first + max(0, ((place.foot - $0.first) / $0.spacing).rounded()) * $0.spacing } ?? place.foot) - spacing + descent.rounded(.down)
        } else {
            place.foot + descent - TextTypesetting.lineHeight(of: style)
        }
        let height = Double(fitted.height)
        return text(words, font: font, size: size, spacing: spacing, in: PageRect(
            x: max(margin, min(left, page.width - margin - widest)), y: max(0, min(top, page.height - height)), width: min(Double(fitted.width) + 2, widest), height: height
        ))
    }

    /// `words` as they go on the sticky note the writing is on, `scale` times
    /// as large on the page as its own points and `width` across.
    package func words(saying words: String, font: TextFont, onPaper width: Double, scale: Double) -> TextLayer {
        let column = StickyNote.column(on: width), words = words.trimmingCharacters(in: .whitespacesAndNewlines)
        return text(words, font: font, size: size(of: words, font: font, scale: scale, spacing: nil, widest: column.width), spacing: nil, in: column)
    }

    /// The size whose small letters are as tall as the writing's, or as much
    /// smaller as the lines need to be.
    private func size(of words: String, font: TextFont, scale: Double, spacing: Double?, widest: Double) -> Double {
        let probe = TextStyle.body.with(font: font, size: 100)
        let natural = min(max(unit / scale / (TextTypesetting.xHeight(of: probe) / probe.size), Self.sizes.lowerBound), Self.sizes.upperBound)
        var size = natural
        if let spacing {
            let tall = TextTypesetting.lineHeight(of: probe.with(size: size))
            if tall > spacing, spacing > 0.7 * tall { size *= spacing / tall }
            while TextTypesetting.lineHeight(of: probe.with(size: size)) > spacing, size > 0.65 * natural, size > Self.sizes.lowerBound { size -= 0.5 }
        }
        let whole = TextTypesetting.size(of: text(words, font: font, size: size, spacing: nil, in: TextLayer.newBox), width: 100_000).width + 2
        if whole > widest { size = max(size * widest / whole, 0.6 * natural, Self.sizes.lowerBound) }
        return max((size * 2).rounded(.down) / 2, Self.sizes.lowerBound)
    }

    /// What a run may be set at when it stands for writing, in points.
    private static let sizes = 6.0...96

    /// Each line in the color it was written in, and a task's a checklist's
    /// row, for as long as there are the lines that were read.
    private func text(_ words: String, font: TextFont, size: Double, spacing: Double?, in rect: PageRect) -> TextLayer {
        let lines = lines.filter { $0.text != nil }
        let main = Dictionary(grouping: lines, by: \.color).max { $0.value.count < $1.value.count }?.key ?? .black
        let paragraphs = words.split(separator: "\n", omittingEmptySubsequences: false)
        let written = paragraphs.indices.filter { !paragraphs[$0].allSatisfy(\.isWhitespace) }
        var colors: [Int: RGBA8] = [:], kinds = [TextParagraph](repeating: .body, count: paragraphs.count)
        if written.count == lines.count {
            for (n, line) in zip(written, lines) { (colors[n], kinds[n]) = (line.color, line.kind) }
        } else if lines.allSatisfy({ $0.kind != .body }) {
            for n in written { kinds[n] = .todo }
        }
        let runs = paragraphs.enumerated().map { n, words in
            TextRun(string: words + (n < paragraphs.count - 1 ? "\n" : ""), style: TextStyle.body.with(font: font, size: size, color: colors[n] ?? main))
        }
        return TextLayer(rect: rect, runs: TextRun.merging(runs), alignment: .leading, paragraphs: kinds, spacing: spacing, hugs: true)
    }
}

extension TextLayer {
    /// These words and then `other`, which begins a line of its own.
    package func followed(by other: TextLayer) -> TextLayer {
        guard let last = runs.last else { return other }
        var before = runs
        if !last.string.hasSuffix("\n") {
            before[before.count - 1] = TextRun(string: last.string + "\n", style: last.style)
        }
        let paragraphs = passage.paragraphs.prefix(Self.paragraphCount(of: before.map(\.string).joined()) - 1) + other.passage.paragraphs
        return TextLayer(rect: rect, runs: TextRun.merging(before + other.runs), alignment: alignment, mode: mode, paragraphs: Array(paragraphs), spacing: spacing, hugs: hugs)
    }
}
