import CoreGraphics
import Foundation
import TNCore

/// A table (`Docs/Contract.md`, *A table holds what is in its cells*): rows
/// and columns in points of its own, that the layer's transform puts on the
/// page. What is typed in it is here; what is written in it is the page's ink,
/// which names the cell (`InkHold`).
package struct TableLayer: Sendable, Equatable {
    package struct Column: Sendable, Equatable {
        package let id: TableColumnID
        package let width: Double
        package let alignment: TextAlignment
        package let color: RGBA8?

        package init(id: TableColumnID = TableColumnID(), width: Double, alignment: TextAlignment = .leading, color: RGBA8? = nil) {
            self.id = id
            self.width = width
            self.alignment = alignment
            self.color = color
        }

        package func with(id: TableColumnID? = nil, width: Double? = nil, alignment: TextAlignment? = nil, color: RGBA8?? = nil) -> Column {
            Column(id: id ?? self.id, width: width ?? self.width, alignment: alignment ?? self.alignment, color: color ?? self.color)
        }
    }

    package struct Row: Sendable, Equatable {
        package let id: TableRowID
        package let height: Double
        package let color: RGBA8?
        /// What is typed in its cells, by their column. None is empty.
        package let words: [TableColumnID: CellWords]

        package init(id: TableRowID = TableRowID(), height: Double, color: RGBA8? = nil, words: [TableColumnID: CellWords] = [:]) {
            self.id = id
            self.height = height
            self.color = color
            self.words = words
        }

        package func with(id: TableRowID? = nil, height: Double? = nil, color: RGBA8?? = nil, words: [TableColumnID: CellWords]? = nil) -> Row {
            Row(id: id ?? self.id, height: height ?? self.height, color: color ?? self.color, words: words ?? self.words)
        }
    }

    package let columns: [Column]
    package let rows: [Row]
    /// Whether the first row is a header.
    package let hasHeader: Bool

    package init(columns: [Column], rows: [Row], hasHeader: Bool = false) {
        self.columns = columns
        self.rows = rows
        self.hasHeader = hasHeader
    }

    package func with(columns: [Column]? = nil, rows: [Row]? = nil, hasHeader: Bool? = nil) -> TableLayer {
        TableLayer(columns: columns ?? self.columns, rows: rows ?? self.rows, hasHeader: hasHeader ?? self.hasHeader)
    }

    package var width: Double { columns.reduce(0) { $0 + $1.width } }
    package var height: Double { rows.reduce(0) { $0 + $1.height } }
    package var size: CGSize { CGSize(width: width, height: height) }

    /// How narrow and how wide a column may be, and a row short and tall.
    package static let widths = 24.0...4096
    package static let heights = 24.0...8192
    /// The most there can be of each. Two iPads' tables that meet may have
    /// more between them, so it is no rule of what a table is: only of what
    /// adds to one.
    package static let mostColumns = 40
    package static let mostRows = 400

    package var isValid: Bool {
        !columns.isEmpty && !rows.isEmpty
            && Set(columns.map(\.id)).count == columns.count && Set(rows.map(\.id)).count == rows.count
            && columns.allSatisfy { Self.widths.contains($0.width) && $0.color?.alpha ?? 0xFF == 0xFF }
            && rows.allSatisfy { row in
                Self.heights.contains(row.height) && row.color?.alpha ?? 0xFF == 0xFF
                    && row.words.allSatisfy { column, words in words.isValid && columns.contains { $0.id == column } }
            }
    }

    /// Whether anything is typed in it.
    package var isTyped: Bool { rows.contains { !$0.words.isEmpty } }

    /// What is typed in it, a cell after another; nil when nothing is.
    package var typed: String? {
        let words = rows.flatMap { row in columns.compactMap { row.words[$0.id]?.string } }
        return words.isEmpty ? nil : words.joined(separator: " ")
    }

    // MARK: A new one

    package static let headerHeight = 44.0
    package static let rowHeight = 64.0
    package static let columnWidth = 160.0
    /// As narrow as a new column is made for want of room.
    package static let narrowest = 60.0

    /// `rows` by `columns` with a header, in `room` across.
    package static func new(rows: Int, columns: Int, room: Double) -> TableLayer {
        let width = min(max((room / Double(columns)).rounded(.down), narrowest), columnWidth)
        return TableLayer(
            columns: (0..<columns).map { _ in Column(width: width) },
            rows: (0..<rows).map { Row(height: $0 == 0 && rows > 1 ? headerHeight : rowHeight) }, hasHeader: rows > 1
        )
    }

    /// The same table of rows and columns of its own: a copy's.
    package func copied() -> TableLayer {
        let ids = Dictionary(uniqueKeysWithValues: columns.map { ($0.id, TableColumnID()) })
        return with(
            columns: columns.map { $0.with(id: ids[$0.id]!) },
            rows: rows.map { $0.with(id: TableRowID(), words: Dictionary(uniqueKeysWithValues: $0.words.map { (ids[$0]!, $1) })) }
        )
    }

    // MARK: Cells

    package func index(of row: TableRowID) -> Int? { rows.firstIndex { $0.id == row } }
    package func index(of column: TableColumnID) -> Int? { columns.firstIndex { $0.id == column } }

    /// Every cell, a row after another.
    package var cells: [TableCell] { rows.flatMap { row in columns.map { TableCell(row: row.id, column: $0.id) } } }

    package func cell(_ row: Int, _ column: Int) -> TableCell { TableCell(row: rows[row].id, column: columns[column].id) }

    /// From a cell's edges to its words.
    package static let margin = CGSize(width: 14, height: 12)

    /// Where words go in a cell `width` across.
    package static func column(in width: Double) -> PageRect {
        PageRect(x: margin.width, y: margin.height, width: max(width - 2 * margin.width, 8), height: 1)
    }

    /// The words in the cell at `row` and `column`, their rect in the cell's
    /// own points; nil when there are none.
    package func text(_ row: Int, _ column: Int) -> TextLayer? {
        rows[row].words[columns[column].id].map { words in
            let text = words.text(in: columns[column])
            let height = max(Double(TextTypesetting.size(of: text, width: text.rect.width).height), 1)
            return text.with(rect: PageRect(x: text.rect.x, y: text.rect.y, width: text.rect.width, height: height))
        }
    }

    /// The same table with `words` in a cell, and its row as tall as it needs.
    package func holding(_ words: CellWords?, in cell: TableCell) -> TableLayer? {
        guard let at = index(of: cell.row), index(of: cell.column) != nil else { return nil }
        var held = rows[at].words
        held[cell.column] = words
        return with(rows: rows.replacing(at, with: rows[at].with(words: held))).makingRoom(at)
    }

    /// The same table with nothing typed in `cell`, its rows as they are: how
    /// it is drawn while that is typed in.
    package func without(_ cell: TableCell) -> TableLayer {
        with(rows: rows.map { $0.id == cell.row ? $0.with(words: $0.words.filter { $0.key != cell.column }) : $0 })
    }

    /// The least height the row at `at` can be for what is typed in it.
    package func least(ofRow at: Int) -> Double {
        columns.indices.reduce(Self.heights.lowerBound) { least, column in
            guard let text = text(at, column) else { return least }
            return max(least, text.rect.height + 2 * Self.margin.height)
        }
    }

    /// As tall in the row at `at` as its words need, or in every row.
    package func makingRoom(_ at: Int? = nil) -> TableLayer {
        with(rows: rows.enumerated().map { n, row in
            guard at == nil || at == n, !row.words.isEmpty else { return row }
            let least = min(least(ofRow: n), Self.heights.upperBound)
            return row.height < least ? row.with(height: least) : row
        })
    }
}

