import CoreGraphics
import Foundation
import Testing
@testable import TNFormat
@testable import TNModel
@testable import TNNotebook

@Suite("Markdown text")
struct MarkdownTextTests {
    private func traits(_ line: String) -> [(MarkdownText.Trait, String)] {
        MarkdownText.parse(line).spans.map { ($0.trait, (line as NSString).substring(with: $0.range)) }
    }

    @Test("What a line starts with says what it is", arguments: [
        ("# Title", TextParagraph.title, 2), ("## Heading", .heading, 3), ("### Smaller", .heading, 4), ("- one", .bullet, 2), ("* one", .bullet, 2),
        ("- [ ] do", .todo, 6), ("- [x] did", .done, 6), ("> said", .quote, 2), ("#tag", .body, 0), ("-5 degrees", .body, 0), ("", .body, 0),
    ])
    func prefixes(_ line: String, _ kind: TextParagraph, _ prefix: Int) {
        let read = MarkdownText.parse(line)
        #expect(read.kind == kind && read.prefix == prefix)
    }

    @Test("Marks nest, and one left open or standing alone is only a character")
    func spans() {
        #expect(traits("a **bold *and italic* word**").map(\.1) == ["and italic", "bold *and italic* word"])
        #expect(traits("`2**3**4`").map(\.0) == [.code])
        #expect(traits("==lit==").map(\.0) == [.highlight])
        #expect(traits("2 * 3 * 4").isEmpty)
        #expect(traits("**never closed").isEmpty)
        #expect(traits("a ** b **").isEmpty)
        #expect(MarkdownText.parse("a **b").marks.isEmpty, "an open mark stays on the page")
    }

    @Test("Return goes on with a list, unticked")
    func continuation() {
        #expect(MarkdownText.continuation(of: "- [x] done") == "- [ ] ")
        #expect(MarkdownText.continuation(of: "* one") == "* ")
        #expect(MarkdownText.continuation(of: "# Title") == "")
    }
}

@Suite("Text layers")
struct TextLayerTests {
    private let rect = PageRect(x: 10, y: 20, width: 200, height: 40)
    private func runs(_ string: String) -> [TextRun] { [TextRun(string: string, style: .body)] }

