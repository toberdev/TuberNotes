import CoreGraphics
import Foundation
import TNCore
import TNFormat
import TNModel
import TNRender

/// What is done to a page as a whole. Each is an edit: one save, and one
/// entry that one undo takes back (`Docs/Contract.md`, *Undo*).
extension Notebook {
    // MARK: Rotating

    /// The page a quarter turn round, or a half, with everything on it
    /// (`Docs/Contract.md`, *A page is rotated whole, by quarter turns*).
    /// Refused when the page is not ready or a text box is open on it.
    package func rotatePage(_ page: PageID, by turn: PageRotation) throws(FormatFault) {
        try requireWriting()
        requirePages("a rotation")
        guard case .ready(var content) = states[page], let record = index.record(of: page) else {
            throw .invalidWrite("page \(page) is not ready")
        }
        guard content.textEditing == nil else { throw .invalidWrite("page \(page) has a text box open") }
        let before = content.revision
        let geometry = record.geometry.rotated(by: turn)
        let move = turn.transform(width: record.width, height: record.height)
        _ = content.adopt(try before.mapping { on throws(FormatFault) in
            // An arrow's ends face the way their shapes do now.
            let layers = on.layers.compactMap { $0.rotated(by: move, onto: geometry) }.joined
            guard let ink = on.ink.moved(by: move, among: layers), layers.count == on.layers.count else {
                throw .invalidWrite("something on page \(page) cannot be rotated")
            }
            return PlyContent(ink: ink, layers: layers)
        })
        history.record(HistoryEntry(page: page, before: before, after: content.revision, step: .rotated(turn, paper: record.paper, from: record.rotation)))
        show(content, on: page, rotated: turn, geometry: geometry)
    }

    /// The far side of an undo or a redo of a rotation: the page turned back
    /// by `turn`, to `revision`. Paper chosen since the rotation was chosen
    /// for the page as it lay, so drawn paper stays upright on it; an
    /// asset's page is its shape, and always turns with it.
    func rotateBack(_ page: PageID, by turn: PageRotation, to revision: PageRevision, paper: Paper, from expected: PageRotation?) {
        guard let record = index.record(of: page) else { TNPrecondition.fail("a rotation came back to page \(page), which the notebook does not list") }
        var geometry = record.geometry.rotated(by: turn)
        if !record.paper.isAsset, record.paper != paper || record.rotation != expected {
            geometry = PageGeometry(width: geometry.width, height: geometry.height, rotation: record.rotation)
        }
        guard case .ready(var content) = states[page] else {
            setGeometry(geometry, of: page)
            apply(revision, to: page)
            return
        }
        TNPrecondition.require(content.textEditing == nil, "a rotation on page \(page) under an open text session")
        let was = content.revision
        _ = content.adopt(revision)
        remember(content, of: page)
        show(content, on: page, rotated: turn, geometry: geometry, isCrossing: was.plies?.active != revision.plies?.active)
    }

    private func setGeometry(_ geometry: PageGeometry, of page: PageID) {
        index = index.withPages(index.pages.map { $0.id == page ? $0.with(paper: $0.paper, geometry: geometry) : $0 })
        indexSeq += 1
        emitStructure(answering: nil)
        markDirty()
    }

    /// Installs a rotated page and pushes it: the page's new shape, then its
    /// ink, then the picture it had, turned, so what is under the ink goes
    /// round with it in the same frame. The new picture follows, with its
    /// text upright.
    private func show(_ next: PageContent, on page: PageID, rotated turn: PageRotation, geometry: PageGeometry, isCrossing: Bool = false) {
        var content = next
        // The part in view was a part of the page as it lay. The canvas
        // reports the new one once it settles.
        content.view = nil
        content.detailGeneration += 1
        content.closeUp = nil
        content.closeUpGeneration += 1
        let move = turn.transform(
            width: turn.swapsEdges ? geometry.height : geometry.width, height: turn.swapsEdges ? geometry.width : geometry.height)
        content.composite = content.composite?.rotated(by: turn, move: move)
        states[page] = .ready(content)
        bumpContentVersion(of: page)
        changes.append(.rotating(page, turn))
        setGeometry(geometry, of: page)
        restore(content.ink, on: page, in: &content, isCrossing: isCrossing)
        if let composite = content.composite {
            changes.append(.compositeUpdated(page, composite, layers: shown(content.layers, on: page), beside: shown(content.revision.beside, on: page)))
        }
        rerenderComposite(of: page)
    }

    // MARK: Clearing

