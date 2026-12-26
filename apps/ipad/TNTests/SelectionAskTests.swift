import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import TNAssistant
@testable import TNEditor
@testable import TNFormat
@testable import TNModel
@testable import TNNotebook
@testable import TNRender

/// A renderer over no assets: drawn paper and typed text need none.
private struct NoAssets: AssetReading {
    func readAsset(_ ref: AssetRef) async throws(FormatFault) -> Data { throw .invalidWrite("no assets") }
}

/// A PNG redrawn into known RGBA, so its pixels read the same however the
/// encoder laid them out.
private func decoded(_ png: Data?) throws -> CGImage {
    let data = try #require(png)
    let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
    let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
    let context = try #require(CGContext(
        data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ))
    context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    return try #require(context.makeImage())
}

/// How many pixels in the rows `y` and columns `x` are ink-dark.
private func dark(in image: CGImage, x: Range<Int>, y: Range<Int>) -> Int {
    var count = 0
    for row in y {
        for column in x where pixel(image, x: column, y: row).r < 128 { count += 1 }
    }
    return count
}

@Suite("Ask about a selection")
struct SelectionAskTests {
    @Test("A selection's picture is drawn from the region's corner, at the scale its width gives")
    func aRegionIsDrawnFromItsCorner() async throws {
        let renderer = Renderer(assets: NoAssets())
        let layers = [textLayer("M", rect: PageRect(x: 300, y: 400, width: 60, height: 60), size: 40)]
        func picture(_ region: PageRect) async throws -> CGImage {
            try decoded(await renderer.snapshot(
                geometry: .letter, paper: .drawn(.blank), layers: layers, ink: Ink(), region: region, width: 400, height: 320
            ))
        }
        let around = try await picture(PageRect(x: 290, y: 390, width: 100, height: 80))
        #expect(around.width == 400 && around.height == 320)
        // The M lies in (300...360, 400...460) on the page: 40 pixels in, at 4 a point.
        #expect(dark(in: around, x: 40..<280, y: 40..<280) > 100, "the selection's ink is in the picture")
        #expect(dark(in: around, x: 0..<36, y: 0..<320) == 0, "and the page left of it is paper")
        let elsewhere = try await picture(PageRect(x: 0, y: 0, width: 100, height: 80))
        #expect(dark(in: elsewhere, x: 0..<400, y: 0..<320) == 0, "a region with no ink is paper")
    }

    @Test("A selection's picture is drawn at four pixels a point, or smaller where a page's limits are tighter")
    func aRegionsSize() {
        let limits = ImageLimits.claudeHighResolution
        let small = limits.largest(forRegionWidth: 300, height: 50)
        #expect(small.width == 1200 && small.height == 200)
        let large = limits.largest(forRegionWidth: 600, height: 780)
        let page = limits.largest(forPageWidth: 600, height: 780)
        #expect(large.width == page.width && large.height == page.height)
        #expect(Double(large.width) < 600 * ImageLimits.regionScale)
    }

    @Test("A selection's Ask reaches a little past its frame, within the page, and a second Ask is a new one")
    @MainActor
    func aSelectionsAsk() async throws {
        let scratch = try Scratch("selection-ask")
        let book = try await Notebook.create(at: scratch.notebookURL, schedule: fast)
        let binding = EditorBinding(notebook: book, surface: RecordingSurface())
        let editor = EditorViewModel(binding: binding, palette: ToolPalette(store: MemoryPaletteStore()), theme: .macaron)
        let page = try #require(book.pageIDs.first)
        let frame = CGRect(x: 100, y: 200, width: 50, height: 20)
        binding.askRequested(on: page, about: PageRect(x: 10, y: 100, width: 200, height: 40), at: frame)
        let asked = try #require(editor.selectionAsk)
        #expect(asked.page.id == page && asked.page.number == 1)
        #expect(asked.region == PageRect(x: 0, y: 76, width: 234, height: 88), "24 points round, cut at the page's left edge")
        #expect(asked.frame == frame)
        binding.askRequested(on: page, about: PageRect(x: 10, y: 100, width: 200, height: 40), at: frame)
        #expect(editor.selectionAsk?.serial == asked.serial + 1)
        editor.dismissSelectionAsk()
        #expect(editor.selectionAsk == nil)
        #expect(book.state(of: page)?.content?.isDirty != true, "an Ask changes nothing on the page")
    }

