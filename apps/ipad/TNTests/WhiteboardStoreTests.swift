import CoreGraphics
import Foundation
import Testing
@testable import TNFormat
@testable import TNModel

/// A whiteboard in a space of its own, and the ink a notebook would hold
/// for it: each stroke filed by the grid, as custody files it.
private struct Board {
    let scratch: Scratch
    let store: SpaceStore
    let index: WhiteboardIndex
    var board: BoardID { index.boards[0].id }

    static func new(_ name: String) async throws -> Board {
        let scratch = try Scratch(name)
        let store = try SpaceStore(base: scratch.root)
        let index = WhiteboardIndex.new(id: NotebookID(), firstBoard: BoardID(), createdAt: Date(timeIntervalSince1970: 1_800_000_000.25))
        try await store.createWhiteboard(index)
        return Board(scratch: scratch, store: store, index: index)
    }

    /// The writes that make these cells hold the strokes at home in them.
    func writes(_ strokes: [InkStroke], in cells: [TileCell]) -> [TileWrite] {
        cells.map { cell in
            TileWrite(board: board, cell: cell, ink: InkEngine.encode(Ink(strokes: strokes.filter { BoardGrid.home(of: $0) == cell })))
        }
    }

    func tile(_ cell: TileCell) -> TileID { TileID(of: cell, on: board) }

    /// The ink a store opened on the same file reads in a cell.
    func reopened(_ cell: TileCell) async throws -> [InkStroke] {
        try Ink(data: try await SpaceStore(base: scratch.root).loadTile(tile(cell))).strokes
    }
}

private func line(at x: Double, _ y: Double) -> InkStroke {
    TestInk.line(from: CGPoint(x: x, y: y), to: CGPoint(x: x + 120, y: y + 10))
}

private let middle = TileCell(column: 0, row: 0)
private let left = TileCell(column: -1, row: 0)
private let corner = TileCell(column: -64, row: 63)

@Suite("Format: a whiteboard in the space")
struct WhiteboardStoreTests {
    @Test("A new whiteboard is one blank board, and its root says it is no notebook")
    func aNewWhiteboard() async throws {
        let made = try await Board.new("whiteboard-new")
        let store = try SpaceStore(base: made.scratch.root)
        #expect(try await store.loadWhiteboard(made.index.id) == made.index)
        #expect(made.index.boards.map(\.ground) == [.blank])
        #expect(try await store.loadTiles(of: made.board) == BoardTiles(cells: [], refused: [:]))

        let notebook = Fixture.index(pages: 1)
        try await store.createNotebook(notebook)
        #expect(try await store.document(made.index.id) == .whiteboard)
        #expect(try await store.document(notebook.notebookID) == .notebook)
        #expect(try await store.document(NotebookID()) == nil)
        await #expect(throws: FormatFault.noPackage) { try await store.load(made.index.id) }
        await #expect(throws: FormatFault.noPackage) { try await store.loadWhiteboard(notebook.notebookID) }
        await #expect(throws: FormatFault.noPackage) { try await store.saveWhiteboard(made.index.with(id: notebook.notebookID), tiles: []) }
        // One identity names one document, whichever kind it is.
        await #expect(throws: FormatFault.self) { try await store.createWhiteboard(made.index.with(id: notebook.notebookID)) }
        await #expect(throws: FormatFault.self) { try await store.createNotebook(Fixture.index(pages: 1, notebookID: made.index.id)) }

        try await store.dropNotebook(made.index.id)
        #expect(try await store.document(made.index.id) == nil)
        #expect(try await store.document(notebook.notebookID) == .notebook)
    }

    @Test("Boards keep their order and their grounds through adding, moving, deleting and undoing, and a save of nothing new is no patch")
    func boardsKeepTheirOrder() async throws {
        let made = try await Board.new("whiteboard-boards")
        let stroke = line(at: 100, 100)
        _ = try await made.store.saveWhiteboard(made.index, tiles: made.writes([stroke], in: [middle]))
        let dotted = BoardRecord(id: BoardID(), ground: .dotted), grid = BoardRecord(id: BoardID(), ground: .grid)
        let first = made.index.boards[0]
        for boards in [[first, dotted, grid], [grid, first, dotted], [grid, dotted], [BoardRecord(id: grid.id, ground: .dotted), dotted, first]] {
            let index = made.index.with(boards: boards)
            _ = try await made.store.saveWhiteboard(index, tiles: [])
            #expect(try await SpaceStore(base: made.scratch.root).loadWhiteboard(index.id) == index)
            let patches = try await made.store.patches(of: index.id)
            _ = try await made.store.saveWhiteboard(index, tiles: [])
            #expect(try await made.store.patches(of: index.id) == patches)
        }
        #expect(try await made.reopened(middle) == [stroke], "a board deleted and brought back has its ink")
        await #expect(throws: FormatFault.whiteboardInvalid(.noBoards)) { try await made.store.saveWhiteboard(made.index.with(boards: []), tiles: []) }
    }

