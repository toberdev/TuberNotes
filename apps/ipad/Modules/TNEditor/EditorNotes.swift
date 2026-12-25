import Foundation
import TNCore
import TNModel
import TNNotebook

/// The assistant's notes, as the editor offers them: placed in one step,
/// kept, dismissed, cleared and dimmed. The editor knows nothing of who
/// wrote them; the app hands each note on as a `NoteLayer`.
extension EditorViewModel {
    /// What a kept note is set in: the text tool's style.
    var keptNoteStyle: TextStyle { palette.text.style }

    /// Notes onto `page` beneath the ink, as one undo step, and their
    /// layers' identities in order. An open text box commits first, as
    /// before any insert (`Docs/Contract.md`, *An export or an insert
    /// commits an open text box first*). Nil, with the refusal shown, when
    /// the page cannot take them.
    package func placeNotes(_ notes: [NoteLayer], on page: PageID) -> [LayerID]? {
        guard !isReading else { return nil }
        commitTextEditing()
        let layers = notes.map { Layer(id: LayerID(), transform: .identity, payload: .note($0)) }
        do {
            try notebook.insertLayers(layers, on: page)
        } catch {
            lastContentError = error
            return nil
        }
        binding.drain()
        return layers.map(\.id)
    }

    /// Where `page` has ink or a layer a note can name, and where its notes'
    /// labels already are, in page space. Nil when it cannot be read.
    package func noteGround(of page: PageID) async -> (content: [PageRect], labels: [PageRect])? {
        await notebook.noteGround(of: page)
    }

    /// The person keeps `note` as a text box in the text tool's style.
    @discardableResult
    package func keepNotes(_ notes: [LayerID], on page: PageID) -> Bool {
        commitTextEditing()
        let outcome = notebook.keepNotes(notes, on: page, style: keptNoteStyle)
        binding.drain()
        return outcome == .accepted
    }

    /// The person dismisses `note`.
    @discardableResult
    package func dismissNote(_ note: LayerID, on page: PageID) -> Bool {
        commitTextEditing()
        let outcome = notebook.deleteLayer(note, on: page)
        binding.drain()
        return outcome == .accepted
    }

    /// Every note on `page` taken away, as one step.
    package func clearNotes(on page: PageID) {
        guard !isReading else { return }
        commitTextEditing()
        notebook.clearNotes(on: page)
        binding.drain()
    }

    /// The page on screen.
    package var currentPageID: PageID { notebook.currentPageID }

    /// How the screen draws every note in this tab: 1 shown, 0 hidden.
    package func setNoteOpacity(_ opacity: Double) {
        notebook.setNoteOpacity(opacity)
        binding.drain()
    }
}