    /// How many items of each kind `page` holds that a delete would take:
    /// what is locked is not counted, and what is on a sticky note or in a
    /// table is that one's. On a page in plies, of the one written on. Empty
    /// for a page that is not ready.
    package func itemCounts(on page: PageID) -> [PageItemKind: Int] {
        guard case .ready(let content) = states[page] else { return [:] }
        var counts: [PageItemKind: Int] = [:]
        for stroke in content.ink.strokes where stroke.hold == nil { counts[PageItemKind(of: stroke), default: 0] += 1 }
        for layer in content.layers where !layer.locked { counts[PageItemKind(of: layer), default: 0] += 1 }
        return counts
    }

    /// Every item of `kinds` off `page`, as one step; what is locked stays,
    /// and so do the paper and what is on a sticky note or in a table that does. Clearing the page is every kind. Nothing to
    /// take is no edit. Refused when the page is not ready or a text box is
    /// open on it.
    package func deleteItems(_ kinds: Set<PageItemKind>, on page: PageID) throws(FormatFault) {
        try requireWriting()
        guard case .ready(var content) = states[page] else { throw .invalidWrite("page \(page) is not ready") }
        guard content.textEditing == nil else { throw .invalidWrite("page \(page) has a text box open") }
        let before = content.revision
        let kept = content.ink.strokes.filter { $0.hold != nil || !kinds.contains(PageItemKind(of: $0)) }
        if kept.count < content.ink.strokes.count { content.setInk(Ink(strokes: kept)) }
        for position in content.layers.indices.reversed() {
            let layer = content.layers[position]
            if !layer.locked, kinds.contains(PageItemKind(of: layer)) { content.removeLayer(at: position) }
        }
        guard content.revision != before else { return }
        if content.layers != before.layers {
            commitLayerEdit(content, on: page)
        } else {
            restore(content.ink, on: page, in: &content)
            recordEdit(on: page, from: before, to: content.revision)
            states[page] = .ready(content)
            bumpContentVersion(of: page)
            markDirty()
        }
    }

    // MARK: The page trash

    /// The pages in the trash, the newest first.
    package var trash: [TrashedPage] { index.trash.reversed() }

    /// `page` out of the list and into the notebook's trash, with what is on
    /// it (`Docs/Contract.md`, *The page trash gives a page back*). The only
    /// page stays, and so does one with a text box open.
    package func movePageToTrash(_ page: PageID) throws(FormatFault) {
        try requireWriting()
        requirePages("a page's trash")
        guard index.record(of: page) != nil else { throw .invalidWrite("page \(page) is not in the notebook") }
        guard index.pages.count > 1 else { throw .invalidWrite("the only page cannot be moved to the trash") }
        guard states[page]?.content?.textEditing == nil else { throw .invalidWrite("page \(page) has a text box open") }
        history.record(HistoryEntry(page: page, step: .trashed))
        trashPage(page)
    }

    /// All of `pages`, which are not all there are. One undo brings them back.
    package func movePagesToTrash(_ pages: [PageID]) throws(FormatFault) {
        try requireWriting()
        requirePages("a page's trash")
        let pages = index.pageIDs.filter(pages.contains)
        guard let first = pages.first else { return }
        guard pages.count < index.pages.count else { throw .invalidWrite("every page cannot be moved to the trash") }
        guard !pages.contains(where: { states[$0]?.content?.textEditing != nil }) else { throw .invalidWrite("a page to be moved to the trash has a text box open") }
        history.record(HistoryEntry(page: first, step: .trashedTogether(pages)))
        for page in pages { trashPage(page) }
    }

    /// `page` back in the list, where it was.
    package func restorePage(_ page: PageID) throws(FormatFault) {
        try requireWriting()
        guard index.trash.contains(where: { $0.id == page }) else { throw .invalidWrite("page \(page) is not in the trash") }
        history.record(HistoryEntry(page: page, step: .restored))
        untrashPage(page)
    }

    func trashPage(_ page: PageID) {
        let position = index.pageIDs.firstIndex(of: page)
        index = index.trashing(page, at: Date())
        letGo(of: page)
        // Nothing shows the page now, and the canvas is told no more of it:
        // a render still out is dropped, and one is made when it is back.
        withContent(page) {
            $0.renderGeneration += 1
            $0.compositeInFlight = false
            $0.afterRender.removeAll()
            $0.composite = nil
            $0.view = nil
            $0.detailGeneration += 1
            $0.closeUp = nil
            $0.closeUpGeneration += 1
        }
        pageLeft(page, from: position)
    }

    func untrashPage(_ page: PageID) {
        index = index.restoring(page)
        indexSeq += 1
        emitStructure(answering: nil)
        markDirty()
    }

    /// `page` is not the window's any more: its load is called off, and its
    /// content, if it is held, stays.
    private func letGo(of page: PageID) {
        loads[page]?.cancel()
        loads[page] = nil
        if case .loading = states[page] { states[page] = .unloaded }
        wanted.remove(page)
    }