    @Test("A text box from before the new keys is written as it was, and each new key only when it says something")
    func coding() throws {
        func keys(_ text: TextLayer) throws -> Set<String> {
            let object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(text)) as? [String: Any]
            return Set(try #require(object).keys)
        }
        let plain = TextLayer(rect: rect, runs: runs("a"), alignment: .leading)
        let few = try keys(plain), all = Set(["rect", "runs", "alignment", "mode", "paragraphs", "spacing", "hugs"])
        #expect(few == ["rect", "runs", "alignment"])
        let full = TextLayer(rect: rect, runs: runs("a\nb"), alignment: .center, mode: .page, paragraphs: [.heading, .todo], spacing: 24, hugs: true)
        let written = try keys(full)
        #expect(written == all)
        for text in [plain, full] {
            let back = try JSONDecoder().decode(TextLayer.self, from: JSONEncoder().encode(text))
            #expect(back == text)
        }
        var spelled = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(plain)) as? [String: Any])
        spelled["mode"] = "free"
        let bytes = try JSONSerialization.data(withJSONObject: spelled)
        #expect(throws: (any Error).self) { try JSONDecoder().decode(TextLayer.self, from: bytes) }
    }

    @Test("Every paragraph has a kind or none does, Markdown has none, and the spacing is a paper's")
    func validity() {
        #expect(TextLayer(rect: rect, runs: runs("a\nb"), alignment: .leading, paragraphs: [.todo, .body]).isValid)
        #expect(!TextLayer(rect: rect, runs: runs("a\nb"), alignment: .leading, paragraphs: [.todo]).isValid)
        #expect(!TextLayer(rect: rect, runs: runs("a"), alignment: .leading, mode: .markdown, paragraphs: [.todo]).isValid)
        #expect(!TextLayer(rect: rect, runs: runs("a"), alignment: .leading, spacing: 2).isValid)
    }

    @Test("A font is kept by its name, and an unknown face is refused")
    func fonts() {
        for font in TextFont.builtIn + [.family("Avenir Next")] { #expect(TextFont(rawValue: font.rawValue) == font) }
        #expect(TextFont(rawValue: "family:") == nil && TextFont(rawValue: "comic") == nil)
        #expect(TextTypesetting.lineHeight(of: .body.with(font: .family("No Such Family"))) == TextTypesetting.lineHeight(of: .body))
    }

    @Test("A passage cut and joined again is the same words, each with its kind")
    func passages() {
        let whole = TextLayer(rect: rect, runs: runs("one\ntwo\nthree"), alignment: .leading, paragraphs: [.heading, .bullet, .body]).passage
        let between = whole.split(at: 4)
        #expect(between.before.string == "one" && between.before.paragraphs == [.heading])
        #expect(between.after.string == "two\nthree" && between.after.paragraphs == [.bullet, .body])
        let joined = between.before.followed(by: between.after)
        #expect(joined.string == whole.string && joined.paragraphs == whole.paragraphs)
        let inside = whole.split(at: 5)
        #expect(inside.before.string == "one\nt" && inside.after.string == "wo\nthree")
        #expect(inside.before.paragraphs == [.heading, .bullet] && inside.after.paragraphs == [.bullet, .body])
    }

    @Test("Ticking changes one item, in styled text and in Markdown")
    func ticks() {
        let list = TextLayer(rect: rect, runs: runs("a\nb"), alignment: .leading, paragraphs: [.todo, .done])
        #expect(list.ticking(0)?.paragraphs == [.done, .done] && list.ticking(1)?.paragraphs == [.todo, .todo])
        let source = TextLayer(rect: rect, runs: runs("- [ ] a\n- [x] b\nc"), alignment: .leading, mode: .markdown)
        #expect(source.ticking(0)?.string == "- [x] a\n- [x] b\nc")
        #expect(source.ticking(1)?.string == "- [ ] a\n- [ ] b\nc")
        #expect(source.ticking(2) == nil)
    }
}

@Suite("Typed text in a notebook")
@MainActor
struct NotebookTextTests {
    private func text(_ notebook: Notebook, _ page: PageID) -> TextLayer? {
        for layer in notebook.state(of: page)?.content?.layers ?? [] { if case .text(let text) = layer.payload { return text } }
        return nil
    }

    @Test("On ruled paper a tap types on the line it was on, lined up with a text beside it")
    func sitsOnTheRules() async throws {
        let (scratch, notebook, page) = try await readyPage("nb-text-rules")
        try await notebook.setPaper(.drawn(.lined), on: page)
        notebook.createTextBox(on: page, at: PagePoint(x: 200, y: 200), typing: .builtIn)
        let made = try #require(text(notebook, page))
        #expect(made.spacing == 24 && made.hugs && made.rect.x == 200)
        let baseline = made.rect.y + made.rect.height - TextTypesetting.descent(of: .body)
        #expect(abs(baseline - 216) <= 1, "72 and six rules of 24 is the line under 200, and the baseline is at \(baseline)")
        let id = try #require(notebook.state(of: page)?.content?.textEditing?.layer)
        notebook.endTextEditing(on: page, layer: id, made.with(runs: [TextRun(string: "one", style: .body)]))
        notebook.createTextBox(on: page, at: PagePoint(x: 208, y: 400), typing: .builtIn)
        let second = notebook.state(of: page)?.content?.layers.last?.rect
        #expect(second?.x == 200)
        _ = await notebook.close()
        _ = scratch
    }

