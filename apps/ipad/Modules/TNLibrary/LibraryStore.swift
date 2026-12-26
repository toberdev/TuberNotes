import Foundation
import TNCore
import TNFormat
import TNModel

/// A folder's colour. Named, not bytes: a name maps to something the app can
/// draw differently in light and dark, and a name this build does not ship
/// refuses the folder's record at decode rather than falling back to a colour nobody
/// chose. The mapping to a drawable colour is the app's, because `TNLibrary`
/// may not import SwiftUI (`Docs/Contract.md` — Structure).
///
/// `.neutral` is what every folder drew before decoration existed, and is
/// what "undecorated" means here: a value, not an absence.
package enum FolderColor: String, Codable, Sendable, CaseIterable {
    case neutral, red, orange, yellow, green, blue, purple, pink
}

/// A folder's symbol, by the name its record keeps. A name, not one of a
/// list: which there are is the app's to say (`FolderSymbols`), it draws a
/// folder for one it doesn't know, and the name is kept as it was found, so
/// a folder another iPad gave a newer symbol keeps it (`Docs/Contract.md`,
/// *A folder's symbol is a name*).
package struct FolderSymbol: RawRepresentable, Hashable, Codable, Sendable {
    package let rawValue: String
    package init(rawValue: String) { self.rawValue = rawValue }

    // The first six are named for the system symbols the first version drew.
    package static let folder = FolderSymbol(rawValue: "folder.fill")
    package static let star = FolderSymbol(rawValue: "star.fill")
    package static let heart = FolderSymbol(rawValue: "heart.fill")
    package static let book = FolderSymbol(rawValue: "book.closed.fill")
    package static let briefcase = FolderSymbol(rawValue: "briefcase.fill")
    package static let school = FolderSymbol(rawValue: "graduationcap.fill")
}

/// The pair a cell draws with. Not `Codable`: the two durable keys are flat
/// on `FolderFile`.
package struct FolderDecoration: Sendable, Hashable {
    package let color: FolderColor
    package let symbol: FolderSymbol

    package init(color: FolderColor, symbol: FolderSymbol) {
        self.color = color
        self.symbol = symbol
    }

    /// What a folder gets when it is made and nobody has chosen yet.
    package static let plain = FolderDecoration(color: .neutral, symbol: .folder)
}

/// A folder's identity and decoration: its `folder` field in the space.
package struct FolderFile: Codable, Sendable, Equatable {
    package let formatVersion: UInt32
    package let folderID: FolderID
    package let color: FolderColor
    package let symbol: FolderSymbol
    package static let currentFormatVersion: UInt32 = 1

    package init(folderID: FolderID, decoration: FolderDecoration) {
        self.formatVersion = Self.currentFormatVersion
        self.folderID = folderID
        self.color = decoration.color
        self.symbol = decoration.symbol
    }

    package var decoration: FolderDecoration { FolderDecoration(color: color, symbol: symbol) }
}

package struct FolderID: BrandedID {
    package let raw: UUID
    package init(raw: UUID) { self.raw = raw }
}

package enum ItemKind: String, Sendable, Codable {
    case folder, notebook

    /// What an item of this kind named `name` is called in a path: a
    /// notebook carries the extension its package once did, so a folder
    /// and a notebook may share a name, and a path says which it names.
    package func fileName(for name: String) -> String {
        self == .notebook ? "\(name).\(LibraryStore.notebookExtension)" : name
    }
}

/// Paths from the library's root, the empty string: the names of the
/// folders an item sits in and its own, joined by `/`.
package enum LibraryPath {
    package static func join(_ folder: String, _ name: String) -> String {
        folder.isEmpty ? name : "\(folder)/\(name)"
    }

    package static func parent(of path: String) -> String {
        path.lastIndex(of: "/").map { String(path[..<$0]) } ?? ""
    }
}

/// What an item is, whatever it is called and wherever it sits. A star, a
/// link, or anything else that must survive a rename or a move names an
/// item this way rather than by path.
package enum ItemIdentity: Hashable, Codable, Sendable {
    case notebook(NotebookID)
    case folder(FolderID)
}

/// One entry in a listing. `id` is the relative path under the root.
package struct LibraryItem: Sendable, Equatable, Identifiable {
    package let id: String
    package let name: String
    package let kind: ItemKind
    package let notebookID: NotebookID?
    /// Which kind of notebook it is: one of pages, or a whiteboard, which
    /// every other thing said of a notebook here holds for too.
    package var document: DocumentKind = .notebook
    package let folderID: FolderID?
    /// Nil for a notebook, which has no record to hold one, and for a folder
    /// whose record is unreadable — the same nil that drops `folderID`.
    package let decoration: FolderDecoration?
    /// Why a folder's record could not be read, shown beside the folder.
    /// Nil when it was read, and for a notebook.
    package let fault: LibraryError?
    package let createdAt: Date
    package let modifiedAt: Date
    /// Another one whenever what the notebook holds is not as it was
    /// (`LastSave.mark`), which its date does not say: a page can come in from
    /// another device that changed it earlier. 0 for a folder.
    package let mark: UInt64
    /// Whether the notebook is locked (`NotebookLocks`). A folder never is.
    package var isLocked = false

    package var relativePath: String { id }

    /// The folder this item sits in, empty at the root. Derived from the
    /// path rather than stored, because the path *is* the identity: a
    /// second copy could only disagree with it.
    package var parentPath: String { LibraryPath.parent(of: id) }

    /// Nil when the record that holds the identity is unreadable.
    package var identity: ItemIdentity? {
        if let notebookID { return .notebook(notebookID) }
        if let folderID { return .folder(folderID) }
        return nil
    }
}

