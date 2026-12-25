import Foundation
import TNCore
import TNFormat
import TNModel
import TNRender

extension Notebook {
    // MARK: Structure

    package func pageBecameCurrent(_ page: PageID) {
        guard index.record(of: page) != nil, page != currentPageID else { return }
        currentPageID = page
        scheduleViewWrite()
    }

    func scheduleViewWrite() {
        guard !isClosed else { return }
        viewWrite?.cancel()
        let store = self.store
        let page = currentPageID
        let cameras = cameras
        let delay = schedule.viewWriteDelay
        viewWrite = Task {
            try? await Task.sleep(for: delay)
            if Task.isCancelled { return }
            try? await store.writeView(ViewState(currentPageID: page, cameras: cameras))
        }
    }

    /// A new page after `after` (or at the end), copying the size, as its
    /// paper lies upright, and the drawn paper of the page it goes after:
    /// the last one for a pull past the end, whichever page is current.
    /// Returns its identity.
    ///
    /// Synchronous, and it must stay so: `EditorBinding.boundaryReached`
    /// answers a report in the same turn and cannot await.
    @discardableResult
    package func appendPage(after: PageID? = nil, answering: ReportSeq? = nil) -> PageID {
        requireWriting("a page past the end")
        requirePages("a page past the end")
        guard let beside = after.map({ index.record(of: $0) }) ?? index.pages.last else {
            TNPrecondition.fail("a page was added after page \(String(describing: after)), which the notebook does not hold")
        }
        return putIn([NewPage(page(like: beside, on: 1))], .added, at: .after(beside.id), answering: answering)[0]
    }

    /// The same before the first page, for a pull past the start, copying
    /// that page.
    @discardableResult
    package func prependPage(answering: ReportSeq? = nil) -> PageID {
        requireWriting("a page before the first")
        requirePages("a page before the first")
        let first = index.pages[0]
        return putIn([NewPage(page(like: first, on: -1))], .added, at: .before(first.id), answering: answering)[0]
    }

    /// `currentPageID` always names a page the index holds.
    package var currentRecord: PageRecord {
        guard let record = index.record(of: currentPageID) else {
            TNPrecondition.fail("the current page \(currentPageID) has no record")
        }
        return record
    }

    /// Asset paper is not copied: it belongs to the page it was applied to,
    /// whose geometry it set. After a planner's page comes the next week, or
    /// before it the one before.
    private func page(like record: PageRecord, on step: Int) -> PageRecord {
        var paper = record.paper.drawn ?? .blank
        if let planner = paper.planner { paper = paper.with(planner: planner.next(step, without: planners)) }
        return PageRecord(id: PageID(), geometry: record.geometry.upright, paper: .drawn(paper))
    }

    /// Every date there is a page of.
    private var planners: Set<Planner> { Set(index.pages.compactMap { $0.paper.drawn?.planner }) }

    /// The date a planner's page made now should have: beside `page` the next
    /// there is none of, or the one before for a `step` of -1; with no such page
    /// there the one today is on, or the first after it there is none of.
    package func planner(_ span: Planner.Span, beside page: PageID?, step: Int = 1, today: PlannerDay = PlannerDay(.now)) -> Planner {
        let taken = planners
        if let beside = page.flatMap(paper)?.drawn?.planner, beside.span == span { return beside.next(step, without: taken) }
        let now = planner(span, of: today)
        return taken.contains(now) ? now.next(1, without: taken) : now
    }

    /// The date of a page `day` is on. Its weeks begin on the day the
    /// notebook's others do, whatever the region says now.
    package func planner(_ span: Planner.Span, of day: PlannerDay) -> Planner {
        let others = index.pages.compactMap { $0.paper.drawn?.planner }.filter { $0.span != .day }
        guard let weekday = others.last?.first.weekday else { return Planner(span, of: day) }
        return Planner(span, of: day, firstWeekday: weekday)
    }

    /// The page `day` is on: one like `page` where there are several, and
    /// otherwise a week's before a day's or a month's.
    package func page(of day: PlannerDay, like page: PageID? = nil) -> PageID? {
        let own = page.flatMap(paper)?.drawn?.planner?.span
        let order = [own, .week, .day, .month].compactMap(\.self)
        let found = index.pages.compactMap { record in record.paper.drawn?.planner.flatMap { $0.contains(day) ? (record.id, order.firstIndex(of: $0.span) ?? order.count) : nil } }
        return found.min { $0.1 < $1.1 }?.0
    }

