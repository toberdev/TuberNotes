import UIKit

/// What a font the iPad lacks is drawn in. Left alone the system takes Times
/// for every one of them, and the fonts Office starts a file in, Calibri and
/// Aptos, are two.
enum StandInFonts {
    /// The page's rules for each of the `missing`: the face itself where the
    /// name is a face's, as `Helvetica Neue Medium` is, and otherwise the one
    /// that is most like it, as wide over English as the font is, so that
    /// words fill the lines they did. The page finds a face only by its
    /// PostScript name, which UIKit knows from the other.
    @MainActor
    static func rules(for missing: [String]) -> String {
        missing
            .flatMap { name -> [String] in
                guard let look = look(of: name) else { return [] }
                return zip(["", " Bold", " Italic", " Bold Italic"], look.faces.names).map { style, face in
                    let own = UIFont(name: name + style, size: 12)?.fontName ?? name + style, width = style.contains("Bold") ? look.boldWidth : look.width
                    return """
                    @font-face { font-family: "\(name)"; src: local("\(own)"), local("\(face)"); \
                    font-weight: \(style.contains("Bold") ? "bold" : "normal"); font-style: \(style.contains("Italic") ? "italic" : "normal")\(width == 100 ? "" : "; size-adjust: \(width)%") }

                    """
                }
            }
            .joined()
    }

    /// How high Word makes a line of each of the `missing` that are known, as
    /// a share of its size, by its name in small letters.
    static func lines(for missing: [String]) -> [String: Double] {
        Dictionary(missing.compactMap { name in look(of: name)?.line.map { (name.lowercased(), $0) } }, uniquingKeysWith: { $1 })
    }

    private enum Faces {
        case arial, times, menlo, georgia, palatino, avenir, gillSans

        /// Plain, bold, slanted and both.
        var names: [String] {
            switch self {
            case .arial: ["ArialMT", "Arial-BoldMT", "Arial-ItalicMT", "Arial-BoldItalicMT"]
            case .times: ["TimesNewRomanPSMT", "TimesNewRomanPS-BoldMT", "TimesNewRomanPS-ItalicMT", "TimesNewRomanPS-BoldItalicMT"]
            case .menlo: ["Menlo-Regular", "Menlo-Bold", "Menlo-Italic", "Menlo-BoldItalic"]
            case .georgia: ["Georgia", "Georgia-Bold", "Georgia-Italic", "Georgia-BoldItalic"]
            case .palatino: ["Palatino-Roman", "Palatino-Bold", "Palatino-Italic", "Palatino-BoldItalic"]
            case .avenir: ["Avenir-Book", "Avenir-Heavy", "Avenir-BookOblique", "Avenir-HeavyOblique"]
            case .gillSans: ["GillSans", "GillSans-Bold", "GillSans-Italic", "GillSans-BoldItalic"]
            }
        }
    }

    private struct Look {
        let faces: Faces
        /// How wide the font is beside the stand-in, in hundredths, plain and
        /// bold.
        var width = 100
        var boldWidth = 100
        var line: Double?
    }

    /// Nil for one that is left to Times, whose own size and lines it has.
    private static func look(of name: String) -> Look? {
        let folded = name.lowercased()
        if let known = known.first(where: { folded.hasPrefix($0.0) }) { return known.1 }
        guard !serifs.contains(where: folded.contains) else { return nil }
        return Look(faces: codes.contains(where: folded.contains) ? .menlo : .arial)
    }

    /// Measured over a paragraph of English against the fonts Word comes with.
    /// A longer name comes before one it begins with.
    private static let known: [(String, Look)] = [
        ("calibri light", Look(faces: .arial, width: 91, boldWidth: 91, line: 1.2207)),
        ("calibri", Look(faces: .arial, width: 92, boldWidth: 88, line: 1.2207)),
        ("aptos narrow", Look(faces: .arial, width: 88, boldWidth: 86, line: 1.2207)),
        ("aptos light", Look(faces: .arial, width: 94, boldWidth: 94, line: 1.2207)),
        ("aptos", Look(faces: .arial, width: 96, boldWidth: 94, line: 1.2207)),
        ("cambria", Look(faces: .times, width: 106, boldWidth: 107, line: 1.1724)),
        ("candara", Look(faces: .arial, width: 95, boldWidth: 90, line: 1.2207)),
        ("corbel", Look(faces: .arial, width: 92, boldWidth: 90, line: 1.2075)),
        ("constantia", Look(faces: .times, width: 108, boldWidth: 110, line: 1.2207)),
        ("consolas", Look(faces: .menlo, width: 91, boldWidth: 91, line: 1.1709)),
        ("tahoma", Look(faces: .arial, width: 102, boldWidth: 107, line: 1.207)),
        ("century gothic", Look(faces: .avenir, width: 109, boldWidth: 102, line: 1.2261)),
        ("franklin gothic", Look(faces: .arial, width: 95, boldWidth: 95, line: 1.1338)),
        ("garamond", Look(faces: .times, width: 96, boldWidth: 99, line: 1.125)),
        ("book antiqua", Look(faces: .palatino, line: 1.2056)),
        ("palatino linotype", Look(faces: .palatino, line: 1.3491)),
        ("bookman", Look(faces: .georgia, width: 112, boldWidth: 103, line: 1.1738)),
        ("century", Look(faces: .georgia, width: 106, boldWidth: 102, line: 1.2021)),
        ("gill sans mt", Look(faces: .gillSans, boldWidth: 92, line: 1.1597)),
        ("tw cen mt", Look(faces: .arial, width: 91, boldWidth: 89, line: 1.0889)),
        ("lucida sans unicode", Look(faces: .arial, width: 111, boldWidth: 111, line: 1.5366)),
        ("lucida sans", Look(faces: .arial, width: 111, boldWidth: 111, line: 1.1777)),
        ("lucida console", Look(faces: .menlo, line: 1)),
        ("perpetua", Look(faces: .times, width: 90, boldWidth: 90, line: 1.146)),
        ("goudy old style", Look(faces: .times, width: 98, boldWidth: 98, line: 1.2002)),
    ]

    private static let serifs = [
        "garamond", "antiqua", "palatino", "bookman", "schoolbook", "times", "roman", "serif", "mincho", "song", "ming",
    ]
    private static let codes = ["console", "courier", "mono"]
}
