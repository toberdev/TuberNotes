import Foundation

/// A formula, read from its LaTeX: what a person's writing was taken for, or
/// what they typed over it.
///
/// It is the part of LaTeX that notes are written in: fractions, roots,
/// scripts, Greek and the usual signs, named functions, sums and integrals
/// with their limits, fences that grow, accents, matrices, cases and lines of
/// working. The text comes from a reader, a model or a hand, so nothing in it
/// is trusted: what does not read is refused, saying what it is.
package struct MathMarkup: Sendable, Equatable {
    package struct Fault: Error, Sendable, Equatable {
        package let reason: String
    }

    /// What a sign is to those beside it, which decides the space round it.
    package enum Role: Sendable, Equatable {
        case ordinary, large, binary, relation, open, close, punctuation
    }

    package indirect enum Node: Sendable, Equatable {
        /// One sign. A Latin or a small Greek letter leans.
        case sign(Character, Role)
        /// Upright words: a function's name, or `\text`.
        case word(String, isFunction: Bool)
        case row([Node])
        case fraction(Node, Node)
        case root(Node, index: Node?)
        case scripts(Node, above: Node?, below: Node?)
        /// Fences as tall as what is in them; nil for a side with none.
        case fenced(Character?, Node, Character?)
        case accent(Accent, Node)
        case grid([[Node]], Columns)
        /// In ems.
        case space(Double)
    }

    package enum Accent: String, Sendable, Equatable, CaseIterable {
        case hat, bar, vec, dot, ddot, tilde, overline, underline
    }

    /// How the columns of a grid line up.
    package enum Columns: Sendable, Equatable {
        case centered, leading
        /// Right and left by turns, as lines of working stand at their signs.
        case atSigns
    }

    package let root: Node

    /// The longest read, in characters.
    package static let longest = 2_000
    /// The deepest nesting read.
    static let deepest = 40

    package init(_ source: String) throws(Fault) {
        guard source.count <= Self.longest else { throw Fault(reason: "it is longer than \(Self.longest) characters") }
        var parser = Parser(tokens: try Self.tokens(of: source))
        let lines = try parser.lines(until: nil)
        guard lines.contains(where: { $0.contains { $0 != .row([]) } }) else { throw Fault(reason: "it is empty") }
        root = lines.count == 1 && lines[0].count == 1 ? lines[0][0] : .grid(lines, .atSigns)
    }
}

// MARK: - Reading

extension MathMarkup {
    enum Token: Equatable {
        case character(Character)
        case command(String)
        case open, close, above, below, cell, line
        /// Some, which only `\text` reads.
        case blank
    }

    static func tokens(of source: String) throws(Fault) -> [Token] {
        var tokens: [Token] = []
        var rest = Substring(source)
        while let next = rest.popFirst() {
            switch next {
            case "\\":
                guard let first = rest.first else { throw Fault(reason: "it ends in a backslash") }
                if first.isASCII, first.isLetter {
                    let name = rest.prefix { $0.isASCII && $0.isLetter }
                    rest = rest.dropFirst(name.count)
                    tokens.append(.command(String(name)))
                } else {
                    rest.removeFirst()
                    // Round a formula, `\[` and `\(` say what dollar signs do.
                    if !"()[]".contains(first) { tokens.append(first == "\\" ? .line : .command(String(first))) }
                }
            case "{": tokens.append(.open)
            case "}": tokens.append(.close)
            case "^": tokens.append(.above)
            case "_": tokens.append(.below)
            case "&": tokens.append(.cell)
            // Dollar signs round a formula say it is one, which is known.
            case "$": continue
            case "~": tokens.append(.command(" "))
            case let space where space.isWhitespace: if tokens.last != .blank { tokens.append(.blank) }
            default: tokens.append(.character(next))
            }
        }
        return tokens
    }

    struct Parser {
        let tokens: [Token]
        var at = 0
        var depth = 0

        init(tokens: [Token]) { self.tokens = tokens }

        private mutating func skipBlanks() { while at < tokens.count, tokens[at] == .blank { at += 1 } }

        private mutating func peek() -> Token? {
            skipBlanks()
            return at < tokens.count ? tokens[at] : nil
        }

