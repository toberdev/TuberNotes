import Foundation
import PencilKit
import Testing
@testable import TNModel
@testable import TNRender
@testable import TuberNotes

/// The two readers this iPad has for a formula over the same made-up ones:
/// the system's reader of strokes, and its model looking at a picture, as
/// the app asks it. Off unless the runner's environment asks for it
/// (`TEST_RUNNER_TN_BENCH=1`): the ink is made up (`HandwrittenSamples`), and a
/// simulator's model is its Mac's.
@Suite("Formula benchmark: strokes against a picture", .enabled(if: ProcessInfo.processInfo.environment["TN_BENCH"] != nil), .serialized)
struct FormulaBenchmarkTests {
    private static let formulas = [
        "x^2+3x-4=0", "y=mx+b", "a^2+b^2=c^2", "\\frac{1}{2}", "\\frac{a+b}{c}", "x=\\frac{-b\\pm\\sqrt{b^2-4ac}}{2a}", "\\sqrt{x+1}", "\\int_{0}^{1}x^2dx",
        "\\sum_{n=1}^{\\infty}\\frac{1}{n^2}", "\\lim_{x\\to0}\\frac{\\sin x}{x}=1", "e^{i\\pi}+1=0", "f(x)=2x+7", "\\frac{dy}{dx}=3x^2", "\\theta=\\frac{\\pi}{4}",
        "E=mc^2", "F=ma", "PV=nRT", "x_1+x_2=5", "\\left[\\begin{matrix}1&2\\\\3&4\\end{matrix}\\right]", "3\\times4=12", "a\\leq b", "\\sin^2\\theta+\\cos^2\\theta=1",
        "v=\\frac{\\Delta x}{\\Delta t}", "\\int x^2dx=\\frac{x^3}{3}+C", "\\sqrt[3]{8}=2", "2(x+3)=14", "\\log x+\\log y", "a_n=2n-1", "|x-3|<5", "\\frac{1}{1+x}",
    ]

    /// What a formula says, however it is spelled.
    private static func said(_ latex: String) -> String {
        func flat(_ node: MathMarkup.Node) -> String {
            switch node {
            case .sign(let sign, _): sign == "ϕ" ? "φ" : String(sign)
            case .word(let word, _): word.replacing(" ", with: "")
            case .row(let nodes): nodes.map(flat).joined()
            case .fraction(let above, let below): "F{\(flat(above))}{\(flat(below))}"
            case .root(let inside, let index): "R[\(index.map(flat) ?? "")]{\(flat(inside))}"
            case .scripts(let base, let above, let below): flat(base) + (below.map { "_{\(flat($0))}" } ?? "") + (above.map { "^{\(flat($0))}" } ?? "")
            case .fenced(let open, let inside, let close): (open.map(String.init) ?? "") + flat(inside) + (close.map(String.init) ?? "")
            case .accent(let accent, let base): "\(accent){\(flat(base))}"
            case .grid(let lines, _): lines.map { "[" + $0.map(flat).joined(separator: "|") + "]" }.joined()
            case .space: ""
            }
        }
        return (try? MathMarkup(latex)).map { flat($0.root) } ?? "unread: \(latex)"
    }

    @Test func model() async throws {
        let read = try #require(FormulaReader.current, "no model that can look at a picture")
        // The editor asks each time it draws with the card up.
        print("TN_BENCH asked a hundred times whether there is one: \(ContinuousClock().measure { for _ in 0..<100 { _ = FormulaReader.current } })")
        for hand in [HandwrittenSamples.Hand.neat, .everyday, .hurried] {
            var right = 0, slowest = Duration.zero, all = Duration.zero
            for formula in Self.formulas {
                let began = ContinuousClock.now
                let latex = await read(HandwrittenSamples.formula(formula, by: hand))
                let took = ContinuousClock.now - began
                (all, slowest) = (all + took, max(slowest, took))
                if latex.map(Self.said) == Self.said(formula) { right += 1 } else { print("TN_BENCH \(hand.name): \(formula) was read as \(latex ?? "nothing")") }
            }
            print("TN_BENCH model, \(hand.name): \(right) of \(Self.formulas.count), \(all / Self.formulas.count) each, slowest \(slowest)")
        }
        // What is no formula, for what the card then has to show.
        for words in [["the heart pumps blood"], ["buy milk", "ask about the lab"]] {
            print("TN_BENCH words: \(words) read as \(await read(HandwrittenSamples.page(words, by: .everyday)) ?? "nothing")")
        }
    }

    // Not in the SDK of an Xcode before 27.
    #if compiler(>=6.4)
    @Test func strokes() async throws {
        guard #available(iOS 27, *) else { return }
        for hand in [HandwrittenSamples.Hand.neat, .everyday, .hurried] {
            var right = 0
            for formula in Self.formulas {
                let ink = HandwrittenSamples.formula(formula, by: hand)
                let recognizer = PKStrokeRecognizer(preferredLanguages: [Locale.Language(identifier: "en")])
                await recognizer.updateDrawing(StrokeReader.drawing(of: ink, scale: StrokeReader.scale(for: ink)))
                let lines = (await recognizer.indexableContent ?? "").split(separator: "\n").map(String.init)
                if lines.contains(where: { Self.said($0) == Self.said(formula) }) { right += 1 }
            }
            print("TN_BENCH strokes, \(hand.name): \(right) of \(Self.formulas.count)")
        }
    }
    #endif
}