/// What is typed in one cell. How it is set is its column's to say.
package struct CellWords: Sendable, Equatable {
    package let runs: [TextRun]
    /// As a text layer's.
    package let paragraphs: [TextParagraph]

    /// Nil for no words at all, which a cell keeps nothing for.
    package init?(runs: [TextRun], paragraphs: [TextParagraph] = []) {
        guard !runs.allSatisfy(\.string.isEmpty) else { return nil }
        self.runs = runs
        self.paragraphs = paragraphs.allSatisfy { $0 == .body } ? [] : paragraphs
    }

    package init?(_ text: TextLayer) {
        self.init(runs: TextRun.merging(text.runs), paragraphs: text.mode == .markdown ? [] : text.paragraphs)
    }

    package var string: String { runs.map(\.string).joined() }

    var isValid: Bool { text(in: TableLayer.Column(width: TableLayer.columnWidth)).isValid }

    /// The words where `column` sets them, their rect not yet as tall as they
    /// are.
    package func text(in column: TableLayer.Column) -> TextLayer {
        TextLayer(rect: TableLayer.column(in: column.width), runs: runs, alignment: column.alignment, paragraphs: paragraphs)
    }
}

/// A cell, by its row and its column, wherever in the table those are.
package struct TableCell: Hashable, Sendable, CustomStringConvertible {
    package let row: TableRowID
    package let column: TableColumnID

    package init(row: TableRowID, column: TableColumnID) {
        self.row = row
        self.column = column
    }

    /// Its identity: derived and never minted, so two iPads that write in one
    /// empty cell name one cell.
    package var raw: UUID { InkEngine.cellID(row: row.raw, column: column.raw) }
    package var description: String { raw.uuidString }
}

