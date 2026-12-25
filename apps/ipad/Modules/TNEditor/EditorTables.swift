import TNFormat
import TNModel
import TNNotebook

/// Tables, from Insert.
extension EditorViewModel {
    /// A new table with nothing in it on the page being read, where it is
    /// clear, and selected so that rows and columns can be added to it and its
    /// cells typed in. The Pencil writes in it at once. One undo takes it off.
    package func insertTable(rows: Int, columns: Int, at place: PageSpot? = nil) {
        insert(at: place) { page, shown throws(FormatFault) in
            try notebook.addTable(rows: rows, columns: columns, on: page, at: place?.point, shown: shown)
        }
    }
}
