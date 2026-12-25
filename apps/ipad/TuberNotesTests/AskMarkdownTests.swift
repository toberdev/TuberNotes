import Foundation
import TNAssistant
import Testing
@testable import TuberNotes

@Suite("Ask: an answer is read as Markdown")
struct AskMarkdownTests {
    private typealias Kind = AskMarkdown.Kind

    private func kinds(_ answer: String) -> [Kind] { AskMarkdown(answer).blocks.map(\.kind) }

    /// The words of an answer's blocks, each with how it looks.
    private func runs(_ answer: String, isArriving: Bool = false) -> [[String]] {
        AskMarkdown(answer, isArriving: isArriving).blocks.map { block in
            block.pieces.compactMap { piece in
                guard case .words(let words, let traits, let url, _) = piece else { return nil }
                var look = ""
                if traits.contains(.bold) { look += "b" }
                if traits.contains(.italic) { look += "i" }
                if traits.contains(.code) { look += "c" }
                if traits.contains(.struck) { look += "s" }
                if let url { look += "<\(url.absoluteString)>" }
                return look.isEmpty ? words : "\(look):\(words)"
            }
        }
    }

    static let sample = """
    ## The *Krebs* cycle

    It makes **two ATP** and `NADH`, and runs *twice* a glucose.
    More on [Khan Academy](https://www.khanacademy.org/science).

    1. Acetyl-CoA joins in
       - with **oxaloacetate**
       - making citrate
    2. Carbon dioxide leaves

    | Step | Makes |
    |:-----|------:|
    | One  | **NADH** |
    | Two  | FADH2 |

    > It needs oxygen.

    ```swift
    let atp = 2 * 3
    ```

    ---

    - [x] Read it
    - [ ] Draw it
    """

    @Test("The blocks models write")
    func blocks() {
        #expect(kinds(Self.sample) == [
            .heading(2), .paragraph, .item(.number("1.")), .item(.bullet), .item(.bullet), .item(.number("2.")),
            .table(columns: ["Step", "Makes"], rows: [["One", "NADH"], ["Two", "FADH2"]]), .quote, .code, .rule,
            .item(.box(isDone: true)), .item(.box(isDone: false)),
        ])
        #expect(AskMarkdown(Self.sample).blocks.map(\.depth) == [0, 0, 0, 1, 1, 0, 0, 0, 0, 0, 0, 0])
    }

    @Test("The marks in a line")
    func marks() {
        #expect(runs("a **b** *c* ***d*** `e*f*` ~~g~~ __h__ _i_") == [["a ", "b:b", " ", "i:c", " ", "bi:d", " ", "c:e*f*", " ", "s:g", " ", "b:h", " ", "i:i"]])
        #expect(runs("**a *b* c**") == [["b:a ", "bi:b", "b: c"]])
        #expect(runs("[words](https://a.org/b_(c))") == [["<https://a.org/b_(c)>:words"]])
    }

    @Test("What is no mark is what was written", arguments: [
        "2*3*4 = 24", "a * b * c", "snake_case_name", "it costs $5 and $10", "5 > 3 and #1", "a | b", "* ", "on [0, 1] too", "~ 5 ~ 6", "**", "3.14 is pi",
    ])
    func plainWords(_ words: String) {
        #expect(runs(words).flatMap(\.self).joined() == words.trimmingCharacters(in: .whitespaces))
    }

    @Test("A formula is set in plain characters")
    func formulas() {
        #expect(runs(#"so $x^2 + y_1 = \frac{a+b}{2}$."#) == [["so ", "x² + y₁ = (a + b)/\u{2060}2", "."]])
        #expect(runs(#"\(\sqrt{x+1}\) and \[\int_0^1 x\,dx\]"#).flatMap(\.self).first == "√(x + 1)")
        #expect(runs(#"\(\int_1^\infty \frac{1}{x^2}\,dx\)"#) == [["∫₁^∞ 1/\u{2060}x² dx"]])
        #expect(!runs(#"\[\int_0^1 x\,dx\]"#).flatMap(\.self).joined().contains("\\"))
    }

    @Test("A link goes to the web or nowhere, and a picture is its words")
    func links() {
        let read = AskMarkdown("[a](javascript:alert(1)) [b](file:///x) ![c](https://a.org/c.png)")
        #expect(read.plain == "a b c")
        #expect(!read.blocks[0].pieces.contains { if case .words(_, _, .some, _) = $0 { true } else { false } })
    }

    @Test("Citations are chips in words and lists, and none in code")
    func citations() {
        let source = AskLink(number: 3, title: "A", url: URL(string: "https://a.org")!)
        let read = AskMarkdown("- **so** [3]\n- `a[3]`", links: [3: source])
        #expect(read.blocks[0].pieces.contains { if case .link(source, _) = $0 { true } else { false } })
        #expect(read.blocks[1].pieces == [AskMarkdown.Piece.words("a[3]", .code, nil, at: 16)])
    }

    @Test("While it arrives, no mark is ever shown and then taken away")
    func arriving() {
        let whole = Self.sample + "\n\nand *more* with $x^2$ and **bold**"
        for count in 1...whole.count {
            let shown = AskMarkdown(String(whole.prefix(count)), isArriving: true).blocks
            for block in shown where block.kind != .code {
                for case .words(let words, let traits, _, _) in block.pieces where !traits.contains(.code) {
                    #expect(!words.contains { "*`|#$[]>".contains($0) }, "\(count): \(words.debugDescription)")
                }
            }
        }
    }

    @Test("Any text at all is read, whole or arriving")
    func anything() {
        var seed: UInt64 = 42
        func next(_ limit: Int) -> Int { seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407; return Int((seed >> 33) % UInt64(limit)) }
        let bits = ["*", "**", "_", "`", "```", "~~", "[", "](", ")", "!", "|", "-", "\n", "\n\n", "  ", "#", "# ", "> ", "1. ", "- ", "a", "word", "$", "$$", "\\", "\\(", "\\)", "[3]", "é", "👩‍👩‍👧", "\t", "|--|", "- [ ] "]
        for _ in 0..<3_000 {
            let text = (0..<next(24)).map { _ in bits[next(bits.count)] }.joined()
            for isArriving in [false, true] {
                let read = AskMarkdown(text, isArriving: isArriving)
                let starts = read.blocks.map(\.start)
                #expect(starts == starts.sorted(), "\(text)")
            }
            _ = AskMarkdown(text).plain
        }
    }

    @Test("Copied, it has no marks")
    func copied() {
        #expect(AskMarkdown("# Title\n\nA **b** c\n\n- one\n  - *two*\n3. three\n\n| a | b |\n|---|---|\n| 1 | 2 |").plain
            == "Title\n\nA b c\n\n• one\n  • two\n3. three\n\na\tb\n1\t2")
    }
}
