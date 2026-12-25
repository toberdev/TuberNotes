import CoreGraphics
import Foundation
import Testing
import UIKit
@testable import TNEditor
@testable import TNFormat
@testable import TNLibrary
@testable import TNModel
@testable import TNNotebook
@testable import TNRender

/// What a person saves to use again: that it is kept, whole and in order, and
/// that putting one on a page is one step that leaves the saved one alone.
@Suite("Elements")
@MainActor
struct SavedElementTests {
    private static func line(_ y: Double, from x: Double = 100, to end: Double = 200) -> InkStroke {
        TestInk.line(from: CGPoint(x: x, y: y), to: CGPoint(x: end, y: y), width: 3)
    }

    /// One of everything a selection can hold, and the files it names.
    private static func everything(from notebook: NotebookID) throws -> (ink: Ink, layers: [Layer], assets: [String: Data]) {
        let photo = AssetRef(id: AssetID(), format: .heic), page = AssetRef(id: AssetID(), format: .pdf)
        let note = Layer(id: LayerID(), transform: .unitSquare(to: PageRect(x: 300, y: 100, width: 168, height: 156)), payload: .sticky(.new(StickyNote.colors[0])), raised: 5_000)
        let box = Layer(
            id: LayerID(), transform: .unitSquare(to: PageRect(x: 100, y: 400, width: 160, height: 80)),
            payload: .shape(ShapeLayer(width: 160, height: 80, form: .rounded, fill: nil, border: ShapeLayer.lines[0].color)), raised: 5_001
        )
        let empty = TableTests.table(100, 520, rows: 2, columns: 2), table = empty.with(empty.table!.holding(TableTests.words("Ratio"), in: empty.table!.cell(0, 1))!)
        let away = ArrowEnd(at: PagePoint(x: 500, y: 440), hold: .init(layer: LayerID(), side: .left, way: 180))
        let layers = [
            Layer(id: LayerID(), transform: .unitSquare(to: PageRect(x: 100, y: 100, width: 80, height: 60)), payload: .image(ImageLayer(asset: photo, naturalSize: PixelSize(width: 80, height: 60)))),
            Layer(id: LayerID(), transform: .unitSquare(to: PageRect(x: 100, y: 200, width: 60, height: 80)), payload: .pdf(PDFLayer(asset: page, sourcePageIndex: 0, sourceExtent: SourceExtent(x: 0, y: 0, width: 612, height: 792, rotation: 0)))),
            textLayer("Citric acid cycle", rect: PageRect(x: 100, y: 300, width: 200, height: 30), size: 18),
            Layer(id: LayerID(), transform: .identity, payload: .link(LinkLayer(rect: PageRect(x: 320, y: 300, width: 120, height: 30), target: .internalPage(PageID())))),
            Layer(id: LayerID(), transform: .unitSquare(to: PageRect(x: 320, y: 350, width: 120, height: 24)), payload: .tape(TapeLayer(color: TapeLayer.papers[0].color)), raised: 4_000),
            note, box, Layer(id: LayerID(), transform: .identity, payload: .arrow(ArrowLayer(from: ArrowEnd(on: .right, of: box)!, to: away, ArrowLook())), raised: 5_002),
            table,
        ]
        // Each at a time of its own, which is what orders them.
        let on = try #require(line(150, from: 320, to: 400).renewed(at: 1_001).held(by: note)), inACell = try TableTests.line(in: table, 1, 0, at: 1_003)
        return (Ink(strokes: [line(90).renewed(at: 1_000), on, line(95).renewed(at: 1_002), inACell]), layers, [photo.fileName: Data("photo".utf8), page.fileName: Data("page".utf8)])
    }

    private func kept(in scratch: Scratch) -> Set<String> {
        Set((try? FileManager.default.contentsOfDirectory(atPath: scratch.root.appendingPathComponent("Assets/Templates").path)) ?? [])
    }

    private func stroke(_ y: Double = 40) -> ElementDrawing { ElementDrawing(Ink(strokes: [Self.line(y)]), [], from: NotebookID(), scale: 1)! }

    // MARK: Kept