/// What a closed notebook's cover is rendered from: its first page, read
/// once. `version` is the notebook's mark, so a change moves the key and the
/// cover re-renders.
package struct CoverSource: Sendable {
    package let pageID: PageID
    package let geometry: PageGeometry
    package let paper: Paper
    package let bytes: PageBytes
    package let version: UInt64
    /// The notebook's own appearance, which a cover resolves as the
    /// notebook would open.
    package let appearance: PageAppearance?
}

/// Where a trashed item came from: its `trashed` field in the space.
package struct TrashOrigin: Codable, Sendable, Equatable {
    package let formatVersion: UInt32
    package let originPathHint: String
    package let originName: String
    package let deletedAt: Date
    package static let currentFormatVersion: UInt32 = 1
}

package struct TrashEntry: Sendable, Equatable, Identifiable {
    /// What was trashed. It has no place in the library, so where its path
    /// would be is its identity as a string, its notebook's or its folder's.
    package let item: LibraryItem
    /// Where the item came from and when, or why its record could not
    /// say, shown in place of the date.
    package let origin: Result<TrashOrigin, LibraryError>
    /// The locked notebooks that would go with it: itself, or those in the
    /// folder it is.
    package let locked: [NotebookID]

    package var id: String { item.id }
    package var name: String { item.name }
    package var kind: ItemKind { item.kind }
    package var notebookID: NotebookID? { item.notebookID }
}

package enum LibraryError: Error, Sendable, Equatable, CustomStringConvertible {
    case invalidName(String)
    case itemNotFound(String)
    case notAFolder(String)
    case notANotebook(String)
    case alreadyExists(String)
    case destinationInsideSource
    case notebookIsOpen(name: String)
    /// An open notebook that was to be duplicated and could not be saved.
    case notSaved(name: String)
    /// An entry whose notebook another entry names (*A `NotebookID` is
    /// minted once and never rewritten*).
    case identityCollision(String)
    /// More was selected than an element may hold.
    case elementTooLarge
    /// The same of a flashcard.
    case cardTooLarge
    /// A record this build cannot read, named by its item (*An unreadable
    /// record refuses only the item it describes*).
    case unreadable(file: String, reason: String)
    case format(FormatFault)
    case goodNotes(GoodNotesFault)
    case spud(SpudFault)
    case io(String)

    /// What the banner says: what went wrong, then what to do when there
    /// is something (`Docs/Writing.md`). An item is named as the library
    /// shows it, not by its path.
    package var description: String {
        switch self {
        case .invalidName(let name):
            name.hasPrefix(".") ? "A name can't start with a period. Choose another name." : "\u{201C}\(name)\u{201D} can't be used as a name."
        case .itemNotFound(let path): "\(Self.shown(path)) isn't in the library anymore."
        case .notAFolder(let path): "\(Self.shown(path)) isn't a folder."
        case .notANotebook(let path): "\(Self.shown(path)) isn't a notebook."
        case .alreadyExists(let path): "There's already something named \(Self.shown(path)) here. Choose another name."
        case .destinationInsideSource: "A folder can't go inside itself."
        case .notebookIsOpen(let name): "\(name) is open. Close it first."
        case .notSaved(let name): "\(name) couldn't be saved, so it wasn't duplicated. Try again."
        case .identityCollision: "Another notebook has the same identity, so this one can't open."
        case .elementTooLarge: "That's too much for one element. Select less of it."
        case .cardTooLarge: "That's too much for one card. Select less of it."
        case .unreadable(let file, let reason): "\(file) can't be read: \(reason)"
        case .format(let fault): fault.description
        case .goodNotes(let fault): fault.description
        case .spud(let fault): fault.description
        case .io(let detail): detail
        }
    }

    private static func shown(_ path: String) -> String { LibraryStore.displayName(ofPath: path) }
}

