import CoreGraphics
import Foundation
import Testing
@testable import TNEditor
@testable import TNFormat
@testable import TNModel
@testable import TNNotebook

/// Two fingers' tap past the canvas: it is the notebook's one undo, and what
/// it says it took back.
@Suite("Two fingers undo")
@MainActor
struct UndoTapTests {
    private let fingers = CGRect(x: 300, y: 400, width: 60, height: 8)

    private func opened(_ name: String) async throws -> (Scratch, Notebook, RecordingSurface, EditorBinding, EditorViewModel, PageID) {
        let scratch = try Scratch(name)
        let notebook = try await Notebook.create(at: scratch.notebookURL, schedule: fast)
        let surface = RecordingSurface()
        let binding = EditorBinding(notebook: notebook, surface: surface)
        let editor = EditorViewModel(binding: binding, palette: ToolPalette(store: MemoryPaletteStore()), theme: .macaron)
        let page = notebook.pageIDs[0]
        binding.windowChanged(to: [page])
        try await waitUntil { notebook.state(of: page)?.content != nil }
        return (scratch, notebook, surface, binding, editor, page)
    }

    @Test("A tap takes one step off the notebook's own stack, and the bar's redo puts it back")
    func isTheOneUndo() async throws {
        let (scratch, notebook, _, binding, editor, page) = try await opened("undo-tap")
        let one = TestInk.drawing(strokes: 1), two = Ink(strokes: one.strokes + TestInk.drawing(strokes: 1, seed: 200).strokes)
        binding.inkChanged(on: page, one)
        binding.inkChanged(on: page, two)

        binding.undoTapped(by: fingers)
        #expect(notebook.state(of: page)?.content?.ink == one)
        #expect(editor.tapNote?.says == .undid(.strokes(1)) && editor.tapNote?.place == fingers)
        let first = editor.tapNote?.serial
        editor.redo()
        #expect(notebook.state(of: page)?.content?.ink == two)
        editor.undo()
        #expect(notebook.state(of: page)?.content?.ink == one, "the button and the tap are one stack")
        #expect(editor.tapNote?.serial == first, "and only the tap says so")
        withExtendedLifetime(scratch) {}
        _ = await notebook.close()
    }

    @Test("With nothing to undo it says so once, and again only after there has been something")
    func saysNothingOnce() async throws {
        let (scratch, notebook, _, binding, editor, page) = try await opened("undo-tap-none")
        binding.undoTapped(by: fingers)
        let said = try #require(editor.tapNote)
        #expect(said.says == .nothingToUndo)
        binding.undoTapped(by: fingers)
        #expect(editor.tapNote == said, "told once")
        binding.inkChanged(on: page, TestInk.drawing(strokes: 1))
        binding.undoTapped(by: fingers)
        #expect(editor.tapNote?.says == .undid(.strokes(1)))
        binding.undoTapped(by: fingers)
        #expect(editor.tapNote?.says == .nothingToUndo && editor.tapNote?.serial == said.serial + 2)
        #expect(editor.canRedo, "a tap that found nothing took nothing")
        withExtendedLifetime(scratch) {}
        _ = await notebook.close()
    }

    @Test("Under a stroke, and in a text box, it does nothing and says nothing")
    func neverUnderAStrokeOrAText() async throws {
        let (scratch, notebook, surface, binding, editor, page) = try await opened("undo-tap-busy")
        let ink = TestInk.drawing(strokes: 1)
        binding.inkChanged(on: page, ink)
        surface.isStrokeInFlight = true
        binding.undoTapped(by: fingers)
        #expect(notebook.state(of: page)?.content?.ink == ink && editor.tapNote == nil)
        surface.isStrokeInFlight = false

        binding.textBoxRequested(on: page, at: PagePoint(x: 100, y: 300), typing: .builtIn)
        #expect(notebook.hasTextSession)
        binding.undoTapped(by: fingers)
        #expect(notebook.state(of: page)?.content?.ink == ink && editor.tapNote == nil)
        #expect(!surface.calls.contains(.undoTyping), "typing's own undo is not the tap's either")
        withExtendedLifetime(scratch) {}
    }

