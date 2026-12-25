import CoreGraphics
import Testing
@testable import TNCanvas
@testable import TNModel
import UIKit

/// What typing does in an open text: lists and headings as they are typed,
/// Markdown's marks, the box that follows its words, and the page's own
/// column.
@Suite("Typing in an open text")
@MainActor
final class TextTypingTests: HostingSuite {
    private func open(_ text: TextLayer, geometry: PageGeometry = .letter) -> TextEditingView {
        let view = TextEditingView(text: text, typing: .body, theme: .macaron, appearance: .light, geometry: geometry)
        window.addSubview(view)
        view.becomeFirstResponder()
        view.selectedRange = NSRange(location: view.textStorage.length, length: 0)
        return view
    }

    private func empty(_ mode: TextMode = .free, spacing: Double? = nil) -> TextLayer {
        TextLayer(rect: PageRect(x: 60, y: 100, width: 24, height: 24), runs: [], alignment: .leading, mode: mode, spacing: spacing, hugs: mode != .page)
    }

    private func type(_ string: String, in view: TextEditingView) {
        for character in string { view.insertText(String(character)) }
    }

    private lazy var window: UIWindow = {
        // A window outside the app's scene never makes a view first responder.
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first!
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 834, height: 1194)
        window.makeKeyAndVisible()
        return window
    }()

    @Test("A heading, a list and bold words are typed with their marks, and only the words are kept")
    func shortcuts() {
        let view = open(empty())
        type("## Integral test\n- Positive\nFalls to **zero** too\n\nThe sum follows.", in: view)
        let text = view.committedLayer
        #expect(text.string == "Integral test\nPositive\nFalls to zero too\nThe sum follows.")
        #expect(text.paragraphs == [.heading, .bullet, .bullet, .body])
        #expect(text.runs[0].bold && text.runs[0].size > TextStyle.body.size)
        #expect(text.runs.first { $0.string == "zero" }?.bold == true)
        #expect(text.runs.last?.style == .body, "a list ended by an empty item goes back to plain words")
        #expect(text.isValid)
    }

    @Test("A checklist goes on unticked after a ticked item, and Delete at its start makes it plain")
    func checklist() {
        let view = open(empty())
        type("[] problem 2", in: view)
        view.toggleTick(of: NSRange(location: 0, length: view.textStorage.length))
        #expect(view.committedLayer.paragraphs == [.done])
        type("\nproblem 5", in: view)
        #expect(view.committedLayer.paragraphs == [.done, .todo])
        view.selectedRange = NSRange(location: 10, length: 0)
        view.deleteBackward()
        #expect(view.committedLayer.paragraphs == [.done, .body])
        #expect(view.committedLayer.string == "problem 2\nproblem 5", "the first Delete takes the circle, not the line")
        view.deleteBackward()
        #expect(view.committedLayer.string == "problem 2problem 5")
        #expect(view.committedLayer.paragraphs == [.done])
    }

    @Test("Markdown is kept as typed, and its marks show on the caret's line alone")
    func markdownMarks() {
        let view = open(empty(.markdown))
        type("## Ratio test\n- [ ] one", in: view)
        type("\n", in: view)
        #expect(view.committedLayer.string == "## Ratio test\n- [ ] one\n- [ ] ", "Return goes on with the list")
        type("\nplain", in: view)
        #expect(view.committedLayer.string == "## Ratio test\n- [ ] one\nplain", "and on an empty item ends it")
        #expect(view.committedLayer.paragraphs.isEmpty && view.committedLayer.mode == .markdown)
        #expect(view.committedLayer.runs.allSatisfy { $0.style == .body }, "a heading's size is only how it is shown")
        func width(_ range: NSRange) -> CGFloat {
            view.layoutManager.boundingRect(forGlyphRange: view.layoutManager.glyphRange(forCharacterRange: range, actualCharacterRange: nil), in: view.textContainer).width
        }
        #expect(width(NSRange(location: 0, length: 3)) == 0, "away from the caret")
        view.selectedRange = NSRange(location: 6, length: 0)
        #expect(width(NSRange(location: 0, length: 3)) > 10, "under it")
    }

    @Test("Words UIKit puts in without a style are the caret's, and a list's marks are drawn beside them")
    func straysTakeTheStyle() {
        let view = open(empty(.markdown))
        type("- [ ] one\n\nx", in: view)
        view.textStorage.setAttributes([.foregroundColor: UIColor.gray], range: NSRange(location: 0, length: 7))
        type("y", in: view)
        #expect(view.committedLayer.runs.allSatisfy { $0.style == .body })
        for location in [0, 6] {
            #expect(view.textStorage.attribute(TextTypesetting.styleKey, at: location, effectiveRange: nil) as? TextStyle == .body)
        }
        #expect(view.textStorage.attribute(.foregroundColor, at: 6, effectiveRange: nil) as? UIColor == TextTypesetting.foreground(.body, appearance: .light))
        #expect(view.textStorage.attribute(TextTypesetting.paragraphKey, at: 0, effectiveRange: nil) as? TextParagraph == .todo)
    }

    @Test("Markdown's buttons put its marks in and take them away; a font goes to the words themselves")
    func markdownBar() {
        let view = open(empty(.markdown))
        type("neighboring terms", in: view)
        view.selectedRange = NSRange(location: 0, length: 11)
        view.perform(.bold)
        #expect(view.committedLayer.string == "**neighboring** terms")
        view.perform(.paragraph(.heading))
        #expect(view.committedLayer.string == "# **neighboring** terms")
        view.perform(.paragraph(.heading))
        view.perform(.paragraph(.heading))
        #expect(view.committedLayer.string == "**neighboring** terms")
        view.selectedRange = NSRange(location: 16, length: 5)
        view.perform(.font(.serif))
        view.perform(.step(4))
        let last = view.committedLayer.runs.last
        #expect(last?.style.font == .serif && last?.size == 20 && last?.string == "terms")
        #expect(view.committedLayer.runs.first?.style == .body)
    }

    @Test("The bar has the marks each way of typing takes, and shows Highlight held on highlighted words")
    func barButtons() {
        let own: [(TextMode, Set<TextBar.Key>)] = [(.free, [.paragraph, .underline, .alignment]), (.page, [.paragraph, .underline, .alignment]), (.markdown, [.heading, .code, .quote])]
        let shared: Set<TextBar.Key> = [.font, .smaller, .larger, .bold, .italic, .highlight, .link, .bullet, .todo, .color]
        for (mode, keys) in own {
            let bar = TextBar(mode: mode, theme: .macaron, appearance: .light, onAction: { _ in }, onPick: { _ in })
            #expect(Set(TextBar.Key.allCases.filter { bar.button($0) != nil }) == shared.union(keys), "\(mode)")
            bar.show(.body.highlighted(TextStyle.marker), kind: .body, alignment: .leading)
            #expect(bar.button(.highlight)?.isSelected == (mode != .markdown))
            bar.show(.body, kind: .body, alignment: .leading)
            #expect(bar.button(.highlight)?.isSelected == false)
        }
    }

    @Test("The bar's Highlight goes behind the words selected and comes off them, and the next text begins without one")
    func highlights() {
        let view = open(empty())
        type("one two", in: view)
        view.selectedRange = NSRange(location: 4, length: 3)
        view.perform(.highlight)
        #expect(view.committedLayer.runs.map(\.highlight) == [nil, TextStyle.marker.hex])
        #expect(view.shownStyle.highlight == TextStyle.marker && view.plainStyle.highlight == nil)
        view.perform(.color(RGBA8(red: 200, green: 0, blue: 0, alpha: 255)))
        #expect(view.committedLayer.runs.last?.style.highlight == TextStyle.marker, "another color of the words is not another behind them")
        view.perform(.highlight)
        #expect(view.committedLayer.runs.allSatisfy { $0.highlight == nil })
    }

    @Test("Link is about the words selected, the whole link the caret is in, or the word it is in, and nothing between two")
    func linkRange() {
        let view = open(empty())
        type("read this page  now", in: view)
        view.selectedRange = NSRange(location: 5, length: 9)
        view.perform(.link("https://example.com"))
        #expect(view.linkRange == NSRange(location: 5, length: 9) && view.linkHeld == "https://example.com")
        for caret in [5, 9, 14] {
            view.selectedRange = NSRange(location: caret, length: 0)
            #expect(view.linkRange == NSRange(location: 5, length: 9), "at \(caret)")
        }
        view.selectedRange = NSRange(location: 2, length: 0)
        #expect(view.linkRange == NSRange(location: 0, length: 4) && view.linkHeld == nil)
        view.selectedRange = NSRange(location: 15, length: 0)
        #expect(view.linkRange == nil)
        view.perform(.link("https://example.org"))
        #expect(TextRun.merging(view.committedLayer.runs).map(\.link) == [nil, "https://example.com", nil], "with nothing selected it does nothing")
        #expect(open(empty()).linkRange == nil)
    }

    @Test("Words are given a link, another, and have it taken off, keeping their look, and undo takes each back")
    func links() throws {
        for mode in [TextMode.free, .page, .markdown] {
            let view = open(empty(mode))
            type("read this", in: view)
            view.selectedRange = NSRange(location: 5, length: 4)
            RunLoop.main.run(until: Date())
            view.perform(.link("https://example.com"))
            #expect(view.committedLayer.runs.map(\.link) == [nil, "https://example.com"], "\(mode)")
            #expect(view.committedLayer.runs.last?.style.color == TextStyle.body.color)
            #expect(view.committedLayer.isValid)
            RunLoop.main.run(until: Date())
            view.perform(.link("mailto:ada@example.com"))
            RunLoop.main.run(until: Date())
            view.perform(.link(nil))
            #expect(view.committedLayer.runs.allSatisfy { $0.link == nil })
            RunLoop.main.run(until: Date())
            let undo = try #require(view.undoManager)
            undo.undo()
            #expect(view.committedLayer.runs.last?.link == "mailto:ada@example.com")
            undo.undo()
            #expect(view.committedLayer.runs.last?.link == "https://example.com")
            undo.undo()
            #expect(view.committedLayer.runs.allSatisfy { $0.link == nil } && view.committedLayer.string == "read this")
        }
    }

    @Test("An address pasted over words makes them open it; over another address, or with nothing selected, it is pasted")
    func pastesLink() {
        let view = open(empty())
        type("read this", in: view)
        view.selectedRange = NSRange(location: 5, length: 4)
        #expect(!view.linkSelection(to: "just words") && !view.linkSelection(to: "example.com") && !view.linkSelection(to: "file:///x"))
        #expect(view.linkSelection(to: " https://example.com/a\n"))
        #expect(view.committedLayer.string == "read this" && view.committedLayer.runs.last?.link == "https://example.com/a")
        view.selectedRange = NSRange(location: 9, length: 0)
        #expect(!view.linkSelection(to: "https://example.com"))
        type(" example.org", in: view)
        view.selectedRange = NSRange(location: 10, length: 11)
        #expect(!view.linkSelection(to: "https://example.com"), "one address is put in place of another")
    }

    @Test("The bar with Link in it is no longer than the longest it was without")
    func barLength() throws {
        func width(_ button: UIButton) -> CGFloat { button.constraints.first { $0.firstAttribute == .width }?.constant ?? 0 }
        func length(_ mode: TextMode) -> CGFloat {
            let bar = TextBar(mode: mode, theme: .macaron, appearance: .light, onAction: { _ in }, onPick: { _ in })
            return TextBar.Key.allCases.compactMap(bar.button).reduce(0) { $0 + width($1) }
        }
        // As it was: two menus 112 wide, and the rest a fingertip each.
        let buttons = TextBar.Key.allCases.count { TextBar(mode: .free, theme: .macaron, appearance: .light, onAction: { _ in }, onPick: { _ in }).button($0) != nil }
        let was = 2 * 112 + CGFloat(buttons - 3) * 44
        #expect(length(.free) <= was && length(.page) <= was && length(.markdown) <= was, "\(length(.free)), \(length(.markdown)) for \(was)")
    }

    @Test("What is typed inside a link is it, and what is typed after one is not")
    func typingBesideALink() {
        let link = TextStyle.body.keeping(TextStyle(font: .system, size: 16, bold: false, italic: false, underline: false, color: TextStyle.marker, link: "https://example.com"))
        let view = open(TextLayer(rect: PageRect(x: 60, y: 100, width: 200, height: 24), runs: [TextRun(string: "page", style: link)], alignment: .leading, hugs: true))
        type("s!", in: view)
        #expect(TextRun.merging(view.committedLayer.runs).map(\.string) == ["page", "s!"])
        view.selectedRange = NSRange(location: 2, length: 0)
        type("n", in: view)
        let runs = TextRun.merging(view.committedLayer.runs)
        #expect(runs.map(\.string) == ["pange", "s!"] && runs.map(\.link) == ["https://example.com", nil])
    }

    @Test("The bar's styles go to the words selected, or to the caret's paragraph and what is typed next, and undo takes them back")
    func styles() throws {
        let view = open(empty())
        type("one two", in: view)
        view.selectedRange = NSRange(location: 4, length: 3)
        view.perform(.font(.family("Georgia")))
        view.perform(.color(RGBA8(red: 200, green: 0, blue: 0, alpha: 255)))
        #expect(view.committedLayer.runs.map(\.font) == ["system", "family:Georgia"])
        view.selectedRange = NSRange(location: 7, length: 0)
        view.perform(.step(2))
        type("!", in: view)
        #expect(view.committedLayer.runs.map(\.size).allSatisfy { $0 == 18 })
        #expect(view.committedLayer.runs.last?.string.hasSuffix("!") == true && view.committedLayer.runs.last?.font == "family:Georgia")
        // Undo groups by the run loop's turn, as a person's taps are.
        RunLoop.main.run(until: Date())
        view.perform(.paragraph(.title))
        RunLoop.main.run(until: Date())
        #expect(view.committedLayer.paragraphs == [.title])
        #expect(view.committedLayer.runs.allSatisfy { $0.bold })
        let undo = try #require(view.undoManager)
        #expect(undo.canUndo)
        undo.undo()
        #expect(view.committedLayer.runs.contains { !$0.bold })
    }

    @Test("A text no one has sized is as wide as its words up to the margin, then wraps; ruled lines are the paper's height")
    func hugs() {
        let view = open(empty(spacing: 24))
        #expect(view.frame.height == 24)
        type("short", in: view)
        let short = view.frame.width
        type(" and a little longer", in: view)
        #expect(view.frame.width > short && view.frame.height == 24)
        type(" until it has run all the way across the page and has to go on to a line below this one", in: view)
        #expect(view.frame.maxX <= 612 - 20 && view.frame.height >= 48 && view.frame.height.truncatingRemainder(dividingBy: 24) == 0)
        #expect(view.committedLayer.hugs)
        view.beginSizing()
        view.drag(.trailing, by: -100)
        #expect(!view.committedLayer.hugs, "a dragged side is a width someone chose")
    }

    @Test("Marks that are hidden take no room: Markdown is as wide as what is shown")
    func hugsWhatIsShown() {
        let view = open(empty(.markdown))
        type("a line with ==a highlight==\nx", in: view)
        let shown = TextTypesetting.size(of: view.committedLayer, width: 500)
        #expect(abs(view.frame.width - shown.width) <= 3, "\(view.frame.width) for \(shown.width)")
    }

    @Test("Typing at the foot of the page moves the text up instead of off it")
    func staysOnThePage() {
        let view = open(TextLayer(rect: PageRect(x: 60, y: 740, width: 24, height: 24), runs: [], alignment: .leading, spacing: 24, hugs: true))
        type("one\ntwo\nthree\nfour", in: view)
        #expect(view.frame.maxY <= 792 && view.frame.height == 96)
        #expect((740 - view.frame.minY).truncatingRemainder(dividingBy: 24) == 0, "by whole rules: \(view.frame)")
    }

    @Test("What is typed and what the page draws are set on the same lines at the width the text took")
    func hugsLikeTheRenderer() {
        let view = open(empty())
        type("- one bullet with several words\nand two", in: view)
        let text = view.committedLayer
        let size = TextTypesetting.size(of: text, width: CGFloat(text.rect.width))
        #expect(size.height == CGFloat(text.rect.height), "the renderer needs \(size) and the box is \(text.rect)")
    }

    @Test("The page's own text says how far it pushed what is below it, and only by whole changes of height")
    func makesRoom() {
        let column = TextLayer(rect: PageRect(x: 55, y: 60, width: 502, height: 60), runs: [TextRun(string: "first\n\nlast", style: .body)], alignment: .leading, mode: .page)
        let view = open(column)
        var rooms: [(y: CGFloat, distance: CGFloat)] = []
        view.onMakeRoom = { rooms.append(($0, $1)); return nil }
        let line = view.lineHeight
        type(" words", in: view)
        #expect(rooms.isEmpty)
        view.selectedRange = NSRange(location: 5, length: 0)
        type("\n", in: view)
        #expect(rooms.count == 1 && rooms.last?.distance == line && rooms.last?.y == 60 + line, "below the first line: \(rooms)")
        view.deleteBackward()
        #expect(rooms.count == 2 && rooms.last?.distance == -line, "\(rooms)")
        view.selectedRange = NSRange(location: 0, length: 0)
        type("\n", in: view)
        #expect(rooms.last?.y == 60, "Return before the first words moves everything beside them too")
    }

    @Test("Text that meets something with no room left to move goes on to the next page instead of over it")
    func stopsAboveWhatIsStuck() {
        let column = TextLayer(rect: PageRect(x: 55, y: 60, width: 502, height: 20), runs: [TextRun(string: "one", style: .body)], alignment: .leading, mode: .page)
        let view = open(column)
        var over: [TextPassage] = []
        view.onMakeRoom = { _, _ in 60 + 2 * view.lineHeight }
        view.onRunOver = { rest, _ in over.append(rest); return true }
        type("\ntwo", in: view)
        #expect(over.isEmpty)
        type("\n", in: view)
        #expect(over.count == 1)
        #expect(view.committedLayer.string == "one\ntwo")
    }

    @Test("What no longer fits the page's column goes over, with the caret when it is in it")
    func runsOver() {
        let foot = PageGeometry.letter.textFoot
        let column = TextLayer(rect: PageRect(x: 55, y: foot - 45, width: 502, height: 20), runs: [TextRun(string: "one\ntwo", style: .body)], alignment: .leading, mode: .page)
        let view = open(column)
        var over: [(rest: TextPassage, caret: Int?)] = [], left = 0
        view.onRunOver = { over.append(($0, $1)); return true }
        view.onLeave = { left += 1 }
        type("\nthree", in: view)
        #expect(over.first?.rest.string == "" && over.first?.caret == 0, "\(over)")
        #expect(left >= 1)
        #expect(view.committedLayer.string.hasPrefix("one\ntwo"))
    }

    @Test("A tap under the page's text and a drawing goes to its own line, and beside nothing to the end")
    func caretBelowADrawing() {
        let column = TextLayer(rect: PageRect(x: 55, y: 60, width: 502, height: 20), runs: [TextRun(string: "intro", style: .body)], alignment: .leading, mode: .page)
        let plain = open(column)
        plain.putCaret(at: CGPoint(x: 20, y: 300), clearOf: [])
        #expect(plain.textStorage.string == "intro" && plain.selectedRange.location == 5)
        let view = open(column)
        view.putCaret(at: CGPoint(x: 20, y: 300), clearOf: [CGRect(x: 80, y: 120, width: 200, height: 150)])
        #expect(view.selectedRange.location == view.textStorage.length)
        #expect(view.bounds.maxY > 300 && view.bounds.maxY <= 300 + 2 * view.lineHeight)
    }

    // MARK: On the canvas

    @Test("A finger's double tap types with the pen in hand, and a tap away gives the pen back")
    func doubleTapWithAPen() throws {
        let reporter = RecordingReporter()
        let (runtime, page, canvas) = try livePage(reporter, layers: [], tool: testEnvironment.tool)
        let typing = TextTyping(style: .body.with(font: .serif), alignment: .leading, mode: .markdown)
        runtime.apply(CanvasEnvironment(tool: testEnvironment.tool, theme: .macaron, appearance: .light, typing: typing))
        canvas.doubleTapped(at: CGPoint(x: 200, y: 200))
        #expect(reporter.textBoxRequests.last?.style == typing.style)
        #expect(reporter.textModes == [.markdown])
        let layer = LayerID()
        runtime.beginTextEditing(on: page, TextEditStart(layer: layer, text: empty(.markdown)))
        guard case .editing(_, let view) = canvas.phase else { Issue.record("phase is \(canvas.phase)"); return }
        type("x", in: view)
        canvas.tapped(at: CGPoint(x: 400, y: 600), withFinger: true)
        #expect(reporter.textEditsEnded.last?.text.string == "x")
        #expect(reporter.textBoxRequests.count == 1, "the tap away ends it and starts nothing")
        #expect(canvas.pencilIsEnabled)
        _ = runtime.retireAll()
    }

    @Test("A tap on a checklist's circle ticks it without opening the text")
    func tapTicks() throws {
        let reporter = RecordingReporter()
        let list = TextLayer(rect: PageRect(x: 100, y: 100, width: 200, height: 60), runs: [TextRun(string: "one\ntwo", style: .body)], alignment: .leading, paragraphs: [.todo, .todo])
        let layer = Layer(id: LayerID(), transform: .identity, payload: .text(list))
        let (runtime, _, canvas) = try livePage(reporter, layers: [layer], tool: .text(.body, .leading))
        let line = TextTypesetting.lineHeight(of: .body)
        canvas.tapped(at: CGPoint(x: 107, y: 100 + line * 1.5))
        #expect(reporter.ticks.map(\.paragraph) == [1] && reporter.ticks.map(\.layer) == [layer.id])
        #expect(reporter.textEditRequests.isEmpty)
        canvas.tapped(at: CGPoint(x: 150, y: 110))
        #expect(reporter.textEditRequests.map(\.layer) == [layer.id])
        _ = runtime.retireAll()
    }

    @Test("A press picks typed text up under the text tool, a tap off it puts it down, and the page's own column stays put")
    func pressPicksUpText() throws {
        let reporter = RecordingReporter()
        let words = TextLayer(rect: PageRect(x: 100, y: 100, width: 200, height: 40), runs: [TextRun(string: "words", style: .body)], alignment: .leading)
        let column = TextLayer(rect: PageRect(x: 55, y: 400, width: 500, height: 40), runs: [TextRun(string: "column", style: .body)], alignment: .leading, mode: .page)
        let layers = [words, column].map { Layer(id: LayerID(), transform: .identity, payload: .text($0)) }
        let (runtime, _, canvas) = try livePage(reporter, layers: layers, tool: .text(.body, .leading))
        canvas.pressImage(at: CGPoint(x: 200, y: 420))
        guard case .idle = canvas.phase else { Issue.record("phase is \(canvas.phase)"); return }
        canvas.pressImage(at: CGPoint(x: 110, y: 110))
        guard case .selected(let held, _) = canvas.phase else { Issue.record("phase is \(canvas.phase)"); return }
        #expect(held == layers[0].id)
        canvas.tapped(at: CGPoint(x: 400, y: 700))
        guard case .idle = canvas.phase else { Issue.record("phase is \(canvas.phase)"); return }
        #expect(reporter.textBoxRequests.isEmpty)
        canvas.tapped(at: CGPoint(x: 400, y: 700))
        #expect(reporter.textBoxRequests.count == 1)
        _ = runtime.retireAll()
    }
}