    @Test("Page text is one column, opened again wherever the page is tapped; what it pushes down goes back with one undo")
    func pageTextMovesInk() async throws {
        let (scratch, notebook, page) = try await readyPage("nb-text-page")
        let typing = TextTyping(style: .body, alignment: .leading, mode: .page)
        notebook.inkChanged(on: page, Ink(strokes: [
            TestInk.line(from: CGPoint(x: 100, y: 300), to: CGPoint(x: 300, y: 380)), TestInk.line(from: CGPoint(x: 120, y: 360), to: CGPoint(x: 320, y: 420)),
            TestInk.line(from: CGPoint(x: 100, y: 70), to: CGPoint(x: 300, y: 80)),
        ]))
        func tops() -> [CGFloat] { notebook.state(of: page)?.content?.ink.strokes.map { $0.bounds.minY.rounded() } ?? [] }
        let before = tops()
        notebook.createTextBox(on: page, at: PagePoint(x: 200, y: 600), typing: typing)
        let id = try #require(notebook.state(of: page)?.content?.textEditing?.layer)
        let column = try #require(text(notebook, page))
        #expect(column.mode == .page && column.rect.x == PageGeometry.letter.textMargin)
        #expect(notebook.makeRoom(on: page, below: 200, by: 40) == PageGeometry.letter.textFoot)
        #expect(tops() == [before[0] + 40, before[1] + 40, before[2]], "the drawing goes together and what is above stays")
        let edge = notebook.makeRoom(on: page, below: 200, by: 5000)
        let drawing = notebook.state(of: page)?.content?.ink.strokes.prefix(2).map(\.bounds) ?? []
        #expect((drawing.map(\.maxY).max() ?? 0) <= 792.5, "nothing leaves the page: \(drawing)")
        #expect(abs(edge - Double(drawing.map(\.minY).min() ?? 0)) < 1, "and the text stops above it")
        notebook.endTextEditing(on: page, layer: id, column.with(runs: [TextRun(string: "words", style: .body)]))
        notebook.createTextBox(on: page, at: PagePoint(x: 300, y: 100), typing: typing)
        #expect(notebook.state(of: page)?.content?.textEditing?.layer == id, "the same column again")
        notebook.endTextEditing(on: page, layer: id, try #require(text(notebook, page)))
        #expect(notebook.undo() == page)
        #expect(tops() == before && text(notebook, page) == nil)
        _ = await notebook.close()
        _ = scratch
    }

    @Test("What runs over goes to the head of the next page's text, on a new page when there is none")
    func runsOver() async throws {
        let (scratch, notebook, page) = try await readyPage("nb-text-flow")
        let typing = TextTyping(style: .body, alignment: .leading, mode: .page)
        notebook.createTextBox(on: page, at: PagePoint(x: 200, y: 600), typing: typing)
        let id = try #require(notebook.state(of: page)?.content?.textEditing?.layer)
        notebook.endTextEditing(on: page, layer: id, try #require(text(notebook, page)).with(runs: [TextRun(string: "kept", style: .body)]))
        func passage(_ string: String) -> TextPassage {
            TextPassage(runs: [TextRun(string: string, style: .body)], paragraphs: Array(repeating: .body, count: TextLayer.paragraphCount(of: string)))
        }
        let next = try #require(notebook.flowText(passage("first"), from: page, caret: nil))
        #expect(notebook.pageIDs == [page, next])
        #expect(text(notebook, next)?.string == "first")
        #expect(notebook.flowText(passage("zero"), from: page, caret: 2) == next)
        #expect(text(notebook, next)?.string == "zero\nfirst")
        #expect(notebook.state(of: next)?.content?.textEditing != nil, "the caret went too")
        _ = await notebook.close()
        _ = scratch
    }

    @Test("A tick on the page is one step")
    func tick() async throws {
        let (scratch, notebook, page) = try await readyPage("nb-text-tick")
        let list = TextLayer(rect: PageRect(x: 10, y: 10, width: 200, height: 40), runs: [TextRun(string: "a", style: .body)], alignment: .leading, paragraphs: [.todo])
        let layer = Layer(id: LayerID(), transform: .identity, payload: .text(list))
        try notebook.insertLayer(layer, on: page)
        notebook.toggleTick(on: page, layer: layer.id, paragraph: 0)
        #expect(text(notebook, page)?.paragraphs == [.done])
        #expect(notebook.undo() == page)
        #expect(text(notebook, page)?.paragraphs == [.todo])
        _ = await notebook.close()
        _ = scratch
    }
}
