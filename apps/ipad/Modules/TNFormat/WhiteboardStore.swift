import Foundation
import TNModel

/// One tile of a save: all its ink after it, as the engine encodes it
/// (`InkEngine.encode`).
package struct TileWrite: Sendable, Equatable {
    package let board: BoardID
    package let cell: TileCell
    package let ink: Data

    package init(board: BoardID, cell: TileCell, ink: Data) {
        self.board = board
        self.cell = cell
        self.ink = ink
    }

    package var tile: TileID { TileID(of: cell, on: board) }
}

package struct WhiteboardSaveReport: Sendable, Equatable {
    /// Tiles whose ink the space now holds as it was written.
    package let committed: Set<TileID>
    /// Tiles left as they were, and why. `.moved` is a tile whose own ink is
    /// good, waiting for one a stroke moved to or from.
    package let refusals: [TileID: SpaceFault]
    /// The same for the ink on sticky notes and in tables, by what it is under.
    package var notes: [UUID: SpaceFault] = [:]
}

/// What a board has ink in, read without the ink.
package struct BoardTiles: Sendable, Equatable {
    package let cells: Set<TileCell>
    /// Tiles that do not say where they are, or say a cell that is not the
    /// one their identity comes from. Nothing is written to one of these.
    package let refused: [UUID: FormatFault]
}

/// Whiteboards in the library's space (`Docs/Format.md`, *What the app's
/// objects are*). A scope each, as a notebook's is, and dropped by the same
/// `dropNotebook`.
extension SpaceStore {
    /// What `id` names, or `nil` when the space holds no document by it.
    package func document(_ id: NotebookID) throws(FormatFault) -> DocumentKind? {
        try root(of: id).flatMap { DocumentKind(rawValue: $0.kind) }
    }

    /// A new whiteboard, its boards empty: one patch in its own scope.
    package func createWhiteboard(_ index: WhiteboardIndex) throws(FormatFault) {
        let index = try Self.validated(index)
        guard try root(of: index.id) == nil else { throw .invalidWrite("document \(index.id) exists") }
        do {
            try space.commit(scope: index.id.raw) { sets throws(SpaceFault) in
                sets.kind(index.id.raw, Kind.whiteboard)
                try Self.boardSets(index, held: [], into: &sets)
            }
        } catch {
            throw .space(error)
        }
    }

    /// The whiteboard and its boards in order. Reads no tile.
    package func loadWhiteboard(_ id: NotebookID) throws(FormatFault) -> WhiteboardIndex {
        let nodes = try nodes(under: id.raw)
        guard let top = nodes.first, top.kind == Kind.whiteboard else { throw .noPackage }
        guard let createdAt = Self.decodeDate(top.fields[Field.created]) else { throw .missingKey(Field.created) }
        let appearance = try Self.decodeAppearance(top.fields[Field.appearance])
        var boards: [BoardRecord] = [], tags: [PageID: [TagID: TagMark]] = [:]
        for node in nodes.dropFirst() where node.kind == Kind.board {
            guard let body = node.fields[Field.board] else { throw .missingKey(Field.board) }
            var record = try Codecs.decodeStrict(BoardRecord.self, from: body)
            record.name = node.fields[Field.name].map { String(decoding: $0, as: UTF8.self) }
            guard record.id.raw == node.id else { throw .corruptJSON("board \(node.id) holds the record of \(record.id)") }
            boards.append(record)
            tags[record.id.page] = Self.marks(on: node)
        }
        return try Self.validated(WhiteboardIndex(id: id, createdAt: createdAt, boards: boards, tags: PageTags(tags), appearance: appearance))
    }

    /// The tiles `board` has. A tile that does not read is refused alone.
    package func loadTiles(of board: BoardID) throws(FormatFault) -> BoardTiles {
        var cells = Set<TileCell>()
        var refused: [UUID: FormatFault] = [:]
        let nodes = try nodes(under: board.raw)
        guard nodes.first?.kind == Kind.board else { throw .noPackage }
        for node in nodes.dropFirst() where node.kind == Kind.tile {
            do throws(FormatFault) {
                cells.insert(try Self.cell(of: node, on: board))
            } catch {
                refused[node.id] = error
            }
        }
        return BoardTiles(cells: cells, refused: refused)
    }

    /// One tile's ink as the engine's bytes: that of no strokes when the
    /// board has no such tile.
    package func loadTile(_ tile: TileID) throws(FormatFault) -> Data {
        do { return try space.inkBytes(of: tile) } catch { throw .space(error) }
    }

    /// The whiteboard's boards as `index` has them, and the tiles given, as
    /// one patch. Only what changed is written. The tiles are one diff, so a
    /// stroke that moved between two of them lives, and a tile refused is
    /// left as it was with every tile a stroke moved between it and; the
    /// rest commit together (`Docs/Contract.md`, *One save*). `layers` are
    /// the boards whose layers changed, planned as a page's are.
    package func saveWhiteboard(_ index: WhiteboardIndex, tiles: [TileWrite]) throws(FormatFault) -> WhiteboardSaveReport {
        try saveWhiteboard(index, tiles: tiles, layers: [])
    }

