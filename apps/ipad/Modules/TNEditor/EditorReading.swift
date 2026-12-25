import Foundation
import TNFormat
import TNModel
import TNNotebook

/// An open notebook read as it is now, unsaved ink included, for the words
/// on its pages. Nothing here changes the notebook or the canvas, so an open
/// text box stays open and is read as it was when it opened.
extension EditorViewModel {
    /// Every page in order, each with its content version: 0 until it is
    /// changed in this opening of the notebook.
    package var readablePages: [(record: PageRecord, version: UInt64)] {
        notebook.index.pages.map { ($0, notebook.contentVersion(of: $0.id)) }
    }

    /// What `page` holds: from custody, or from its files with nothing
    /// installed for a page not loaded. Nil when it cannot be read.
    package func content(of page: PageID) async -> PageRevision? { await notebook.revision(of: page) }

    package var readableAssets: any AssetReading { notebook.store }

    /// What moves when the person writes or turns a page, for work that
    /// waits until they have not for a while.
    package struct Activity: Equatable, Sendable {
        let edits: UInt64
        let page: PageID
        /// No stroke is being drawn, no page is turning, nothing waits to be
        /// saved and no text box is open.
        package let isSettled: Bool
    }

    package var activity: Activity {
        Activity(
            edits: notebook.pageIDs.reduce(0) { $0 &+ notebook.contentVersion(of: $1) },
            page: notebook.currentPageID,
            isSettled: notebook.dirtyPageCount == 0 && !notebook.hasTextSession && !binding.surface.isStrokeInFlight && turningPageIndex == nil
        )
    }

    /// Whether a stroke is being drawn or a page is turning: nothing is to
    /// come over the page now.
    /// When the Pencil was last on the page or over it, and no end while it is.
    package var pencilWasHere: CFTimeInterval { binding.surface.pencilWasHere }

    package var isUnderHand: Bool { binding.surface.isStrokeInFlight || turningPageIndex != nil }

    /// What of the page is on the screen, which moves as it is read.
    package var partShown: PageRect? { binding.surface.shownPart(of: notebook.currentPageID) }
}