        /// Rows of cells, to the end or to `\end{name}`.
        mutating func lines(until end: String?) throws(Fault) -> [[Node]] {
            var lines: [[Node]] = [[]]
            while true {
                lines[lines.count - 1].append(try row())
                switch peek() {
                case nil:
                    guard end == nil else { throw Fault(reason: "it has a \\begin with no \\end") }
                    if lines.count > 1, lines[lines.count - 1] == [.row([])] { lines.removeLast() }
                    return lines
                case .cell: at += 1
                case .line: at += 1; lines.append([])
                case .command("end"):
                    guard let end else { throw Fault(reason: "it has an \\end with no \\begin") }
                    at += 1
                    guard try name() == end else { throw Fault(reason: "it has an \\end for something else") }
                    if lines.count > 1, lines[lines.count - 1] == [.row([])] { lines.removeLast() }
                    return lines
                case .close: throw Fault(reason: "it has a “}” with no “{”")
                case .command("right"): throw Fault(reason: "it has a \\right with no \\left")
                default: throw Fault(reason: "it does not read")
                }
            }
        }

        /// Everything up to what ends a row.
        private mutating func row() throws(Fault) -> Node {
            depth += 1
            defer { depth -= 1 }
            guard depth <= MathMarkup.deepest else { throw Fault(reason: "it is nested too deep") }
            var nodes: [Node] = []
            while let next = peek() {
                switch next {
                case .close, .cell, .line, .command("right"), .command("end"):
                    return nodes.count == 1 ? nodes[0] : .row(nodes)
                default:
                    nodes.append(try scripted())
                }
            }
            return nodes.count == 1 ? nodes[0] : .row(nodes)
        }

        /// One thing with whatever is set above and below its right.
        private mutating func scripted() throws(Fault) -> Node {
            let base: Node = switch peek() {
            case .above, .below: .row([])
            default: try atom()
            }
            var above: Node?, below: Node?, primes = 0
            while let next = peek() {
                switch next {
                case .above:
                    at += 1
                    guard above == nil else { throw Fault(reason: "it has two “^” on one thing") }
                    above = try argument()
                case .below:
                    at += 1
                    guard below == nil else { throw Fault(reason: "it has two “_” on one thing") }
                    below = try argument()
                case .command("limits"), .command("nolimits"): at += 1
                case .character("'"), .character("’"), .character("′"): at += 1; primes += 1
                default:
                    return Self.scripts(base, above: Self.primed(primes, above), below: below)
                }
            }
            return Self.scripts(base, above: Self.primed(primes, above), below: below)
        }

        private static func scripts(_ base: Node, above: Node?, below: Node?) -> Node {
            above == nil && below == nil ? base : .scripts(base, above: above, below: below)
        }

        private static func primed(_ count: Int, _ above: Node?) -> Node? {
            guard count > 0 else { return above }
            let primes = [Node](repeating: .sign("′", .ordinary), count: count) + (above.map { [$0] } ?? [])
            return primes.count == 1 ? primes[0] : .row(primes)
        }

        /// What a command takes: a group, or the one thing after it.
        private mutating func argument() throws(Fault) -> Node {
            switch peek() {
            case .open:
                at += 1
                let inside = try row()
                guard peek() == .close else { throw Fault(reason: "it has a “{” with no “}”") }
                at += 1
                return inside
            case nil: throw Fault(reason: "it stops where something should be")
            case .close, .cell, .line, .above, .below: throw Fault(reason: "it is missing something a sign needs")
            default: return try atom()
            }
        }

        /// The plain characters of a group: a name, or words.
        private mutating func name() throws(Fault) -> String {
            guard peek() == .open else { throw Fault(reason: "it is missing a “{”") }
            at += 1
            var name = ""
            var open = 1
            while at < tokens.count {
                defer { at += 1 }
                switch tokens[at] {
                case .close:
                    open -= 1
                    if open == 0 { return name }
                case .open: open += 1
                case .blank: name += " "
                case .character(let character): name.append(character)
                case .command(let command): if command.count == 1 { name += command }
                case .above: name += "^"
                case .below: name += "_"
                case .cell: name += "&"
                case .line: name += " "
                }
            }
            throw Fault(reason: "it has a “{” with no “}”")
        }

