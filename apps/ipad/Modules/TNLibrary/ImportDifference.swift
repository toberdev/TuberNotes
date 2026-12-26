import Foundation
import TNCore
import TNFormat
import TNModel

/// One way a notebook that was brought in isn't what the app it came from
/// had: what kind, how many, and the first page one of them is on
/// (`Docs/GoodNotes.md`, *What the import says is different*).
package struct ImportDifference: Codable, Sendable, Equatable {
    package enum Kind: String, Codable, Sendable, CaseIterable {
        // Not here.
        case lines, pictures, text, things, papers, recordings, outline
        // Here, and not the same.
        case changes, grounds, colors, sizes, dashes, pencil, links
        /// A board that was imported before boards kept their grid, and
        /// changed since.
        case unaligned

        /// Whether it is something the notebook is without.
        package var isMissing: Bool {
            switch self {
            case .lines, .pictures, .text, .things, .papers, .recordings, .outline: true
            case .changes, .grounds, .colors, .sizes, .dashes, .pencil, .links, .unaligned: false
            }
        }
    }

    package let kind: Kind
    package let count: Int
    /// Nil for what is on no page.
    package let page: PageID?

    package init(_ kind: Kind, _ count: Int = 1, on page: PageID? = nil) {
        self.kind = kind
        self.count = count
        self.page = page
    }
}

extension [ImportDifference] {
    /// `found` counted in, each kind once, in the order the kinds are in.
    mutating func add(_ found: [ImportDifference.Kind: Int], on page: PageID?) {
        for kind in ImportDifference.Kind.allCases {
            guard let more = found[kind], more > 0 else { continue }
            if let at = firstIndex(where: { $0.kind == kind }) {
                self[at] = ImportDifference(kind, self[at].count + more, on: self[at].page ?? page)
            } else {
                append(ImportDifference(kind, more, on: page))
            }
        }
        let order = ImportDifference.Kind.allCases
        sort { order.firstIndex(of: $0.kind)! < order.firstIndex(of: $1.kind)! }
    }
}

/// What an import has to tell of the notebooks it saw.
package struct ImportFindings: Sendable, Equatable {
    /// A notebook that came in and isn't just what the other app had.
    package struct Notebook: Codable, Sendable, Equatable, Identifiable {
        package let id: NotebookID
        package let differences: [ImportDifference]

        package init(id: NotebookID, differences: [ImportDifference]) {
            self.id = id
            self.differences = differences
        }
    }

    /// A file that did not come in. There is nothing in the library to ask
    /// for its name.
    package struct Refusal: Codable, Sendable, Equatable, Identifiable {
        package let id: UUID
        package let name: String
        /// The folder it would have gone in.
        package let folder: String
        /// In words, as the banner says it.
        package let reason: String

        package init(name: String, folder: String, reason: String) {
            id = UUID()
            self.name = name
            self.folder = folder
            self.reason = reason
        }
    }

    package var differing: [Notebook] = []
    package var refused: [Refusal] = []
    /// Every notebook that was looked at whole, one with nothing to tell
    /// among them.
    package var looked: [NotebookID] = []
    /// Where a notebook came in, so that what was said of an earlier try is
    /// not said any more.
    package var paths: [String] = []

    package init() {}

    package mutating func take(_ made: GoodNotesImport) {
        guard let id = made.item.notebookID else { return }
        looked.append(id)
        paths.append(made.item.relativePath)
        if !made.differences.isEmpty { differing.append(Notebook(id: id, differences: made.differences)) }
    }
}

