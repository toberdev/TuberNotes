import Foundation
import Testing
import UIKit
import UniformTypeIdentifiers
@testable import TNEditor
@testable import TNFormat
@testable import TNModel
@testable import TNNotebook

/// The edit menu's Copy and Paste as the editor answers the runtime's
/// reports, over a recording surface and a named pasteboard of the test's
/// own, so the round trip never touches the one the person copies with.
@Suite("Editor: copy and paste")
@MainActor
struct EditorClipboardTests {
    private func loaded(_ name: String) async throws -> (Scratch, Notebook, RecordingSurface, EditorViewModel, UIPasteboard) {
        let scratch = try Scratch(name)
        let notebook = try await Notebook.create(at: scratch.notebookURL, schedule: fast)
        let page = notebook.pageIDs[0]
        notebook.windowChanged(to: [page])
        try await waitUntil { notebook.state(of: page)?.content != nil }
        let surface = RecordingSurface()
        let binding = EditorBinding(notebook: notebook, surface: surface)
        surface.reporter = binding
        let board = UIPasteboard.withUniqueName()
        let editor = EditorViewModel(binding: binding, palette: ToolPalette(store: MemoryPaletteStore()), theme: .macaron, pasteboard: board)
        return (scratch, notebook, surface, editor, board)
    }

    @Test("Copied strokes go as the engine's bytes and a picture, and paste back as new strokes in one step")
    func strokesRoundTrip() async throws {
        let (scratch, notebook, surface, editor, board) = try await loaded("clip-strokes")
        defer { UIPasteboard.remove(withName: board.name) }
        let page = notebook.pageIDs[0]
        let ink = TestInk.drawing(strokes: 3)
        editor.binding.inkChanged(on: page, ink)
        let chosen = Set(ink.strokes.prefix(2).map(\.id))

        editor.binding.copyRequested(on: page, .strokes(chosen))
        let bytes = try #require(board.data(forPasteboardType: Clipboard.strokesType))
        guard case .success(let copied) = InkEngine.decode(bytes) else {
            Issue.record("the copied bytes do not decode")
            return
        }
        #expect(copied.strokes == Array(ink.strokes.prefix(2)), "the strokes as the notebook holds them, oldest first")
        let picture = try #require(board.data(forPasteboardType: UTType.png.identifier))
        let image = try #require(UIImage(data: picture))
        #expect(image.size.width > 0 && image.size.height > 0)
        #expect(board.hasImages, "another app finds a picture")
        #expect(notebook.state(of: page)?.content?.ink == ink, "a copy changes nothing")

        let told = surface.calls.count
        editor.binding.pasteRequested(on: page, at: PagePoint(x: 300, y: 400))
        let after = try #require(notebook.state(of: page)?.content?.ink)
        #expect(after.strokes.count == 5)
        let pasted = Array(after.strokes.suffix(2))
        #expect(Set(pasted.map(\.id)).isDisjoint(with: ink.strokes.map(\.id)), "a paste mints new identities")
        #expect(Array(surface.calls.dropFirst(told)).contains { if case .restoreInk(page, _) = $0 { true } else { false } })
        #expect(editor.lastContentError == nil)

        editor.undo()
        #expect(notebook.state(of: page)?.content?.ink == ink, "one undo takes the paste")
        withExtendedLifetime(scratch) {}
        _ = await notebook.close()
    }

    @Test("Mixed ink and an image copy and paste together with fresh identities and one undo")
    func mixedSelectionRoundTrip() async throws {
        let (scratch, notebook, _, editor, board) = try await loaded("clip-mixed")
        defer { UIPasteboard.remove(withName: board.name) }
        let page = notebook.pageIDs[0]
        let ink = TestInk.drawing(strokes: 1)
        editor.binding.inkChanged(on: page, ink)
        try await notebook.importImage(Fixture.imageData(width: 40, height: 30), on: page, centredOn: PagePoint(x: 300, y: 400))
        let original = try #require(notebook.state(of: page)?.content?.layers.first)
        editor.binding.copyRequested(on: page, .region(Set(ink.strokes.map(\.id)), [original.id]))
        try await waitUntil { board.contains(pasteboardTypes: [Clipboard.selectionType]) }

        editor.binding.pasteRequested(on: page, at: PagePoint(x: 350, y: 450))
        try await waitUntil { notebook.state(of: page)?.content?.layers.count == 2 }
        let pasted = try #require(notebook.state(of: page)?.content)
        #expect(pasted.layers.last?.id != original.id)
        #expect(pasted.layers.last?.payload.asset == original.payload.asset)
        #expect(pasted.ink.strokes.count == 2 && pasted.ink.strokes.first?.id != pasted.ink.strokes.last?.id)
        editor.undo()
        #expect(notebook.state(of: page)?.content?.layers == [original])
        #expect(notebook.state(of: page)?.content?.ink == ink)
        _ = await notebook.close()
        withExtendedLifetime(scratch) {}
    }

