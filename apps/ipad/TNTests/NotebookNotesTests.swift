import CoreGraphics
import Foundation
import Testing
@testable import TNFormat
@testable import TNModel
@testable import TNNotebook
@testable import TNRender

private func note(_ text: String = "add the limits", at y: Double = 20) -> NoteLayer {
    NoteLayer(rect: PageRect(x: 220, y: y, width: 120, height: 16), anchor: PageRect(x: 20, y: y, width: 180, height: 30), text: text)
}

private func noteLayer(_ text: String = "add the limits", at y: Double = 20) -> Layer {
    Layer(id: LayerID(), transform: .identity, payload: .note(note(text, at: y)))
}

@Suite("Notebook: the assistant's notes")
@MainActor
struct NotebookNotesTests {
    private func ready() async throws -> (Notebook, PageID, Scratch) {
        let scratch = try Scratch("nb-notes")
        let notebook = try await Notebook.create(at: scratch.notebookURL, schedule: fast)
        let page = notebook.pageIDs[0]
        notebook.windowChanged(to: [page])
        try await waitUntil { notebook.state(of: page)?.content != nil }
        return (notebook, page, scratch)
    }

    @Test("An answer's notes go in as one step: one undo takes them all, one redo brings them back, and the ink is not touched")
    func oneStepPerAnswer() async throws {
        let (notebook, page, _) = try await ready()
        let ink = TestInk.drawing(strokes: 2)
        notebook.inkChanged(on: page, ink)
        let notes = [noteLayer(), noteLayer("and here", at: 60)]
        try notebook.insertLayers(notes, on: page)
        #expect(notebook.state(of: page)?.content?.layers == notes)
        #expect(notebook.state(of: page)?.content?.ink == ink, "the person's ink is never written")
        #expect(notebook.undo() == page)
        #expect(notebook.state(of: page)?.content?.layers.isEmpty == true)
        #expect(notebook.state(of: page)?.content?.ink == ink)
        #expect(notebook.undo() == page, "the stroke before them is its own step")
        #expect(notebook.state(of: page)?.content?.ink.isEmpty == true)
        #expect(notebook.redo() == page)
        #expect(notebook.redo() == page)
        #expect(notebook.state(of: page)?.content?.layers == notes)
    }

    @Test("Notes are refused whole: an invalid one, or an open text box, inserts none")
    func refusedWhole() async throws {
        let (notebook, page, _) = try await ready()
        let empty = Layer(id: LayerID(), transform: .identity, payload: .note(NoteLayer(rect: note().rect, anchor: note().anchor, text: " ")))
        #expect(throws: FormatFault.self) { try notebook.insertLayers([noteLayer(), empty], on: page) }
        #expect(notebook.state(of: page)?.content?.layers.isEmpty == true)
        #expect(!notebook.canUndo)
        notebook.createTextBox(on: page, at: PagePoint(x: 10, y: 300), typing: .builtIn)
        #expect(throws: FormatFault.self) { try notebook.insertLayers([noteLayer()], on: page) }
    }

    @Test("Clear takes every note on the page and nothing else, as one step")
    func clear() async throws {
        let (notebook, page, _) = try await ready()
        let text = textLayer("mine")
        try notebook.insertLayer(text, on: page)
        try notebook.insertLayers([noteLayer(), noteLayer("two", at: 60)], on: page)
        #expect(notebook.clearNotes(on: page) == 2)
        #expect(notebook.state(of: page)?.content?.layers == [text])
        #expect(notebook.clearNotes(on: page) == 0, "nothing to clear is no step")
        #expect(notebook.undo() == page)
        #expect(notebook.notes(on: page)?.count == 2)
    }

    @Test("A kept note is a text box in the style given, where its label was, in its place in the stack, as one step")
    func keep() async throws {
        let (notebook, page, _) = try await ready()
        let below = textLayer("below")
        try notebook.insertLayer(below, on: page)
        let kept = noteLayer()
        try notebook.insertLayers([kept, noteLayer("other", at: 80)], on: page)
        let style = TextStyle.body.with(color: RGBA8(red: 0x1D, green: 0x6F, blue: 0xB8, alpha: 0xFF))
        #expect(notebook.keepNote(kept.id, on: page, style: style) == .accepted)
        let layers = try #require(notebook.state(of: page)?.content?.layers)
        #expect(layers.count == 3)
        #expect(layers[0] == below)
        guard case .text(let text) = layers[1].payload else {
            Issue.record("the note did not become a text box: \(layers[1].payload)")
            return
        }
        #expect(text.runs == [TextRun(string: "add the limits", style: style)])
        #expect(text.rect.x == kept.rect?.x && text.rect.y == kept.rect?.y)
        let size = TextTypesetting.size(of: text.runs, width: CGFloat(NoteLayer.maximumWidth))
        #expect(text.rect.width == Double(size.width) + Notebook.keptSlack && text.rect.height == Double(size.height))
        #expect(layers[2].isNote)
        #expect(notebook.keepNote(kept.id, on: page, style: style) != .accepted, "a note kept is no longer a note")
        #expect(notebook.undo() == page)
        #expect(notebook.notes(on: page)?.count == 2)
    }

