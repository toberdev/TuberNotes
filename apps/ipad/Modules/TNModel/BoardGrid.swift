import CoreGraphics
import Foundation
import TNCore

/// How far a board goes. Board space has its origin in the middle, y down,
/// in the points a page is measured in.
package enum BoardExtent {
    /// 65,536 points either side of the middle, 91 US Letter pages of
    /// height. The ink engine and the shaders place ink in 32-bit floats,
    /// which are within 1/128 point out to here and are not beyond it.
    package static let halfEdge: Double = 65_536

    /// Whether a point is on the board, whose four edges are all part of it.
    package static func contains(_ point: CGPoint) -> Bool {
        abs(point.x) <= halfEdge && abs(point.y) <= halfEdge
    }
}

/// One square of a board's ink, counted from the board's middle: the cell
/// right of it and below it is 0, 0, and the one left of that is -1, 0.
package struct TileCell: Hashable, Sendable {
    package let column: Int32
    package let row: Int32

    package init(column: Int32, row: Int32) {
        TNPrecondition.require(BoardGrid.cells.contains(column) && BoardGrid.cells.contains(row), "no cell of a board is at \(column), \(row)")
        self.column = column
        self.row = row
    }
}

/// The squares a board's ink is filed in. The edge is a constant of the
/// format: a stroke filed by another would be under a tile no reader of it
/// looks in.
package enum BoardGrid {
    package static let tileEdge: Double = 1_024

    /// The columns there are, and the rows.
    package static let cells: ClosedRange<Int32> = -64...63

    /// The one tile a stroke is filed under: where its first sample is on
    /// the board. An erase leaves a stroke its samples, so only a move takes
    /// it home to another tile.
    package static func home(of stroke: InkStroke) -> TileCell {
        cell(at: stroke.samples[0].point.applying(stroke.transform.affine))
    }

    /// The cell a point of the board is in. A cell has its top and left
    /// edges, and its bottom and right ones are the next cell's; the last
    /// column and row have the board's edge too, where there is no next.
    package static func cell(at point: CGPoint) -> TileCell {
        TNPrecondition.require(BoardExtent.contains(point), "\(point) is off the board")
        func index(_ place: Double) -> Int32 { min(Int32((place / tileEdge).rounded(.down)), cells.upperBound) }
        return TileCell(column: index(point.x), row: index(point.y))
    }

    /// The part of the board a cell covers.
    package static func rect(of cell: TileCell) -> CGRect {
        CGRect(x: Double(cell.column) * tileEdge, y: Double(cell.row) * tileEdge, width: tileEdge, height: tileEdge)
    }
}

/// A tile's identity: derived from its board and its cell, and never
/// minted, so two iPads that write in one empty cell name one tile. There is
/// no other way to make one.
package struct TileID: Hashable, Sendable, CustomStringConvertible {
    package let raw: UUID
    package var description: String { raw.uuidString }

    package init(of cell: TileCell, on board: BoardID) {
        raw = InkEngine.tileID(board: board.raw, column: cell.column, row: cell.row)
    }
}

extension TileCell: Codable {
    private enum CodingKeys: String, CodingKey { case column, row }

    package init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        func index(_ key: CodingKeys) throws -> Int32 {
            let index = try container.decode(Int32.self, forKey: key)
            guard BoardGrid.cells.contains(index) else {
                throw DecodingError.dataCorruptedError(forKey: key, in: container, debugDescription: "no cell of a board is at \(index)")
            }
            return index
        }
        self.init(column: try index(.column), row: try index(.row))
    }
}
