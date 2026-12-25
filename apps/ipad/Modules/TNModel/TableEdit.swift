import CoreGraphics
import Foundation

/// What a person does to a table's rows and columns, by their identities.
package enum TableEdit: Sendable, Equatable {
    /// A new one with nothing in it, to be at this place among them.
    case addRow(at: Int)
    case addColumn(at: Int)
    /// With all that is in it.
    case delete(TablePart)
    /// To this place among the rows or the columns there will be.
    case move(TablePart, to: Int)
    /// A row's height or a column's width, in the table's own points.
    case size(TablePart, Double)
    /// As small as what is in it needs.
    case fit(TablePart)
    case align(TableColumnID, TextAlignment)
    case color(TablePart, RGBA8?)
    case header(Bool)
    /// The columns narrower, all by one part, until the table is inside its
    /// page.
    case fitPage
}

/// What an edit leaves of a table and of the page's ink.
package struct EditedTable: Sendable {
    /// Nil when its last row or its last column was deleted.
    package let layer: Layer?
    package let ink: Ink
}

extension Layer {
    /// The table after `edit`, with the page's ink. What is in a cell goes with
    /// it (`Ink.settled(on:)`); what was in one that is deleted is gone. Nil for
    /// an edit that changes nothing or that the table can't take.
    package func edited(_ edit: TableEdit, _ ink: Ink, on page: PageGeometry) -> EditedTable? {
        guard let table, !locked else { return nil }
        var next: Layer?
        switch edit {
        case .addRow(let at):
            guard (0...table.rows.count).contains(at), table.rows.count < TableLayer.mostRows else { return nil }
            // As tall as the one above it, but a header.
            let above = at > (table.hasHeader ? 1 : 0) ? table.rows[at - 1] : nil
            let height = above.map { max($0.height, TableLayer.headerHeight) } ?? TableLayer.rowHeight
            var rows = table.rows
            rows.insert(TableLayer.Row(height: min(height, 2 * TableLayer.rowHeight)), at: at)
            next = with(table.with(rows: rows))
        case .addColumn(let at):
            guard (0...table.columns.count).contains(at), table.columns.count < TableLayer.mostColumns else { return nil }
            let beside = table.columns[max(at - 1, 0)].width
            let room = room(on: page).map { $0 - table.width } ?? beside
            var columns = table.columns
            columns.insert(TableLayer.Column(width: min(beside, max(room, min(beside, TableLayer.narrowest)))), at: at)
            next = with(table.with(columns: columns))
        case .delete(let part):
            guard holds(part) else { return nil }
            let kept = Ink(strokes: ink.strokes.filter { stroke in
                guard let hold = stroke.hold, hold.layer == id, let cell = hold.cell else { return true }
                return switch part {
                case .row(let row): cell.row != row
                case .column(let column): cell.column != column
                }
            })
            switch part {
            case .row(let row):
                guard table.rows.count > 1 else { return EditedTable(layer: nil, ink: kept) }
                next = with(table.with(rows: table.rows.filter { $0.id != row }))
            case .column(let column):
                guard table.columns.count > 1 else { return EditedTable(layer: nil, ink: kept) }
                next = with(table.with(
                    columns: table.columns.filter { $0.id != column },
                    rows: table.rows.map { $0.with(words: $0.words.filter { $0.key != column }) }
                ))
            }
            return next.map { EditedTable(layer: $0, ink: kept.settled(on: [$0], of: $0.id)) }
        case .move(.row(let row), let to):
            next = Self.moved(table.rows, table.index(of: row), to: to).map { with(table.with(rows: $0)) }
        case .move(.column(let column), let to):
            next = Self.moved(table.columns, table.index(of: column), to: to).map { with(table.with(columns: $0)) }
        case .size(let part, let size): next = sized(part, size)
        case .fit(let part): next = sized(part, fitting(part, ink))
        case .align(let column, let alignment):
            next = table.index(of: column).map { with(table.with(columns: table.columns.replacing($0, with: table.columns[$0].with(alignment: alignment)))) }
        case .color(.row(let row), let color):
            next = table.index(of: row).map { with(table.with(rows: table.rows.replacing($0, with: table.rows[$0].with(color: .some(color))))) }
        case .color(.column(let column), let color):
            next = table.index(of: column).map { with(table.with(columns: table.columns.replacing($0, with: table.columns[$0].with(color: .some(color))))) }
        case .header(let isOn): next = with(table.with(hasHeader: isOn))
        case .fitPage: next = fitted(to: page)
        }
        guard let next, next != self, (try? next.validated()) != nil else { return nil }
        return EditedTable(layer: next, ink: ink.settled(on: [next], of: id))
    }

