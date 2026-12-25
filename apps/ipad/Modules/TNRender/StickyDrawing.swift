import CoreGraphics
import CoreText
import Foundation
import TNCore
import TNModel

/// A sticky note's paper and what is typed on it. The ink on it is the page's
/// and is drawn with the page's, but for a folded note's, which is on no page
/// and is here as the note's name.
enum StickyDrawing {
    static func draw(_ layer: Layer, _ note: StickyNote, appearance: PageAppearance, in context: CGContext) {
        context.saveGState()
        defer { context.restoreGState() }
        note.isFolded ? drawFolded(layer, note, appearance, context) : drawOpen(layer, note, appearance, context)
    }

    private static func drawOpen(_ layer: Layer, _ note: StickyNote, _ appearance: PageAppearance, _ context: CGContext) {
        let outline = StickyLook.outline(width: note.width, height: note.height, by: layer.paperToPage)
        fill(outline, with: StickyLook.paper(note.color, on: appearance), over: StickyLook.shadows, at: layer.paperScale, in: context)
        guard let text = note.text else { return }
        context.concatenate(layer.paperToPage)
        TextTypesetting.draw(text, appearance: appearance, in: context)
    }

    /// `path` over its shadows, which fall down the page however the note is
    /// turned. A context takes a shadow in its own pixels, whatever its
    /// transform is.
    static func fill(_ path: CGPath, with color: RGBA8, over shadows: [(drop: Double, blur: Double, opacity: Double)], at scale: Double, in context: CGContext) {
        let ctm = context.ctm, zoom = sqrt(abs(ctm.a * ctm.d - ctm.b * ctm.c))
        context.setFillColor(Renderer.cgColor(color))
        for shadow in shadows.reversed() {
            let drop = CGSize(width: ctm.c * shadow.drop * scale, height: ctm.d * shadow.drop * scale)
            context.setShadow(offset: drop, blur: shadow.blur * scale * zoom, color: CGColor(gray: 0, alpha: shadow.opacity))
            context.addPath(path)
            context.fillPath()
        }
        context.setShadow(offset: .zero, blur: 0, color: nil)
    }

    // MARK: Folded

    private static func drawFolded(_ layer: Layer, _ note: StickyNote, _ appearance: PageAppearance, _ context: CGContext) {
        let placement = layer.placement, scale = layer.paperScale
        // In the strip's own points, `scale` of them to one of the note's.
        let size = CGSize(width: placement.a / scale, height: placement.d / scale)
        context.translateBy(x: placement.tx, y: placement.ty)
        context.scaleBy(x: scale, y: scale)
        let strip = CGPath(
            roundedRect: CGRect(origin: .zero, size: size), cornerWidth: StickyLook.foldedRadius, cornerHeight: StickyLook.foldedRadius, transform: nil
        )
        fill(strip, with: StickyLook.folded(note.color, on: appearance), over: [StickyLook.shadows[0]], at: 1, in: context)
        context.addPath(strip)
        context.setStrokeColor(Renderer.cgColor(StickyLook.paper(note.color, on: appearance)))
        context.setLineWidth(1)
        context.strokePath()

        let words = appearance.isDark ? RGBA8(red: 0xEC, green: 0xED, blue: 0xEF, alpha: 0xFF) : RGBA8(red: 0x1C, green: 0x20, blue: 0x24, alpha: 0xFF)
        let inset = StickyLook.foldedInset, icon = StickyLook.foldedIcon
        drawIcon(in: CGRect(x: inset, y: (size.height - icon) / 2, width: icon, height: icon), color: words, context)
        let left = inset + icon + 6
        let room = CGRect(x: left, y: 0, width: size.width - left - inset, height: size.height)
        guard room.width > 8 else { return }
        if let line = note.text.flatMap(firstLine) {
            drawName(line, in: room, color: words, context)
        } else if let line = firstLine(of: note.tucked) {
            drawName(line, in: room, appearance: appearance, context)
        } else {
            drawName("Sticky note", in: room, color: words, context)
        }
    }

    /// The first words typed, without Markdown's marks.
    private static func firstLine(_ text: TextLayer) -> String? {
        for line in text.string.split(whereSeparator: \.isNewline) {
            let read = text.mode == .markdown ? MarkdownText.words(of: String(line)) : String(line)
            let words = read.trimmingCharacters(in: .whitespaces)
            if !words.isEmpty { return words }
        }
        return nil
    }

