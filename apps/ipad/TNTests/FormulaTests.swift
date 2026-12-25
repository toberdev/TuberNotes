import Foundation
import Testing
@testable import TNAssistant

@Suite("Formula")
struct FormulaTests {
    private func value(_ source: String, at x: Double = 0, letter: Character? = nil, _ setting: Double = 0) throws -> Double? {
        try Formula(source, letter: letter).value(at: x, letter: setting)
    }

    @Test("Precedence is mathematics'", arguments: [
        ("1+2*3", 7.0), ("(1+2)*3", 9), ("10-4-3", 3), ("12/2/3", 2), ("2^3^2", 512), ("-3^2", -9), ("(-3)^2", 9),
        ("2^-1", 0.5), ("-2^-2", -0.25), ("2*-3", -6), ("--3", 3), ("1 - -1", 2), ("+4", 4), ("4/2*3", 6), ("2^2*3", 12),
        (".5 + 1.25", 1.75),
    ] as [(String, Double)])
    func precedence(source: String, expected: Double) throws {
        #expect(try value(source) == expected)
    }

    @Test("A product needs no sign, and binds as one that has it", arguments: [
        ("2x", 6.0), ("2x^2", 18), ("(x+1)(x-1)", 8), ("x(x+1)", 12), ("1/2x", 1.5), ("1/(2x)", 1.0 / 6), ("2(3)4", 24),
        ("-2x", -6), ("2xx", 18), ("3sqrt(x+1)", 6), ("x2", 6),
    ] as [(String, Double)])
    func impliedProducts(source: String, expected: Double) throws {
        let got = try #require(try value(source, at: 3))
        #expect(abs(got - expected) < 1e-12)
    }

    @Test("Every function is the one it is named for", arguments: [
        ("sin(pi/2)", 1.0), ("cos(π)", -1), ("tan(pi/4)", 1), ("asin(1)", .pi / 2), ("acos(1)", 0), ("atan(1)", .pi / 4),
        ("sinh(0)", 0), ("cosh(0)", 1), ("tanh(0)", 0), ("exp(1)", M_E), ("ln(e^2)", 2), ("log(1000)", 3), ("sqrt(16)", 4),
        ("abs(-2.5)", 2.5), ("floor(-1.5)", -2), ("ceil(1.2)", 2), ("sin(0)^2 + cos(0)^2", 1), ("2 × 3 ÷ 4 − 1 · 1", 0.5),
        ("exp (0)", 1),
    ] as [(String, Double)])
    func functions(source: String, expected: Double) throws {
        let got = try #require(try value(source))
        #expect(abs(got - expected) < 1e-12)
    }

    @Test("The letter is what it is set to, and is found among the names round it")
    func letters() throws {
        #expect(try value("1/x^p", at: 2, letter: "p", 3) == 0.125)
        #expect(try value("px", at: 2, letter: "p", 3) == 6)
        #expect(try value("a sin(x)", at: 0, letter: "a", 3) == 0)
        #expect(try value("s*sqrt(x)", at: 4, letter: "s", 5) == 10)
        // `pi` is the number even where the letter is p.
        #expect(try value("pi", letter: "p", 3) == .pi)
        #expect(try Formula("a x", letter: "a").usesLetter)
        #expect(try !Formula("x", letter: "a").usesLetter)
    }

    @Test("Where there is no value there is none, and no later step makes one", arguments: [
        ("1/x", 0.0), ("ln(x)", 0), ("log(x)", -1), ("sqrt(x)", -1), ("asin(x)", 2), ("0^x", -1), ("x^0.5", -4),
        ("exp(-1/x^2)", 0), ("(1/x)^0", 0), ("1^(1/x)", 0), ("exp(ln(x))", 0), ("atan(1/x)", 0), ("0*(1/x)", 0), ("exp(x)", 1e4),
    ] as [(String, Double)])
    func undefined(source: String, x: Double) throws {
        #expect(try value(source, at: x) == nil)
    }

    @Test("A step too big to hold still ends in a number where the whole does")
    func overflowOnTheWay() throws {
        #expect(try value("1/(1+exp(-x))", at: -2000) == 0)
    }

    @Test("What does not read is refused, in words that say what is wrong", arguments: [
        ("", "empty"), ("  ", "empty"), ("2+", "stops"), ("(x", "no “)”"), ("x)", "no “(”"), ("*x", "“*”"), ("x^", "stops"),
        ("()", "should be"), ("sin x", "sin needs parentheses"), ("sin^2(x)", "(sin(x))^2"), ("y", "“y”"), ("|x|", "“|”"),
        ("x²", "“²”"), ("1.2.3", "not a number"), (".", "not a number"), ("x = 2", "“=”"), ("log_2(x)", "log needs parentheses"),
        ("1/x^p", "“p”"), ("max(x, 1)", "“m”"),
    ])
    func refusals(source: String, saying words: String) {
        #expect { try Formula(source) } throws: { ($0 as? Formula.Fault)?.reason.contains(words) == true }
    }

    @Test("A formula too long to be one is refused before it is read")
    func lengths() throws {
        #expect(throws: Formula.Fault.self) { try Formula(String(repeating: "(", count: Formula.longest + 1)) }
        #expect(throws: Formula.Fault.self) { try Formula(String(repeating: "(", count: Formula.longest)) }
        #expect(try value(String(repeating: "(", count: 90) + "x" + String(repeating: ")", count: 90), at: 2) == 2)
    }
}

@Suite("A curve's lines")
struct CurveSamplingTests {
    private func lines(_ source: String, x: ClosedRange<Double> = -5...5, y: ClosedRange<Double> = -5...5) throws -> [[CurvePoint]] {
        try Formula(source).lines(x: x, y: y, size: (300, 200))
    }

    @Test("A curve with no break is one line, from edge to edge")
    func whole() throws {
        let line = try #require(try lines("sin(x)").first)
        #expect(try lines("sin(x)").count == 1)
        #expect(line.first?.x == -5 && line.last?.x == 5)
    }

    @Test("A pole breaks it, with no line drawn across", arguments: [("1/x", 2), ("1/x^2", 2), ("tan(x)", 5), ("1/(x-1)", 2)])
    func poles(source: String, count: Int) throws {
        let lines = try lines(source)
        #expect(lines.count == count)
        for line in lines {
            for (a, b) in zip(line, line.dropFirst()) { #expect(abs(b.y - a.y) <= 10.0 / 200 && b.x >= a.x) }
        }
        // Each runs off the edge rather than stopping short of it.
        let reach = lines.flatMap { $0 }.map { abs($0.y) }.max() ?? 0
        #expect(reach >= 5)
    }

    @Test("A jump breaks it too")
    func jumps() throws {
        #expect(try lines("floor(x)", x: 0...3, y: -1...4).count == 3)
    }

    @Test("A curve that starts part way starts there, not a sample late")
    func edges() throws {
        let line = try #require(try lines("sqrt(x)", x: -1...4).first)
        #expect(abs(line[0].x) < 0.001 && line[0].y < 0.05)
    }

    @Test("One that is never in view has no lines")
    func outOfView() throws {
        #expect(try lines("x^2 + 10").isEmpty)
        #expect(try lines("sqrt(-1 - x^2)").isEmpty)
    }

    @Test("One that wiggles without end still finishes")
    func wiggles() throws {
        let points = try lines("sin(1/x)", x: -1...1, y: -2...2).reduce(0) { $0 + $1.count }
        #expect(points > 600 && points < 40_000)
    }
}
