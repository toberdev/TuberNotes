// A cover is a `CGImage`.
import CoreGraphics
import Foundation
import TNCore
import TNFormat
import TNModel
import TNNotebook
import TNRender

/// The covers of closed notebooks: held in memory while they are on the
/// screen, kept on the iPad for the next launch, and drawn when they are
/// neither, a few at a time.
///
/// Three ways to ask, by how long the answer may take. `ready` answers at
/// once from memory, for the frame a cell comes up in. `early` reads what is
/// kept, which takes a frame or two. `current` is the one that is right: it
/// draws what is missing, and asks where a whiteboard was last looked at,
/// which moves with no save, before it takes a kept one's word for it.
@MainActor
package final class Covers {
    /// Two screens of covers on the largest iPad's grid come to more, and what
    /// is over the edge is read again in a millisecond.
    package static let bound = 24 * 1024 * 1024
    /// How many are drawn at a time. Each is a page decoded and drawn whole,
    /// and a page of a book of slides brings the book with it.
    package static let mostAtOnce = 2

    private struct Held: Sendable {
        let stamp: CoverStamp
        let image: CGImage
    }

    /// Cache: the last cover of each notebook in each appearance. Owner: this
    /// object. Bound: `Covers.bound` bytes, evicting what was asked for
    /// longest ago. Evictor: `BoundedCache.insert`, on insert, and `purge()`
    /// on memory pressure from the app.
    private var held = BoundedCache<CoverKey, Held>(bound: Covers.bound, cost: { $0.image.bytesPerRow * $0.image.height })
    /// What an open notebook's page last looked like as a cover, until its
    /// checkout ends.
    private var open: [NotebookID: CGImage] = [:]
    private let turns = CoverTurns(most: Covers.mostAtOnce)
    /// Whose covers were last let stay on the iPad.
    private var allowed: Set<NotebookID>?

    private let store: LibraryStore
    private let locks: NotebookLocks
    private let files: CoverStore?
    /// Off until the fonts a person added are in: words drawn before then are
    /// in another, and are not kept so.
    package var keepsWhatItDraws = true

    init(store: LibraryStore, locks: NotebookLocks, files: CoverStore?) {
        self.store = store
        self.locks = locks
        self.files = files
        locks.onChange { [weak self] changed in self?.lockChanged(changed) }
    }

    // MARK: Asking

    private struct Ask: Sendable {
        let notebook: NotebookID
        let saved: UInt64
        let followed: PageAppearance

        @MainActor init?(_ item: LibraryItem, _ setting: PagesSetting, _ isDark: Bool, _ locks: NotebookLocks) {
            guard item.kind == .notebook, let notebook = item.notebookID, locks.mayShow(item) else { return nil }
            self.notebook = notebook
            saved = item.mark
            followed = PageAppearance.resolve(notebook: nil, setting: setting, themeIsDark: isDark)
        }
    }

    /// What there is in memory, at once. A whiteboard's may show it where it
    /// was looked at before the last time.
    func ready(_ item: LibraryItem, setting: PagesSetting, themeIsDark: Bool) -> CGImage? {
        guard let ask = Ask(item, setting, themeIsDark, locks) else { return nil }
        return open[ask.notebook] ?? inMemory(ask)?.image
    }

    /// The same, or what was kept.
    func early(_ item: LibraryItem, setting: PagesSetting, themeIsDark: Bool) async -> CGImage? {
        guard let ask = Ask(item, setting, themeIsDark, locks) else { return nil }
        if let image = open[ask.notebook] { return image }
        return await found(ask, item)?.image
    }

    /// What is kept of `items`, in memory from here on: as many as are read
    /// within `limit`, the first first.
    func makeReady(_ items: [LibraryItem], setting: PagesSetting, themeIsDark: Bool, within limit: Duration) async {
        guard let files else { return }
        let asked = items.compactMap { item in
            Ask(item, setting, themeIsDark, locks).flatMap { open[$0.notebook] == nil && inMemory($0) == nil ? (item: item, ask: $0) : nil }
        }
        let read = await Self.read(asked.map(\.ask), from: files, until: .now + limit)
        // The last of them first, so that the first are the last let go.
        for (n, key, image) in read.sorted(by: { $0.n > $1.n }) where locks.mayShow(asked[n].item) && inMemory(asked[n].ask) == nil {
            held.insert(image, for: key)
        }
    }

    /// Four at a time, off the main actor from the first to the last of them.
    @concurrent
    private nonisolated static func read(_ asked: [Ask], from files: CoverStore, until end: ContinuousClock.Instant) async -> [(n: Int, key: CoverKey, held: Held)] {
        await withTaskGroup { group in
            for lane in 0..<4 {
                group.addTask {
                    var read: [(n: Int, key: CoverKey, held: Held)] = []
                    for n in stride(from: lane, to: asked.count, by: 4) where ContinuousClock.now < end {
                        let ask = asked[n]
                        guard let kept = await files.kept(of: ask.notebook, savedAt: ask.saved, following: ask.followed),
                              let image = await KeptPicture.image(of: kept.data) else { continue }
                        read.append((n, kept.key, Held(stamp: kept.stamp, image: image)))
                    }
                    return read
                }
            }
            return await group.reduce(into: []) { $0 += $1 }
        }
    }

    /// The cover as the notebook would open now, drawn if it has to be.
    func current(_ item: LibraryItem, setting: PagesSetting, themeIsDark: Bool) async -> CGImage? {
        guard let ask = Ask(item, setting, themeIsDark, locks) else { return nil }
        var board: BoardCoverSource?
        if item.document == .whiteboard {
            board = try? await store.boardCoverSource(of: ask.notebook)
            if board == nil { return nil }
        }
        func isRight(_ found: Held) -> Bool { board.map { $0.version == found.stamp.version } ?? true }
        if let found = await found(ask, item), isRight(found) { return found.image }
        guard await turns.take(ask.notebook) else { return nil }
        defer { turns.give(ask.notebook) }
        // Drawn for another cell while this one waited its turn.
        if let found = inMemory(ask), isRight(found) { return found.image }
        guard let (key, drawn) = await draw(ask, board), locks.mayShow(item) else { return nil }
        held.insert(drawn, for: key)
        keep(drawn, for: key)
        return drawn.image
    }

    private func inMemory(_ ask: Ask) -> Held? {
        for key in CoverKey.candidates(ask.notebook, following: ask.followed) {
            // Saved again since the library was read, it is only the righter.
            guard let stamp = held[key]?.stamp, stamp.saved >= ask.saved else { continue }
            return held.use(key)
        }
        return nil
    }

    private func found(_ ask: Ask, _ item: LibraryItem) async -> Held? {
        if let found = inMemory(ask) { return found }
        guard let files, let kept = await files.kept(of: ask.notebook, savedAt: ask.saved, following: ask.followed),
              let image = await KeptPicture.image(of: kept.data), locks.mayShow(item) else { return nil }
        // Another cell may have been handed one meanwhile, or drawn a later.
        if let found = inMemory(ask) { return found }
        let found = Held(stamp: kept.stamp, image: image)
        held.insert(found, for: kept.key)
        return found
    }

    // MARK: Drawing

    /// The first page of a notebook, or the board of a whiteboard that was
    /// open last, where it was last looked at.
    ///
    /// A throwaway renderer for each costs one asset decode, which is what an
    /// open notebook's first render costs. A `Notebook` is a checkout, and
    /// there is one per notebook, so a cover cannot open one.
    private func draw(_ ask: Ask, _ board: BoardCoverSource?) async -> (CoverKey, Held)? {
        if let source = board {
            let whiteboard = WhiteboardPackage(space: store.space, whiteboardID: ask.notebook)
            guard let bytes = try? await whiteboard.loadPage(source.board.id.page), !Task.isCancelled,
                  case .ready(let content) = await Notebook.decode(bytes), !Task.isCancelled else { return nil }
            let key = Self.key(ask, source.appearance)
            let image = await Renderer(assets: whiteboard).boardThumbnail(
                ThumbnailKey(page: source.board.id.page, version: source.version, appearance: key.appearance),
                at: source.camera, ground: source.board.ground, layers: content.layers, ink: content.ink
            )
            return image.map { (key, Held(stamp: CoverStamp(saved: source.saved, version: source.version), image: $0)) }
        }
        guard !Task.isCancelled, let source = try? await store.coverSource(of: ask.notebook), !Task.isCancelled,
              case .ready(let content) = await Notebook.decode(source.bytes), !Task.isCancelled else { return nil }
        let key = Self.key(ask, source.appearance)
        let image = await Renderer(assets: NotebookStore(space: store.space, notebookID: ask.notebook)).thumbnail(
            ThumbnailKey(page: source.pageID, version: source.version, appearance: key.appearance),
            geometry: source.geometry, paper: source.paper,
            layers: content.layers, ink: content.ink, beside: content.revision.beside
        )
        return image.map { (key, Held(stamp: CoverStamp(saved: source.version, version: source.version), image: $0)) }
    }

    private static func key(_ ask: Ask, _ own: PageAppearance?) -> CoverKey {
        CoverKey(notebook: ask.notebook, appearance: own ?? ask.followed, own: own != nil)
    }

    private func keep(_ drawn: Held, for key: CoverKey) {
        guard keepsWhatItDraws, let files else { return }
        Task.detached(priority: .utility) {
            guard let data = KeptPicture.data(of: drawn.image) else { return }
            await files.keep(data, drawn.stamp, for: key)
        }
    }

    /// Draws the covers of `items` that are not kept, one at a time and only
    /// while nothing on the screen waits for one, so that a folder nobody has
    /// opened yet opens with them. They go to the iPad and not into memory.
    /// `resting` is waited on before each, and ends it by throwing.
    package func drawAhead(
        _ items: [LibraryItem], setting: PagesSetting, themeIsDark: Bool, resting: @MainActor () async throws -> Void
    ) async throws {
        guard let files, keepsWhatItDraws else { return }
        for item in items {
            guard let ask = Ask(item, setting, themeIsDark, locks), open[ask.notebook] == nil,
                  await !files.holds(ask.notebook, savedAt: ask.saved, following: ask.followed) else { continue }
            try await resting()
            guard await turns.take(ask.notebook, isAhead: true) else { throw CancellationError() }
            defer { turns.give(ask.notebook) }
            let board = item.document == .whiteboard ? try? await store.boardCoverSource(of: ask.notebook) : nil
            guard board != nil || item.document != .whiteboard, let (key, drawn) = await draw(ask, board), locks.mayShow(item),
                  keepsWhatItDraws, let data = await Self.data(of: drawn.image) else { continue }
            await files.keep(data, drawn.stamp, for: key)
        }
    }

    @concurrent
    private nonisolated static func data(of image: CGImage) async -> Data? { KeptPicture.data(of: image) }

    // MARK: Letting go

    /// What an open notebook's page looks like now.
    func opened(_ notebook: NotebookID, looks image: CGImage) { open[notebook] = image }

    /// A notebook's checkout has ended: what its cover was before says nothing
    /// of it now.
    func closed(_ notebook: NotebookID) { open[notebook] = nil }

    private func lockChanged(_ changed: Set<NotebookID>) {
        let shut = changed.filter { !locks.mayShow($0) }
        allowed = nil
        guard !shut.isEmpty else { return }
        for notebook in shut { open[notebook] = nil }
        held.remove { shut.contains($0.notebook) }
        if let files { Task { await files.forget(shut) } }
    }

    /// The library was read: only what is in it, and not locked, stays kept.
    func sweep(_ glance: LibraryGlance) {
        guard let files else { return }
        let allowed = Set((glance.tree + glance.trash.map(\.item)).filter { locks.mayShow($0) }.compactMap(\.notebookID))
        guard allowed != self.allowed else { return }
        self.allowed = allowed
        Task { await files.sweep(keeping: allowed) }
    }

    /// Memory pressure.
    package func purge() { held.removeAll() }

    /// What is drawn is drawn otherwise now, as with a font that came or went.
    package func forgetAll() {
        held.removeAll()
        if let files { Task { await files.forgetAll() } }
    }
}