/// A row or a column.
package enum TablePart: Hashable, Sendable {
    case row(TableRowID)
    case column(TableColumnID)

    package var isRow: Bool { if case .row = self { true } else { false } }
}

/// Where a table's rows and columns begin, added up once.
package struct TablePlaces: Sendable {
    package let layer: LayerID
    package let table: TableLayer
    /// The left edge of each column and the top of each row, in the table's
    /// own points, and past the last of each the table's far edge.
    package let across: [Double]
    package let down: [Double]
    package let toPage: CGAffineTransform
    private let raised: Int64
    private let columns: [TableColumnID: Int]
    private let rows: [TableRowID: Int]

    /// Nil for a layer that is no table.
    package init?(_ layer: Layer) {
        guard let table = layer.table else { return nil }
        self.layer = layer.id
        self.table = table
        across = table.columns.reduce(into: [0]) { $0.append($0.last! + $1.width) }
        down = table.rows.reduce(into: [0]) { $0.append($0.last! + $1.height) }
        toPage = layer.transform.affine
        raised = layer.raised ?? 0
        columns = Dictionary(uniqueKeysWithValues: table.columns.enumerated().map { ($1.id, $0) })
        rows = Dictionary(uniqueKeysWithValues: table.rows.enumerated().map { ($1.id, $0) })
    }

    /// Every cell, a row after another.
    package var cells: [TableCell] { table.cells }

    /// The box round it on the page.
    package var bounds: CGRect { CGRect(x: 0, y: 0, width: across.last!, height: down.last!).applying(toPage) }

    /// The cell at `row` and `column`, in the table's own points.
    package func rect(_ row: Int, _ column: Int) -> CGRect {
        CGRect(x: across[column], y: down[row], width: across[column + 1] - across[column], height: down[row + 1] - down[row])
    }

    package func at(_ cell: TableCell) -> (row: Int, column: Int)? {
        guard let row = rows[cell.row], let column = columns[cell.column] else { return nil }
        return (row, column)
    }

    package func toPage(_ row: Int, _ column: Int) -> CGAffineTransform {
        CGAffineTransform(translationX: across[column], y: down[row]).concatenating(toPage)
    }

    /// The cell as something ink is on; nil for one that is gone.
    package func paper(of cell: TableCell) -> InkPaper? {
        at(cell).map { InkPaper(holder: InkHolder(layer: layer, cell: cell), toPage: toPage($0.row, $0.column), raised: raised) }
    }

    /// The row and the column a point of the table's own is in.
    package func index(at point: CGPoint) -> (row: Int, column: Int)? {
        guard let row = Self.slot(of: point.y, in: down), let column = Self.slot(of: point.x, in: across) else { return nil }
        return (row, column)
    }

    /// The cell at a point of the page.
    package func cell(at point: CGPoint) -> TableCell? {
        index(at: point.applying(toPage.inverted())).map { table.cell($0.row, $0.column) }
    }

    /// Which stretch between `edges` holds `place`, by halving.
    private static func slot(of place: Double, in edges: [Double]) -> Int? {
        guard place >= edges[0], place <= edges.last! else { return nil }
        var low = 0, high = edges.count - 1
        while high - low > 1 {
            let middle = (low + high) / 2
            if edges[middle] <= place { low = middle } else { high = middle }
        }
        return low
    }

    /// The cell most of `stroke`'s points are in, and the one it begins in for
    /// a tie; nil when most of it is off the table. A fill is in the one at
    /// `point`.
    func cell(taking stroke: InkStroke, from point: CGPoint) -> TableCell? {
        guard !stroke.isFill else { return cell(at: point) }
        let inverse = toPage.inverted(), width = table.columns.count
        var counts: [Int: Int] = [:], off = 0, first: Int?
        for point in stroke.pagePoints {
            guard let at = index(at: point.applying(inverse)) else {
                off += 1
                continue
            }
            let key = at.row * width + at.column
            if first == nil { first = key }
            counts[key, default: 0] += 1
        }
        let all = counts.values.reduce(0, +)
        guard let most = counts.values.max(), off <= all else { return nil }
        let key = counts[first!] == most ? first! : counts.filter { $0.value == most }.keys.min()!
        return table.cell(key / width, key % width)
    }
}

