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

/// Sticky notes past the canvas: whose the ink on one is, what goes with it,
/// what the notebook does with one, and what is kept.
@Suite("Sticky notes")
@MainActor
struct StickyNoteTests {
    private static let yellow = StickyNote.colors[0], blue = StickyNote.colors[2]

    private static func note(
        _ x: Double, _ y: Double, width: Double = 160, height: Double = 120, color: RGBA8 = yellow, raised: Int64 = 5_000, text: TextLayer? = nil
    ) -> Layer {
        Layer(
            id: LayerID(), transform: .unitSquare(to: PageRect(x: x, y: y, width: width, height: height)),
            payload: .sticky(StickyNote(width: width, height: height, color: color, text: text)), raised: raised
        )
    }

    private static func line(_ y: Double, from x: Double, to end: Double, at time: Int64 = 6_000) -> InkStroke {
        TestInk.line(from: CGPoint(x: x, y: y), to: CGPoint(x: end, y: y)).renewed(at: time)
    }

    private static func words(_ string: String, on width: Double = 160) -> TextLayer {
        TextLayer(rect: StickyNote.column(on: width), runs: [TextRun(string: string, style: .body)], alignment: .leading)
    }

    /// Where each stroke starts and ends on the page.
    private static func ends(_ ink: Ink) -> [CGPoint] { ink.strokes.flatMap { [$0.pagePoints.first!, $0.pagePoints.last!] } }

    private static func near(_ a: [CGPoint], _ b: [CGPoint], within reach: Double = 0.02) -> Bool {
        a.count == b.count && zip(a, b).allSatisfy { hypot($0.x - $1.x, $0.y - $1.y) < reach }
    }

    // MARK: What is kept

