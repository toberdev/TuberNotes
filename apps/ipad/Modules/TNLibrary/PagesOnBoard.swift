import CoreGraphics
import Foundation
import TNModel

/// How the pages of a notebook are set out on a whiteboard.
package enum PagesLayout: String, Sendable, Hashable, CaseIterable {
    case row, grid, column
}

/// Where every page of a notebook goes when it becomes a whiteboard
/// (`Docs/Contract.md`, *A notebook becomes a whiteboard as a copy*).
package struct PagesOnBoard: Sendable, Equatable {
    /// Which pages are on the board, counted from the notebook's first.
    package let pages: Range<Int>
    /// The corner at the top left of each of them, on the board.
    package let corners: [CGPoint]
    /// Where the board opens.
    package let camera: BoardCamera

    /// Between two pages, side by side or one over the other: room to write
    /// in, and to pull an arrow across.
    package static let gap = 96.0
    /// The most pages on one board. A PDF's pages have a picture each, and past
    /// this many they are drawn too coarsely to read.
    package static let mostPages = 50
    /// The longest a row or a column gets, a little short of the board's edges.
    static let longest = 2 * BoardExtent.halfEdge - 8_192

    /// How many boards `sizes` pages go on. What the dialog says, and what is
    /// made.
    package static func boards(for sizes: [CGSize], as layout: PagesLayout) -> [PagesOnBoard] {
        var boards: [PagesOnBoard] = [], first = 0
        while first < sizes.count {
            var count = 0, length = 0.0
            while first + count < sizes.count, count < mostPages {
                let size = sizes[first + count]
                // In a grid no row and no column can reach the edge.
                if layout != .grid { length += (layout == .row ? size.width : size.height) + (count == 0 ? 0 : gap) }
                guard count == 0 || length <= longest else { break }
                count += 1
            }
            boards.append(PagesOnBoard(sizes: Array(sizes[first..<(first + count)]), from: first, as: layout))
            first += count
        }
        return boards
    }

    private init(sizes: [CGSize], from first: Int, as layout: PagesLayout) {
        let across = switch layout {
        case .row: sizes.count
        case .grid: Self.columns(for: sizes)
        case .column: 1
        }
        let rows = stride(from: 0, to: sizes.count, by: across).map { $0..<min($0 + across, sizes.count) }
        let widths = (0..<across).map { column in rows.compactMap { $0.count > column ? sizes[$0.lowerBound + column].width : nil }.max() ?? 0 }
        let heights = rows.map { row in sizes[row].map(\.height).max() ?? 0 }
        let whole = CGSize(
            width: widths.reduce(0, +) + Self.gap * Double(across - 1), height: heights.reduce(0, +) + Self.gap * Double(rows.count - 1)
        )
        var corners: [CGPoint] = [], y = -whole.height / 2
        for (row, height) in zip(rows, heights) {
            var x = -whole.width / 2
            for column in 0..<row.count {
                corners.append(CGPoint(x: x.rounded(), y: y.rounded()))
                x += widths[column] + Self.gap
            }
            y += height + Self.gap
        }
        pages = first..<(first + sizes.count)
        self.corners = corners
        camera = Self.camera(over: whole, first: CGRect(origin: corners[0], size: sizes[0]))
    }

    /// As many columns as make the whole of it nearest a screen's shape.
    private static func columns(for sizes: [CGSize]) -> Int {
        let width = (sizes.map(\.width).max() ?? 1) + gap, height = (sizes.map(\.height).max() ?? 1) + gap
        func miss(_ columns: Int) -> Double {
            let rows = (Double(sizes.count) / Double(columns)).rounded(.up)
            return abs(log(Double(columns) * width / (rows * height) / (4.0 / 3)))
        }
        return (1...sizes.count).min { miss($0) < miss($1) } ?? 1
    }

    /// All of it, while a page can still be told from another; else the first
    /// pages, at a size their headings can be read at.
    private static func camera(over whole: CGSize, first: CGRect) -> BoardCamera {
        // The square both ways of holding an iPad have room for.
        let room = 760.0, fit = min(room / max(whole.width, 1), room / max(whole.height, 1), 1)
        guard fit < 0.25 else { return BoardCamera(centre: .zero, zoom: fit) }
        let zoom = 0.45, reach = room / 2 / zoom
        func along(_ start: Double, _ length: Double) -> Double { length <= 2 * reach ? 0 : start + reach }
        return BoardCamera(centre: CGPoint(x: along(first.minX, whole.width), y: along(first.minY, whole.height)), zoom: zoom)
    }
}
