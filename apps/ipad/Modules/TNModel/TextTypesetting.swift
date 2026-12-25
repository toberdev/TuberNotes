import CoreText
import Foundation
import TNCore
import UIKit

/// The one builder both engines lay out: `CTFramesetter` in the renderer
/// and `UITextView` in the canvas. It lives here because `TNCanvas`
/// imports `TNModel` and nothing else of ours, and two builders drift.
///
/// The keys are UIKit's with UIKit values. Font, paragraph style and
/// underline share their strings with CoreText's; the colour key does not,
/// so this rests on CoreText honouring UIKit's `.foregroundColor` on iOS,
/// which `TuberNotesTests/TextFidelityTests` is the proof of.
package enum TextTypesetting {
    /// Carries the `TextStyle` a range was typed with, so a commit never
    /// reverse-maps a `UIFont`.
    package static let styleKey = NSAttributedString.Key("tnStyle")
    /// Carries the `TextStyle` Markdown shows a range in, where its marks
    /// make that differ from the one it was typed with.
    package static let shownKey = NSAttributedString.Key("tnShown")
    /// Carries a paragraph's `TextParagraph`, on every character it has, its
    /// line end included. Absent on body text.
    package static let paragraphKey = NSAttributedString.Key("tnParagraph")
    /// On Markdown's marks: the renderer leaves them out, and the open box
    /// draws no glyph for them but on the caret's line.
    package static let markKey = NSAttributedString.Key("tnMark")
    /// On a whole Markdown paragraph, the words it was last dressed for: one
    /// that still says them is not read again, so a key is as quick on the
    /// last line of a page as on the first.
    private static let dressedKey = NSAttributedString.Key("tnDressed")
    /// On highlighted words: the color behind them, or for Markdown's `true`.
    package static let highlightKey = NSAttributedString.Key("tnHighlight")

    package static func resolve(_ style: TextStyle) -> CTFont {
        let system = UIFont.systemFont(ofSize: style.size).fontDescriptor
        let face: UIFontDescriptor? = switch style.font {
        case .system: nil
        case .serif: system.withDesign(.serif)
        case .rounded: system.withDesign(.rounded)
        case .mono: system.withDesign(.monospaced)
        case .family(let name):
            // A family this iPad lacks is set in the system face, and kept.
            has(family: name) ? UIFontDescriptor(fontAttributes: [.family: name]) : nil
        }
        if let face {
            var traits: UIFontDescriptor.SymbolicTraits = []
            if style.bold { traits.insert(.traitBold) }
            if style.italic { traits.insert(.traitItalic) }
            // A family with no bold or italic of its own keeps its regular.
            return UIFont(descriptor: traits.isEmpty ? face : face.withSymbolicTraits(traits) ?? face, size: style.size) as CTFont
        }
        var traits: CTFontSymbolicTraits = []
        if style.bold { traits.insert(.boldTrait) }
        if style.italic { traits.insert(.italicTrait) }
        let base = CTFontCreateUIFontForLanguage(.system, style.size, nil)!
        return CTFontCreateCopyWithSymbolicTraits(base, style.size, nil, traits, traits) ?? base
    }

    static func has(family name: String) -> Bool { !UIFont.fontNames(forFamilyName: name).isEmpty }

    /// Every run's face found again: what an open box does when a font comes
    /// to the iPad or leaves it. What the runs say they are in is the same.
    package static func reface(_ attributed: NSMutableAttributedString) {
        attributed.enumerateAttributes(in: NSRange(location: 0, length: attributed.length)) { attributes, range, _ in
            guard let style = (attributes[shownKey] ?? attributes[styleKey]) as? TextStyle else { return }
            attributed.addAttribute(.font, value: resolve(style) as UIFont, range: range)
        }
    }

    /// What the caret types with. The paragraph's box is this style's own
    /// line; `restateParagraphs` widens it once a larger run is typed.
    ///
    /// The colour drawn is the page's: a run keeps its day colour in
    /// `styleKey`, and a dark page draws its night twin, so a commit reads
    /// back the colour that was kept and never the one on screen.
    package static func attributes(for style: TextStyle, alignment: TextAlignment, appearance: PageAppearance) -> [NSAttributedString.Key: Any] {
        attributes(for: style, paragraph: paragraphStyle(alignment, lineHeight: wholeLineHeight(of: style)), appearance: appearance)
    }

    /// The colour a run is drawn in on a page of this appearance.
    package static func foreground(_ style: TextStyle, appearance: PageAppearance) -> UIColor {
        let color = appearance.draws(style.color)
        return UIColor(
            red: CGFloat(color.red) / 255, green: CGFloat(color.green) / 255,
            blue: CGFloat(color.blue) / 255, alpha: CGFloat(color.alpha) / 255
        )
    }

    /// Every run drawn again in an appearance's colours, from the style
    /// each range keeps: what an open box does when the page turns dark or
    /// light under it. Nothing else of the text changes.
    package static func recolor(_ attributed: NSMutableAttributedString, appearance: PageAppearance) {
        attributed.enumerateAttribute(styleKey, in: NSRange(location: 0, length: attributed.length)) { value, range, _ in
            guard let style = value as? TextStyle else { return }
            // A Markdown mark stays the gray it was given.
            attributed.enumerateAttribute(markKey, in: range) { mark, part, _ in
                guard mark == nil else { return }
                attributed.addAttribute(.foregroundColor, value: foreground(style, appearance: appearance), range: part)
            }
        }
    }

    private static func attributes(for style: TextStyle, paragraph: NSParagraphStyle, appearance: PageAppearance) -> [NSAttributedString.Key: Any] {
        var attributes: [NSAttributedString.Key: Any] = [
            .font: resolve(style) as UIFont,
            .foregroundColor: foreground(style, appearance: appearance),
            .paragraphStyle: paragraph,
            styleKey: style,
        ]
        if style.underline || style.link != nil { attributes[.underlineStyle] = NSUnderlineStyle.single.rawValue }
        if let highlight = style.highlight { attributes[highlightKey] = highlight }
        return attributes
    }

    /// The line box is explicit, and so is where the baseline sits in it.
    ///
    /// Left to themselves the two engines disagree by a fraction of a point
    /// per line (each counts the font's leading and rounds differently;
    /// measured at 2 px by the fourth line at 2x) and, given only a floor,
    /// pad it on opposite sides of the baseline (3 px, every line). So every
    /// paragraph's lines are exactly `lineHeight` tall, the tallest run's
    /// whole-point height, and the text view's layout manager is told to
    /// ignore font leading. Measured with that box (iOS 26 simulator, in
    /// `TextFidelityTests`), TextKit 1 advances by exactly the height and
    /// puts the baseline `height - descent` below the line top, unrounded,
    /// descent being the largest font descent on the line; that is the rule
    /// `placedLines` applies for the renderer.
    private static func paragraphStyle(_ alignment: TextAlignment, lineHeight: CGFloat, indent: CGFloat = 0) -> NSParagraphStyle {
        let paragraph = NSMutableParagraphStyle()
        paragraph.firstLineHeadIndent = indent
        paragraph.headIndent = indent
        paragraph.alignment = switch alignment {
        case .leading: .left
        case .center: .center
        case .trailing: .right
        }
        paragraph.minimumLineHeight = lineHeight
        paragraph.maximumLineHeight = lineHeight
        return paragraph
    }

    private static func wholeLineHeight(of style: TextStyle) -> CGFloat {
        CGFloat(lineHeight(of: style))
    }

    package static func attributed(_ runs: [TextRun], alignment: TextAlignment, appearance: PageAppearance) -> NSAttributedString {
        typed(TextLayer(rect: TextLayer.newBox, runs: runs, alignment: alignment), appearance: appearance)
    }

    /// The text as it is typed: every character it holds, Markdown's marks
    /// among them, dressed as it is shown. What an open box edits.
    package static func typed(_ text: TextLayer, appearance: PageAppearance) -> NSMutableAttributedString {
        let attributed = NSMutableAttributedString()
        for run in text.runs {
            attributed.append(NSAttributedString(string: run.string, attributes: attributes(for: run.style, alignment: text.alignment, appearance: appearance)))
        }
        if !text.paragraphs.isEmpty {
            for (range, kind) in zip(paragraphRanges(of: attributed.string as NSString), text.paragraphs) where kind != .body {
                attributed.addAttribute(paragraphKey, value: kind, range: range)
            }
        }
        if text.mode == .markdown { dress(attributed, appearance: appearance) }
        restateParagraphs(in: attributed, alignment: text.alignment, spacing: text.spacing)
        return attributed
    }

    /// The text as the page shows it: `typed(_:appearance:)` without the
    /// marks. What the renderer draws and what the text is measured by.
    package static func shown(_ text: TextLayer, appearance: PageAppearance) -> NSAttributedString {
        let attributed = typed(text, appearance: appearance)
        guard text.mode == .markdown else { return attributed }
        var marks: [NSRange] = []
        attributed.enumerateAttribute(markKey, in: NSRange(location: 0, length: attributed.length)) { mark, range, _ in
            if mark != nil { marks.append(range) }
        }
        for range in marks.reversed() { attributed.deleteCharacters(in: range) }
        return attributed
    }

    /// Each paragraph's range, its line end included. A string that ends in
    /// a line end has an empty paragraph after it, which is the last range.
    package static func paragraphRanges(of string: NSString) -> [NSRange] {
        var ranges: [NSRange] = [], location = 0
        while location < string.length {
            let range = string.paragraphRange(for: NSRange(location: location, length: 0))
            ranges.append(range)
            location = NSMaxRange(range)
        }
        if string.length == 0 || string.character(at: string.length - 1) == 0x0A { ranges.append(NSRange(location: string.length, length: 0)) }
        return ranges
    }

    /// Reads the Markdown in every paragraph and dresses it: headings larger, words in their traits, marks
    /// gray and tagged, lists known as lists. The runs' own styles stay
    /// under `styleKey`, which is what a commit reads.
    package static func dress(_ attributed: NSMutableAttributedString, appearance: PageAppearance) {
        let string = attributed.string as NSString
        for paragraph in paragraphRanges(of: string) where paragraph.length > 0 {
            let words = string.substring(with: paragraph)
            var dressed = NSRange(location: 0, length: 0)
            if attributed.attribute(dressedKey, at: paragraph.location, longestEffectiveRange: &dressed, in: paragraph) as? String == words, dressed == paragraph { continue }
            for key in [shownKey, paragraphKey, markKey, highlightKey] { attributed.removeAttribute(key, range: paragraph) }
            attributed.addAttribute(dressedKey, value: words, range: paragraph)
            let line = MarkdownText.parse(words.trimmingCharacters(in: .newlines))
            if line.kind != .body { attributed.addAttribute(paragraphKey, value: line.kind, range: paragraph) }
            attributed.enumerateAttribute(styleKey, in: paragraph) { value, part, _ in
                guard let style = value as? TextStyle else { return }
                // Cut where a span begins or ends, so each piece has one look.
                var cuts: Set<Int> = [part.location, NSMaxRange(part)]
                for span in line.spans {
                    for edge in [span.range.location, NSMaxRange(span.range)] where NSLocationInRange(edge + paragraph.location, part) {
                        cuts.insert(edge + paragraph.location)
                    }
                }
                let edges = cuts.sorted()
                for (start, end) in zip(edges, edges.dropFirst()) {
                    let traits = line.spans.filter { NSLocationInRange(start - paragraph.location, $0.range) }.map(\.trait)
                    let look = MarkdownText.shown(style, kind: line.kind, scale: line.scale, traits: traits)
                    let piece = NSRange(location: start, length: end - start)
                    attributed.addAttributes([shownKey: look, .font: resolve(look) as UIFont, .foregroundColor: foreground(style, appearance: appearance)], range: piece)
                    if traits.contains(.highlight) {
                        attributed.addAttribute(highlightKey, value: true, range: piece)
                    } else if let highlight = style.highlight {
                        attributed.addAttribute(highlightKey, value: highlight, range: piece)
                    }
                }
            }
            for mark in line.marks {
                let range = NSRange(location: mark.location + paragraph.location, length: mark.length)
                attributed.addAttributes([markKey: true, .foregroundColor: markColor], range: range)
            }
        }
    }

    /// The gray of a mark on the caret's line, by day and by night.
    // macaron: one-off A mid gray that reads on white paper and on the night's.
    private static let markColor = UIColor(white: 0.55, alpha: 1)

    /// Gives every paragraph the box of its tallest run, whichever run
    /// starts it, and a list item the room its mark is drawn in. The text
    /// view calls this after a change, so a larger run typed into a
    /// paragraph widens the box before commit, not at it. On ruled paper a
    /// line is as many rules tall as it needs. `flush`, the line a Markdown
    /// box shows the marks of, has no room to leave: they are in it.
    package static func restateParagraphs(in attributed: NSMutableAttributedString, alignment: TextAlignment, spacing: Double? = nil, flush: NSRange? = nil) {
        let string = attributed.string as NSString
        var location = 0
        while location < string.length {
            let paragraph = string.paragraphRange(for: NSRange(location: location, length: 0))
            var tallest: CGFloat = 0
            attributed.enumerateAttribute(styleKey, in: paragraph) { value, part, _ in
                guard let style = value as? TextStyle else { return }
                attributed.enumerateAttribute(shownKey, in: part) { shown, _, _ in
                    tallest = max(tallest, wholeLineHeight(of: shown as? TextStyle ?? style))
                }
            }
            let kind = attributed.attribute(paragraphKey, at: paragraph.location, effectiveRange: nil) as? TextParagraph ?? .body
            let size = (attributed.attribute(styleKey, at: paragraph.location, effectiveRange: nil) as? TextStyle)?.size ?? TextStyle.body.size
            let style = paragraphStyle(
                alignment, lineHeight: ruled(tallest, spacing: spacing), indent: flush == paragraph ? 0 : indent(of: kind, size: size)
            )
            // Set only where it changes: setting it lays the text out again.
            var set = NSRange(location: 0, length: 0)
            let held = attributed.attribute(.paragraphStyle, at: paragraph.location, longestEffectiveRange: &set, in: paragraph) as? NSParagraphStyle
            if held != style || set != paragraph { attributed.addAttribute(.paragraphStyle, value: style, range: paragraph) }
            location = NSMaxRange(paragraph)
        }
    }

    /// A line's height on paper ruled `spacing` apart: a whole number of rules.
    package static func ruled(_ height: CGFloat, spacing: Double?) -> CGFloat {
        guard let spacing, spacing > 0 else { return height }
        // A heading a little taller than the rules stays on one: its letters
        // clear the line above, and two rules for it would leave a gap.
        return max(1, (height / spacing - 0.2).rounded(.up)) * spacing
    }

    // MARK: List marks

    /// How far a list item's words are set in, for its mark.
    package static func indent(of kind: TextParagraph, size: Double) -> CGFloat {
        switch kind {
        case .bullet, .todo, .done: (size * 1.6).rounded()
        case .quote: size.rounded()
        case .body, .title, .heading, .small: 0
        }
    }

    /// Where a checklist's circle can be tapped, from the line's left edge.
    package static func isTick(_ kind: TextParagraph) -> Bool { kind == .todo || kind == .done }

    /// The blue of a ticked circle, the same on every page as ink's is.
    private static let tick = CGColor(srgbRed: 0x1D / 255, green: 0x6F / 255, blue: 0xB8 / 255, alpha: 1)

    /// A list item's mark beside its first line, or a quote's bar beside each
    /// of its lines, in a y-down context whose origin is the text's top left.
    /// One drawing for the renderer and the open box.
    package static func drawMark(_ kind: TextParagraph, style: TextStyle, baseline: CGFloat, line: ClosedRange<CGFloat>, isFirst: Bool, appearance: PageAppearance, in context: CGContext) {
        let color = foreground(style, appearance: appearance).cgColor
        let size = CGFloat(style.size), middle = baseline - size * 0.35
        context.saveGState()
        defer { context.restoreGState() }
        switch kind {
        case .body, .title, .heading, .small: break
        case .bullet where isFirst:
            let radius = size * 0.15
            context.setFillColor(color)
            context.fillEllipse(in: CGRect(x: size * 0.55 - radius, y: baseline - size * 0.27 - radius, width: radius * 2, height: radius * 2))
        case .todo where isFirst:
            let circle = CGRect(x: size * 0.03, y: middle - size * 0.49, width: size * 0.98, height: size * 0.98)
            context.setStrokeColor(color.copy(alpha: color.alpha * 0.5) ?? color)
            context.setLineWidth(size * 0.085)
            context.strokeEllipse(in: circle.insetBy(dx: size * 0.05, dy: size * 0.05))
        case .done where isFirst:
            let circle = CGRect(x: size * 0.03, y: middle - size * 0.49, width: size * 0.98, height: size * 0.98)
            context.setFillColor(tick)
            context.fillEllipse(in: circle)
            context.setStrokeColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
            context.setLineWidth(size * 0.12)
            context.setLineCap(.round)
            context.setLineJoin(.round)
            context.addLines(between: [
                CGPoint(x: circle.minX + size * 0.31, y: circle.midY + size * 0.03), CGPoint(x: circle.minX + size * 0.48, y: circle.midY + size * 0.2),
                CGPoint(x: circle.minX + size * 0.79, y: circle.midY - size * 0.17),
            ])
            context.strokePath()
        case .bullet, .todo, .done: break
        case .quote:
            context.setFillColor(color.copy(alpha: color.alpha * 0.3) ?? color)
            context.fill(CGRect(x: size * 0.12, y: line.lowerBound, width: size * 0.16, height: line.upperBound - line.lowerBound))
        }
    }

    /// The color under highlighted words, by day and by night: `highlightKey`'s
    /// own, or Markdown's yellow.
    package static func highlight(_ value: Any, appearance: PageAppearance) -> CGColor {
        if let color = value as? RGBA8 {
            let drawn = appearance.draws(color)
            return CGColor(
                srgbRed: CGFloat(drawn.red) / 255, green: CGFloat(drawn.green) / 255, blue: CGFloat(drawn.blue) / 255, alpha: CGFloat(drawn.alpha) / 255
            )
        }
        return appearance == .dark
            ? CGColor(srgbRed: 0x6B / 255, green: 0x57 / 255, blue: 0x14 / 255, alpha: 1)
            : CGColor(srgbRed: 1, green: 0xE2 / 255, blue: 0x7A / 255, alpha: 1)
    }

    /// A line the renderer draws: where `CTFramesetter` broke and flushed
    /// it, at the baseline TextKit would give it. `baseline` is measured
    /// down from the top of the box.
    package struct PlacedLine {
        package let line: CTLine
        package let x: CGFloat
        package let baseline: CGFloat
        /// The line's box, from the top of the text.
        package let top: CGFloat
        package let height: CGFloat
        /// Its characters, line end included.
        package let range: NSRange
    }

    package static func placedLines(_ attributed: NSAttributedString, width: CGFloat) -> [PlacedLine] {
        let framesetter = CTFramesetterCreateWithAttributedString(attributed)
        // Tall enough that the framesetter never drops a line for want of
        // room; the renderer clips to the rect, the way the box's edge does.
        let path = CGPath(rect: CGRect(x: 0, y: 0, width: width, height: 1_000_000), transform: nil)
        let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: 0, length: 0), path, nil)
        let lines = CTFrameGetLines(frame) as! [CTLine]
        var origins = [CGPoint](repeating: .zero, count: lines.count)
        CTFrameGetLineOrigins(frame, CFRange(location: 0, length: 0), &origins)
        var top: CGFloat = 0
        return zip(lines, origins).map { line, origin in
            let range = CTLineGetStringRange(line)
            let paragraph = attributed.attribute(.paragraphStyle, at: range.location, effectiveRange: nil) as? NSParagraphStyle
            // The fonts of the runs, as TextKit reads them; the line's own
            // typographic bounds can include a fallback glyph's font.
            var ascent: CGFloat = 0, descent: CGFloat = 0
            attributed.enumerateAttribute(.font, in: NSRange(location: range.location, length: range.length)) { value, _, _ in
                guard let font = value as? UIFont else { return }
                ascent = max(ascent, font.ascender)
                descent = max(descent, -font.descender)
            }
            let height = paragraph.map(\.maximumLineHeight).flatMap { $0 > 0 ? $0 : nil } ?? ceil(ascent + descent)
            let placed = PlacedLine(line: line, x: origin.x, baseline: top + height - descent, top: top, height: height, range: NSRange(location: range.location, length: range.length))
            top += height
            return placed
        }
    }

    /// What is under or beside a line's words: a highlight, a list item's
    /// mark, a quote's bar. The open box draws the same two from its own
    /// layout (`TextLayoutManager`).
    package static func drawBeneath(_ placed: PlacedLine, of attributed: NSAttributedString, appearance: PageAppearance, in context: CGContext) {
        let range = placed.range
        guard range.length > 0 else { return }
        attributed.enumerateAttribute(highlightKey, in: range) { value, part, _ in
            guard let value, let font = attributed.attribute(.font, at: part.location, effectiveRange: nil) as? UIFont else { return }
            let from = CTLineGetOffsetForStringIndex(placed.line, part.location, nil), to = CTLineGetOffsetForStringIndex(placed.line, NSMaxRange(part), nil)
            context.setFillColor(highlight(value, appearance: appearance))
            context.fill(CGRect(x: placed.x + from, y: placed.baseline - font.ascender, width: to - from, height: font.ascender - font.descender))
        }
        guard let kind = attributed.attribute(paragraphKey, at: range.location, effectiveRange: nil) as? TextParagraph,
              let style = attributed.attribute(styleKey, at: range.location, effectiveRange: nil) as? TextStyle else { return }
        let isFirst = range.location == 0 || (attributed.string as NSString).character(at: range.location - 1) == 0x0A
        drawMark(
            kind, style: style, baseline: placed.baseline, line: placed.top ... placed.top + placed.height, isFirst: isFirst, appearance: appearance, in: context
        )
    }

    /// The box `runs` need when they are set no wider than `width`: the
    /// widest line, without the trailing space a break leaves, and the sum
    /// of the line boxes `attributed(_:alignment:)` gives every paragraph,
    /// both rounded up to whole points. What a note's label and a kept note
    /// are sized by, through the lines the renderer draws.
    package static func size(of runs: [TextRun], width: CGFloat) -> CGSize {
        size(of: TextLayer(rect: TextLayer.newBox, runs: runs, alignment: .leading), width: width)
    }

    /// How far one line of `words` runs, to no whole point.
    package static func width(of words: String, in style: TextStyle) -> Double {
        let line = NSAttributedString(string: words, attributes: attributes(for: style, alignment: .leading, appearance: .light))
        return CTLineGetTypographicBounds(CTLineCreateWithAttributedString(line), nil, nil, nil)
    }

    package static func size(of text: TextLayer, width: CGFloat) -> CGSize {
        // Colour does not move a glyph, so the light page measures both.
        let lines = placedLines(shown(text, appearance: .light), width: width)
        let widest = lines.map {
            (text.alignment == .leading ? $0.x : 0) + CGFloat(CTLineGetTypographicBounds($0.line, nil, nil, nil) - CTLineGetTrailingWhitespaceWidth($0.line))
        }.max() ?? 0
        return CGSize(width: ceil(widest), height: ceil(lines.last.map { $0.top + $0.height } ?? 0))
    }

    // KNOWN DEFECT: the underline's extent is each engine's own drawing, not
    // an attribute this builder can set. Measured at 2x on "plain underlined"
    // at 16 pt: the framesetter's underline reached column 231, the text
    // view's 228, glyph ink identical. The fidelity test compares glyph
    // bounds on a plain twin of that fixture and only checks that both
    // engines underline.

    /// The words in their rect, as every page draws them. One builder with the
    /// live text view, so the two engines lay the same runs on the same lines,
    /// and one placement rule, so the baselines agree. The box is the rect with
    /// no inset; the overlay copies that geometry.
    package static func draw(_ text: TextLayer, appearance: PageAppearance, in context: CGContext) {
        let attributed = shown(text, appearance: appearance)
        let rect = text.rect.rect
        context.saveGState()
        context.clip(to: rect)
        let lines = placedLines(attributed, width: rect.width)
        context.saveGState()
        context.translateBy(x: rect.minX, y: rect.minY)
        for placed in lines { drawBeneath(placed, of: attributed, appearance: appearance, in: context) }
        context.restoreGState()
        // CoreText draws y-up; flip within the rect.
        context.translateBy(x: rect.minX, y: rect.maxY)
        context.scaleBy(x: 1, y: -1)
        for placed in lines {
            context.textPosition = CGPoint(x: placed.x, y: rect.height - placed.baseline)
            CTLineDraw(placed.line, context)
        }
        context.restoreGState()
    }

    /// The commit walk. A range without `styleKey` (paste, dictation, an
    /// IME's marked text) is a run in `typing`. Not merged; the notebook
    /// merges.
    package static func runs(of attributed: NSAttributedString, typing: TextStyle) -> [TextRun] {
        var runs: [TextRun] = []
        let string = attributed.string as NSString
        attributed.enumerateAttribute(styleKey, in: NSRange(location: 0, length: attributed.length)) { value, range, _ in
            runs.append(TextRun(string: string.substring(with: range), style: value as? TextStyle ?? typing))
        }
        return runs
    }

    /// What each paragraph is, by the first of its characters. An empty last
    /// one has none, and is `last`.
    package static func paragraphs(of attributed: NSAttributedString, last: TextParagraph = .body) -> [TextParagraph] {
        paragraphRanges(of: attributed.string as NSString).map { range in
            guard range.length > 0 else { return last }
            return attributed.attribute(paragraphKey, at: range.location, effectiveRange: nil) as? TextParagraph ?? .body
        }
    }

    /// Every piece of linked words in `text`, a line at a time in reading
    /// order, with where each is on the page. A link that breaks over two
    /// lines is two pieces of one.
    package static func links(in text: TextLayer, of layer: LayerID, cell: TableCell? = nil) -> [(address: WebAddress, words: TypedLink, frame: CGRect)] {
        guard text.runs.contains(where: { $0.link != nil }) else { return [] }
        let shown = shown(text, appearance: .light)
        var stretches: [(range: NSRange, link: String)] = []
        shown.enumerateAttribute(styleKey, in: NSRange(location: 0, length: shown.length)) { value, part, _ in
            guard let link = (value as? TextStyle)?.link else { return }
            if let last = stretches.last, last.link == link, NSMaxRange(last.range) == part.location {
                stretches[stretches.count - 1].range.length += part.length
            } else {
                stretches.append((part, link))
            }
        }
        let addresses = stretches.map { WebAddress($0.link) }
        return placedLines(shown, width: CGFloat(text.rect.width)).flatMap { line in
            stretches.enumerated().compactMap { index, stretch in
                let part = NSIntersectionRange(stretch.range, line.range)
                guard part.length > 0, let address = addresses[index] else { return nil }
                let from = CTLineGetOffsetForStringIndex(line.line, part.location, nil), to = CTLineGetOffsetForStringIndex(line.line, NSMaxRange(part), nil)
                let words = (shown.string as NSString).substring(with: stretch.range)
                return (address, TypedLink(layer: layer, cell: cell, stretch: index, words: words), CGRect(
                    x: CGFloat(text.rect.x) + line.x + min(from, to), y: CGFloat(text.rect.y) + line.top, width: abs(to - from), height: line.height
                ))
            }
        }
    }

    /// The linked words at `point`, on the page, and where the piece of them
    /// under the finger is. A fingertip may miss them by a little, and one
    /// right on a link is on that one.
    package static func link(at point: CGPoint, in text: TextLayer, of layer: LayerID, cell: TableCell? = nil) -> (address: WebAddress, words: TypedLink, frame: CGRect)? {
        let links = links(in: text, of: layer, cell: cell)
        return links.first { $0.frame.contains(point) } ?? links.first { $0.frame.insetBy(dx: -8, dy: -8).contains(point) }
    }

    /// How tall a small letter of a style is.
    package static func xHeight(of style: TextStyle) -> Double { Double((resolve(style) as UIFont).xHeight) }

    /// How far above the bottom of its line a style's baseline is.
    package static func descent(of style: TextStyle) -> Double { Double(-(resolve(style) as UIFont).descender) }

    /// Ascent, descent and leading of the resolved font, in whole points:
    /// the box every line of this style sits in.
    package static func lineHeight(of style: TextStyle) -> Double {
        let font = resolve(style)
        return ceil(CTFontGetAscent(font) + CTFontGetDescent(font) + CTFontGetLeading(font))
    }
}
