import TNFormat
import TNModel
import TNNotebook

/// Sticky notes, from the panel.
extension EditorViewModel {
    /// A new note in the color the last one had, on the page being read, where
    /// it is clear, and selected so it can be moved, colored or typed on. The
    /// Pencil writes on it at once. One undo takes it off.
    package func insertSticky(_ color: RGBA8? = nil, at place: PageSpot? = nil) {
        insert(at: place) { page, shown throws(FormatFault) in
            try notebook.addSticky(color ?? palette.stickyColor, on: page, at: place?.point, shown: shown)
        }
    }
}
