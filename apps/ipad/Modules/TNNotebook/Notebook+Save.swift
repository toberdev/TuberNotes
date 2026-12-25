import Foundation
import TNCore
import TNFormat
import TNModel
import TNRender

/// The timing constants of the save engine, carried as values so a test
/// can run the engine at speed. The defaults carry the spec's numbers.
package struct SaveSchedule: Sendable {
    /// The idle debounce is `factor × lastSerialize`, clamped; before the
    /// first pass has timed a serialize, `firstSerializeEstimate` stands in.
    package var idleFloor: Duration = .milliseconds(500)
    package var idleCeiling: Duration = .seconds(2)
    package var serializeFactor: Double = 4
    package var firstSerializeEstimate: Duration = .milliseconds(100)
    /// No page stays dirty longer than this without a pass starting.
    package var dirtyCeiling: Duration = .seconds(5)
    package var backoffCap: Duration = .seconds(5)
    package var retryBufferBytes: Int = 64 * 1024 * 1024
    /// How long the current page must stay current before the view state is
    /// written to name it.
    package var viewWriteDelay: Duration = .seconds(1)

    package init() {}
}

/// A page's ink as the engine encodes it, its own and what is on each of its
/// sticky notes, for the ink at `seq`.
struct InkBytes: Sendable {
    let seq: UInt64
    let own: Data
    let held: [InkHolder: Data]
    /// And on each of its plies but its own.
    let plies: [PlyID: Data]

    var count: Int { (held.values.map(\.count) + plies.values.map(\.count)).reduce(own.count, +) }
}

extension Notebook {
    // MARK: The save engine

    /// Recounts the mirror and arms the debounce unless a pass is running
    /// or the notebook is closed; the running pass re-arms at its exit, the
    /// single owner of re-arming. A report after the close arms nothing and
    /// is not a trap: it is late, not invalid.
    func markDirty() {
        countDirty()
        if firstDirtyAt == nil { firstDirtyAt = .now }
        guard !isClosed, currentSave == nil, debounce == nil else { return }
        let interval = nextInterval()
        debounce = Task { [weak self] in
            try? await Task.sleep(for: interval)
            guard let self, !Task.isCancelled else { return }
            // An undone rotation is in the index already, and the ink that
            // goes with it is parked if the page is not loaded: they are one
            // edit, so they are one save.
            if !self.pendingRestores.isEmpty { await self.settlePendingRestores() }
            guard !Task.isCancelled else { return }
            self.debounce = nil
            self.beginSave()
        }
    }

    private func countDirty() { dirtyPageCount = states.values.count(where: \.isDirty) + dirtyAsides.count }

    private func nextInterval() -> Duration {
        if let backoff { return backoff }
        if let firstDirtyAt, firstDirtyAt.duration(to: .now) >= schedule.dirtyCeiling { return .zero }
        let scaled = lastSerialize * schedule.serializeFactor
        return min(max(scaled, schedule.idleFloor), schedule.idleCeiling)
    }

    private struct Captured: Sendable {
        let page: PageID
        let file: PageFile
        /// The ink to write, or nil when the container is unchanged, and the
        /// layers it is among, some of which may hold part of it.
        let ink: Ink?
        let layers: [Layer]
        let editSeq: UInt64
        let inkSeq: UInt64
        let layerFiles: [Layer]
        /// The page's plies, from the lowest. `ink` and `layers` are of its own.
        let plies: [(ply: Ply, content: PlyContent)]

        var others: [PlyID: PlyContent] {
            let own = PlyID(ownOf: page)
            return Dictionary(uniqueKeysWithValues: plies.lazy.filter { $0.ply.id != own }.map { ($0.ply.id, $0.content) })
        }
    }

    /// Capture is synchronous and total; the write is a task.
    private func beginSave() {
        guard !isClosed, currentSave == nil else { return }
        var captured: [Captured] = []
        for page in index.heldPageIDs {
            guard case .ready(let content) = states[page], content.isDirty else { continue }
            let plies = content.revision.everyPly, own = PlyID(ownOf: page)
            // What is on the page's own is filed as the page's, whichever is
            // written on.
            let kept = content.plies == nil ? content.revision.content : plies.first { $0.ply.id == own }?.content ?? PlyContent()
            let file = PageFile(pageID: page, hasInk: content.hasInk, layers: kept.layers.map(\.id))
            captured.append(Captured(
                page: page, file: file,
                ink: content.hasInk && content.inkIsDirty ? kept.ink : nil, layers: kept.layers,
                editSeq: content.editSeq, inkSeq: content.inkSeq,
                layerFiles: content.everyLayer.filter { content.pendingLayerFiles.contains($0.id) }, plies: plies
            ))
        }
        let asides = dirtyAsides.map { (page: $0, aside: self.asides[$0]!) }
        let intended = index
        let indexChanged = indexSeq > savedIndexSeq
        let capturedIndexSeq = indexSeq
        guard !captured.isEmpty || !asides.isEmpty || indexChanged else { firstDirtyAt = nil; return }

        let retry = retryBuffer
        currentSave = Task { [weak self] in
            await self?.performSave(captured: captured, asides: asides, intended: intended, indexChanged: indexChanged, capturedIndexSeq: capturedIndexSeq, retry: retry)
        }
    }

