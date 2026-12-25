import Foundation

/// A formula of Word's (ECMA-376, part 1, 22.1) written as LaTeX, which the
/// app sets formulas from.
enum WordFormula {
    /// `node` is an `m:oMath`, or anything in one.
    static func latex(_ node: OfficeNode) -> String { row(node.children) }

    private static func row(_ nodes: [OfficeNode], isLined: Bool = false) -> String {
        nodes.map { one($0, isLined: isLined) }.joined(separator: " ")
    }

    private static func group(_ node: OfficeNode?, isLined: Bool = false) -> String { "{\(row(node?.children ?? [], isLined: isLined))}" }

    private static func one(_ node: OfficeNode, isLined: Bool) -> String {
        /// What it says of itself, by name: its value, or that it is there.
        func says(_ name: String) -> String? {
            node["\(node.name)Pr"]?[name].map { $0.attributes["m:val"] ?? "1" }
        }
        func isOn(_ name: String) -> Bool { says(name).map { !["0", "off", "false"].contains($0) } ?? false }
        switch node.name {
        case "m:r": return run(node, isLined: isLined)
        case "m:f":
            let over = group(node["m:num"]), under = group(node["m:den"])
            return switch says("m:type") {
            case "lin", "skw": "\(over)/\(under)"
            case "noBar": "\\begin{matrix}\(over)\\\\\(under)\\end{matrix}"
            default: "\\frac\(over)\(under)"
            }
        case "m:sSup": return "\(group(node["m:e"]))^\(group(node["m:sup"]))"
        case "m:sSub": return "\(group(node["m:e"]))_\(group(node["m:sub"]))"
        case "m:sSubSup": return "\(group(node["m:e"]))_\(group(node["m:sub"]))^\(group(node["m:sup"]))"
        case "m:sPre": return "{}_\(group(node["m:sub"]))^\(group(node["m:sup"]))\(group(node["m:e"]))"
        case "m:rad":
            let index = isOn("m:degHide") ? "" : row(node["m:deg"]?.children ?? []).trimmingCharacters(in: .whitespaces)
            return "\\sqrt\(index.isEmpty ? "" : "[{\(index)}]")\(group(node["m:e"]))"
        case "m:nary":
            var written = letter(says("m:chr").flatMap(\.first) ?? "∫")
            if !isOn("m:subHide"), node["m:sub"]?.children.isEmpty == false { written += "_\(group(node["m:sub"]))" }
            if !isOn("m:supHide"), node["m:sup"]?.children.isEmpty == false { written += "^\(group(node["m:sup"]))" }
            return "\(written) \(group(node["m:e"]))"
        case "m:d":
            let inside = node.all("m:e").map { row($0.children) }.joined(separator: " \(letter(says("m:sepChr").flatMap(\.first) ?? "|")) ")
            return "\\left\(fence(says("m:begChr") ?? "("))\(inside)\\right\(fence(says("m:endChr") ?? ")"))"
        case "m:func": return "\(row(node["m:fName"]?.children ?? [])) \(group(node["m:e"]))"
        case "m:limLow": return "\(row(node["m:e"]?.children ?? []))_\(group(node["m:lim"]))"
        case "m:limUpp": return "\\overset\(group(node["m:lim"]))\(group(node["m:e"]))"
        case "m:acc":
            let accent = switch says("m:chr").flatMap(\.unicodeScalars.first) {
            case "\u{303}": "tilde"
            case "\u{304}", "\u{305}": "bar"
            case "\u{307}": "dot"
            case "\u{308}": "ddot"
            case "\u{20D6}", "\u{20D7}": "vec"
            default: "hat"
            }
            return "\\\(accent)\(group(node["m:e"]))"
        case "m:bar": return "\\\(says("m:pos") == "top" ? "overline" : "underline")\(group(node["m:e"]))"
        case "m:m":
            let rows = node.all("m:mr").map { $0.all("m:e").map { row($0.children) }.joined(separator: " & ") }
            return "\\begin{matrix}\(rows.joined(separator: "\\\\"))\\end{matrix}"
        // Its lines meet where Word has an `&` among their words.
        case "m:eqArr": return "\\begin{aligned}\(node.all("m:e").map { row($0.children, isLined: true) }.joined(separator: "\\\\"))\\end{aligned}"
        case "m:groupChr", "m:borderBox", "m:box", "m:phant", "m:e": return row((node["m:e"] ?? node).children, isLined: isLined)
        // Words that were put in or changed with changes tracked.
        case "w:ins", "w:hyperlink", "m:oMath": return row(node.children, isLined: isLined)
        default: return ""
        }
    }

    private static func run(_ node: OfficeNode, isLined: Bool) -> String {
        let words = SlideMarkup.plainLetters(node.all("m:t").map(\.text).joined()), says = node["m:rPr"]
        if says?["m:nor"] != nil { return "\\text{\(words.filter { !"{}\\".contains($0) })}" }
        let name = words.trimmingCharacters(in: .whitespaces)
        if name.count > 1, name.allSatisfy({ $0.isASCII && $0.isLetter }), says?["m:sty"]?.attributes["m:val"] == "p" {
            return functions.contains(name) ? "\\\(name) " : "\\operatorname{\(name)}"
        }
        return words.map { isLined && $0 == "&" ? "&" : letter($0) }.joined()
    }

    /// Those the app knows by name and sets as such.
    private static let functions: Set<String> = [
        "sin", "cos", "tan", "sec", "csc", "cot", "arcsin", "arccos", "arctan", "sinh", "cosh", "tanh", "log", "ln", "lg", "exp",
        "lim", "max", "min", "sup", "inf", "det", "dim", "ker", "deg", "gcd", "arg", "hom",
    ]

    private static func letter(_ letter: Character) -> String {
        switch letter {
        case "\\": "\\backslash "
        case "{", "}", "&", "%", "$", "#", "_": "\\\(letter)"
        case "^": "\\wedge "
        case "~": "\\sim "
        case " ", "\u{A0}", "\u{2003}": "\\ "
        // It says how others line up and shows nothing.
        case "\u{2061}", "\u{2062}", "\u{2063}", "\u{2064}", "\u{200B}": ""
        default: String(letter)
        }
    }

    private static func fence(_ said: String) -> String {
        guard let letter = said.first else { return "." }
        return switch letter {
        case "(", ")", "[", "]", "|", "/", "<", ">": String(letter)
        case "{": "\\{"
        case "}": "\\}"
        case "‖": "\\| "
        case "⟨", "〈": "\\langle "
        case "⟩", "〉": "\\rangle "
        case "⌊": "\\lfloor "
        case "⌋": "\\rfloor "
        case "⌈": "\\lceil "
        case "⌉": "\\rceil "
        default: "."
        }
    }
}
