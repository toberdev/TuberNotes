import Foundation

/// A curve's formula in `x`, and one letter the person can slide: read once,
/// evaluated at every point of the curve.
///
/// It is the arithmetic a graphing calculator takes: `+ - * / ^`, a minus
/// sign, parentheses, numbers, `pi`, `e`, the functions of `Function`, and a
/// product written without its sign, `2x` or `3sin(x)`. Precedence is
/// mathematics': `-x^2` is −(x²), `2^3^2` is 2^(3²), and an unwritten product
/// binds as a written one does, so `1/2x` is x/2.
///
/// The text is a model's, so nothing in it is trusted: what does not read is
/// refused, in words that say how to write it.
package struct Formula: Sendable, Equatable {
    /// Why a formula was not read, as the model is told.
    package struct Fault: Error, Sendable, Equatable {
        package let reason: String
    }

    enum Function: String, CaseIterable, Sendable {
        case sin, cos, tan, asin, acos, atan, sinh, cosh, tanh, exp, ln, log, sqrt, abs, floor, ceil

        func callAsFunction(_ a: Double) -> Double {
            switch self {
            case .sin: Foundation.sin(a)
            case .cos: Foundation.cos(a)
            case .tan: Foundation.tan(a)
            case .asin: Foundation.asin(a)
            case .acos: Foundation.acos(a)
            case .atan: Foundation.atan(a)
            case .sinh: Foundation.sinh(a)
            case .cosh: Foundation.cosh(a)
            case .tanh: Foundation.tanh(a)
            case .exp: Foundation.exp(a)
            // At 0 the library says minus infinity, which a later step could
            // turn back into a number; there is no logarithm there.
            case .ln: a > 0 ? Foundation.log(a) : .nan
            case .log: a > 0 ? Foundation.log10(a) : .nan
            case .sqrt: a >= 0 ? a.squareRoot() : .nan
            case .abs: Swift.abs(a)
            case .floor: a.rounded(.down)
            case .ceil: a.rounded(.up)
            }
        }
    }

    /// One step of the evaluation, over a stack.
    enum Step: Sendable, Equatable {
        case number(Double)
        case x, letter
        case add, subtract, multiply, divide, power, negate
        case call(Function)
    }

    private let steps: [Step]
    /// How deep the stack gets.
    private let depth: Int

    /// Whether the slider's letter is anywhere in it.
    package var usesLetter: Bool { steps.contains(.letter) }

    /// The longest formula read, in characters.
    package static let longest = 200

    /// `letter` is the one letter besides `x` it may use, or nil for none.
    package init(_ source: String, letter: Character? = nil) throws(Fault) {
        guard source.count <= Self.longest else {
            throw Fault(reason: "it is longer than \(Self.longest) characters")
        }
        var parser = Parser(tokens: try Self.tokens(of: source, letter: letter))
        try parser.sum()
        guard parser.isAtEnd else { throw Fault(reason: "it has \(parser.found) where nothing more can go") }
        steps = parser.steps
        var held = 0, deepest = 0
        for step in steps {
            switch step {
            case .number, .x, .letter: held += 1
            case .add, .subtract, .multiply, .divide, .power: held -= 1
            case .negate, .call: break
            }
            deepest = max(deepest, held)
        }
        depth = deepest
    }

    /// The formula's value, or nil where it has none: a division by zero, a
    /// root of a negative, or a number too big to be one. A curve breaks there.
    package func value(at x: Double, letter: Double = 0) -> Double? {
        let result = withUnsafeTemporaryAllocation(of: Double.self, capacity: depth) { stack in
            var top = -1
            for step in steps {
                switch step {
                case .number(let number): top += 1; stack[top] = number
                case .x: top += 1; stack[top] = x
                case .letter: top += 1; stack[top] = letter
                case .add: stack[top - 1] += stack[top]; top -= 1
                case .subtract: stack[top - 1] -= stack[top]; top -= 1
                case .multiply: stack[top - 1] *= stack[top]; top -= 1
                case .divide:
                    // Not infinity: a later step could make a number of it.
                    stack[top - 1] = stack[top] == 0 ? .nan : stack[top - 1] / stack[top]
                    top -= 1
                case .power: stack[top - 1] = Self.power(stack[top - 1], stack[top]); top -= 1
                case .negate: stack[top] = -stack[top]
                case .call(let function): stack[top] = function(stack[top])
                }
            }
            return stack[0]
        }
        return result.isFinite ? result : nil
    }

    /// The library's power says 1 for no number to the 0 and for 1 to no
    /// number, and infinity for 0 to a negative; none of those has a value.
    private static func power(_ base: Double, _ exponent: Double) -> Double {
        if base.isNaN || exponent.isNaN || (base == 0 && exponent < 0) { return .nan }
        return pow(base, exponent)
    }
}

// MARK: - Reading

extension Formula {
    fileprivate enum Token: Equatable {
        case number(Double)
        case x, letter
        case function(Function)
        case plus, minus, times, over, caret, open, close
    }