    /// A new page at `place`, at a stated size and with a stated paper.
    /// Asset paper is measured before anything is inserted, so a refused
    /// page creates nothing.
    @discardableResult
    package func addPage(at place: PagePlace, geometry: PageGeometry, paper: NewPagePaper) async throws(NewPageRefusal) -> PageID {
        guard !isReading else { throw .openToRead }
        let record = try await newRecord(geometry: geometry, paper: paper)
        guard !isReading else { throw .openToRead }
        // Measuring the asset suspends, and the page `place` names can be
        // deleted meanwhile.
        if let page = place.page, index.record(of: page) == nil { throw .pageGone(page) }
        return putIn([NewPage(record)], .added, at: place)[0]
    }

    /// The record a new page is made with: the size stated, or the asset's
    /// aspect at the width stated, and the paper resolved.
    private func newRecord(geometry: PageGeometry, paper: NewPagePaper) async throws(NewPageRefusal) -> PageRecord {
        requirePages("a page of a size and a paper")
        guard geometry.isWithinBounds else {
            throw .geometryOutOfBounds(width: geometry.width, height: geometry.height)
        }
        let sized: PageGeometry
        let resolved: Paper
        switch paper {
        case .drawn(let drawn):
            sized = geometry
            resolved = .drawn(drawn)
        case .asset(let asset):
            guard asset.isAsset, let ref = asset.asset else {
                TNPrecondition.fail("addPage: .asset carries drawn paper \(asset)")
            }
            guard let aspect = await renderer.aspect(of: asset) else { throw .assetUnreadable(ref) }
            let measured = PageGeometry.fitting(width: geometry.width, aspect: aspect)
            guard measured.isWithinBounds else {
                throw .geometryOutOfBounds(width: measured.width, height: measured.height)
            }
            sized = measured
            resolved = asset
        }
        return PageRecord(id: PageID(), geometry: sized, paper: resolved)
    }

    /// The one place pages are inserted, so anything every new page must do
    /// is written once, and a run of them is one structure change. What a
    /// person puts in comes by way of `putIn`, which records it. They go
    /// in together and in order at `place`; a caller that suspended since it
    /// chose the place refuses for itself when the page it names is gone.
    /// Each starts with its own content: empty for every caller but a
    /// duplicate, which starts with the source's.
    ///
    /// An import's pages are not pushed (`pushing` false). They start
    /// retired, as if the runtime had let them go, and the window report
    /// that answers the structure push names the ones it shows, which
    /// `windowChanged(to:)` pushes. The rest hold no composite, and once
    /// saved they are pruned like any page outside the window: a 100-page
    /// lecture PDF would otherwise hold a full-page bitmap per page.
    @discardableResult
    func insertPages(_ pages: [NewPage], at place: PagePlace, answering: ReportSeq?, pushing: Bool = true) -> [PageID] {
        requireWriting("new pages")
        var records = index.pages
        var position = records.endIndex
        if let page = place.page {
            guard let found = records.firstIndex(where: { $0.id == page }) else {
                TNPrecondition.fail("pages were inserted beside page \(page), which the notebook does not hold")
            }
            position = if case .before = place { found } else { found + 1 }
        }
        records.insert(contentsOf: pages.map(\.record), at: position)
        index = index.withPages(records)
        for page in pages {
            var content = PageContent(new: page.revision)
            // A page that has just been inserted owes the disk its page file
            // whatever is on it.
            content.edited()
            content.retired = !pushing
            states[page.id] = .ready(content)
            if pushing { wanted.insert(page.id) }
            bumpContentVersion(of: page.id)
        }
        indexSeq += 1
        emitStructure(answering: answering)
        for page in pages where pushing {
            emitContent(page.id)
            rerenderComposite(of: page.id)
        }
        markDirty()
        return pages.map(\.id)
    }