    /// The list is without `page`, which stood at `position`. Its successor
    /// there is the page shown, clamped when it was the last, as the runtime
    /// goes to it (`PagedCanvasController.setPages`), so the notebook's
    /// current page and the viewport agree.
    func pageLeft(_ page: PageID, from position: Int?) {
        if currentPageID == page, let position {
            currentPageID = index.pageIDs[min(position, index.pageIDs.count - 1)]
            scheduleViewWrite()
        }
        indexSeq += 1
        emitStructure(answering: nil)
        markDirty()
    }

    // MARK: Copying a page

    /// A copied page after `after` (`pastePages`).
    @discardableResult
    package func pastePage(_ copied: CopiedPage, after: PageID) async throws(FormatFault) -> PageID {
        try await pastePages([copied], from: copied.source, at: .after(after))[0]
    }

    /// Pages copied from one notebook, together at `place`, as one step: their
    /// strokes and layers under new identities, and their assets, unless they
    /// were copied in this notebook, written here first under new ones, once
    /// each however many of the pages name one. Refused, with nothing inserted,
    /// when an asset is missing, a layer is invalid or the page they would go
    /// beside has gone.
    @discardableResult
    package func pastePages(_ copies: [CopiedPage], from source: NotebookID, at place: PagePlace) async throws(FormatFault) -> [PageID] {
        try requireWriting()
        requirePages("a copied page")
        let bytes = copies.reduce(into: [:]) { $0.merge($1.assets) { one, _ in one } }
        var assets = PastedAssets(from: source, to: notebookID, bytes: bytes), pages: [NewPage] = []
        for copied in copies { pages.append(try pasted(copied, naming: &assets)) }
        for (bytes, ref) in assets.writes { try await writeAsset(bytes, ref) }
        try requireWriting()
        guard holds(place) else { throw .invalidWrite("the page the copy would go beside is gone") }
        guard !pages.isEmpty else { return [] }
        putIn(pages, .pasted, at: place, pushing: pages.count == 1)
        setTags(zip(pages, copies).reduce(index.tags) { $0.putting($1.1.tags, on: $1.0.id) })
        for (page, copied) in zip(pages, copies) { copyAside(copied.aside, beside: page.id) }
        return pages.map(\.id)
    }

    private func pasted(_ copied: CopiedPage, naming assets: inout PastedAssets) throws(FormatFault) -> NewPage {
        guard copied.geometry.isWithinBounds else { throw .invalidWrite("the copied page is outside the page bounds") }
        let paper = try assets.paper(copied.paper), id = PageID()
        let revision = try copied.content.copied(onto: id) { on throws(FormatFault) in
            var layers: [Layer] = []
            for layer in on.layers {
                let copy = layer.copied(locked: layer.locked)
                let pasted = Layer(id: copy.id, transform: layer.transform, payload: try assets.payload(copy.payload), locked: layer.locked, raised: layer.raised)
                do { layers.append(try pasted.validated()) } catch { throw .invalidWrite("a copied layer is invalid: \(error)") }
            }
            layers = on.layers.joined(into: layers)
            return PlyContent(ink: on.ink.copied(from: on.layers, onto: layers), layers: layers)
        }
        return NewPage(PageRecord(id: id, geometry: copied.geometry, paper: paper), holding: revision)
    }

    private func holds(_ place: PagePlace) -> Bool { place.page.map { index.record(of: $0) != nil } ?? true }

    // MARK: Pages put in

    /// `insertPages` for a person, as one step (`Docs/Contract.md`, *Undo
    /// after a page was put in takes the page*).
    @discardableResult
    func putIn(_ pages: [NewPage], _ how: PagesPutIn.How, at place: PagePlace, answering: ReportSeq? = nil, pushing: Bool = true) -> [PageID] {
        let made = insertPages(pages, at: place, answering: answering, pushing: pushing)
        history.record(HistoryEntry(page: made[0], step: .putIn(PagesPutIn(how: how, pages: pages, place: place))))
        return made
    }

    /// The undo of it: the pages are out of the list and nothing holds them
    /// but the entry, which makes them again. The answer is the pages as they
    /// were, whose paper may have been changed since. One with something
    /// written beside it that no entry holds goes to the trash.
    func takeOut(_ pages: PagesPutIn) -> PagesPutIn {
        let out = pages.pages.compactMap { page in index.record(of: page.id).map { NewPage($0, holding: page.revision) } }
        // Pages can have been trashed, or deleted for good, past the stack.
        guard !out.isEmpty, out.count < index.pages.count else {
            TNLog.event(.notebook, "the pages put in stay: they are the only ones, or not in the list")
            return pages
        }
        let ids = Set(out.map(\.id)), before = index
        for page in out.map(\.id) {
            guard isWhiteboard || !history.forgottenAsides.contains(page) else { trashPage(page); continue }
            let position = index.pageIDs.firstIndex(of: page)
            index = index.withPages(index.pages.filter { $0.id != page }).withTabs(index.tabs.filter { $0.page != page }).withTags(index.tags.without(page))
            letGo(of: page)
            states[page] = nil
            pendingRestores[page] = nil
            pageLeft(page, from: position)
        }
        return PagesPutIn(
            how: pages.how, pages: out, place: pages.place, bookmarks: before.bookmarks.filter { ids.contains($0.page) },
            tabs: before.tabs.filter { ids.contains($0.page) }, tags: PageTags(before.tags.pages.filter { ids.contains($0.key) })
        )
    }

