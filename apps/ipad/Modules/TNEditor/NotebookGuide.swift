import Foundation
import Observation
import TNFormat
import TNModel
import TNRender

/// Whether something a notebook may have is there. A reading not done yet
/// is neither, so what stands on it is not put up and taken down again.
package enum Presence: Sendable, Equatable {
    case unknown, absent, present
}

/// The outline of the PDFs in an open notebook, and where in it the page
/// being read is.
///
/// Read from the PDFs, off the main actor, once the first page is up, and
/// held in memory for as long as the notebook is open: nothing of it is
/// saved. What a person opened in it is held the same way.
@MainActor @Observable
package final class NotebookGuide {
    package private(set) var outline = NotebookOutline.none
    /// Whether the notebook has an outline: unknown until its PDFs are read.
    package private(set) var presence = Presence.absent
    /// The entries that are open.
    package private(set) var opened: Set<OutlineRow.ID> = []
    /// The section the page being read is in.
    package private(set) var section: OutlineRow.ID?

    @ObservationIgnored private let pdf: PDFGuide
    @ObservationIgnored private let assets: any AssetReading
    @ObservationIgnored private var pages: [OutlinePage] = []
    @ObservationIgnored private var current = 0
    /// Every PDF read, by its asset: empty for one with no outline.
    @ObservationIgnored private var read: [AssetRef: [PDFOutlineEntry]] = [:]
    @ObservationIgnored private var reading: Task<Void, Never>?
    /// The entry last tapped, while its page is the one being read or on
    /// its way: of several sections on one page, the one that was chosen.
    @ObservationIgnored private var chosen: OutlineRow.ID?
    @ObservationIgnored private var isShown = false
    @ObservationIgnored private var hasShownSection = false

    init(pdf: PDFGuide, assets: any AssetReading) {
        self.pdf = pdf
        self.assets = assets
    }

    /// The pages as they are now, and the one being read. `isReady`: that
    /// one has its content, which reading waits for, so a large PDF never
    /// stands between a tap on a notebook and its page.
    func update(pages: [OutlinePage], current: Int, isReady: Bool) {
        if pages != self.pages {
            self.pages = pages
            rebuild(at: current)
        } else if current != self.current {
            self.current = current
            if let chosen, outline.row(chosen)?.page != pages[current].id { self.chosen = nil }
            locate()
        }
        if isReady { readMore() }
    }

    private func rebuild(at current: Int) {
        self.current = current
        let next = NotebookOutline(pages: pages, outlines: read)
        if next != outline { outline = next }
        if let chosen, outline.row(chosen)?.page != pages[current].id { self.chosen = nil }
        let isRead = unread == nil
        let now: Presence = !outline.isEmpty ? .present : isRead ? .absent : .unknown
        if now != presence { presence = now }
        locate()
        showSection()
    }

    private func locate() {
        let next = chosen ?? outline.section(at: current)
        if next != section { section = next }
    }

    /// The first PDF, in the order of the pages, that is not read yet.
    private var unread: AssetRef? { pages.lazy.compactMap { $0.place?.asset }.first { self.read[$0] == nil } }

    private func readMore() {
        guard reading == nil, unread != nil else { return }
        reading = Task(priority: .utility) { [weak self, pdf, assets] in
            while let asset = self?.unread {
                let entries = await pdf.outline(of: asset) { try? await assets.readAsset(asset) }
                guard let self, !Task.isCancelled else { return }
                read[asset] = entries
                rebuild(at: current)
            }
            self?.reading = nil
        }
    }

    // MARK: What a person does

    /// The outline is on the screen. The first time it is, the way to the
    /// section being read is opened; after that what is open is theirs.
    package func appeared() {
        isShown = true
        showSection()
    }

    package func disappeared() { isShown = false }

    private func showSection() {
        guard isShown, !hasShownSection, !outline.isEmpty else { return }
        hasShownSection = true
        if let root = outline.soleRoot { opened.insert(root) }
        if let section { opened.formUnion(outline.path(to: section).dropLast()) }
    }

    package func toggle(_ id: OutlineRow.ID) {
        if opened.remove(id) == nil { opened.insert(id) }
    }

    /// The entry a tap goes to, which stays marked while its page is read.
    package func choose(_ id: OutlineRow.ID) {
        chosen = id
        locate()
    }

    /// The row to mark: the section's, or the closest one round it that is
    /// on the screen.
    package var marked: OutlineRow.ID? {
        guard let section else { return nil }
        let path = outline.path(to: section)
        return path.first { !opened.contains($0) } ?? path.last
    }

    package func forget() { Task { [pdf] in await pdf.forget() } }

    #if DEBUG
    /// The reading under way, for a test to wait for.
    package func settle() async { await reading?.value }
    #endif
}
