import CoreGraphics
import Foundation
import Testing
@testable import TNEditor
@testable import TNFormat
@testable import TNModel
@testable import TNNotebook

/// The date Insert writes: its words by region, where they go, and that they
/// are one step.
@Suite("The date and time")
@MainActor
struct DateStampTests {
    /// 22 December 2026, 16:58, in Chicago.
    private let moment = Date(timeIntervalSince1970: 1_797_980_280)
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Chicago")!
        return calendar
    }

    private func words(_ stamp: DateStamp, _ locale: String) -> String {
        // The system sets a narrow no-break space before AM and PM.
        stamp.words(for: moment, locale: Locale(identifier: locale), calendar: calendar)
            .replacingOccurrences(of: "\u{202F}", with: " ").replacingOccurrences(of: "\u{A0}", with: " ")
    }

    @Test("Each way follows the region and the language, but for the one that is the same everywhere", arguments: [
        ("en_US", ["Tue, Dec 22 at 4:58 PM", "December 22, 2026", "2026-12-22", "4:58 PM"]),
        ("en_GB", ["Tue 22 Dec at 16:58", "22 December 2026", "2026-12-22", "16:58"]),
        ("de_DE", ["Di. 22. Dez., 16:58", "22. Dezember 2026", "2026-12-22", "16:58"]),
        ("ja_JP", ["12月22日(火) 16:58", "2026年12月22日", "2026-12-22", "16:58"]),
        ("en_US@hours=h23", ["Tue, Dec 22 at 16:58", "December 22, 2026", "2026-12-22", "16:58"]),
    ])
    func byRegion(locale: String, expected: [String]) {
        #expect(DateStamp.allCases.map { words($0, locale) } == expected)
    }

    @Test("The numeric date is the Gregorian one whatever calendar the iPad keeps, on the day it is where the iPad is")
    func numericIsGregorian() {
        var buddhist = Calendar(identifier: .buddhist)
        buddhist.timeZone = TimeZone(identifier: "Asia/Bangkok")!
        let thai = Locale(identifier: "th_TH")
        #expect(DateStamp.numeric.words(for: moment, locale: thai, calendar: buddhist) == "2026-12-23", "it is past midnight there")
        #expect(DateStamp.day.words(for: moment, locale: thai, calendar: buddhist).contains("2569"), "and the long one is the iPad's own year")
    }

    // MARK: On the page

    private func opened(_ name: String) async throws -> (Scratch, Notebook, RecordingSurface, EditorViewModel, PageID) {
        let scratch = try Scratch(name)
        let notebook = try await Notebook.create(at: scratch.notebookURL, schedule: fast)
        let surface = RecordingSurface()
        let binding = EditorBinding(notebook: notebook, surface: surface)
        let editor = EditorViewModel(binding: binding, palette: ToolPalette(store: MemoryPaletteStore()), theme: .macaron)
        let page = notebook.pageIDs[0]
        binding.windowChanged(to: [page])
        try await waitUntil { notebook.state(of: page)?.content != nil }
        return (scratch, notebook, surface, editor, page)
    }

    private func text(_ notebook: Notebook, _ page: PageID, _ layer: LayerID?) -> TextLayer? {
        guard case .text(let text) = notebook.state(of: page)?.content?.layers.first(where: { $0.id == layer })?.payload else { return nil }
        return text
    }

    @Test("Insert writes the date as typed words in the text tool's style, selects them, and one undo takes them off")
    func isTypedWords() async throws {
        let (scratch, notebook, surface, editor, page) = try await opened("date-insert")
        #expect(!editor.canUndo)
        editor.insertDate(.numeric, at: moment)

        let layers = try #require(notebook.state(of: page)?.content?.layers)
        #expect(layers.count == 1 && surface.inserted == layers.map(\.id), "the one it made is the one selected")
        let text = try #require(self.text(notebook, page, layers.first?.id))
        #expect(text.string == DateStamp.numeric.words(for: moment))
        #expect(text.runs.map(\.style) == [editor.palette.typing.style])
        #expect(text.hugs && text.mode == .free && text.paragraphs.isEmpty, "a text box like any other, as wide as its words")
        #expect(text.rect.x == 48 && text.rect.y == 48, "an empty page takes it at its head")

        editor.undo()
        #expect(notebook.state(of: page)?.content?.layers.isEmpty == true)
        #expect(!editor.canUndo && editor.canRedo)
        withExtendedLifetime(scratch) {}
        _ = await notebook.close()
    }

    @Test("It goes in the first clear place of what is on the screen, and in the middle of it when nothing is clear")
    func placedWhereItIsClear() async throws {
        let (scratch, notebook, surface, editor, page) = try await opened("date-place")
        // A line of writing across the head of the page.
        let title = TestInk.stroke((0..<20).map { CGPoint(x: 40 + Double($0) * 27, y: 60) })
        notebook.inkChanged(on: page, Ink(strokes: [title]))
        editor.insertDate(.numeric, at: moment)
        let first = try #require(text(notebook, page, surface.inserted.last))
        #expect(first.rect.x == 48 && first.rect.y > 60, "under the writing: \(first.rect)")
        #expect(!CGRect(x: first.rect.x, y: first.rect.y, width: first.rect.width, height: first.rect.height).intersects(title.bounds))

        // Zoomed in on the middle of the page.
        surface.shownPart = PageRect(x: 200, y: 300, width: 300, height: 200)
        editor.insertDate(.numeric, at: moment)
        let second = try #require(text(notebook, page, surface.inserted.last))
        #expect(second.rect.x == 216 && second.rect.y == 316, "at the head of what is on the screen: \(second.rect)")
        editor.insertDate(.numeric, at: moment)
        let third = try #require(text(notebook, page, surface.inserted.last))
        #expect(third.rect.x > second.rect.x + second.rect.width || third.rect.y >= second.rect.y + second.rect.height, "never on the last one")

        // Nothing clear in view.
        let wash = TestInk.stroke([CGPoint(x: 220, y: 320), CGPoint(x: 480, y: 480)], width: 40)
        notebook.inkChanged(on: page, Ink(strokes: [title, wash]))
        surface.shownPart = PageRect(x: 230, y: 330, width: 240, height: 140)
        editor.insertDate(.numeric, at: moment)
        let last = try #require(text(notebook, page, surface.inserted.last)).rect
        #expect(abs(last.x + last.width / 2 - 350) < 1 && abs(last.y + last.height / 2 - 400) < 1, "the middle: \(last)")
        withExtendedLifetime(scratch) {}
        _ = await notebook.close()
    }

    @Test("On ruled paper the words sit on a rule, as words typed there do")
    func sitsOnTheRule() async throws {
        let (scratch, notebook, surface, editor, page) = try await opened("date-ruled")
        let template = PageTemplate(.lined, spacing: 31, color: .white)
        try await notebook.setPaper(.drawn(template), on: page)
        let rules = try #require(template.rules)
        editor.insertDate(.dayAndTime, at: moment)
        let words = try #require(text(notebook, page, surface.inserted.last))
        #expect(words.spacing == rules.spacing)
        let style = editor.palette.typing.style
        let foot = words.rect.y + words.rect.height - TextTypesetting.descent(of: style).rounded(.down)
        #expect(abs((foot - rules.first).truncatingRemainder(dividingBy: rules.spacing)) < 0.01, "its line ends on a rule: \(words.rect)")
        withExtendedLifetime(scratch) {}
        _ = await notebook.close()
    }

    @Test("Words wider than the page wrap inside it")
    func wraps() async throws {
        let (scratch, notebook, surface, editor, page) = try await opened("date-wide")
        editor.selectText()
        editor.setTextStyle(editor.palette.typing.style.with(size: 120))
        editor.insertDate(.day, at: moment)
        let rect = try #require(text(notebook, page, surface.inserted.last)).rect
        #expect(rect.x >= 0 && rect.x + rect.width <= PageGeometry.letter.width && rect.height > 200, "\(rect)")
        withExtendedLifetime(scratch) {}
        _ = await notebook.close()
    }
}