    @Test("A library starts with none; what is saved comes first, is renamed, moved and deleted, and reads back in that order after a reopen")
    func theShelf() async throws {
        let scratch = try Scratch("elements"), shelf = ElementShelf(store: try LibraryStore(base: scratch.root))
        await shelf.reload()
        #expect(shelf.elements.isEmpty)
        for name in ["Axes", "  Cell ", "   "] { await shelf.save(stroke(), named: name, assets: [:]) }
        #expect(shelf.elements.map(\.name) == [ElementShelf.unnamed, "Cell", "Axes"])
        let ids = shelf.elements.map(\.id)
        await shelf.move(ids[2], before: ids[0])
        #expect(shelf.elements.map(\.name) == ["Axes", ElementShelf.unnamed, "Cell"])
        await shelf.move(ids[2], before: nil)
        await shelf.rename(shelf.elements[0], to: "Signature")
        #expect(shelf.elements.map(\.name) == ["Signature", "Cell", "Axes"])
        await shelf.move(ids[2], before: ids[1])
        await shelf.save(stroke(), named: "Ladder", assets: [:])
        #expect(shelf.elements.map(\.name) == ["Ladder", "Signature", "Axes", "Cell"])
        await shelf.delete(shelf.elements[1])
        #expect(shelf.refusal == nil)
        let again = try LibraryStore(base: scratch.root)
        #expect(try await again.elements() == shelf.elements)
        #expect(try await again.elements().map(\.name) == ["Ladder", "Axes", "Cell"])
        let (listed, templates) = (try await again.listTree(under: ""), try await again.templates())
        #expect(listed.isEmpty && templates.isEmpty, "neither a notebook nor a template")
        await shelf.delete(SavedElement(id: ids[0], name: "", drawing: stroke()))
        #expect(shelf.refusal != nil)
    }

