import TNLibrary

/// Move to Trash from Home, for what is open too: a notebook open in a tab
/// closes first, as Close closes it, and goes to the trash once it has
/// closed (the maintainer, 2026-12-19: "I don't like how I can't move to
/// trash if the notebook is open, you should still be able to move to
/// trash"). So does every notebook open under a folder going to the trash.
///
/// The library still refuses to trash what is open (`Docs/Contract.md`,
/// *Library*): the tabs close before it is asked. A tab whose pages would
/// not save stays open, with the banner saying so, and its notebook stays
/// out of the trash, since trashing it would close it with its pages lost.
extension Workspace {
    /// The choosing ends as it is asked, here and in the other actions on what
    /// was chosen, so a second tap has nothing to do it to.
    func trash(_ paths: Set<String>) {
        browser.endSelecting()
        changeLibrary { [self] in
            // In whichever window it is.
            for window in app.windows {
                for tab in window.tabs where LibraryTrash.holds(paths, tab.path) { await window.close(tabID: tab.id) }
            }
            let held = paths.filter { path in app.tabs.contains { LibraryTrash.holds([path], $0.path) } }
            let trashed = await browser.trash(paths.subtracting(held))
            guard !trashed.isEmpty else { return }
            tell(HomeNotice.moved(trashed.count, to: LibrarySection.trash.title)) { [browser] in await browser.recover(trashed) }
        }
    }
}

enum LibraryTrash {
    /// Whether trashing `paths` takes the item at `path` with it: it is one
    /// of them, or inside a folder that is.
    static func holds(_ paths: Set<String>, _ path: String) -> Bool {
        paths.contains { $0 == path || path.hasPrefix($0 + "/") }
    }
}
