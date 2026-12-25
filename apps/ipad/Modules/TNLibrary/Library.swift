// A cover is a `CGImage`.
import CoreGraphics
import Foundation
import Observation
import TNCore
import TNFormat
import TNModel
import TNNotebook
import TNRender

package enum CheckoutOutcome: Sendable {
    case opened(Notebook)
    case alreadyOpen(NotebookID)
    case failed(LibraryError)
}

/// The library on the main actor: the checkout ledger, the identity index,
/// and every mutation gated by the ledger. All I/O is `LibraryStore`'s.
///
/// One `Notebook` per notebook. A checkout claims its entry in the main-actor
/// turn that finds its path free, with no await between, so a second tap
/// during the open waits on that open's task and reports what it reported
/// rather than making a second writer (`Docs/Contract.md`, Library).
@MainActor @Observable
package final class Library {
    private enum Checkout {
        case opening(Task<CheckoutOutcome, Never>)
        case open(notebook: Notebook)
    }

    @ObservationIgnored package let store: LibraryStore
    /// Which notebooks are locked, and what of them may be shown.
    @ObservationIgnored package let locks: NotebookLocks
    @ObservationIgnored private var checkouts: [String: Checkout] = [:]
    /// The paths a rename, a move, a trash or a duplicate is in flight on,
    /// once per mutation, and the checkouts waiting for one to end.
    @ObservationIgnored private var mutating: [String] = []
    @ObservationIgnored private var waitingForMutation: [CheckedContinuation<Void, Never>] = []
    /// The documents another iPad's changes are going into, by identity,
    /// because the change may be to the path.
    @ObservationIgnored private var merging: Set<NotebookID> = []
    package private(set) var identities = IdentityIndex()
    /// Told the paths open notebooks went by and go by now, in the turn the
    /// ledger takes them, so a tab never names a place its notebook has left.
    @ObservationIgnored package var onMove: ([String: String]) -> Void = { _ in }
    /// What came in differently than it was in the app it came from.
    @ObservationIgnored package let importDifferences: ImportDifferences
    /// The items last lifted off Home by a drag, from whichever window: what a
    /// place they are over has to know before they are let go of.
    @ObservationIgnored package var carried: Set<String> = []

    /// The covers of its notebooks (`Covers`).
    @ObservationIgnored package let covers: Covers

    /// Reads RTF, which an older GoodNotes text box is: only UIKit can, and
    /// nothing down here may name it. Without one, such a box is left out.
    let richText: RichTextReader
    /// Writes it, for GoodNotes to read. Without one, a notebook with words on
    /// a page can't go out.
    let richTextWriter: RichTextWriter

    /// `coverFiles` is where covers are kept for the next launch, or nil for
    /// nowhere.
    package init(store: LibraryStore, locks: NotebookLocks = NotebookLocks(), coverFiles: CoverStore? = nil, richText: @escaping RichTextReader = { _, _ in nil }, richTextWriter: @escaping RichTextWriter = { _, _, _ in nil }) {
        self.store = store
        importDifferences = ImportDifferences(store: store)
        self.locks = locks
        covers = Covers(store: store, locks: locks, files: coverFiles)
        self.richText = richText
        self.richTextWriter = richTextWriter
    }

    // MARK: The ledger

    /// Open or still opening.
    package func isCheckedOut(_ relativePath: String) -> Bool { checkouts[relativePath] != nil }

    /// True when the path is checked out or is a folder holding one.
    package func isLocked(_ relativePath: String) -> Bool { openPath(under: relativePath) != nil }

    /// The path checked out at `relativePath` or below it, or nil. A
    /// checkout still opening counts: the path is held from its claim on.
    private func openPath(under relativePath: String) -> String? {
        if isCheckedOut(relativePath) { return relativePath }
        guard !relativePath.isEmpty else { return nil }
        let prefix = relativePath + "/"
        return checkouts.keys.first { $0.hasPrefix(prefix) }
    }

    private func notebook(at relativePath: String) -> Notebook? {
        if case .open(let notebook) = checkouts[relativePath] { notebook } else { nil }
    }

    /// Where an open notebook is now.
    package func path(of document: NotebookID) -> String? {
        checkouts.keys.first { notebook(at: $0)?.notebookID == document }
    }

    package func checkout(_ relativePath: String, schedule: SaveSchedule = SaveSchedule()) async -> CheckoutOutcome {
        while mutating.contains(where: { relativePath == $0 || relativePath.hasPrefix($0 + "/") }) {
            await withCheckedContinuation { waitingForMutation.append($0) }
        }
        switch checkouts[relativePath] {
        case .open(let notebook):
            return .alreadyOpen(notebook.notebookID)
        case .opening(let first):
            let outcome = await first.value
            if case .opened(let notebook) = outcome { return .alreadyOpen(notebook.notebookID) }
            return outcome
        case nil:
            let opening = Task { await openPackage(at: relativePath, schedule: schedule) }
            checkouts[relativePath] = .opening(opening)
            return await opening.value
        }
    }

    /// The opening entry's task. The entry settles as the task ends, in the
    /// same turn as the identity check against the open ones.
    private func openPackage(at relativePath: String, schedule: SaveSchedule) async -> CheckoutOutcome {
        var opened: Notebook?
        defer {
            // Unless an open notebook was moved to this very path meanwhile.
            if case .opening = checkouts[relativePath] { checkouts[relativePath] = opened.map { .open(notebook: $0) } }
        }
        if identities.collisions[relativePath] != nil { return .failed(.identityCollision(relativePath)) }
        let notebookStore: any PackageStoring
        do {
            let document = try await readLock(at: relativePath)
            while merging.contains(document) {
                await withCheckedContinuation { waitingForMutation.append($0) }
            }
            notebookStore = try await store.package(at: relativePath)
        } catch {
            return .failed(error)
        }
        let notebook: Notebook
        do { notebook = try await Notebook.open(store: notebookStore, schedule: schedule) } catch { return .failed(.format(error)) }
        // Tabs are keyed by identity. Two entries may name one notebook, so
        // the ledger is asked too; the refused notebook was only read.
        if checkouts.keys.contains(where: { self.notebook(at: $0)?.notebookID == notebook.notebookID }) {
            return .failed(.identityCollision(relativePath))
        }
        notebook.name(notebooks: names)
        opened = notebook
        return .opened(notebook)
    }

    /// The checkout of a closed notebook ends. The close was decided by the
    /// editor's `close`, whose outcome the caller acted on; a notebook still
    /// open here would be dropped with its unsaved pages.
    package func release(_ relativePath: String) {
        guard let notebook = notebook(at: relativePath) else { return }
        TNPrecondition.require(notebook.isClosed, "\(relativePath) was released while still open")
        checkouts[relativePath] = nil
        covers.closed(notebook.notebookID)
    }

    /// Saves every open notebook, and answers those that still have something
    /// that is not saved.
    func flushOpen() async -> Set<NotebookID> {
        var unsaved: Set<NotebookID> = []
        for case .open(let notebook) in Array(checkouts.values) {
            await notebook.flush()
            if notebook.isDirty { unsaved.insert(notebook.notebookID) }
        }
        return unsaved
    }

    /// The notebook's saves stop, then its checkout ends; the unsaved pages
    /// are abandoned on purpose.
    package func discard(_ relativePath: String) async {
        guard let notebook = notebook(at: relativePath) else { return }
        await notebook.discard()
        // It may have been moved while its saves stopped.
        if let path = path(of: notebook.notebookID) { checkouts[path] = nil }
        covers.closed(notebook.notebookID)
    }

    // MARK: The identity index

    package func refreshIdentities() async throws(LibraryError) {
        let mark = locks.mark
        identities = try await store.scanIdentities()
        locks.learn(identities.locks, isAll: true, since: mark)
        for case .open(let notebook) in checkouts.values { notebook.name(notebooks: names) }
    }

    /// What a link calls each notebook.
    private var names: [NotebookID: String] { identities.live.mapValues(LibraryStore.displayName(ofPath:)) }

    // MARK: Locks

    /// Every item of the library out of the trash, and what it says of locks.
    package func tree() async throws(LibraryError) -> [LibraryItem] {
        let mark = locks.mark, items = try await store.listTree(under: "")
        locks.learn(items, since: mark)
        return items
    }

    /// Which notebook is at `relativePath`, with whether it is locked learned
    /// as it is now.
    @discardableResult
    package func readLock(at relativePath: String) async throws(LibraryError) -> NotebookID {
        let mark = locks.mark, found = try await store.lock(at: relativePath)
        locks.learn([found.notebook: found.isLocked], since: mark)
        return found.notebook
    }

    /// Locked, it is hidden before that is saved; unlocked, it shows once it
    /// is.
    package func setLocked(_ notebook: NotebookID, _ isLocked: Bool) async throws(LibraryError) {
        let was = locks.isLocked(notebook)
        if isLocked { locks.set(notebook, true) }
        do { try await store.setLocked(notebook, isLocked) } catch {
            locks.set(notebook, was)
            throw error
        }
        locks.set(notebook, isLocked)
    }

    /// Each of `grounds` behind its board of `whiteboard`, wherever that is
    /// held: by the notebook that has it open, or else by the space. False
    /// when it could not be put there, as when it is open to read only.
    func setGrounds(_ grounds: [BoardID: BoardGround], of whiteboard: NotebookID) async -> Bool {
        let store = store
        do {
            let saved = try await whileClosed(whiteboard) {
                let index = try await store.space.loadWhiteboard(whiteboard)
                let boards = index.boards.map { BoardRecord(id: $0.id, ground: grounds[$0.id] ?? $0.ground, name: $0.name) }
                return try await store.space.saveWhiteboard(index.with(boards: boards), tiles: []).refusals.isEmpty
            }
            if let saved { return saved }
        } catch {
            TNLog.event(.lifecycle, "a whiteboard's ground couldn't be saved. \(error)")
            return false
        }
        guard let path = path(of: whiteboard), let open = notebook(at: path), !open.isReading else { return false }
        open.setGrounds(grounds)
        return true
    }

    // MARK: Mutations, gated

    /// Names the open notebook, not the argument: a folder above an open
    /// notebook refuses with that notebook's name, which is the thing the
    /// reader has to close (`Docs/Contract.md`, Library).
    private func requireUnlocked(_ relativePath: String) throws(LibraryError) {
        if let open = openPath(under: relativePath) {
            throw .notebookIsOpen(name: LibraryStore.displayName(ofPath: open))
        }
    }

    /// A mutation holds its path from before its first await until the store
    /// returns, so a checkout of it, or of anything under it, waits rather
    /// than opening a package the mutation is about to move.
    private func beginMutation(at relativePath: String) throws(LibraryError) {
        try requireUnlocked(relativePath)
        mutating.append(relativePath)
    }

    private func endMutation(at relativePath: String) {
        guard let held = mutating.firstIndex(of: relativePath) else {
            TNPrecondition.fail("\(relativePath) ended a mutation it never began")
        }
        mutating.remove(at: held)
        resumeWaiting()
    }

    private func resumeWaiting() {
        let waiting = waitingForMutation
        waitingForMutation = []
        for checkout in waiting { checkout.resume() }
    }

    /// `work` while nothing has `document` open, or `nil` if something has.
    /// An open that has begun is let finish first, because what it is opening
    /// is not known until it has; one that begins meanwhile waits.
    package func whileClosed<T: Sendable>(_ document: NotebookID, _ work: @Sendable () async throws -> T) async throws -> T? {
        while let opening = checkouts.values.lazy.compactMap({ if case .opening(let task) = $0 { task } else { nil } }).first {
            _ = await opening.value
        }
        guard !checkouts.keys.contains(where: { notebook(at: $0)?.notebookID == document }) else { return nil }
        guard merging.insert(document).inserted else { return nil }
        defer {
            merging.remove(document)
            resumeWaiting()
        }
        return try await work()
    }

    /// An open notebook another iPad renamed or moved goes by its new path
    /// from here on. Answers the paths that changed, old to new.
    @discardableResult
    package func followMoves() -> [String: String] {
        var moved: [String: String] = [:]
        for (path, checkout) in checkouts {
            guard case .open(let notebook) = checkout, let now = identities.live[notebook.notebookID], now != path,
                  checkouts[now] == nil else { continue }
            moved[path] = now
        }
        take(moved)
        return moved
    }

    /// Every entry is lifted before any is put down: two notebooks may have
    /// changed places.
    private func take(_ moved: [String: String]) {
        guard !moved.isEmpty else { return }
        let lifted = moved.map { ($0.value, checkouts.removeValue(forKey: $0.key)) }
        for (path, checkout) in lifted { checkouts[path] = checkout }
        onMove(moved)
    }

    package func rename(at relativePath: String, to newName: String) async throws(LibraryError) -> LibraryItem {
        try await relocate(relativePath) { () throws(LibraryError) in try await store.rename(at: relativePath, to: newName) }
    }

    package func move(at relativePath: String, toFolder folder: String) async throws(LibraryError) -> LibraryItem {
        try await relocate(relativePath) { () throws(LibraryError) in try await store.move(at: relativePath, toFolder: folder) }
    }

    /// A new name or a new folder, for an item that may be open or hold what
    /// is. A path is only how the ledger finds a notebook, whose pages are
    /// kept by its identity, so an open one stays open and its entry takes
    /// the new path as the store answers. One still opening is let finish:
    /// the open is looking for it at the old path.
    private func relocate(
        _ relativePath: String, _ work: () async throws(LibraryError) -> LibraryItem
    ) async throws(LibraryError) -> LibraryItem {
        mutating.append(relativePath)
        defer { endMutation(at: relativePath) }
        let prefix = relativePath + "/"
        func isInside(_ path: String) -> Bool { path == relativePath || path.hasPrefix(prefix) }
        await opened(where: isInside)
        let item = try await work()
        guard item.relativePath != relativePath else { return item }
        take(Dictionary(uniqueKeysWithValues: checkouts.keys.filter(isInside).map {
            ($0, item.relativePath + $0.dropFirst(relativePath.count))
        }))
        return item
    }

    /// Whatever is still opening there has opened, or has failed to.
    private func opened(where isMeant: @escaping (String) -> Bool) async {
        while let opening = checkouts.lazy.compactMap({ path, checkout in
            if case .opening(let task) = checkout, isMeant(path) { task } else { nil }
        }).first {
            _ = await opening.value
        }
    }

    package func trash(at relativePath: String) async throws(LibraryError) -> TrashEntry {
        try beginMutation(at: relativePath)
        defer { endMutation(at: relativePath) }
        return try await store.trash(at: relativePath)
    }

    /// An open one is saved first, so the copy has what is on the screen.
    package func duplicateNotebook(at relativePath: String) async throws(LibraryError) -> LibraryItem {
        mutating.append(relativePath)
        defer { endMutation(at: relativePath) }
        await opened { $0 == relativePath }
        if let notebook = notebook(at: relativePath) {
            await notebook.flush()
            if notebook.isDirty { throw .notSaved(name: LibraryStore.displayName(ofPath: relativePath)) }
        }
        return try await store.duplicateNotebook(at: relativePath)
    }

    // MARK: A notebook as a PDF

    /// The whole notebook as last saved, each page as an export draws it, or
    /// `nil` when a page of it cannot be read or drawn, or it was stopped.
    package func pdf(of document: NotebookID, progress: @escaping @MainActor (_ done: Int, _ of: Int) -> Void = { _, _ in }) async -> Data? {
        let isBoard = (try? await store.space.document(document)) == .whiteboard
        let notebook: any PackageStoring = isBoard
            ? WhiteboardPackage(space: store.space, whiteboardID: document) : NotebookStore(space: store.space, notebookID: document)
        guard let index = try? await notebook.load().index else { return nil }
        let renderer = Renderer(assets: notebook), names = names
        if isBoard {
            return await renderer.boardPDF(count: index.pages.count, style: .vector) { number in
                let record = index.pages[number]
                progress(number, index.pages.count)
                guard let bytes = try? await notebook.loadPage(record.id), case .ready(let content) = await Notebook.decode(bytes),
                      let ground = record.boardGround else { return nil }
                return BoardSheet(ground: ground, layers: content.layers.naming(on: record.geometry) { $0.words(in: index, names: names) }, ink: content.ink, camera: .home)
            }
        }
        return await renderer.pdf(pageCount: index.pages.count, records: index.pages) { number in
            let record = index.pages[number]
            progress(number, index.pages.count)
            guard let bytes = try? await notebook.loadPage(record.id),
                  case .ready(let content) = await Notebook.decode(bytes) else { return nil }
            func named(_ layers: [Layer]) -> [Layer] { layers.naming(on: record.geometry) { $0.words(in: index, names: names) } }
            return (record.geometry, record.paper, named(content.layers), content.ink, content.revision.beside.mapping(named))
        }
    }

    // MARK: Covers

    /// A notebook's first page, small, or the board a whiteboard was left on.
    /// An open notebook answers from custody, so the browser shows the stroke
    /// that has not been saved yet; a closed one's is kept, or drawn from the
    /// store (`Covers`).
    ///
    /// Drawn as the page would open now: an open notebook in the appearance
    /// its editor told it, a closed one in the appearance its own, the
    /// pages' setting and the theme resolve to, by the same function.
    package func cover(of item: LibraryItem, setting: PagesSetting, themeIsDark: Bool) async -> CGImage? {
        guard item.kind == .notebook, locks.mayShow(item) else { return nil }
        guard let notebook = notebook(at: item.relativePath) else {
            return await covers.current(item, setting: setting, themeIsDark: themeIsDark)
        }
        guard let first = notebook.pageIDs.first else { return nil }
        let image = await notebook.thumbnail(of: notebook.isWhiteboard ? notebook.currentPageID : first)
        if let image, self.notebook(at: item.relativePath) === notebook, locks.mayShow(item) { covers.opened(notebook.notebookID, looks: image) }
        return image
    }

    /// The cover there is at once, for the frame a cell comes up in, or nil:
    /// of a whiteboard or an open notebook it may be a step behind.
    package func coverAtOnce(of item: LibraryItem, setting: PagesSetting, themeIsDark: Bool) -> CGImage? {
        covers.ready(item, setting: setting, themeIsDark: themeIsDark)
    }

    /// The same, or the one kept on the iPad, which takes a frame or two.
    package func keptCover(of item: LibraryItem, setting: PagesSetting, themeIsDark: Bool) async -> CGImage? {
        await covers.early(item, setting: setting, themeIsDark: themeIsDark)
    }

    /// Has the covers of `items` that are kept on the iPad in memory, for a
    /// listing about to come up whole: those read within `limit`, the first
    /// first.
    package func readyCovers(of items: [LibraryItem], setting: PagesSetting, themeIsDark: Bool, within limit: Duration) async {
        await covers.makeReady(items, setting: setting, themeIsDark: themeIsDark, within: limit)
    }

    package func purge() { covers.purge() }

    // MARK: The library as it is

    /// All of the library in one reading, for Home.
    package func glance() async throws(LibraryError) -> LibraryGlance {
        let glance = try await store.glance()
        covers.sweep(glance)
        return glance
    }
}
