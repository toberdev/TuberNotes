import Foundation
import TNEditor
import TNLibrary
import TNModel
import UIKit

/// What a lock does to a window (`Docs/Contract.md`, *Locked notebooks*): what is
/// in front in it, what it lets go of when a notebook locks, and the routes that
/// ask its owner first.
extension Workspace {
    /// The notebook on the window: the tab in front, or in Review the one whose
    /// cards are being gone through.
    var notebookInFront: NotebookID? { activeTabID ?? (browser.section == .review ? sitting?.deck : nil) }

    func cameToFront() {
        let front = notebookInFront
        // First: what comes to the front is on no other screen for a frame.
        present.check()
        // What was kept behind the veil is of a notebook that has been left.
        if let veil, let veiled = veil.notebook, veiled != front {
            if let root, root.presentedViewController != nil { root.dismiss(animated: false) }
            veil.lower()
            app.letGo(of: [veiled])
        }
        lockDesk.came(to: front, in: self)
        app.putCardsAway()
    }

    /// Whether what is on the window must not be in the app switcher's picture of
    /// it.
    var hidesInSwitcher: Bool { notebookInFront.map { library.locks.isLocked($0) && library.locks.isOpen($0) } ?? false }

    // MARK: When one locks

    /// Puts the veil up over the notebook in front, should it be one of `shut`
    /// and have something half made over it, a card or an export: that is kept,
    /// and all of it goes behind the veil. Takes a veil away that has nothing
    /// under it. The one kept is told.
    func veil(what shut: Set<NotebookID>) -> NotebookID? {
        if veil?.isUp == true, lockedInFront == nil { veil?.lower() }
        guard let front = lockedInFront, shut.contains(front.id), hasSheet else { return nil }
        veil?.raise(over: front.id, named: front.name)
        return front.id
    }

    /// Whatever the window has of `shut` outside their pages goes.
    func letGo(of shut: Set<NotebookID>) {
        if let request = cardsRequest, shut.contains(request.id) { cardsRequest = nil }
        if let request = boardRequest, shut.contains(request.id) { boardRequest = nil }
        if let found = find.notebook, shut.contains(found) { find.close() }
    }

    /// The notebook in front, while its lock keeps it off the window: a tab, or a
    /// deck that a sheet is still up over.
    var lockedInFront: (id: NotebookID, name: String)? {
        guard let front = notebookInFront, !library.locks.isOpen(front) else { return nil }
        return (front, tabs.first { $0.id == front }?.name ?? cards.deck(front)?.name ?? "")
    }

    var isVeiled: Bool { veil?.isUp == true }

    /// Whether a sheet, a popover or an alert is up that may show a page.
    /// Settings and the lock's own window show none.
    private var hasSheet: Bool {
        guard !isSettingsShown, lockDesk.window(in: self) == nil else { return false }
        return root?.presentedViewController != nil
    }

    /// Whether a menu, a sheet or a dialog is on its way out: nothing else can
    /// come up until it is gone.
    var isClearing: Bool { root?.presentedViewController?.isBeingDismissed == true }

    private var root: UIViewController? { scene?.windows.first { $0.windowLevel == .normal }?.rootViewController }

    /// Home, from the veil: what was half made is given up with it.
    func leaveVeiled() {
        if activeTabID == nil { rise() } else { showLibrary() }
    }

    // MARK: Review

    /// The cards being gone through, unless they are of a locked notebook that
    /// another window went into.
    var sitting: CardDesk.Sitting? {
        guard let sitting = cards.sitting, library.locks.mayShow(sitting.deck) || app.sitter === self else { return nil }
        return sitting
    }

    /// The decks this window may show. One of a locked notebook is there while
    /// that is in front in it, and with the locked ones otherwise.
    var decks: [FlashcardDeck] { cards.decks.filter(maySee) }
    var lockedDecks: [CardDesk.LockedDeck] {
        cards.locked + cards.decks.filter { !maySee($0) }.map { CardDesk.LockedDeck(id: $0.id, name: $0.name) }
    }
    private func maySee(_ deck: FlashcardDeck) -> Bool { library.locks.mayShow(deck.id) || deck.id == notebookInFront || deck.id == sitting?.deck }

    var isInReview: Bool { activeTabID == nil && browser.section == .review }

    /// Through the cards of `deck`, or of the first this window may show that has
    /// some due.
    func sit(with deck: NotebookID? = nil) {
        let decks = decks
        guard let next = deck ?? (decks.first { cards.dueToday(in: $0.id) > 0 } ?? decks.first)?.id else { return cards.rise() }
        app.sitter = self
        cards.sit(with: next)
    }

    /// Review was left here. It goes on where it is in another window.
    func rise() {
        guard let other = app.windows.first(where: { $0 !== self && $0.isInReview }) else { return cards.rise() }
        guard other.sitting == nil else { return }
        cards.rise()
        other.sit()
    }

    // MARK: Asked for

    /// *Lock* and *Remove lock*, from Home, the open tab's menu and the menu
    /// bar alike.
    func toggleLock(of notebook: NotebookID, named name: String) {
        Task {
            if library.locks.isLocked(notebook) {
                await lockDesk.takeOff(notebook, named: name, in: self)
            } else {
                await lockDesk.turnOn(notebook, named: name, in: self)
            }
        }
    }