        private mutating func fence() throws(Fault) -> Character? {
            defer { at += 1 }
            switch peek() {
            case .character("."): return nil
            case .character(let character) where MathMarkup.fences.contains(character): return character
            case .command(let name):
                if let fence = MathMarkup.fenceNames[name] { return fence }
                throw Fault(reason: "it has “\\\(name)” where a fence should be")
            default: throw Fault(reason: "it has a \\left or a \\right with no fence")
            }
        }

        private mutating func atom() throws(Fault) -> Node {
            guard let token = peek() else { throw Fault(reason: "it stops where something should be") }
            switch token {
            case .open: return try argument()
            case .character(let character):
                at += 1
                return MathMarkup.sign(character)
            case .command(let name):
                at += 1
                return try command(name)
            default: throw Fault(reason: "it is missing something a sign needs")
            }
        }

        private mutating func command(_ name: String) throws(Fault) -> Node {
            if let sign = MathMarkup.signs[name] { return .sign(sign.0, sign.1) }
            if MathMarkup.functions.contains(name) { return .word(name, isFunction: true) }
            if let space = MathMarkup.spaces[name] { return .space(space) }
            if let accent = MathMarkup.Accent(rawValue: name) ?? MathMarkup.accents[name] { return .accent(accent, try argument()) }
            switch name {
            case "frac", "dfrac", "tfrac", "cfrac": return .fraction(try argument(), try argument())
            case "binom", "dbinom", "tbinom": return .fenced("(", .grid([[try argument()], [try argument()]], .centered), ")")
            case "sqrt":
                guard peek() == .character("[") else { return .root(try argument(), index: nil) }
                at += 1
                var index: [Node] = []
                while let next = peek(), next != .character("]") { index.append(try scripted()) }
                guard peek() == .character("]") else { throw Fault(reason: "it has a “[” with no “]”") }
                at += 1
                return .root(try argument(), index: .row(index))
            case "left":
                let open = try fence()
                let inside = try row()
                guard peek() == .command("right") else { throw Fault(reason: "it has a \\left with no \\right") }
                at += 1
                return .fenced(open, inside, try fence())
            case "begin":
                let kind = try self.name()
                var columns = MathMarkup.Columns.centered
                switch kind {
                case "matrix", "pmatrix", "bmatrix", "vmatrix", "Vmatrix", "Bmatrix", "smallmatrix", "gathered", "gather", "gather*": break
                case "array": _ = try self.name(); columns = .centered
                case "cases": columns = .leading
                case "aligned", "align", "align*", "split", "eqnarray", "equation", "equation*": columns = .atSigns
                default: throw Fault(reason: "it has “\\begin{\(kind)}”, which isn’t one TuberNotes sets")
                }
                let grid = Node.grid(try lines(until: kind), columns)
                return switch kind {
                case "pmatrix": .fenced("(", grid, ")")
                case "bmatrix": .fenced("[", grid, "]")
                case "Bmatrix": .fenced("{", grid, "}")
                case "vmatrix": .fenced("|", grid, "|")
                case "Vmatrix": .fenced("‖", grid, "‖")
                case "cases": .fenced("{", grid, nil)
                default: grid
                }
            case "text", "mathrm", "textrm", "operatorname", "mbox", "textbf", "textit": return .word(try self.name(), isFunction: name == "operatorname")
            // How it is dressed, and not what it says.
            case "mathbf", "mathit", "boldsymbol", "mathcal", "mathsf", "mathtt", "bm": return try argument()
            case "displaystyle", "textstyle", "scriptstyle", "big", "Big", "bigg", "Bigg", "bigl", "bigr", "Bigl", "Bigr": return .row([])
            case "mathbb":
                let letters = try self.name()
                return .row(letters.map { .sign(MathMarkup.blackboard[$0] ?? $0, .ordinary) })
            case "not":
                guard case .sign(let sign, let role) = try atom() else { throw Fault(reason: "it has a \\not with no sign") }
                return .sign(MathMarkup.negated[sign] ?? sign, role)
            case "overset", "stackrel":
                let above = try argument()
                return .scripts(try argument(), above: above, below: nil)
            default: throw Fault(reason: "it has “\\\(name)”, which isn’t one TuberNotes sets")
            }
        }

    }