    @Test("A note's label moves and its anchor stays on the ink it names")
    func aLabelMoves() async throws {
        let (notebook, page, _) = try await ready()
        let layer = noteLayer()
        try notebook.insertLayers([layer], on: page)
        #expect(notebook.moveRectLayer(on: page, layer: layer.id, to: PagePoint(x: 300, y: 200)) == .accepted)
        guard case .note(let moved)? = notebook.notes(on: page)?.first?.payload else {
            Issue.record("no note")
            return
        }
        #expect(moved.rect == note().rect.moved(to: PagePoint(x: 300, y: 200)))
        #expect(moved.anchor == note().anchor)
    }

    @Test("The ground a note is placed against is each stroke's bounds and each layer's, and the labels apart")
    func theGround() async throws {
        let (notebook, page, _) = try await ready()
        notebook.inkChanged(on: page, TestInk.drawing(strokes: 3))
        let text = textLayer("mine", rect: PageRect(x: 10, y: 400, width: 200, height: 60))
        try notebook.insertLayer(text, on: page)
        try notebook.insertLayers([noteLayer()], on: page)
        let ground = try #require(await notebook.noteGround(of: page))
        #expect(ground.content.count == 4)
        #expect(ground.content.contains(PageRect(x: 10, y: 400, width: 200, height: 60)))
        #expect(ground.labels == [note().rect])
    }

    @Test("Opacity is the tab's and in memory: setting it saves nothing and records nothing")
    func opacityIsNotAnEdit() async throws {
        let (notebook, page, _) = try await ready()
        try notebook.insertLayers([noteLayer()], on: page)
        await notebook.flush()
        notebook.setNoteOpacity(0.4)
        #expect(notebook.noteOpacity == 0.4)
        #expect(notebook.state(of: page)?.content?.isDirty == false)
        #expect(notebook.undo() == page, "the undo is the insert's, not the opacity's")
        #expect(notebook.notes(on: page)?.isEmpty == true)
    }
}

/// A renderer over no assets: drawn paper and notes need none.
private struct NoteAssets: AssetReading {
    func readAsset(_ ref: AssetRef) async throws(FormatFault) -> Data { throw .invalidWrite("no assets") }
}

@Suite("Renderer: the assistant's notes")
struct RendererNotesTests {
    private let letter = PageGeometry.letter

    /// The pixels where `rect` lies, at 1x, as the composite draws them.
    private func violet(in image: CGImage, at rect: PageRect) -> Int {
        var count = 0
        for y in Int(rect.y)..<Int(rect.y + rect.height) {
            for x in Int(rect.x)..<Int(rect.x + rect.width) {
                let p = pixel(image, x: x, y: y)
                if Int(p.b) - Int(p.g) > 40 { count += 1 }
            }
        }
        return count
    }

    @Test("The screen draws a note, dimmed draws it fainter, and hidden draws nothing")
    func theScreenDrawsNotes() async throws {
        let renderer = Renderer(assets: NoteAssets())
        let layers = [noteLayer()]
        func image(_ notes: Double) async throws -> CGImage {
            try #require(await renderer.composite(geometry: letter, paper: .drawn(.blank), layers: layers, scale: 1, appearance: .light, notes: notes)).image
        }
        let shown = violet(in: try await image(1), at: note().rect)
        #expect(shown > 20, "the label is drawn in violet")
        #expect(violet(in: try await image(1), at: PageRect(x: 20, y: 50, width: 180, height: 4)) > 20, "and the anchor is underlined")
        #expect(violet(in: try await image(0), at: note().rect) == 0)
        let dimmed = try await image(0.3)
        let full = try await image(1)
        let x = Int(note().anchor.x) + 90, y = Int(note().anchor.y + note().anchor.height + 1.5)
        #expect(pixel(dimmed, x: x, y: y).g > pixel(full, x: x, y: y).g, "dimmed is fainter")
    }

    @Test("A question's picture, an export, a thumbnail and a flatten leave the notes out")
    func notesStayOnTheScreen() async throws {
        let renderer = Renderer(assets: NoteAssets())
        let with = await renderer.snapshot(geometry: letter, paper: .drawn(.blank), layers: [noteLayer()], ink: Ink(), width: 612, height: 792)
        let without = await renderer.snapshot(geometry: letter, paper: .drawn(.blank), layers: [], ink: Ink(), width: 612, height: 792)
        #expect(with != nil && with == without)
        let flatWith = await renderer.flattened(geometry: letter, paper: .drawn(.blank), layers: [noteLayer()], ink: Ink(), as: "public.png" as CFString)
        let flatWithout = await renderer.flattened(geometry: letter, paper: .drawn(.blank), layers: [], ink: Ink(), as: "public.png" as CFString)
        #expect(flatWith != nil && flatWith == flatWithout)
        let pdf = await renderer.pdf(pageCount: 1) { _ in (letter, .drawn(.blank), [noteLayer()], Ink(), .none) }
        #expect(pdf != nil, "a page with a note exports")
    }
}