/// The library: its folders and notebooks, the trash and the stars, all
/// objects in the space's root scope, and each notebook its own scope
/// (`Docs/Format.md`). Paths are what the app names items by: the names of
/// the folders an item sits in and its own, joined by `/`. A path is
/// worked out from the objects at each request and never stored, so a
/// rename or a move rewrites one field, not a tree of paths.
///
/// Every request is one turn of the space's actor, so a check and the
/// commit it guards cannot be split by another request.
package final class LibraryStore: Sendable {
    package static let notebookExtension = "tubernotes"

    package let base: URL
    package let space: SpaceStore
    package var fileSystem: any PackageFileSystem { space.fileSystem }

    package init(base: URL, fileSystem: any PackageFileSystem = PosixFileSystem()) throws(LibraryError) {
        self.base = base
        do {
            // Complete-until-first-unlock: a background save after the
            // device locks must not fail with EPERM.
            try FileManager.default.createDirectory(
                at: base, withIntermediateDirectories: true,
                attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication]
            )
        } catch {
            throw .io("create \(base.path): \(error)")
        }
        do { space = try SpaceStore(base: base, fileSystem: fileSystem) } catch { throw .format(error) }
    }

    /// `Application Support/TuberNotes`: backed up, never file-shared.
    package static func defaultBase() -> URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return support.appendingPathComponent("TuberNotes", isDirectory: true)
    }

    // MARK: Paths and names

    package static func validate(name: String) throws(LibraryError) {
        guard !name.isEmpty, name != ".", name != "..", !name.contains("/"), !name.contains("\0"), !name.hasPrefix(".") else {
            throw .invalidName(name)
        }
    }

    /// How much room the library takes up on the iPad, its trash and its
    /// history too.
    @concurrent
    package func byteCount() async -> Int {
        let keys: Set<URLResourceKey> = [.totalFileAllocatedSizeKey]
        guard let files = FileManager.default.enumerator(at: base, includingPropertiesForKeys: Array(keys)) else { return 0 }
        var total = 0
        while let file = files.nextObject() as? URL { total += (try? file.resourceValues(forKeys: keys).totalFileAllocatedSize) ?? 0 }
        return total
    }

    /// What the item at `path` is called: its last component, without the
    /// extension a notebook carries. A file name is a path of one.
    package static func displayName(ofPath path: String) -> String {
        let last = path.split(separator: "/").last.map(String.init) ?? path
        let suffix = ".\(notebookExtension)"
        return last.hasSuffix(suffix) ? String(last.dropLast(suffix.count)) : last
    }

    // MARK: Requests

    package func notebookStore(at relativePath: String) async throws(LibraryError) -> NotebookStore {
        try await space.libraryNotebookStore(at: relativePath)
    }

    package func list(folder relativePath: String) async throws(LibraryError) -> [LibraryItem] {
        try await space.libraryList(folder: relativePath)
    }

    /// Every item under `folder`, depth first, with full paths: a folder,
    /// then everything inside it, then the next.
    package func listTree(under folder: String) async throws(LibraryError) -> [LibraryItem] {
        try await space.libraryListTree(under: folder)
    }

    /// The whole library in one turn of the space, and put in order off it.
    @concurrent
    package func glance() async throws(LibraryError) -> LibraryGlance {
        let read = try await space.libraryGlance()
        return LibraryGlance(tree: read.tree, favorites: read.favorites, trash: read.trash)
    }

    /// The folders directly inside `relativePath`, for a destination picker.
    package func listFolders(in relativePath: String) async throws(LibraryError) -> [LibraryItem] {
        try await space.libraryList(folder: relativePath).filter { $0.kind == .folder }
    }

    package func createFolder(named name: String, in folder: String, decoration: FolderDecoration = .plain) async throws(LibraryError) -> LibraryItem {
        try await space.libraryCreateFolder(named: name, in: folder, decoration: decoration)
    }

    package func folderFile(of folder: String) async throws(LibraryError) -> FolderFile {
        try await space.libraryFolderFile(of: folder)
    }

    package func folderID(of folder: String) async -> FolderID? {
        try? await space.libraryFolderFile(of: folder).folderID
    }

    /// A new one-page notebook, its page US Letter and blank paper unless
    /// told otherwise, named as asked or with the first free suffix after it.
    package func createNotebook(
        named name: String, in folder: String,
        geometry: PageGeometry = .letter, paper: PageTemplate = .blank
    ) async throws(LibraryError) -> LibraryItem {
        try await space.libraryCreateNotebook(named: name, in: folder, geometry: geometry, paper: paper)
    }

    /// A notebook already in the space, made whole outside the library,
    /// entered in `folder` under the first free name after `name`. One made
    /// from a locked notebook is locked too.
    package func enter(_ notebook: NotebookID, named name: String, in folder: String, isLocked: Bool = false) async throws(LibraryError) -> LibraryItem {
        try await space.libraryEnter(notebook, named: name, in: folder, isLocked: isLocked)
    }

    /// A notebook that was being made and never entered, gone again.
    package func abandon(_ notebook: NotebookID) async throws(LibraryError) {
        try await space.libraryDrop(notebook)
    }

    package func rename(at relativePath: String, to newName: String) async throws(LibraryError) -> LibraryItem {
        try await space.libraryRename(at: relativePath, to: newName)
    }

    package func move(at relativePath: String, toFolder folder: String) async throws(LibraryError) -> LibraryItem {
        try await space.libraryMove(at: relativePath, toFolder: folder)
    }

    /// The first page of a closed notebook, in the trash or out of it, with
    /// the version its last save is at.
    package func coverSource(of notebook: NotebookID) async throws(LibraryError) -> CoverSource {
        try await space.libraryCoverSource(of: notebook)
    }

    /// The starred identities, trashed ones included.
    package func favorites() async throws(LibraryError) -> Set<ItemIdentity> {
        try await space.libraryFavorites()
    }

    package func setFavorite(_ identity: ItemIdentity, _ starred: Bool) async throws(LibraryError) {
        try await space.librarySetFavorite(identity, starred)
    }

    /// Which notebook is at `relativePath`, and whether it is locked.
    package func lock(at relativePath: String) async throws(LibraryError) -> (notebook: NotebookID, isLocked: Bool) {
        try await space.libraryLock(at: relativePath)
    }

    package func setLocked(_ notebook: NotebookID, _ isLocked: Bool) async throws(LibraryError) {
        try await space.librarySetLocked(notebook, isLocked)
    }

    /// Every starred item that is not in the trash, in tree order.
    package func listFavorites() async throws(LibraryError) -> [LibraryItem] {
        let starred = try await favorites()
        guard !starred.isEmpty else { return [] }
        return try await listTree(under: "").filter { $0.identity.map(starred.contains) ?? false }
    }

    package func setDecoration(_ decoration: FolderDecoration, at relativePath: String) async throws(LibraryError) {
        try await space.librarySetDecoration(decoration, at: relativePath)
    }

    package func trash(at relativePath: String) async throws(LibraryError) -> TrashEntry {
        try await space.libraryTrash(at: relativePath)
    }

    package func listTrash() async throws(LibraryError) -> [TrashEntry] {
        try await space.libraryListTrash()
    }

    /// Back where it was, under its own name or the first free suffix after
    /// it; at the root when the folder it was in is gone.
    package func recover(_ entry: TrashEntry) async throws(LibraryError) -> LibraryItem {
        try await space.libraryRecover(entry)
    }

    /// Every item in the trash, deleted for good: a notebook's patches and
    /// assets leave this device.
    package func emptyTrash() async throws(LibraryError) {
        try await deleteFromTrash(nil)
        try await finishDeleting()
    }

    package func deletePermanently(_ entry: TrashEntry) async throws(LibraryError) {
        try await deleteFromTrash([entry])
        try await finishDeleting()
    }

    /// `entries`, or everything, gone from the trash for good, in one moment
    /// however much it is. What the notebooks held is still on this device
    /// until `finishDeleting`.
    package func deleteFromTrash(_ entries: [TrashEntry]?) async throws(LibraryError) {
        try await space.libraryDelete(entries.map { Set($0.map(\.id)) })
    }

    /// The patches and assets of every notebook deleted for good here gone too,
    /// those of a time the app was closed before it was through among them.
    /// A few at a time, with whatever else is asked of the library in between.
    package func finishDeleting() async throws(LibraryError) {
        while try await space.libraryDropDeleted() {}
    }

    /// A copy with its own identities, in the same folder as `name copy`.
    package func duplicateNotebook(at relativePath: String) async throws(LibraryError) -> LibraryItem {
        try await space.libraryDuplicate(at: relativePath)
    }

    /// Every notebook identity, live by path and trashed by entry.
    package func scanIdentities() async throws(LibraryError) -> IdentityIndex {
        try await space.libraryIdentities()
    }
}