    private func performSave(
        captured: [Captured], asides: [(page: PageID, aside: Aside)], intended: NotebookIndex, indexChanged: Bool, capturedIndexSeq: UInt64, retry: [PageID: InkBytes]
    ) async {
        // One hop off the main actor encodes every page of ink this pass
        // writes; buffered bytes from a failed pass are reused as long as
        // the ink has not changed since.
        var serialized: [PageID: InkBytes] = [:]
        var toSerialize: [(page: PageID, seq: UInt64, ink: Ink, layers: [Layer], others: [PlyID: PlyContent])] = []
        let isBoard = intended.kind == .whiteboard
        for item in captured {
            // A board's own ink goes as it is, and its store encodes the tiles
            // that changed.
            guard let ink = item.ink, !isBoard || item.layers.contains(where: \.holdsInk) else { continue }
            if let buffered = retry[item.page], buffered.seq == item.inkSeq {
                serialized[item.page] = buffered
            } else {
                toSerialize.append((item.page, item.inkSeq, ink, item.layers, item.others))
            }
        }
        if !toSerialize.isEmpty {
            let clock = ContinuousClock()
            let started = clock.now
            let encoded = await Task.detached(priority: .utility) {
                toSerialize.map { page in
                    let filed = page.ink.filed(among: page.layers), others = page.others.mapValues { $0.ink.filed(among: $0.layers) }
                    let held = others.values.reduce(into: filed.held) { $0.merge($1.held) { $1 } }
                    return (page.page, InkBytes(
                        seq: page.seq, own: isBoard ? Data() : InkEngine.encode(filed.own), held: held.mapValues(InkEngine.encode),
                        plies: others.mapValues { InkEngine.encode($0.own) }
                    ))
                }
            }.value
            lastSerialize = started.duration(to: clock.now)
            for (page, bytes) in encoded { serialized[page] = bytes }
        }
        let writes = captured.map { item in
            let board = isBoard ? item.ink.map { InkWrite.strokes($0.filed(among: item.layers).own) } : nil
            let bytes = serialized[item.page]
            return PageWrite(
                file: item.file, ink: board ?? bytes.map { .archive($0.own) } ?? .unchanged, layerFiles: item.layerFiles, held: bytes?.held ?? [:],
                tables: bytes == nil ? [] : (item.layers + item.others.values.flatMap(\.layers)).filter { $0.table != nil }.map(\.id),
                plies: item.plies.map { ply, content in
                    guard ply.id != PlyID(ownOf: item.page) else { return PlyWrite(ply: ply) }
                    // One made since the ink last changed has none.
                    return PlyWrite(ply: ply, layers: content.layers.map(\.id), ink: bytes.map { $0.plies[ply.id] ?? InkEngine.encode(Ink()) })
                },
                tasks: item.ink.map { ink in item.others.values.reduce(ink.tasks(among: item.layers)) { $0 + $1.ink.tasks(among: $1.layers) } }
            )
        }

        // A few lines at most, and only while someone presents.
        let beside = asides.isEmpty ? [:] : await Task.detached(priority: .utility) {
            Dictionary(uniqueKeysWithValues: asides.map { ($0.page, InkEngine.encode($0.aside.ink)) })
        }.value

        let batch = SaveBatch(index: intended, indexChanged: indexChanged, pages: writes, asides: beside)
        do {
            let report = try await store.save(batch)
            for item in captured where report.committed.contains(item.page) && report.refusals[item.page] == nil {
                withContent(item.page) { content in
                    content.savedSeq = max(content.savedSeq, item.editSeq)
                    content.savedInkSeq = max(content.savedInkSeq, item.inkSeq)
                    // A restore that landed while this pass was writing
                    // re-pends a layer it wrote; un-pending by id alone would
                    // drop that value from the next page file and close clean
                    // with the undone one on disk. Layers have no sequence,
                    // so the value is the check.
                    let layers = content.everyLayer
                    for written in item.layerFiles {
                        let held = layers.first { $0.id == written.id }
                        if held == nil || held == written { content.pendingLayerFiles.remove(written.id) }
                    }
                }
                retryBuffer[item.page] = nil
            }
            for (page, aside) in asides {
                guard let held = self.asides[page] else { continue }
                self.asides[page]?.savedSeq = max(held.savedSeq, aside.seq)
            }
            // A refused page stays dirty and every pass captures it again.
            // One the store will refuse again keeps its bytes, so those
            // passes do not re-encode the drawing.
            var kept = 0
            for (page, refusal) in report.refusals {
                TNLog.event(.notebook, "page \(page) refused: \(refusal)")
                guard !refusal.isTransient, let entry = serialized[page] else { continue }
                kept += entry.count
                if kept <= schedule.retryBufferBytes { retryBuffer[page] = entry }
            }
            // An index that left out a page this pass captured stays owed, so
            // the pass that lands the page's file rewrites the index to name
            // it. A placeholder is never captured, so it never holds it
            // (`Docs/Contract.md` — One save).
            if report.indexWritten, report.omitted.isDisjoint(with: captured.map(\.page)) {
                savedIndexSeq = max(savedIndexSeq, capturedIndexSeq)
            }
            if report.indexWithheld {
                lastSaveError = .indexWithheld
            } else if !report.refusals.isEmpty {
                lastSaveError = .pagesRefused(report.refusals)
            } else {
                lastSaveError = nil
            }
            backoff = nil
        } catch {
            if case .insufficientSpace(let needed, let available) = error {
                lastSaveError = .insufficientSpace(needed: needed, available: available)
            } else {
                lastSaveError = .io(error)
            }
            var total = 0
            for (page, entry) in serialized {
                total += entry.count
                if total <= schedule.retryBufferBytes { retryBuffer[page] = entry }
            }
            backoff = min((backoff ?? schedule.idleFloor) * 2, schedule.backoffCap)
            TNLog.event(.notebook, "save failed: \(error); backoff \(String(describing: backoff))")
        }
        currentSave = nil
        firstDirtyAt = nil
        countDirty()
        if isDirty { markDirty() }
    }