    /// A page gone for good, and not into the trash: a blank page an import
    /// takes the place of. Not an edit, and not undoable: the entries and any
    /// pending restore that name the page go with it, so no entry on either
    /// stack names a page the notebook does not hold. What a person deletes
    /// goes to the trash (`movePageToTrash`).
    package func deletePage(_ page: PageID) {
        requireWriting("a deleted page")
        guard index.pages.count > 1, let position = index.pageIDs.firstIndex(of: page) else { return }
        index = index.withPages(index.pages.filter { $0.id != page }).withTabs(index.tabs.filter { $0.page != page }).withTags(index.tags.without(page))
        loads[page]?.cancel(); loads[page] = nil
        states[page] = nil
        contentVersions[page] = nil
        cameras[page] = nil
        pickedPlies[page] = nil
        asides[page] = nil
        wanted.remove(page)
        pendingRestores[page] = nil
        history.forgetDeleted(page)
        // The successor at the same position, clamped when the last page goes:
        // the page the runtime shows after the delete (`PagedCanvasController.setPages`),
        // so the notebook's current page and the viewport agree.
        if currentPageID == page {
            currentPageID = index.pageIDs[min(position, index.pageIDs.count - 1)]
            scheduleViewWrite()
        }
        indexSeq += 1
        emitStructure(answering: nil)
        markDirty()
    }

    /// What is on `page`, read from its files when the notebook does not hold
    /// it. Nothing is installed.
    package func readContent(of page: PageID) async throws(FormatFault) -> PageContent {
        switch states[page] {
        case .ready(let content):
            guard content.textEditing == nil else { throw .invalidWrite("page \(page) has a text box open") }
            return content
        case .unloaded, .loading:
            guard let read = await unloadedContent(of: page) else { throw .invalidWrite("page \(page) could not be read") }
            // The page can be deleted while its files are read.
            guard index.record(of: page) != nil else { throw .invalidWrite("page \(page) was deleted while it was read") }
            return read
        case .unreadable(let faults):
            throw .invalidWrite("page \(page) is unreadable: \(faults)")
        case nil:
            throw .invalidWrite("no such page \(page)")
        }
    }

    /// Waits for a load the window asked for, if there is one.
    package func loaded(_ page: PageID) async { await loads[page]?.value }

    /// New pages straight after the last of `sources`, in the order those
    /// stand in and as one step, each with the geometry and the paper of its
    /// own, the same ink, and the same layers under new identities, naming the
    /// same assets.
    ///
    /// The layers are given new `LayerID`s because a
    /// layer file is one file per id — sharing them would make a transform on
    /// either page rewrite the file for both — while the assets are shared by
    /// name, which is safe because an asset is immutable and only deleting
    /// the notebook for good removes one.
    ///
    /// A source that is not loaded is read from its files, so every cell in
    /// the navigator can be duplicated and not only the two or three the
    /// window happens to hold. A source with a text box open is refused: the
    /// typing is not in the revision yet.
    @discardableResult
    package func duplicatePages(_ sources: [PageID]) async throws(FormatFault) -> [PageID] {
        try requireWriting()
        let ordered = index.pageIDs.filter(sources.contains)
        guard let last = ordered.last, ordered.count == Set(sources).count else { throw .invalidWrite("no such page among \(sources)") }
        var copies: [NewPage] = [], beside: [Ink?] = []
        for source in ordered {
            let copied = try await readContent(of: source)
            beside.append(await takeUpAside(of: source))
            guard let record = index.record(of: source) else { throw .invalidWrite("page \(source) was deleted while it was read") }
            // The copy's strokes are its own, at the times they had: a stroke is
            // on one page, and saving it on another takes it off the first.
            let copy = record.copied(as: PageID())
            copies.append(NewPage(copy, holding: copied.revision.copied(onto: copy.id) { on in
                let layers = on.layers.joined(into: on.layers.map { $0.copied(locked: $0.locked) })
                return PlyContent(ink: on.ink.copied(from: on.layers, onto: layers), layers: layers)
            }))
        }
        try requireWriting()
        guard index.record(of: last) != nil else { throw .invalidWrite("page \(last) was deleted while others were read") }
        putIn(copies, .duplicated, at: .after(last), pushing: copies.count == 1)
        for ((source, copy), ink) in zip(zip(ordered, copies), beside) {
            copyTags(of: source, to: copy.id)
            if let ink { copyAside(ink, beside: copy.id) }
        }
        return copies.map(\.id)
    }

    @discardableResult
    package func duplicatePage(_ source: PageID) async throws(FormatFault) -> PageID { try await duplicatePages([source])[0] }

    // MARK: Bookmarks