    @Test("A note keeps its paper, its color, its words and that it is folded, and never the ink tucked in it")
    func whatIsKept() throws {
        let plain = Self.note(10, 20)
        #expect(try jsonObject(try LayerFile.encode(plain))["sticky"] as? NSDictionary == ["size": [160, 120], "color": "#FFE88FFF"])
        let typed = Self.note(10, 20, text: Self.words("milk"))
        let ink = Ink(strokes: [Self.line(60, from: 30, to: 90).held(by: typed)!])
        let folded = try #require(typed.folded(true, ink)).layer
        #expect(folded.sticky?.tucked.strokes.count == 1)
        let object = try #require(try jsonObject(try LayerFile.encode(folded))["sticky"] as? [String: Any])
        #expect(Set(object.keys) == ["size", "color", "text", "folded"] && object["folded"] as? Bool == true)
        let read = try LayerFile.decode(try LayerFile.encode(folded), expecting: folded.id).get()
        #expect(read.sticky?.text == typed.sticky?.text && read.sticky?.isFolded == true && read.sticky?.tucked.isEmpty == true)
        // Nothing it could not be drawn from is taken.
        for bad in [
            Self.note(0, 0, width: 20), Self.note(0, 0, height: 5_000), Self.note(0, 0, color: RGBA8(red: 9, green: 9, blue: 9, alpha: 0x80)),
            Self.note(0, 0, text: Self.words("")), plain.withRaised(nil),
        ] { #expect(throws: (any Error).self) { try bad.validated() } }
    }

    // MARK: Whose the ink is

    @Test("A stroke is the topmost open note's it begins on, and the page's when something over the note covers it")
    func whoseInk() {
        let low = Self.note(100, 100), high = Self.note(200, 100, raised: 6_000), layers = [low, high]
        func owner(_ stroke: InkStroke, _ layers: [Layer], at point: CGPoint? = nil) -> LayerID? {
            layers.note(taking: [stroke], at: point ?? stroke.pagePoints[0])?.id
        }
        #expect(owner(Self.line(150, from: 210, to: 500), layers) == high.id, "however far it runs past the edge")
        #expect(owner(Self.line(150, from: 110, to: 180), layers) == low.id)
        #expect(owner(Self.line(150, from: 50, to: 150), layers) == nil, "begun beside it")
        #expect(owner(Self.line(150, from: 110, to: 300), layers) == nil, "it runs onto the note lying over this one")
        let strip = Layer(
            id: LayerID(), transform: .unitSquare(to: PageRect(x: 100, y: 140, width: 100, height: 28)), payload: .tape(TapeLayer(color: TapeLayer.colors[0])), raised: 7_000
        )
        #expect(owner(Self.line(150, from: 110, to: 180), [low, strip]) == nil && owner(Self.line(200, from: 110, to: 180), [low, strip]) == low.id)
        #expect(owner(Self.line(150, from: 110, to: 180), [low.folded(true, Ink())!.layer]) == nil)
    }

    @Test("Ink on a note goes exactly where the note goes, and back to the very samples it was")
    func following() throws {
        let note = Self.note(100, 100), stroke = try #require(Self.line(150, from: 110, to: 240).held(by: note))
        let move = PageSpaceTransform(CGAffineTransform(translationX: 37.5, y: -12).rotated(by: 0.3).scaledBy(x: 1.7, y: 1.7))
        let away = try #require(note.moved(by: move)), ink = Ink(strokes: [stroke]).settled(on: [away])
        #expect(Self.near(Self.ends(ink), Self.ends(Ink(strokes: [stroke])).map { $0.applying(move.affine) }))
        #expect(ink.strokes[0].hold?.place == stroke.hold?.place && ink.strokes[0].id == stroke.id)
        #expect(ink.settled(on: [note]).strokes[0] == stroke, "nothing is lost on the way there and back")
        #expect(ink.settled(on: []).strokes[0].hold == nil, "a note that is gone holds nothing")
    }

    @Test("Ink on a note is drawn with the note, whenever it was written: under what lies over the note, over what lies under it")
    func theOrder() throws {
        let low = Self.note(100, 100), high = Self.note(200, 100, raised: 8_000)
        let on = try #require(Self.line(150, from: 110, to: 180, at: 9_000).held(by: low)), page = Self.line(150, from: 110, to: 180, at: 7_000)
        #expect(on.order == 5_000 && page.order == 7_000)
        let parts = Ink(strokes: [page, on]).parted(at: PageStack([low, high]).raised.map(\.raised))
        #expect(parts.map { $0.strokes.map(\.id) } == [[], [page.id, on.id], []] || parts.map { Set($0.strokes.map(\.id)) } == [[], [page.id, on.id], []])
        let cover = try #require([high].covers.first)
        #expect(cover.covers(Self.line(150, from: 210, to: 300, at: 7_000)) && !cover.covers(Self.line(150, from: 210, to: 300, at: 9_000)))
    }

    // MARK: The notebook

    /// A page with one note on it, `strokes` written on that and one beside.
    private func written(_ name: String, text: String? = nil) async throws -> (Scratch, Notebook, PageID, LayerID) {
        let (scratch, notebook, page) = try await readyPage(name)
        let id = try notebook.addSticky(Self.yellow, on: page, shown: PageRect(x: 0, y: 0, width: 612, height: 400))
        let note = try #require(notebook.state(of: page)?.content?.layers.first), box = note.placement
        let top = PageStack.time(above: Ink(), [note])
        let one = Self.line(box.ty + 50, from: box.tx + 20, to: box.tx + 120, at: top), two = Self.line(box.ty + 80, from: box.tx + 20, to: box.tx + 120, at: top + 1)
        let page1 = Self.line(700, from: 100, to: 300, at: top + 2)
        notebook.inkChanged(on: page, Ink(strokes: [one.held(by: note)!, two.held(by: note)!, page1]))
        if let text {
            notebook.beginTextEditing(on: page, layer: id)
            notebook.endTextEditing(on: page, layer: id, Self.words(text, on: 168))
        }
        return (scratch, notebook, page, id)
    }

    private func reopened(_ notebook: Notebook, _ scratch: Scratch, _ page: PageID) async throws -> PageContent {
        #expect(await notebook.close() == .clean)
        let again = try await Notebook.open(store: NotebookStore.at(scratch.notebookURL), schedule: fast)
        again.windowChanged(to: [page])
        try await waitUntil { again.state(of: page)?.content != nil }
        return try #require(again.state(of: page)?.content)
    }

    @Test("A new note goes in the clear place nearest the middle of the screen, on top of everything, as one step")
    func adding() async throws {
        let (scratch, notebook, page) = try await readyPage("sticky-add")
        let shown = PageRect(x: 0, y: 0, width: 612, height: 500)
        let first = try notebook.addSticky(Self.yellow, on: page, shown: shown)
        var content = try #require(notebook.state(of: page)?.content)
        #expect(content.layers.first?.placement == .unitSquare(to: PageRect(x: 222, y: 172, width: 168, height: 156)))
        #expect(notebook.nextUndo == .added(.sticky))
        let second = try notebook.addSticky(Self.blue, on: page, shown: shown)
        content = try #require(notebook.state(of: page)?.content)
        #expect(content.layers.map(\.id) == [first, second] && content.layers[1].raised! > content.layers[0].raised!)
        let boxes = content.layers.map { CGRect(x: 0, y: 0, width: 1, height: 1).applying($0.placement.affine) }
        #expect(!boxes[0].intersects(boxes[1]) && CGRect(x: 0, y: 0, width: 612, height: 500).contains(boxes[1]))
        #expect(notebook.undo() == page && notebook.undo() == page && notebook.state(of: page)?.content?.layers.isEmpty == true)
        withExtendedLifetime(scratch) {}
    }

    @Test("What is written on a note is saved under it and comes back on it, and the page's own ink is the page's")
    func saving() async throws {
        let (scratch, notebook, page, id) = try await written("sticky-save", text: "milk")
        let before = try #require(notebook.state(of: page)?.content)
        #expect(before.ink.strokes.map { $0.hold?.layer } == [id, id, nil])
        let after = try await reopened(notebook, scratch, page)
        #expect(after.ink == before.ink && after.layers == before.layers && after.layers[0].sticky?.text?.string == "milk")
        withExtendedLifetime(scratch) {}
    }

    @Test("Moving a note writes the note and none of the ink on it")
    func oneWrite() async throws {
        let (scratch, notebook, page, id) = try await written("sticky-move")
        await notebook.flush()
        let space = try SpaceStore(base: scratch.root)
        let was = try #require(try await space.filedInk(on: id)), ink = try #require(notebook.state(of: page)?.content).ink
        let note = try #require(notebook.state(of: page)?.content?.layers.first)
        let move = PageSpaceTransform.translation(x: 33, y: 60)
        #expect(notebook.transformLayer(on: page, layer: id, to: note.transform.concatenating(move)) == .accepted)
        let moved = try #require(notebook.state(of: page)?.content)
        #expect(Self.near(Self.ends(Ink(strokes: Array(moved.ink.strokes[..<2]))), Self.ends(Ink(strokes: Array(ink.strokes[..<2]))).map { $0.applying(move.affine) }))
        #expect(moved.ink.strokes[2] === ink.strokes[2] && notebook.nextUndo == .move)
        await notebook.flush()
        #expect(try await space.filedInk(on: id) == was)
        #expect(notebook.undo() == page && notebook.state(of: page)?.content?.ink == ink)
        withExtendedLifetime(scratch) {}
    }

    @Test("Folded, a note has its ink with it and off the page, saves so, and opens with it where it was")
    func folding() async throws {
        let (scratch, notebook, page, id) = try await written("sticky-fold", text: "milk and eggs")
        let open = try #require(notebook.state(of: page)?.content)
        #expect(notebook.foldSticky(id, on: page, true) == .accepted)
        let folded = try #require(notebook.state(of: page)?.content)
        #expect(folded.ink.strokes.map(\.id) == [open.ink.strokes[2].id] && folded.layers[0].sticky?.tucked.strokes.count == 2)
        let strip = folded.layers[0].placement
        #expect(strip == .unitSquare(to: PageRect(x: open.layers[0].placement.tx, y: open.layers[0].placement.ty, width: 168, height: 34)))
        #expect(notebook.foldSticky(id, on: page, true) != .accepted, "it is folded already")
        #expect(notebook.moveRectLayer(on: page, layer: id, to: PagePoint(x: 40, y: 50)) == .accepted)
        #expect(notebook.setLayerLock(id, on: page, locked: true) == .accepted)
        let saved = try await reopened(notebook, scratch, page)
        #expect(saved.ink.strokes.count == 1 && saved.layers == notebook.state(of: page)?.content?.layers)

        let again = try await Notebook.open(store: NotebookStore.at(scratch.notebookURL), schedule: fast)
        again.windowChanged(to: [page])
        try await waitUntil { again.state(of: page)?.content != nil }
        #expect(again.foldSticky(id, on: page, false) == .accepted, "a lock does not keep it shut")
        let there = try #require(again.state(of: page)?.content), by = CGAffineTransform(translationX: 40 - strip.tx, y: 50 - strip.ty)
        #expect(there.ink.strokes.map { $0.hold?.layer } == [id, id, nil] && there.layers[0].sticky?.tucked.isEmpty == true)
        #expect(Self.near(Self.ends(Ink(strokes: Array(there.ink.strokes[..<2]))), Self.ends(Ink(strokes: Array(open.ink.strokes[..<2]))).map { $0.applying(by) }))
        #expect(again.foldSticky(id, on: page, true) != .accepted, "and does keep it open")
        #expect(again.undo() == page && again.state(of: page)?.content?.ink == saved.ink)
        #expect(await again.close() == .clean)
        withExtendedLifetime(scratch) {}
    }

    @Test("Whatever is done to a note is done to the ink on it: copied, sent back, brought forward, deleted, turned with its page")
    func whatIsDoneToIt() async throws {
        let (scratch, notebook, page, id) = try await written("sticky-edit")
        let start = try #require(notebook.state(of: page)?.content)
        func content() throws -> PageContent { try #require(notebook.state(of: page)?.content) }

        guard case .accepted(let copy) = notebook.editSelection(on: page, .layer(id), edit: .duplicate(.translation(x: 10, y: 10))) else {
            Issue.record("no copy")
            return
        }
        var now = try content()
        let twin = try #require(copy.layerIDs.first)
        #expect(copy.strokeIDs.isEmpty && now.layers.count == 2 && now.ink.strokes.count { $0.hold?.layer == twin } == 2)
        #expect(Set(now.ink.strokes.map(\.id)).count == 5 && notebook.nextUndo == .added(.sticky))
        #expect(notebook.undo() == page && notebook.state(of: page)?.content?.ink == start.ink)

        _ = notebook.editSelection(on: page, .layer(id), edit: .sendToBack)
        now = try content()
        #expect(now.layers[0].raised! < now.ink.strokes.map(\.created).min()! && now.ink.strokes.count { $0.hold?.raised == now.layers[0].raised } == 2)
        _ = notebook.editSelection(on: page, .layer(id), edit: .bringToFront)
        now = try content()
        #expect(now.layers[0].raised! > now.ink.strokes.first { $0.hold == nil }!.created)

        _ = notebook.editSelection(on: page, .layer(id), edit: .recolor(Self.blue))
        #expect(try content().layers[0].sticky?.color == Self.blue && content().ink.strokes.map(\.pen) == start.ink.strokes.map(\.pen))

        #expect(notebook.deleteLayer(id, on: page) == .accepted)
        #expect(try content().ink.strokes.map(\.id) == [start.ink.strokes[2].id] && notebook.nextUndo == .deleting)
        #expect(notebook.undo() == page)
        #expect(try content().ink.strokes.count == 3)

        let flat = try content()
        try notebook.rotatePage(page, by: .clockwise)
        now = try content()
        let turn = PageRotation.clockwise.transform(width: 612, height: 792)
        #expect(Self.near(Self.ends(now.ink), Self.ends(flat.ink).map { $0.applying(turn.affine) }))
        #expect(now.ink.strokes.map { $0.hold?.layer } == flat.ink.strokes.map { $0.hold?.layer })
        #expect(notebook.itemCounts(on: page)[.sticky] == 1)
        withExtendedLifetime(scratch) {}
    }

    @Test("A corner makes the writing larger with the paper, and a side leaves it where it is, whichever side it was")
    func resizing() async throws {
        let (scratch, notebook, page, id) = try await written("sticky-size", text: "a few words that wrap on a narrow note")
        let start = try #require(notebook.state(of: page)?.content), box = start.layers[0].placement
        let twice = PageSpaceTransform.unitSquare(to: PageRect(x: box.tx, y: box.ty, width: 336, height: 312))
        #expect(notebook.transformLayer(on: page, layer: id, to: twice) == .accepted)
        var now = try #require(notebook.state(of: page)?.content)
        #expect(now.layers[0].sticky == start.layers[0].sticky && abs(now.layers[0].paperScale - 2) < 1e-9)
        #expect(now.ink.strokes[0].bounds.width > 1.9 * start.ink.strokes[0].bounds.width)
        #expect(notebook.undo() == page)
        // From the left, 60 narrower.
        let narrow = PageSpaceTransform.unitSquare(to: PageRect(x: box.tx + 60, y: box.ty, width: 108, height: 156))
        #expect(notebook.transformLayer(on: page, layer: id, to: narrow) == .accepted)
        now = try #require(notebook.state(of: page)?.content)
        let note = try #require(now.layers[0].sticky)
        #expect(Self.near(Self.ends(now.ink), Self.ends(start.ink)) && now.ink.strokes[0].hold != start.ink.strokes[0].hold)
        #expect(abs(note.width - 108) < 1e-6 && abs(note.text!.rect.width - 80) < 1e-6 && note.height >= note.text!.rect.height + 28)
        #expect(try await reopened(notebook, scratch, page).ink == now.ink)
        withExtendedLifetime(scratch) {}
    }

    @Test("Words are typed on a note and make it taller when it has no room; none typed leaves it as it was")
    func typing() async throws {
        let (scratch, notebook, page) = try await readyPage("sticky-type")
        let id = try notebook.addSticky(Self.yellow, on: page, shown: nil)
        _ = notebook.drainChanges()
        notebook.beginTextEditing(on: page, layer: id, typing: TextTyping(style: .body.with(size: 20), alignment: .center, mode: .free))
        var start: TextEditStart?
        try await waitUntil {
            for case .textEditingBegan(page, let begun) in notebook.drainChanges() { start = begun }
            return start != nil
        }
        #expect(start?.text.rect == StickyNote.column(on: 168) && start?.text.alignment == .center && start?.paper?.height == 156)
        let undos = notebook.canUndo
        notebook.endTextEditing(on: page, layer: id, try #require(start).text)
        #expect(notebook.canUndo == undos && notebook.state(of: page)?.content?.layers[0].sticky?.text == nil)
        notebook.beginTextEditing(on: page, layer: id)
        let long = Self.words(String(repeating: "eggs and milk ", count: 40), on: 168)
        notebook.endTextEditing(on: page, layer: id, long)
        let note = try #require(notebook.state(of: page)?.content?.layers[0].sticky)
        #expect(note.height > 300 && note.width == 168 && abs(note.height - note.text!.rect.height - 28) < 0.001)
        #expect(notebook.nextUndo == .typing)
        #expect(notebook.undo() == page && notebook.state(of: page)?.content?.layers[0].sticky?.height == 156)
        #expect(await notebook.close() == .clean)
        withExtendedLifetime(scratch) {}
    }

    @Test("A page copied, a page duplicated and a selection pasted into another notebook have each note with its ink")
    func copies() async throws {
        let (scratch, notebook, page, id) = try await written("sticky-copy")
        let start = try #require(notebook.state(of: page)?.content)
        let twin = try await notebook.duplicatePage(page)
        notebook.windowChanged(to: [page, twin])
        try await waitUntil { notebook.state(of: twin)?.content != nil }
        let copy = try #require(notebook.state(of: twin)?.content)
        #expect(copy.ink.strokes.map { $0.hold?.layer } == [copy.layers[0].id, copy.layers[0].id, nil] && copy.layers[0].id != id)
        #expect(Self.near(Self.ends(copy.ink), Self.ends(start.ink)))

        // As the pasteboard has it.
        let ink = start.ink.taken(by: .layer(id))
        let copied = CopiedInk(ink, among: start.layers)
        #expect(ink.strokes.count == 2 && copied.held?.count == 1)
        let (read, layers) = try copied.read(among: start.layers).get()
        #expect(read == ink && layers == start.layers)
        let (other, second, there) = try await readyPage("sticky-copy-there")
        try await second.pasteSelection(read, layers: layers, assets: [:], from: notebook.notebookID, on: there, centredOn: PagePoint(x: 300, y: 300)) { true }
        let result = try #require(second.state(of: there)?.content)
        #expect(result.layers.count == 1 && result.ink.strokes.map { $0.hold?.layer } == [result.layers[0].id, result.layers[0].id])
        #expect(try await reopened(second, other, there).ink == result.ink)
        withExtendedLifetime(scratch) {}
    }

    @Test("Folded, a note goes round with its page, is copied, and is deleted with what is in it")
    func foldedCopies() async throws {
        let (scratch, notebook, page, id) = try await written("sticky-folded-copy")
        _ = notebook.foldSticky(id, on: page, true)
        let folded = try #require(notebook.state(of: page)?.content)
        guard case .accepted(let copy) = notebook.editSelection(on: page, .layer(id), edit: .duplicate(.translation(x: 10, y: 10))) else {
            Issue.record("no copy")
            return
        }
        let twin = try #require(notebook.state(of: page)?.content?.layers.first { $0.id == copy.layerIDs.first })
        #expect(twin.sticky?.isFolded == true && twin.sticky?.tucked.strokes.count == 2)
        #expect(Set(twin.sticky!.tucked.strokes.map(\.id)).isDisjoint(with: folded.layers[0].sticky!.tucked.strokes.map(\.id)))
        try notebook.rotatePage(page, by: .clockwise)
        #expect(notebook.foldSticky(id, on: page, false) == .accepted)
        #expect(notebook.state(of: page)?.content?.ink.strokes.count == 3)
        let kept = try await reopened(notebook, scratch, page)
        #expect(kept.layers.count == 2 && kept.layers == notebook.state(of: page)?.content?.layers)
        withExtendedLifetime(scratch) {}
    }

    @Test("A note on a whiteboard holds its ink through a save, takes none of the board's tiles for it, and takes no typing")
    func onABoard() async throws {
        let open = try await OpenBoard.new("board-sticky")
        try await open.load([open.board])
        let notebook = open.notebook
        let id = try notebook.addSticky(Self.blue, on: open.board, shown: PageRect(x: -400, y: -300, width: 800, height: 600))
        let note = try #require(notebook.state(of: open.board)?.content?.layers.first)
        let on = Self.line(0, from: -40, to: 40, at: note.raised! + 1).held(by: note)!, beside = Self.line(900, from: -40, to: 40, at: note.raised! + 2)
        notebook.inkChanged(on: open.board, Ink(strokes: [on, beside]))
        await notebook.flush()
        #expect(try await open.cells(of: open.board).count == 1)
        let content = try #require(notebook.state(of: open.board)?.content)
        #expect(notebook.transformLayer(on: open.board, layer: id, to: note.transform.concatenating(.translation(x: 5_000, y: 0))) == .accepted)
        #expect(notebook.undo() == open.board && notebook.state(of: open.board)?.content?.ink == content.ink)
        #expect(await notebook.close() == .clean)
        let again = try await open.reopened()
        again.windowChanged(to: [open.board])
        try await waitUntil { again.state(of: open.board)?.content != nil }
        #expect(again.state(of: open.board)?.content?.ink == content.ink && again.state(of: open.board)?.content?.layers == content.layers)
        _ = again.drainChanges()
        again.beginTextEditing(on: open.board, layer: id)
        #expect(again.state(of: open.board)?.content?.textEditing == nil)
        #expect(await again.close() == .clean)
    }

    // MARK: Seen

    @Test("Drawn, a note hides what is under it and shows what is on it; folded, it shows neither")
    func pictures() async throws {
        let (scratch, notebook, page) = try await readyPage("sticky-pictures")
        let note = Self.note(100, 100), under = Self.wide(130, at: 1_000), on = try #require(Self.wide(180, at: 6_000).held(by: note))
        let record = try #require(notebook.index.record(of: page))
        func picture(_ layers: [Layer], _ ink: Ink) async throws -> CGImage {
            let data = try #require(await notebook.renderer.snapshot(
                geometry: record.geometry, paper: record.paper, layers: layers, ink: ink, region: nil, width: Int(record.width), height: Int(record.height)
            ))
            return try #require(UIImage(data: data)?.cgImage)
        }
        let open = try await picture([note], Ink(strokes: [under, on]))
        let paper = pixel(open, x: 150, y: 130), ink = pixel(open, x: 150, y: 180)
        #expect(paper.r > 0xF0 && paper.b < 0xB0, "the paper: \(paper)")
        #expect(ink.r < 0x40, "the ink on it: \(ink)")
        let folded = try #require(note.folded(true, Ink(strokes: [under, on])))
        let shut = try await picture([folded.layer], folded.ink)
        #expect(pixel(shut, x: 150, y: 180).r > 0xF0 && pixel(shut, x: 150, y: 160).b > 0xF0, "bare page where it was")
        #expect(PageReader.typed(Self.note(100, 100, text: Self.words("one two")))?.first?.region.x == 114)
        withExtendedLifetime(scratch) {}
    }

    private static func wide(_ y: Double, at time: Int64) -> InkStroke {
        TestInk.line(from: CGPoint(x: 110, y: y), to: CGPoint(x: 190, y: y), width: 10).renewed(at: time)
    }

    @Test("The next note is the color the last one was given")
    func theColor() async throws {
        let store = MemoryPaletteStore(), palette = ToolPalette(store: store)
        let (scratch, notebook, page) = try await readyPage("sticky-color")
        let surface = RecordingSurface(), binding = EditorBinding(notebook: notebook, surface: surface)
        let editor = EditorViewModel(binding: binding, palette: palette, theme: .slate)
        editor.insertSticky()
        let first = try #require(notebook.state(of: page)?.content?.layers.first)
        #expect(first.sticky?.color == Self.yellow)
        _ = binding.selectionEdited(on: page, .layer(first.id), edit: .recolor(Self.blue))
        editor.insertSticky()
        #expect(notebook.state(of: page)?.content?.layers.compactMap { $0.sticky?.color } == [Self.blue, Self.blue])
        #expect(try JSONDecoder().decode(ToolPaletteRecord.self, from: JSONEncoder().encode(palette.carried)).sticky == ToolColor(rgba: Self.blue))
        binding.stickyFolded(on: page, layer: first.id, isFolded: true)
        #expect(notebook.state(of: page)?.content?.layers[0].sticky?.isFolded == true)
        _ = await editor.close()
        withExtendedLifetime(scratch) {}
    }
}

private extension SpaceStore {
    /// The ink filed under a note, as the space has it.
    func filedInk(on note: LayerID) throws -> Data? { try space.inks(under: note.raw)[note.raw] }
}