    @Test("What an undo takes back is read off the page before and after")
    func words() throws {
        let page = PageID()
        let a = TestInk.stroke([CGPoint(x: 10, y: 10), CGPoint(x: 60, y: 10)]), b = TestInk.stroke([CGPoint(x: 10, y: 40), CGPoint(x: 60, y: 40)])
        let c = TestInk.stroke([CGPoint(x: 10, y: 70), CGPoint(x: 60, y: 70)])
        func box(_ words: String, x: Double = 100, id: LayerID = LayerID(), locked: Bool = false) -> Layer {
            Layer(id: id, transform: .identity, payload: .text(TextLayer(
                rect: PageRect(x: x, y: 100, width: 80, height: 20), runs: [TextRun(string: words, style: .body)], alignment: .leading
            )), locked: locked)
        }
        func edit(_ before: ([InkStroke], [Layer]), _ after: ([InkStroke], [Layer])) -> UndoneEdit {
            UndoneEdit(HistoryEntry(
                page: page, before: PageRevision(ink: Ink(strokes: before.0), layers: before.1),
                after: PageRevision(ink: Ink(strokes: after.0), layers: after.1)
            ))
        }
        let words = box("one"), id = words.id
        #expect(edit(([a], []), ([a, b], [])) == .strokes(1))
        #expect(edit(([], []), ([a, b], [])) == .strokes(2))
        #expect(edit(([a, b], []), ([a], [])) == .erasing)
        #expect(edit(([a], []), ([b, c], [])) == .erasing, "the parts an eraser leaves are new strokes")
        #expect(edit(([a], []), ([b], [])) == .change, "a color, an order, or a shape: as many as there were")
        let fill = TestInk.fill([[CGPoint(x: 0, y: 0), CGPoint(x: 64, y: 0), CGPoint(x: 0, y: 64)]])
        #expect(edit(([a], []), ([fill, a], [])) == .fill)
        #expect(edit(([fill, a], []), ([a], [])) == .erasing)
        #expect(edit(([fill, a], []), ([fill.recolored(RGBA8(red: 9, green: 9, blue: 9, alpha: 255)), a], [])) == .change)
        #expect(edit(([a], []), ([a], [words])) == .added(.text))
        #expect(edit(([a], []), ([a], [Fixture.tapeLayer()])) == .added(.tape))
        #expect(edit(([a], []), ([a, b], [words])) == .items(2))
        #expect(edit(([], [words]), ([], [])) == .deleting)
        #expect(edit(([], [words]), ([], [box("two", id: id)])) == .typing)
        #expect(edit(([], [words]), ([], [box("one", x: 140, id: id)])) == .move)
        #expect(edit(([], [words]), ([], [box("one", id: id, locked: true)])) == .change)
        let moved = try #require(a.transformed(by: CGAffineTransform(translationX: 30, y: 0)))
        let grown = try #require(a.transformed(by: CGAffineTransform(scaleX: 2, y: 2)))
        #expect(edit(([a, b], []), ([moved, b], [])) == .move)
        #expect(edit(([a, b], []), ([grown, b], [])) == .change)
        // Tasks: what comes and goes with the words is not said for itself.
        let made = try #require(Ink(strokes: [a, b]).makingTasks([[a.id]], on: .letter, [])), done = made.ink.ticking(made.made[0], true)
        #expect(edit(([a, b], []), (made.ink.strokes, [])) == .task && edit((made.ink.strokes, []), (done.strokes, [])) == .task)
        #expect(edit((done.strokes, []), (made.ink.strokes, [])) == .task && edit((made.ink.strokes, []), ([a, b], [])) == .task)
        #expect(edit((done.strokes, []), ([b], [])) == .erasing && edit(([b], []), (done.strokes, [])) == .strokes(1))
        #expect(edit((made.ink.strokes, []), (made.ink.giving(TaskDay("2026-12-24"), to: [made.made[0]]).strokes, [])) == .change)
        #expect(UndoneEdit(HistoryEntry(page: page, step: .trashed)) == .trashedPage)
        #expect(UndoneEdit(HistoryEntry(page: page, step: .restored)) == .restoredPage)
        #expect(UndoneEdit(HistoryEntry(page: page, step: .moved([page], from: [page], to: [page]))) == .movedPage)
    }
}
