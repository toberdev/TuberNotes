import Foundation
import TNModel

/// One whiteboard in the library's space, as the notebook that has it open
/// is handed it: `NotebookStore`'s other half. The notebook holds a board as
/// one page (`Docs/Contract.md`, *A board is held as a page with no edges*),
/// and here that page's ink is filed by tile.
package actor WhiteboardPackage: PackageStoring {
    private let space: SpaceStore
    private let id: NotebookID

    /// Each open board's ink by tile as the space holds it, so a save writes
    /// the tiles that changed and no other. The strokes are the notebook's
    /// own, shared, never copies. Owner: this package, for as long as the
    /// whiteboard is checked out. Set by a load and by what a save committed.
    private var held: [BoardID: [TileCell: [InkStroke]]] = [:]
    /// Saves begun, and whether one is out: a board read while one was is
    /// older than what the save says of it.
    private var saves: UInt64 = 0
    private var isSaving = false

    package init(space: SpaceStore, whiteboardID: NotebookID) {
        self.space = space
        self.id = whiteboardID
    }

    package func load() async throws(FormatFault) -> LoadedNotebook {
        LoadedNotebook(index: try await space.loadWhiteboard(id).notebook, pageFaults: [:])
    }

    /// The board's ink, whole. A board with a tile that does not read is
    /// refused and nothing is written to it.
    package func loadPage(_ page: PageID) async throws(FormatFault) -> PageBytes {
        let began = saves, wasSaving = isSaving
        let read = try await space.loadBoard(BoardID(page: page), of: id)
        if let refused = read.refused {
            return PageBytes(
                file: .empty(pageID: page), inkArchive: nil, layers: [], faults: [.inkArchiveUndecodable(refused)]
            )
        }
        if held[BoardID(page: page)] == nil || (saves == began && !wasSaving) { held[BoardID(page: page)] = read.tiles }
        // Tiles have no order among them, so the ink is put back in the one
        // it was made in. Strokes of one time, as a copy's once were, keep the
        // order their tile has them in.
        let tiles = read.tiles.sorted { ($0.key.row, $0.key.column) < ($1.key.row, $1.key.column) }
        let strokes = Ink(strokes: tiles.flatMap(\.value)).inOrder.strokes
        return PageBytes(
            file: PageFile(pageID: page, hasInk: !strokes.isEmpty || !read.held.isEmpty, layers: read.named),
            inkArchive: nil, layers: read.layers, faults: read.faults, ink: Ink(strokes: strokes), held: read.held, tasks: read.tasks
        )
    }

    /// The boards' ink as one patch: each stroke in its home tile, and every
    /// tile whose strokes are not the ones it had, so a stroke moved out of
    /// one brings both. A tile refused leaves its board to be saved again.
    package func save(_ batch: SaveBatch) async throws(FormatFault) -> SaveReport {
        saves += 1
        isSaving = true
        defer { isSaving = false }
        var filed: [BoardID: [TileCell: [InkStroke]]] = [:]
        var writes: [TileWrite] = []
        var refusals: [PageID: PageRefusal] = [:]
        var layers: [SpaceStore.PagePlan] = []
        for page in batch.pages {
            switch try await space.layerPlan(page, of: id) {
            case .success(let plan): layers.append(plan)
            case .failure(let refusal):
                refusals[page.pageID] = refusal
                continue
            }
            guard case .strokes(let ink) = page.ink else { continue }
            let board = BoardID(page: page.pageID)
            if held[board] == nil {
                // A board never read is one the space may not have yet.
                let read = try await space.loadBoard(board, of: id)
                if let refused = read.refused { throw .invalidWrite("board \(board) does not read: \(refused)") }
                held[board] = read.tiles
            }
            let tiles = Dictionary(grouping: ink.strokes, by: BoardGrid.home(of:))
            filed[board] = tiles
            let before = held[board] ?? [:]
            for cell in Set(tiles.keys).union(before.keys) where tiles[cell] ?? [] != before[cell] ?? [] {
                writes.append(TileWrite(board: board, cell: cell, ink: InkEngine.encode(Ink(strokes: tiles[cell] ?? []))))
            }
        }
        let report = try await space.saveWhiteboard(WhiteboardIndex(batch.index), tiles: writes, layers: layers, asides: batch.asides)
        for write in writes {
            if let fault = report.refusals[write.tile] {
                refusals[write.board.page] = .encodeFailed("tile \(write.cell.column), \(write.cell.row): \(fault)")
            } else {
                held[write.board]?[write.cell] = filed[write.board]?[write.cell]
            }
        }
        for page in batch.pages {
            guard let (holder, fault) = page.held.keys.lazy.compactMap({ holder in report.notes[holder.raw].map { (holder, $0) } }).first else { continue }
            refusals[page.pageID] = .encodeFailed("the ink on \(holder): \(fault)")
        }
        return SaveReport(
            committed: Set(batch.pages.map(\.pageID)).subtracting(refusals.keys), refusals: refusals,
            indexWritten: true, omitted: [], indexWithheld: false
        )
    }

    package func loadAside(of page: PageID) async throws(FormatFault) -> Data? { try await space.loadAside(of: page) }

    package func readView() async -> ViewState? {
        await space.readWhiteboardView(of: id).map { view in
            ViewState(
                currentPageID: view.board.page,
                cameras: Dictionary(uniqueKeysWithValues: view.cameras.map { ($0.key.page, $0.value) })
            )
        }
    }

    package func readReading() async -> Bool { await space.isReading(id) }
    package func writeReading(_ isReading: Bool) async throws(FormatFault) { try await space.setReading(isReading, id) }

    package func writeView(_ view: ViewState) async throws(FormatFault) {
        try await space.writeWhiteboardView(
            WhiteboardViewState(
                board: BoardID(page: view.currentPageID),
                cameras: Dictionary(uniqueKeysWithValues: view.cameras.map { (BoardID(page: $0.key), $0.value) })
            ),
            of: id
        )
    }

    package nonisolated func writeAsset(_ data: Data, _ ref: AssetRef) async throws(FormatFault) { try await space.writeAsset(data, ref, of: id) }
    package nonisolated func readAsset(_ ref: AssetRef) async throws(FormatFault) -> Data { try await space.readAsset(ref, of: id) }
    package nonisolated func spud(named name: String) async throws(DocumentCopyFault) -> Data? { try await SpudFile.data(of: id, named: name, from: space) }
}

