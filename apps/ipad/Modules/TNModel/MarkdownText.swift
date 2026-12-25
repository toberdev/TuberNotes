import Foundation

/// The Markdown a text box can be typed in: headings, lists, checklists and
/// quotes by what a line starts with, and bold, italic, highlight and code
/// by the marks around words. A line is read on its own, so a mark never
/// reaches past the end of its line.
///
/// Every range is UTF-16, as `NSAttributedString` counts.
package enum MarkdownText {
    package enum Trait: Sendable, Equatable { case bold, italic, highlight, code }

    package struct Span: Sendable, Equatable {
        package let trait: Trait
        package let range: NSRange
    }

    package struct Line: Sendable, Equatable {
        package let kind: TextParagraph
        /// How much larger than the box's own size the line is set.
        package let scale: Double
        /// What the line starts with and nothing else: `## `, `- [ ] `.
        package let prefix: Int
        package let spans: [Span]
        /// The marks, the prefix among them: hidden wherever the caret isn't.
        package let marks: [NSRange]
    }

    private static let prefixes: [(mark: String, kind: TextParagraph, scale: Double)] = [
        ("# ", .title, 1.7), ("## ", .heading, 1.3), ("### ", .heading, 1.1),
        ("- [ ] ", .todo, 1), ("- [x] ", .done, 1), ("- [X] ", .done, 1), ("* [ ] ", .todo, 1), ("* [x] ", .done, 1),
        ("- ", .bullet, 1), ("* ", .bullet, 1), ("> ", .quote, 1),
    ]

    private static let delimiters: [(mark: String, trait: Trait)] = [
        ("`", .code), ("**", .bold), ("==", .highlight), ("*", .italic),
    ]

    package static func parse(_ line: String) -> Line {
        let text = Array(line.utf16)
        // The checklists come before the bullet they begin with.
        let start = prefixes.first { line.hasPrefix($0.mark) }
        let prefix = start.map { $0.mark.utf16.count } ?? 0
        var spans: [Span] = [], marks: [NSRange] = prefix > 0 ? [NSRange(location: 0, length: prefix)] : []
        var open: [(mark: [UInt16], trait: Trait, at: Int)] = []
        let space = UInt16(0x20)
        var i = prefix
        while i < text.count {
            let found = delimiters.first { delimiter in
                let mark = Array(delimiter.mark.utf16)
                return i + mark.count <= text.count && Array(text[i ..< i + mark.count]) == mark
            }
            guard let found else { i += 1; continue }
            let mark = Array(found.mark.utf16), after = i + mark.count
            // Inside code, only the mark that ends it is a mark.
            if let code = open.last, code.trait == .code, found.trait != .code { i = after; continue }
            if let match = open.lastIndex(where: { $0.trait == found.trait }), i > open[match].at + mark.count, text[i - 1] != space {
                let from = open[match].at
                spans.append(Span(trait: found.trait, range: NSRange(location: from + mark.count, length: i - from - mark.count)))
                marks.append(NSRange(location: from, length: mark.count))
                marks.append(NSRange(location: i, length: mark.count))
                open.removeSubrange(match...)
            } else if after < text.count, text[after] != space {
                open.append((mark, found.trait, i))
            }
            i = after
        }
        return Line(kind: start?.kind ?? .body, scale: start?.scale ?? 1, prefix: prefix, spans: spans, marks: marks.sorted { $0.location < $1.location })
    }

    /// What a line says, without its marks.
    package static func words(of line: String) -> String {
        let marks = parse(line).marks, words = NSMutableString(string: line)
        for mark in marks.reversed() { words.deleteCharacters(in: mark) }
        return words as String
    }

    /// The start of the line that follows `line` when Return is pressed in
    /// it: the next item of a list, unticked, and nothing after anything else.
    package static func continuation(of line: String) -> String {
        let read = parse(line)
        switch read.kind {
        case .bullet, .quote: return String(line.prefix(read.prefix))
        case .todo, .done: return "- [ ] "
        case .body, .title, .heading, .small: return ""
        }
    }

    /// `style` as a span shows it, on a line set `scale` times its size.
    package static func shown(_ style: TextStyle, kind: TextParagraph, scale: Double, traits: [Trait]) -> TextStyle {
        let isHeading = kind == .title || kind == .heading
        let isCode = traits.contains(.code)
        return style.with(
            font: isCode ? .mono : style.font,
            size: min(TextRun.maximumSize, (style.size * scale * (isCode ? 0.92 : 1) * 2).rounded() / 2),
            bold: style.bold || isHeading || traits.contains(.bold),
            italic: style.italic || traits.contains(.italic)
        )
    }
}