extension Layer {
    package var table: TableLayer? { if case .table(let table) = payload { table } else { nil } }

    /// The layer with another table in its place, its top left corner where it
    /// was.
    package func with(_ table: TableLayer, at transform: PageSpaceTransform? = nil) -> Layer {
        Layer(id: id, transform: transform ?? self.transform, payload: .table(table), locked: locked, raised: raised)
    }

    /// How much larger the table is on the page than its own points.
    package var tableScale: Double { sqrt(abs(transform.determinant)) }

    /// Where the box round a table is, as every other kind's transform has it.
    var tablePlacement: PageSpaceTransform? {
        table.map { PageSpaceTransform(CGAffineTransform(scaleX: $0.width, y: $0.height).concatenating(transform.affine)) }
    }

    /// The table where a hand has put the box round it. Nil for one that
    /// cannot be that size.
    package func tabled(at placement: PageSpaceTransform) -> Layer? {
        guard let table else { return nil }
        let placed = CGAffineTransform(scaleX: 1 / table.width, y: 1 / table.height).concatenating(placement.affine)
        return try? with(table, at: PageSpaceTransform(placed)).validated()
    }
}

extension Array {
    func replacing(_ index: Int, with element: Element) -> [Element] {
        var next = self
        next[index] = element
        return next
    }
}

// MARK: - Written down

/// Absent keys say what is not so, so there is one way to write each. This is
/// the whole of a table: what a copy and a saved element hold. In the space
/// its rows, its columns and its cells are objects (`TableFiles`).
extension TableLayer: Codable {
    private enum Key: String, CodingKey { case header, columns, rows }

    package init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: Key.self)
        self.init(
            columns: try values.decode([Column].self, forKey: .columns), rows: try values.decode([Row].self, forKey: .rows),
            hasHeader: try values.flag(.header)
        )
    }

    package func encode(to encoder: any Encoder) throws {
        var values = encoder.container(keyedBy: Key.self)
        if hasHeader { try values.encode(true, forKey: .header) }
        try values.encode(columns, forKey: .columns)
        try values.encode(rows, forKey: .rows)
    }
}

extension KeyedDecodingContainer {
    /// A flag that is absent when it isn't set, and refused spelled out.
    func flag(_ key: Key) throws -> Bool {
        guard let isSet = try decodeIfPresent(Bool.self, forKey: key) else { return false }
        guard isSet else { throw DecodingError.dataCorruptedError(forKey: key, in: self, debugDescription: "a flag that is off is written as none") }
        return true
    }
}

private enum TableKey: String, CodingKey { case id, width, height, alignment, color, cells, column, runs, paragraphs }

private typealias TableValues = KeyedDecodingContainer<TableKey>

extension TableLayer.Column: Codable {
    fileprivate init(id: TableColumnID, _ values: TableValues) throws {
        let alignment = try values.decodeIfPresent(TextAlignment.self, forKey: .alignment)
        guard alignment != .leading else { throw DecodingError.dataCorruptedError(forKey: .alignment, in: values, debugDescription: "leading is written as none") }
        self.init(id: id, width: try values.decode(Double.self, forKey: .width), alignment: alignment ?? .leading, color: try values.color(.color))
    }

    package init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: TableKey.self)
        try self.init(id: values.decode(TableColumnID.self, forKey: .id), values)
    }

    fileprivate func put(in values: inout KeyedEncodingContainer<TableKey>) throws {
        try values.encode(width, forKey: .width)
        if alignment != .leading { try values.encode(alignment, forKey: .alignment) }
        try values.encodeIfPresent(color?.hex, forKey: .color)
    }

    package func encode(to encoder: any Encoder) throws {
        var values = encoder.container(keyedBy: TableKey.self)
        try values.encode(id, forKey: .id)
        try put(in: &values)
    }
}

