import Foundation
import TNModel
import UIKit

/// RTF as a text box's runs, and a text box as RTF: its fonts by name, sizes,
/// bold, italic, underline, colors, and web and email links.
package enum RichText {
    /// `text` as a page of `appearance` shows it, for another app, and how
    /// much room its words take up there, in points. `scale` is how many
    /// points one of the RTF's is.
    ///
    /// A list's marks and Markdown's looks are written out, since nothing
    /// there draws them, and a quote's bar is left out.
    package static func write(_ text: TextLayer, appearance: PageAppearance, scale: Double) -> (rtf: Data, size: CGSize)? {
        let shown = TextTypesetting.shown(text, appearance: appearance), words = NSMutableAttributedString()
        for range in TextTypesetting.paragraphRanges(of: shown.string as NSString) where range.length > 0 {
            let held = shown.attributes(at: range.location, effectiveRange: nil)
            let kind = held[TextTypesetting.paragraphKey] as? TextParagraph ?? .body
            let indent = TextTypesetting.indent(of: kind, size: (held[TextTypesetting.styleKey] as? TextStyle ?? .body).size) / scale
            let paragraph = NSMutableParagraphStyle(), own = held[.paragraphStyle] as? NSParagraphStyle
            paragraph.alignment = own?.alignment ?? .left
            paragraph.minimumLineHeight = (own?.minimumLineHeight ?? 0) / scale
            paragraph.maximumLineHeight = (own?.maximumLineHeight ?? 0) / scale
            paragraph.headIndent = indent
            paragraph.firstLineHeadIndent = mark(of: kind) == nil ? indent : 0
            paragraph.tabStops = indent > 0 ? [NSTextTab(textAlignment: .left, location: indent)] : []
            shown.enumerateAttributes(in: range) { attributes, part, _ in
                let style = attributes[TextTypesetting.shownKey] as? TextStyle ?? attributes[TextTypesetting.styleKey] as? TextStyle ?? .body
                var written: [NSAttributedString.Key: Any] = [
                    .font: UIFont(descriptor: face(of: style), size: style.size / scale),
                    .foregroundColor: TextTypesetting.foreground(style, appearance: appearance), .paragraphStyle: paragraph,
                ]
                if part.location == range.location, let mark = mark(of: kind) { words.append(NSAttributedString(string: mark + "\t", attributes: written)) }
                if style.underline { written[.underlineStyle] = NSUnderlineStyle.single.rawValue }
                if let link = style.link.flatMap(TextRun.address) { written[.link] = link }
                if let highlight = attributes[TextTypesetting.highlightKey] {
                    written[.backgroundColor] = opaque(UIColor(cgColor: TextTypesetting.highlight(highlight, appearance: appearance)), on: appearance)
                }
                words.append(NSAttributedString(string: (shown.string as NSString).substring(with: part), attributes: written))
            }
        }
        // Words that keep to one line each do in another font as well.
        let isWrapped = !text.hugs || TextTypesetting.size(of: text, width: 100_000).width > text.rect.width + 1
        let room = CGSize(width: isWrapped ? text.rect.width / scale : 100_000, height: .greatestFiniteMagnitude)
        let taken = words.boundingRect(with: room, options: [.usesLineFragmentOrigin], context: nil)
        guard let rtf = try? words.data(from: NSRange(location: 0, length: words.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]) else { return nil }
        return (rtf, CGSize(width: isWrapped ? text.rect.width : ceil(taken.width * scale) + 1, height: max(ceil(taken.height * scale), 1)))
    }

    private static func mark(of kind: TextParagraph) -> String? {
        switch kind {
        case .bullet: "\u{2022}"
        case .todo: "\u{25CB}"
        case .done: "\u{2713}"
        case .body, .title, .heading, .small, .quote: nil
        }
    }

    /// The system's own faces have no name another app can ask for them by,
    /// so each goes as the nearest that has one and is on every iPad. Taste.
    private static func face(of style: TextStyle) -> UIFontDescriptor {
        let family = switch style.font {
        case .system: "Helvetica Neue"
        case .serif: "Georgia"
        case .rounded: "Avenir Next"
        case .mono: "Menlo"
        case .family(let name): UIFont.fontNames(forFamilyName: name).isEmpty ? "Helvetica Neue" : name
        }
        return (TextTypesetting.resolve(style.with(font: .family(family))) as UIFont).fontDescriptor
    }

    /// RTF's colors can't be seen through.
    private static func opaque(_ color: UIColor, on appearance: PageAppearance) -> UIColor {
        let color = Self.color(color), paper = appearance.paper
        func part(_ over: UInt8, _ under: UInt8) -> CGFloat { (CGFloat(over) * CGFloat(color.alpha) + CGFloat(under) * CGFloat(255 - color.alpha)) / 255 / 255 }
        return UIColor(red: part(color.red, paper.red), green: part(color.green, paper.green), blue: part(color.blue, paper.blue), alpha: 1)
    }

    /// Nil for what is not RTF. `scale` is how many points one of its is.
    package static func read(_ rtf: Data, scale: Double) -> (runs: [TextRun], isCentered: Bool)? {
        guard let text = try? NSAttributedString(data: rtf, options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil) else { return nil }
        var runs: [TextRun] = []
        text.enumerateAttributes(in: NSRange(location: 0, length: text.length)) { attributes, range, _ in
            let font = attributes[.font] as? UIFont, traits = font?.fontDescriptor.symbolicTraits ?? []
            let address = (attributes[.link] as? URL)?.absoluteString ?? attributes[.link] as? String
            let link = address.flatMap { TextRun.address($0) == nil ? nil : $0 }
            // The system's own face has a name with a dot before it.
            let family = font?.familyName.hasPrefix(".") == false ? font?.familyName : nil
            runs.append(TextRun(string: text.attributedSubstring(from: range).string, style: TextStyle(
                font: family.map(TextFont.family) ?? .system, size: (font?.pointSize ?? 12) * scale,
                bold: traits.contains(.traitBold), italic: traits.contains(.traitItalic),
                underline: attributes[.underlineStyle] as? Int ?? 0 != 0 || address != nil && link == nil,
                color: (attributes[.foregroundColor] as? UIColor).map(color) ?? .black,
                highlight: (attributes[.backgroundColor] as? UIColor).map(color).flatMap { $0.alpha > 0 ? $0 : nil }, link: link
            )))
        }
        let paragraph = text.length > 0 ? text.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle : nil
        return (TextRun.merging(runs), paragraph?.alignment == .center)
    }

    private static func color(_ color: UIColor) -> RGBA8 {
        var (red, green, blue, alpha): (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 1)
        color.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        func byte(_ part: CGFloat) -> UInt8 { UInt8((min(max(part, 0), 1) * 255).rounded()) }
        return RGBA8(red: byte(red), green: byte(green), blue: byte(blue), alpha: byte(alpha))
    }
}
