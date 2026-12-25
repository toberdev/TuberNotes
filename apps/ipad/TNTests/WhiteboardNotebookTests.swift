import CoreGraphics
import Foundation
import Testing
import UIKit
@testable import TNFormat
@testable import TNLibrary
@testable import TNModel
@testable import TNNotebook

private func line(at x: Double, _ y: Double) -> InkStroke {
    TestInk.line(from: CGPoint(x: x, y: y), to: CGPoint(x: x + 120, y: y + 10))
}

/// A whiteboard open as the editor opens one: through its package, held by a
/// `Notebook`.
@MainActor
struct OpenBoard {
    let scratch: Scratch
    let space: SpaceStore
    let id: NotebookID
    let notebook: Notebook
    /// The first board it was made with.
    let board: PageID

    static func new(_ name: String, boards: Int = 1) async throws -> OpenBoard {
        let scratch = try Scratch(name)
        let space = try SpaceStore(base: scratch.root)
        let index = WhiteboardIndex(
            id: NotebookID(), createdAt: Date(timeIntervalSince1970: 1_800_000_000),
            boards: (0..<boards).map { _ in BoardRecord(id: BoardID(), ground: .dotted) }
        )
        try await space.createWhiteboard(index)
        let notebook = try await Notebook.open(store: WhiteboardPackage(space: space, whiteboardID: index.id), schedule: fast)
        return OpenBoard(scratch: scratch, space: space, id: index.id, notebook: notebook, board: index.boards[0].id.page)
    }

    func load(_ boards: [PageID]) async throws {
        notebook.windowChanged(to: boards)
        for board in boards { try await waitUntil { notebook.state(of: board)?.content != nil } }
    }

    /// The same whiteboard read off the disk by a second notebook.
    func reopened() async throws -> Notebook {
        try await Notebook.open(store: WhiteboardPackage(space: try SpaceStore(base: scratch.root), whiteboardID: id), schedule: fast)
    }

    func cells(of board: PageID) async throws -> Set<TileCell> {
        Set(try await space.loadBoard(BoardID(page: board)).tiles.filter { !$0.value.isEmpty }.keys)
    }
}

