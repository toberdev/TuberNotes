import Foundation
import TNModel

/// A place on Home: a collection, or a folder in Documents.
package struct LibraryPlace: Hashable, Sendable {
    package var section: LibrarySection
    package var folder: String

    package init(section: LibrarySection, folder: String) {
        self.section = section
        self.folder = folder
    }

    /// How many folders down it is; a collection is at the top.
    package var depth: Int { section == .documents ? folder.split(separator: "/").count : 0 }

    /// Whether this is a folder somewhere under `other`.
    package func isInside(_ other: LibraryPlace) -> Bool {
        guard section == .documents, other.section == .documents, folder != other.folder else { return false }
        return other.folder.isEmpty || folder.hasPrefix(other.folder + "/")
    }
}

/// The library as it was last read, all of one moment: what is in every
/// folder, the stars and the trash. Home draws any place from it, so a folder
/// opens on what is in it and not on a spinner, and what a place shows is
/// never of the place before it.
package struct LibraryGlance: Equatable, Sendable {
    /// Every item out of the trash, depth first, a folder before what it holds.
    package let tree: [LibraryItem]
    package let favorites: Set<ItemIdentity>
    package let trash: [TrashEntry]
    /// Worked out of the three above.
    package let overview: LibraryOverview
    private let inFolder: [String: [LibraryItem]]

    package init(tree: [LibraryItem], favorites: Set<ItemIdentity>, trash: [TrashEntry]) {
        self.tree = tree
        self.favorites = favorites
        self.trash = trash
        overview = LibraryOverview(tree: tree, favorites: favorites, trashCount: trash.count)
        var inFolder: [String: [LibraryItem]] = ["": []]
        for item in tree {
            if item.kind == .folder { inFolder[item.relativePath, default: []] += [] }
            inFolder[item.parentPath, default: []].append(item)
        }
        self.inFolder = inFolder
    }

    /// What is directly in the folder at `path`, or nil when there is none.
    package func items(in path: String) -> [LibraryItem]? { inFolder[path] }

    /// The item at `path`, or nil when there is none.
    package func item(at path: String) -> LibraryItem? { tree.first { $0.relativePath == path } }

    /// The starred items out of the trash, in the tree's order.
    package var starred: [LibraryItem] { tree.filter { $0.identity.map(favorites.contains) ?? false } }

    package static func == (a: LibraryGlance, b: LibraryGlance) -> Bool {
        a.tree == b.tree && a.favorites == b.favorites && a.trash == b.trash
    }
}
