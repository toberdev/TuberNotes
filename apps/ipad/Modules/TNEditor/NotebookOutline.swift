import Foundation
import TNModel

/// A page of the notebook, as its outline needs it.
package struct OutlinePage: Equatable, Sendable {
    package let id: PageID
    /// The PDF page its paper is, when it is one.
    package let place: PDFPlace?

    package init(id: PageID, place: PDFPlace?) {
        self.id = id
        self.place = place
    }
}

/// One line of the outline a person reads.
package struct OutlineRow: Identifiable, Equatable, Sendable {
    /// The entry it is in its PDF, so what a person opened stays open while
    /// pages are moved, added and deleted round it.
    package struct ID: Hashable, Sendable {
        package let asset: AssetRef
        /// Its place in the PDF's outline; -1 for the line over a PDF's
        /// entries in a notebook that has several.
        package let entry: Int
    }

    package let id: ID
    package let title: String
    /// How far in it is: 0 for the outermost, and -1 for a heading.
    package let depth: Int
    /// The page it goes to and that page's number in the notebook; nil for
    /// one the PDF sends nowhere, which only says what is under it.
    package let page: PageID?
    package let number: Int?
    package fileprivate(set) var hasInner = false
    /// Its parent's place in the rows.
    fileprivate let parent: Int?
    /// The PDF page it lands on.
    fileprivate let lands: Int?

    package var isHeading: Bool { depth < 0 }
}

