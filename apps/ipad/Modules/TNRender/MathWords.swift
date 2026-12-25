extension MathMarkup {
    /// The formula on one line of plain characters, as a person types it:
    /// `x²`, `(a + b)/2`, `√(x + 1)`, `∫₀¹`. For words that hold a formula and
    /// have no room to set one.
    package var words: String { Self.words(root).split(separator: " ").joined(separator: " ") }

    private static func words(_ node: Node) -> String {
        switch node {
        case .sign(let sign, let role):
            switch role {
            case .binary, .relation: " \(sign) "
            case .punctuation: "\(sign) "
            case .ordinary, .large, .open, .close: String(sign)
            }
        case .word(let word, let isFunction): isFunction ? "\(word) " : word
        case .row(let nodes): row(nodes)
        case .fraction(let over, let under): "\(grouped(over))/\u{2060}\(grouped(under))"
        case .root(let inside, let index):
            switch index.map({ words($0).trimmed }) {
            case nil, "2": "√\(grouped(inside))"
            case "3": "∛\(grouped(inside))"
            case "4": "∜\(grouped(inside))"
            case .some(let index): "\(script(index, raised) ?? "(\(index))")√\(grouped(inside))"
            }
        case .scripts(let base, let above, let below): scripts(base, above, below)
        case .fenced(let open, let inside, let close): "\(open.map(String.init) ?? "")\(words(inside).trimmed)\(close.map(String.init) ?? "")"
        case .accent(let accent, let inside): accented(words(inside).trimmed, accent)
        case .grid(let rows, _): rows.map { $0.map { words($0).trimmed }.filter { !$0.isEmpty }.joined(separator: " ") }.joined(separator: "; ")
        case .space(let ems): ems > 0 ? " " : ""
        }
    }

    /// A sign at the start of a row, or after another, is the number's own:
    /// `−x`, and `a = −1`.
    private static func row(_ nodes: [Node]) -> String {
        var line = "", isOpen = true
        for node in nodes {
            if case .sign(let sign, .binary) = node, isOpen { line += String(sign) } else { line += words(node) }
            switch node {
            case .sign(_, .binary), .sign(_, .relation), .sign(_, .open), .sign(_, .punctuation): isOpen = true
            case .space: break
            default: isOpen = false
            }
        }
        return line
    }

    private static func scripts(_ base: Node, _ above: Node?, _ below: Node?) -> String {
        // A function's name keeps its space after what is set on it, `log₂ x`,
        // and so does an integral or a sum after its limits.
        let isFunction = switch base {
        case .word(_, true), .sign(_, .large): true
        default: false
        }
        var line = words(base).trimmed
        if case .fraction = base { line = "(\(line))" }
        if let below { let below = words(below).trimmed; line += script(below, lowered) ?? "_\(bracketed(below))" }
        if let above { let above = words(above).trimmed; line += script(above, raised) ?? "^\(bracketed(above))" }
        return isFunction ? line + " " : line
    }

    /// In brackets, unless it is one thing that nothing beside it can pull
    /// apart.
    private static func grouped(_ node: Node) -> String {
        let line = words(node).trimmed
        if case .fenced(.some, _, .some) = node { return line }
        return bracketed(line)
    }

    private static func bracketed(_ line: String) -> String {
        let isOne = line.count == 1 || line.allSatisfy { $0.isNumber || $0 == "." } || line.allSatisfy(\.isLetter)
            || line.dropFirst().allSatisfy { small.contains($0) }
        return isOne ? line : "(\(line))"
    }

    private static func script(_ line: String, _ signs: [Character: Character]) -> String? {
        let small = line.filter { $0 != " " }.map { signs[$0] }
        return small.isEmpty || small.contains(nil) ? nil : String(small.compactMap(\.self))
    }

    private static func accented(_ line: String, _ accent: Accent) -> String {
        guard line.count == 1 else { return line }
        let mark = switch accent {
        case .hat: "\u{0302}"
        case .bar, .overline: "\u{0304}"
        case .vec: "\u{20D7}"
        case .dot: "\u{0307}"
        case .ddot: "\u{0308}"
        case .tilde: "\u{0303}"
        case .underline: "\u{0332}"
        }
        return line + mark
    }

    private static func pairs(_ plain: String, _ small: String) -> [Character: Character] {
        Dictionary(uniqueKeysWithValues: zip(plain, small))
    }

    private static let raised = pairs(
        "0123456789+-−=()abcdefghijklmnoprstuvwxyzTαβγδθ′∘", "⁰¹²³⁴⁵⁶⁷⁸⁹⁺⁻⁻⁼⁽⁾ᵃᵇᶜᵈᵉᶠᵍʰⁱʲᵏˡᵐⁿᵒᵖʳˢᵗᵘᵛʷˣʸᶻᵀᵅᵝᵞᵟᶿ′°"
    )
    private static let small = Set(raised.values).union(lowered.values)
    private static let lowered = pairs("0123456789+-−=()aehijklmnoprstuvxβγρφχ", "₀₁₂₃₄₅₆₇₈₉₊₋₋₌₍₎ₐₑₕᵢⱼₖₗₘₙₒₚᵣₛₜᵤᵥₓᵦᵧᵨᵩᵪ")
}

private extension String {
    var trimmed: String { String(drop { $0 == " " }.reversed().drop { $0 == " " }.reversed()) }
}