    static func sign(_ character: Character) -> Node {
        switch character {
        case "+", "−", "±", "∓", "×", "÷", "·", "∪", "∩", "∧", "∨", "⊕", "⊗", "∘": .sign(character, .binary)
        case "-": .sign("−", .binary)
        case "*": .sign("∗", .binary)
        case "=", "<", ">", "≤", "≥", "≠", "≈", "≡", "∼", "→", "←", "↔", "⇒", "⇐", "⇔", "∈", "∉", "⊂", "⊆", "⊃", "⊇", "∝", ":", "↦", "≅", "∣", "∥", "⊥": .sign(character, .relation)
        case "(", "[", "{": .sign(character, .open)
        case ")", "]", "}", "!": .sign(character, .close)
        case ",", ";": .sign(character, .punctuation)
        case "∑", "∏", "∫", "∮", "∬", "∭": .sign(character, .large)
        default: .sign(character, .ordinary)
        }
    }

    static let fences: Set<Character> = ["(", ")", "[", "]", "|", "/", "<", ">"]
    static let fenceNames: [String: Character] = [
        "{": "{", "}": "}", "lbrace": "{", "rbrace": "}", "|": "‖", "Vert": "‖", "vert": "|", "lvert": "|", "rvert": "|", "langle": "⟨", "rangle": "⟩",
        "lfloor": "⌊", "rfloor": "⌋", "lceil": "⌈", "rceil": "⌉", "lbrack": "[", "rbrack": "]",
    ]

    static let functions: Set<String> = [
        "sin", "cos", "tan", "sec", "csc", "cot", "arcsin", "arccos", "arctan", "sinh", "cosh", "tanh", "log", "ln", "lg", "exp",
        "lim", "max", "min", "sup", "inf", "det", "dim", "ker", "deg", "gcd", "arg", "limsup", "liminf", "Pr", "hom", "mod", "bmod",
    ]
    /// Those whose scripts go over and under them, not beside.
    package static let stacked: Set<String> = ["lim", "max", "min", "sup", "inf", "det", "gcd", "limsup", "liminf", "Pr"]

    static let spaces: [String: Double] = [
        ",": 3 / 18, ":": 4 / 18, ";": 5 / 18, "!": -3 / 18, " ": 5 / 18, "quad": 1, "qquad": 2, "thinspace": 3 / 18, "enspace": 0.5,
    ]
    static let accents: [String: Accent] = ["widehat": .hat, "widetilde": .tilde, "overrightarrow": .vec]
    static let blackboard: [Character: Character] = ["R": "ℝ", "N": "ℕ", "Z": "ℤ", "Q": "ℚ", "C": "ℂ", "P": "ℙ", "H": "ℍ"]
    static let negated: [Character: Character] = ["=": "≠", "∈": "∉", "⊂": "⊄", "≡": "≢", "<": "≮", ">": "≯", "∣": "∤", "∃": "∄"]