// MARK: The library's objects, on the space's actor

/// Field names (`Docs/Format.md`, *What the app's objects are*).
enum LibraryField {
    static let folder = "folder"
    static let entry = "entry"
    static let name = "name"
    static let notebook = "notebook"
    static let starred = "starred"
    static let locked = "locked"
    static let trashed = "trashed"
    static let created = "created"
}

/// One folder or notebook entry, as the space holds it.
struct Item {
    let id: UUID
    let kind: ItemKind
    let name: String
    let parent: UUID?
    /// False once it is deleted for good.
    let isAlive: Bool
    let fields: [String: Data]

    var fileName: String { kind.fileName(for: name) }
    var isTrashed: Bool { fields[LibraryField.trashed] != nil }
    var isStarred: Bool { fields[LibraryField.starred] != nil }
    /// Whatever the field holds, one that is there locks.
    var isLocked: Bool { kind == .notebook && fields[LibraryField.locked] != nil }

    var notebookID: NotebookID? {
        guard kind == .notebook, let bytes = fields[LibraryField.notebook], bytes.count == 16 else { return nil }
        let b = Array(bytes)
        return NotebookID(raw: UUID(uuid: (b[0], b[1], b[2], b[3], b[4], b[5], b[6], b[7], b[8], b[9], b[10], b[11], b[12], b[13], b[14], b[15])))
    }

    /// The folder's record, or why it cannot be read: it is missing, at
    /// another version, or names a color this build does not
    /// ship. The fault costs the folder its identity, which costs it its
    /// star and its decoration, and nothing else.
    var folderFile: Result<FolderFile, LibraryError> {
        guard kind == .folder else { return .failure(.notAFolder(name)) }
        return Self.record(FolderFile.self, fields[LibraryField.folder], version: FolderFile.currentFormatVersion, of: name)
    }

    var origin: Result<TrashOrigin, LibraryError> {
        Self.record(TrashOrigin.self, fields[LibraryField.trashed], version: TrashOrigin.currentFormatVersion, of: name)
    }

    /// A record read version first, so a newer one refuses by its number
    /// and not by a key it added.
    static func record<T: Codable>(_ type: T.Type, _ bytes: Data?, version: UInt32, of name: String) -> Result<T, LibraryError> {
        guard let bytes else { return .failure(.unreadable(file: name, reason: "no record")) }
        do throws(FormatFault) {
            let top = try Codecs.topLevelObject(of: bytes)
            guard let found = top["formatVersion"] as? UInt32 else { throw .missingKey("formatVersion") }
            if found > version { throw .newerFormat(found: found) }
            if found < version { throw .olderFormat(found: found) }
            return .success(try Codecs.decodeStrict(type, from: bytes))
        } catch {
            return .failure(.unreadable(file: name, reason: error.description))
        }
    }

    var identity: ItemIdentity? {
        switch kind {
        case .notebook: notebookID.map(ItemIdentity.notebook)
        case .folder: (try? folderFile.get()).map { .folder($0.folderID) }
        }
    }

    /// What a trash entry is named by: its notebook's or its folder's
    /// identity, as a string.
    var trashID: String {
        switch kind {
        case .notebook: notebookID?.description ?? id.uuidString
        case .folder: (try? folderFile.get())?.folderID.description ?? id.uuidString
        }
    }
}

/// The whole library, read in one request.
struct Snapshot {
    let root: UUID
    var items: [UUID: Item] = [:]
    var children: [UUID: [UUID]] = [:]
    /// The notebooks an entry locks. Two entries may name one after a merge,
    /// and it is one notebook behind both.
    var locked: Set<NotebookID> = []

    /// In the tree and not in the trash, nor under anything that is.
    func isLive(_ id: UUID) -> Bool {
        var at: UUID? = id
        var steps = 0
        while let current = at, current != root {
            guard let item = items[current], !item.isTrashed, steps < 64 else { return false }
            at = item.parent
            steps += 1
        }
        return at == root
    }

    func path(of id: UUID) -> String {
        var names: [String] = []
        var at: UUID? = id
        while let current = at, current != root, let item = items[current], names.count < 64 {
            names.append(item.fileName)
            at = item.parent
        }
        return names.reversed().joined(separator: "/")
    }

    /// The live items directly in `parent`, by name.
    func live(in parent: UUID) -> [Item] {
        (children[parent] ?? []).compactMap { items[$0] }.filter { !$0.isTrashed }.sorted { $0.fileName < $1.fileName }
    }

    func resolve(_ path: String) -> Item? {
        guard !path.isEmpty else { return nil }
        var parent = root
        var found: Item?
        for component in path.split(separator: "/").map(String.init) {
            guard let next = live(in: parent).first(where: { $0.fileName == component }) else { return nil }
            found = next
            parent = next.id
        }
        return found
    }

    /// The folder at `path`, the root for the empty path.
    func folder(_ path: String) throws(LibraryError) -> UUID {
        if path.isEmpty { return root }
        guard let item = resolve(path), item.kind == .folder else { throw .notAFolder(path) }
        return item.id
    }

