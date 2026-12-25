import CoreGraphics
import Foundation
import TNCore

/// What a new text is typed with: the text tool's style, alignment and way
/// of typing, whichever tool is in hand, since a finger's double tap types
/// without putting the pen down.
package struct TextTyping: Sendable, Equatable {
    package let style: TextStyle
    package let alignment: TextAlignment
    package let mode: TextMode

    package init(style: TextStyle, alignment: TextAlignment, mode: TextMode) {
        self.style = style
        self.alignment = alignment
        self.mode = mode
    }

    package static let builtIn = TextTyping(style: .body, alignment: .leading, mode: .free)
}

/// Words with what each of their paragraphs is, on no page: what runs over
/// from one page's text to the next's.
package struct TextPassage: Sendable, Equatable {
    package let runs: [TextRun]
    /// One for each paragraph, always.
    package let paragraphs: [TextParagraph]

    package init(runs: [TextRun], paragraphs: [TextParagraph]) {
        TNPrecondition.require(
            paragraphs.count == TextLayer.paragraphCount(of: runs.map(\.string).joined()),
            "a passage of \(TextLayer.paragraphCount(of: runs.map(\.string).joined())) paragraphs was given \(paragraphs.count) kinds"
        )
        self.runs = runs
        self.paragraphs = paragraphs
    }

    package var string: String { runs.map(\.string).joined() }

    /// Cut in two at a UTF-16 offset. At the start of a paragraph the line
    /// end before it goes, so neither part has an empty one it did not have.
    package func split(at offset: Int) -> (before: TextPassage, after: TextPassage) {
        var before: [TextRun] = [], after: [TextRun] = [], location = 0
        for run in runs {
            let string = run.string as NSString, cut = min(max(offset - location, 0), string.length)
            if cut > 0 { before.append(TextRun(string: string.substring(to: cut), style: run.style)) }
            if cut < string.length { after.append(TextRun(string: string.substring(from: cut), style: run.style)) }
            location += string.length
        }
        let index = before.map(\.string).joined().utf16.count { $0 == 0x0A }
        let atStart = before.last?.string.hasSuffix("\n") == true
        if atStart, let last = before.popLast(), last.string.utf16.count > 1 {
            before.append(TextRun(string: String(last.string.dropLast()), style: last.style))
        }
        return (
            TextPassage(runs: before, paragraphs: Array(paragraphs[0 ..< (atStart ? index : index + 1)])),
            TextPassage(runs: after, paragraphs: Array(paragraphs[index...]))
        )
    }

    /// This, then `next` on the line after it.
    package func followed(by next: TextPassage) -> TextPassage {
        guard !next.string.isEmpty || next.paragraphs.contains(where: { $0 != .body }) else { return self }
        let style = runs.last?.style ?? next.runs.first?.style ?? .body
        return TextPassage(runs: runs + [TextRun(string: "\n", style: style)] + next.runs, paragraphs: paragraphs + next.paragraphs)
    }
}

extension TextLayer {
    package var passage: TextPassage {
        TextPassage(runs: runs, paragraphs: paragraphs.isEmpty ? Array(repeating: .body, count: Self.paragraphCount(of: string)) : paragraphs)
    }

    package func with(_ passage: TextPassage, rect: PageRect) -> TextLayer {
        TextLayer(
            rect: rect, runs: passage.runs, alignment: alignment, mode: mode, paragraphs: passage.paragraphs, spacing: spacing, hugs: hugs
        )
    }

    /// The same text with one checklist item ticked, or not again; nil for a
    /// paragraph that is no such item.
    package func ticking(_ paragraph: Int) -> TextLayer? {
        if mode == .markdown {
            let ranges = TextTypesetting.paragraphRanges(of: string as NSString)
            guard ranges.indices.contains(paragraph) else { return nil }
            let line = (string as NSString).substring(with: ranges[paragraph]), kind = MarkdownText.parse(line).kind
            guard TextTypesetting.isTick(kind) else { return nil }
            // `- [ ] `: the fourth character is the tick.
            let at = ranges[paragraph].location + 3
            var location = 0
            return with(runs: runs.map { run in
                let string = NSMutableString(string: run.string), here = NSRange(location: location, length: string.length)
                location += string.length
                guard NSLocationInRange(at, here) else { return run }
                string.replaceCharacters(in: NSRange(location: at - here.location, length: 1), with: kind == .done ? " " : "x")
                return TextRun(string: string as String, style: run.style)
            })
        }
        guard paragraphs.indices.contains(paragraph), TextTypesetting.isTick(paragraphs[paragraph]) else { return nil }
        var ticked = paragraphs
        ticked[paragraph] = ticked[paragraph] == .done ? .todo : .done
        return with(TextPassage(runs: runs, paragraphs: ticked), rect: rect)
    }
}

