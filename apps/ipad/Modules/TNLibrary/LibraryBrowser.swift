import Foundation
import Observation
import TNCore
import TNFormat
import TNModel

package enum LibrarySection: Hashable, Sendable {
    /// Tasks and Review are places on Home that list no items of the library:
    /// what is to be done on its pages, and the flashcards.
    case documents, favorites, tasks, review, trash
}

package enum LibraryFilter: CaseIterable, Sendable {
    case all, notebooks, folders
}

/// What a listing is right now. Refused is a state, not an empty list, so
/// a folder that cannot be read never looks like one with nothing in it.
package enum Listing: Equatable, Sendable {
    case loading
    case loaded([LibraryItem])
    case refused(String)

    package var items: [LibraryItem] {
        if case .loaded(let items) = self { return items }
        return []
    }
}

/// The browser's state on the main actor: where you are, how it is shown,
/// what is selected. Views draw it and send intentions; every intention is
/// a `Library` or store call and then a reload, never an optimistic edit,
/// so what is drawn is what is on disk.
///
/// It holds the library as last read, whole (`LibraryGlance`), and every
/// listing is worked out of that: going somewhere reads nothing to show it.
/// The reload a change of place still makes finds what changed from outside.
@MainActor @Observable
package final class LibraryBrowser {
    @ObservationIgnored package let library: Library
    @ObservationIgnored private let home: HomeOptions

    /// Where the reader is standing.
    ///
    /// Said twice when it changes, by `turns` once it is stored. SwiftUI is told
    /// of a change before it is made, and on iOS 26.5 now and then draws at once
    /// what it was told of: Home drew the place being left, heard no more, and
    /// showed Documents beside a sidebar on Tasks (2026-12-25).
    package private(set) var place: LibraryPlace {
        get {
            _ = turns
            return standing
        }
        set {
            guard newValue != standing else { return }
            standing = newValue
            turns += 1
        }
    }
    private var standing = LibraryPlace(section: .documents, folder: "")
    private var turns = 0
    package var section: LibrarySection {
        get { place.section }
        set {
            guard newValue != section else { return }
            place.section = newValue
            leaveListing()
        }
    }
    package private(set) var folder: String {
        get { place.folder }
        set { place.folder = newValue }
    }
    package var options: LibraryViewOptions {
        get { home.value }
        set { home.value = newValue }
    }
    package var filter = LibraryFilter.all
    package var searchText = ""
    /// The library as last read, or nil before it has been and when it could
    /// not be.
    package private(set) var glance: LibraryGlance?
    /// How many readings found the library other than it was.
    package private(set) var changes = 0
    /// Why it could not be read the last time it was tried.
    private var fault: String?
    /// The folder in front when the last reading found no such folder.
    private var missing: String?
    /// How many readings have begun, and the last begun of those that are in.
    @ObservationIgnored private var begun = 0
    @ObservationIgnored private var latest = 0
    /// What was moved, renamed or trashed here since a reading last came in,
    /// and how many had begun by then (`follow`).
    @ObservationIgnored private var followed: [(after: Int, old: String, new: String?)] = []
    /// nil when not selecting. Paths, because that is what a mutation takes.
    package private(set) var selection: Set<String>?
    /// The one notebook whose details are showing, by path, or nil. The
    /// inspector arrangement draws it; it is not a selection, which is many
    /// items chosen for one action, and choosing ends it.
    package private(set) var inspected: String?
    /// The whole library at a glance, for the arrangement that draws it, and
    /// nil in the others.
    package var overview: LibraryOverview? { options.presentation == .sidebar ? glance?.overview : nil }
    package var trash: [TrashEntry] { glance?.trash ?? [] }
    package var favorites: Set<ItemIdentity> { glance?.favorites ?? [] }
    /// One line: the last refused intention, or else the stars' fault. An
    /// intention that lands clears it, but the reload after it raises the
    /// stars' fault again while they cannot be read, so it is no sign that
    /// an intention landed; `perform`'s result is.
    package var refusal: String?

    package init(library: Library, options: HomeOptions) {
        self.library = library
        home = options
    }

    package var title: String { title(of: place) }

    package func title(of place: LibraryPlace) -> String {
        switch place.section {
        case .documents: place.folder.isEmpty ? "Documents" : String(place.folder.split(separator: "/").last ?? "")
        case .favorites: "Favorites"
        case .review: "Review"
        case .trash: "Trash"
        case .tasks: "Tasks"
        }
    }

    /// What is in the place the reader is at.
    package var listing: Listing { listing(of: place, searching: !searchText.isEmpty) }

    /// What is in `place`, whether or not the reader is there, as one going
    /// back is not while what they leave is still on the screen.
    package func listing(of place: LibraryPlace, searching: Bool = false) -> Listing {
        guard let glance else { return fault.map(Listing.refused) ?? .loading }
        switch place.section {
        // A search looks through the whole tree from the root, wherever the
        // reader is standing: searching is looking for something you cannot
        // see, and the folder or the stars you are looking at are the part
        // you can. The trash is not in the tree, so a search here never finds
        // a trashed item.
        case .documents where searching, .favorites where searching, .tasks where searching: return .loaded(glance.tree)
        case .documents:
            if let items = glance.items(in: place.folder) { return .loaded(items) }
            // Made or moved since the library was read, until it is read again.
            return missing == place.folder ? .refused(LibraryError.notAFolder(place.folder).description) : .loading
        case .favorites: return .loaded(glance.starred)
        // The trash is its own list, the tasks are the app's, read from the
        // pages, and Review's are the cards.
        case .review, .trash, .tasks: return .loaded([])
        }
    }

    package var isSelecting: Bool { selection != nil }

    /// The inspected notebook as the listing holds it now. Nil when nothing
    /// is inspected, and when the notebook has left the listing, by a move or
    /// a trash, so its details never outlive it.
    package var inspectedItem: LibraryItem? {
        guard let inspected else { return nil }
        return listing.items.first { $0.relativePath == inspected }
    }

    /// The listing, narrowed by the filter and the search, in the sort.
    package var displayed: [LibraryItem] { displayed(at: place, searching: searchText) }

    /// The same of any place, searched for `searchText`.
    package func displayed(at place: LibraryPlace, searching searchText: String) -> [LibraryItem] {
        shown(listing(of: place, searching: !searchText.isEmpty).items, searching: searchText)
    }

    /// `items` as a listing of them would show them.
    package func shown(_ items: [LibraryItem], searching searchText: String = "") -> [LibraryItem] {
        let narrowed = items.filter { item in
            switch filter {
            case .all: true
            case .notebooks: item.kind == .notebook
            case .folders: item.kind == .folder
            }
        }.filter { Self.matches($0.name, searchText) }
        return options.sorted(narrowed)
    }

    /// The trash, narrowed by the search. The trash is its own list and is
    /// never in `listing`, so a search standing in the trash section looks
    /// at the trash and nothing else, as a search anywhere else looks at
    /// everything but the trash.
    package var displayedTrash: [TrashEntry] {
        trash.filter { Self.matches($0.name, searchText) }
    }

    private static func matches(_ name: String, _ searchText: String) -> Bool {
        // A slash is looked for as names have it (`name(_:)`).
        searchText.isEmpty || name.range(of: searchText.replacing("/", with: "-"), options: [.caseInsensitive, .diacriticInsensitive]) != nil
    }

    package func isFavorite(_ item: LibraryItem) -> Bool {
        item.identity.map(favorites.contains) ?? false
    }

    // MARK: Reading

    /// Reads the library again. Every reading is of all of it, so whichever
    /// began last is the one shown, wherever the reader has gone meanwhile; one
    /// that finds nothing changed changes nothing, and nothing is drawn again.
    /// The first is shown once `ready` is done with it.
    package func reload(ready: (LibraryGlance) async -> Void = { _ in }) async {
        begun += 1
        let mine = begun
        let found: Result<LibraryGlance, LibraryError>
        do { found = .success(try await library.glance()) } catch { found = .failure(error) }
        if glance == nil, case .success(let read) = found { await ready(read) }
        guard mine > latest else { return }
        latest = mine
        for move in followed where move.after < mine { goAfter(move.old, to: move.new) }
        followed.removeAll { $0.after < mine }
        switch found {
        case .success(let read):
            if glance != read {
                glance = read
                changes += 1
            }
            if fault != nil { fault = nil }
            let gone = read.items(in: folder) == nil ? folder : nil
            if missing != gone { missing = gone }
        // Nothing of before is left standing: the listing says why.
        case .failure(let error):
            glance = nil
            fault = error.description
            if refusal == nil { refusal = error.description }
        }
    }

    /// The library changed, and not from here. A folder that was renamed, moved
    /// or put in the trash meanwhile is left for the nearest one over it that is
    /// still there.
    package func catchUp() async {
        await reload()
        guard let glance else { return }
        let before = folder
        while !folder.isEmpty, glance.items(in: folder) == nil { folder = parentFolder }
        if folder != before, section == .documents { leaveListing() }
        guard let selection, case .loaded(let items) = listing else { return }
        let left = selection.intersection(items.map(\.relativePath))
        if left != selection { self.selection = left }
    }

    package func enter(_ item: LibraryItem) {
        guard item.kind == .folder else { return }
        section = .documents
        // Tapped again while it opens, it is where the reader is already.
        folder = item.relativePath
        leaveListing()
    }

    /// Documents at its root, from wherever the reader is: a collection, or
    /// a folder any depth down.
    package func showDocuments() {
        guard section != .documents || !folder.isEmpty else { return }
        folder = ""
        if section == .documents { leaveListing() } else { section = .documents }
    }

    /// One level up from the folder showing: where `back()` goes, and so
    /// where a drop on the way back lands.
    package var parentFolder: String { LibraryPath.parent(of: folder) }

    package func back() {
        guard !folder.isEmpty else { return }
        folder = parentFolder
        leaveListing()
    }

    /// A new place has its own search, no selection, and nothing inspected.
    private func leaveListing() {
        if !searchText.isEmpty { searchText = "" }
        if selection != nil { selection = nil }
        if inspected != nil { inspected = nil }
    }

    // MARK: Selecting

    /// Choosing items for one action puts the inspector away: a tap now
    /// chooses rather than inspects.
    package func beginSelecting() {
        selection = []
        inspected = nil
    }
    package func endSelecting() { selection = nil }

    package func toggleSelected(_ item: LibraryItem) {
        guard var set = selection else { return }
        if set.contains(item.relativePath) { set.remove(item.relativePath) } else { set.insert(item.relativePath) }
        selection = set
    }

    /// A notebook's details; a folder has none to show, so inspecting one
    /// is refused, as tapping one enters it.
    package func inspect(_ item: LibraryItem) {
        TNPrecondition.require(item.kind == .notebook, "only a notebook is inspected, not \(item.relativePath)")
        TNPrecondition.require(selection == nil, "\(item.relativePath) was inspected while choosing items")
        inspected = item.relativePath
    }

    package func endInspecting() { inspected = nil }

    package func selectAll() {
        guard selection != nil else { return }
        selection = Set(section == .trash ? displayedTrash.map(\.id) : displayed.map(\.relativePath))
    }

    /// Every folder a move could land in: the library's, minus the moved
    /// folders and everything inside them. A tree that cannot be read is
    /// refused, never shown as one with no folders in it.
    package func destinations(excluding moved: Set<String>) async throws(LibraryError) -> LibraryOverview {
        let tree = try await library.store.listTree(under: "")
        return LibraryOverview(tree: tree.filter { candidate in
            !moved.contains { $0 == candidate.relativePath || candidate.relativePath.hasPrefix($0 + "/") }
        }, favorites: [], trashCount: 0)
    }

    // MARK: Intentions

    /// Untyped because a closure does not infer a typed throw; every call
    /// inside throws `LibraryError`, and the fallback names anything else.
    /// What the work returned, or nil when it was refused, read before the
    /// reload can raise the stars' fault.
    @discardableResult
    private func perform<Made>(_ work: () async throws -> Made) async -> Made? {
        var made: Made?
        do {
            made = try await work()
            refusal = nil
        } catch let error as LibraryError {
            refusal = error.description
        } catch {
            refusal = "\(error)"
        }
        await reload()
        return made
    }

    /// A renamed notebook that was inspected stays inspected under its new
    /// path: the rename is something done to it, not a walk away from it.
    package func rename(_ item: LibraryItem, to name: String) async { await rename(at: item.relativePath, to: name) }

    package func rename(at path: String, to name: String) async {
        // Before the reload, so the details never blink out between the two.
        await perform {
            let renamed = try await library.rename(at: path, to: Self.name(name))
            follow(path, to: renamed.relativePath)
            if inspected == path { inspected = renamed.relativePath }
        }
    }

    /// `work` on every one of `things`, with the ones that refused said
    /// together. Not `perform`, which stops at the
    /// first refusal with the earlier ones already done: hauling a selection
    /// with one name the folder already has is the ordinary gesture.
    private func each<Thing: Sendable>(_ things: [Thing], _ work: (Thing) async throws(LibraryError) -> Void) async {
        var refusals: [String] = []
        for thing in things {
            do { try await work(thing) } catch { refusals.append(error.description) }
        }
        refusal = refusals.isEmpty ? nil : refusals.joined(separator: " ")
        await reload()
    }

    /// Something that moved: where it is now, and the folder it was in.
    package struct Moved: Sendable, Equatable {
        package let path: String
        package let from: String
    }

    /// Answers what moved, for `putBack`: not what was in the folder already.
    @discardableResult
    package func move(_ paths: Set<String>, toFolder destination: String) async -> [Moved] {
        var moved: [Moved] = []
        await each(Self.outermost(paths)) { path throws(LibraryError) in
            let now = try await library.move(at: path, toFolder: destination).relativePath
            guard now != path else { return }
            moved.append(Moved(path: now, from: LibraryPath.parent(of: path)))
            follow(path, to: now)
        }
        return moved
    }

    /// Everything of a move back in the folder it was in.
    package func putBack(_ moved: [Moved]) async {
        await each(moved) { item throws(LibraryError) in
            follow(item.path, to: try await library.move(at: item.path, toFolder: item.from).relativePath)
        }
    }

    /// Answers what went, for `recover`.
    @discardableResult
    package func trash(_ paths: Set<String>) async -> [TrashEntry] {
        var trashed: [TrashEntry] = []
        await each(Self.outermost(paths)) { path throws(LibraryError) in
            trashed.append(try await library.trash(at: path))
            follow(path, to: nil)
        }
        return trashed
    }

    /// `paths` without what goes with a folder that is among them.
    private static func outermost(_ paths: Set<String>) -> [String] {
        paths.filter { path in !paths.contains { path.hasPrefix($0 + "/") } }.sorted()
    }

    /// The folder on screen goes by its new path once it, or one it is in,
    /// has one, and is left for the folder that held it when it went to the
    /// trash: with the reading that has it there, or the place on the screen
    /// would for a moment be one the library held does not know.
    private func follow(_ old: String, to new: String?) { followed.append((begun, old, new)) }

    private func goAfter(_ old: String, to new: String?) {
        guard folder == old || folder.hasPrefix(old + "/") else { return }
        if let new {
            folder = new + folder.dropFirst(old.count)
        } else {
            folder = LibraryPath.parent(of: old)
            if section == .documents { leaveListing() }
        }
    }

    /// Notebooks only: a folder in the set is refused, and the menus that
    /// offer Duplicate have none in theirs. Answers the copies.
    @discardableResult
    package func duplicate(_ paths: Set<String>) async -> [LibraryItem] {
        var copies: [LibraryItem] = []
        await each(paths.sorted()) { path throws(LibraryError) in copies.append(try await library.duplicateNotebook(at: path)) }
        return copies
    }

    package func toggleFavorite(_ item: LibraryItem) async {
        guard let identity = item.identity else { return }
        let starred = !favorites.contains(identity)
        await perform { try await library.store.setFavorite(identity, starred) }
    }

    package func setDecoration(_ decoration: FolderDecoration, on item: LibraryItem) async {
        await perform { try await library.store.setDecoration(decoration, at: item.relativePath) }
    }

    package func createFolder(named name: String, decoration: FolderDecoration = .plain) async {
        await perform { _ = try await library.store.createFolder(named: Self.name(name, or: "New folder"), in: folder, decoration: decoration) }
    }

    /// A folder made while a move is choosing where to go, in `parent` and
    /// not in the place the listing is on. The caller says why there is none.
    package func createFolder(named name: String, in parent: String) async throws(LibraryError) -> LibraryItem {
        let made = try await library.store.createFolder(named: Self.name(name, or: "New folder"), in: parent)
        await reload()
        return made
    }

    /// The notebook made, for the caller to open, or nil when the store
    /// refused; the refusal is in `refusal`.
    @discardableResult
    package func createNotebook(named name: String, in place: String? = nil, geometry: PageGeometry, paper: PageTemplate) async -> LibraryItem? {
        let made = await perform {
            try await library.store.createNotebook(named: Self.name(name, or: "New notebook"), in: place ?? folder, geometry: geometry, paper: paper)
        }
        // Only a notebook that was actually made is a choice worth opening on
        // next time. `perform` says so, not `refusal`, which also carries the
        // stars' fault. `HomeOptions` is what writes it.
        guard let made else { return nil }
        options.newNotebook = NotebookSetup(geometry: geometry, paper: paper)
        return made
    }

    /// The whiteboard made, for the caller to open, or nil when the store
    /// refused.
    @discardableResult
    package func createWhiteboard(named name: String, ground: BoardGround) async -> LibraryItem? {
        await perform {
            try await library.store.createWhiteboard(named: Self.name(name, or: "New whiteboard"), in: folder, ground: ground)
        }
    }

    /// Creation without the sheet: the size and paper are the last made here,
    /// and standard blank before there is one, which is what the sheet itself
    /// opens on. In the folder in front, or in `place`.
    @discardableResult
    package func createNotebookWithLastSetup(named name: String, in place: String? = nil) async -> LibraryItem? {
        let setup = options.newNotebook ?? NotebookSetup(geometry: .standard, paper: .blank)
        // What the last one printed goes when its saved template does.
        var isHeld = true
        if let artwork = setup.paper.artwork { isHeld = (try? await library.store.templateAssets.readAsset(artwork.asset)) != nil }
        return await createNotebook(named: name, in: place, geometry: setup.geometry, paper: (isHeld ? setup.paper : setup.paper.with(artwork: nil)).dated())
    }

    /// A GoodNotes notebook into `folder`. It throws rather than
    /// refuse in the listing, because one opened from Files can arrive over
    /// a notebook, where the listing's refusal is out of sight.
    package func importGoodNotes(
        _ data: Data, named name: String, in folder: String, progress: @escaping @MainActor (_ made: Int, _ of: Int) -> Void
    ) async throws(LibraryError) -> GoodNotesImport? {
        let made = try await library.importGoodNotes(data, named: Self.name(name, or: "New notebook"), in: folder, progress: progress)
        await reload()
        return made
    }

    /// GoodNotes' backup into a folder of its own at the top of the library,
    /// wherever the listing is: it is a whole library, not a thing for the
    /// folder in front. It fills as the listing shows it.
    package func importGoodNotesBackup(
        _ backup: GoodNotesBackup, named name: String, progress: @escaping @MainActor (GoodNotesBackupProgress) -> Void
    ) async throws(LibraryError) -> GoodNotesBackupImport {
        var shown = 0
        let made = try await library.importGoodNotesBackup(backup, named: Self.name(name, or: "GoodNotes"), in: "") { [weak self] now in
            progress(now)
            guard let self, now.done != shown else { return }
            shown = now.done
            Task { await self.reload() }
        }
        await reload()
        return made
    }

    /// How much of a backup isn't here yet, in bytes.
    package func bytesToImport(_ backup: GoodNotesBackup, named name: String) async -> Int {
        await library.bytesToImport(backup, named: Self.name(name, or: "GoodNotes"), in: "")
    }

    /// A `.spud` into `folder`, thrown out of as a GoodNotes notebook is.
    package func importSpud(
        _ data: Data, named name: String, in folder: String, progress: @escaping @MainActor (_ made: Int, _ of: Int) -> Void
    ) async throws(LibraryError) -> LibraryItem? {
        let made = try await library.importSpud(data, named: Self.name(name, or: "New notebook"), in: folder, progress: progress)
        await reload()
        return made
    }

    /// A PDF into `folder`, thrown out of as a GoodNotes notebook is.
    package func importPDF(_ data: Data, named name: String, in folder: String) async throws(LibraryError) -> LibraryItem {
        let made = try await library.importPDF(data, named: Self.name(name, or: "New notebook"), in: folder)
        await reload()
        return made
    }

    /// What a person typed, as a name can be: its ends trimmed and each slash
    /// a dash, since a path is names joined by slashes (*A taken name becomes
    /// `Name (n)`*).
    package static func name(_ typed: String) -> String {
        typed.trimmingCharacters(in: .whitespacesAndNewlines).replacing("/", with: "-")
    }

    /// What a new item is called: that, or `fallback` when it leaves nothing.
    private static func name(_ asked: String, or fallback: String) -> String {
        let name = name(asked)
        return name.isEmpty ? fallback : name
    }

    /// Answers them where they are now.
    @discardableResult
    package func recover(_ entries: [TrashEntry]) async -> [LibraryItem] {
        var items: [LibraryItem] = []
        await each(entries) { entry throws(LibraryError) in items.append(try await library.store.recover(entry)) }
        return items
    }

    /// Out of the trash at once, all of them. What they held goes after, by
    /// `LibraryStore.finishDeleting`, which is for whoever asked.
    package func deletePermanently(_ entries: [TrashEntry]) async {
        await perform { try await library.store.deleteFromTrash(entries) }
    }

    /// The same for all there is.
    package func emptyTrash() async {
        await perform { try await library.store.deleteFromTrash(nil) }
    }
}
