import CoreGraphics
import Foundation
import Testing
@testable import TNFormat
@testable import TNModel
@testable import TNNotebook

/// What a paste puts on a page, at the notebook: where it lands, that each
/// is one step, and that pasted strokes are new strokes.
@Suite("Notebook: paste")
@MainActor
struct NotebookPasteTests {
    private func ready(_ name: String) async throws -> (Notebook, PageID, Scratch) {
        let scratch = try Scratch(name)
        let notebook = try await Notebook.create(at: scratch.notebookURL, schedule: fast)
        let page = notebook.pageIDs[0]
        notebook.windowChanged(to: [page])
        try await waitUntil { notebook.state(of: page)?.content != nil }
        _ = notebook.drainChanges()
        return (notebook, page, scratch)
    }

    @Test("A paste is centred on its point, moved inside the page where it fits, and centred on the page where it does not")
    func pasteOrigin() {
        let letter = PageGeometry.letter
        let centred = Notebook.pasteOrigin(width: 100, height: 50, centredOn: PagePoint(x: 300, y: 400), in: letter)
        #expect(centred == PagePoint(x: 250, y: 375))
        let corner = Notebook.pasteOrigin(width: 100, height: 50, centredOn: PagePoint(x: 10, y: 790), in: letter)
        #expect(corner == PagePoint(x: 0, y: letter.height - 50), "moved inside at the bottom left")
        let wide = Notebook.pasteOrigin(width: letter.width + 100, height: 50, centredOn: PagePoint(x: 10, y: 400), in: letter)
        #expect(wide == PagePoint(x: -50, y: 375), "too wide: centred on the page across, on the point down")
    }

    @Test("A clear place is under the writing, and above it only where there is no room under it")
    func clearPlace() throws {
        let letter = PageGeometry.letter
        func place(_ taken: [PageRect]) -> PagePoint? { Notebook.clearPlace(width: 300, height: 200, in: letter, avoiding: taken) }
        #expect(place([]) == nil, "nothing written: anywhere is clear")
        let writing = [PageRect(x: 72, y: 60, width: 200, height: 30), PageRect(x: 90, y: 100, width: 400, height: 20)]
        #expect(place(writing) == PagePoint(x: 72 + 150, y: 120 + 18 + 100), "from its left edge, a gap under it")

        let foot = PageRect(x: 40, y: 700, width: 100, height: 20)
        let between = try #require(place(writing + [foot]))
        let box = PageRect(x: between.x - 150, y: between.y - 100, width: 300, height: 200)
        for rect in writing + [foot] {
            #expect(!(rect.x < box.x + 300 && box.x < rect.x + rect.width && rect.y < box.y + 200 && box.y < rect.y + rect.height))
        }
        #expect(box.x >= 18 && box.y >= 18 && box.x + 300 <= letter.width - 18 && box.y + 200 <= letter.height - 18)

        // Room for 180 under it and none anywhere else: as low as it goes.
        let full = PageRect(x: 0, y: 0, width: letter.width, height: letter.height - 180)
        #expect(try #require(place([full])).y > letter.height - 100 - 18 - 12, "it covers the least it can")
        #expect(Notebook.clearPlace(width: letter.width, height: 10, in: letter, avoiding: writing) == nil, "wider than the page")
    }