    /// Runs a pass now and waits for it, and for any pass already running.
    /// Every pending revision is in custody first, so the pass writes it.
    /// A closed notebook runs and waits for nothing.
    package func flush() async {
        guard !isClosed else { return }
        await settlePendingRestores()
        debounce?.cancel()
        debounce = nil
        if let running = currentSave { await running.value }
        if isDirty {
            beginSave()
            if let running = currentSave { await running.value }
        }
    }

    /// A revision parked for a page not in custody moves no counter, so
    /// until it is adopted the notebook reports clean with an undo unsaved.
    /// The page is read here rather than waited for, because a scroll can
    /// cancel the window's load and then nothing would adopt the revision.
    /// A load still in flight when the read lands is cancelled; one that
    /// landed first adopted the revision itself. A page that cannot be read
    /// keeps its revision parked, and its own load refuses it as before.
    private func settlePendingRestores() async {
        var settled = false
        for page in Array(pendingRestores.keys) {
            guard var content = await unloadedContent(of: page),
                  pendingRestores.removeValue(forKey: page) != nil
            else { continue }
            install(&content, on: page)
            settled = true
        }
        guard settled else { return }
        markDirty()
        onAsyncChange?()
    }

    /// A page read here rather than by the window's load. One outside the
    /// window is held as an import's page is: retired, unpushed and without a
    /// composite, until the window pushes it on entry or `prune` frees it once
    /// saved.
    private func install(_ content: inout PageContent, on page: PageID) {
        loads[page]?.cancel()
        loads[page] = nil
        let shown = wanted.contains(page)
        content.retired = !shown
        states[page] = .ready(content)
        if shown {
            emitContent(page)
            rerenderComposite(of: page)
        }
    }

    /// Reads `page` if the notebook does not hold it, for an edit asked for
    /// from off the page. False when it can't be read.
    func takeUp(_ page: PageID) async -> Bool {
        switch states[page] {
        case .ready: return true
        case .unreadable, nil: return false
        case .unloaded, .loading: break
        }
        guard var content = await unloadedContent(of: page), !isClosed else { return false }
        switch states[page] {
        case .ready: return true
        case .unreadable, nil: return false
        case .unloaded, .loading: break
        }
        if pendingRestores.removeValue(forKey: page) != nil { markDirty() }
        install(&content, on: page)
        return true
    }

    /// The final pass. A clean answer means nothing more is armed or started.
    package func close() async -> CloseOutcome {
        guard !isClosed else { return .clean }
        await flush()
        // A discard, or a second close, can latch during the flush.
        guard !isClosed else { return .clean }
        viewWrite?.cancel()
        try? await store.writeView(ViewState(currentPageID: currentPageID, cameras: cameras))
        await readingWrite?.value
        // A dirty close leaves the notebook open: the checkout stays, the
        // banner shows, and the next flush retries. Only a clean close ends it.
        if isDirty { return .dirty(pages: dirtyPages, indexUnsaved: indexSeq > savedIndexSeq) }
        isClosed = true
        passReadTurns()
        return .clean
    }

    /// The close without its final pass: the unsaved pages are abandoned on
    /// purpose. A pass already running cannot be called back, so it is waited
    /// for: the checkout ends with no pass running and nothing armed. A write
    /// already in the store still lands.
    package func discard() async {
        debounce?.cancel()
        debounce = nil
        for load in loads.values { load.cancel() }
        loads.removeAll()
        viewWrite?.cancel()
        isClosed = true
        passReadTurns()
        if let running = currentSave { await running.value }
    }
}