    @Test("Tiles read back from a fresh store; one is made with its first stroke and stays when its last is gone")
    func tilesReadBack() async throws {
        let made = try await Board.new("whiteboard-tiles")
        let far = InkStroke.drawn(TestInk.pen(), through: [CGPoint(x: -65_536, y: 65_535), CGPoint(x: -65_500, y: 65_500)])
        let strokes = [line(at: 100, 100), line(at: -900, 40), TestInk.erased(line(at: 300, 600), along: [CGPoint(x: 340, y: 590), CGPoint(x: 340, y: 620)], radius: 4), far]
        let empty = TileCell(column: 5, row: -5)
        let report = try await made.store.saveWhiteboard(made.index, tiles: made.writes(strokes, in: [middle, left, corner, empty]))
        #expect(report.refusals.isEmpty && report.committed.count == 4)
        let fresh = try SpaceStore(base: made.scratch.root)
        #expect(try await fresh.loadTiles(of: made.board) == BoardTiles(cells: [middle, left, corner], refused: [:]))
        #expect(try await made.reopened(middle) == [strokes[0], strokes[2]])
        #expect(try await made.reopened(left) == [strokes[1]])
        #expect(try await made.reopened(corner) == [far])
        #expect(try await made.reopened(empty).isEmpty)

        let patches = try await made.store.patches(of: made.index.id)
        _ = try await made.store.saveWhiteboard(made.index, tiles: made.writes(strokes, in: [middle, left, corner, empty]))
        #expect(try await made.store.patches(of: made.index.id) == patches, "the same ink again sets nothing")

        _ = try await made.store.saveWhiteboard(made.index, tiles: made.writes([], in: [left]))
        #expect(try await made.reopened(left).isEmpty)
        #expect(try await made.store.loadTiles(of: made.board).cells.contains(left))
    }

    @Test("A stroke moved to another tile reads back alive under it, and its undo brings it home", arguments: [[middle, left], [left, middle]])
    func aMovedStrokeLives(order: [TileCell]) async throws {
        let made = try await Board.new("whiteboard-move")
        let stroke = line(at: 100, 100), stays = line(at: 500, 500)
        let moved = try #require(stroke.transformed(by: CGAffineTransform(translationX: -400, y: 0)))
        for (strokes, inMiddle, inLeft) in [([stroke, stays], [stroke, stays], []), ([moved, stays], [stays], [moved]), ([stroke, stays], [stroke, stays], [])] {
            let report = try await made.store.saveWhiteboard(made.index, tiles: made.writes(strokes, in: order))
            #expect(report.refusals.isEmpty)
            #expect(try await made.reopened(middle) == inMiddle)
            #expect(try await made.reopened(left) == inLeft)
        }
    }

    @Test("A refused tile leaves the tile its stroke came from as it was, and the rest of the save lands")
    func aRefusedTileLeavesTheOther() async throws {
        let made = try await Board.new("whiteboard-refused")
        let stroke = line(at: 100, 100), apart = line(at: 100, 1_100)
        let below = TileCell(column: 0, row: 1)
        _ = try await made.store.saveWhiteboard(made.index, tiles: made.writes([stroke], in: [middle]))
        // The stroke went left, and what the left tile was to hold does not
        // read: nobody can say whether it was moved or erased.
        let broken = TileWrite(board: made.board, cell: left, ink: Data("not ink".utf8))
        let tiles = made.writes([apart], in: [middle, below]) + [broken]
        let report = try await made.store.saveWhiteboard(made.index, tiles: tiles)
        #expect(report.refusals == [made.tile(middle): .moved, made.tile(left): .ink])
        #expect(report.committed == [made.tile(below)])
        #expect(try await made.reopened(middle) == [stroke])
        #expect(try await made.reopened(below) == [apart])
        #expect(try await made.store.loadTiles(of: made.board).cells == [middle, below], "no object is made for a tile refused")
        // The next pass, with the ink it should have had, lands both.
        let moved = try #require(stroke.transformed(by: CGAffineTransform(translationX: -400, y: 0)))
        let again = try await made.store.saveWhiteboard(made.index, tiles: made.writes([moved], in: [middle, left]))
        #expect(again.refusals.isEmpty)
        #expect(try await made.reopened(middle).isEmpty)
        #expect(try await made.reopened(left) == [moved])
    }