    @Test("Everything a selection holds is kept as it was: ink, words, photos, PDFs, links, tape, a note with its ink, a shape and its arrow, in their order")
    func whole() async throws {
        let scratch = try Scratch("elements-whole"), store = try LibraryStore(base: scratch.root), from = NotebookID()
        let held = try Self.everything(from: from)
        let drawing = try #require(ElementDrawing(held.ink, held.layers, from: from, scale: 1))
        // As near as ink's own points are to each other.
        #expect(abs(drawing.box.minX) < 0.1 && abs(drawing.box.minY) < 0.1 && drawing.words == "Citric acid cycle")
        #expect(drawing.layers[7].arrow?.held == [drawing.layers[6].id], "let go by the shape that was left behind")
        guard case .link(let link) = drawing.layers[3].payload, case .externalPage(from, _) = link.target else {
            Issue.record("a link to a page says which notebook it is in")
            return
        }
        let saved = try await store.saveElement(drawing, named: "Cycle", assets: held.assets)
        let read = try #require(try await LibraryStore(base: scratch.root).elements().first)
        #expect(read == saved && read.drawing == drawing)
        #expect(Set(read.drawing.ink.strokes.compactMap(\.hold?.holder)) == [
            InkHolder(layer: drawing.layers[5].id), InkHolder(layer: drawing.layers[8].id, cell: drawing.layers[8].table!.cell(1, 0)),
        ])
        #expect(try await store.assets(of: read.drawing) == held.assets)
        #expect(kept(in: scratch) == Set(held.assets.keys))
        await #expect(throws: LibraryError.self) { try await store.saveElement(drawing.renamingAssets(), named: "Lost", assets: [:]) }
        #expect(try await store.elements().count == 1, "one whose photo is missing is not saved at all")
    }

    @Test("What is saved is what is read back, stroke for stroke, whatever ink is on its notes and beside them and however many strokes have one time")
    func readsAsSaved() async throws {
        let scratch = try Scratch("elements-order"), store = try LibraryStore(base: scratch.root)
        var unlike: [Int] = []
        for n in 0..<300 {
            let notes = (0..<2).map { at in
                Layer(
                    id: LayerID(), transform: .unitSquare(to: PageRect(x: 300, y: 100 + 200 * Double(at), width: 168, height: 156)),
                    payload: .sticky(.new(StickyNote.colors[at])), raised: Int64(5_000 + at)
                )
            }
            let strokes = try (0..<9).map { k in
                let line = Self.line(150 + Double(k), from: 320, to: 400).renewed(at: Int64.random(in: 1...3))
                return try k % 3 == 2 ? line : #require(line.held(by: notes[k % 3]))
            }
            let ink = Ink(strokes: strokes.shuffled()).inOrder
            let drawing = try #require(ElementDrawing(ink, notes, from: NotebookID(), scale: 1))
            let saved = try await store.saveElement(drawing, named: "Notes", assets: [:]), read = try await store.elements().first
            /// What is on each note, and what is on none, in order.
            func piles(_ ink: Ink) -> [LayerID?: [StrokeID]] { Dictionary(grouping: ink.strokes, by: { $0.hold?.layer }).mapValues { $0.map(\.id) } }
            if read != saved || saved.drawing != drawing || piles(drawing.ink) != piles(ink) { unlike.append(n) }
            try await store.deleteElement(saved.id)
        }
        #expect(unlike.isEmpty, "\(unlike.count) of 300 came back unlike what was saved")
    }

    @Test("A photo two elements and a template have stays until the last of them goes")
    func sharedPhotos() async throws {
        let scratch = try Scratch("elements-assets"), store = try LibraryStore(base: scratch.root), ref = AssetRef(id: AssetID(), format: .pdf)
        let data = try Fixture.pdfData(pages: 1), paper = PageTemplate(.grid, artwork: TemplateArtwork(asset: ref, sourcePageIndex: 0))
        let clipping = Layer(id: LayerID(), transform: .unitSquare(to: PageRect(x: 0, y: 0, width: 60, height: 80)), payload: .pdf(PDFLayer(asset: ref, sourcePageIndex: 0, sourceExtent: SourceExtent(x: 0, y: 0, width: 612, height: 792, rotation: 0))))
        let drawing = try #require(ElementDrawing(Ink(), [clipping], from: NotebookID(), scale: 1))
        let one = try await store.saveElement(drawing, named: "One", assets: [ref.fileName: data])
        let two = try await store.saveElement(drawing, named: "Two", assets: [:])
        let template = try await store.saveTemplate(paper, named: "Sheet", size: .letter, asset: nil)
        try await store.deleteElement(one.id)
        try await store.deleteTemplate(template.id)
        #expect(kept(in: scratch) == [ref.fileName])
        try await store.deleteElement(two.id)
        #expect(kept(in: scratch).isEmpty)
    }

    @Test("One this build can't read is not listed, is not lost, and is no trouble to the others")
    func unreadable() async throws {
        let scratch = try Scratch("elements-unreadable"), store = try LibraryStore(base: scratch.root)
        let one = try await store.saveElement(stroke(), named: "One", assets: [:]), two = try await store.saveElement(stroke(), named: "Two", assets: [:])
        try await store.space.setElementField(two.id, "element", Data("{\"later\":1}".utf8))
        #expect(try await store.elements() == [one])
        try await store.moveElement(one.id, before: nil)
        let three = try await store.saveElement(stroke(), named: "Three", assets: [:])
        #expect(try await store.elements().map(\.id) == [three.id, one.id])
        #expect(try await store.space.elementField(two.id, "name") == Data("Two".utf8))
        let much = ElementDrawing(ink: Ink(strokes: (0..<700).map { n in
            InkStroke.drawn(testInkPen, through: (0..<900).map { CGPoint(x: Double($0 % 300), y: Double(n) + sin(Double($0 * n)) * 8) })
        }), layers: [])
        await #expect(throws: LibraryError.self) { try await store.saveElement(much, named: "A whole book", assets: [:]) }
    }

    // MARK: Put on a page

    @Test("Put on a page it is a new copy above everything, where the page is clear, whole and selected by one step; put there twice it is two")
    func placing() async throws {
        let (scratch, notebook, page) = try await readyPage("element-place")
        notebook.inkChanged(on: page, Ink(strokes: [Self.line(396, from: 200, to: 400)]))
        let held = try Self.everything(from: notebook.notebookID), drawing = try #require(ElementDrawing(held.ink, held.layers, from: NotebookID(), scale: 1))
        for ref in held.assets.keys { #expect(!FileManager.default.fileExists(atPath: scratch.root.appendingPathComponent(ref).path)) }
        let selected = try await notebook.placeElement(drawing, assets: held.assets, on: page, at: nil, shown: nil) { true }
        var content = try #require(notebook.state(of: page)?.content)
        #expect(Set(selected.layerIDs) == Set(content.layers.map(\.id)) && content.layers.count == 9 && content.ink.strokes.count == 5)
        #expect(Set(content.layers.map(\.id)).isDisjoint(with: held.layers.map(\.id)) && content.layers == content.layers.joined)
        let place = ElementDrawing.box(round: Ink(strokes: content.ink.strokes.filter { selected.strokeIDs.contains($0.id) }), content.layers)
        #expect(abs(place.width - drawing.box.width) < 0.5 && abs(place.height - drawing.box.height) < 0.5)
        #expect(!place.intersects(CGRect(x: 200, y: 394, width: 200, height: 4)) || place.height > 380, "clear of the writing if there is room")
        for asset in content.layers.compactMap(\.payload.asset) {
            let data = try await notebook.store.readAsset(asset)
            #expect(held.assets.values.contains(data) && held.assets[asset.fileName] == nil)
        }
        #expect(notebook.undo() == page)
        #expect(notebook.state(of: page)?.content?.layers.isEmpty == true && notebook.state(of: page)?.content?.ink.strokes.count == 1)

        let one = stroke()
        guard case .region(let first, let none) = try await notebook.placeElement(one, assets: [:], on: page, at: PagePoint(x: 300, y: 500), shown: nil, canCommit: { true }) else {
            Issue.record("strokes are a region")
            return
        }
        _ = try await notebook.placeElement(one, assets: [:], on: page, at: PagePoint(x: 300, y: 500), shown: nil) { true }
        content = try #require(notebook.state(of: page)?.content)
        let there = try #require(content.ink.strokes.first { first.contains($0.id) })
        #expect(none.isEmpty && content.ink.strokes.count == 3 && Set(content.ink.strokes.map(\.id)).count == 3)
        #expect(abs(there.bounds.midX - 300) < 0.6 && abs(there.bounds.midY - 500) < 0.6)
        _ = await notebook.close()
    }

    @Test("One too big for the page is made smaller, one let go at the edge comes in from it, and the drawing keeps its shape")
    func fitting() async throws {
        let (scratch, notebook, page) = try await readyPage("element-fit")
        let wide = try #require(ElementDrawing(Ink(strokes: [Self.line(10, from: 0, to: 2_000), Self.line(210, from: 0, to: 2_000)]), [], from: NotebookID(), scale: 1))
        _ = try await notebook.placeElement(wide, assets: [:], on: page, at: nil, shown: nil) { true }
        let placed = try #require(notebook.state(of: page)?.content?.ink.bounds)
        #expect(placed.minX >= 0 && placed.maxX <= 612 && placed.width > 560 && abs(placed.width / placed.height - wide.box.width / wide.box.height) < 0.2)
        #expect(notebook.undo() == page)
        _ = try await notebook.placeElement(stroke(), assets: [:], on: page, at: PagePoint(x: 610, y: 2), shown: nil) { true }
        let edge = try #require(notebook.state(of: page)?.content?.ink.bounds)
        #expect(edge.maxX <= 612.01 && edge.minY >= -0.01 && abs(edge.width - stroke().box.width) < 0.1)
        _ = await notebook.close()
        withExtendedLifetime(scratch) {}
    }

    @Test("On a whiteboard one is as large on the screen as on a page, one saved there comes back that size, and typed words come with it")
    func onABoard() async throws {
        let open = try await OpenBoard.new("board-element")
        try await open.load([open.board])
        let notebook = open.notebook, zoom = notebook.camera(of: open.board).zoom, one = stroke()
        let selected = try await notebook.placeElement(one, assets: [:], on: open.board, at: PagePoint(x: 0, y: 0), shown: nil) { true }
        let there = try #require(notebook.state(of: open.board)?.content?.ink)
        #expect(abs(there.bounds.width * zoom - one.box.width) < 0.6 && selected.strokeIDs.count == 1)
        let back = try #require(ElementDrawing(there, [], from: notebook.notebookID, scale: notebook.scaleOfElement(from: open.board)))
        #expect(abs(back.box.width - one.box.width) < 0.6)
        let typed = ElementDrawing(ink: Ink(), layers: [textLayer("words")])
        let words = try await notebook.placeElement(typed, assets: [:], on: open.board, at: nil, shown: nil) { true }
        #expect(notebook.state(of: open.board)?.content?.layers.map(\.id) == Array(words.layerIDs))
        _ = await notebook.close()
    }

    @Test("By the editor: what is selected waits for a name, a saved one lands selected, and a notebook open to read only takes neither")
    func byTheEditor() async throws {
        let (scratch, notebook, page) = try await readyPage("element-editor")
        let surface = RecordingSurface(), binding = EditorBinding(notebook: notebook, surface: surface)
        let editor = EditorViewModel(binding: binding, palette: ToolPalette(store: MemoryPaletteStore()), theme: .slate)
        let layer = textLayer("Citric acid cycle"), drawn = Self.line(200)
        try notebook.insertLayers([layer], on: page)
        notebook.inkChanged(on: page, Ink(strokes: [drawn]))
        #expect(!editor.hasSelection)
        binding.selectionChanged(on: page, isSelecting: true)
        #expect(editor.hasSelection)
        binding.elementRequested(on: page, .region([drawn.id], [layer.id]))
        let draft = try #require(editor.elementDraft)
        #expect(draft.name == "Citric acid cycle" && draft.drawing.layers.count == 1 && draft.drawing.ink.strokes.count == 1)
        #expect(await editor.assets(of: draft) == [:])
        editor.elementDraft = nil
        await editor.placeElement(draft.drawing, assets: [:])
        #expect(notebook.state(of: page)?.content?.layers.count == 2 && surface.selected.last.map { $0.layerIDs.count == 1 && $0.strokeIDs.count == 1 } == true)
        await editor.placeElement(stroke(), assets: [:], at: PageSpot(page: page, point: PagePoint(x: 300, y: 700)))
        #expect(notebook.state(of: page)?.content?.ink.strokes.count == 3)
        editor.setReading(true)
        await editor.placeElement(stroke(), assets: [:])
        #expect(notebook.state(of: page)?.content?.ink.strokes.count == 3)
        _ = await editor.close()
        withExtendedLifetime(scratch) {}
    }

    @Test("Its picture is what is in it, on nothing, and drawn for the dark in the dark")
    func pictures() async throws {
        let scratch = try Scratch("element-pictures"), shelf = ElementShelf(store: try LibraryStore(base: scratch.root))
        let saved = try #require(await shelf.save(stroke(), named: "Line", assets: [:]))
        let day = try #require(await shelf.picture(of: saved, appearance: .light)), night = try #require(await shelf.picture(of: saved, appearance: .dark))
        #expect(day.width == ElementShelf.pictureSide && day.height < day.width / 4)
        #expect(pixel(day, x: day.width / 2, y: day.height / 2).a > 0xF0 && pixel(day, x: day.width / 2, y: day.height / 2).r < 0x40)
        #expect(pixel(night, x: night.width / 2, y: night.height / 2).r > 0xA0 && pixel(day, x: 1, y: 0).a < 0x40)
        #expect(shelf.heldPicture(of: saved, appearance: .light) === day)
    }
}

private let testInkPen = InkEngine.defaults(.ball, color: RGBA8(red: 0, green: 0, blue: 0, alpha: 0xFF))

private extension ElementDrawing {
    /// The same, naming files nobody has.
    func renamingAssets() -> ElementDrawing {
        ElementDrawing(ink: ink, layers: layers.map { layer in
            guard case .image(let image) = layer.payload else { return layer }
            return Layer(id: layer.id, transform: layer.transform, payload: .image(image.with(asset: AssetRef(id: AssetID(), format: .heic))), raised: layer.raised)
        })
    }
}

private extension SpaceStore {
    func setElementField(_ id: ElementID, _ field: String, _ value: Data) throws { _ = try space.commit(scope: space.root) { sets in sets.set(id.raw, field, value) } }
    func elementField(_ id: ElementID, _ field: String) throws -> Data? { try space.field(field, of: id.raw) }
}