    func item(_ path: String) throws(LibraryError) -> Item {
        guard let item = resolve(path) else { throw .itemNotFound(path) }
        return item
    }

    /// `name`, or the first free `name (1)`, `name (2)` and so on among the
    /// live items in `parent` (*A taken name becomes `Name (n)`*).
    func freeName(_ name: String, kind: ItemKind, in parent: UUID) -> String {
        let taken = Set(live(in: parent).map(\.fileName))
        var candidate = name
        var count = 0
        while taken.contains(kind.fileName(for: candidate)) {
            count += 1
            candidate = "\(name) (\(count))"
        }
        return candidate
    }

    /// Every item trashed itself: what the trash lists. One trashed inside
    /// a folder trashed after it is an entry of its own, as it was before.
    var trashed: [Item] {
        items.values.filter(\.isTrashed).sorted { $0.trashID < $1.trashID }
    }

    /// The item and what went to the trash with it: everything under it
    /// but what was trashed on its own, and what is under that.
    func entry(of id: UUID) -> [Item] {
        guard let item = items[id] else { return [] }
        return [item] + (children[id] ?? []).filter { items[$0]?.isTrashed == false }.flatMap { entry(of: $0) }
    }

    /// The locked notebooks that would go with the item at `id` if it were
    /// deleted for good.
    func locked(within id: UUID) -> [NotebookID] { entry(of: id).compactMap(\.notebookID).filter(locked.contains) }

    /// The items trashed on their own somewhere under `id`.
    func trashedWithin(_ id: UUID) -> [Item] {
        (children[id] ?? []).compactMap { items[$0] }.flatMap { child in
            child.isTrashed ? [child] : trashedWithin(child.id)
        }
    }
}

extension SpaceStore {
    /// `includingDead` reads what was deleted for good too, for the merge
    /// with another device's library alone.
    func snapshot(includingDead dead: Bool = false) throws(LibraryError) -> Snapshot {
        let root = space.root
        let nodes: [SpaceNode]
        do { nodes = try space.tree(root, includingDead: dead) } catch { throw .format(.space(error)) }
        var snapshot = Snapshot(root: root)
        for node in nodes.dropFirst() {
            let kind: ItemKind
            switch node.kind {
            case LibraryField.folder: kind = .folder
            case LibraryField.entry: kind = .notebook
            default: continue
            }
            let name = node.fields[LibraryField.name].map { String(decoding: $0, as: UTF8.self) } ?? ""
            let item = Item(id: node.id, kind: kind, name: name, parent: node.parent, isAlive: node.alive, fields: node.fields)
            snapshot.items[node.id] = item
            if item.isLocked, let notebook = item.notebookID { snapshot.locked.insert(notebook) }
            if let parent = node.parent { snapshot.children[parent, default: []].append(node.id) }
        }
        return snapshot
    }

    func commitLibrary(_ build: (inout SpaceSets) throws(SpaceFault) -> Void) throws(LibraryError) {
        do { try space.commit(scope: space.root, build) } catch { throw .format(.space(error)) }
    }

    private func listing(_ item: Item, in snapshot: Snapshot) -> LibraryItem {
        listing(item, at: snapshot.path(of: item.id), in: snapshot)
    }

    private func trashEntry(_ item: Item, from origin: Result<TrashOrigin, LibraryError>, in snapshot: Snapshot) -> TrashEntry {
        TrashEntry(item: listing(item, at: item.trashID, in: snapshot), origin: origin, locked: snapshot.locked(within: item.id))
    }

    private func listing(_ item: Item, at path: String, in snapshot: Snapshot) -> LibraryItem {
        switch item.kind {
        case .folder:
            let file = item.folderFile
            let created = SpaceStore.decodeDate(item.fields[LibraryField.created]) ?? .distantPast
            return LibraryItem(
                id: path, name: item.name, kind: .folder, notebookID: nil,
                folderID: try? file.get().folderID, decoration: try? file.get().decoration,
                fault: { if case .failure(let fault) = file { fault } else { nil } }(), createdAt: created, modifiedAt: created, mark: 0
            )
        case .notebook:
            let notebookID = item.notebookID
            let created = notebookID.flatMap { try? space.field(Field.created, of: $0.raw) }.flatMap(SpaceStore.decodeDate) ?? .distantPast
            let last = notebookID.flatMap { try? space.lastSave(in: $0.raw) }
            return LibraryItem(
                id: path, name: item.name, kind: .notebook, notebookID: notebookID,
                document: notebookID.flatMap { try? document($0) } ?? .notebook,
                folderID: nil, decoration: nil, fault: nil, createdAt: created, modifiedAt: last?.time ?? created, mark: last?.mark ?? 0,
                isLocked: notebookID.map(snapshot.locked.contains) ?? item.isLocked
            )
        }
    }

    // MARK: The tree

    package func libraryNotebookStore(at relativePath: String) throws(LibraryError) -> NotebookStore {
        let item = try snapshot().item(relativePath)
        guard item.kind == .notebook, let notebookID = item.notebookID else { throw .notANotebook(relativePath) }
        return NotebookStore(space: self, notebookID: notebookID)
    }

    package func libraryList(folder relativePath: String) throws(LibraryError) -> [LibraryItem] {
        let snapshot = try snapshot()
        let parent = try snapshot.folder(relativePath)
        return snapshot.live(in: parent).map { listing($0, in: snapshot) }
    }

    package func libraryListTree(under folder: String) throws(LibraryError) -> [LibraryItem] {
        let snapshot = try snapshot()
        return tree(under: try snapshot.folder(folder), in: snapshot)
    }

    private func tree(under parent: UUID, in snapshot: Snapshot) -> [LibraryItem] {
        snapshot.live(in: parent).flatMap { item in
            [listing(item, in: snapshot)] + (item.kind == .folder ? tree(under: item.id, in: snapshot) : [])
        }
    }