    package func saveWhiteboard(
        _ index: WhiteboardIndex, tiles: [TileWrite], layers: [PagePlan], asides: [PageID: Data] = [:]
    ) throws(FormatFault) -> WhiteboardSaveReport {
        let index = try Self.validated(index)
        let asides = asides.isEmpty ? [] : try plan(asides: asides, in: index.notebook)
        let boards = try nodes(under: index.id.raw, includingDead: true)
        guard boards.first?.kind == Kind.whiteboard else { throw .noPackage }
        let named = Set(index.boards.map(\.id))
        var written = Set<TileID>()
        // The tiles the space has no object for yet.
        var new: [TileWrite] = []
        for write in tiles {
            guard named.contains(write.board) else { throw .invalidWrite("board \(write.board) is not in the whiteboard") }
            guard written.insert(write.tile).inserted else { throw .invalidWrite("tile \(write.tile) written twice in one save") }
            guard let held = try nodes(under: write.tile.raw, includingDead: true, depth: 0).first else {
                new.append(write)
                continue
            }
            guard held.kind == Kind.tile, try Self.cell(of: held, on: write.board) == write.cell else {
                throw .invalidWrite("tile \(write.tile) is not one this build reads")
            }
        }
        // A tile is made with its first stroke, never empty.
        let nothing = InkEngine.encode(Ink())
        let notes = layers.flatMap(\.heldInk)
        var refused: [UUID: SpaceFault] = [:]
        do {
            try space.commit(scope: index.id.raw) { sets throws(SpaceFault) in
                try Self.boardSets(index, held: boards, into: &sets)
                refused = try sets.putInk(tiles.map { ($0.tile.raw, $0.ink) } + notes)
                for write in new where refused[write.tile.raw] == nil && write.ink != nothing {
                    sets.kind(write.tile.raw, Kind.tile)
                    sets.place(write.tile.raw, under: write.board.raw)
                    sets.set(write.tile.raw, Field.tile, try Self.body(write.cell))
                }
                for plan in layers { try Self.layerSets(plan, into: &sets) }
                try Self.asideSets(asides, into: &sets)
            }
        } catch {
            throw .space(error)
        }
        let refusals = Dictionary(uniqueKeysWithValues: tiles.compactMap { tile in refused[tile.tile.raw].map { (tile.tile, $0) } })
        return WhiteboardSaveReport(
            committed: written.subtracting(refusals.keys), refusals: refusals,
            notes: Dictionary(uniqueKeysWithValues: notes.compactMap { note in refused[note.under].map { (note.under, $0) } })
        )
    }

    /// This device's view of the whiteboard, under the key a notebook's is
    /// kept under. `nil` when there is none or it does not read.
    package func readWhiteboardView(of id: NotebookID) -> WhiteboardViewState? { localView(of: id) }

    package func writeWhiteboardView(_ view: WhiteboardViewState, of id: NotebookID) throws(FormatFault) {
        try setLocalView(view, of: id)
    }

    // MARK: Objects

    private static func validated(_ index: WhiteboardIndex) throws(FormatFault) -> WhiteboardIndex {
        do { return try index.validated() } catch { throw .whiteboardInvalid(error) }
    }

    private func nodes(under object: UUID, includingDead dead: Bool = false, depth: UInt32 = 1) throws(FormatFault) -> [SpaceNode] {
        do { return try space.tree(object, includingDead: dead, depth: depth) } catch { throw .space(error) }
    }

    /// The cell a tile of `board` says it is, if that is what its identity
    /// says.
    private static func cell(of tile: SpaceNode, on board: BoardID) throws(FormatFault) -> TileCell {
        guard let body = tile.fields[Field.tile] else { throw .missingKey(Field.tile) }
        let cell = try Codecs.decodeStrict(TileCell.self, from: body)
        guard TileID(of: cell, on: board).raw == tile.id else {
            throw .corruptJSON("tile \(tile.id) says it is at \(cell.column), \(cell.row), which is another's cell")
        }
        return cell
    }

    /// The sets that make the space's boards the index's: a new one is made,
    /// a deleted one dies and an undone delete lives again, its tiles still
    /// under it, a record that changed is set, and the order is mended with
    /// as few moves as it allows.
    private static func boardSets(_ index: WhiteboardIndex, held: [SpaceNode], into sets: inout SpaceSets) throws(SpaceFault) {
        let scope = index.id.raw
        let created = encode(index.createdAt)
        if held.first?.fields[Field.created] != created { sets.set(scope, Field.created, created) }
        let appearance = encode(index.appearance)
        if held.first?.fields[Field.appearance] != appearance { sets.set(scope, Field.appearance, appearance) }
        var boards: [UUID: SpaceNode] = [:]
        for node in held.dropFirst() where node.kind == Kind.board { boards[node.id] = node }
        for record in index.boards {
            let node = boards.removeValue(forKey: record.id.raw)
            if node == nil { sets.kind(record.id.raw, Kind.board) }
            if node?.alive == false { sets.alive(record.id.raw, true) }
            let body = try Self.body(record)
            if node?.fields[Field.board] != body { sets.set(record.id.raw, Field.board, body) }
            let name = record.name.map { Data($0.utf8) }
            if node?.fields[Field.name] != name { sets.set(record.id.raw, Field.name, name) }
            try tagSets(index.tags[record.id.page], on: record.id.raw, held: node, into: &sets)
        }
        for (id, node) in boards.sorted(by: { $0.key.uuidString < $1.key.uuidString }) where node.alive {
            sets.alive(id, false)
        }
        try sets.reorder(index.boards.map(\.id.raw), under: scope)
    }
}
