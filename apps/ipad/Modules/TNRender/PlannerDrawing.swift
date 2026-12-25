import CoreGraphics
import CoreText
import Foundation
import TNModel

/// Draws a planner page: its dates, its hours, and what the iPad's calendars
/// have on them. Where things are is `PlannerLayout`'s; this is only ink and
/// type.
enum PlannerDrawing {
    /// The colors of one page.
    private struct Look {
        let fill, words, muted, today, rule: RGBA8
        let isDark: Bool

        init(_ template: PageTemplate, notebook: PageAppearance) {
            let ground = PageGround.color(template.color), page = notebook.page(ground), end: RGBA8 = page.isDark ? .white : .black
            fill = notebook.fill(ground)
            isDark = page.isDark
            words = Theme.mix(end, toward: fill, 0.1)
            muted = Theme.mix(end, toward: fill, 0.36)
            today = page.draws(TextStyle.linkBlue)
            rule = notebook.marginColor(of: template)
        }

        func tint(_ color: RGBA8) -> RGBA8 { Theme.mix(fill, toward: color, isDark ? 0.34 : 0.2) }
    }

    /// The context is in the points of the page as its paper lies upright.
    static func draw(
        _ planner: Planner, on template: PageTemplate, size: CGSize, notebook: PageAppearance, marks: PlannerMarks = .none,
        words: PlannerWords = PlannerWords(), hairline: Double = 0, in context: CGContext
    ) {
        let layout = PlannerLayout(planner, size: size), look = Look(template, notebook: notebook), marks = marks.on(planner), unit = layout.unit
        context.setLineWidth(max(template.weight, hairline))
        context.setStrokeColor(Renderer.cgColor(look.rule))
        rules(layout, in: context)
        context.strokePath()

        write(words.title(planner), .system, 9.5 * unit, look.muted, in: layout.title, context)
        for column in layout.columns.indices {
            let day = planner.first.adding(column), isToday = planner.span != .month && marks.today == day
            name(words.name(day, in: planner.span), of: layout.name(of: column), layout, isToday ? (look.today, look.today) : (look.muted, look.words), in: context)
        }
        if planner.span == .month {
            for number in planner.days.lowerBound.number..<planner.days.upperBound.number {
                let day = PlannerDay(number: number)
                guard let cell = layout.cell(of: day) else { continue }
                let isToday = marks.today == day
                write(
                    words.number(day), isToday ? .emphasizedSystem : .system, 10 * unit, isToday ? look.today : look.words,
                    in: CGRect(x: cell.minX + 4 * unit, y: cell.minY + 3 * unit, width: cell.width - 8 * unit, height: 13 * unit), context
                )
            }
        } else {
            for hour in PlannerLayout.hours {
                let y = layout.y(at: hour * 60)
                write(words.hour(hour), .system, 9 * unit, look.muted, in: CGRect(x: 0, y: y - 6 * unit, width: layout.left - 8 * unit, height: 12 * unit), at: .right, context)
            }
        }
        for block in layout.blocks(marks.events) { draw(block, layout, look, words, in: context) }
    }

    private static func rules(_ layout: PlannerLayout, in context: CGContext) {
        func line(_ x0: CGFloat, _ y0: CGFloat, _ x1: CGFloat, _ y1: CGFloat) {
            context.move(to: CGPoint(x: x0, y: y0))
            context.addLine(to: CGPoint(x: x1, y: y1))
        }
        for x in layout.columns.map(\.minX) + [layout.right] { line(x, layout.band.minY, x, layout.bottom) }
        if layout.planner.span == .month {
            let tall = (layout.bottom - layout.top) / CGFloat(layout.rows)
            for row in 0...layout.rows { line(layout.left, layout.top + CGFloat(row) * tall, layout.right, layout.top + CGFloat(row) * tall) }
        } else {
            line(layout.left, layout.band.minY, layout.right, layout.band.minY)
            for hour in PlannerLayout.hours { line(layout.left, layout.y(at: hour * 60), layout.right, layout.y(at: hour * 60)) }
        }
    }

    private static func name(_ name: (day: String, number: String), of rect: CGRect, _ layout: PlannerLayout, _ colors: (RGBA8, RGBA8), in context: CGContext) {
        let size = 10.5 * layout.unit, place = rect.insetBy(dx: 5 * layout.unit, dy: 0)
        let wide = write(name.day, .system, size, colors.0, in: place, context)
        guard !name.number.isEmpty else { return }
        write(name.number, .emphasizedSystem, size, colors.1, in: CGRect(x: place.minX + wide + 3.5 * layout.unit, y: place.minY, width: max(place.width - wide - 3.5 * layout.unit, 0), height: place.height), context)
    }