@Suite("Whiteboard: open as a notebook") @MainActor
struct WhiteboardNotebookTests {
    @Test("Ink written on a board comes back with its strokes in the order they were made, each in its home tile")
    func inkRoundTrips() async throws {
        let open = try await OpenBoard.new("board-ink")
        try await open.load([open.board])
        var ink = Ink()
        for place in [(2_000.0, 50.0), (-300.0, 10.0), (40.0, 40.0), (-65_000.0, 65_000.0)] {
            ink.strokes.append(line(at: place.0, place.1).renewed(at: Int64(1_000 + ink.strokes.count)))
            open.notebook.inkChanged(on: open.board, ink)
        }
        await open.notebook.flush()
        #expect(!open.notebook.isDirty)
        #expect(try await open.cells(of: open.board) == [
            TileCell(column: 1, row: 0), TileCell(column: -1, row: 0), TileCell(column: 0, row: 0), TileCell(column: -64, row: 63),
        ])
        let again = try await open.reopened()
        again.windowChanged(to: [open.board])
        try await waitUntil { again.state(of: open.board)?.content != nil }
        #expect(again.isWhiteboard)
        #expect(again.state(of: open.board)?.content?.ink == ink)
    }

    @Test("Ink copied onto a board, and ink sent to the front or the back of it, comes back in the order it had, over the edges of its tiles")
    func copiesKeepTheirOrder() async throws {
        let open = try await OpenBoard.new("board-order")
        try await open.load([open.board])
        // Across the corner of four tiles, each over the last.
        let strokes = (0..<16).map { (n: Int) -> InkStroke in
            let x: Double = n % 2 == 0 ? 1_000 : 1_040, y = 1_004 + Double(n) * 3
            return line(at: x, y).renewed(at: Int64(1_000 + n))
        }
        let drawing = try #require(ElementDrawing(Ink(strokes: strokes), [], from: NotebookID(), scale: 1))
        let placed = try await open.notebook.placeElement(drawing, assets: [:], on: open.board, at: PagePoint(x: 1_024, y: 1_024), shown: nil) { true }
        guard case .accepted(let copies) = open.notebook.editSelection(on: open.board, placed, edit: .duplicate(.translation(x: 6, y: 6))) else {
            Issue.record("not duplicated")
            return
        }
        for edit in [SelectionEdit.sendToBack, .bringToFront, .sendToBack] {
            let named = open.notebook.state(of: open.board)?.content?.ink.strokes.suffix(16).map(\.id) ?? []
            _ = open.notebook.editSelection(on: open.board, .strokes(Set(named)), edit: edit)
            await open.notebook.flush()
            let ink = try #require(open.notebook.state(of: open.board)?.content?.ink), again = try await open.reopened()
            #expect(ink.strokes.count == 32 && copies.strokeIDs.count == 16)
            again.windowChanged(to: [open.board])
            try await waitUntil { again.state(of: open.board)?.content != nil }
            #expect(again.state(of: open.board)?.content?.ink.strokes.map(\.id) == ink.strokes.map(\.id))
            _ = await again.close()
        }
        #expect(try await open.cells(of: open.board).count > 1)
        _ = await open.notebook.close()
    }

    @Test("A stroke moved to another tile leaves the first, and an undo takes it back, saved each time")
    func aMoveIsWrittenAtBothEnds() async throws {
        let open = try await OpenBoard.new("board-move")
        try await open.load([open.board])
        let moved = line(at: 100, 100), still = line(at: 100, 300)
        open.notebook.inkChanged(on: open.board, Ink(strokes: [moved, still]))
        await open.notebook.flush()
        let far = PageSpaceTransform.translation(x: 5_000, y: 0)
        #expect(open.notebook.editSelection(on: open.board, .strokes([moved.id]), edit: .transform(far)) == .accepted(.strokes([moved.id])))
        await open.notebook.flush()
        let there = TileCell(column: 4, row: 0), here = TileCell(column: 0, row: 0)
        var tiles = try await open.space.loadBoard(BoardID(page: open.board)).tiles
        #expect(tiles[there]?.map(\.id) == [moved.id])
        #expect(tiles[here]?.map(\.id) == [still.id])

        #expect(open.notebook.undo() == open.board)
        let shown = try #require(open.notebook.takeChangedPlace(on: open.board))
        #expect(shown.contains(CGPoint(x: 160, y: 105)) && shown.contains(CGPoint(x: 5_160, y: 105)))
        #expect(open.notebook.takeChangedPlace(on: open.board) == nil)
        await open.notebook.flush()
        tiles = try await open.space.loadBoard(BoardID(page: open.board)).tiles
        #expect(Set(tiles[here]?.map(\.id) ?? []) == [moved.id, still.id])
        #expect(tiles[there] ?? [] == [])
    }

    @Test("Nothing goes past the edge of a board, and nothing is typed on a board yet")
    func theEdgeHolds() async throws {
        let open = try await OpenBoard.new("board-edge")
        try await open.load([open.board])
        let stroke = line(at: 65_000, 0)
        open.notebook.inkChanged(on: open.board, Ink(strokes: [stroke]))
        let off = PageSpaceTransform.translation(x: 1_000, y: 0)
        guard case .refused = open.notebook.editSelection(on: open.board, .strokes([stroke.id]), edit: .transform(off)) else {
            Issue.record("a stroke was moved off the board")
            return
        }
        guard case .refused = open.notebook.editSelection(on: open.board, .strokes([stroke.id]), edit: .duplicate(off)) else {
            Issue.record("a stroke was copied off the board")
            return
        }
        // A paste past the corner is moved in, as one past a page's is.
        try open.notebook.pasteStrokes(Ink(strokes: [line(at: 0, 0)]), on: open.board, centredOn: PagePoint(x: 65_536, y: -65_536))
        #expect(open.notebook.state(of: open.board)?.content?.ink.strokes.allSatisfy { BoardExtent.contains($0.bounds.origin) } == true)
        #expect(throws: FormatFault.self) {
            try open.notebook.pasteText("words", style: .body, alignment: .leading, on: open.board, centredOn: PagePoint(x: 0, y: 0))
        }
        await open.notebook.flush()
        #expect(!open.notebook.isDirty)
    }

    @Test("Each board opens where it was left, and the whiteboard on the board it was left on")
    func camerasAreKept() async throws {
        let open = try await OpenBoard.new("board-camera", boards: 2)
        let second = open.notebook.pageIDs[1]
        let camera = BoardCamera(centre: CGPoint(x: -1_200, y: 480.5), zoom: 0.35)
        open.notebook.cameraSettled(on: second, camera)
        open.notebook.pageBecameCurrent(second)
        #expect(!open.notebook.isDirty, "looking is not an edit")
        #expect(await open.notebook.close() == .clean)
        let again = try await open.reopened()
        #expect(again.currentPageID == second)
        #expect(again.camera(of: second) == camera)
        #expect(again.camera(of: open.board) == .home)
    }

    @Test("A board's ground and the whiteboard's appearance are saved, and each board's ink is its own")
    func groundsAndBoards() async throws {
        let open = try await OpenBoard.new("board-ground", boards: 2)
        let second = open.notebook.pageIDs[1]
        try await open.load([open.board, second])
        open.notebook.setGround(.grid, on: second)
        open.notebook.setOwnAppearance(.dark)
        let one = line(at: 0, 0), two = line(at: 0, 0)
        open.notebook.inkChanged(on: open.board, Ink(strokes: [one]))
        open.notebook.inkChanged(on: second, Ink(strokes: [two]))
        await open.notebook.flush()
        let index = try await open.space.loadWhiteboard(open.id)
        #expect(index.boards.map(\.ground) == [.dotted, .grid])
        #expect(index.appearance == .dark)
        #expect(try await open.space.loadBoard(index.boards[0].id).tiles.values.joined().map(\.id) == [one.id])
        #expect(try await open.space.loadBoard(index.boards[1].id).tiles.values.joined().map(\.id) == [two.id])
    }

    @Test("A board whose marks are its own keeps them under another ground, on the board added after it and on its copy, and they are saved")
    func marksAreKept() async throws {
        let scratch = try Scratch("board-marks"), space = try SpaceStore(base: scratch.root), id = NotebookID(), board = BoardID()
        let ground = BoardGround(.blank, marks: BoardGround.Marks(spacing: 150.0 / 11, origin: CGPoint(x: 5, y: 9)))
        try await space.createWhiteboard(.new(id: id, firstBoard: board, createdAt: Date(), ground: ground))
        let notebook = try await Notebook.open(store: WhiteboardPackage(space: space, whiteboardID: id), schedule: fast)
        notebook.windowChanged(to: [board.page])
        try await waitUntil { notebook.state(of: board.page)?.content != nil }
        notebook.setGround(.dotted, on: board.page)
        #expect(notebook.descriptors.map(\.board) == [ground.with(.dotted)])
        _ = notebook.addBoard(after: board.page)
        _ = try await notebook.duplicatePage(board.page)
        #expect(await notebook.close() == .clean)
        #expect(try await space.loadWhiteboard(id).boards.map(\.ground) == Array(repeating: ground.with(.dotted), count: 3))
    }

    @Test("The corpus's whiteboard, written before boards had names, opens as a notebook with every board and stroke in it")
    func theCorpusOpens() async throws {
        let scratch = try Golden.copy("golden-whiteboard-open")
        let space = try SpaceStore(base: scratch.root)
        let index = try await space.loadWhiteboard(Golden.whiteboard)
        let package = WhiteboardPackage(space: space, whiteboardID: Golden.whiteboard)
        let notebook = try await Notebook.open(store: package, schedule: fast)
        #expect(notebook.pageIDs == index.boards.map(\.id.page) && notebook.index.bookmarks.isEmpty)
        notebook.windowChanged(to: notebook.pageIDs)
        for board in index.boards {
            try await waitUntil { notebook.state(of: board.id.page)?.content != nil }
            let tiles = try await space.loadBoard(board.id).tiles.values.joined()
            // What is written on a sticky note is filed under it, in no tile.
            let held = try await package.loadPage(board.id.page).held.values.flatMap { try InkEngine.decode($0).get().strokes }
            let strokes = try #require(notebook.state(of: board.id.page)?.content).ink.strokes
            #expect(Set(strokes.filter { $0.hold == nil }.map(\.id)) == Set(tiles.map(\.id)))
            #expect(Set(strokes.filter { $0.hold != nil }.map(\.id)) == Set(held.map(\.id)))
        }
        #expect(await notebook.close() == .clean)
    }

    @Test("Boards are added, named, copied, moved and deleted, and come back so")
    func severalBoards() async throws {
        let open = try await OpenBoard.new("board-several")
        try await open.load([open.board])
        let notebook = open.notebook
        let stroke = line(at: 0, 0)
        notebook.inkChanged(on: open.board, Ink(strokes: [stroke]))
        notebook.nameBoard(open.board, "Plan")
        let added = notebook.addBoard(after: open.board)
        let copy = try await notebook.duplicatePage(open.board)
        #expect(notebook.pageIDs == [open.board, copy, added])
        #expect(notebook.state(of: added)?.content?.ink.strokes.isEmpty == true)
        notebook.movePage(added, before: open.board)
        await notebook.flush()
        #expect(!notebook.isDirty)
        var index = try await open.space.loadWhiteboard(open.id)
        #expect(index.boards.map(\.id.page) == [added, open.board, copy])
        #expect(index.boards.map(\.name) == [nil, "Plan", nil])
        #expect(index.boards.map(\.ground) == [.dotted, .dotted, .dotted])
        let copied = try await open.space.loadBoard(BoardID(page: copy)).tiles.values.joined().map(\.id)
        #expect(copied.count == 1 && copied != [stroke.id])

        // Deleting one forgets its undo steps and nothing of another's.
        #expect(notebook.canUndo)
        notebook.deletePage(open.board)
        #expect(notebook.pageIDs == [added, copy])
        #expect(notebook.undo() == added && notebook.pageIDs == [copy, added] && !notebook.canUndo)
        #expect(notebook.redo() == added && notebook.pageIDs == [added, copy])
        notebook.nameBoard(added, "First")
        notebook.nameBoard(added, "")
        #expect(await notebook.close() == .clean)
        index = try await open.space.loadWhiteboard(open.id)
        #expect(index.boards.map(\.id.page) == [added, copy] && index.boards.allSatisfy { $0.name == nil })
    }

    @Test("A deleted board is one undo step: back where it was with its ink and its name, through saves, whether or not it had been opened", arguments: [0, 1, 2], [true, false])
    func aDeletedBoardComesBack(at place: Int, opened: Bool) async throws {
        let open = try await OpenBoard.new("board-deleted-\(place)-\(opened)", boards: 3)
        let made = open.notebook, boards = made.pageIDs, board = boards[place]
        try await open.load(boards)
        let ink = Ink(strokes: [line(at: 100, 100), line(at: 5_000, 100)])
        made.inkChanged(on: board, ink)
        made.nameBoard(board, "Plan")
        await made.flush()

        if !opened { _ = await made.close() }
        let notebook = opened ? made : try await open.reopened()
        try await notebook.deleteBoard(board)
        #expect(notebook.pageIDs == boards.filter { $0 != board } && notebook.state(of: board) == nil)
        await notebook.flush()
        #expect(!notebook.isDirty)
        #expect(try await open.space.loadWhiteboard(open.id).boards.map(\.id.page) == notebook.pageIDs)

        #expect(notebook.undo() == board)
        #expect(notebook.pageIDs == boards && notebook.index.bookmarks.map(\.title) == ["Plan"])
        #expect(notebook.state(of: board)?.content?.ink == ink)
        await notebook.flush()
        #expect(!notebook.isDirty)
        let again = try await open.reopened()
        again.windowChanged(to: [board])
        try await waitUntil { again.state(of: board)?.content != nil }
        #expect(again.state(of: board)?.content?.ink == ink && again.index == notebook.index)
        _ = await again.close()

        #expect(notebook.redo() != board && notebook.pageIDs == boards.filter { $0 != board })
        #expect(notebook.undo() == board && notebook.state(of: board)?.content?.ink == ink)
        if opened {
            #expect(notebook.undo() == board && notebook.state(of: board)?.content?.ink.isEmpty == true, "what was done to it before is still there to undo")
        }
        #expect(await notebook.close() == .clean)
    }

    @Test("The last board is not deleted, and one that can't be read goes for good")
    func boardsThatCannotComeBack() async throws {
        let open = try await OpenBoard.new("board-deleted-refused", boards: 2)
        try await open.space.breakTile(under: BoardID(page: open.board), of: open.id)
        open.notebook.windowChanged(to: [open.board])
        try await waitUntil { if case .unreadable = open.notebook.state(of: open.board) { true } else { false } }
        try await open.notebook.deleteBoard(open.board)
        #expect(open.notebook.pageCount == 1 && !open.notebook.canUndo)
        try await open.notebook.deleteBoard(open.notebook.pageIDs[0])
        #expect(open.notebook.pageCount == 1 && !open.notebook.canUndo)
        _ = await open.notebook.close()
    }

    @Test("A board with a tile that does not read is refused by itself, and nothing is written to it")
    func anUnreadableTileRefusesItsBoard() async throws {
        let open = try await OpenBoard.new("board-refused", boards: 2)
        let second = open.notebook.pageIDs[1]
        // A tile under the first board that does not say where it is.
        try await open.space.breakTile(under: BoardID(page: open.board), of: open.id)
        open.notebook.windowChanged(to: [open.board, second])
        try await waitUntil { if case .unreadable = open.notebook.state(of: open.board) { true } else { false } }
        try await waitUntil { open.notebook.state(of: second)?.content != nil }
        open.notebook.inkChanged(on: second, Ink(strokes: [line(at: 0, 0)]))
        await open.notebook.flush()
        #expect(!open.notebook.isDirty)
        #expect(try await open.space.loadBoard(BoardID(page: open.board)).refused != nil)
    }
}

