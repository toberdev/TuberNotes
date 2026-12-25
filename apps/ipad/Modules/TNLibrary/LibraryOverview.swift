import Foundation
import TNModel

/// The whole library at a glance, worked out from one read of the tree, the
/// stars and the trash: what the sidebar arrangement counts, the folder tree
/// it draws, and the notebooks it offers to jump back into.
///
/// Nothing here is kept anywhere but the browser that read it, and nothing is
/// read that the listing does not already carry. A count is of notebooks,
/// because a folder holding only folders is not somewhere anything was
/// written.
package struct LibraryOverview: Equatable, Sendable {
    /// One folder in the tree, at its depth below the root.
    package struct Folder: Equatable, Sendable, Identifiable {
        package let item: LibraryItem
        /// Zero for a folder at the root.
        package let depth: Int
        /// Notebooks anywhere under it, its subfolders' included.
        package let notebookCount: Int
        /// Whether a folder sits directly inside it, which is what gives it a
        /// disclosure.
        package let hasSubfolders: Bool

        package var id: String { item.relativePath }
    }

    /// Notebooks in the tree, out of the trash.
    package let notebookCount: Int
    /// Starred items in the tree, out of the trash: what Favorites lists.
    package let favoriteCount: Int
    /// What the trash lists.
    package let trashCount: Int
    /// Every folder, in the tree's own depth-first order.
    package let folders: [Folder]
    /// Every notebook, the most recently changed first.
    package let recent: [LibraryItem]

    /// `tree` is `LibraryStore.listTree(under: "")`: depth first, a folder
    /// before what it holds.
    package init(tree: [LibraryItem], favorites: Set<ItemIdentity>, trashCount: Int) {
        let notebooks = tree.filter { $0.kind == .notebook }
        notebookCount = notebooks.count
        favoriteCount = tree.filter { $0.identity.map(favorites.contains) ?? false }.count
        self.trashCount = trashCount
        let folderItems = tree.filter { $0.kind == .folder }
        folders = folderItems.map { folder in
            let prefix = folder.relativePath + "/"
            return Folder(
                item: folder,
                depth: folder.relativePath.split(separator: "/").count - 1,
                notebookCount: notebooks.count { $0.relativePath.hasPrefix(prefix) },
                hasSubfolders: folderItems.contains { $0.parentPath == folder.relativePath }
            )
        }
        // A name breaks a tie, so two notebooks saved in one second keep
        // their places across reloads.
        recent = notebooks.sorted { a, b in
            a.modifiedAt != b.modifiedAt
                ? a.modifiedAt > b.modifiedAt
                : a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
    }

    /// The folders a tree drawn with `expanded` open shows: a folder is
    /// showing when every folder above it is open. A folder at the root
    /// always shows.
    package func visibleFolders(expanded: Set<String>) -> [Folder] {
        folders.filter { folder in
            var parent = folder.item.parentPath
            while !parent.isEmpty {
                if !expanded.contains(parent) { return false }
                parent = LibraryPath.parent(of: parent)
            }
            return true
        }
    }

    /// The notebooks under the folder at `path`, or nil when the tree read
    /// holds no such folder.
    package func notebookCount(under path: String) -> Int? {
        folders.first { $0.item.relativePath == path }?.notebookCount
    }

    /// The folders that must be open for the one at `path` to show: every
    /// folder above it. What the sidebar opens when the listing walks into a
    /// folder, so the place you are in is never hidden in the tree.
    package static func ancestors(of path: String) -> [String] {
        var chain: [String] = []
        var parent = LibraryPath.parent(of: path)
        while !parent.isEmpty {
            chain.insert(parent, at: 0)
            parent = LibraryPath.parent(of: parent)
        }
        return chain
    }
}