    @Test("Pasted strokes are new strokes centred on the point, one undo takes exactly them, and the canvas is told by a restore")
    func pastedStrokesAreOneStep() async throws {
        let (notebook, page, scratch) = try await ready("nb-paste-strokes")
        let held = TestInk.drawing(strokes: 1)
        notebook.inkChanged(on: page, held)
        let copied = TestInk.drawing(strokes: 2, seed: 100)
        let before = notebook.contentVersion(of: page)

        try notebook.pasteStrokes(copied, on: page, centredOn: PagePoint(x: 300, y: 400))

        let ink = try #require(notebook.state(of: page)?.content?.ink)
        #expect(ink.strokes.count == 3)
        #expect(ink.strokes.first == held.strokes.first, "the page's own ink is as it was, under the paste")
        let pasted = Array(ink.strokes.dropFirst())
        #expect(Set(pasted.map(\.id)).isDisjoint(with: copied.strokes.map(\.id)), "every pasted stroke has a new identity")
        #expect(zip(pasted, copied.strokes).allSatisfy { $0.samples == $1.samples && $0.pen == $1.pen })
        #expect(pasted.allSatisfy { $0.created > held.strokes[0].created }, "put on the page after its own ink")
        let bounds = Ink(strokes: pasted).bounds
        #expect(abs(bounds.midX - 300) < 0.01 && abs(bounds.midY - 400) < 0.01, "centred on the point: \(bounds)")
        #expect(notebook.contentVersion(of: page) == before + 1)
        #expect(notebook.isDirty)
        let changes = notebook.drainChanges()
        #expect(changes.contains { if case .inkRestored(page, let restored, _, _) = $0 { restored == ink } else { false } })

        #expect(notebook.undo() == page)
        #expect(notebook.state(of: page)?.content?.ink == held, "one undo takes the paste and nothing else")
        #expect(notebook.redo() == page)
        #expect(notebook.state(of: page)?.content?.ink == ink)
        withExtendedLifetime(scratch) {}
        _ = await notebook.close()
    }

    @Test("Strokes pasted at a page's corner land inside it")
    func pastedStrokesStayOnThePage() async throws {
        let (notebook, page, scratch) = try await ready("nb-paste-corner")
        try notebook.pasteStrokes(TestInk.drawing(strokes: 3), on: page, centredOn: PagePoint(x: 0, y: 0))
        let bounds = try #require(notebook.state(of: page)?.content?.ink.bounds)
        #expect(abs(bounds.minX) < 0.01 && abs(bounds.minY) < 0.01, "against the corner: \(bounds)")
        withExtendedLifetime(scratch) {}
        _ = await notebook.close()
    }