    static let signs: [String: (Character, Role)] = {
        var signs: [String: (Character, Role)] = [:]
        func add(_ role: Role, _ pairs: [(String, Character)]) { for (name, sign) in pairs { signs[name] = (sign, role) } }
        add(.ordinary, [
            ("alpha", "α"), ("beta", "β"), ("gamma", "γ"), ("delta", "δ"), ("epsilon", "ϵ"), ("varepsilon", "ε"), ("zeta", "ζ"), ("eta", "η"),
            ("theta", "θ"), ("vartheta", "ϑ"), ("iota", "ι"), ("kappa", "κ"), ("lambda", "λ"), ("mu", "μ"), ("nu", "ν"), ("xi", "ξ"), ("omicron", "ο"),
            ("pi", "π"), ("varpi", "ϖ"), ("rho", "ρ"), ("varrho", "ϱ"), ("sigma", "σ"), ("varsigma", "ς"), ("tau", "τ"), ("upsilon", "υ"),
            ("phi", "ϕ"), ("varphi", "φ"), ("chi", "χ"), ("psi", "ψ"), ("omega", "ω"),
            ("Gamma", "Γ"), ("Delta", "Δ"), ("Theta", "Θ"), ("Lambda", "Λ"), ("Xi", "Ξ"), ("Pi", "Π"), ("Sigma", "Σ"), ("Upsilon", "Υ"),
            ("Phi", "Φ"), ("Psi", "Ψ"), ("Omega", "Ω"),
            ("infty", "∞"), ("partial", "∂"), ("nabla", "∇"), ("forall", "∀"), ("exists", "∃"), ("nexists", "∄"), ("emptyset", "∅"), ("varnothing", "∅"),
            ("hbar", "ℏ"), ("ell", "ℓ"), ("Re", "ℜ"), ("Im", "ℑ"), ("aleph", "ℵ"), ("angle", "∠"), ("triangle", "△"), ("square", "□"), ("degree", "°"),
            ("prime", "′"), ("neg", "¬"), ("lnot", "¬"), ("ldots", "…"), ("dots", "…"), ("dotsc", "…"), ("cdots", "⋯"), ("dotsb", "⋯"), ("vdots", "⋮"), ("ddots", "⋱"),
            ("%", "%"), ("$", "$"), ("#", "#"), ("&", "&"), ("_", "_"), ("top", "⊤"), ("bot", "⊥"), ("checkmark", "✓"), ("imath", "ı"), ("jmath", "ȷ"), ("AA", "Å"),
            ("vert", "|"), ("Vert", "‖"), ("|", "‖"),
        ])
        add(.large, [("sum", "∑"), ("prod", "∏"), ("coprod", "∐"), ("int", "∫"), ("iint", "∬"), ("iiint", "∭"), ("oint", "∮"), ("bigcup", "⋃"), ("bigcap", "⋂"), ("bigoplus", "⨁"), ("bigotimes", "⨂"), ("bigvee", "⋁"), ("bigwedge", "⋀")])
        add(.binary, [
            ("pm", "±"), ("mp", "∓"), ("times", "×"), ("div", "÷"), ("cdot", "⋅"), ("ast", "∗"), ("star", "⋆"), ("circ", "∘"), ("bullet", "∙"), ("cup", "∪"), ("cap", "∩"),
            ("setminus", "∖"), ("backslash", "∖"), ("oplus", "⊕"), ("ominus", "⊖"), ("otimes", "⊗"), ("odot", "⊙"), ("wedge", "∧"), ("land", "∧"), ("vee", "∨"), ("lor", "∨"), ("dagger", "†"),
        ])
        add(.relation, [
            ("leq", "≤"), ("le", "≤"), ("leqslant", "⩽"), ("geq", "≥"), ("ge", "≥"), ("geqslant", "⩾"), ("neq", "≠"), ("ne", "≠"), ("approx", "≈"), ("equiv", "≡"), ("sim", "∼"), ("simeq", "≃"),
            ("cong", "≅"), ("propto", "∝"), ("ll", "≪"), ("gg", "≫"), ("lt", "<"), ("gt", ">"), ("to", "→"), ("rightarrow", "→"), ("longrightarrow", "⟶"), ("leftarrow", "←"), ("gets", "←"), ("leftrightarrow", "↔"),
            ("Rightarrow", "⇒"), ("implies", "⟹"), ("Longrightarrow", "⟹"), ("Leftarrow", "⇐"), ("Leftrightarrow", "⇔"), ("iff", "⟺"), ("mapsto", "↦"), ("uparrow", "↑"), ("downarrow", "↓"), ("rightleftharpoons", "⇌"), ("in", "∈"), ("notin", "∉"),
            ("ni", "∋"), ("subset", "⊂"), ("subseteq", "⊆"), ("supset", "⊃"), ("supseteq", "⊇"), ("mid", "∣"), ("nmid", "∤"), ("parallel", "∥"), ("perp", "⊥"), ("vdash", "⊢"), ("models", "⊨"),
            ("therefore", "∴"), ("because", "∵"), ("doteq", "≐"), ("colon", ":"),
        ])
        add(.open, [("{", "{"), ("lbrace", "{"), ("langle", "⟨"), ("lfloor", "⌊"), ("lceil", "⌈"), ("lvert", "|"), ("lbrack", "[")])
        add(.close, [("}", "}"), ("rbrace", "}"), ("rangle", "⟩"), ("rfloor", "⌋"), ("rceil", "⌉"), ("rvert", "|"), ("rbrack", "]")])
        return signs
    }()
}
