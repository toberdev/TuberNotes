import Foundation

/// What the signs of the fonts Word keeps signs in are called by Unicode. The
/// converter gives the letter that has the sign's place instead, and the iPad
/// has none of the fonts but Symbol.
enum WordSigns {
    static func isSigns(_ font: String) -> Bool { fonts[font.lowercased()] != nil }

    /// Nil for a letter that is itself, or a sign that Unicode has no plain one
    /// for.
    static func sign(_ letter: Unicode.Scalar, in font: String) -> String? {
        guard let signs = fonts[font.lowercased()] else { return nil }
        // Word writes them where Unicode leaves room for anyone's.
        let place = 0xF000...0xF0FF ~= letter.value ? letter.value - 0xF000 : letter.value
        return signs[Int(place)].map(String.init)
    }

    private static let fonts: [String: [Int: Character]] = ["symbol": symbol, "wingdings": wingdings, "wingdings 2": wingdings2]

    /// Adobe's encoding of Symbol. A dot is a place with nothing in it.
    private static let symbol = placed([
        0x21: "!∀#∃%&∋()∗+,−./0123456789:;<=>?≅ΑΒΧΔΕΦΓΗΙϑΚΛΜΝΟΠΘΡΣΤΥςΩΞΨΖ[∴]⊥_",
        0x61: "αβχδεφγηιϕκλμνοπθρστυϖωξψζ{|}∼",
        0xA1: "ϒ′≤⁄∞ƒ♣♦♥♠↔←↑→↓°±″≥×∝∂•÷≠≡≈…",
        0xBF: "↵ℵℑℜ℘⊗⊕∅∩∪⊃⊇⊄⊂⊆∈∉∠∇®©™∏√⋅¬∧∨⇔⇐⇑⇒⇓◊⟨®©™∑",
        0xF1: "⟩∫",
    ])

    private static let wingdings = placed([
        0x22: "✂", 0x28: "☎", 0x2A: "✉", 0x36: "⌛", 0x3F: "✍", 0x41: "✌", 0x45: "☜☞☝☟", 0x4A: "☺", 0x4C: "☹", 0x4E: "☠⚐", 0x51: "✈☼", 0x54: "❄",
        0x58: "✠✡", 0x6C: "●❍■□", 0x71: "❑❒⬧⧫◆❖", 0x7B: "❀✿❝❞", 0x81: "①②③④⑤⑥⑦⑧⑨⑩", 0x8C: "❶❷❸❹❺❻❼❽❾❿", 0x9E: "·•", 0xA1: "○", 0xA4: "◉◎", 0xA7: "▪◻",
        0xAA: "✦★✶", 0xD8: "➢", 0xDC: "➲", 0xDF: "←→↑↓↖↗↙↘", 0xE8: "➔", 0xEF: "⇦⇨⇧⇩⬄⇳", 0xFB: "✗✓☒☑",
    ])

    private static let wingdings2 = placed([0x4F: "✗✓☒☑", 0x52: "☑☒", 0x97: "●", 0xA3: "☐"])

    private static func placed(_ rows: [Int: String]) -> [Int: Character] {
        Dictionary(rows.flatMap { start, signs in signs.enumerated().map { (start + $0, $1) } }, uniquingKeysWith: { $1 })
    }
}