    /// The names a run of letters is cut into, the longest first, so `asin`
    /// is not `a` and `sin`.
    private static let functions = Function.allCases.sorted { $0.rawValue.count > $1.rawValue.count }

    fileprivate static func tokens(of source: String, letter: Character?) throws(Fault) -> [Token] {
        var tokens: [Token] = []
        var rest = Substring(source)
        while let next = rest.first {
            switch next {
            case " ": rest.removeFirst()
            case "+": tokens.append(.plus); rest.removeFirst()
            case "-", "−": tokens.append(.minus); rest.removeFirst()
            case "*", "×", "·": tokens.append(.times); rest.removeFirst()
            case "/", "÷": tokens.append(.over); rest.removeFirst()
            case "^": tokens.append(.caret); rest.removeFirst()
            case "(": tokens.append(.open); rest.removeFirst()
            case ")": tokens.append(.close); rest.removeFirst()
            case "0"..."9", ".":
                let digits = rest.prefix { $0 == "." || ("0"..."9").contains($0) }
                guard let number = Double(digits), number.isFinite else { throw Fault(reason: "“\(digits)” is not a number") }
                tokens.append(.number(number))
                rest = rest.dropFirst(digits.count)
            case "π": tokens.append(.number(.pi)); rest.removeFirst()
            default:
                if let function = functions.first(where: { rest.hasPrefix($0.rawValue) }) {
                    rest = rest.dropFirst(function.rawValue.count)
                    guard rest.drop(while: { $0 == " " }).first == "(" else {
                        throw Fault(reason: "\(function.rawValue) needs parentheses, as in \(function.rawValue)(x); its square is (\(function.rawValue)(x))^2")
                    }
                    tokens.append(.function(function))
                } else if rest.hasPrefix("pi") {
                    tokens.append(.number(.pi))
                    rest = rest.dropFirst(2)
                } else if next == "x" {
                    tokens.append(.x)
                    rest.removeFirst()
                } else if next == letter {
                    tokens.append(.letter)
                    rest.removeFirst()
                } else if next == "e" {
                    tokens.append(.number(M_E))
                    rest.removeFirst()
                } else {
                    let letters = letter.map { "x and \($0)" } ?? "x"
                    let names = Function.allCases.map(\.rawValue).joined(separator: ", ")
                    throw Fault(reason: "it has “\(next)”; use only \(letters), numbers, pi, e, + - * / ^, parentheses and \(names)")
                }
            }
        }
        return tokens
    }

    /// Recursive descent, writing the steps in the order they are done.
    fileprivate struct Parser {
        let tokens: [Token]
        var at = 0
        var steps: [Step] = []

        init(tokens: [Token]) { self.tokens = tokens }

        var next: Token? { at < tokens.count ? tokens[at] : nil }
        var isAtEnd: Bool { at == tokens.count }

        /// What is next, as a fault names it.
        var found: String {
            switch next {
            case nil: "nothing"
            case .close: "a “)” with no “(”"
            case .plus: "“+”"
            case .minus: "“-”"
            case .times: "“*”"
            case .over: "“/”"
            case .caret: "“^”"
            case .open: "“(”"
            case .number, .x, .letter, .function: "a value"
            }
        }

        mutating func sum() throws(Fault) {
            try product()
            while next == .plus || next == .minus {
                let step: Step = next == .plus ? .add : .subtract
                at += 1
                try product()
                steps.append(step)
            }
        }

        mutating func product() throws(Fault) {
            try signed()
            while true {
                switch next {
                case .times: at += 1; try signed(); steps.append(.multiply)
                case .over: at += 1; try signed(); steps.append(.divide)
                // A product with no sign: `2x`, `3sin(x)`, `(x+1)(x-1)`.
                case .number, .x, .letter, .function, .open: try power(); steps.append(.multiply)
                case .plus, .minus, .caret, .close, nil: return
                }
            }
        }

        /// A minus sign takes the whole power after it.
        mutating func signed() throws(Fault) {
            switch next {
            case .minus: at += 1; try signed(); steps.append(.negate)
            case .plus: at += 1; try signed()
            default: try power()
            }
        }

        mutating func power() throws(Fault) {
            try value()
            guard next == .caret else { return }
            at += 1
            // The exponent takes its own sign, and its own power first.
            try signed()
            steps.append(.power)
        }

        mutating func value() throws(Fault) {
            switch next {
            case .number(let number): at += 1; steps.append(.number(number))
            case .x: at += 1; steps.append(.x)
            case .letter: at += 1; steps.append(.letter)
            case .open: try group()
            case .function(let function): at += 1; try group(); steps.append(.call(function))
            case nil: throw Fault(reason: tokens.isEmpty ? "it is empty" : "it stops where a value should be")
            default: throw Fault(reason: "it has \(found) where a value should be")
            }
        }

        mutating func group() throws(Fault) {
            at += 1
            try sum()
            guard next == .close else { throw Fault(reason: "it has a “(” with no “)”") }
            at += 1
        }
    }
}