    /// Everything Home shows, of one snapshot: the tree, the stars and the
    /// trash, which read apart could each be of another moment.
    package func libraryGlance() throws(LibraryError) -> (tree: [LibraryItem], favorites: Set<ItemIdentity>, trash: [TrashEntry]) {
        let snapshot = try snapshot()
        return (tree(under: snapshot.root, in: snapshot), favorites(in: snapshot), trash(in: snapshot))
    }

    package func libraryCreateFolder(named name: String, in folder: String, decoration: FolderDecoration) throws(LibraryError) -> LibraryItem {
        try LibraryStore.validate(name: name)
        let snapshot = try snapshot()
        let parent = try snapshot.folder(folder)
        let free = snapshot.freeName(name, kind: .folder, in: parent)
        let id = FolderID()
        let record: Data
        do { record = try Codecs.encode(FolderFile(folderID: id, decoration: decoration)) } catch { throw .format(error) }
        try commitLibrary { sets in
            sets.kind(id.raw, LibraryField.folder)
            sets.place(id.raw, under: parent)
            sets.set(id.raw, LibraryField.name, Data(free.utf8))
            sets.set(id.raw, LibraryField.folder, record)
            sets.set(id.raw, LibraryField.created, SpaceStore.encode(Date()))
        }
        return try libraryItem(id.raw)
    }

    private func libraryItem(_ id: UUID) throws(LibraryError) -> LibraryItem {
        let snapshot = try snapshot()
        guard let item = snapshot.items[id] else { throw .itemNotFound(id.uuidString) }
        return listing(item, in: snapshot)
    }

    package func libraryFolderFile(of folder: String) throws(LibraryError) -> FolderFile {
        let item = try snapshot().item(folder)
        guard item.kind == .folder else { throw .notAFolder(folder) }
        return try item.folderFile.get()
    }

    package func libraryCreateNotebook(named name: String, in folder: String, geometry: PageGeometry, paper: PageTemplate) throws(LibraryError) -> LibraryItem {
        try LibraryStore.validate(name: name)
        let snapshot = try snapshot()
        let parent = try snapshot.folder(folder)
        let index = NotebookIndex.new(notebookID: NotebookID(), firstPage: PageID(), createdAt: Date(), geometry: geometry, paper: paper)
        do throws(FormatFault) {
            // The page's own copy of what its paper prints, before the paper
            // names it.
            if let artwork = paper.artwork { try writeAsset(try readTemplateAsset(artwork.asset), artwork.asset, of: index.notebookID) }
            try createNotebook(index)
        } catch {
            throw .format(error)
        }
        return try enter(index.notebookID, named: snapshot.freeName(name, kind: .notebook, in: parent), in: parent)
    }

    package func libraryEnter(_ notebook: NotebookID, named name: String, in folder: String, isLocked: Bool = false) throws(LibraryError) -> LibraryItem {
        try LibraryStore.validate(name: name)
        let snapshot = try snapshot()
        let parent = try snapshot.folder(folder)
        // One brought back from a backup after it was deleted for good has
        // the lock it had: the entry that is gone still says so.
        let wasLocked = try self.snapshot(includingDead: true).locked.contains(notebook)
        return try enter(notebook, named: snapshot.freeName(name, kind: .notebook, in: parent), in: parent, isLocked: isLocked || wasLocked)
    }

    /// The notebook's entry in the library: a second patch, in the root
    /// scope. A crash between the two leaves a notebook no entry names,
    /// which nothing lists and nothing loses.
    private func enter(_ notebook: NotebookID, named name: String, in parent: UUID, isLocked: Bool = false) throws(LibraryError) -> LibraryItem {
        let id = Space.mint()
        let identity = withUnsafeBytes(of: notebook.raw.uuid) { Data($0) }
        try commitLibrary { sets in
            sets.kind(id, LibraryField.entry)
            sets.place(id, under: parent)
            sets.set(id, LibraryField.name, Data(name.utf8))
            sets.set(id, LibraryField.notebook, identity)
            // In the patch that lists it, so it is never listed without.
            if isLocked { sets.set(id, LibraryField.locked, Data([1])) }
        }
        return try libraryItem(id)
    }

    package func libraryRename(at relativePath: String, to newName: String) throws(LibraryError) -> LibraryItem {
        try LibraryStore.validate(name: newName)
        let snapshot = try snapshot()
        let item = try snapshot.item(relativePath)
        guard item.kind.fileName(for: newName) != item.fileName else { return listing(item, in: snapshot) }
        let parent = item.parent ?? snapshot.root
        if snapshot.live(in: parent).contains(where: { $0.fileName == item.kind.fileName(for: newName) }) {
            throw .alreadyExists(newName)
        }
        try commitLibrary { sets in sets.set(item.id, LibraryField.name, Data(newName.utf8)) }
        return try libraryItem(item.id)
    }

    package func libraryMove(at relativePath: String, toFolder folder: String) throws(LibraryError) -> LibraryItem {
        let snapshot = try snapshot()
        let item = try snapshot.item(relativePath)
        let destination = try snapshot.folder(folder)
        if item.kind == .folder, folder == relativePath || folder.hasPrefix(relativePath + "/") { throw .destinationInsideSource }
        // Into the folder it is already in is nothing happening, not a
        // collision with itself.
        guard destination != (item.parent ?? snapshot.root) else { return listing(item, in: snapshot) }
        if snapshot.live(in: destination).contains(where: { $0.fileName == item.fileName }) { throw .alreadyExists(item.fileName) }
        try commitLibrary { sets in sets.place(item.id, under: destination) }
        return try libraryItem(item.id)
    }