/// What is on a board: its ink by tile, or why a tile of it does not read,
/// and its layers.
package struct BoardInk: Sendable, Equatable {
    package let tiles: [TileCell: [InkStroke]]
    package let refused: String?
    package var named: [LayerID] = []
    package var layers: [Layer] = []
    package var held: [InkHolder: Data] = [:]
    package var tasks: [PageTask] = []
    package var faults: [PageFault] = []
}

extension SpaceStore {
    /// All of a board, read in one turn, so no save falls between two
    /// tiles. A board the space does not hold has nothing on it. A stroke
    /// filed in a tile that is not its home is where it lies: the next save
    /// of the board takes it home. Without the whiteboard it is on, its ink
    /// alone.
    package func loadBoard(_ board: BoardID, of whiteboard: NotebookID? = nil) throws(FormatFault) -> BoardInk {
        let found: BoardTiles
        do { found = try loadTiles(of: board) } catch .noPackage { return BoardInk(tiles: [:], refused: nil) } catch { throw error }
        if let (tile, fault) = found.refused.min(by: { $0.key.uuidString < $1.key.uuidString }) {
            return BoardInk(tiles: [:], refused: "tile \(tile): \(fault)")
        }
        var tiles: [TileCell: [InkStroke]] = [:]
        for cell in found.cells {
            switch InkEngine.decode(try loadTile(TileID(of: cell, on: board))) {
            case .success(let ink): tiles[cell] = ink.strokes
            case .failure(let fault): return BoardInk(tiles: [:], refused: "tile \(cell.column), \(cell.row): \(fault.rawValue)")
            }
        }
        var read = BoardInk(tiles: tiles, refused: nil)
        if let whiteboard {
            let nodes: [SpaceNode]
            do { nodes = try space.tree(board.raw, depth: 1) } catch { throw .space(error) }
            (read.named, read.layers) = layers(in: nodes, of: whiteboard, &read.faults)
            read.held = heldInk(on: read.layers, &read.faults)
            read.tasks = nodes.first.map(Self.tasks(on:)) ?? []
        }
        return read
    }

    /// A board's layers and tasks as they should be after a save, checked as a
    /// page's are. The ink off its notes is its tiles' and is no part of this.
    package func layerPlan(_ write: PageWrite, of whiteboard: NotebookID) throws(FormatFault) -> Result<PagePlan, PageRefusal> {
        let file = PageFile(pageID: write.pageID, hasInk: false, layers: write.file.layers)
        return try plan(PageWrite(file: file, ink: .unchanged, layerFiles: write.layerFiles, held: write.held, tables: write.tables, tasks: write.tasks), of: whiteboard)
    }
}