    func lockNow(_ notebook: NotebookID) { Task { await lockDesk.lockNow(notebook) } }

    /// Something is to be made of `notebook` from outside it: its owner agrees
    /// first.
    func asksOwner(of notebook: NotebookID, named name: String) async -> Bool {
        guard library.locks.isLocked(notebook), notebookInFront != notebook else { return true }
        return await lockDesk.ask(.open, named: name, in: self) == .yes
    }

    /// For good, so by the owner of every locked one among them.
    func deleteForGood(_ entries: [TrashEntry]) {
        Task {
            guard await mayDelete(entries) else { return }
            browser.endSelecting()
            changeLibrary { [browser, app] in
                await browser.deletePermanently(entries)
                app.finishDeleting()
            }
        }
    }

    func emptyTrash() {
        Task {
            guard await mayDelete(browser.trash) else { return }
            browser.endSelecting()
            changeLibrary { [browser, app] in
                await browser.emptyTrash()
                app.finishDeleting()
            }
        }
    }

    private func mayDelete(_ entries: [TrashEntry]) async -> Bool {
        guard let first = entries.first(where: { !$0.locked.isEmpty }) else { return true }
        return await lockDesk.ask(.delete(Set(entries.flatMap(\.locked)).count), named: first.name, in: self) == .yes
    }

    // MARK: Tags

    /// The library's tags to choose from in `notebook`, without those that are
    /// only on the pages of locked ones.
    func tagsOffered(in notebook: NotebookID) -> [NoteTag] {
        library.locks.isLocked(notebook) ? tags.tags.all : tags.tags.all.filter { !tagsBehindLocks.contains($0.key) }
    }
}

/// What a lock does to what every window shares.
extension AppDesk {
    /// Locks came or went, here or on another iPad: every list that is held is
    /// put together again.
    func locksChanged(_ changed: Set<NotebookID>) {
        present.check()
        locksOpened(changed)
        let shut = changed.filter { !library.locks.mayShow($0) }
        // Whatever another screen or another window has.
        if !shut.isEmpty {
            for window in windows { window.search.putAway(shut) }
            tasks.putAway(shut)
            spotlight.putAway(shut)
            Task { await widgets.putAway(shut) }
        }
        tasks.locksChanged()
        namesChanged()
        reminder.plan()
        for tab in tabs where changed.contains(tab.id) { tab.ask.isLocked = library.locks.isLocked(tab.id) }
        Task {
            for window in windows { await window.browser.reload() }
            await cards.reload()
            await findTagsBehindLocks()
        }
    }

    /// Locked ones were opened, or locked again. What locked is let go of
    /// wherever it is: it is on no screen, and is heard no more.
    func locksOpened(_ changed: Set<NotebookID>) {
        lockDesk.watch()
        let shut = changed.filter { !library.locks.isOpen($0) }
        let kept = windows.compactMap { $0.veil(what: shut) }
        guard !shut.isEmpty else { return }
        if let played = recordings.player.item, shut.contains(played.document) { recordings.player.close() }
        letGo(of: shut.subtracting(kept))
    }

    func letGo(of shut: Set<NotebookID>) {
        let wasSitting = cards.sitting != nil
        cards.putAway(shut)
        // Review goes on with what comes up first, as when it is come to.
        if wasSitting, cards.sitting == nil { windows.first(where: \.isInReview)?.sit() }
        for window in windows { window.letGo(of: shut) }
    }

    /// A locked notebook's cards are there for who is in it, and go with them.
    /// They are in one window, with it.
    func putCardsAway() {
        let locks = library.locks
        cards.putAway(Set(cards.decks.map(\.id).filter { !locks.mayRead($0) }))
        guard let deck = cards.sitting?.deck, !locks.mayShow(deck), let holder = window(holding: deck), holder !== sitter, holder.activeTabID == deck else { return }
        cards.putAway([deck])
    }

    /// Whether something goes on in `notebook` that a lock would cut off: it
    /// is being recorded in or listened to, an export is being written, or an
    /// answer is coming.
    func isAtWork(in notebook: NotebookID) -> Bool {
        if let session = recordings.recorder.session, session.document == notebook, session.phase == .recording { return true }
        if recordings.player.isPlaying, recordings.player.item?.document == notebook { return true }
        guard let tab = tabs.first(where: { $0.id == notebook }) else { return false }
        return tab.editor.exportProgress != nil || tab.ask.session.isAnswering
    }

    /// Whether the app switcher's picture of `scene` must have nothing of what is
    /// on it. One that is nobody's hides whatever any window would.
    func hidesInSwitcher(_ scene: UIScene) -> Bool {
        guard let window = windows.first(where: { $0.scene === scene }) else { return windows.contains(where: \.hidesInSwitcher) }
        return window.hidesInSwitcher
    }

    func findTagsBehindLocks() async {
        let found = await reader.tagsBehindLocks(in: tags.tags)
        if found != tagsBehindLocks { tagsBehindLocks = found }
    }

    // MARK: Asking the system

    static var owner: any OwnerCheck {
        #if DEBUG
        if let shot = LaunchScene.current.owner { return ScriptedOwner(shot) }
        #endif
        return SystemOwner()
    }
}
