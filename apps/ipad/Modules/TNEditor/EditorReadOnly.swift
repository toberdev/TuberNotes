import TNModel
import TNNotebook

/// A notebook open to read only (`Docs/Contract.md`, *A notebook open to read
/// is not changed*). The canvas is told it with the tool, and nothing in the
/// editor asks the notebook for an edit while it is on.
extension EditorViewModel {
    /// Read only, or edited again with the tool and the ruler as they were.
    /// What was being done to the page is finished first: an open text box
    /// commits, and what floats over the page to change it is put away.
    /// Nothing happens while the Pencil is on a page, as for the page actions.
    package func setReading(_ isReading: Bool) {
        guard isReading != self.isReading, !binding.surface.isStrokeInFlight else { return }
        if isReading {
            pencilSqueezeCancelled()
            closeWheel()
            endColorPick(with: nil)
            dismissSelectionColoring()
            dismissTaskDating()
            dismissZoomWindowWidths()
            dismissSelectionAsk()
            dismissLinkAddressing()
            dismissSideTabCard()
            dismissTagCard()
            putFontsAway()
            linkEditing = nil
            // Words straightened on the page are kept with the text.
            commitTextEditing()
            // One still on its way up closes as it lands, and is asked again.
            guard !notebook.hasTextSession else { return }
        }
        notebook.setReading(isReading)
        self.isReading = isReading
        // Undo and redo are offered again, or not.
        binding.drain()
    }
}

extension PageScrolling {
    /// No page is added by a pull past the end of a notebook open to read only.
    func whileReading(_ isReading: Bool) -> PageScrolling {
        guard isReading else { return self }
        var scrolling = self
        scrolling.pullsToAddPage = false
        return scrolling
    }
}
