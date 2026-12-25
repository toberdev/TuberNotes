import TNFormat
import TNModel
import TNNotebook

/// The Layers of the page being read, which the code calls plies
/// (`Docs/Contract.md`, *A page can be in plies*). `plies` is what there is.
extension EditorViewModel {
    /// What the ply written on is called, on a page that has more than the one.
    package var layerWrittenOn: String? {
        guard let plies, plies.all.count > 1 else { return nil }
        return plies.all.first { $0.id == plies.writtenOn }?.name
    }

    package func editPlies(_ edit: PlyEdit) {
        pageEdit { () throws(FormatFault) in try notebook.editPlies(edit, on: notebook.currentPageID) }
        endThinning()
    }

    /// What is written from now on goes on `ply`, shown first if it is hidden.
    package func write(on ply: PlyID) {
        pageEdit { () throws(FormatFault) in try notebook.write(on: ply, of: notebook.currentPageID) }
    }

    /// `ply` seen through by `part` in a hundred for as long as a slider is
    /// held. Letting go is `editPlies`.
    package func thin(_ ply: PlyID, to part: Int) {
        binding.edit { notebook.thin(ply, to: part, on: notebook.currentPageID) }
    }

    /// The slider is gone, and what it had not left with the page is too.
    package func endThinning() {
        binding.intention { notebook.endThinning() }
    }
}