    /// Marks `page`, or renames a mark it already has. An empty title is a
    /// mark nobody named, which is a mark all the same: presence is the flag.
    ///
    /// Not undoable, and it queues no change. Undo belongs to ink
    /// (`Docs/Contract.md` — Undo) and `PageRevision` is the ink and the
    /// layers, so there is no shape for a mark to be recorded in; and
    /// `EditorBinding.intention` refreshes the mirrors whether or not the
    /// mutation queued anything, so the navigator sees this without a
    /// structure change.
    ///
    /// A page the notebook does not hold is the programmer's error: the
    /// index is what the outline is read from, and a mark on nothing would
    /// be an index this build's own `validated()` refuses.
    package func bookmark(_ page: PageID, titled title: String) {
        requirePages("a bookmark")
        mark(page, titled: title)
    }

    /// Files `title` under `page`: a bookmark's, or a board's name.
    func mark(_ page: PageID, titled title: String) {
        requireWriting("a bookmark")
        guard index.record(of: page) != nil else {
            TNPrecondition.fail("a bookmark was set on page \(page), which the notebook does not hold")
        }
        // An unchanged mark writes nothing: an index rewritten for no change
        // is a bug (`Docs/Contract.md` — One save).
        guard index.bookmarks.first(where: { $0.page == page })?.title != title else { return }
        var bookmarks = index.bookmarks.filter { $0.page != page }
        bookmarks.append(PageBookmark(page: page, title: title))
        index = index.withBookmarks(bookmarks)
        indexSeq += 1
        markDirty()
    }

    /// Unmarks `page`. A page that carries no mark is not an error and
    /// writes nothing.
    package func removeBookmark(_ page: PageID) {
        requireWriting("a bookmark taken off")
        guard index.bookmarks.contains(where: { $0.page == page }) else { return }
        index = index.withBookmarks(index.bookmarks.filter { $0.page != page })
        indexSeq += 1
        markDirty()
    }

    /// `page` before `target`, or last. One undo puts it back.
    package func movePage(_ page: PageID, before target: PageID?) { movePages([page], before: target) }

    /// `moved`, together and in the order they stand in, before `target`, which
    /// is none of them, or last. One undo puts them all back.
    package func movePages(_ moved: [PageID], before target: PageID?) {
        requireWriting("a moved page")
        let from = index.pageIDs, moved = from.filter(moved.contains)
        guard let first = moved.first, target.map(moved.contains) != true else { return }
        var to = from.filter { !moved.contains($0) }
        to.insert(contentsOf: moved, at: target.flatMap { to.firstIndex(of: $0) } ?? to.endIndex)
        guard to != from else { return }
        history.record(HistoryEntry(page: first, step: .moved(moved, from: from, to: to)))
        order(to)
    }

    /// Each of `moved` after the page it follows in `order`, the nearest one
    /// before it that is still in the list: pages come and go between a move
    /// and its undo. Everything else stays where it is.
    func putBack(_ moved: [PageID], as order: [PageID]) {
        let there = index.pageIDs, back = order.filter { moved.contains($0) && there.contains($0) }
        if back.count < moved.count { TNLog.event(.notebook, "\(moved.count - back.count) moved pages are not in the list to be put back") }
        var pages = there.filter { !back.contains($0) }
        for page in back {
            let after = order[..<order.firstIndex(of: page)!].last(where: pages.contains).flatMap { pages.firstIndex(of: $0) }
            pages.insert(page, at: after.map { $0 + 1 } ?? 0)
        }
        self.order(pages)
    }

    private func order(_ pages: [PageID]) {
        let records = Dictionary(uniqueKeysWithValues: index.pages.map { ($0.id, $0) })
        index = index.withPages(pages.compactMap { records[$0] })
        indexSeq += 1
        emitStructure(answering: nil)
        markDirty()
    }