    /// The redo of it, where they were put, or at the end when the page they
    /// were beside has gone. One is drawn as it comes in; several are as an
    /// import's are, and the canvas asks for the ones it shows (`insertPages`).
    func putBack(_ pages: PagesPutIn) {
        for page in pages.pages where index.trash.contains(where: { $0.id == page.id }) { untrashPage(page.id) }
        let out = pages.pages.filter { index.record(of: $0.id) == nil }
        guard !out.isEmpty else { return }
        insertPages(out, at: holds(pages.place) ? pages.place : .last, answering: nil, pushing: out.count == 1)
        let ids = Set(out.map(\.id))
        index = index.withBookmarks(index.bookmarks + pages.bookmarks.filter { ids.contains($0.page) })
            .withTabs(index.tabs + pages.tabs.filter { ids.contains($0.page) })
            .withTags(ids.reduce(index.tags) { $0.putting(pages.tags[$1], on: $1) })
        for page in ids {
            // What was beside it stayed in custody, and is owed again.
            if let aside = asides[page], !aside.ink.isEmpty { asides[page]?.write(aside.ink) }
        }
        markDirty()
    }
}

/// A page copied off a notebook, as a paste is handed it. It belongs to no
/// notebook: a paste gives everything in it an identity of its own.
package struct CopiedPage: Sendable {
    package let source: NotebookID
    package let geometry: PageGeometry
    package let paper: Paper
    package let content: PageRevision
    /// The bytes of every asset the paper and the layers name, by file name.
    package let assets: [String: Data]
    package let tags: [TagID: TagMark]
    /// What is written beside it.
    package let aside: Ink

    package init(
        source: NotebookID, geometry: PageGeometry, paper: Paper, content: PageRevision, assets: [String: Data], tags: [TagID: TagMark] = [:], aside: Ink = Ink()
    ) {
        self.source = source
        self.geometry = geometry
        self.paper = paper
        self.content = content
        self.assets = assets
        self.tags = tags
        self.aside = aside
    }
}

/// What a copy's assets are called in the notebook it is pasted in: the same
/// in the notebook it came from, where they are, and new ones anywhere else,
/// with their bytes to write there first.
struct PastedAssets {
    private let source: NotebookID
    private let isElsewhere: Bool
    private let bytes: [String: Data]
    private var names: [AssetRef: AssetRef] = [:]
    private(set) var writes: [(Data, AssetRef)] = []

    init(from source: NotebookID, to notebook: NotebookID, bytes: [String: Data]) {
        self.source = source
        self.isElsewhere = source != notebook
        self.bytes = bytes
    }

    private mutating func name(_ asset: AssetRef) throws(FormatFault) -> AssetRef {
        guard isElsewhere else { return asset }
        if let known = names[asset] { return known }
        guard let data = bytes[asset.fileName] else { throw .invalidWrite("the copy is missing the picture \(asset.fileName)") }
        let fresh = AssetRef(id: AssetID(), format: asset.format)
        names[asset] = fresh
        writes.append((data, fresh))
        return fresh
    }

    mutating func paper(_ paper: Paper) throws(FormatFault) -> Paper {
        switch paper {
        case .drawn(let template):
            .drawn(template.with(artwork: try template.artwork.map { artwork throws(FormatFault) in
                TemplateArtwork(asset: try name(artwork.asset), sourcePageIndex: artwork.sourcePageIndex, keepsColors: artwork.keepsColors)
            }))
        case .image(let asset): .image(try name(asset))
        case .pdf(let asset, let page): .pdf(try name(asset), sourcePageIndex: page)
        }
    }

    /// A link to a page of the notebook copied from names that notebook in
    /// any other.
    mutating func payload(_ payload: LayerPayload) throws(FormatFault) -> LayerPayload {
        guard isElsewhere else { return payload }
        switch payload {
        case .link(let link):
            guard case .internalPage(let page) = link.target else { return payload }
            return .link(LinkLayer(rect: link.rect, target: .externalPage(notebook: source, page: page)))
        case .image, .pdf, .leaf, .text, .note, .tape, .sticky, .shape, .arrow, .table:
            return try payload.asset.map { asset throws(FormatFault) in payload.naming(try name(asset)) } ?? payload
        }
    }
}