    private static func draw(_ block: PlannerLayout.Block, _ layout: PlannerLayout, _ look: Look, _ words: PlannerWords, in context: CGContext) {
        let unit = layout.unit, size = 8.6 * unit
        guard case .event(let event) = block.words else {
            guard case .more(let count) = block.words else { return }
            write("+\(count.formatted())", .system, size, look.muted, in: block.rect.insetBy(dx: 3 * unit, dy: 0), context)
            return
        }
        let tint = look.tint(event.color), radius = min(3.5 * unit, block.rect.width / 2, block.rect.height / 2)
        context.setFillColor(Renderer.cgColor(tint))
        context.addPath(CGPath(roundedRect: block.rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
        context.fillPath()
        let room = block.rect.insetBy(dx: min(4 * unit, block.rect.width / 6), dy: 0)
        // Too narrow for a word is a color and nothing else.
        guard room.width > 9 * unit else { return }
        let lines = block.isTimed ? max(Int((block.rect.height - 2 * unit) / layout.line), 1) : 1
        guard lines > 1 else {
            write(block.saysWhen ? "\(words.time(event.from)) \(event.title)" : event.title, .emphasizedSystem, size, look.words, in: room, context)
            return
        }
        var line = CGRect(x: room.minX, y: block.rect.minY + 1.5 * unit, width: room.width, height: layout.line)
        let detail = words.detail(of: event)
        let title = parts(event.title, .emphasizedSystem, size, room.width, most: min(lines - (detail.isEmpty ? 0 : 1), 3))
        for part in title {
            write(part, .emphasizedSystem, size, look.words, in: line, context)
            line.origin.y += layout.line
        }
        for part in parts(detail, .system, size, room.width, most: min(lines - title.count, 3)) {
            write(part, .system, size, Theme.mix(look.words, toward: tint, 0.22), in: line, context)
            line.origin.y += layout.line
        }
    }

    // MARK: Type

    private static func set(_ text: String, _ font: CTFontUIFontType, _ size: CGFloat, _ color: RGBA8) -> (CTLine, CTFont) {
        let face = CTFontCreateUIFontForLanguage(font, size, nil) ?? CTFontCreateWithName("Helvetica" as CFString, size, nil)
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): face, NSAttributedString.Key(kCTForegroundColorAttributeName as String): Renderer.cgColor(color),
        ]
        return (CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes)), face)
    }

    private enum Side { case left, right }

    /// One line in the middle of `rect`'s height, cut with an ellipsis where it
    /// is too long. Answers how wide it came out.
    @discardableResult
    private static func write(_ text: String, _ font: CTFontUIFontType, _ size: CGFloat, _ color: RGBA8, in rect: CGRect, at side: Side = .left, _ context: CGContext) -> CGFloat {
        guard rect.width > 0, !text.isEmpty else { return 0 }
        let (whole, face) = set(text, font, size, color), (more, _) = set("\u{2026}", font, size, color)
        guard let line = CTLineCreateTruncatedLine(whole, rect.width * 1.01, .end, more) else { return 0 }
        let wide = CTLineGetTypographicBounds(line, nil, nil, nil)
        context.saveGState()
        context.textMatrix = .identity
        // CoreText draws y-up; turned over about the baseline, which puts a
        // capital in the middle.
        context.translateBy(x: side == .left ? rect.minX : rect.maxX - wide, y: rect.midY + CTFontGetCapHeight(face) / 2)
        context.scaleBy(x: 1, y: -1)
        context.textPosition = .zero
        CTLineDraw(line, context)
        context.restoreGState()
        return wide
    }

    /// `text` in lines `width` wide, no more than `most`, the last with all that
    /// is left. A line ends between words: one word wider than the line has it to
    /// itself, and is cut as it is written.
    static func parts(_ text: String, _ font: CTFontUIFontType, _ size: CGFloat, _ width: CGFloat, most: Int) -> [String] {
        guard most > 0, !text.isEmpty else { return [] }
        let face = CTFontCreateUIFontForLanguage(font, size, nil) ?? CTFontCreateWithName("Helvetica" as CFString, size, nil)
        let whole = text as NSString
        let setter = CTTypesetterCreateWithAttributedString(NSAttributedString(string: text, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): face]))
        let breaks = breaks(in: whole)
        var parts: [String] = [], at = 0
        while at < whole.length {
            let room = at + CTTypesetterSuggestLineBreak(setter, at, width)
            let end = parts.count == most - 1 ? whole.length : breaks.last { $0 > at && $0 <= room } ?? breaks.first { $0 > at } ?? whole.length
            parts.append(whole.substring(with: NSRange(location: at, length: end - at)).trimmingCharacters(in: .whitespacesAndNewlines))
            at = end
        }
        return parts
    }

    /// Where a line of `text` may end: after a word, and in writing without
    /// spaces wherever its language has it.
    private static func breaks(in text: NSString) -> [Int] {
        let tokens = CFStringTokenizerCreate(nil, text, CFRange(location: 0, length: text.length), kCFStringTokenizerUnitLineBreak, nil)
        var breaks: [Int] = []
        while CFStringTokenizerAdvanceToNextToken(tokens) != [] {
            let word = CFStringTokenizerGetCurrentTokenRange(tokens)
            breaks.append(word.location + word.length)
        }
        return breaks
    }
}
