import CoreGraphics
import TNFormat
import TNModel
import TNNotebook
import TNRender

/// What only a whiteboard has.
extension EditorViewModel {
    /// What the board on the screen is drawn on.
    package var boardGround: BoardGround.Kind? { notebook.currentRecord.boardGround?.kind }

    package func setBoardGround(_ ground: BoardGround.Kind) {
        binding.edit { notebook.setGround(ground, on: notebook.currentPageID) }
    }

    /// A new board after `board`, or after the last one, opened.
    package func addBoard(after board: PageID? = nil) {
        guard let beside = board ?? notebook.pageIDs.last else { return }
        var created: PageID?
        binding.edit { created = notebook.addBoard(after: beside) }
        if let created { scroll(to: created) }
    }

    /// A copy of `board` after it, called after it, opened.
    package func duplicateBoard(_ board: PageID) async {
        let name = notebook.index.bookmarks.first { $0.page == board }?.title
        guard let created = await contentChange({ () async throws(FormatFault) in try await notebook.duplicatePage(board) }) else { return }
        if let name { nameBoard(created, "\(name) copy") }
        scroll(to: created)
    }

    package func nameBoard(_ board: PageID, _ name: String) {
        binding.edit { notebook.nameBoard(board, name) }
    }

    /// `board` gone, until an undo. The last one stays.
    package func deleteBoard(_ board: PageID) {
        guard isWhiteboard, notebook.pageIDs.count > 1 else { return }
        Task { await contentChange { () async throws(FormatFault) in try await notebook.deleteBoard(board) } }
    }

    /// What a board's picture is of: its content, and where it was left.
    /// Read when the boards are listed, so the picture of the board on the
    /// screen follows the camera when it is left and not as it pans.
    func pictureVersion(of page: PageID) -> UInt64 {
        let content = notebook.drawnVersion(of: page)
        return isWhiteboard ? Renderer.boardVersion(content, notebook.camera(of: page)) : content
    }
}