/// The outline of a notebook: those of the PDFs its pages are from, in the
/// order the pages are, with every entry on the page that has its place now.
package struct NotebookOutline: Equatable, Sendable {
    package private(set) var rows: [OutlineRow] = []
    private var places: [PDFPlace?] = []
    /// For each PDF, where its entries land, in the order of its pages and
    /// then of the outline.
    private var landings: [AssetRef: [Landing]] = [:]

    private struct Landing: Equatable, Sendable {
        let source: Int
        let row: Int
    }

    package static let none = NotebookOutline(pages: [], outlines: [:])

    package var isEmpty: Bool { rows.isEmpty }

    package init(pages: [OutlinePage], outlines: [AssetRef: [PDFOutlineEntry]]) {
        // Where each PDF's pages are now: the first, when one was duplicated.
        var order: [AssetRef] = [], held: [AssetRef: [Int: Int]] = [:]
        for (index, page) in pages.enumerated() {
            guard let place = page.place, outlines[place.asset]?.isEmpty == false else { continue }
            if held[place.asset] == nil { order.append(place.asset) }
            if held[place.asset, default: [:]][place.page] == nil { held[place.asset, default: [:]][place.page] = index }
        }
        guard !order.isEmpty else { return }
        places = pages.map(\.place)
        for asset in order {
            guard let entries = outlines[asset], let held = held[asset] else { continue }
            if order.count > 1, let first = held.values.min(), let last = held.values.max() {
                rows.append(OutlineRow(
                    id: OutlineRow.ID(asset: asset, entry: -1), title: first == last ? "Page \(first + 1)" : "Pages \(first + 1)\u{2013}\(last + 1)",
                    depth: -1, page: nil, number: nil, parent: nil, lands: nil
                ))
            }
            let start = rows.count
            append(entries, of: asset, held: held, pages: pages)
            // Every entry's pages are gone, so nothing is under the heading.
            if rows.count == start, order.count > 1 { rows.removeLast() }
        }
        for (index, row) in rows.enumerated() {
            if let lands = row.lands { landings[row.id.asset, default: []].append(Landing(source: lands, row: index)) }
        }
        for asset in landings.keys { landings[asset]?.sort { ($0.source, $0.row) < ($1.source, $1.row) } }
    }

    private mutating func append(_ entries: [PDFOutlineEntry], of asset: AssetRef, held: [Int: Int], pages: [OutlinePage]) {
        let landings = Self.landings(of: entries, on: held.keys.sorted())
        // Whether anything under an entry lands somewhere, and whether
        // anything under it is a line of its own, from the last one back.
        var above: [Int?] = [], path: [(depth: Int, entry: Int)] = []
        for (index, entry) in entries.enumerated() {
            while let last = path.last, last.depth >= entry.depth { path.removeLast() }
            above.append(path.last?.entry)
            path.append((entry.depth, index))
        }
        var leads = landings.map { $0 != nil }, says = [Bool](repeating: false, count: entries.count), isLeaf = [Bool](repeating: true, count: entries.count)
        for index in entries.indices.reversed() {
            let entry = entries[index]
            // One whose pages are all gone is kept for what is under it that
            // still leads somewhere. One the PDF sends nowhere is a line of
            // words, kept when it is alone or has something under it.
            says[index] = leads[index] || (entry.page == nil && (says[index] || isLeaf[index]) && !(entry.title.isEmpty && isLeaf[index]))
            guard let parent = above[index] else { continue }
            isLeaf[parent] = false
            leads[parent] = leads[parent] || leads[index]
            says[parent] = says[parent] || says[index]
        }
        // The row each entry became, or the one it hangs from when it is not
        // a row itself: no title and no page, and its own go up a step.
        var rowOf = [Int?](repeating: nil, count: entries.count), isGone = [Bool](repeating: false, count: entries.count)
        for (index, entry) in entries.enumerated() {
            let parent = above[index].flatMap { rowOf[$0] }
            isGone[index] = above[index].map { isGone[$0] } ?? false || (entry.page != nil && !leads[index])
            guard says[index], !isGone[index] else {
                rowOf[index] = parent
                continue
            }
            let landing = landings[index], position = landing.flatMap { held[$0] }
            if entry.title.isEmpty, position == nil {
                rowOf[index] = parent
                continue
            }
            if let parent { rows[parent].hasInner = true }
            rowOf[index] = rows.count
            rows.append(OutlineRow(
                id: OutlineRow.ID(asset: asset, entry: index), title: entry.title.isEmpty ? position.map { "Page \($0 + 1)" } ?? "" : entry.title,
                depth: parent.map { rows[$0].depth + 1 } ?? 0, page: position.map { pages[$0].id }, number: position.map { $0 + 1 },
                parent: parent, lands: landing
            ))
        }
    }

    /// The PDF page each entry lands on: its own, or, when that was deleted,
    /// the first of its section still in the notebook. A section runs to the
    /// next entry no further in than it is. Nil when none of it is left, or
    /// the PDF names no page.
    private static func landings(of entries: [PDFOutlineEntry], on held: [Int]) -> [Int?] {
        var ends = [Int](repeating: .max, count: entries.count), open: [Int] = []
        for (index, entry) in entries.enumerated() {
            guard let page = entry.page else { continue }
            while let last = open.last, entries[last].depth >= entry.depth {
                ends[last] = max(page, entries[last].page.map { $0 + 1 } ?? page)
                open.removeLast()
            }
            open.append(index)
        }
        return zip(entries, ends).map { entry, end in
            guard let page = entry.page else { return nil }
            var low = 0, high = held.count
            while low < high {
                let middle = (low + high) / 2
                if held[middle] < page { low = middle + 1 } else { high = middle }
            }
            return low < held.count && held[low] < end ? held[low] : nil
        }
    }

    /// The rows on the screen with `opened` open: those whose every parent
    /// is.
    package func shown(opened: Set<OutlineRow.ID>) -> [OutlineRow] {
        var shown: [OutlineRow] = [], closed: Int?
        for row in rows {
            if let depth = closed, row.depth > depth { continue }
            closed = row.hasInner && !opened.contains(row.id) ? row.depth : nil
            shown.append(row)
        }
        return shown
    }

    /// The section the page at `index` is in: the one that begins on it, as
    /// far in as its first ones do, or else the last to begin before it. A
    /// page that is not a PDF's, added between two that are, is in the
    /// section of the PDF page before it.
    package func section(at index: Int) -> OutlineRow.ID? {
        guard places.indices.contains(index),
              let place = places[...index].last(where: { $0.map { landings[$0.asset] != nil } ?? false }) ?? nil,
              let landings = landings[place.asset]
        else { return nil }
        var low = 0, high = landings.count
        while low < high {
            let middle = (low + high) / 2
            if landings[middle].source < place.page { low = middle + 1 } else { high = middle }
        }
        guard low < landings.count, landings[low].source == place.page else { return low > 0 ? rows[landings[low - 1].row].id : nil }
        var row = landings[low].row
        while row + 1 < rows.count, rows[row + 1].parent == row, rows[row + 1].lands == place.page { row += 1 }
        return rows[row].id
    }

    /// `id` and what it is inside, from the outermost in.
    package func path(to id: OutlineRow.ID) -> [OutlineRow.ID] {
        guard var index = rows.firstIndex(where: { $0.id == id }) else { return [] }
        var path = [id]
        while let parent = rows[index].parent {
            path.append(rows[parent].id)
            index = parent
        }
        return path.reversed()
    }

    package func row(_ id: OutlineRow.ID) -> OutlineRow? { rows.first { $0.id == id } }

    /// The one entry everything is under, as a book's title often is.
    package var soleRoot: OutlineRow.ID? {
        let outer = rows.prefix { !$0.isHeading }.filter { $0.depth == 0 }
        return outer.count == 1 && outer[0].hasInner ? outer[0].id : nil
    }
}