    private static func drawName(_ words: String, in room: CGRect, color: RGBA8, _ context: CGContext) {
        let style = TextStyle(font: .system, size: 11.5, bold: false, italic: false, underline: false, color: color)
        let attributes = TextTypesetting.attributes(for: style, alignment: .leading, appearance: .light)
        let whole = CTLineCreateWithAttributedString(NSAttributedString(string: words, attributes: attributes))
        let dots = CTLineCreateWithAttributedString(NSAttributedString(string: "\u{2026}", attributes: attributes))
        guard let line = CTLineCreateTruncatedLine(whole, room.width, .end, dots) else { return }
        var ascent: CGFloat = 0, descent: CGFloat = 0
        _ = CTLineGetTypographicBounds(line, &ascent, &descent, nil)
        context.saveGState()
        context.translateBy(x: room.minX, y: room.midY + (ascent - descent) / 2)
        context.scaleBy(x: 1, y: -1)
        context.textPosition = .zero
        CTLineDraw(line, context)
        context.restoreGState()
    }

    /// The first line written on the note: the topmost writing and what is
    /// beside it. Nil when nothing was written, and for a drawing taller than
    /// a line, which says nothing small.
    static func firstLine(of ink: Ink) -> Ink? {
        let written = ink.strokes.filter { !$0.isFill && !$0.pen.kind.isHighlighter && $0.isVisible }.sorted { $0.bounds.minY < $1.bounds.minY }
        guard let first = written.first else { return nil }
        let heights = written.map { Double($0.bounds.height) }.sorted(), usual = max(heights[heights.count / 2], 6)
        var line = [first], box = first.bounds
        for stroke in written.dropFirst() where stroke.bounds.midY < box.maxY {
            guard Double(box.union(stroke.bounds).height) <= max(2.5 * usual, Double(box.height)) else { continue }
            line.append(stroke)
            box = box.union(stroke.bounds)
        }
        let taken = Set(line.map(\.id))
        return Ink(strokes: ink.strokes.filter { taken.contains($0.id) })
    }

    private static func drawName(_ line: Ink, in room: CGRect, appearance: PageAppearance, _ context: CGContext) {
        let bounds = line.bounds.insetBy(dx: -1, dy: -1)
        guard !bounds.isNull, bounds.width > 0, bounds.height > 0 else { return }
        // As tall as a line of type, or smaller to show all of it, down to
        // where it could not be read.
        let tallest = 20.0, least = 0.55
        let fit = min(tallest / bounds.height, 1)
        let scale = max(min(fit, room.width / bounds.width), fit * least)
        let shown = CGRect(x: bounds.minX, y: bounds.minY, width: min(bounds.width, room.width / scale), height: bounds.height)
        let ctm = context.ctm, pixels = scale * sqrt(abs(ctm.a * ctm.d - ctm.b * ctm.c))
        let image = InkDrawing.rasterize(line, in: shown, scale: min(max(pixels, 1), Renderer.maximumLongEdgePixels / max(shown.width, shown.height)), appearance: appearance)
        guard let image else { return }
        let size = CGSize(width: shown.width * scale, height: shown.height * scale)
        Renderer.drawUpright(image, in: CGRect(x: room.minX, y: room.midY - size.height / 2, width: size.width, height: size.height), context: context)
    }

    /// The sticky note's icon (`Tools/icons/drawings.py`), which is made on a
    /// square of 24.
    private static func drawIcon(in rect: CGRect, color: RGBA8, _ context: CGContext) {
        let path = CGMutablePath(), far = 20.2, near = 3.8, round = 2.6
        path.move(to: CGPoint(x: 13.4, y: far))
        path.addLine(to: CGPoint(x: near + round, y: far))
        path.addArc(tangent1End: CGPoint(x: near, y: far), tangent2End: CGPoint(x: near, y: near), radius: round)
        path.addArc(tangent1End: CGPoint(x: near, y: near), tangent2End: CGPoint(x: far, y: near), radius: round)
        path.addArc(tangent1End: CGPoint(x: far, y: near), tangent2End: CGPoint(x: far, y: far), radius: round)
        path.addLine(to: CGPoint(x: far, y: 13.4))
        path.addCurve(to: CGPoint(x: 13.4, y: far), control1: CGPoint(x: far, y: 17.2), control2: CGPoint(x: 17.2, y: far))
        path.closeSubpath()
        path.move(to: CGPoint(x: 13.4, y: far))
        path.addCurve(to: CGPoint(x: 14.6, y: 14.8), control1: CGPoint(x: 14.6, y: 18.6), control2: CGPoint(x: 14.8, y: 17.2))
        path.addCurve(to: CGPoint(x: far, y: 13.4), control1: CGPoint(x: 17, y: 15), control2: CGPoint(x: 18.6, y: 14.6))
        context.saveGState()
        context.translateBy(x: rect.minX, y: rect.minY)
        context.scaleBy(x: rect.width / 24, y: rect.height / 24)
        context.addPath(path)
        context.setStrokeColor(Renderer.cgColor(color))
        context.setLineWidth(1.6)
        context.setLineJoin(.round)
        context.strokePath()
        context.restoreGState()
    }
}