    /// Drawn paper applies to any page whose paper is drawn. Asset paper
    /// applies only to a page that is loaded and empty, and takes the page's
    /// geometry with it: the asset fills the page rectangle, so the rectangle
    /// is the asset's shape. A page whose paper is an asset keeps it: a paper
    /// change records no history, so Undo could not bring the PDF page or
    /// the photo back.
    ///
    /// `size`, for drawn paper, is the size the page takes with it: another
    /// one than it has is refused on a page with anything on it, as asset
    /// paper is, because what is there was placed on the page it had.
    package func setPaper(_ paper: Paper, size: PageGeometry? = nil, on page: PageID) async throws(PaperRefusal) {
        guard !isReading else { throw .openToRead }
        requirePages("another paper")
        guard let record = index.record(of: page) else { throw .pageNotLoaded }
        // Chosen for the page as it lies now, so it lies upright on it.
        var geometry = size ?? record.geometry.shown
        // An unchanged paper writes nothing: an index rewritten for no change
        // is a bug (`Docs/Contract.md` — One save).
        if record.paper == paper, paper.isAsset || record.geometry == geometry { return }
        guard !record.paper.isAsset else { throw .pageHasAssetPaper }
        guard geometry.isWithinBounds else { throw .geometryOutOfBounds }
        if geometry != record.geometry.shown { try checkEmpty(page) }
        if paper.isAsset {
            try checkEmpty(page)
            guard let aspect = await renderer.aspect(of: paper) else { throw .assetUnreadable }
            guard !isReading else { throw .openToRead }
            // The page may have changed while the asset was being measured.
            try checkEmpty(page)
            let sized = PageGeometry.fitting(width: record.geometry.width, aspect: aspect)
            guard sized.isWithinBounds else { throw .geometryOutOfBounds }
            geometry = sized
        }
        index = index.withPages(index.pages.map { $0.id == page ? $0.with(paper: paper, geometry: geometry) : $0 })
        bumpContentVersion(of: page)
        indexSeq += 1
        emitStructure(answering: nil)
        markDirty()
        rerenderComposite(of: page)
    }

    /// Asset paper covers the whole page and resizes it, so a page with
    /// anything on it would lose it behind the paper or off its edge, and a
    /// PDF page or a photo would lose its own.
    private func checkEmpty(_ page: PageID) throws(PaperRefusal) {
        guard paper(of: page)?.isAsset != true else { throw .pageHasAssetPaper }
        guard case .ready(let content) = states[page] else { throw .pageNotLoaded }
        guard content.revision.isEmpty else { throw .pageNotEmpty }
    }

    /// Whether the page has drawn paper and nothing on it, so it can take a
    /// photo or another size. False while it is loading.
    package func isEmpty(_ page: PageID) -> Bool {
        do { try checkEmpty(page) } catch { return false }
        return true
    }

    package func paper(of page: PageID) -> Paper? { index.record(of: page)?.paper }

    /// The notebook's own page appearance, which wins over the pages'
    /// setting; `nil` follows it.
    package var ownAppearance: PageAppearance? { index.appearance }

    /// Sets the notebook's own page appearance, or with `nil` lets it follow
    /// the pages' setting again. Not an edit, as a paper change is not: it
    /// moves the index, records no entry, and cannot be undone. The value it
    /// already has writes nothing (`Docs/Contract.md` — One save). How the
    /// pages are then drawn is the editor's to resolve and tell back.
    package func setOwnAppearance(_ appearance: PageAppearance?) {
        guard index.appearance != appearance else { return }
        index = index.withAppearance(appearance)
        indexSeq += 1
        markDirty()
    }

    /// One new page per PDF page, inserted at `place`, or after the current
    /// page as it is once the asset is written, each sized to its source extent with that PDF page as its paper. The asset
    /// is written once. No layer: the `pdf` layer kind is for a clipping
    /// placed on a page, not for a page that *is* the PDF. Returns the pages
    /// it made, in source order.
    ///
    /// Every page is measured before anything is written, so a refusal
    /// (`PDFSource.records`) leaves no page and no asset behind.
    ///
    /// A notebook whose only page has nothing on it takes the PDF in that
    /// page's place (decided R2-07).
    @discardableResult
    package func importPDF(_ data: Data, at place: PagePlace? = nil) async throws(FormatFault) -> [PageID] {
        try requireWriting()
        requirePages("a PDF's pages")
        guard let source = PDFSource(data: data), source.pageCount > 0 else { throw .invalidWrite("PDF could not be opened") }
        let asset = AssetRef(id: AssetID(), format: .pdf)
        let pages = try source.records(on: asset).map { NewPage($0) }
        try await writeAsset(data, asset)
        try requireWriting()
        if let page = place?.page, index.record(of: page) == nil { throw .invalidWrite("the page the PDF would go beside is gone") }
        let replaced = untouchedOnlyPage()
        let place = place ?? .after(currentPageID)
        guard let replaced else { return putIn(pages, .added, at: place, pushing: false) }
        let created = insertPages(pages, at: place, answering: nil, pushing: false)
        if let first = created.first {
            handSideTabs(of: replaced, to: first)
            handTags(of: replaced, to: first)
        }
        deletePage(replaced)
        return created
    }