extension SpaceStore {
    fileprivate func breakTile(under board: BoardID, of whiteboard: NotebookID) throws {
        let tile = UUID()
        try space.commit(scope: whiteboard.raw) { sets throws(SpaceFault) in
            sets.kind(tile, SpaceStore.Kind.tile)
            sets.place(tile, under: board.raw)
        }
    }
}

@Suite("Whiteboard: in the library") @MainActor
struct WhiteboardLibraryTests {
    private func library(_ name: String) throws -> (Scratch, Library) {
        let scratch = try Scratch(name)
        return (scratch, Library(store: try LibraryStore(base: scratch.root)))
    }

    /// A line at home on the first board of the whiteboard at `path`.
    private func write(_ library: Library, _ path: String) async throws -> StrokeID {
        guard case .opened(let notebook) = await library.checkout(path, schedule: fast) else { throw LibraryError.itemNotFound(path) }
        let board = notebook.pageIDs[0]
        notebook.windowChanged(to: [board])
        try await waitUntil { notebook.state(of: board)?.content != nil }
        let stroke = line(at: -60, 0)
        notebook.inkChanged(on: board, Ink(strokes: [stroke]))
        #expect(await notebook.close() == .clean)
        library.release(path)
        return stroke.id
    }

    @Test("A whiteboard is made, listed as one, opened, trashed and brought back")
    func aWhiteboardLives() async throws {
        let (_, library) = try library("library-board")
        let made = try await library.store.createWhiteboard(named: "Ideas", in: "", ground: .grid)
        #expect(made.document == .whiteboard && made.kind == .notebook)
        let notebook = try await library.store.createNotebook(named: "Notes", in: "")
        #expect(notebook.document == .notebook)
        let stroke = try await write(library, made.relativePath)
        let entry = try await library.trash(at: made.relativePath)
        let back = try await library.store.recover(entry)
        #expect(back.document == .whiteboard)
        let id = try #require(back.notebookID)
        let index = try await library.store.space.loadWhiteboard(id)
        #expect(index.boards.map(\.ground) == [.grid])
        #expect(try await library.store.space.loadBoard(index.boards[0].id).tiles.values.joined().map(\.id) == [stroke])
    }

