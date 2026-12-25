import CoreGraphics
import CoreText
import Foundation

/// The type formulas are set in: STIX Two Math, which every iPad has. A font
/// for mathematics says in its `MATH` table how high a power stands, how thick
/// a fraction's bar is, and which larger signs stand in for a fence, a root or
/// a sum. CoreText hands the table over as it is, so it is read here.
struct MathFont: @unchecked Sendable {
    /// Nil on a system that no longer has it: nothing else has the table.
    static let shared = MathFont()

    /// Everything here is in ems, y up.
    let scriptScale: Double
    let scriptScriptScale: Double
    let displayOperatorHeight: Double
    private let constants: [Double]
    private let vertical: [CGGlyph: Construction]
    private let italics: [CGGlyph: Double]
    private let accents: [CGGlyph: Double]
    private let font: CTFont

    /// The table's values in the order it has them.
    enum Constant: Int {
        case axisHeight = 1, accentBaseHeight
        case subscriptShiftDown = 4, subscriptTopMax, subscriptBaselineDropMin, superscriptShiftUp
        case superscriptBottomMin = 9, superscriptBaselineDropMax, subSuperscriptGapMin, superscriptBottomMaxWithSubscript, spaceAfterScript
        case upperLimitGapMin, upperLimitBaselineRiseMin, lowerLimitGapMin, lowerLimitBaselineDropMin
        case fractionNumeratorShiftUp = 28, fractionNumeratorDisplayShiftUp, fractionDenominatorShiftDown, fractionDenominatorDisplayShiftDown
        case fractionNumeratorGapMin, fractionNumeratorDisplayGapMin, fractionRuleThickness, fractionDenominatorGapMin, fractionDenominatorDisplayGapMin
        case overbarVerticalGap = 39, overbarRuleThickness, overbarExtraAscender, underbarVerticalGap, underbarRuleThickness, underbarExtraDescender
        case radicalVerticalGap, radicalDisplayVerticalGap, radicalRuleThickness, radicalExtraAscender, radicalKernBeforeDegree, radicalKernAfterDegree
    }

    subscript(constant: Constant) -> Double { constants[constant.rawValue] }
    let degreeRaise: Double

    /// The larger signs that stand in for one, and the parts it is built of
    /// past the largest.
    struct Construction {
        struct Part {
            let glyph: CGGlyph
            let start: Double, end: Double, length: Double
            let repeats: Bool
        }

        var variants: [(glyph: CGGlyph, height: Double)] = []
        var parts: [Part] = []
    }

    private let overlap: Double

    private init?() {
        let font = CTFontCreateWithName("STIXTwoMath-Regular" as CFString, 1_000, nil)
        guard let data = CTFontCopyTable(font, CTFontTableTag(kCTFontTableMATH), []) as Data? else { return nil }
        let table = Table(bytes: [UInt8](data)), unit = Double(CTFontGetUnitsPerEm(font))
        self.font = font
        let constants = table.offset(4), info = table.offset(6), variants = table.offset(8)
        scriptScale = Double(table.signed(constants)) / 100
        scriptScriptScale = Double(table.signed(constants + 2)) / 100
        displayOperatorHeight = Double(table[constants + 6]) / unit
        self.constants = (0..<51).map { Double(table.signed(constants + 8 + 4 * $0)) / unit }
        degreeRaise = Double(table.signed(constants + 8 + 4 * 51)) / 100

        func values(_ at: Int) -> [CGGlyph: Double] {
            guard table[at] != 0 else { return [:] }
            let start = info + Int(table[at]), glyphs = table.coverage(start + Int(table[start]))
            return Dictionary(uniqueKeysWithValues: glyphs.enumerated().map { ($1, Double(table.signed(start + 4 + 4 * $0)) / unit) })
        }
        italics = values(info)
        accents = values(info + 2)

        overlap = Double(table[variants]) / unit
        var vertical: [CGGlyph: Construction] = [:]
        for (n, glyph) in table.coverage(variants + Int(table[variants + 2])).enumerated() {
            let start = variants + Int(table[variants + 10 + 2 * n])
            var made = Construction()
            made.variants = (0..<Int(table[start + 2])).map { (table[start + 4 + 4 * $0], Double(table[start + 6 + 4 * $0]) / unit) }
            if table[start] != 0 {
                let assembly = start + Int(table[start])
                made.parts = (0..<Int(table[assembly + 4])).map { part in
                    let at = assembly + 6 + 10 * part
                    return .init(
                        glyph: table[at], start: Double(table[at + 2]) / unit, end: Double(table[at + 4]) / unit,
                        length: Double(table[at + 6]) / unit, repeats: table[at + 8] & 1 != 0
                    )
                }
            }
            vertical[glyph] = made
        }
        self.vertical = vertical
    }