    @Test("A text box copies its words, and text pastes as a text box in the text tool's style")
    func textRoundTrip() async throws {
        let (scratch, notebook, _, editor, board) = try await loaded("clip-text")
        defer { UIPasteboard.remove(withName: board.name) }
        let page = notebook.pageIDs[0]
        let box = Layer(id: LayerID(), transform: .identity, payload: .text(TextLayer(
            rect: PageRect(x: 40, y: 40, width: 200, height: 40),
            runs: [TextRun(string: "two ", style: .body), TextRun(string: "runs", style: TextStyle.body.with(size: 24))],
            alignment: .leading
        )))
        try notebook.insertLayer(box, on: page)

        editor.binding.copyRequested(on: page, .layer(box.id))
        #expect(board.string == "two runs")
        #expect(!board.contains(pasteboardTypes: [Clipboard.strokesType]))

        editor.binding.pasteRequested(on: page, at: PagePoint(x: 300, y: 400))
        let layers = try #require(notebook.state(of: page)?.content?.layers)
        #expect(layers.count == 2)
        guard case .text(let text)? = layers.last?.payload else {
            Issue.record("the paste is no text box")
            return
        }
        #expect(text.runs == [TextRun(string: "two runs", style: editor.palette.text.style)])
        #expect(text.alignment == editor.palette.text.alignment)
        editor.undo()
        #expect(notebook.state(of: page)?.content?.layers == [box], "one undo takes the paste")
        withExtendedLifetime(scratch) {}
        _ = await notebook.close()
    }

    @Test("A note copies its words without the mark it is drawn with")
    func noteCopiesItsWords() async throws {
        let (scratch, notebook, _, editor, board) = try await loaded("clip-note")
        defer { UIPasteboard.remove(withName: board.name) }
        let page = notebook.pageIDs[0]
        let note = Layer(id: LayerID(), transform: .identity, payload: .note(NoteLayer(
            rect: PageRect(x: 40, y: 40, width: 200, height: 40),
            anchor: PageRect(x: 40, y: 100, width: 100, height: 20),
            text: "Check the sign"
        )))
        try notebook.insertLayers([note], on: page)
        editor.binding.copyRequested(on: page, .layer(note.id))
        #expect(board.string == "Check the sign")
        withExtendedLifetime(scratch) {}
        _ = await notebook.close()
    }

    @Test("An image pastes as an image layer centred on the point, in one step")
    func imagePastes() async throws {
        let (scratch, notebook, _, editor, board) = try await loaded("clip-image")
        defer { UIPasteboard.remove(withName: board.name) }
        let page = notebook.pageIDs[0]
        board.setItems([[UTType.png.identifier: try Fixture.imageData(width: 40, height: 30)]], options: [:])

        editor.binding.pasteRequested(on: page, at: PagePoint(x: 300, y: 400))
        try await waitUntil { notebook.state(of: page)?.content?.layers.isEmpty == false }
        let layer = try #require(notebook.state(of: page)?.content?.layers.first)
        guard case .image = layer.payload else {
            Issue.record("the paste is no image: \(layer.payload.kind)")
            return
        }
        let middle = layer.placement.apply(x: 0.5, y: 0.5)
        #expect(abs(middle.x - 300) < 0.01 && abs(middle.y - 400) < 0.01, "centred on the point: \(middle)")
        #expect(editor.lastContentError == nil)
        editor.undo()
        #expect(notebook.state(of: page)?.content?.layers.isEmpty == true)
        withExtendedLifetime(scratch) {}
        _ = await notebook.close()
    }