    @Test("A duplicate has boards and strokes of its own, and the first keeps its ink")
    func aDuplicateSharesNothing() async throws {
        let (_, library) = try library("library-board-copy")
        let made = try await library.store.createWhiteboard(named: "Ideas", in: "")
        let stroke = try await write(library, made.relativePath)
        let copy = try await library.duplicateNotebook(at: made.relativePath)
        #expect(copy.name == "Ideas copy" && copy.document == .whiteboard)
        let space = library.store.space
        let first = try await space.loadWhiteboard(try #require(made.notebookID)), second = try await space.loadWhiteboard(try #require(copy.notebookID))
        #expect(Set(first.boards.map(\.id)).isDisjoint(with: second.boards.map(\.id)))
        let kept = try await space.loadBoard(first.boards[0].id).tiles.values.joined().map(\.id)
        let copied = try await space.loadBoard(second.boards[0].id).tiles.values.joined().map(\.id)
        #expect(kept == [stroke])
        #expect(copied.count == 1 && copied != kept)
        // And the copy going for good takes nothing of the first's.
        try await library.store.deletePermanently(try await library.trash(at: copy.relativePath))
        #expect(try await space.loadBoard(first.boards[0].id).tiles.values.joined().map(\.id) == [stroke])
    }

    @Test("A cover shows the board where it was left, and another place once it is left there")
    func theCoverFollowsTheCamera() async throws {
        let (_, library) = try library("library-board-cover")
        let made = try await library.store.createWhiteboard(named: "Ideas", in: "")
        _ = try await write(library, made.relativePath)
        let id = try #require(made.notebookID)
        let here = try #require(await library.cover(of: made, setting: .light, themeIsDark: false))
        #expect(here.height == 480 && here.width == 360)
        #expect(await library.cover(of: made, setting: .light, themeIsDark: false) === here)
        let board = try await library.store.space.loadWhiteboard(id).boards[0].id
        try await library.store.space.writeWhiteboardView(
            WhiteboardViewState(board: board, cameras: [board: BoardCamera(centre: CGPoint(x: 9_000, y: 0), zoom: 1)]), of: id
        )
        let there = try #require(await library.cover(of: made, setting: .light, themeIsDark: false))
        #expect(darkest(here) < 60 && darkest(there) > 200)
    }

    private func darkest(_ image: CGImage) -> UInt8 {
        guard let data = image.dataProvider?.data as Data? else { return 0 }
        return stride(from: 0, to: data.count, by: 4).map { data[$0] }.min() ?? 0
    }
}

@Suite("Whiteboard: what else goes on a board") @MainActor
struct WhiteboardLayerTests {
    private func photo(_ size: CGSize = CGSize(width: 800, height: 600)) -> Data {
        UIGraphicsImageRenderer(size: size).image { context in
            UIColor.red.setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }.pngData()!
    }

