import Foundation
import TNModel
import UniformTypeIdentifiers

/// A table for another app: its words with tabs between its cells, which a
/// spreadsheet takes, and as a table in HTML, which a document does.
struct CopiedTable {
    let rows: [[String]]
    let hasHeader: Bool

    init(_ rows: [[String]], hasHeader: Bool) {
        // A tab or a line end in a cell would be the start of another.
        self.rows = rows.map { $0.map { $0.split(whereSeparator: \.isWhitespace).joined(separator: " ") } }
        self.hasHeader = hasHeader
    }

    /// What is typed in it.
    init(_ table: TableLayer) {
        self.init(table.rows.map { row in table.columns.map { row.words[$0.id]?.string ?? "" } }, hasHeader: table.hasHeader)
    }

    private var isEmpty: Bool { rows.allSatisfy { $0.allSatisfy(\.isEmpty) } }

    var text: String { rows.map { $0.joined(separator: "\t") }.joined(separator: "\n") }

    var html: String {
        func escaped(_ text: String) -> String {
            text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
        }
        let lines = rows.enumerated().map { n, row in
            let tag = hasHeader && n == 0 ? "th" : "td"
            return "<tr>\(row.map { "<\(tag)>\(escaped($0))</\(tag)>" }.joined())</tr>"
        }
        return "<meta charset=\"utf-8\"><table>\(lines.joined())</table>"
    }

    /// Nothing for a table with no words in it, which is a picture alone.
    var items: [String: Any] {
        isEmpty ? [:] : [UTType.utf8PlainText.identifier: text, UTType.html.identifier: Data(html.utf8)]
    }
}
