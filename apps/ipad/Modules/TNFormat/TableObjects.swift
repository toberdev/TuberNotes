import Foundation
import TNModel

/// A table's rows, columns and cells as objects under its layer
/// (`Docs/Format.md`): each its own, so that two iPads' changes to one table
/// meet without either losing one.
extension SpaceStore {
    /// A table as the space has it, dead objects too.
    struct HeldTable {
        fileprivate var rows: [SpaceNode] = []
        fileprivate var columns: [SpaceNode] = []
        /// By their own identity, which says which row and column each is of.
        fileprivate var cells: [UUID: SpaceNode] = [:]

        static let none = HeldTable()

        private init() {}

        init(_ nodes: [SpaceNode]) {
            for node in nodes.dropFirst() {
                switch node.kind {
                case Kind.row: rows.append(node)
                case Kind.column: columns.append(node)
                case Kind.cell: cells[node.id] = node
                default: break
                }
            }
        }
    }

    func heldTable(_ layer: UUID) throws(FormatFault) -> HeldTable {
        do { return HeldTable(try space.tree(layer, includingDead: true, depth: 2)) } catch { throw .space(error) }
    }

    /// The rows and columns of the table `layer`, with what is typed in them.
    /// Nil for one that has none of either left, which is no table.
    static func table(_ held: HeldTable, of layer: LayerID) throws(FormatFault) -> TableLayer? {
        func body<Body: Codable>(_ type: Body.Type, _ node: SpaceNode, _ field: String) throws(FormatFault) -> Body {
            guard let data = node.fields[field] else { throw .missingKey(field) }
            return try Codecs.decodeStrict(type, from: data)
        }
        var columns: [TableLayer.Column] = [], rows: [TableLayer.Row] = []
        for node in held.columns where node.alive { columns.append(try body(TableFiles.Column.self, node, Field.column).column(node.id)) }
        for node in held.rows where node.alive {
            var words: [TableColumnID: CellWords] = [:]
            for column in columns {
                guard let cell = held.cells[TableCell(row: TableRowID(raw: node.id), column: column.id).raw], cell.alive, let typed = cell.fields[Field.words] else { continue }
                words[column.id] = try Codecs.decodeStrict(CellWords.self, from: typed)
            }
            rows.append(try body(TableFiles.Row.self, node, Field.row).row(node.id, words: words))
        }
        return columns.isEmpty || rows.isEmpty ? nil : TableLayer(columns: columns, rows: rows)
    }

    /// The cells the space has of `table`, which are the ones that can hold
    /// ink.
    static func cells(of table: TableLayer, in held: HeldTable) -> [TableCell] {
        table.rows.flatMap { row in table.columns.map { TableCell(row: row.id, column: $0.id) } }.filter { held.cells[$0.raw] != nil }
    }

    /// The sets that make a table's objects `table`'s: what is no longer in it
    /// is dead with all that is in that, and an undone delete lives again.
    static func tableSets(_ table: TableLayer, of layer: LayerID, held: HeldTable, into sets: inout SpaceSets) throws(SpaceFault) {
        let columns = Dictionary(uniqueKeysWithValues: held.columns.map { ($0.id, $0) }), rows = Dictionary(uniqueKeysWithValues: held.rows.map { ($0.id, $0) })
        for column in table.columns {
            try put(column.id.raw, Kind.column, Field.column, body(TableFiles.Column(column)), over: columns[column.id.raw], into: &sets)
        }
        for row in table.rows {
            try put(row.id.raw, Kind.row, Field.row, body(TableFiles.Row(row)), over: rows[row.id.raw], into: &sets)
            for column in table.columns {
                let cell = TableCell(row: row.id, column: column.id), node = held.cells[cell.raw]
                let words = try row.words[column.id].map { words throws(SpaceFault) in try body(words) }
                guard node?.fields[Field.words] != words else { continue }
                if node == nil { try cellSets(cell, into: &sets) }
                sets.set(cell.raw, Field.words, words)
            }
        }
        let wanted = Set(table.columns.map(\.id.raw) + table.rows.map(\.id.raw))
        for node in held.columns + held.rows where node.alive && !wanted.contains(node.id) { sets.alive(node.id, false) }
        try sets.reorder(table.columns.map(\.id.raw), under: layer.raw)
        try sets.reorder(table.rows.map(\.id.raw), under: layer.raw)
    }

    private static func put(_ id: UUID, _ kind: String, _ field: String, _ body: Data, over node: SpaceNode?, into sets: inout SpaceSets) throws(SpaceFault) {
        if node == nil { sets.kind(id, kind) }
        if node?.alive == false { sets.alive(id, true) }
        if node?.fields[field] != body { sets.set(id, field, body) }
    }

    /// A cell, made with the first thing that is put in it.
    static func cellSets(_ cell: TableCell, into sets: inout SpaceSets) throws(SpaceFault) {
        sets.kind(cell.raw, Kind.cell)
        sets.place(cell.raw, under: cell.row.raw)
        sets.set(cell.raw, Field.cell, try body(TableFiles.Cell(column: cell.column)))
    }

    /// The cells ink is put in that the space has no object for yet, but for
    /// those `table` makes with their words.
    static func inkCells(_ cells: [TableCell], of table: TableLayer?, held: HeldTable, into sets: inout SpaceSets) throws(SpaceFault) {
        for cell in cells where held.cells[cell.raw] == nil {
            guard table?.rows.first(where: { $0.id == cell.row })?.words[cell.column] == nil else { continue }
            try cellSets(cell, into: &sets)
        }
    }
}