    @Test("A photo and a link go in the middle of the screen, are drawn a picture each, are saved, and come back")
    func layersAreKept() async throws {
        let open = try await OpenBoard.new("board-layers", boards: 2)
        try await open.load([open.board])
        let notebook = open.notebook
        notebook.cameraSettled(on: open.board, BoardCamera(centre: CGPoint(x: -20_000, y: 45_000), zoom: 0.5))
        try await notebook.importImage(photo(), on: open.board)
        try notebook.addLinkLayer(on: open.board, rect: PageRect(x: -50_000, y: -300, width: 160, height: 44), target: .internalPage(notebook.pageIDs[1]))
        let layers = try #require(notebook.state(of: open.board)?.content?.layers)
        let middle = layers[0].placement.apply(x: 0.5, y: 0.5)
        #expect(abs(middle.x + 20_000) < 1 && abs(middle.y - 45_000) < 1)
        await notebook.rerenderComposite(of: open.board)?.value
        let composite = try #require(notebook.state(of: open.board)?.content?.composite)
        #expect(composite.raised.map(\.layer) == layers.map(\.id) && composite.raised.allSatisfy { $0.raised == RaisedPicture.beneath })
        #expect(composite.raised.allSatisfy { max($0.image.width, $0.image.height) <= 2_800 })
        // One that did not change is not drawn again.
        #expect(notebook.moveRectLayer(on: open.board, layer: layers[1].id, to: PagePoint(x: -49_000, y: -300)) == .accepted)
        await notebook.rerenderComposite(of: open.board)?.value
        let after = try #require(notebook.state(of: open.board)?.content?.composite)
        #expect(after.raised[0].image === composite.raised[0].image && after.raised[1].image !== composite.raised[1].image)
        let moving = try #require(await notebook.movingLayers(on: open.board, [layers[0].id]))
        #expect(moving.map(\.layer) == [layers[0].id] && moving[0].image === after.raised[0].image)

        await notebook.flush()
        #expect(!notebook.isDirty)
        let again = try await open.reopened()
        again.windowChanged(to: [open.board])
        try await waitUntil { again.state(of: open.board)?.content != nil }
        #expect(again.state(of: open.board)?.content?.layers == notebook.state(of: open.board)?.content?.layers)
        #expect(again.state(of: open.board)?.content?.composite?.raised.count == 2)
    }

