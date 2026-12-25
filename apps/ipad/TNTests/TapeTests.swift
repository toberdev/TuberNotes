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

/// Tape past the canvas: what a strip is, what it keeps out of reach, what the
/// notebook does with one, and who sees through it.
@Suite("Tape")
@MainActor
struct TapeTests {
    private static let yellow = TapeLayer.colors[0], blue = TapeLayer.colors[1]

    private static func strip(_ rect: CGRect, color: RGBA8 = yellow, raised: Int64? = 5_000, isLifted: Bool = false) -> Layer {
        Layer(
            id: LayerID(), transform: .unitSquare(to: PageRect(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height)),
            payload: .tape(TapeLayer(color: color, isLifted: isLifted)), raised: raised
        )
    }

    private static func line(_ y: Double, from x: Double, to end: Double, at time: Int64 = 1_000) -> InkStroke {
        TestInk.line(from: CGPoint(x: x, y: y), to: CGPoint(x: end, y: y)).renewed(at: time)
    }

    // MARK: The strip

    @Test("A strip keeps its color and never whether it is lifted, and one that can be seen through is refused")
    func whatIsKept() throws {
        let lifted = Self.strip(CGRect(x: 10, y: 20, width: 100, height: 28), isLifted: true)
        let object = try jsonObject(try LayerFile.encode(lifted))
        #expect(object["tape"] as? [String: String] == ["color": "#F2C14EFF"])
        let read = try LayerFile.decode(try LayerFile.encode(lifted), expecting: lifted.id).get()
        #expect(read.id == lifted.id && read.transform == lifted.transform && read.tape == TapeLayer(color: Self.yellow))
        let clear = Self.strip(CGRect(x: 10, y: 20, width: 100, height: 28), color: RGBA8(red: 9, green: 9, blue: 9, alpha: 0x80))
        #expect(throws: (any Error).self) { try clear.validated() }
    }

    @Test("A drag lays one line of tape however level it was, a line more for each it goes down or up, and as tall as the paper's lines")
    func theDrag() {
        let ruled = TapeStrip(lines: 24)
        #expect(ruled.line == 24)
        #expect(ruled.rect(from: CGPoint(x: 100, y: 200), to: CGPoint(x: 220, y: 206)) == PageRect(x: 100, y: 191, width: 120, height: 24))
        #expect(ruled.rect(from: CGPoint(x: 220, y: 200), to: CGPoint(x: 100, y: 200)) == PageRect(x: 100, y: 188, width: 120, height: 24), "to the left")
        #expect(ruled.rect(from: CGPoint(x: 100, y: 200), to: CGPoint(x: 220, y: 250)) == PageRect(x: 100, y: 188, width: 120, height: 72), "three lines")
        #expect(ruled.rect(from: CGPoint(x: 100, y: 200), to: CGPoint(x: 220, y: 150)) == PageRect(x: 100, y: 140, width: 120, height: 72), "and up")
        #expect(TapeStrip(lines: 8).line == 24, "a fine grid's three")
        #expect(TapeStrip(lines: 90).line == 60)
        #expect(TapeStrip(lines: nil).line == 28)
        #expect(TapeStrip(lines: nil, onBoardAt: 0.5).line == 56, "as tall on the glass at every zoom")
    }

    @Test("A strip is moved, turned and stretched as a picture is, copied with its color, and goes round with its page")
    func changes() throws {
        let strip = Self.strip(CGRect(x: 100, y: 200, width: 120, height: 28))
        let turn = PageSpaceTransform(CGAffineTransform(rotationAngle: 0.4).scaledBy(x: 2, y: 1))
        #expect(try #require(strip.moved(by: turn)).transform == strip.transform.concatenating(turn))
        #expect(strip.copied().payload == strip.payload && strip.copied().id != strip.id)
        #expect(strip.onPaper(Self.blue)?.tape?.color == Self.blue)
        #expect(strip.recolored(Self.blue) == nil, "a color given to a lasso's worth is for the writing")
        #expect(textLayer("words").onPaper(Self.blue) == nil)
    }

    // MARK: What is out of reach

