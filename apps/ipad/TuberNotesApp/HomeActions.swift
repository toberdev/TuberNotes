import TNEditor
import TNLibrary

/// What Home does to the things chosen on it, from the hold menu, the bar
/// under Select and a drag alike. Move to Trash is in `LibraryTrash`.
extension Workspace {
    /// Into `folder`, said where it can't be seen, with the way back.
    func move(_ paths: Set<String>, toFolder folder: String) {
        browser.endSelecting()
        changeLibrary { [self] in
            let moved = await browser.move(paths, toFolder: folder)
            guard !moved.isEmpty else { return }
            tell(HomeNotice.moved(moved.count, to: LibraryMovePicker.name(of: folder))) { [browser] in await browser.putBack(moved) }
        }
    }

    /// Copies of the notebooks at `paths`. One that is open is copied as it
    /// is now, words still being typed in it among them.
    func duplicate(_ paths: Set<String>) {
        browser.endSelecting()
        for tab in app.tabs where paths.contains(tab.path) { tab.editor.commitTextEditing() }
        changeLibrary { [browser] in await browser.duplicate(paths) }
    }

    /// Out of the trash, each back in the folder it was in, which is said.
    func restore(_ entries: [TrashEntry]) {
        browser.endSelecting()
        changeLibrary { [self] in
            let back = await browser.recover(entries)
            if !back.isEmpty { tell(HomeNotice.restored(back)) }
        }
    }

    /// Says what was done, on Home alone: over a notebook, Undo is its own.
    func tell(_ words: String, undo: (@MainActor () async -> Void)? = nil) {
        guard activeTabID == nil else { return }
        notice = HomeNotice(words: words, undo: undo)
    }

    func undoNotice() {
        guard let undo = notice?.undo else { return }
        changeLibrary(undo)
    }

    func dismissNotice(_ notice: HomeNotice) {
        if self.notice == notice { self.notice = nil }
    }
}