extension TableLayer.Row: Codable {
    package init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: TableKey.self)
        let cells = try values.decodeIfPresent([TypedCell].self, forKey: .cells)
        guard cells?.isEmpty != true, Set((cells ?? []).map(\.column)).count == (cells ?? []).count else {
            throw DecodingError.dataCorruptedError(forKey: .cells, in: values, debugDescription: "a row's cells are none, or one twice")
        }
        self.init(
            id: try values.decode(TableRowID.self, forKey: .id), height: try values.decode(Double.self, forKey: .height), color: try values.color(.color),
            words: Dictionary(uniqueKeysWithValues: (cells ?? []).map { ($0.column, $0.words) })
        )
    }

    package func encode(to encoder: any Encoder) throws {
        var values = encoder.container(keyedBy: TableKey.self)
        try values.encode(id, forKey: .id)
        try values.encode(height, forKey: .height)
        try values.encodeIfPresent(color?.hex, forKey: .color)
        let cells = words.map { TypedCell(column: $0, words: $1) }.sorted { $0.column.raw.uuidString < $1.column.raw.uuidString }
        if !cells.isEmpty { try values.encode(cells, forKey: .cells) }
    }

    private struct TypedCell: Codable {
        let column: TableColumnID
        let words: CellWords

        init(column: TableColumnID, words: CellWords) {
            self.column = column
            self.words = words
        }

        init(from decoder: any Decoder) throws {
            let values = try decoder.container(keyedBy: TableKey.self)
            column = try values.decode(TableColumnID.self, forKey: .column)
            words = try CellWords(from: decoder)
        }

        func encode(to encoder: any Encoder) throws {
            var values = encoder.container(keyedBy: TableKey.self)
            try values.encode(column, forKey: .column)
            try words.encode(to: encoder)
        }
    }
}

extension CellWords: Codable {
    package init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: TableKey.self)
        let paragraphs = try values.decodeIfPresent([TextParagraph].self, forKey: .paragraphs)
        guard paragraphs?.contains(where: { $0 != .body }) ?? true, let words = CellWords(runs: try values.decode([TextRun].self, forKey: .runs), paragraphs: paragraphs ?? []) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "a cell spells out what its absence says"))
        }
        self = words
    }

    package func encode(to encoder: any Encoder) throws {
        var values = encoder.container(keyedBy: TableKey.self)
        try values.encode(runs, forKey: .runs)
        if !paragraphs.isEmpty { try values.encode(paragraphs, forKey: .paragraphs) }
    }
}

/// A table's parts as the space keeps them, each an object of its own
/// (`Docs/Format.md`), whose identity says which row or column it is.
package enum TableFiles {
    /// The `table` of its layer.
    package struct Own: Codable, Sendable, Equatable {
        package let hasHeader: Bool
        private enum Key: String, CodingKey { case header }

        package init(_ table: TableLayer) { hasHeader = table.hasHeader }
        package init(from decoder: any Decoder) throws { hasHeader = try decoder.container(keyedBy: Key.self).flag(.header) }
        package func encode(to encoder: any Encoder) throws {
            var values = encoder.container(keyedBy: Key.self)
            if hasHeader { try values.encode(true, forKey: .header) }
        }
    }

    package struct Column: Codable, Sendable {
        /// Under an identity that means nothing.
        private let look: TableLayer.Column

        package init(_ column: TableLayer.Column) { look = column }
        package func column(_ id: UUID) -> TableLayer.Column { look.with(id: TableColumnID(raw: id)) }
        package init(from decoder: any Decoder) throws { look = try TableLayer.Column(id: TableColumnID(), decoder.container(keyedBy: TableKey.self)) }
        package func encode(to encoder: any Encoder) throws {
            var values = encoder.container(keyedBy: TableKey.self)
            try look.put(in: &values)
        }
    }

    package struct Row: Codable, Sendable {
        private let height: Double
        private let color: RGBA8?

        package init(_ row: TableLayer.Row) { (height, color) = (row.height, row.color) }
        package func row(_ id: UUID, words: [TableColumnID: CellWords]) -> TableLayer.Row {
            TableLayer.Row(id: TableRowID(raw: id), height: height, color: color, words: words)
        }

        package init(from decoder: any Decoder) throws {
            let values = try decoder.container(keyedBy: TableKey.self)
            height = try values.decode(Double.self, forKey: .height)
            color = try values.color(.color)
        }

        package func encode(to encoder: any Encoder) throws {
            var values = encoder.container(keyedBy: TableKey.self)
            try values.encode(height, forKey: .height)
            try values.encodeIfPresent(color?.hex, forKey: .color)
        }
    }

    package struct Cell: Codable, Sendable {
        package let column: TableColumnID
        package init(column: TableColumnID) { self.column = column }
    }
}