    @Test("Ink older than a strip is under it and ink since is on it; a lifted strip, and one beneath the ink, cover nothing")
    func covers() throws {
        let box = CGRect(x: 100, y: 100, width: 100, height: 28)
        let cover = try #require([Self.strip(box)].covers.first)
        let under = Self.line(114, from: 110, to: 190), over = Self.line(114, from: 110, to: 190, at: 6_000)
        let across = Self.line(114, from: 40, to: 190), beside = Self.line(180, from: 110, to: 190)
        #expect(cover.covers(under) && cover.hides(under))
        #expect(!cover.covers(over) && !cover.hides(over))
        #expect(cover.covers(across) && !cover.hides(across), "it shows at one end")
        #expect(!cover.covers(beside))
        #expect([Self.strip(box, isLifted: true), Self.strip(box, raised: nil)].covers.isEmpty)
        #expect([Self.strip(box)].covers.hide(under) && ![Self.strip(box)].covers.hide(over))
        // An eraser of 10 on a line 4 above the strip reaches 4, and on it nothing.
        #expect(abs([cover].reach(10, from: CGPoint(x: 90, y: 96), to: CGPoint(x: 210, y: 96), for: under) - 4) < 0.001)
        #expect([cover].reach(10, from: CGPoint(x: 90, y: 110), to: CGPoint(x: 210, y: 110), for: under) == 0)
        #expect([cover].reach(10, from: CGPoint(x: 150, y: 50), to: CGPoint(x: 150, y: 200), for: under) == 0, "straight across it")
        #expect([cover].reach(10, from: CGPoint(x: 90, y: 110), to: CGPoint(x: 210, y: 110), for: over) == 10)
    }