    /// Big-endian halves, as every OpenType table is made of.
    private struct Table {
        let bytes: [UInt8]

        subscript(_ at: Int) -> UInt16 { at + 1 < bytes.count ? UInt16(bytes[at]) << 8 | UInt16(bytes[at + 1]) : 0 }
        func signed(_ at: Int) -> Int16 { Int16(bitPattern: self[at]) }
        func offset(_ at: Int) -> Int { Int(self[at]) }

        func coverage(_ at: Int) -> [CGGlyph] {
            let count = Int(self[at + 2])
            guard self[at] == 2 else { return (0..<count).map { self[at + 4 + 2 * $0] } }
            return (0..<count).flatMap { range -> [CGGlyph] in
                let first = self[at + 4 + 6 * range], last = self[at + 6 + 6 * range]
                return first <= last ? Array(first...last) : []
            }
        }
    }

    // MARK: Signs

    /// A sign as it is drawn on the line.
    func box(_ character: Character) -> MathBox {
        guard let glyph = glyph(character) else { return fallback(character) }
        return box(glyph)
    }

    /// As tall as `height` or taller, where the font has one or can build it;
    /// centred on the axis.
    func box(_ character: Character, atLeast height: Double) -> MathBox {
        guard let glyph = glyph(character), let made = vertical[glyph] else { return box(character).centred(on: self[.axisHeight]) }
        let variant = made.variants.first { $0.height >= height }
        if variant == nil, !made.parts.isEmpty { return build(made.parts, height).centred(on: self[.axisHeight]) }
        return box(variant?.glyph ?? made.variants.last?.glyph ?? glyph).centred(on: self[.axisHeight])
    }

    private func build(_ parts: [Construction.Part], _ height: Double) -> MathBox {
        var repeats = 0
        func pieces() -> [Construction.Part] { parts.flatMap { [Construction.Part](repeating: $0, count: $0.repeats ? repeats : 1) } }
        func longest(_ pieces: [Construction.Part]) -> Double { pieces.reduce(0) { $0 + $1.length } - overlap * Double(max(pieces.count - 1, 0)) }
        while longest(pieces()) < height, repeats < 400 { repeats += 1 }
        let pieces = pieces()
        guard !pieces.isEmpty else { return MathBox() }
        // Pushed together evenly, no further than their ends reach.
        let spare = max(0, longest(pieces) - height) / Double(max(pieces.count - 1, 1))
        var box = MathBox(), top = 0.0
        for (n, piece) in pieces.enumerated() {
            if n > 0 { top -= min(overlap + spare, pieces[n - 1].end, piece.start, piece.length) }
            let part = self.box(piece.glyph)
            box.add(part, x: 0, y: top + part.descent)
            top += piece.length
        }
        return box
    }

    private func glyph(_ character: Character) -> CGGlyph? {
        let units = Array(String(character).utf16)
        var glyphs = [CGGlyph](repeating: 0, count: units.count)
        guard CTFontGetGlyphsForCharacters(font, units, &glyphs, units.count) else { return nil }
        // A pair of halves is one sign, and its second glyph is 0.
        return glyphs[0] == 0 ? nil : glyphs[0]
    }

