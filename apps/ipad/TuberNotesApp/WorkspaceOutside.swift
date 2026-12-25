import Foundation
import TNEditor
import TNLibrary
import TNModel

/// The ways into the app from outside it: a widget, a result in Spotlight, Siri
/// and a shortcut (`Docs/Contract.md`, *Outside the app*). Each goes the way a
/// tap in the app would.
extension Workspace {
    /// Whatever opened the app with an address: a widget, or a file to bring in.
    func open(address url: URL) {
        guard let link = GlanceLink(url) else { return open(file: url) }
        Task { await self.open(link) }
    }

    func open(_ link: GlanceLink) async {
        guard await whenReady() else { return }
        isSettingsShown = false
        switch link {
        case .notebook(let id): await self.open(id)
        case .task(let id, let notebook):
            // Marked on its page, where it still is on it.
            guard let place = await reader.places().first(where: { $0.id == notebook }),
                  let task = await reader.tasks(in: place)?.first(where: { $0.task.page == id.page && $0.task.id == id.task })
            else { return _ = await self.open(notebook, at: id.page) }
            await self.open(task)
        case .tasks:
            showLibrary()
            browser.section = tasks.hasAny || !tasks.isRead ? .tasks : .documents
        case .review:
            // Home, where there are no cards to go through.
            await cards.reload()
            if cards.hasCards { openReview() } else { showLibrary() }
        case .quickNote: await quickNote()
        }
    }

    /// A result in Spotlight was tapped. One of cards that has none left opens
    /// the notebook they were made in.
    func open(found place: SpotlightItem.Place) async {
        guard await whenReady() else { return }
        isSettingsShown = false
        switch place {
        case .notebook(let id): await self.open(id)
        case .page(let page, let id): await self.open(id, at: page)
        case .cards(let id):
            await cards.reload()
            if cards.deck(id) != nil || cards.locked.contains(where: { $0.id == id }) { openReview(id) } else { await self.open(id) }
        }
    }

    /// The notebook, by its identity, since it may have been renamed or moved,
    /// and at `page` where it still has it.
    @discardableResult
    func open(_ notebook: NotebookID, at page: PageID? = nil) async -> EditorViewModel? {
        switch library.identities.resolve(notebook) {
        case .live(let path):
            guard let editor = await open(path: path, name: LibraryStore.displayName(ofPath: path)) else { return nil }
            if let page, !editor.scroll(to: page) { banner = "That page is no longer in \(LibraryStore.displayName(ofPath: path))." }
            return editor
        case .trashed: banner = "That notebook is in the trash. Restore it to open it."
        case .collided: banner = "Two notebooks go by that one's name, so it can't open."
        case .missing: banner = "That notebook is no longer in your library."
        }
        return nil
    }

    /// A notebook on the last setup, open. At the top of the library: nobody
    /// who asks from outside sees which folder is in front.
    @discardableResult
    func quickNote(named name: String = "", in folder: String = "") async -> EditorViewModel? {
        var editor: EditorViewModel?
        await changingLibrary { [browser] in
            guard let made = await browser.createNotebookWithLastSetup(named: name, in: folder) else { return }
            editor = await open(path: made.relativePath, name: made.name)
        }
        if editor == nil, banner == nil { banner = browser.refusal }
        return editor
    }
}