    @Test("A turned strip covers what is under it and not its box's corners")
    func aTurnedStrip() throws {
        let strip = try #require(Self.strip(CGRect(x: -100, y: -10, width: 200, height: 20))
            .moved(by: PageSpaceTransform(CGAffineTransform(translationX: 300, y: 300).rotated(by: .pi / 4))))
        let cover = try #require([strip].covers.first)
        #expect(cover.contains(CGPoint(x: 340, y: 340)) && !cover.contains(CGPoint(x: 360, y: 240)))
        #expect(!cover.hides(Self.line(240, from: 350, to: 366)))
    }

    // MARK: The notebook

    @Test("A strip goes on top of everything as one step, is saved, and one undo takes it back")
    func laying() async throws {
        let (scratch, notebook, page) = try await readyPage("tape-lay")
        notebook.inkChanged(on: page, Ink(strokes: [Self.line(114, from: 110, to: 190)]))
        try notebook.insertLayer(textLayer("words"), on: page)
        #expect(notebook.liftsTapes(on: page) == nil)
        let id = try notebook.layTape(Self.yellow, over: PageRect(x: 100, y: 100, width: 100, height: 28), on: page)
        let content = try #require(notebook.state(of: page)?.content)
        #expect(content.layers.last?.id == id && content.layers.covers.hide(content.ink.strokes[0]))
        #expect(notebook.nextUndo == .added(.tape))
        #expect(notebook.liftsTapes(on: page) == true)
        await notebook.flush()
        #expect(try await NotebookStore.at(scratch.notebookURL).loadPage(page).layers == content.layers)
        #expect(notebook.undo() == page && notebook.liftsTapes(on: page) == nil)
        #expect(throws: (any Error).self) { try notebook.layTape(Self.yellow, over: PageRect(x: 100, y: 100, width: 0, height: 28), on: page) }
        withExtendedLifetime(scratch) {}
    }

    @Test("Lifting is how the page is looked at: nothing to save, nothing to undo, down again in the page's small picture and when it opens again")
    func lifting() async throws {
        let (scratch, notebook, page) = try await readyPage("tape-lift")
        notebook.inkChanged(on: page, Ink(strokes: [TestInk.line(from: CGPoint(x: 110, y: 114), to: CGPoint(x: 190, y: 114), width: 8)]))
        let one = try notebook.layTape(Self.yellow, over: PageRect(x: 100, y: 100, width: 100, height: 28), on: page)
        let two = try notebook.layTape(Self.blue, over: PageRect(x: 100, y: 200, width: 100, height: 28), on: page)
        await notebook.flush()
        let small = await notebook.thumbnail(of: page)
        _ = notebook.drainChanges()
        let undos = notebook.canUndo, seq = notebook.state(of: page)?.content?.editSeq

        let started = ContinuousClock.now
        notebook.liftTapes([one], true, on: page)
        try await waitUntil { notebook.drainChanges().contains { if case .compositeUpdated(page, _, _, _) = $0 { true } else { false } } }
        print("TAPE lifted and drawn in \(ContinuousClock.now - started)")
        #expect(notebook.liftsTapes(on: page) == true, "one is still down")
        notebook.liftTapes([two, LayerID()], true, on: page)
        #expect(notebook.liftsTapes(on: page) == false && notebook.liftedTapes == [one, two])
        #expect(!notebook.isDirty && notebook.canUndo == undos && notebook.state(of: page)?.content?.editSeq == seq)
        // The canvas is told of them lifted, with a picture they are lifted in.
        var seen: [Layer] = []
        try await waitUntil {
            for case .compositeUpdated(page, _, let layers, _) in notebook.drainChanges() { seen = layers }
            return !seen.isEmpty
        }
        #expect(seen.allSatisfy { $0.tape?.isLifted == true } && seen.covers.isEmpty)
        #expect(await notebook.thumbnail(of: page) == small, "the small picture gives nothing away")

        notebook.liftTapes([one, two], false, on: page)
        #expect(notebook.liftedTapes.isEmpty)
        notebook.liftTapes([one], true, on: page)
        _ = await notebook.close()
        let again = try await Notebook.open(store: NotebookStore.at(scratch.notebookURL), schedule: fast)
        again.windowChanged(to: [page])
        try await waitUntil { again.state(of: page)?.content != nil }
        #expect(again.liftsTapes(on: page) == true && again.liftedTapes.isEmpty)
        withExtendedLifetime(scratch) {}
    }

    @Test("Drawn, a strip down hides the ink and a lifted one shows it through a wash; an export has it down, and Ask is shown what is under it")
    func pictures() async throws {
        let (scratch, notebook, page) = try await readyPage("tape-pictures")
        let editor = EditorViewModel(notebook: notebook, palette: ToolPalette(store: MemoryPaletteStore()), theme: .slate, pages: .matchApp) { _ in }
        let ink = Ink(strokes: [TestInk.line(from: CGPoint(x: 110, y: 114), to: CGPoint(x: 190, y: 114), width: 10)])
        notebook.inkChanged(on: page, ink)
        try notebook.layTape(Self.yellow, over: PageRect(x: 100, y: 100, width: 100, height: 28), on: page)
        let content = try #require(notebook.state(of: page)?.content)
        let record = try #require(notebook.index.record(of: page))
        func picture(_ layers: [Layer]) async throws -> CGImage {
            let data = try #require(await notebook.renderer.snapshot(
                geometry: record.geometry, paper: record.paper, layers: layers, ink: ink, region: nil,
                width: Int(record.width), height: Int(record.height)
            ))
            return try #require(UIImage(data: data)?.cgImage)
        }
        let down = try await picture(content.layers), up = try await picture(content.layers.lifting(Set(content.layers.map(\.id))))
        let on = pixel(down, x: 150, y: 114), under = pixel(up, x: 150, y: 114), wash = pixel(up, x: 150, y: 104)
        #expect(on.r > 0xE0 && on.g > 0xB0 && on.b < 0x70, "tape over the ink: \(on)")
        #expect(under.r < 0x40 && under.g < 0x40, "the ink: \(under)")
        #expect(wash.r > 0xF0 && wash.b < 0xF8 && wash.b > 0xC0, "a pale wash: \(wash)")
        let asked = try #require(await editor.picture(of: page, width: Int(record.width), height: Int(record.height)).flatMap { UIImage(data: $0)?.cgImage })
        #expect(pixel(asked, x: 150, y: 114).r < 0x40, "Ask reads under it")
        _ = await editor.close()
        withExtendedLifetime(scratch) {}
    }

    @Test("One strip takes another color as one edit, and a color for a lasso's worth of things leaves the tape among them")
    func recoloring() async throws {
        let (scratch, notebook, page) = try await readyPage("tape-color")
        let id = try notebook.layTape(Self.yellow, over: PageRect(x: 100, y: 100, width: 100, height: 28), on: page)
        #expect(notebook.editSelection(on: page, .layer(id), edit: .recolor(Self.blue)) == .accepted(.region([], [id])))
        #expect(notebook.state(of: page)?.content?.layers.first?.tape?.color == Self.blue)
        #expect(notebook.undo() == page && notebook.state(of: page)?.content?.layers.first?.tape?.color == Self.yellow)
        _ = notebook.editSelection(on: page, .region([], [id]), edit: .recolor(.black))
        #expect(notebook.state(of: page)?.content?.layers.first?.tape?.color == Self.yellow)
        withExtendedLifetime(scratch) {}
    }

    @Test("A scribble over tape takes nothing from under it")
    func aScribble() async throws {
        let (scratch, notebook, page) = try await readyPage("tape-scribble")
        let word = CGRect(x: 100, y: 100, width: 60, height: 20)
        notebook.inkChanged(on: page, Ink(strokes: [TestInk.w(in: word)]))
        try notebook.layTape(Self.yellow, over: PageRect(x: 90, y: 90, width: 90, height: 40), on: page)
        let covers = try #require(notebook.state(of: page)?.content).layers.covers
        let scribble = TestInk.zigzag(over: word.insetBy(dx: -4, dy: -2), turns: 9).renewed(at: Int64.max / 2)
        let ink = try #require(notebook.state(of: page)?.content).ink
        #expect(covers.hide(ink.strokes[0]) && !covers[0].covers(scribble))
        notebook.inkChanged(on: page, Ink(strokes: ink.strokes + [scribble]))
        #expect(notebook.state(of: page)?.content?.ink.strokes.count == 2, "both are there")
        withExtendedLifetime(scratch) {}
    }

    // MARK: The tool

    @Test("Tape keeps a color of its own out of three, starts yellow, takes no width, and is what no tab opens on")
    func theTool() async throws {
        let store = MemoryPaletteStore()
        let palette = ToolPalette(store: store)
        let (scratch, notebook, _) = try await readyPage("tape-tool")
        let editor = EditorViewModel(notebook: notebook, palette: palette, theme: .slate, pages: .matchApp) { _ in }
        editor.selectTape()
        #expect(editor.tool == .tape(ToolColor(rgba: Self.yellow)) && editor.tool.canvasTool == .tape(Self.yellow) && editor.tool.canvasTool.marks)
        #expect(!editor.tool.takesWidth && editor.heldWidth == nil )
        #expect(editor.barColors.map(\.rgba) == TapeLayer.colors)
        editor.setColor(ToolColor(rgba: Self.blue))
        #expect(editor.penTool.color == .black && palette.lastKind == .ink(.fountain))
        editor.selectEraser()
        editor.takeLastTool()
        #expect(editor.tool == .tape(ToolColor(rgba: Self.blue)))
        editor.select(.ink(.ball))
        editor.perform(.toggle(.tape, .lasso), system: .ignore, setup: .test)
        #expect(editor.tool == .tape(ToolColor(rgba: Self.blue)))
        // A gesture for the next color goes round the three, and one for the
        // colors asks for every palette, as for a pen.
        editor.perform(.nextColor, system: .ignore, setup: .test)
        #expect(editor.tool == .tape(ToolColor(rgba: TapeLayer.colors[2])))
        let asked = editor.panelRequest
        editor.perform(.colorPalette, system: .ignore, setup: .test)
        #expect(editor.panelRequest != asked && editor.panelRequest?.panel == .colors)
        let data = try JSONEncoder().encode(palette.carried)
        #expect(try JSONDecoder().decode(ToolPaletteRecord.self, from: data).tape == ToolColor(rgba: TapeLayer.colors[2]))
        var older = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        older["tape"] = nil
        #expect(try JSONDecoder().decode(ToolPaletteRecord.self, from: JSONSerialization.data(withJSONObject: older)).tape == nil)
        _ = await editor.close()
        withExtendedLifetime(scratch) {}
    }

    @Test("What the canvas says of tape reaches the notebook, and the button's words follow the page")
    func theBinding() async throws {
        let (scratch, notebook, page) = try await readyPage("tape-binding")
        let surface = RecordingSurface()
        let binding = EditorBinding(notebook: notebook, surface: surface)
        let editor = EditorViewModel(binding: binding, palette: ToolPalette(store: MemoryPaletteStore()), theme: .slate)
        #expect(editor.liftsTapes == nil)
        #expect(binding.tapeLaid(on: page, over: PageRect(x: 100, y: 100, width: 100, height: 28), color: Self.yellow))
        #expect(!binding.tapeLaid(on: page, over: PageRect(x: 100, y: 100, width: 0, height: 28), color: Self.yellow))
        #expect(editor.liftsTapes == true)
        editor.liftTapes(true)
        #expect(surface.tapesAsked == [true], "the canvas is what moves them")
        let ids = Set(try #require(notebook.state(of: page)?.content).layers.map(\.id))
        binding.tapesLifted(on: page, layers: ids, isLifted: true)
        #expect(editor.liftsTapes == false)
        binding.tapesLifted(on: page, layers: ids, isLifted: false)
        #expect(editor.liftsTapes == true)
        editor.undo()
        #expect(editor.liftsTapes == nil)
        withExtendedLifetime(scratch) {}
    }
}