    @Test("A tile that does not read is refused alone, by name, and is not written to")
    func aBadTileIsRefusedAlone() async throws {
        let made = try await Board.new("whiteboard-badtile")
        let stroke = line(at: 100, 100)
        _ = try await made.store.saveWhiteboard(made.index, tiles: made.writes([stroke, line(at: -900, 40)], in: [middle, left]))
        let (elsewhere, unnamed, broken) = (UUID(), made.tile(TileCell(column: 3, row: 3)).raw, made.tile(TileCell(column: 4, row: 4)))
        try await made.store.commitForTest(made.index.id) { sets throws(SpaceFault) in
            for tile in [elsewhere, unnamed, broken.raw] {
                sets.kind(tile, SpaceStore.Kind.tile)
                sets.place(tile, under: made.board.raw)
            }
            // The left cell, said by a tile that is not the left cell's.
            sets.set(elsewhere, SpaceStore.Field.tile, try SpaceStore.body(left))
            sets.set(broken.raw, SpaceStore.Field.tile, Data(#"{"column":400,"row":4}"#.utf8))
            // Ink in the left tile that no engine reads.
            let bad = UUID()
            sets.kind(bad, "stroke")
            sets.place(bad, under: made.tile(left).raw)
            sets.set(bad, "stroke", Data([9, 9, 9]))
        }
        let fresh = try SpaceStore(base: made.scratch.root)
        let tiles = try await fresh.loadTiles(of: made.board)
        #expect(tiles.cells == [middle, left])
        #expect(Set(tiles.refused.keys) == [elsewhere, unnamed, broken.raw])
        #expect(tiles.refused[unnamed] == .missingKey("tile"))
        #expect("\(tiles.refused[broken.raw]!)".contains("no cell of a board is at 400"))
        #expect("\(tiles.refused[elsewhere]!)".contains("another's cell"))
        await #expect(throws: FormatFault.space(.ink)) { try await fresh.loadTile(made.tile(left)) }
        #expect(try await made.reopened(middle) == [stroke], "the rest of the board reads")
        await #expect(throws: FormatFault.self) {
            try await fresh.saveWhiteboard(made.index, tiles: [TileWrite(board: made.board, cell: TileCell(column: 4, row: 4), ink: InkEngine.encode(Ink()))])
        }
    }

    @Test("A bad board record refuses the whiteboard by name, and a write no whiteboard has is refused whole")
    func badRecordsAndWrites() async throws {
        let made = try await Board.new("whiteboard-badboard")
        let stray = TileWrite(board: BoardID(), cell: middle, ink: InkEngine.encode(Ink()))
        await #expect(throws: FormatFault.invalidWrite("board \(stray.board) is not in the whiteboard")) { try await made.store.saveWhiteboard(made.index, tiles: [stray]) }
        let twice = made.writes([], in: [middle, middle])
        await #expect(throws: FormatFault.invalidWrite("tile \(made.tile(middle)) written twice in one save")) { try await made.store.saveWhiteboard(made.index, tiles: twice) }
        await #expect(throws: FormatFault.noPackage) { try await made.store.loadTiles(of: stray.board) }

        for (record, said) in [
            (Data(#"{"id":"\#(made.board)","paper":{"kind":"lined"}}"#.utf8), "board ground lined is not one this build writes"),
            (try Codecs.encode(BoardRecord(id: BoardID())), "holds the record of"),
        ] {
            try await made.store.commitForTest(made.index.id) { sets throws(SpaceFault) in sets.set(made.board.raw, SpaceStore.Field.board, record) }
            let fault = await #expect(throws: FormatFault.self) { try await made.store.loadWhiteboard(made.index.id) }
            #expect(fault?.description.contains(said) == true)
        }
    }

    @Test("The view keeps the board showing and each board's camera, and one that does not read is no view")
    func viewStates() async throws {
        let made = try await Board.new("whiteboard-view")
        #expect(await made.store.readWhiteboardView(of: made.index.id) == nil)
        let view = WhiteboardViewState(board: made.board, cameras: [
            made.board: BoardCamera(centre: CGPoint(x: -1_024.5, y: 65_536), zoom: 0.1), BoardID(): .home,
        ])
        try await made.store.writeWhiteboardView(view, of: made.index.id)
        #expect(try await SpaceStore(base: made.scratch.root).readWhiteboardView(of: made.index.id) == view)

        let key = "view/\(made.index.id)"
        let camera = #"{"centre":{"x":0,"y":0},"zoom":1}"#
        for (json, reads) in [
            (#"{"board":"\#(made.board)","cameras":{"\#(made.board)":\#(camera)}}"#, true),
            (#"{"board":"\#(made.board)","cameras":{"\#(made.board)":{"centre":{"x":70000,"y":0},"zoom":1}}}"#, false),
            (#"{"board":"\#(made.board)","cameras":{"board one":\#(camera)}}"#, false),
            (#"{"board":"\#(made.board)"}"#, false),
            (#"{"currentPageID":"\#(made.board)"}"#, false),
        ] {
            try await made.store.setLocalForTest(key, Data(json.utf8))
            #expect((await made.store.readWhiteboardView(of: made.index.id) != nil) == reads, "\(json)")
        }
        try await made.store.writeWhiteboardView(view, of: made.index.id)
        try await made.store.dropNotebook(made.index.id)
        #expect(await made.store.readWhiteboardView(of: made.index.id) == nil)
    }
}

private extension WhiteboardIndex {
    func with(id: NotebookID) -> WhiteboardIndex { WhiteboardIndex(id: id, createdAt: createdAt, boards: boards) }
}