    package func holds(_ part: TablePart) -> Bool {
        switch part {
        case .row(let row): table?.index(of: row) != nil
        case .column(let column): table?.index(of: column) != nil
        }
    }

    private static func moved<Item>(_ items: [Item], _ from: Int?, to: Int) -> [Item]? {
        guard let from, items.indices.contains(to), from != to else { return nil }
        var items = items
        items.insert(items.remove(at: from), at: to)
        return items
    }

    private func sized(_ part: TablePart, _ size: Double) -> Layer? {
        guard let table, size.isFinite else { return nil }
        switch part {
        case .row(let row):
            guard let at = table.index(of: row) else { return nil }
            let height = min(max(size, table.least(ofRow: at)), TableLayer.heights.upperBound)
            return with(table.with(rows: table.rows.replacing(at, with: table.rows[at].with(height: height))))
        case .column(let column):
            guard let at = table.index(of: column) else { return nil }
            let width = min(max(size, TableLayer.widths.lowerBound), TableLayer.widths.upperBound)
            // Words wrap to the new width, and a row they no longer fit in is
            // taller.
            return with(table.with(columns: table.columns.replacing(at, with: table.columns[at].with(width: width))).makingRoom())
        }
    }

    /// How large a row or a column has to be for what is typed and written in
    /// it.
    private func fitting(_ part: TablePart, _ ink: Ink) -> Double {
        guard let table, let places = TablePlaces(self) else { return 0 }
        let written = ink.strokes.lazy.compactMap { stroke -> CGRect? in
            guard let hold = stroke.hold, hold.layer == id, let cell = hold.cell else { return nil }
            switch part {
            case .row(let row): guard cell.row == row else { return nil }
            case .column(let column): guard cell.column == column else { return nil }
            }
            return places.extent(of: stroke, in: cell)
        }.reduce(CGRect.null) { $0.union($1) }
        switch part {
        case .row(let row):
            let words = table.index(of: row).map(table.least) ?? 0
            return max(words, written.isNull ? 0 : written.maxY + TableLayer.margin.height, TableLayer.headerHeight)
        case .column(let column):
            guard let at = table.index(of: column) else { return 0 }
            let words = table.rows.indices.compactMap { table.text($0, at) }.reduce(0.0) { widest, text in
                max(widest, Double(TextTypesetting.size(of: text, width: TableLayer.widths.upperBound).width.rounded(.up)) + 1)
            }
            return max(words == 0 ? 0 : words + 2 * TableLayer.margin.width, written.isNull ? 0 : written.maxX + TableLayer.margin.width, TableLayer.narrowest)
        }
    }

    /// How wide the table can be, in its own points, from where it is to the
    /// edge of its page. Nil on a board, which has none, and for one that is
    /// turned on its side.
    private func room(on page: PageGeometry) -> Double? {
        let affine = transform.affine
        guard !page.isBoard, affine.a > 0.9 * tableScale else { return nil }
        return (page.width - TableLook.pageMargin - affine.tx) / tableScale
    }

    /// Whether some of it is past a side of its page and narrower columns would
    /// bring it back.
    package func isWider(than page: PageGeometry) -> Bool {
        guard let places = TablePlaces(self), room(on: page) != nil else { return false }
        return places.bounds.minX < -0.5 || places.bounds.maxX > page.width + 0.5
    }

    private func fitted(to page: PageGeometry) -> Layer? {
        guard let table, isWider(than: page) else { return nil }
        let wide = page.width - 2 * TableLook.pageMargin, scale = tableScale
        let part = min(1, wide / scale / table.width)
        let columns = table.columns.map { $0.with(width: max($0.width * part, TableLayer.widths.lowerBound)) }
        let narrower = table.with(columns: columns).makingRoom()
        let left = min(max(transform.tx, TableLook.pageMargin), max(TableLook.pageMargin, page.width - TableLook.pageMargin - narrower.width * scale))
        return with(narrower, at: PageSpaceTransform(a: transform.a, b: transform.b, c: transform.c, d: transform.d, tx: left, ty: transform.ty))
    }

