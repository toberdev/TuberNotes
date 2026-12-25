import Foundation
import Testing
@testable import TNLibrary
@testable import TNModel

/// An item at a path, as the tree read gives it.
private func treeItem(_ path: String, _ kind: ItemKind = .notebook, modified: Double = 0) -> LibraryItem {
    LibraryItem(
        id: path, name: LibraryStore.displayName(ofPath: path), kind: kind,
        notebookID: kind == .notebook ? NotebookID() : nil,
        folderID: kind == .folder ? FolderID() : nil,
        decoration: kind == .folder ? .plain : nil,
        fault: nil,
        createdAt: Date(timeIntervalSince1970: 0),
        modifiedAt: Date(timeIntervalSince1970: modified),
        mark: 0
    )
}

@Suite("Library overview: the counts, the folder tree, and the recent notebooks")
struct LibraryOverviewTests {
    // Depth first, a folder before what it holds, as `listTree` lists.
    private let physics = treeItem("Physics", .folder)
    private let week = treeItem("Physics/Week 1", .folder)
    private let waves = treeItem("Physics/Week 1/Waves.tubernotes", modified: 300)
    private let optics = treeItem("Physics/Optics.tubernotes", modified: 100)
    private let personal = treeItem("Personal", .folder)
    private let journal = treeItem("Journal.tubernotes", modified: 200)

    private var tree: [LibraryItem] { [physics, week, waves, optics, personal, journal] }

    @Test("Counts are of notebooks, of starred items, and of what the trash holds")
    func counts() throws {
        let starred: Set<ItemIdentity> = [try #require(journal.identity), try #require(personal.identity)]
        let overview = LibraryOverview(tree: tree, favorites: starred, trashCount: 2)
        #expect(overview.notebookCount == 3)
        #expect(overview.favoriteCount == 2)
        #expect(overview.trashCount == 2)
    }

    @Test("A star on something the tree no longer lists is not counted")
    func starOutsideTheTree() {
        let gone: Set<ItemIdentity> = [.notebook(NotebookID())]
        #expect(LibraryOverview(tree: tree, favorites: gone, trashCount: 0).favoriteCount == 0)
    }

    @Test("Each folder has its depth, the notebooks anywhere under it, and whether it holds a folder")
    func folders() {
        let overview = LibraryOverview(tree: tree, favorites: [], trashCount: 0)
        #expect(overview.folders.map(\.id) == ["Physics", "Physics/Week 1", "Personal"])
        #expect(overview.folders.map(\.depth) == [0, 1, 0])
        #expect(overview.folders.map(\.notebookCount) == [2, 1, 0])
        #expect(overview.folders.map(\.hasSubfolders) == [true, false, false])
        #expect(overview.notebookCount(under: "Physics") == 2)
        #expect(overview.notebookCount(under: "Nowhere") == nil)
    }

    /// "Physics 2" must not count "Physics/…" as its own.
    @Test("A folder whose name starts another's counts only its own notebooks")
    func prefixIsNotContainment() {
        let other = treeItem("Physics 2", .folder)
        let inside = treeItem("Physics 2/Lab.tubernotes")
        let overview = LibraryOverview(tree: tree + [other, inside], favorites: [], trashCount: 0)
        #expect(overview.notebookCount(under: "Physics") == 2)
        #expect(overview.notebookCount(under: "Physics 2") == 1)
    }

    @Test("Recent is every notebook, the latest change first, a name breaking a tie")
    func recent() {
        let twin = treeItem("Atlas.tubernotes", modified: 300)
        let overview = LibraryOverview(tree: tree + [twin], favorites: [], trashCount: 0)
        #expect(overview.recent.map(\.name) == ["Atlas", "Waves", "Journal", "Optics"])
    }

    @Test("A folder shows when every folder above it is open")
    func visibleFolders() {
        let deep = treeItem("Physics/Week 1/Day 2", .folder)
        // In tree order: a folder before what it holds.
        let overview = LibraryOverview(tree: [physics, week, deep, waves, optics, personal, journal], favorites: [], trashCount: 0)
        #expect(overview.visibleFolders(expanded: []).map(\.id) == ["Physics", "Personal"])
        #expect(overview.visibleFolders(expanded: ["Physics"]).map(\.id) == ["Physics", "Physics/Week 1", "Personal"])
        // A folder open under one that is shut stays hidden with it.
        #expect(overview.visibleFolders(expanded: ["Physics/Week 1"]).map(\.id) == ["Physics", "Personal"])
        #expect(overview.visibleFolders(expanded: ["Physics", "Physics/Week 1"]).map(\.id)
            == ["Physics", "Physics/Week 1", "Physics/Week 1/Day 2", "Personal"])
    }

    @Test("A folder's ancestors run from the root down, and the root has none")
    func ancestors() {
        #expect(LibraryOverview.ancestors(of: "Physics/Week 1/Day 2") == ["Physics", "Physics/Week 1"])
        #expect(LibraryOverview.ancestors(of: "Physics").isEmpty)
        #expect(LibraryOverview.ancestors(of: "").isEmpty)
    }
}