/// Who draws a cover next: the first asked for, a few at a time and never two
/// of one notebook, and one that is drawn ahead only when no other waits.
@MainActor
final class CoverTurns {
    private struct Waiting {
        let id: Int
        let notebook: NotebookID
        let isAhead: Bool
        let go: CheckedContinuation<Bool, Never>
    }

    private let most: Int
    private var drawing: Set<NotebookID> = []
    private var waiting: [Waiting] = []
    private var count = 0

    init(most: Int) { self.most = most }

    /// Waits for a turn, to be given back with `give`. False when whoever
    /// asked no longer wants one, and then there is none to give back.
    func take(_ notebook: NotebookID, isAhead: Bool = false) async -> Bool {
        count += 1
        let id = count
        return await withTaskCancellationHandler {
            guard !Task.isCancelled else { return false }
            return await withCheckedContinuation { go in
                waiting.append(Waiting(id: id, notebook: notebook, isAhead: isAhead, go: go))
                settle()
            }
        } onCancel: {
            Task { @MainActor in self.leave(id) }
        }
    }

    func give(_ notebook: NotebookID) {
        TNPrecondition.require(drawing.remove(notebook) != nil, "a cover's turn was given back that nobody had")
        settle()
    }

    private func leave(_ id: Int) {
        guard let at = waiting.firstIndex(where: { $0.id == id }) else { return }
        waiting.remove(at: at).go.resume(returning: false)
    }

    private func settle() {
        while drawing.count < most {
            let seen = waiting.firstIndex { !$0.isAhead && !drawing.contains($0.notebook) }
            let isSeenWaiting = waiting.contains { !$0.isAhead }
            guard let next = seen ?? (isSeenWaiting || !drawing.isEmpty ? nil : waiting.indices.first) else { return }
            let one = waiting.remove(at: next)
            drawing.insert(one.notebook)
            one.go.resume(returning: true)
        }
    }

    #if DEBUG
    var drawingForTesting: Set<NotebookID> { drawing }
    #endif
}