    @Test("Strokes come first: a pasteboard with strokes, a picture and text pastes the strokes")
    func strokesBeforeAnythingElse() async throws {
        let (scratch, notebook, _, editor, board) = try await loaded("clip-order")
        defer { UIPasteboard.remove(withName: board.name) }
        let page = notebook.pageIDs[0]
        board.setItems([[
            Clipboard.strokesType: InkEngine.encode(TestInk.drawing(strokes: 1)),
            UTType.png.identifier: try Fixture.imageData(width: 4, height: 4),
            UTType.utf8PlainText.identifier: "words",
        ]], options: [:])
        editor.binding.pasteRequested(on: page, at: PagePoint(x: 300, y: 400))
        #expect(notebook.state(of: page)?.content?.ink.strokes.count == 1)
        #expect(notebook.state(of: page)?.content?.layers.isEmpty == true)
        withExtendedLifetime(scratch) {}
        _ = await notebook.close()
    }

    @Test("The assistant's picture goes on the page as an image under the writing, in one step")
    func pictureIsInserted() async throws {
        let (scratch, notebook, _, editor, board) = try await loaded("ask-picture")
        defer { UIPasteboard.remove(withName: board.name) }
        let page = notebook.pageIDs[0]
        let ink = TestInk.drawing(strokes: 1)
        editor.binding.inkChanged(on: page, ink)

        #expect(await editor.insertPicture(try Fixture.imageData(width: 60, height: 20), size: PixelSize(width: 60, height: 20)))
        let layer = try #require(notebook.state(of: page)?.content?.layers.first)
        guard case .image = layer.payload else { return #expect(Bool(false), "the picture is no image") }
        let top = layer.placement.apply(x: 0, y: 0)
        #expect(top.y >= Double(ink.bounds.maxY), "clear of the ink above it")
        editor.undo()
        #expect(notebook.state(of: page)?.content?.layers.isEmpty == true && notebook.state(of: page)?.content?.ink == ink)

        #expect(await editor.insertPicture(Data([1, 2]), size: PixelSize(width: 1, height: 1)) == false)
        #expect(editor.lastContentError != nil, "and one that is no picture is refused")
        withExtendedLifetime(scratch) {}
        _ = await notebook.close()
    }

    @Test("A paste commits an open text box first, so one undo takes the paste and leaves the words")
    func pasteCommitsAnOpenBoxFirst() async throws {
        let (scratch, notebook, surface, editor, board) = try await loaded("clip-commits")
        defer { UIPasteboard.remove(withName: board.name) }
        let page = notebook.pageIDs[0]
        let box = try await openBox(on: page, typing: "answer", in: notebook, surface)
        board.string = "pasted"

        editor.binding.pasteRequested(on: page, at: PagePoint(x: 300, y: 400))
        #expect(!notebook.hasTextSession)
        #expect(typedText(in: box, on: page, of: notebook) == "answer")
        #expect(notebook.state(of: page)?.content?.layers.count == 2)
        #expect(editor.lastContentError == nil)
        editor.undo()
        #expect(notebook.state(of: page)?.content?.layers.map(\.id) == [box], "one undo takes the paste and leaves the words")
        withExtendedLifetime(scratch) {}
        _ = await notebook.close()
    }

    @Test("A paste while a stroke is in flight is ignored, as an undo is")
    func pasteWaitsForTheStroke() async throws {
        let (scratch, notebook, surface, editor, board) = try await loaded("clip-stroke")
        defer { UIPasteboard.remove(withName: board.name) }
        let page = notebook.pageIDs[0]
        board.string = "pasted"
        surface.isStrokeInFlight = true
        let told = surface.calls.count
        editor.binding.pasteRequested(on: page, at: PagePoint(x: 300, y: 400))
        #expect(notebook.state(of: page)?.content?.layers.isEmpty == true)
        #expect(surface.calls.count == told, "nothing is pushed, and nothing is committed")
        #expect(!notebook.canUndo)
        withExtendedLifetime(scratch) {}
        _ = await notebook.close()
    }

    @Test("Strokes the engine cannot read are refused in words, and nothing lands")
    func unreadableStrokesAreRefused() async throws {
        let (scratch, notebook, _, editor, board) = try await loaded("clip-unreadable")
        defer { UIPasteboard.remove(withName: board.name) }
        let page = notebook.pageIDs[0]
        board.setItems([[Clipboard.strokesType: Data([0xFF, 0x00, 0x13])]], options: [:])
        editor.binding.pasteRequested(on: page, at: PagePoint(x: 300, y: 400))
        #expect(editor.lastContentError == .invalidWrite("the copied strokes can't be read"))
        #expect(notebook.state(of: page)?.content?.ink.isEmpty == true)
        #expect(!notebook.canUndo)
        withExtendedLifetime(scratch) {}
        _ = await notebook.close()
    }
}