    /// The notebook's only page when it has drawn paper and nothing on it:
    /// no ink and no layer, so no text box either. What was drawn there and
    /// undone does not count (decided R3-03); `deletePage` takes its history
    /// with it. A page that is not loaded is not known to be blank, and stays.
    private func untouchedOnlyPage() -> PageID? {
        guard index.pages.count == 1, let record = index.pages.first, record.paper.drawn != nil,
              case .ready(let content) = states[record.id],
              content.revision.isEmpty
        else { return nil }
        return record.id
    }

    /// One new page per scanned page, at `place` or after the current page,
    /// in scan order, each keeping the current page's width and taking the scan's
    /// aspect the way `appendPage` measures asset paper. Returns what it made.
    ///
    /// Here rather than in `TNEditor` because page order is the notebook's
    /// (`Docs/Contract.md`, Custody), and inserted as one run: one
    /// `emitStructure` and one `markDirty`, not the per-page storm N calls to
    /// `appendPage` would kick, each restating the whole page list to the
    /// canvas.
    ///
    /// A page that cannot be stored or measured stops the run, and what was
    /// made before it is inserted before the error is thrown. The pages go in
    /// once, after the last suspension, so the page the run follows is
    /// checked once, there: if it was deleted while the scan was stored, the
    /// end of the notebook is the only answer left, and a default is what the
    /// contract forbids, so nothing is inserted.
    package func importScan(_ images: [Data], at place: PagePlace? = nil) async throws(FormatFault) -> [PageID] {
        try requireWriting()
        requirePages("a scan's pages")
        guard !images.isEmpty else { return [] }
        // The width is the current page's, read once: every page of one scan
        // is the same width, whatever the reader does while it runs.
        let width = currentRecord.geometry.upright.width
        let place = place ?? .after(currentPageID)
        var made: [NewPage] = []
        var stopped: FormatFault?
        for (offset, data) in images.enumerated() {
            let number = offset + 1
            let asset: AssetRef
            do {
                asset = try await storeImageAsset(data)
            } catch {
                stopped = .invalidWrite("scanned page \(number) could not be stored: \(error.description)")
                break
            }
            guard let aspect = await renderer.aspect(of: .image(asset)) else {
                stopped = .invalidWrite("scanned page \(number) could not be measured")
                break
            }
            let geometry = PageGeometry.fitting(width: width, aspect: aspect)
            guard geometry.isWithinBounds else {
                stopped = .invalidWrite("scanned page \(number) is outside the page bounds")
                break
            }
            made.append(NewPage(PageRecord(id: PageID(), geometry: geometry, paper: .image(asset))))
        }
        try requireWriting()
        if let page = place.page, index.record(of: page) == nil { throw .invalidWrite("the page the scan would follow is gone") }
        let created = made.isEmpty ? [] : putIn(made, .added, at: place, pushing: false)
        if let stopped { throw stopped }
        return created
    }

    /// A photo normalized to HEIC and published as an asset, ready to be a
    /// page's paper.
    package func storeImageAsset(_ data: Data) async throws(FormatFault) -> AssetRef {
        try requireWriting()
        guard let normalized = await Task.detached(priority: .userInitiated, operation: { ImageImport.normalize(data) }).value else {
            throw .invalidWrite("image could not be decoded")
        }
        guard normalized.size.isValid else { throw .invalidWrite("image is outside the asset bounds") }
        let asset = AssetRef(id: AssetID(), format: .heic)
        try await writeAsset(normalized.heic, asset)
        return asset
    }

    /// A photo as a page's paper: normalized to HEIC, published, applied.
    package func importImageAsPaper(_ data: Data, on page: PageID) async throws(FormatFault) {
        try requireWriting()
        do { try checkEmpty(page) } catch { throw .invalidWrite("paper refused: \(error)") }
        let asset = try await storeImageAsset(data)
        do { try await setPaper(.image(asset), on: page) } catch { throw .invalidWrite("paper refused: \(error)") }
    }