    @Test("On a board a selection's Ask reaches round it on every side, left of the middle and above it too, as far as the board goes")
    @MainActor
    func onABoard() async throws {
        let open = try await OpenBoard.new("board-ask")
        try await open.load([open.board])
        let binding = EditorBinding(notebook: open.notebook, surface: RecordingSurface())
        let editor = EditorViewModel(binding: binding, palette: ToolPalette(store: MemoryPaletteStore()), theme: .macaron)
        binding.askRequested(on: open.board, about: PageRect(x: -300, y: -200, width: 100, height: 50), at: .zero)
        let asked = try #require(editor.selectionAsk)
        #expect(asked.region == PageRect(x: -324, y: -224, width: 148, height: 98))
        #expect(asked.page.isBoard && asked.page.title == "Board 1" && asked.page.called == "board 1")
        let edge = BoardExtent.halfEdge
        binding.askRequested(on: open.board, about: PageRect(x: edge - 50, y: 0, width: 50, height: 50), at: .zero)
        #expect(editor.selectionAsk?.region == PageRect(x: edge - 74, y: -24, width: 74, height: 98))
        editor.nameBoard(open.board, "Plan")
        #expect(editor.askablePage()?.called == "board 1 (“Plan”)")
    }

    @Test("All of a board is what is on it and a little round that, but for the notes; its picture is on the ground, at the size asked for; an empty one has none")
    @MainActor
    func allOfABoard() async throws {
        let open = try await OpenBoard.new("board-picture")
        try await open.load([open.board])
        let binding = EditorBinding(notebook: open.notebook, surface: RecordingSurface())
        let editor = EditorViewModel(binding: binding, palette: ToolPalette(store: MemoryPaletteStore()), theme: .macaron)
        #expect(await editor.occupied(of: open.board) == nil)
        #expect(await editor.picture(of: open.board, width: 100, height: 100) == nil)

        try open.notebook.insertLayers([textLayer("M", rect: PageRect(x: -500, y: -300, width: 60, height: 60), size: 40)], on: open.board)
        let part = try #require(await editor.occupied(of: open.board))
        #expect(part.x < -500 && part.x > -530 && part.y < -300 && part.width > 60 && part.width < 120)
        let note = Layer(id: LayerID(), transform: .identity, payload: .note(NoteLayer(
            rect: PageRect(x: 900, y: 900, width: 80, height: 20), anchor: PageRect(x: -500, y: -300, width: 60, height: 60), text: "a remark"
        )))
        try open.notebook.insertLayers([note], on: open.board)
        #expect(await editor.occupied(of: open.board) == part)

        let width = Int(part.width * 4), height = Int(part.height * 4)
        let picture = try decoded(await editor.picture(of: open.board, width: width, height: height))
        #expect(picture.width == width && picture.height == height)
        #expect(dark(in: picture, x: 0..<width, y: 0..<height) > 100)
        let bare = try decoded(await editor.picture(of: open.board, region: PageRect(x: 200, y: 200, width: 100, height: 100), width: 200, height: 200))
        #expect(dark(in: bare, x: 0..<200, y: 0..<200) == 0)
    }

    @Test("What the assistant writes on a board goes under everything there and in line with it, in the middle of the screen when it is empty, and one undo takes it")
    @MainActor
    func writingOnABoard() async throws {
        let open = try await OpenBoard.new("board-writing")
        try await open.load([open.board])
        let binding = EditorBinding(notebook: open.notebook, surface: RecordingSurface())
        let editor = EditorViewModel(binding: binding, palette: ToolPalette(store: MemoryPaletteStore()), theme: .macaron)
        func boxes() -> [PageRect] {
            open.notebook.state(of: open.board)?.content?.layers.compactMap { if case .text(let text) = $0.payload { text.rect } else { nil } } ?? []
        }
        guard case .success = await editor.write("First", on: open.board) else { Issue.record("not written"); return }
        let first = try #require(boxes().first)
        #expect(abs(first.x + first.width / 2) < 1 && abs(first.y + first.height / 2) < 1)
        guard case .success = await editor.write("Second", on: open.board) else { Issue.record("not written"); return }
        #expect(boxes().count == 2 && boxes()[1].x == first.x && boxes()[1].y > first.y + first.height)
        editor.undo()
        #expect(boxes() == [first])

        let notes = try #require(editor.placeNotes([NoteLayer(rect: PageRect(x: 0, y: 0, width: 80, height: 20), anchor: first, text: "why?")], on: open.board))
        #expect(open.notebook.notes(on: open.board)?.map(\.id) == notes)
        #expect(editor.keepNotes(notes, on: open.board) && open.notebook.notes(on: open.board)?.isEmpty == true && boxes().count == 2)
    }
}
