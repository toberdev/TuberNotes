import Foundation
import TNCore

/// One page's record in the index: identity, geometry, paper. Geometry is
/// chosen at creation and changes only with asset paper on an empty page and
/// by rotating the page; paper may change, and either rewrites the index.
package struct PageRecord: Codable, Sendable, Equatable, Identifiable {
    package let id: PageID
    package let width: Double
    package let height: Double
    /// No key for a page nobody has rotated, so a record written before
    /// pages could be reads as one.
    package let rotation: PageRotation?
    package let paper: Paper
    /// Where a board's marks are, when it says so. Not in a page's JSON, which
    /// no board is written as (`BoardRecord`).
    private var marks: BoardGround.Marks?

    private enum CodingKeys: String, CodingKey { case id, width, height, rotation, paper }

    package init(id: PageID, geometry: PageGeometry, paper: Paper) {
        self.id = id
        self.width = geometry.width
        self.height = geometry.height
        self.rotation = geometry.rotation
        self.paper = paper
    }

    /// A board as the notebook holds it, on the paper its ground is drawn like.
    package init(id: PageID, ground: BoardGround) {
        self.init(id: id, geometry: .board, paper: .drawn(PageTemplate(ground.pattern)))
        marks = ground.marks
    }

    /// A board's ground; nil for a page, and for a board on a paper no ground
    /// is drawn like.
    package var boardGround: BoardGround? {
        guard geometry.isBoard, let kind = BoardGround.Kind.allCases.first(where: { paper == .drawn(PageTemplate($0.pattern)) }) else { return nil }
        return BoardGround(kind, marks: marks)
    }

    /// The same page under another identity.
    package func copied(as id: PageID) -> PageRecord {
        var copy = PageRecord(id: id, geometry: geometry, paper: paper)
        copy.marks = marks
        return copy
    }

    package var geometry: PageGeometry { PageGeometry(width: width, height: height, rotation: rotation) }

    package func with(paper: Paper, geometry: PageGeometry) -> PageRecord {
        var changed = PageRecord(id: id, geometry: geometry, paper: paper)
        changed.marks = marks
        return changed
    }

    /// The asset this record's paper names, if it names one.
    package var paperAsset: AssetRef? { paper.asset }
}

/// One marked page and what it is called. Presence is the mark: there is no
/// `bookmarked: false`. `title` may be empty, a mark nobody named; the
/// outline then shows that page's number, computed from the order.
package struct PageBookmark: Codable, Sendable, Equatable {
    package let page: PageID
    package let title: String

    package init(page: PageID, title: String) {
        self.page = page
        self.title = title
    }
}

/// A page in the notebook's trash: everything the index knew of it, and the
/// page it followed, so that it can go back (`Docs/Contract.md`, *The page
/// trash gives a page back*). Its ink and layers are the page's still.
package struct TrashedPage: Sendable, Equatable, Identifiable {
    package let record: PageRecord
    /// The title of its bookmark, when it had one.
    package let bookmark: String?
    /// The page it followed, which may be in the trash itself; `nil` for
    /// the first page.
    package let after: PageID?
    /// When it was moved, to the second, as the space keeps it.
    package let trashed: Date

    package var id: PageID { record.id }

    package init(record: PageRecord, bookmark: String?, after: PageID?, trashed: Date) {
        self.record = record
        self.bookmark = bookmark
        self.after = after
        self.trashed = Date(timeIntervalSince1970: trashed.timeIntervalSince1970.rounded(.down))
    }
}