    package func libraryCoverSource(of notebook: NotebookID) throws(LibraryError) -> CoverSource {
        do throws(FormatFault) {
            let loaded = try load(notebook)
            guard let record = loaded.index.pages.first else { throw FormatFault.indexInvalid(.noPages) }
            let bytes = try loadPage(record.id, of: notebook)
            return CoverSource(
                pageID: record.id, geometry: record.geometry, paper: record.paper, bytes: bytes,
                version: try lastSave(of: notebook)?.mark ?? 0, appearance: loaded.index.appearance
            )
        } catch {
            throw .format(error)
        }
    }

    // MARK: Stars and decoration

    package func libraryFavorites() throws(LibraryError) -> Set<ItemIdentity> {
        favorites(in: try snapshot())
    }

    private func favorites(in snapshot: Snapshot) -> Set<ItemIdentity> {
        Set(snapshot.items.values.filter(\.isStarred).compactMap(\.identity))
    }

    package func librarySetFavorite(_ identity: ItemIdentity, _ starred: Bool) throws(LibraryError) {
        let snapshot = try snapshot()
        let found = snapshot.items.values.filter { $0.identity == identity }.sorted { $0.id.uuidString < $1.id.uuidString }
        guard !found.isEmpty else { throw .itemNotFound("\(identity)") }
        try commitLibrary { sets in
            for item in found where item.isStarred != starred {
                sets.set(item.id, LibraryField.starred, starred ? Data([1]) : nil)
            }
        }
    }

    package func libraryLock(at relativePath: String) throws(LibraryError) -> (notebook: NotebookID, isLocked: Bool) {
        let snapshot = try snapshot()
        let item = try snapshot.item(relativePath)
        guard item.kind == .notebook, let notebook = item.notebookID else { throw .notANotebook(relativePath) }
        return (notebook, snapshot.locked.contains(notebook))
    }

    /// On every entry that names it, those deleted for good too, so a lock
    /// that was taken off does not come back with one of them.
    package func librarySetLocked(_ notebook: NotebookID, _ isLocked: Bool) throws(LibraryError) {
        let found = try snapshot(includingDead: true).items.values.filter { $0.notebookID == notebook }.sorted { $0.id.uuidString < $1.id.uuidString }
        guard found.contains(where: \.isAlive) else { throw .itemNotFound("\(notebook)") }
        try commitLibrary { sets in
            for item in found where item.isLocked != isLocked { sets.set(item.id, LibraryField.locked, isLocked ? Data([1]) : nil) }
        }
    }

    package func librarySetDecoration(_ decoration: FolderDecoration, at relativePath: String) throws(LibraryError) {
        let item = try snapshot().item(relativePath)
        guard item.kind == .folder else { throw .notAFolder(relativePath) }
        let current = try item.folderFile.get()
        let record: Data
        do { record = try Codecs.encode(FolderFile(folderID: current.folderID, decoration: decoration)) } catch { throw .format(error) }
        try commitLibrary { sets in sets.set(item.id, LibraryField.folder, record) }
    }

    // MARK: Trash

    package func libraryTrash(at relativePath: String) throws(LibraryError) -> TrashEntry {
        let snapshot = try snapshot()
        let item = try snapshot.item(relativePath)
        let origin = TrashOrigin(
            formatVersion: TrashOrigin.currentFormatVersion,
            originPathHint: LibraryPath.parent(of: relativePath),
            originName: item.fileName,
            deletedAt: Date()
        )
        let record: Data
        do { record = try Codecs.encode(origin) } catch { throw .format(error) }
        try commitLibrary { sets in sets.set(item.id, LibraryField.trashed, record) }
        return trashEntry(item, from: .success(origin), in: snapshot)
    }

    package func libraryListTrash() throws(LibraryError) -> [TrashEntry] {
        trash(in: try snapshot())
    }

    private func trash(in snapshot: Snapshot) -> [TrashEntry] {
        snapshot.trashed.map { trashEntry($0, from: $0.origin, in: snapshot) }
    }

    private func trashed(_ entry: TrashEntry, in snapshot: Snapshot) throws(LibraryError) -> Item {
        guard let item = snapshot.trashed.first(where: { $0.trashID == entry.id }) else { throw .itemNotFound(entry.id) }
        return item
    }

    package func libraryRecover(_ entry: TrashEntry) throws(LibraryError) -> LibraryItem {
        let snapshot = try snapshot()
        let item = try trashed(entry, in: snapshot)
        // Back into the folder it was trashed from if that is still in the
        // library, wherever it has moved since; else the root.
        let parent = item.parent.flatMap { $0 == snapshot.root || snapshot.isLive($0) ? $0 : nil } ?? snapshot.root
        let name = snapshot.freeName(item.name, kind: item.kind, in: parent)
        try commitLibrary { sets in
            sets.set(item.id, LibraryField.trashed, nil)
            if parent != item.parent { sets.place(item.id, under: parent) }
            if name != item.name { sets.set(item.id, LibraryField.name, Data(name.utf8)) }
        }
        return try libraryItem(item.id)
    }

    /// The entries of `ids`, or all there are, die in the library, in one
    /// patch. An item trashed on its own inside one stays in the trash, moved
    /// to the root, where a dead folder cannot hide it. Everything in an entry
    /// is marked, not the entry alone, so another iPad can tell what went with
    /// a folder from what was put in it there meanwhile.
    ///
    /// The notebooks in them are written down first, for `libraryDropDeleted`.
    package func libraryDelete(_ ids: Set<String>?) throws(LibraryError) {
        let snapshot = try snapshot()
        let going = snapshot.trashed.filter { ids?.contains($0.trashID) ?? true }
        let entries = going.flatMap { snapshot.entry(of: $0.id) }
        let kept = Set(going.flatMap { snapshot.trashedWithin($0.id) }.map(\.id)).subtracting(going.map(\.id))
        try setDeleted(deleted.union(entries.compactMap(\.notebookID)))
        let root = snapshot.root
        try commitLibrary { sets in
            for other in kept { sets.place(other, under: root) }
            for inside in entries { sets.alive(inside.id, false) }
        }
        // One another window or iPad saw to first stops none of the rest.
        if let missing = ids?.subtracting(going.map(\.trashID)).min() { throw .itemNotFound(missing) }
    }