    private func box(_ glyph: CGGlyph) -> MathBox { box(glyph, in: font, italic: italics[glyph] ?? 0, accent: accents[glyph]) }

    private func box(_ glyph: CGGlyph, in font: CTFont, italic: Double, accent: Double?) -> MathBox {
        var glyph = glyph, advance = CGSize.zero
        CTFontGetAdvancesForGlyphs(font, .horizontal, &glyph, &advance, 1)
        var toEms = CGAffineTransform(scaleX: 0.001, y: 0.001)
        // A space has no outline.
        guard let path = CTFontCreatePathForGlyph(font, glyph, &toEms), !path.isEmpty else { return MathBox(width: advance.width / 1_000) }
        let bounds = path.boundingBoxOfPath
        return MathBox(pieces: [.init(path: path)], width: advance.width / 1_000, ascent: bounds.maxY, descent: -bounds.minY, italic: italic, accent: accent)
    }

    /// A sign the font has not, as in `\text` in another script, from the font
    /// the system would type it in.
    private func fallback(_ character: Character) -> MathBox {
        let string = String(character) as CFString
        let other = CTFontCreateForString(font, string, CFRange(location: 0, length: CFStringGetLength(string)))
        let units = Array(String(character).utf16)
        var glyphs = [CGGlyph](repeating: 0, count: units.count)
        CTFontGetGlyphsForCharacters(other, units, &glyphs, units.count)
        return box(glyphs[0], in: other, italic: 0, accent: nil)
    }
}

/// A piece of a set formula: its outline from where it begins on its line, in
/// ems, y up.
struct MathBox {
    struct Piece {
        let path: CGPath
        var at = CGAffineTransform.identity
    }

    var pieces: [Piece] = []
    var width = 0.0
    var ascent = 0.0
    /// Below the line, so negative for what stands clear of it.
    var descent = 0.0
    /// How far its top leans past its width.
    var italic = 0.0
    /// Where an accent's middle goes, or its own if it is one.
    var accent: Double?

    var height: Double { ascent + descent }

    var path: CGPath {
        let path = CGMutablePath()
        for piece in pieces { path.addPath(piece.path, transform: piece.at) }
        return path
    }

    /// `box` with its beginning at `x`, `y`; as wide as the wider of the two.
    mutating func add(_ box: MathBox, x: Double, y: Double) {
        let wasEmpty = pieces.isEmpty && ascent == 0 && descent == 0
        pieces += box.moved(by: CGAffineTransform(translationX: x, y: y))
        ascent = wasEmpty ? box.ascent + y : max(ascent, box.ascent + y)
        descent = wasEmpty ? box.descent - y : max(descent, box.descent - y)
        width = max(width, x + box.width)
    }

    mutating func addRule(x: Double, y: Double, width: Double, thickness: Double) {
        add(MathBox(pieces: [.init(path: CGPath(rect: CGRect(x: 0, y: 0, width: width, height: thickness), transform: nil))], width: width, ascent: thickness), x: x, y: y)
    }

    func scaled(by scale: Double) -> MathBox {
        guard scale != 1 else { return self }
        return MathBox(
            pieces: moved(by: CGAffineTransform(scaleX: scale, y: scale)), width: width * scale, ascent: ascent * scale, descent: descent * scale, italic: italic * scale, accent: accent.map { $0 * scale }
        )
    }

    private func moved(by move: CGAffineTransform) -> [Piece] { pieces.map { Piece(path: $0.path, at: $0.at.concatenating(move)) } }

    func centred(on axis: Double) -> MathBox {
        var centred = MathBox(italic: italic, accent: accent)
        centred.add(self, x: 0, y: axis - (ascent - descent) / 2)
        return centred
    }
}