    @Test("A layer stays on the board, and an undo of one takes it off")
    func aLayerStaysOn() async throws {
        let open = try await OpenBoard.new("board-layer-edge")
        try await open.load([open.board])
        try await open.notebook.importImage(photo(), on: open.board, centredOn: PagePoint(x: 65_000, y: 0))
        let layer = try #require(open.notebook.state(of: open.board)?.content?.layers.first)
        let off = layer.moved(by: .translation(x: 1_000, y: 0))!.transform
        guard case .refused = open.notebook.transformLayer(on: open.board, layer: layer.id, to: off) else {
            Issue.record("a layer left the board")
            return
        }
        #expect(open.notebook.undo() == open.board)
        #expect(open.notebook.state(of: open.board)?.content?.layers.isEmpty == true)
        await open.notebook.flush()
        #expect(try await open.space.loadBoard(BoardID(page: open.board), of: open.id).layers.isEmpty)
    }

    @Test("A duplicate has its own layers and pictures, and its links go to its own boards")
    func aDuplicateHasItsOwn() async throws {
        let scratch = try Scratch("library-board-layers")
        let library = Library(store: try LibraryStore(base: scratch.root))
        let made = try await library.store.createWhiteboard(named: "Ideas", in: "")
        guard case .opened(let notebook) = await library.checkout(made.relativePath, schedule: fast) else { throw LibraryError.itemNotFound("Ideas") }
        let board = notebook.pageIDs[0]
        notebook.windowChanged(to: [board])
        try await waitUntil { notebook.state(of: board)?.content != nil }
        try await notebook.importImage(photo(), on: board)
        try notebook.addLinkLayer(on: board, rect: PageRect(x: 0, y: 0, width: 160, height: 44), target: .internalPage(board))
        #expect(await notebook.close() == .clean)
        library.release(made.relativePath)

        let copy = try #require(try await library.duplicateNotebook(at: made.relativePath).notebookID)
        let space = library.store.space
        let own = try await space.loadWhiteboard(copy).boards[0].id
        let layers = try await space.loadBoard(own, of: copy).layers
        let first = try await space.loadBoard(BoardID(page: board), of: made.notebookID).layers.map(\.id)
        #expect(layers.count == 2 && first.count == 2 && Set(layers.map(\.id)).isDisjoint(with: first))
        guard case .link(let link) = layers[1].payload else { Issue.record("the link is gone"); return }
        #expect(link.target == .internalPage(own.page))
    }
}