    /// A page's composite and ink rendered to one asset at asset resolution.
    /// The source page is untouched; the caller decides which empty page the
    /// result becomes the paper of. A page with a text box open is refused,
    /// as a duplicate is: the typing is not in custody yet.
    package func flatten(_ page: PageID) async throws(FormatFault) -> AssetRef {
        guard let record = index.record(of: page) else { throw .invalidWrite("no such page") }
        guard case .ready(let content) = states[page] else { throw .invalidWrite("page \(page) is not ready") }
        guard content.textEditing == nil else { throw .invalidWrite("page \(page) has a text box open") }
        guard let heic = await renderer.flattened(
            geometry: record.geometry, paper: record.paper.byDay, layers: content.layers, ink: content.ink, beside: content.revision.beside,
            as: "public.heic" as CFString
        ) else { throw .invalidWrite("page \(page) could not be flattened") }
        let asset = AssetRef(id: AssetID(), format: .heic)
        try await writeAsset(heic, asset)
        return asset
    }

    /// What a template prints, put beside the notebook's other assets before
    /// a page is given a paper that names it. One already here is the same
    /// bytes and writes nothing.
    package func holdArtwork(_ data: Data, as asset: AssetRef) async throws(FormatFault) {
        try await writeAsset(data, asset)
    }

    /// What is on a page, as the artwork of a template (`Renderer.artwork`),
    /// or nil when there is nothing on it but its own drawn marks. The page
    /// is untouched, and nothing is written: the bytes are the library's. One
    /// with a text box open is refused, as a flatten is.
    package func artwork(of page: PageID) async throws(FormatFault) -> Data? {
        guard let record = index.record(of: page) else { throw .invalidWrite("no such page") }
        guard case .ready(let content) = states[page] else { throw .invalidWrite("page \(page) is not ready") }
        guard content.textEditing == nil else { throw .invalidWrite("page \(page) has a text box open") }
        let seen = content.revision.read
        if record.paper.drawn != nil, seen.layers.allSatisfy(\.isNote), !seen.ink.strokes.contains(where: \.isVisible) { return nil }
        let ink = Ink(strokes: content.ink.strokes.filter(\.isVisible)), beside = content.revision.beside
        guard let pdf = await renderer.artwork(geometry: record.geometry, paper: record.paper, layers: content.layers, ink: ink, beside: beside) else {
            throw .invalidWrite("page \(page) could not be drawn")
        }
        return pdf
    }

    /// An import resumes after its awaits whether or not the notebook closed
    /// meanwhile, so its asset write asks the latch, as a save does.
    func writeAsset(_ data: Data, _ asset: AssetRef) async throws(FormatFault) {
        guard !isClosed else { throw .invalidWrite("the notebook is closed") }
        try requireWriting()
        try await store.writeAsset(data, asset)
    }
}

/// Where in the page order new pages go.
package enum PagePlace: Sendable, Hashable {
    case before(PageID), after(PageID)
    case last

    /// The page it is beside, or nil at the end.
    package var page: PageID? {
        switch self {
        case .before(let page), .after(let page): page
        case .last: nil
        }
    }
}

/// A new page's paper.
package enum NewPagePaper: Sendable, Equatable {
    case drawn(PageTemplate)
    /// An asset the notebook already holds. The page keeps the chosen width and
    /// takes the asset's aspect, the rule `setPaper` applies to an empty page.
    case asset(Paper)
}

/// Why a new page was refused. Each is decided before anything is
/// inserted, so a refusal leaves nothing behind.
package enum NewPageRefusal: Error, Sendable, Equatable {
    case geometryOutOfBounds(width: Double, height: Double)
    case assetUnreadable(AssetRef)
    /// The page the new one was to go beside was deleted while its asset
    /// paper was measured.
    case pageGone(PageID)
    /// The notebook is open to read only, or came to be while the asset was
    /// measured.
    case openToRead
}

/// Why a paper change was refused. Drawn paper at the page's own size is
/// refused only on a page the notebook does not hold (`pageNotLoaded`) or
/// one whose paper is an asset; the rest are about asset paper and another
/// size.
package enum PaperRefusal: Error, Sendable, Equatable {
    case pageNotLoaded
    case pageHasAssetPaper
    case pageNotEmpty
    case geometryOutOfBounds
    case assetUnreadable
    case openToRead
}