    @Test("A paste under an open text box is refused and changes nothing")
    func pasteUnderAnOpenBoxIsRefused() async throws {
        let (notebook, page, scratch) = try await ready("nb-paste-session")
        notebook.createTextBox(on: page, at: PagePoint(x: 40, y: 40), typing: .builtIn)
        let before = try #require(notebook.state(of: page)?.content?.revision)
        #expect(throws: FormatFault.self) {
            try notebook.pasteStrokes(TestInk.drawing(strokes: 1), on: page, centredOn: PagePoint(x: 100, y: 100))
        }
        #expect(throws: FormatFault.self) {
            try notebook.pasteText("words", style: .body, alignment: .leading, on: page, centredOn: PagePoint(x: 100, y: 100))
        }
        #expect(notebook.state(of: page)?.content?.revision == before)
        #expect(!notebook.canUndo)
        withExtendedLifetime(scratch) {}
        _ = await notebook.close()
    }

    @Test("Pasted text is a text box in the style asked for, a new box wide and centred on the point, as one step")
    func pastedTextIsATextBox() async throws {
        let (notebook, page, scratch) = try await ready("nb-paste-text")
        let style = TextStyle.body.with(size: 24)
        try notebook.pasteText("  Pasted words\n", style: style, alignment: .center, on: page, centredOn: PagePoint(x: 300, y: 400))

        let layers = try #require(notebook.state(of: page)?.content?.layers)
        #expect(layers.count == 1)
        guard case .text(let text)? = layers.first?.payload else {
            Issue.record("not a text box: \(String(describing: layers.first?.payload))")
            return
        }
        #expect(text.runs == [TextRun(string: "Pasted words", style: style)], "the ends trimmed, in the style")
        #expect(text.alignment == .center)
        #expect(text.rect.width == TextLayer.newBox.width)
        #expect(text.rect.height >= TextTypesetting.lineHeight(of: style))
        #expect(abs(text.rect.x + text.rect.width / 2 - 300) < 0.01 && abs(text.rect.y + text.rect.height / 2 - 400) < 0.01)
        #expect(notebook.undo() == page)
        #expect(notebook.state(of: page)?.content?.layers.isEmpty == true)

        #expect(throws: FormatFault.self) {
            try notebook.pasteText(" \n ", style: style, alignment: .leading, on: page, centredOn: PagePoint(x: 300, y: 400))
        }
        #expect(notebook.state(of: page)?.content?.layers.isEmpty == true, "nothing to paste is nothing pasted")
        withExtendedLifetime(scratch) {}
        _ = await notebook.close()
    }

    @Test("A pasted image is centred on the point and moved inside the page")
    func pastedImageIsCentredOnThePoint() async throws {
        let (notebook, page, scratch) = try await ready("nb-paste-image")
        try await notebook.importImage(try Fixture.imageData(width: 40, height: 30), on: page, centredOn: PagePoint(x: 600, y: 20))
        let layer = try #require(notebook.state(of: page)?.content?.layers.first)
        let placement = layer.placement
        let corner = placement.apply(x: 1, y: 0)
        #expect(abs(corner.x - PageGeometry.letter.width) < 0.01, "against the right edge: \(corner)")
        #expect(abs(placement.apply(x: 0, y: 0).y) < 0.01, "against the top: \(placement)")
        #expect(notebook.undo() == page)
        #expect(notebook.state(of: page)?.content?.layers.isEmpty == true)
        withExtendedLifetime(scratch) {}
        _ = await notebook.close()
    }

    @Test("Several images come in side by side in rows, whole and in order, and one undo takes them all", arguments: [2, 3, 5, 9, 20])
    func severalImages(count: Int) async throws {
        let (notebook, page, scratch) = try await ready("nb-images-\(count)")
        let shapes = [(40, 30), (30, 40), (90, 10)]
        let images = try (0..<count).map { try Fixture.imageData(width: shapes[$0 % 3].0, height: shapes[$0 % 3].1) }
        try await notebook.importImages(images, on: page)
        let layers = try #require(notebook.state(of: page)?.content?.layers)
        let sizes = layers.map { layer -> [Int] in
            guard case .image(let image) = layer.payload else { return [] }
            return [Int(image.naturalSize.width), Int(image.naturalSize.height)]
        }
        #expect(sizes == (0..<count).map { [shapes[$0 % 3].0, shapes[$0 % 3].1] })
        let boxes = layers.map { PageRect(enclosing: $0.placement) }.map { CGRect(x: $0.x, y: $0.y, width: $0.width, height: $0.height) }
        let sheet = PageGeometry.letter.rect
        for (index, box) in boxes.enumerated() {
            #expect(sheet.contains(box) && box.width > 20, "\(index): \(box)")
            for other in boxes[(index + 1)...] { #expect(!box.insetBy(dx: 0.01, dy: 0.01).intersects(other), "\(box) lies on \(other)") }
        }
        let whole = boxes.reduce(CGRect.null) { $0.union($1) }
        #expect(abs(whole.midX - sheet.midX) < 0.01 && abs(whole.midY - sheet.midY) < 0.01)
        #expect(notebook.undo() == page && notebook.state(of: page)?.content?.layers.isEmpty == true && !notebook.canUndo)
        #expect(notebook.redo() == page && notebook.state(of: page)?.content?.layers == layers)
        withExtendedLifetime(scratch) {}
        _ = await notebook.close()
    }

    @Test("Images dropped at a spot are round it, and one that can't be read keeps the others out and says so")
    func imagesDropped() async throws {
        let (notebook, page, scratch) = try await ready("nb-images-drop")
        let image = try Fixture.imageData(width: 40, height: 30)
        try await notebook.importImages([image], on: page, centredOn: PagePoint(x: 300, y: 400))
        let box = PageRect(enclosing: try #require(notebook.state(of: page)?.content?.layers.first).placement)
        #expect(abs(box.x + box.width / 2 - 300) < 0.01 && abs(box.y + box.height / 2 - 400) < 0.01)
        await #expect(throws: FormatFault.self) { try await notebook.importImages([image, Data("no".utf8)], on: page) }
        #expect(notebook.state(of: page)?.content?.layers.count == 1)
        withExtendedLifetime(scratch) {}
        _ = await notebook.close()
    }
}
