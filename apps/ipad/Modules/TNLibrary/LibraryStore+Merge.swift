import Foundation
import TNFormat
import TNModel

/// A document as the library names it, for a cloud folder to carry.
package struct LibraryDocument: Sendable, Equatable {
    package enum State: Sendable, Equatable {
        /// In the library or its trash.
        case kept
        /// Deleted for good, here or on another iPad.
        case gone
    }

    package let id: NotebookID
    package let name: String
    package let state: State
}

/// What two libraries becoming one asks of the tree (`Docs/Contract.md`,
/// *Backup and sync*). Each iPad may do it on its own to the same merge, so
/// every choice here comes from what the merge holds and nothing else.
extension SpaceStore {
    /// Every document an entry names, once each, by identity.
    package func libraryDocuments() throws(LibraryError) -> [LibraryDocument] {
        var documents: [NotebookID: LibraryDocument] = [:]
        for item in try snapshot(includingDead: true).items.values.sorted(by: { $0.id.uuidString < $1.id.uuidString }) {
            guard let id = item.notebookID else { continue }
            // Two entries may name one: it is gone when no live one is left.
            if let held = documents[id], held.state == .kept { continue }
            documents[id] = LibraryDocument(id: id, name: item.name, state: item.isAlive ? .kept : .gone)
        }
        return documents.values.sorted { $0.id.raw.uuidString < $1.id.raw.uuidString }
    }

    /// After another iPad's changes came in: a folder two moves put inside
    /// each other goes back to the top level, so does what was put in a
    /// folder deleted meanwhile, and of two items with one name the later
    /// gets a number. Answers whether anything was out of place.
    @discardableResult
    package func librarySettle() throws(LibraryError) -> Bool {
        var changed = false
        while let stray = try strays().first {
            let root = space.root
            try commitLibrary { sets in sets.place(stray, under: root) }
            changed = true
        }
        let loose = try stranded()
        if !loose.isEmpty {
            let root = space.root
            try commitLibrary { sets in for id in loose { sets.place(id, under: root) } }
            changed = true
        }
        let named = try clashes()
        if !named.isEmpty {
            try commitLibrary { sets in for (id, name) in named { sets.set(id, LibraryField.name, Data(name.utf8)) } }
            changed = true
        }
        do { try dropUnprintedArtwork() } catch { throw .format(error) }
        return changed
    }

    private func strays() throws(LibraryError) -> [UUID] {
        do { return try space.strays() } catch { throw .format(.space(error)) }
    }

    /// Live items directly in a deleted folder that hold a document this
    /// iPad has. One whose document is not here is left where it is: it may
    /// have gone with the folder.
    private func stranded() throws(LibraryError) -> [UUID] {
        let snapshot = try snapshot(includingDead: true)
        func holdsDocument(_ item: Item) throws(LibraryError) -> Bool {
            guard item.isAlive else { return false }
            if let id = item.notebookID {
                do { return try document(id) != nil } catch { throw .format(error) }
            }
            for child in snapshot.children[item.id] ?? [] {
                if let child = snapshot.items[child], try holdsDocument(child) { return true }
            }
            return false
        }
        var found: [UUID] = []
        for item in snapshot.items.values.sorted(by: { $0.id.uuidString < $1.id.uuidString }) {
            guard let parent = item.parent, snapshot.items[parent]?.isAlive == false else { continue }
            if try holdsDocument(item) { found.append(item.id) }
        }
        return found
    }

    /// The items to rename, so that no two in a folder have one name.
    /// `children` is in order of birth, which is the same on every iPad.
    private func clashes() throws(LibraryError) -> [(UUID, String)] {
        let snapshot = try snapshot()
        var renamed: [(UUID, String)] = []
        for (_, children) in snapshot.children.sorted(by: { $0.key.uuidString < $1.key.uuidString }) {
            let live = children.compactMap { snapshot.items[$0] }.filter { !$0.isTrashed }
            var taken = Set(live.map(\.fileName))
            var seen = Set<String>()
            for item in live where !seen.insert(item.fileName).inserted {
                var count = 1
                while taken.contains(item.kind.fileName(for: "\(item.name) (\(count))")) { count += 1 }
                let name = "\(item.name) (\(count))"
                taken.insert(item.kind.fileName(for: name))
                renamed.append((item.id, name))
            }
        }
        return renamed
    }

    /// A document deleted for good on another iPad while this one had
    /// changes no one has seen: it goes back to the trash it was deleted
    /// from, so the changes are there to recover.
    package func libraryKeep(_ document: NotebookID) throws(LibraryError) {
        // Deleted here, and only not gone yet.
        guard !deleted.contains(document) else { return }
        let snapshot = try snapshot(includingDead: true)
        let root = snapshot.root
        let entries = snapshot.items.values.filter { $0.notebookID == document }
        try commitLibrary { sets in
            for entry in entries {
                sets.alive(entry.id, true)
                if entry.parent.flatMap({ snapshot.items[$0]?.isAlive }) == false { sets.place(entry.id, under: root) }
            }
        }
    }
}