    /// The table with the rows `written` is in as tall as that needs: a line
    /// more under writing that came to a row's foot. Nil when there is room.
    package func makingRoom(for written: Set<StrokeID>, _ ink: Ink) -> Layer? {
        guard let table, !locked, let places = TablePlaces(self) else { return nil }
        // A line is as tall on the page however large the table is.
        let line = TableLook.line / tableScale, foot = min(TableLook.foot / tableScale, TableLook.foot)
        var heights: [Int: Double] = [:]
        for stroke in ink.strokes where written.contains(stroke.id) {
            guard let hold = stroke.hold, hold.layer == id, let cell = hold.cell, let at = places.at(cell), let extent = places.extent(of: stroke, in: cell) else { continue }
            guard extent.maxY > table.rows[at.row].height - foot else { continue }
            heights[at.row] = max(heights[at.row] ?? 0, extent.maxY + line)
        }
        guard !heights.isEmpty else { return nil }
        let rows = table.rows.enumerated().map { n, row in heights[n].map { row.with(height: min(max(row.height, $0), TableLayer.heights.upperBound)) } ?? row }
        let next = with(table.with(rows: rows))
        return next == self ? nil : next
    }
}

extension Ink {
    /// `settled(on:)` for what is in one table alone, among the layers given.
    fileprivate func settled(on layers: [Layer], of table: LayerID) -> Ink {
        guard strokes.contains(where: { $0.hold?.layer == table }) else { return self }
        let own = Ink(strokes: strokes.filter { $0.hold?.layer == table }).settled(on: layers)
        var next = own.strokes[...]
        return Ink(strokes: strokes.map { $0.hold?.layer == table ? next.removeFirst() : $0 })
    }
}

extension TablePlaces {
    /// Where the ink of `stroke` is in the points of a cell; nil with none
    /// left.
    func extent(of stroke: InkStroke, in cell: TableCell) -> CGRect? {
        guard let at = at(cell) else { return nil }
        let inverse = toPage(at.row, at.column).inverted()
        let box = (stroke.pagePoints + (stroke.outerRing ?? [])).reduce(CGRect.null) { $0.union(CGRect(origin: $1.applying(inverse), size: .zero)) }
        guard !box.isNull else { return nil }
        let wide = stroke.halfWidth * InkStroke.scale(of: inverse)
        return box.insetBy(dx: -wide, dy: -wide)
    }
}

/// How a table looks, in one place for the renderer and the canvas. The
/// numbers are in the table's own points.
package enum TableLook {
    package static let radius = 10.0
    package static let line = 34.0
    /// How near the foot of its row writing comes before the row is taller.
    package static let foot = 10.0
    /// From the edge of a page to a table made or fitted to it.
    package static let pageMargin = 32.0

    /// The colors a row or a column may have.
    package static let colors = [
        NamedColor(name: "Gray", color: RGBA8(red: 0xE8, green: 0xEA, blue: 0xEE, alpha: 0xFF)),
        NamedColor(name: "Yellow", color: RGBA8(red: 0xFD, green: 0xF1, blue: 0xC2, alpha: 0xFF)),
        NamedColor(name: "Green", color: RGBA8(red: 0xDB, green: 0xF0, blue: 0xE3, alpha: 0xFF)),
        NamedColor(name: "Blue", color: RGBA8(red: 0xDA, green: 0xE8, blue: 0xF7, alpha: 0xFF)),
        NamedColor(name: "Pink", color: RGBA8(red: 0xFB, green: 0xDD, blue: 0xE0, alpha: 0xFF)),
        NamedColor(name: "Purple", color: RGBA8(red: 0xE9, green: 0xE1, blue: 0xF9, alpha: 0xFF)),
    ]

    /// The line between two cells.
    package static func line(on page: PageAppearance) -> RGBA8 {
        page.isDark ? Theme.mix(page.paper, toward: .white, 0.24) : RGBA8(red: 0xD3, green: 0xD6, blue: 0xDB, alpha: 0xFF)
    }

    /// What the cell at `row` and `column` is filled with, over the page's own
    /// paper; nil for nothing. A row's color goes over its column's.
    package static func fill(of table: TableLayer, _ row: Int, _ column: Int, on page: PageAppearance) -> RGBA8? {
        let isHeader = table.hasHeader && row == 0
        guard let color = table.rows[row].color ?? table.columns[column].color else {
            guard isHeader else { return nil }
            return page.isDark ? Theme.mix(page.paper, toward: .white, 0.08) : RGBA8(red: 0xF3, green: 0xF4, blue: 0xF6, alpha: 0xFF)
        }
        let shown = shown(color, on: page)
        guard isHeader, table.rows[row].color == nil else { return shown }
        return Theme.mix(shown, toward: page.isDark ? .white : .black, 0.06)
    }

    /// `color` as `page` draws it: on a dark page, dark enough that ink reads
    /// on it as it does on the page.
    package static func shown(_ color: RGBA8, on page: PageAppearance) -> RGBA8 {
        page.isDark ? Theme.mix(color, toward: .black, 0.72) : color
    }
}