extension TextLayer {
    /// The same words a checklist, a row for each line there is anything on;
    /// nil when they are one already. A heading stays what it is.
    package var asChecklist: TextLayer? {
        if mode == .markdown {
            let whole = string as NSString
            let ranges = TextTypesetting.paragraphRanges(of: whole).filter { range in
                let line = whole.substring(with: range)
                return !line.allSatisfy(\.isWhitespace) && [.body, .bullet].contains(MarkdownText.parse(line).kind)
            }
            guard !ranges.isEmpty else { return nil }
            var next = runs
            for range in ranges.reversed() {
                let isBullet = MarkdownText.parse(whole.substring(with: range)).kind == .bullet
                var location = 0
                for (n, run) in next.enumerated() {
                    let length = run.string.utf16.count
                    guard range.location >= location, range.location < location + length else { location += length; continue }
                    let string = NSMutableString(string: run.string), at = range.location - location
                    if isBullet, at + 1 < string.length { string.insert("[ ] ", at: min(at + 2, string.length)) } else { string.insert("- [ ] ", at: at) }
                    next[n] = TextRun(string: string as String, style: run.style)
                    break
                }
            }
            return with(runs: next)
        }
        let ranges = TextTypesetting.paragraphRanges(of: string as NSString), before = passage.paragraphs
        guard ranges.count == before.count else { return nil }
        let kinds = zip(before, ranges).map { kind, range -> TextParagraph in
            guard [.body, .bullet, .small, .quote].contains(kind), !(string as NSString).substring(with: range).allSatisfy(\.isWhitespace) else { return kind }
            return .todo
        }
        return kinds == before ? nil : with(TextPassage(runs: runs, paragraphs: kinds), rect: rect)
    }
}

extension TextTypesetting {
    /// The paragraph whose checklist circle is at `point`, in page points.
    package static func tick(at point: CGPoint, in text: TextLayer) -> Int? {
        let shown = shown(text, appearance: .light)
        let ranges = paragraphRanges(of: shown.string as NSString)
        for line in placedLines(shown, width: CGFloat(text.rect.width)) {
            let start = line.range.location
            guard let paragraph = ranges.firstIndex(where: { $0.location == start && $0.length > 0 }),
                  let kind = shown.attribute(paragraphKey, at: start, effectiveRange: nil) as? TextParagraph, isTick(kind),
                  let style = shown.attribute(styleKey, at: start, effectiveRange: nil) as? TextStyle else { continue }
            let circle = CGRect(
                x: CGFloat(text.rect.x) - 8, y: CGFloat(text.rect.y) + line.top, width: indent(of: kind, size: style.size) + 8, height: line.height
            )
            if circle.contains(point) { return paragraph }
        }
        return nil
    }

    /// Where a paragraph is in the box, its circle with it, in the box's
    /// points.
    static func rect(ofParagraph paragraph: Int, in text: TextLayer) -> CGRect? {
        let shown = shown(text, appearance: .light), ranges = paragraphRanges(of: shown.string as NSString)
        guard ranges.indices.contains(paragraph) else { return nil }
        let own = placedLines(shown, width: CGFloat(text.rect.width)).filter { NSLocationInRange($0.range.location, ranges[paragraph]) }
        guard let first = own.first, let last = own.last else { return nil }
        return CGRect(x: text.rect.x, y: text.rect.y + first.top, width: text.rect.width, height: last.top + last.height - first.top)
    }

    /// The UTF-16 offset of the first line that ends lower than `height`,
    /// or nil when every line fits.
    package static func firstLine(past height: CGFloat, of text: TextLayer) -> Int? {
        placedLines(shown(text, appearance: .light), width: CGFloat(text.rect.width))
            .first { $0.top + $0.height > height + 0.5 }
            .map(\.range.location)
    }
}

extension PageGeometry {
    /// The margin the page's own column of text keeps on every side.
    package var textMargin: Double { (width * 0.09).rounded() }
    /// The lowest the column goes before it runs on to the next page.
    package var textFoot: Double { height - textMargin }
}