    private static let deletedKey = "library/deleted"

    /// The notebooks deleted for good here that are still on this device, or
    /// were about to be when the app was closed.
    var deleted: Set<NotebookID> {
        let ids = localValue(Self.deletedKey).flatMap { try? JSONDecoder().decode([UUID].self, from: $0) } ?? []
        return Set(ids.map(NotebookID.init(raw:)))
    }

    private func setDeleted(_ notebooks: Set<NotebookID>) throws(LibraryError) {
        do {
            let ids = notebooks.map(\.raw).sorted { $0.uuidString < $1.uuidString }
            try setLocalValue(ids.isEmpty ? nil : JSONEncoder().encode(ids), for: Self.deletedKey)
        } catch let fault as FormatFault {
            throw .format(fault)
        } catch {
            throw .format(.invalidWrite("what was deleted: \(error)"))
        }
    }

    /// How many go in one turn of this actor.
    private static let deletedAtOnce = 20

    /// Some of `deleted` gone from this device, scopes and assets, and whether
    /// there are more. One an entry in the library still names is left whole:
    /// it was never deleted, or another iPad brought it back.
    package func libraryDropDeleted() throws(LibraryError) -> Bool {
        let deleted = deleted
        guard !deleted.isEmpty else { return false }
        let kept = Set(try libraryDocuments().filter { $0.state == .kept }.map(\.id))
        let some = deleted.subtracting(kept).sorted { $0.raw.uuidString < $1.raw.uuidString }.prefix(Self.deletedAtOnce)
        do { try dropPatches(of: Array(some)) } catch { throw .format(error) }
        for notebook in some {
            // A file that would not go is tried no more: nothing names it.
            do { try dropBeside(notebook) } catch { TNLog.event(.library, "files of \(notebook), deleted, are still here: \(error)") }
            try? FileManager.default.removeItem(at: assetsDirectory(of: notebook))
        }
        let left = deleted.subtracting(kept).subtracting(some)
        try setDeleted(left)
        return !left.isEmpty
    }

    /// A notebook gone from this device: its scope, and its assets with the
    /// directory they were in.
    package func libraryDrop(_ notebook: NotebookID) throws(LibraryError) {
        do { try dropNotebook(notebook) } catch { throw .format(error) }
        try? FileManager.default.removeItem(at: assetsDirectory(of: notebook))
    }

    // MARK: Duplicate

    /// A copy with identities of its own, of whichever kind of document is
    /// at `relativePath` (`DocumentCopy`), so the two never share an object
    /// in the space. A page's layer that does not read is copied as it is
    /// held, so the copy refuses that page as the original does.
    package func libraryDuplicate(at relativePath: String) throws(LibraryError) -> LibraryItem {
        let snapshot = try snapshot()
        let item = try snapshot.item(relativePath)
        guard item.kind == .notebook, let source = item.notebookID else { throw .notANotebook(relativePath) }
        let copy: DocumentCopy
        do { copy = try self.copy(of: source) } catch { throw .format(error) }
        do throws(FormatFault) {
            try copyAssets(from: source, to: copy.id)
            try write(copy)
            try copyRecordings(from: source, to: copy.id)
        } catch {
            try? libraryDrop(copy.id)
            throw .format(error)
        }
        let parent = item.parent ?? snapshot.root
        // The same pages, so the same lock.
        return try enter(
            copy.id, named: snapshot.freeName("\(item.name) copy", kind: .notebook, in: parent), in: parent, isLocked: snapshot.locked.contains(source)
        )
    }

    private func copyAssets(from source: NotebookID, to copy: NotebookID) throws(FormatFault) {
        let from = assetsDirectory(of: source)
        let to = assetsDirectory(of: copy)
        guard FileManager.default.fileExists(atPath: from.path) else { return }
        do {
            try FileManager.default.copyItem(at: from, to: to)
        } catch {
            throw .invalidWrite("copy assets of \(source): \(error)")
        }
    }

    // MARK: Identities

    package func libraryIdentities() throws(LibraryError) -> IdentityIndex {
        let snapshot = try snapshot()
        var index = IdentityIndex()
        for item in snapshot.items.values.sorted(by: { snapshot.path(of: $0.id) < snapshot.path(of: $1.id) }) where item.kind == .notebook && snapshot.isLive(item.id) {
            guard let id = item.notebookID else { continue }
            let path = snapshot.path(of: item.id)
            if index.live[id] == nil { index.live[id] = path } else { index.collisions[path] = id }
        }
        for item in snapshot.trashed {
            if let id = item.notebookID { index.trashed[id] = item.trashID }
        }
        for item in snapshot.items.values {
            if let id = item.notebookID { index.locks[id] = snapshot.locked.contains(id) }
        }
        return index
    }
}

/// `notebookID` to relative path, plus the trashed ones by entry and the
/// paths that name a notebook another path already does. In memory only;
/// rebuilt by reading the library.
package struct IdentityIndex: Sendable, Equatable {
    package var live: [NotebookID: String] = [:]
    package var trashed: [NotebookID: String] = [:]
    /// Each path found after the first under its identity.
    package var collisions: [String: NotebookID] = [:]
    /// Every notebook an entry names, in the trash or in a folder there too,
    /// and whether it is locked.
    package var locks: [NotebookID: Bool] = [:]

    package enum Resolution: Sendable, Equatable {
        case live(path: String)
        case trashed(container: String)
        case collided
        case missing
    }

    package func resolve(_ id: NotebookID) -> Resolution {
        if collisions.values.contains(id) { return .collided }
        if let path = live[id] { return .live(path: path) }
        if let container = trashed[id] { return .trashed(container: container) }
        return .missing
    }
}