/// The index: identity, creation time, the ordered page records, which
/// pages are marked, the side tabs, the tags, the pages in the trash, and how the notebook's pages
/// are drawn when it has a say of its own. No ink, no current page, no zoom cap: those live on the
/// pages, in the device's view state, and in code.
package struct NotebookIndex: Sendable, Equatable {
    package let formatVersion: UInt32
    package let notebookID: NotebookID
    package let createdAt: Date
    package let pages: [PageRecord]
    /// Order here is insertion order and means nothing: the outline reads
    /// `pages` and picks out the marked ones, so it comes out in page order
    /// without this list being kept in it.
    package let bookmarks: [PageBookmark]
    /// In the order they were made. One may name a page in the trash, or one
    /// a merge has not brought yet (`sections`).
    package let tabs: [SideTab]
    /// Which tags are on which page, wherever the page is.
    package let tags: PageTags
    /// Oldest first. None of these is in `pages`.
    package let trash: [TrashedPage]
    /// The notebook's own page appearance, which wins over the pages'
    /// setting; `nil` is a notebook that follows the setting, which is what
    /// every notebook does until someone chooses otherwise. Absent on disk.
    package let appearance: PageAppearance?
    /// A whiteboard's pages are its boards (`Docs/Contract.md`, *A board is
    /// held as a page with no edges*).
    package let kind: DocumentKind

    package static let currentFormatVersion: UInt32 = 1

    package init(
        notebookID: NotebookID, createdAt: Date, pages: [PageRecord], bookmarks: [PageBookmark], tabs: [SideTab] = [], tags: PageTags = PageTags(),
        trash: [TrashedPage] = [], appearance: PageAppearance? = nil, kind: DocumentKind = .notebook
    ) {
        self.formatVersion = Self.currentFormatVersion
        self.notebookID = notebookID
        self.createdAt = createdAt
        self.pages = pages
        self.bookmarks = bookmarks
        self.tabs = tabs
        self.tags = tags
        self.trash = trash
        self.appearance = appearance
        self.kind = kind
    }

    package var pageIDs: [PageID] { pages.map(\.id) }

    package func record(of page: PageID) -> PageRecord? {
        pages.first { $0.id == page }
    }

    /// The record of a page the notebook holds, in its list or its trash.
    package func heldRecord(of page: PageID) -> PageRecord? {
        record(of: page) ?? trash.first { $0.id == page }?.record
    }

    /// Every page the notebook holds, those in the trash last.
    package var heldPageIDs: [PageID] { pageIDs + trash.map(\.id) }

    /// `page` out of the list and into the trash, with its bookmark.
    package func trashing(_ page: PageID, at date: Date) -> NotebookIndex {
        guard let position = pageIDs.firstIndex(of: page) else { TNPrecondition.fail("the trash takes a page in the list: \(page)") }
        // The pages that stood between this one and the one now before it
        // went to the trash first, each naming the one it followed, so
        // restoring them in any order puts them all back in theirs.
        var after = position > 0 ? pages[position - 1].id : nil
        while let gone = trash.first(where: { $0.after == after }) { after = gone.id }
        let item = TrashedPage(
            record: pages[position], bookmark: bookmarks.first { $0.page == page }?.title, after: after, trashed: date
        )
        return withPages(pages.filter { $0.id != page }).withTrash(trash + [item])
    }

    /// `page` out of the trash: after the page it followed, or, when that
    /// one is not in the list, after the one that one followed. One whose
    /// trail ends without a page in the list was first, or followed a page
    /// that is gone: the first goes back to the front and the other to the
    /// end.
    package func restoring(_ page: PageID) -> NotebookIndex {
        guard let item = trash.first(where: { $0.id == page }) else { TNPrecondition.fail("only a page in the trash comes back: \(page)") }
        var restored = pages
        restored.insert(item.record, at: restoredPlace(of: page).place)
        return withPages(restored)
            .withTrash(trash.filter { $0.id != page })
            .withBookmarks(bookmarks + (item.bookmark.map { [PageBookmark(page: page, title: $0)] } ?? []))
    }

    /// Where `restoring` puts `page`, and how many pages in the trash are
    /// between it and the one in the list that it follows.
    func restoredPlace(of page: PageID) -> (place: Int, depth: Int) {
        var after = trash.first { $0.id == page }?.after
        var passed: Set<PageID> = [page]
        while let id = after, record(of: id) == nil, passed.insert(id).inserted, let next = trash.first(where: { $0.id == id }) {
            after = next.after
        }
        return (after.map { id in pageIDs.firstIndex(of: id).map { $0 + 1 } ?? pages.count } ?? 0, passed.count)
    }

    /// A one-page notebook, US Letter and blank paper unless told otherwise.
    package static func new(
        notebookID: NotebookID, firstPage: PageID, createdAt: Date,
        geometry: PageGeometry = .letter, paper: PageTemplate = .blank
    ) -> NotebookIndex {
        NotebookIndex(
            notebookID: notebookID,
            createdAt: createdAt,
            pages: [PageRecord(id: firstPage, geometry: geometry, paper: .drawn(paper))],
            bookmarks: []
        )
    }

    /// The page list, and only the marks that name a page still in it.
    ///
    /// The filter is load-bearing, not tidiness. Publish 3 of a save writes
    /// `intended.withPages(present)` when a page failed to stage, so without
    /// it one page that fails to stage while holding a mark writes an index
    /// this build's own `validated()` refuses, and the notebook never opens
    /// again — where the contract's *Refuse at the narrowest scope* says a
    /// missing page file refuses that page only. With the filter here,
    /// deleting a page needs no filter of its own either.
    package func withPages(_ pages: [PageRecord]) -> NotebookIndex {
        let kept = Set(pages.map(\.id))
        return NotebookIndex(
            notebookID: notebookID, createdAt: createdAt,
            pages: pages, bookmarks: bookmarks.filter { kept.contains($0.page) }, tabs: tabs, tags: tags, trash: trash, appearance: appearance, kind: kind
        )
    }

    package func withTrash(_ trash: [TrashedPage]) -> NotebookIndex {
        NotebookIndex(notebookID: notebookID, createdAt: createdAt, pages: pages, bookmarks: bookmarks, tabs: tabs, tags: tags, trash: trash, appearance: appearance, kind: kind)
    }

    package func withBookmarks(_ bookmarks: [PageBookmark]) -> NotebookIndex {
        NotebookIndex(notebookID: notebookID, createdAt: createdAt, pages: pages, bookmarks: bookmarks, tabs: tabs, tags: tags, trash: trash, appearance: appearance, kind: kind)
    }

    package func withTabs(_ tabs: [SideTab]) -> NotebookIndex {
        NotebookIndex(notebookID: notebookID, createdAt: createdAt, pages: pages, bookmarks: bookmarks, tabs: tabs, tags: tags, trash: trash, appearance: appearance, kind: kind)
    }

    package func withTags(_ tags: PageTags) -> NotebookIndex {
        NotebookIndex(notebookID: notebookID, createdAt: createdAt, pages: pages, bookmarks: bookmarks, tabs: tabs, tags: tags, trash: trash, appearance: appearance, kind: kind)
    }

    package func withAppearance(_ appearance: PageAppearance?) -> NotebookIndex {
        NotebookIndex(notebookID: notebookID, createdAt: createdAt, pages: pages, bookmarks: bookmarks, tabs: tabs, tags: tags, trash: trash, appearance: appearance, kind: kind)
    }

    /// A duplicate keeps its outline: the copy has the same pages under the
    /// same identities, so the marks that name them still name pages. It
    /// keeps the notebook's own appearance too.
    package func withNotebookID(_ notebookID: NotebookID) -> NotebookIndex {
        NotebookIndex(notebookID: notebookID, createdAt: createdAt, pages: pages, bookmarks: bookmarks, tabs: tabs, tags: tags, trash: trash, appearance: appearance, kind: kind)
    }

    /// Notebook-scope rules, refused by name.
    package func validated() throws(NotebookIndexFault) -> NotebookIndex {
        guard !pages.isEmpty else { throw .noPages }
        var seen = Set<PageID>()
        for page in pages {
            guard seen.insert(page.id).inserted else { throw .duplicatePageID(page.id) }
            guard page.geometry.isWithinBounds else {
                throw .geometryOutOfBounds(page.id, width: page.width, height: page.height)
            }
        }
        // A mark is a page's, so a mark that names no page and two marks for
        // one page are both invalid states, and an invalid index refuses the
        // notebook — the narrowest scope an index fault has.
        var marked = Set<PageID>()
        for bookmark in bookmarks {
            guard seen.contains(bookmark.page) else { throw .bookmarkedPageMissing(bookmark.page) }
            guard marked.insert(bookmark.page).inserted else { throw .duplicateBookmark(bookmark.page) }
        }
        var divided = Set<SideTabID>()
        for tab in tabs {
            guard divided.insert(tab.id).inserted else { throw .duplicateSideTab(tab.id) }
        }
        for page in trash {
            guard seen.insert(page.id).inserted else { throw .duplicatePageID(page.id) }
            guard page.record.geometry.isWithinBounds else {
                throw .geometryOutOfBounds(page.id, width: page.record.width, height: page.record.height)
            }
        }
        return self
    }
}

package enum NotebookIndexFault: Error, Sendable, Equatable {
    case noPages
    case duplicatePageID(PageID)
    case geometryOutOfBounds(PageID, width: Double, height: Double)
    case bookmarkedPageMissing(PageID)
    case duplicateBookmark(PageID)
    case duplicateSideTab(SideTabID)
}

/// `view.json`: disposable. Missing or invalid means the first page.
package struct ViewState: Codable, Sendable, Equatable {
    package let currentPageID: PageID
    /// Where each board looked at was left. A whiteboard's alone, which
    /// writes them in a shape of its own (`WhiteboardViewState`).
    package private(set) var cameras: [PageID: BoardCamera] = [:]

    private enum CodingKeys: String, CodingKey { case currentPageID }

    package init(currentPageID: PageID, cameras: [PageID: BoardCamera] = [:]) {
        self.currentPageID = currentPageID
        self.cameras = cameras
    }
}
