import Foundation
import TNCore

/// The faces text is set in, by the name a run stores. Closed, so a saved
/// style naming any other face does not decode, rather than being drawn in
/// whatever face CoreText falls back to.
package enum TextFont: Sendable, Hashable, Codable, RawRepresentable {
    case system, serif, rounded, mono
    /// A font family by the name iPadOS gives it, from the font picker. One
    /// this iPad doesn't have is drawn in the system face and kept by name,
    /// so the text is right again on an iPad that has it.
    case family(String)

    private static let familyPrefix = "family:"

    package var rawValue: String {
        switch self {
        case .system: "system"
        case .serif: "serif"
        case .rounded: "rounded"
        case .mono: "mono"
        case .family(let name): Self.familyPrefix + name
        }
    }

    package init?(rawValue: String) {
        switch rawValue {
        case "system": self = .system
        case "serif": self = .serif
        case "rounded": self = .rounded
        case "mono": self = .mono
        default:
            guard rawValue.hasPrefix(Self.familyPrefix), rawValue.count > Self.familyPrefix.count else { return nil }
            self = .family(String(rawValue.dropFirst(Self.familyPrefix.count)))
        }
    }

    /// The system's own faces, which every iPad has: what the font menu
    /// lists above the picker.
    package static let builtIn: [TextFont] = [.system, .serif, .rounded, .mono]

    /// Whether this iPad can draw it. Text in one it can't is drawn in the
    /// system face.
    package var isHere: Bool {
        guard case .family(let name) = self else { return true }
        return TextTypesetting.has(family: name)
    }

    /// The name a person reads.
    package var name: String {
        switch self {
        case .system: "System"
        case .serif: "Serif"
        case .rounded: "Rounded"
        case .mono: "Mono"
        case .family(let name): name
        }
    }
}

/// A run minus its string: what a selection is styled with and what the
/// caret types with. No format change; `TextRun` keeps its flat keys.
package struct TextStyle: Sendable, Hashable, Codable {
    package let font: TextFont
    package let size: Double
    package let bold: Bool
    package let italic: Bool
    package let underline: Bool
    package let color: RGBA8
    /// The color behind the words, if they have one. Markdown says its own
    /// with marks.
    package let highlight: RGBA8?
    /// The address the words open (`TextRun.address`), if they have one.
    package let link: String?

    package init(font: TextFont, size: Double, bold: Bool, italic: Bool, underline: Bool, color: RGBA8, highlight: RGBA8? = nil, link: String? = nil) {
        self.font = font
        self.size = size
        self.bold = bold
        self.italic = italic
        self.underline = underline
        self.color = color
        self.highlight = highlight
        self.link = link
    }

    /// The yellow the bar's Highlight puts behind words.
    package static let marker = RGBA8(red: 0xFF, green: 0xE2, blue: 0x7A, alpha: 0xFF)

    /// What a link put on a page is written in, the blue a link's frame is
    /// drawn in. Words made one while typing keep their own color.
    package static let linkBlue = RGBA8(red: 0x2B, green: 0x70, blue: 0xC2, alpha: 0xFF)

    /// The system face at 16 points, opaque black. Taste, not measurement.
    package static let body = TextStyle(
        font: .system, size: 16, bold: false, italic: false, underline: false,
        color: RGBA8(red: 0, green: 0, blue: 0, alpha: 255)
    )

    /// This style with the named fields changed and every other kept.
    package func with(
        font: TextFont? = nil, size: Double? = nil, bold: Bool? = nil, italic: Bool? = nil, underline: Bool? = nil, color: RGBA8? = nil
    ) -> TextStyle {
        TextStyle(
            font: font ?? self.font, size: size ?? self.size, bold: bold ?? self.bold, italic: italic ?? self.italic,
            underline: underline ?? self.underline, color: color ?? self.color, highlight: highlight, link: link
        )
    }

    /// This style with `highlight` behind the words, or nothing.
    package func highlighted(_ highlight: RGBA8?) -> TextStyle {
        TextStyle(font: font, size: size, bold: bold, italic: italic, underline: underline, color: color, highlight: highlight, link: link)
    }

    /// This style on words that open `link`, or nothing. A link's blue goes
    /// with the link, so words that open nothing never look like they do.
    package func linked(_ link: String?) -> TextStyle {
        let isPlain = link == nil && self.link != nil && color == Self.linkBlue
        return TextStyle(
            font: font, size: size, bold: bold, italic: italic, underline: underline, color: isPlain ? Self.body.color : color,
            highlight: highlight, link: link
        )
    }

    /// This style on words that open nothing: what is typed after a link.
    package var unlinked: TextStyle { linked(nil) }

    /// This style with what belongs to the words themselves, a highlight and
    /// a link, as `words` has them.
    package func keeping(_ words: TextStyle) -> TextStyle {
        TextStyle(font: font, size: size, bold: bold, italic: italic, underline: underline, color: color, highlight: words.highlight, link: words.link)
    }
}

extension TextRun {
    package init(string: String, style: TextStyle) {
        self.init(
            string: string, font: style.font.rawValue, size: style.size,
            bold: style.bold, italic: style.italic, underline: style.underline,
            color: style.color.hex, highlight: style.highlight?.hex, link: style.link
        )
    }

    /// Parses through the one colour parser. Every stored run passed
    /// `isValid`, so a font or colour that does not parse here is a bug.
    package var style: TextStyle {
        guard let face = TextFont(rawValue: font), let parsed = RGBA8(hex: color) else {
            TNPrecondition.fail("a text run's font \(font) or colour \(color) does not parse; isValid was not run on it")
        }
        return TextStyle(font: face, size: size, bold: bold, italic: italic, underline: underline, color: parsed, highlight: highlight.flatMap(RGBA8.init(hex:)), link: link)
    }

    /// Adjacent runs of one style become one run, and an empty run merges
    /// away unless it is the whole text. Applied at commit.
    package static func merging(_ runs: [TextRun]) -> [TextRun] {
        var merged: [TextRun] = []
        for run in runs {
            if let last = merged.last, last.style == run.style {
                merged[merged.count - 1] = TextRun(string: last.string + run.string, style: last.style)
            } else if run.string.isEmpty, !merged.isEmpty {
                continue
            } else {
                merged.append(run)
            }
        }
        if merged.count > 1, merged.first?.string.isEmpty == true { merged.removeFirst() }
        return merged
    }
}

extension TextLayer {
    /// This text with one stretch of linked words, counted as `TypedLink`
    /// counts them, opening `link` instead, or nothing. Nil when there is no
    /// such stretch.
    package func relinked(stretch: Int, to link: String?) -> TextLayer? {
        var found = -1, last: String?
        var changed: [TextRun] = [], did = false
        for run in runs {
            if let own = run.link, own != last { found += 1 }
            last = run.link
            let isIt = run.link != nil && found == stretch
            did = did || isIt
            changed.append(isIt ? TextRun(string: run.string, style: run.style.linked(link)) : run)
        }
        return did ? with(runs: TextRun.merging(changed)) : nil
    }
}