/// What imports brought in differently and what they refused, for this
/// library on this device, until the person takes it off (`Docs/Contract.md`,
/// *What came in differently is listed, by notebook*). A notebook is held by
/// its identity, so its name and its place are the library's to say.
@MainActor @Observable
package final class ImportDifferences {
    /// `import/differences` in the space's local table.
    private struct Kept: Codable, Sendable, Equatable {
        var notebooks: [ImportFindings.Notebook] = []
        var refusals: [ImportFindings.Refusal] = []
        /// The notebooks looked at, so that importing the same backup again
        /// does not look at them again.
        var looked: [NotebookID] = []
        /// Those of them looked at since recordings come in; nil for none.
        /// The rest are looked at once more.
        var heard: [NotebookID]?
    }

    /// A notebook on the list, where it is now.
    package struct Listed: Sendable, Equatable, Identifiable {
        package let item: LibraryItem
        package let notebook: ImportFindings.Notebook

        package var id: NotebookID { notebook.id }
    }

    /// The notebooks that are still in the library, by folder and by name.
    package private(set) var listed: [Listed] = []
    package private(set) var refusals: [ImportFindings.Refusal] = []
    package var count: Int { listed.count + refusals.count }

    @ObservationIgnored private let store: LibraryStore
    @ObservationIgnored private var kept: Kept?
    static let key = "import/differences"

    init(store: LibraryStore) { self.store = store }

    /// Read from the library, once, and set beside what is in it now. One
    /// that does not read is as none.
    package func refresh() async {
        let tree = (try? await store.listTree(under: "")) ?? []
        show(await read(), in: tree)
    }

    private func read() async -> Kept {
        if let kept { return kept }
        let data = await store.space.localValue(Self.key)
        // Another turn may have read it, or changed it, meanwhile.
        if let kept { return kept }
        let read = data.flatMap { try? Codecs.decodeStrict(Kept.self, from: $0) } ?? Kept()
        kept = read
        return read
    }

    private func show(_ kept: Kept, in tree: [LibraryItem]) {
        let notebooks = Dictionary(kept.notebooks.map { ($0.id, $0) }, uniquingKeysWith: { $1 })
        listed = tree.compactMap { item in item.notebookID.flatMap { notebooks[$0] }.map { Listed(item: item, notebook: $0) } }
            .sorted { $0.item.relativePath.localizedStandardCompare($1.item.relativePath) == .orderedAscending }
        refusals = kept.refusals
    }

    /// The notebooks an import has looked at, for all that comes in now, and
    /// those one only did before that and which aren't on the list: nothing
    /// was to be said of them, or the person took them off.
    func looked() async -> (whole: Set<NotebookID>, unlisted: Set<NotebookID>) {
        let kept = await read(), whole = Set(kept.heard ?? [])
        return (whole, Set(kept.looked).subtracting(whole).subtracting(kept.notebooks.map(\.id)))
    }

    /// What an import found. A notebook or a file told of again is told of as
    /// it is now, and a file that came in after all is refused no longer.
    package func take(_ found: ImportFindings) async {
        let looked = Set(found.looked), names = Set(found.paths + found.refused.map(Self.path))
        await change { kept in
            kept.notebooks.removeAll { looked.contains($0.id) }
            kept.notebooks += found.differing
            kept.refusals.removeAll { names.contains(Self.path($0)) }
            kept.refusals += found.refused
            func with(_ known: [NotebookID]) -> [NotebookID] { Set(known).union(looked).sorted { $0.raw.uuidString < $1.raw.uuidString } }
            (kept.looked, kept.heard) = (with(kept.looked), with(kept.heard ?? []))
        }
    }

    private static func path(_ refusal: ImportFindings.Refusal) -> String {
        LibraryPath.join(refusal.folder, ItemKind.notebook.fileName(for: refusal.name))
    }

    /// A file called `name` is in `folder` now, whatever was said of it
    /// before.
    package func cameIn(_ name: String, to folder: String) async {
        let path = Self.path(.init(name: name, folder: folder, reason: ""))
        await change { $0.refusals.removeAll { Self.path($0) == path } }
    }

    package func remove(notebook: NotebookID) async { await change { $0.notebooks.removeAll { $0.id == notebook } } }
    package func remove(refusal: UUID) async { await change { $0.refusals.removeAll { $0.id == refusal } } }
    package func removeAll() async {
        await change {
            $0.notebooks = []
            $0.refusals = []
        }
    }

    private func change(_ change: (inout Kept) -> Void) async {
        let was = await read()
        var next = was
        change(&next)
        guard next != was else { return }
        kept = next
        // Off the list at once; what came on is there when the library is read.
        let there = Set(next.notebooks.map(\.id))
        listed.removeAll { !there.contains($0.id) }
        refusals = next.refusals
        await write()
        await refresh()
    }

    /// Writes what is held, one write after another, so that the last is what
    /// stays.
    private func write() async {
        guard !isWriting else { isOwed = true; return }
        isWriting = true
        defer { isWriting = false }
        repeat {
            isOwed = false
            guard let kept else { return }
            do { try await store.space.setLocalValue(try Codecs.encode(kept), for: Self.key) } catch {
                TNLog.event(.lifecycle, "what an import brought in differently couldn't be kept. \(error)")
            }
        } while isOwed
    }
    @ObservationIgnored private var isWriting = false
    @ObservationIgnored private var isOwed = false
}
