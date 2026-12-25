import CoreGraphics
import Foundation
import Observation
import TNCore
import TNFormat
import TNModel
import TNRender

/// The notebook: custody of every page's newest ink, the page order, and
/// the save engine. `@MainActor`; the store is an actor behind a seam.
///
/// Observed properties are stored mirrors. Everything heavy is ignored by
/// observation, so a stroke never invalidates a view.
@MainActor @Observable
package final class Notebook {
    // MARK: Observed mirrors

    package private(set) var pageCount: Int = 0
    package internal(set) var currentPageID: PageID
    package internal(set) var dirtyPageCount: Int = 0
    package internal(set) var lastSaveError: SaveFailure?
    package internal(set) var isClosed = false

    // MARK: Custody

    @ObservationIgnored package let store: any PackageStoring
    @ObservationIgnored package let renderer: Renderer
    @ObservationIgnored package let notebookID: NotebookID
    /// The scale composites are first rendered at: a 2x display at fit width.
    package static let baseCompositeScale: CGFloat = 2
    @ObservationIgnored package internal(set) var index: NotebookIndex {
        didSet { if linkedBy == nil { linkedBy = oldValue } }
    }
    /// The index the links on the ready pages were last named by, until a
    /// drain has named them by the one there is now.
    @ObservationIgnored var linkedBy: NotebookIndex?
    /// What each notebook a link could go to is called. The library's, told
    /// here whenever it reads them again.
    @ObservationIgnored package internal(set) var notebookNames: [NotebookID: String] = [:]
    /// Whether it is open to read only, on this device.
    @ObservationIgnored package internal(set) var isReading: Bool
    @ObservationIgnored var readingWrite: Task<Void, Never>?
    /// Where each board was last looked at, as its canvas last reported it;
    /// a board with none is at `BoardCamera.home`. Empty in a notebook.
    @ObservationIgnored package internal(set) var cameras: [PageID: BoardCamera] = [:]
    /// Where on its board the last undo or redo changed ink, until the
    /// binding has shown it.
    @ObservationIgnored var changedPlace: (board: PageID, rect: CGRect)?
    /// What the last edit nudged, and how it left the page; nil when it did
    /// something else.
    @ObservationIgnored var nudged: (selection: CanvasSelection, revision: PageRevision)?
    @ObservationIgnored var indexSeq: UInt64 = 0
    @ObservationIgnored var savedIndexSeq: UInt64 = 0
    @ObservationIgnored var states: [PageID: PageState] = [:]
    /// What is written beside the pages, for those taken up
    /// (`Notebook+Aside.swift`). Let go once saved, as presenting ends.
    @ObservationIgnored var asides: [PageID: Aside] = [:]
    @ObservationIgnored var wanted: Set<PageID> = []
    /// When each page was last in the window, by the window report's
    /// count: what `prune` keeps the newest of.
    @ObservationIgnored var lastWanted: [PageID: UInt64] = [:]
    @ObservationIgnored private var windowReports: UInt64 = 0

    /// Cache: clean pages outside the window, held ready with their ink and
    /// composite after the runtime has let them go, so a page turned back to
    /// or jumped to again is drawn at once instead of read, decoded and
    /// rendered again. Owner: this notebook, in `states`. Bound:
    /// `pageCacheBudget` bytes by `cachedCost`, sized to the memory the app
    /// has left. Evictor: `prune(keeping:)`, which the binding runs on every
    /// window report with the budget read then, the page last in the window
    /// kept first; `memoryPressure`, which cuts it to a quarter on a warning
    /// and empties it when critical; and `prune()` with none on the app's
    /// memory warning and on a change of appearance. A page that is dirty,
    /// still wanted, or not yet retired by the runtime is never in it, so
    /// the cache holds nothing a save or a canvas still needs.
    ///
    /// The budget is `cacheShare` of what the app could still allocate if
    /// the cache held nothing, less `cacheMargin`: the cache's own bytes are
    /// counted back in, so the budget does not shrink as the cache fills,
    /// and moves only as the rest of the app's memory and the system's
    /// limit do.
    package var pageCacheBudget: Int {
        let open = Self.cacheShare * Double(headroom() + cachedBytes - Self.cacheMargin)
        return min(max(0, Int(open)), pressureCeiling ?? .max)
    }
    /// Half: the other half of what is left beyond the margin stays free
    /// for whatever the app does next, an import or another notebook.
    package static let cacheShare = 0.5
    /// A gigabyte the cache never reaches into: the canvases' surfaces and
    /// textures on the GPU, a few hundred megabytes on the largest iPad,
    /// the renderers' caches, the undo history, the ink being written and
    /// a PDF being imported all fit in it with room over.
    package static let cacheMargin = 1 << 30
    /// What the process may still allocate, in bytes, read at every prune.
    /// The system's count in the app; a test sets its own.
    @ObservationIgnored package var headroom: @MainActor () -> Int = { MemoryHeadroom.available() }
    /// The most the cache may hold while the system is pressed, from a
    /// warning until the pressure is back to normal.
    @ObservationIgnored private var pressureCeiling: Int?

    /// The system's memory pressure. A warning cuts the cache to a quarter
    /// of what it holds at once and holds it there; a critical level lets
    /// every kept page go and keeps none; normal lifts the ceiling. Pages a
    /// save, a canvas or an undo still needs are never let go.
    package func memoryPressure(_ level: MemoryPressure) {
        switch level {
        case .normal:
            pressureCeiling = nil
        case .warning:
            let ceiling = min(cachedBytes / 4, pressureCeiling ?? .max)
            pressureCeiling = ceiling
            prune(keeping: ceiling)
        case .critical:
            pressureCeiling = 0
            prune()
        }
        TNLog.event(.pages, "memory pressure \(level); the page cache holds \(cachedBytes >> 20) MB")
    }

    /// Readable, like the save engine's two tasks, so a test can await a
    /// load and see where it landed without a member that exists only for it.
    @ObservationIgnored var loads: [PageID: Task<Void, Never>] = [:]
    /// Loads waiting for their read, in the order they began. The store
    /// reads one page at a time, so a read sent there waits behind every
    /// read sent before it, and a load the window cancels after it sent its
    /// read still reads: a fling past four hundred pages queued four hundred
    /// reads ahead of the page it stopped on. A load sends its read only
    /// when one of `readsAtOnce` turns is free, the waiting page the window
    /// names nearest its focus first, and one the window has left gives its
    /// turn up unread.
    @ObservationIgnored private var readsWaiting: [(page: PageID, generation: UInt64, turn: CheckedContinuation<Bool, Never>)] = []
    @ObservationIgnored private var readsOut = 0
    /// Two: one read at the store and the next queued behind it, so the
    /// store never waits on the main actor between pages.
    private static let readsAtOnce = 2
    /// The last window, nearest the focus first, as `windowChanged` named it.
    @ObservationIgnored private var windowOrder: [PageID] = []
    @ObservationIgnored private var nextGeneration: UInt64 = 1
    @ObservationIgnored private var nextStructureSeq: UInt64 = 1
    @ObservationIgnored private var nextInkSeq: UInt64 = 1
    @ObservationIgnored var changes: [NotebookChange] = []
    @ObservationIgnored var history = EditHistory()
    /// An undo or redo whose page was not loaded: applied when the page
    /// arrives. One slot: the last stash is the revision the page will have.
    @ObservationIgnored var pendingRestores: [PageID: PageRevision] = [:]
    /// Bumped by every change that alters what a page looks like: ink,
    /// layers, paper. Never reset by unload, because content is only dropped
    /// when clean (`prune()`), so the version on reload still describes the
    /// page. Every layer edit bumps in one place, `commitLayerEdit`. Ink, a
    /// restore, paper and an inserted page each bump for themselves, so
    /// those sites are enumerated and `NotebookCustodyTests` is the enforcement.
    @ObservationIgnored var contentVersions: [PageID: UInt64] = [:]
    /// How the pages are drawn now, as the editor last told it: what every
    /// composite and thumbnail is rendered in. Not saved and not the
    /// notebook's own appearance, which is in the index: the editor resolves
    /// this from that, the pages' setting and the theme. The editor tells
    /// it before the first window report asks for a page; until then a
    /// notebook draws light pages, which no page has been drawn in yet.
    @ObservationIgnored package private(set) var drawnAppearance: PageAppearance = .light
    /// How often every page was drawn again for a change of fonts.
    @ObservationIgnored private var drawings: UInt64 = 0
    /// What this iPad shows on a planner's pages (`show`).
    @ObservationIgnored package private(set) var plannerMarks = PlannerMarks.none
    /// The last ones asked for, how many times that has been, and whether they
    /// are still on their way to the renderer.
    @ObservationIgnored private var wantedMarks = PlannerMarks.none
    @ObservationIgnored private var markTurn: UInt64 = 0
    @ObservationIgnored private var isShowingMarks = false
    /// What a picture is drawn in besides its page, as it is now. While marks
    /// are on their way it may be drawn with either, so that is a time apart.
    private struct Drawing: Equatable { let appearance: PageAppearance, drawings: UInt64, marks: UInt64 }
    private var drawing: Drawing { Drawing(appearance: drawnAppearance, drawings: drawings, marks: 2 * markTurn + (isShowingMarks ? 0 : 1)) }
    /// The opacity the screen draws the assistant's notes at: 1 shown, 0
    /// hidden, between them dimmed. This tab's, in memory, and never saved;
    /// only the composite reads it (`Notebook+Notes.swift`).
    @ObservationIgnored package internal(set) var noteOpacity: Double = 1
    /// The strips of tape lifted off what they hide. This tab's, in memory
    /// until the notebook closes, and never saved, undone or copied: the
    /// layers held say nothing of it, and only what the screen is drawn from
    /// does (`shown`, in `Notebook+Tape.swift`).
    @ObservationIgnored package internal(set) var liftedTapes: Set<LayerID> = []
    /// The ply last written on of each page that has some, for as long as the
    /// notebook is open: a page read again opens on it.
    @ObservationIgnored var pickedPlies: [PageID: PlyID] = [:]

    // MARK: Save engine

    @ObservationIgnored package let schedule: SaveSchedule
    @ObservationIgnored var debounce: Task<Void, Never>?
    @ObservationIgnored var currentSave: Task<Void, Never>?
    @ObservationIgnored var lastSerialize: Duration
    @ObservationIgnored var firstDirtyAt: ContinuousClock.Instant?
    @ObservationIgnored var backoff: Duration?
    @ObservationIgnored var retryBuffer: [PageID: InkBytes] = [:]
    @ObservationIgnored var viewWrite: Task<Void, Never>?

    private init(store: any PackageStoring, loaded: LoadedNotebook, view: ViewState?, isReading: Bool, schedule: SaveSchedule) {
        self.isReading = isReading
        self.store = store
        self.renderer = Renderer(assets: store)
        self.schedule = schedule
        self.lastSerialize = schedule.firstSerializeEstimate
        self.index = loaded.index
        self.notebookID = loaded.index.notebookID
        let first = loaded.index.pageIDs[0]
        if let view, loaded.index.record(of: view.currentPageID) != nil {
            self.currentPageID = view.currentPageID
        } else {
            self.currentPageID = first
        }
        cameras = (view?.cameras ?? [:]).filter { loaded.index.record(of: $0.key) != nil }
        for page in loaded.index.heldPageIDs {
            if let faults = loaded.pageFaults[page] {
                states[page] = .unreadable(faults)
            } else {
                states[page] = .unloaded
            }
        }
        pageCount = loaded.index.pages.count
    }

    /// Opens a notebook. The index and the view state are read; no page is.
    package static func open(store: any PackageStoring, schedule: SaveSchedule = SaveSchedule()) async throws(FormatFault) -> Notebook {
        let loaded = try await store.load()
        let view = await store.readView()
        let notebook = Notebook(store: store, loaded: loaded, view: view, isReading: await store.readReading(), schedule: schedule)
        notebook.emitStructure(answering: nil)
        return notebook
    }

    // MARK: Reading state

    package func state(of page: PageID) -> PageState? { states[page] }

    package var pageIDs: [PageID] { index.pageIDs }

    package var descriptors: [PageDescriptor] {
        index.pages.map {
            PageDescriptor(
                id: $0.id, geometry: $0.geometry, ground: $0.paper.ground, board: $0.boardGround,
                lines: isWhiteboard ? nil : $0.paper.drawn?.rules?.spacing,
                writing: isWhiteboard ? nil : $0.paper.writingLines(on: $0.geometry)
            )
        }
    }

    package var isDirty: Bool { dirtyPageCount > 0 || indexSeq > savedIndexSeq }

    package var dirtyPages: [PageID] {
        index.heldPageIDs.filter { states[$0]?.isDirty == true || asides[$0]?.isDirty == true }
    }

    /// The changes since the last drain, in order. The binding calls this
    /// after every intention it forwards.
    package func drainChanges() -> [NotebookChange] {
        defer { changes.removeAll() }
        renumberLinks()
        return changes
    }

    // MARK: The window

    /// The complete decoded window. Pages entering it load, or are pushed if
    /// the notebook holds them already; loads for pages leaving it are
    /// cancelled and their results dropped on arrival.
    ///
    /// A page held ready is pushed with a composite, rendered here if it has
    /// none: an import's pages wait for this, so the only composites a long
    /// PDF holds are the window's. A refused page is pushed too, so its
    /// placeholder says why instead of "Loading…".
    package func windowChanged(to pages: [PageID]) {
        windowReports += 1
        windowOrder = pages
        for page in pages { lastWanted[page] = windowReports }
        let newWanted = Set(pages)
        for page in wanted.subtracting(newWanted) {
            loads[page]?.cancel()
            loads[page] = nil
            if case .loading = states[page] { states[page] = .unloaded }
        }
        defer { passReadTurns() }
        let entering = newWanted.subtracting(wanted)
        wanted = newWanted
        for page in pages {
            switch states[page] {
            case .unloaded:
                startLoad(page)
            case .ready(let content) where entering.contains(page):
                withContent(page) { $0.retired = false }
                emitContent(page)
                if content.composite == nil { rerenderComposite(of: page) }
            case .unreadable where entering.contains(page):
                emitContent(page)
            default:
                break
            }
        }
    }

    private func startLoad(_ page: PageID) {
        let generation = nextGeneration
        nextGeneration += 1
        states[page] = .loading(generation: generation)
        let store = self.store
        let record = index.record(of: page)
        let appearance = drawnAppearance, drawing = drawing
        loads[page] = Task { [weak self] in
            let load = PageSteps.begin(.load)
            let bytes: PageBytes
            guard await self?.readTurn(page, generation: generation) == true else { return }
            do {
                let read = PageSteps.begin(.read)
                defer { self?.readDone() }
                bytes = try await store.loadPage(page)
                PageSteps.end(read)
            } catch {
                self?.installLoaded(page, generation: generation, result: .faults([.pageFileUnreadable("\(error)")]), drawnIn: drawing)
                return
            }
            if Task.isCancelled { return }
            let decode = PageSteps.begin(.decode)
            let decoded = await Self.decode(bytes)
            PageSteps.end(decode)
            switch decoded {
            case .ready(var content):
                if Task.isCancelled { return }
                if let picked = self?.pickedPlies[page], let revision = content.revision.writing(on: picked) { _ = content.adopt(revision) }
                let shapes = PageSteps.begin(.shape)
                guard await Self.drawShapes(of: content.ink) else { return }
                PageSteps.end(shapes)
                if let record, let renderer = self?.renderer {
                    let notes = self?.noteOpacity ?? 1, shown = self?.shown(content.layers, on: page) ?? content.layers
                    let bare = content.revision.beside, beside = self?.shown(bare, on: page) ?? bare
                    let composite = PageSteps.begin(.composite)
                    content.composite = await renderer.screenPicture(
                        of: record, layers: shown, beside: beside, scale: Notebook.baseCompositeScale, appearance: appearance, notes: notes
                    )
                    content.pictured = beside
                    PageSteps.end(composite)
                }
                if Task.isCancelled { return }
                PageSteps.end(load)
                self?.installLoaded(page, generation: generation, result: .ready(content), drawnIn: drawing)
            case .faults(let faults):
                self?.installLoaded(page, generation: generation, result: .faults(faults), drawnIn: drawing)
            }
        }
    }

    /// Waits for a turn to read `page`: true once it may, false when the
    /// load it serves is no longer the page's, which then reads nothing.
    private func readTurn(_ page: PageID, generation: UInt64) async -> Bool {
        guard readsOut < Self.readsAtOnce, readsWaiting.isEmpty else {
            return await withCheckedContinuation { readsWaiting.append((page, generation, $0)) }
        }
        readsOut += 1
        return true
    }

    private func readDone() {
        readsOut -= 1
        passReadTurns()
    }

    /// Hands free turns to the waiting loads still current, those the
    /// window names first and nearest its focus, and lets every load no
    /// longer current go unread.
    func passReadTurns() {
        readsWaiting.removeAll { waiting in
            guard !isClosed, case .loading(let current) = states[waiting.page], current == waiting.generation else {
                waiting.turn.resume(returning: false)
                return true
            }
            return false
        }
        guard readsOut < Self.readsAtOnce, !readsWaiting.isEmpty else { return }
        let rank = Dictionary(windowOrder.enumerated().map { ($1, $0) }, uniquingKeysWith: min)
        while readsOut < Self.readsAtOnce, !readsWaiting.isEmpty {
            let next = readsWaiting.indices.min { (rank[readsWaiting[$0].page] ?? .max, $0) < (rank[readsWaiting[$1].page] ?? .max, $1) }!
            readsOut += 1
            readsWaiting.remove(at: next).turn.resume(returning: true)
        }
    }

    package enum LoadOutcome: Sendable {
        case ready(PageContent)
        case faults([PageFault])
    }

    /// Bytes to content, or to the faults that refuse them. The one judgment
    /// for a load, a thumbnail of an unloaded page, and the library's cover of
    /// a closed notebook, so a corrupt page reaches the same verdict on every
    /// path. Runs in the caller's task, on the generic executor: a load's
    /// decode is cancelled with its window.
    package nonisolated static func decode(_ bytes: PageBytes) async -> LoadOutcome {
        var faults = bytes.faults
        var ink = bytes.ink
        if let archive = bytes.inkArchive {
            switch InkEngine.decode(archive) {
            case .success(let decoded): ink = decoded
            case .failure(let fault): faults.append(.inkArchiveUndecodable(fault.rawValue))
            }
        }
        var held: [InkHolder: Ink] = [:]
        for (holder, archive) in bytes.held {
            switch InkEngine.decode(archive) {
            case .success(let decoded): held[holder] = decoded
            case .failure(let fault): faults.append(.inkArchiveUndecodable(fault.rawValue))
            }
        }
        var plies: [PlyID: Ink] = [:]
        for ply in bytes.plies {
            guard let archive = ply.ink else { continue }
            switch InkEngine.decode(archive) {
            case .success(let decoded): plies[ply.ply.id] = decoded
            case .failure(let fault): faults.append(.inkArchiveUndecodable(fault.rawValue))
            }
        }
        guard faults.isEmpty else { return .faults(faults) }
        let page = Ink.gathered(own: ink ?? Ink(), held: held, bytes.layers, tasks: bytes.tasks), own = PlyID(ownOf: bytes.file.pageID)
        guard !bytes.plies.isEmpty else { return .ready(PageContent(ink: page.ink, layers: page.layers, hasInk: bytes.file.hasInk)) }
        return .ready(PageContent(PageRevision(bytes.plies.map { ply in
            guard ply.ply.id != own else { return (ply.ply, PlyContent(ink: page.ink, layers: page.layers.stacked)) }
            let on = Ink.gathered(own: plies[ply.ply.id] ?? Ink(), held: held, ply.layers, tasks: bytes.tasks)
            return (ply.ply, PlyContent(ink: on.ink, layers: on.layers.stacked))
        }), hasInk: bytes.file.hasInk))
    }

    /// Every stroke's shape, drawn by the engine here rather than by the
    /// canvas that is built over the page on the main thread, where a page
    /// of dense writing cost a frame or more. A stroke keeps its shape once
    /// drawn, so the canvas's curves reuse it. Runs in the caller's task,
    /// on the generic executor, and stops when the load is cancelled: false
    /// then.
    nonisolated static func drawShapes(of ink: Ink) async -> Bool {
        for (n, stroke) in ink.strokes.enumerated() {
            if n % 64 == 0, Task.isCancelled { return false }
            _ = stroke.drawn
        }
        return !Task.isCancelled
    }

    /// `drawnIn` is what the load's composite was rendered in: an appearance
    /// or fonts that changed while the load was out have it rendered again.
    private func installLoaded(_ page: PageID, generation: UInt64, result: LoadOutcome, drawnIn: Drawing) {
        guard !isClosed, case .loading(let current) = states[page], current == generation else { return }
        loads[page] = nil
        guard wanted.contains(page) else {
            TNLog.event(.notebook, "dropped a stale load for page \(page)")
            states[page] = .unloaded
            return
        }
        switch result {
        case .ready(var content):
            // Folded in here rather than through `apply`, so the snapshot
            // `emitContent` builds carries the restored ink and layers under
            // its one echo sequence. A second push would be a second
            // sequence, and the canvas would report the first as an edit.
            let restored = pendingRestores.removeValue(forKey: page).map { content.adopt($0) }
            states[page] = .ready(content)
            if content.isDirty { markDirty() }
            emitContent(page)
            // The composite the load built came from the layers on disk, and
            // in the appearance and fonts the pages had when it began.
            if restored?.layers == true || drawnIn != drawing { rerenderComposite(of: page) }
        case .faults(let faults):
            states[page] = .unreadable(faults)
            pendingRestores[page] = nil
            history.forget(page)
            emitContent(page)
        }
        onAsyncChange?()
    }

    func emitContent(_ page: PageID) {
        guard let state = states[page] else { return }
        let snapshot: PageSnapshot
        switch state {
        case .ready(let content):
            let seq = InkSeq(nextInkSeq); nextInkSeq += 1
            snapshot = .editable(
                id: page, ink: content.ink, layers: shown(content.layers, on: page), beside: shown(content.revision.beside, on: page),
                composite: content.composite, inkSeq: seq
            )
        case .unreadable(let faults):
            snapshot = .placeholder(id: page, faults: faults)
        case .unloaded, .loading:
            return
        }
        changes.append(.content(snapshot))
    }

    func emitStructure(answering: ReportSeq?) {
        let seq = StructureSeq(nextStructureSeq); nextStructureSeq += 1
        var answering = answering
        // Several pages gone in one edit are one new order. Told of the first
        // alone, the runtime answers with a window that names the others, and
        // is then sent pages it no longer has.
        if case .structure(_, _, let owed)? = changes.last, owed == nil || answering == nil {
            changes.removeLast()
            answering = answering ?? owed
        }
        changes.append(.structure(descriptors, seq: seq, answering: answering))
        pageCount = index.pages.count
    }

    func withContent(_ page: PageID, _ mutate: (inout PageContent) -> Void) {
        guard case .ready(var content) = states[page] else { return }
        mutate(&content)
        states[page] = .ready(content)
    }

    // MARK: Ink custody

    /// A report from the runtime. The value travels; custody is now here.
    ///
    /// `gestures` are the person's pen gestures for the stroke in hand,
    /// asked for on every report; the notebook holds no copy, because a
    /// preference is never notebook state. A scribble erases inside this
    /// call, so the one entry recorded below runs from the revision before
    /// the scribble to the revision after the ink under it went.
    ///
    /// `drawn`: the stroke as the hand drew it, when a hold turned the one
    /// that landed, the ink's last, into a shape or a straight line. Two
    /// entries are recorded, the stroke as drawn and then the shape in its
    /// place, so one undo puts back what the hand drew; no gesture runs.
    package func inkChanged(on page: PageID, _ ink: Ink, drawn: InkStroke? = nil, gestures: PenGestures = .off) {
        requireWriting("ink")
        guard case .ready(var content) = states[page] else {
            TNPrecondition.fail("ink reported for page \(page) which is not ready: \(String(describing: states[page]))")
        }
        if let drawn {
            guard let landed = ink.strokes.last, landed.id != drawn.id,
                  !content.ink.strokes.contains(where: { $0.id == landed.id || $0.id == drawn.id }) else {
                TNPrecondition.fail("a stroke as drawn reported on page \(page) with no new stroke turned from it")
            }
            var asDrawn = ink
            asDrawn.strokes[asDrawn.strokes.count - 1] = drawn
            let captured = content.revision
            content.setInk(asDrawn)
            recordEdit(on: page, from: captured, to: content.revision)
            let middle = content.revision
            content.setInk(ink)
            recordEdit(on: page, from: middle, to: content.revision)
            states[page] = .ready(content)
            bumpContentVersion(of: page)
            markDirty()
            return
        }
        // The canvas puts a stroke on the note or in the cell it is on as its
        // own layers have them, which are a render old after an undo.
        let settled = ink.settled(on: content.layers)
        if settled != ink { restore(settled, on: page, in: &content) }
        let ink = settled
        // A report of the ink already held is no edit: the page stays clean
        // and its ink file is not rewritten. An eraser pass over empty
        // paper reports the ink it started with.
        if ink == content.ink {
            states[page] = .ready(content)
            return
        }
        let captured = content.revision
        let gesture = gesture(on: page, in: ink, after: captured, gestures: gestures)
        if let gesture {
            // The same shape undo pushes: the edited drawing rides
            // `.inkRestored`.
            restore(gesture, on: page, in: &content)
        }
        content.setInk(gesture ?? ink)
        recordEdit(on: page, from: captured, to: content.revision)
        states[page] = .ready(content)
        bumpContentVersion(of: page)
        markDirty()
    }

    /// The drawing a scribble leaves behind, if the stroke that landed was
    /// a scribble over ink. Nil when nothing applies, which is the common
    /// case and the cheap one.
    ///
    /// "Exactly one stroke more than the captured revision" is the whole
    /// test for "a pen stroke landed". The eraser and the lasso add nothing,
    /// and the precision eraser masks rather than splits, so it adds nothing
    /// either. The reading lives in `StrokeGestures.swift`; what is here is
    /// the page, the log, and the edit. Circle to select is the canvas's,
    /// at the hold, and never reaches here as ink.
    private func gesture(on page: PageID, in ink: Ink, after captured: PageRevision, gestures: PenGestures) -> Ink? {
        guard gestures.erasesByScribble else { return nil }
        let strokes = ink.strokes
        guard strokes.count == captured.ink.strokes.count + 1 else { return nil }
        let added = strokes.count - 1
        // A fill lands where it lies in the order, and is no gesture.
        guard !strokes[added].isFill, strokes[added].id != captured.ink.strokes.last?.id else { return nil }
        let reading = ScribbleReading.measure(
            stroke: added, in: strokes, under: shown(captured.layers, on: page).covers(under: shown(captured.beside, on: page)), takingShapesAndHighlights: gestures.scribbleTakesShapesAndHighlights
        )
        // The thresholds are tuned from this line, which only a Debug build
        // needs.
        #if DEBUG
        TNLog.event(.gesture, "page=\(page) scribble.turns=\(reading.turns) "
            + "scribble.folding=\(String(format: "%.2f", reading.folding)) "
            + "scribble.reversals=\(reading.reversals) "
            + "scribble.shape=\(reading.shape?.rawValue ?? "-") "
            + "scribble.hits=\(reading.hits.map { String($0.count) } ?? "-")")
        #endif
        guard var removing = reading.subject else { return nil }
        removing.insert(added)
        var kept = strokes
        // Descending, so an earlier removal cannot move a later index. The
        // strokes kept are the same objects, so the entry shares them.
        for index in removing.reversed() { kept.remove(at: index) }
        return Ink(strokes: kept)
    }

    /// Ink the notebook chose, pushed to the canvas under one sequence. Undo,
    /// a gesture and a paste are the edits that take this path. `isCrossing`
    /// when it is the ink of another ply than was written on, or some of it
    /// went to or came from one, and `content` has it already.
    func restore(_ ink: Ink, on page: PageID, in content: inout PageContent, isCrossing: Bool = false) {
        let seq = InkSeq(nextInkSeq); nextInkSeq += 1
        let crossing = isCrossing ? PlyCrossing(to: content.revision, over: content.pictured).showing { shown($0, on: page) } : nil
        changes.append(.inkRestored(page, ink, seq: seq, crossing: crossing))
    }

    // MARK: Content versions

    /// The version a thumbnail of `page` is keyed by. 0 for a page never
    /// changed in this session.
    package func contentVersion(of page: PageID) -> UInt64 { contentVersions[page] ?? 0 }

    func bumpContentVersion(of page: PageID) {
        contentVersions[page, default: 0] += 1
    }

    #if DEBUG
    /// The estimated bytes the undo stack holds, which is what its byte
    /// bound is measured against. The tests read it; nothing else does, so
    /// it does not exist in Release.
    package var historyByteEstimateForTesting: Int { history.byteEstimate }
    #endif

    package var canUndo: Bool { history.canUndo }
    /// What an undo would take back now, or nil when there is nothing.
    package var nextUndo: UndoneEdit? { history.next.map(UndoneEdit.init) }
    package var canRedo: Bool { history.canRedo }


    /// Whether any page has a text session open. The binding routes undo by
    /// it, whichever page the session is on.
    package var hasTextSession: Bool {
        states.values.contains { $0.content?.textEditing != nil }
    }

    /// Every edit records through here, and only when the revision moved:
    /// an entry that restores nothing would still clear redo on the way in.
    func recordEdit(on page: PageID, from captured: PageRevision, to revision: PageRevision) {
        guard revision != captured else { return }
        history.record(HistoryEntry(page: page, before: captured, after: revision))
    }

    /// One notebook-wide stack: an undo restores the page
    /// it happened on, whichever page is current, and the binding scrolls
    /// there. Returns that page, or nil when there is nothing to undo.
    @discardableResult
    package func undo() -> PageID? {
        requireWriting("an undo")
        guard let entry = history.undo() else { return nil }
        guard let step = entry.step else {
            apply(entry.before, to: entry.page)
            return entry.page
        }
        switch step {
        case .rotated(let turn, let paper, let from):
            rotateBack(entry.page, by: turn.inverse, to: entry.before, paper: paper, from: from.map { $0.then(turn) } ?? turn)
        case .trashed:
            return comeBack(entry.page)
        case .restored:
            return goToTrash(entry.page)
        case .trashedTogether(let pages):
            for page in pages.reversed() { _ = comeBack(page) }
        case .moved(let pages, let from, _):
            putBack(pages, as: from)
        case .aside(let from, _):
            applyAside(from, beside: entry.page)
        case .putIn(let pages):
            history.restateUndone(HistoryEntry(page: entry.page, step: .putIn(takeOut(pages))))
            return pages.place.page.flatMap { index.record(of: $0)?.id } ?? currentPageID
        case .takenOut(let pages):
            putBack(pages)
        }
        return entry.page
    }

    @discardableResult
    package func redo() -> PageID? {
        requireWriting("a redo")
        guard let entry = history.redo() else { return nil }
        guard let step = entry.step else {
            apply(entry.after, to: entry.page)
            return entry.page
        }
        switch step {
        case .rotated(let turn, let paper, let from):
            rotateBack(entry.page, by: turn, to: entry.after, paper: paper, from: from)
        case .trashed:
            return goToTrash(entry.page)
        case .restored:
            return comeBack(entry.page)
        case .trashedTogether(let pages):
            for page in pages { _ = goToTrash(page) }
            return currentPageID
        case .moved(let pages, _, let to):
            putBack(pages, as: to)
        case .aside(_, let to):
            applyAside(to, beside: entry.page)
        case .putIn(let pages):
            putBack(pages)
        case .takenOut(let pages):
            _ = takeOut(pages)
            return currentPageID
        }
        return entry.page
    }

    /// An undo or a redo that puts a page in the trash, and the page to show
    /// after it, which is never the one that went. Adding and removing pages
    /// can pass the stack by, as an import that takes a blank page's place
    /// does, so a page that is the only one left stays, softly.
    private func goToTrash(_ page: PageID) -> PageID {
        if index.pages.count > 1, index.record(of: page) != nil {
            trashPage(page)
        } else {
            TNLog.event(.notebook, "page \(page) stays: it is the only one, or not in the list")
        }
        return currentPageID
    }

    private func comeBack(_ page: PageID) -> PageID {
        guard index.trash.contains(where: { $0.id == page }) else {
            TNLog.event(.notebook, "page \(page) is not in the trash to come back from")
            return currentPageID
        }
        untrashPage(page)
        return page
    }

    /// Moves a page to a revision, touching only what differs. Paper is not
    /// in a revision, so the index is never touched and no structure change
    /// is emitted.
    func apply(_ revision: PageRevision, to page: PageID) {
        switch states[page] {
        case .ready(var content):
            // A restore rewrites the layer list and can remove the layer a
            // session is open on, after which `endTextEditing` traps on a
            // layer the page no longer holds.
            TNPrecondition.require(content.textEditing == nil, "a restore on page \(page) under an open text session on layer \(String(describing: content.textEditing?.layer))")
            noteChangedPlace(on: page, from: content.ink, to: revision.ink)
            let was = content.revision, delta = content.adopt(revision)
            guard delta.ink || delta.layers || was.plies != revision.plies else { return }
            if delta.ink { restore(revision.ink, on: page, in: &content, isCrossing: content.crosses(from: was)) }
            remember(content, of: page)
            states[page] = .ready(content)
            bumpContentVersion(of: page)
            markDirty()
            if delta.layers { rerenderComposite(of: page) }
        case .unloaded, .loading:
            // The page left the window; bring it back and apply on arrival.
            // The stash is a promise that the page will differ when it loads,
            // so it bumps the version now: a thumbnail taken of the unloaded
            // page reads the stash and is keyed by the revision it will have.
            pendingRestores[page] = revision
            wanted.insert(page)
            bumpContentVersion(of: page)
            if case .unloaded = states[page] { startLoad(page) }
        case .unreadable:
            // A page can become unreadable at a load the entry predates. The
            // refusal forgot what was on the stacks; the entry in hand goes
            // the same way, softly, because this is timing and not a broken
            // invariant.
            TNLog.event(.notebook, "a restore reached page \(page), which is unreadable; its history is dropped")
            history.forget(page)
        case nil:
            // `deletePage` forgets the page's entries, and nothing else
            // removes a page from `states`.
            TNPrecondition.fail("a restore reached page \(page), which the notebook does not hold")
        }
    }

    /// The runtime's final report for a retired canvas. `finalInk` nil means
    /// the canvas was a placeholder and held nothing.
    package func retired(_ page: PageID, finalInk: Ink?) {
        switch states[page] {
        case nil:
            return  // a deleted page: its ink went with it (deletePage)
        case .ready(let content):
            if let finalInk, content.ink != finalInk {
                if index.record(of: page) == nil {
                    // In the trash, where the stroke that landed as the page
                    // went is kept. It is no entry: an undo of it would be
                    // an edit to a page nobody sees.
                    withContent(page) { $0.setInk(finalInk) }
                    bumpContentVersion(of: page)
                    markDirty()
                } else {
                    inkChanged(on: page, finalInk)
                }
            }
            // No canvas shows the page now, so nothing is shown sharper.
            withContent(page) {
                $0.retired = true
                $0.view = nil
                $0.detailGeneration += 1
            }
        case .unloaded, .loading, .unreadable:
            TNPrecondition.require(finalInk == nil, "page \(page) retired with ink the notebook does not hold: \(String(describing: states[page]))")
        }
    }

    /// Drops content for pages the runtime has retired, that are outside the
    /// window, and that are clean, but for the ones last in the window that
    /// fit in `budget` bytes, and tells the runtime, which forgets its
    /// snapshot of each page dropped. With no budget, every such page goes.
    /// History does not go with them: the stack is notebook-wide, and an
    /// undo into a pruned page loads it back and restores on arrival.
    package func prune(keeping budget: Int = 0) {
        var droppable: [(page: PageID, cost: Int, last: UInt64)] = []
        for (page, state) in states {
            guard case .ready(let content) = state, content.retired, !wanted.contains(page), !content.isDirty else { continue }
            droppable.append((page, Self.cachedCost(of: content), lastWanted[page] ?? 0))
        }
        droppable.sort { $0.last > $1.last }
        var kept = 0
        var full = false
        for candidate in droppable {
            if !full, kept + candidate.cost <= budget {
                kept += candidate.cost
                continue
            }
            // The rest were in the window longer ago than one that did not
            // fit, so they go too: the cache keeps a run of the newest.
            full = true
            states[candidate.page] = .unloaded
            changes.append(.unloaded(candidate.page))
        }
    }

    /// What a page held ready costs: its composite's pixels, and its
    /// strokes, each its samples three times over for the samples and the
    /// shape the engine drew from them, which a page held after a canvas
    /// keeps.
    package static func cachedCost(of content: PageContent) -> Int {
        let picture = content.composite.map { composite in
            ([composite.image, composite.over].compactMap(\.self) + composite.raised.map(\.image)).reduce(0) { $0 + $1.bytesPerRow * $1.height }
        } ?? 0
        let samples = content.revision.everyContent.reduce(0) { $1.ink.strokes.reduce($0) { $0 + $1.samples.count } }
        return HistoryEntry.entryBytes + picture + 3 * MemoryLayout<StrokeSample>.stride * samples
    }

    /// What the cache holds now, in bytes. Readable for the test that
    /// holds it to its bound.
    package var cachedBytes: Int {
        states.reduce(0) { sum, entry in
            guard case .ready(let content) = entry.value, content.retired, !wanted.contains(entry.key), !content.isDirty else { return sum }
            return sum + Self.cachedCost(of: content)
        }
    }

    // MARK: Thumbnails

    /// A page rendered small, keyed by its content version. A ready page
    /// renders from custody. An unloaded or loading page renders from its
    /// files, decoded in the caller's task and installed nowhere: the state
    /// does not move and nothing is marked dirty. A loading page has no edits
    /// yet, so its files are what its version names; answering nil instead
    /// would leave a library cover blank, because the library asks again only
    /// when the notebook's modification date moves. A pending restore is
    /// preferred over the ink on disk, because it is the ink the page will
    /// have. An unreadable page is nil.
    package func thumbnail(of page: PageID) async -> CGImage? {
        guard let record = index.heldRecord(of: page) else { return nil }
        if let ground = record.boardGround {
            let camera = camera(of: page)
            let key = ThumbnailKey(page: page, version: Renderer.boardVersion(drawnVersion(of: page), camera), appearance: drawnAppearance)
            if let cached = await renderer.cachedThumbnail(key) { return cached }
            guard let revision = await revision(of: page) else { return nil }
            return await renderer.boardThumbnail(key, at: camera, ground: ground, layers: revision.layers, ink: revision.ink)
        }
        let key = ThumbnailKey(page: page, version: drawnVersion(of: page), appearance: drawnAppearance)
        if let cached = await renderer.cachedThumbnail(key) { return cached }
        guard let revision = await revision(of: page) else { return nil }
        return await renderer.thumbnail(
            key, geometry: record.geometry, paper: record.paper, layers: revision.layers, ink: revision.ink, beside: revision.beside
        )
    }

    /// What a page holds right now, whether or not it is loaded, for a render
    /// that must not disturb it. A ready page answers from custody, unsaved
    /// ink included. An unloaded or loading page is read from its files and
    /// decoded in the caller's task, so a cancelled render stops mid-decode;
    /// nothing is installed, nothing is marked dirty, and the state does not
    /// move. A pending restore is preferred over the ink on disk, because it
    /// is the ink the page will have. A page in the trash answers like any
    /// other. A page with no record, one the notebook
    /// refused, or one whose files do not decode, is nil: a page refused for
    /// its paper asset has page files that decode, and drawn from them it
    /// would be ink on blank paper.
    ///
    /// A drawing decoded here and dropped when the render ends is not a
    /// second copy of the ink: nothing keeps it.
    package func revision(of page: PageID) async -> PageRevision? {
        guard index.heldRecord(of: page) != nil else { return nil }
        switch states[page] {
        case .ready(let content): return named(content.revision, on: page)
        case .unloaded, .loading: return await unloadedContent(of: page).map { named($0.revision, on: page) }
        case .unreadable, nil: return nil
        }
    }

    /// A page decoded from its own files and installed nowhere, with any
    /// pending restore adopted: the revision the page *will* have, which is
    /// what a picture of it and a copy of it both want. Nothing is installed
    /// and nothing is marked dirty, so the state stays what it was.
    func unloadedContent(of page: PageID) async -> PageContent? {
        if Task.isCancelled { return nil }
        guard let bytes = try? await store.loadPage(page) else { return nil }
        if Task.isCancelled { return nil }
        guard case .ready(var content) = await Self.decode(bytes) else { return nil }
        if let pending = pendingRestores[page] { _ = content.adopt(pending) }
        return content
    }

    // MARK: Composites

    /// The editor resolved how the pages are drawn. Every ready page's
    /// composite is rendered again in it, and every thumbnail after is
    /// keyed by it. Nothing is written and nothing is marked dirty: the
    /// notebook keeps the same colours, and only the picture changes.
    package func draw(in appearance: PageAppearance) {
        guard appearance != drawnAppearance else { return }
        drawnAppearance = appearance
        redraw()
    }

    /// The fonts on this iPad changed, and pages may have words in one that
    /// came or went: every ready page's composite is rendered again, and no
    /// picture kept from before is used after. Nothing is written and nothing
    /// is marked dirty, as when the appearance changes.
    package func drawAgain() async {
        drawings += 1
        await renderer.purge()
        guard !isClosed else { return }
        redraw()
    }

    /// What this iPad shows on the planner's pages: what is on one changes with
    /// the calendars and with the day, and nothing of it is the notebook's.
    package func show(_ marks: PlannerMarks) async {
        guard !isClosed, marks != wantedMarks else { return }
        // One asked for while another is on its way: a page may have been
        // drawn with either, so every one is drawn again.
        let isAlone = !isShowingMarks
        wantedMarks = marks
        markTurn += 1
        isShowingMarks = true
        let turn = markTurn
        await renderer.show(marks, turn: turn)
        guard !isClosed, turn == markTurn else { return }
        isShowingMarks = false
        let before = plannerMarks
        plannerMarks = marks
        // Nothing for a page not loaded: it is drawn with them as it comes.
        for record in index.pages {
            guard case .ready = states[record.id], let planner = record.paper.drawn?.planner, !isAlone || before.on(planner) != marks.on(planner) else { continue }
            rerenderComposite(of: record.id)
        }
    }

    /// What the picture of a page is of: its content, and how often every
    /// page has been drawn again. The count is in the high bits, which no
    /// page is edited often enough to reach.
    package func drawnVersion(of page: PageID) -> UInt64 { contentVersion(of: page) | drawings << 48 }

    private func redraw() {
        // A cached page's composite is the old picture, and so is the
        // runtime's snapshot of it: it is let go rather than drawn again,
        // and loads as it is now when the window reaches it.
        prune()
        for page in index.pageIDs {
            if case .ready = states[page] { rerenderComposite(of: page) }
        }
    }

    /// The pictures a drag of `selected` moves, or nil when the page
    /// changed while they were drawn.
    package func movingLayers(on page: PageID, _ selected: Set<LayerID>) async -> [MovingLayers]? {
        guard !isClosed, case .ready(let content) = states[page], content.textEditing == nil,
              let record = index.record(of: page)
        else { return nil }
        let unlocked = selected.subtracting(content.layers.filter(\.locked).map(\.id))
        // The canvas draws these itself, at every step of a drag.
        let following = content.layers.arrowsFollowing(unlocked)
        let appearance = drawnAppearance
        let notes = noteOpacity, layers = shown(content.layers, on: page), beside = shown(content.revision.beside, on: page)
        let moving = record.geometry.isBoard
            ? await renderer.movingOnBoard(unlocked, without: following, layers: layers, appearance: appearance, notes: notes)
            : await renderer.movingLayers(
                unlocked, without: following, geometry: record.geometry, paper: record.paper, layers: layers, beside: beside,
                scale: Self.baseCompositeScale, appearance: appearance, notes: notes
            )
        guard !Task.isCancelled, !isClosed, states[page]?.content?.renderGeneration == content.renderGeneration,
              index.record(of: page) == record, drawnAppearance == appearance, noteOpacity == notes
        else { return nil }
        return moving
    }

    /// Re-renders a page's backdrop after its layers or paper changed. A
    /// layer being edited is left out. A result for a page no longer ready,
    /// or one a later render has superseded, is dropped; the current one
    /// installs the picture and then queues whatever `afterRender` holds,
    /// picture or not.
    ///
    /// One scale for the whole page, and, while a canvas shows part of it
    /// at more pixels than that (`viewSettled`), that part again at the
    /// screen's, drawn after the composite and sent with it, so a commit's
    /// picture never lands soft (*Rendering*).
    @discardableResult
    package func rerenderComposite(of page: PageID) -> Task<Void, Never>? {
        guard case .ready(var content) = states[page], let record = index.record(of: page) else { return nil }
        content.renderGeneration += 1
        content.compositeInFlight = true
        states[page] = .ready(content)
        let generation = content.renderGeneration
        let layers = shown(content.layersWithoutTyping, on: page), beside = shown(content.besidePictured(on: page), on: page)
        let renderer = self.renderer
        let appearance = drawnAppearance
        let notes = noteOpacity
        return Task { [weak self] in
            let composite = await renderer.screenPicture(
                of: record, layers: layers, beside: beside, scale: Notebook.baseCompositeScale, appearance: appearance, notes: notes
            )
            // The view as it stands once the composite is drawn, so a pan
            // that came to rest meanwhile is the one drawn.
            let view = self?.states[page]?.content?.view
            var detail: CompositeDetail?
            if composite != nil, let view {
                detail = await renderer.detail(
                    geometry: record.geometry, paper: record.paper, layers: layers, beside: beside,
                    view: view, appearance: appearance, notes: notes
                )
            }
            // The zoom window's part too, last: the page's own is larger.
            let near = self?.states[page]?.content?.closeUp
            var closeUp: CompositeDetail?
            if composite != nil, let near {
                closeUp = await renderer.detail(
                    geometry: record.geometry, paper: record.paper, layers: layers, beside: beside,
                    view: near, appearance: appearance, notes: notes
                )
            }
            guard let self, case .ready(var current) = self.states[page], current.renderGeneration == generation else { return }
            current.compositeInFlight = false
            if let composite {
                current.composite = composite
                current.pictured = beside
                // A view that moved on while the detail was drawn still
                // gets this one, which has the new layers, until its own
                // lands; a view given up gets none.
                let shown = current.view == nil ? nil : detail, enlarged = current.closeUp == nil ? nil : closeUp
                self.changes.append(.compositeUpdated(page, composite.with(detail: shown, closeUp: enlarged), layers: self.shown(current.layers, on: page), beside: beside))
            }
            self.changes.append(contentsOf: current.afterRender)
            current.afterRender.removeAll()
            self.states[page] = .ready(current)
            if current.thinning != content.thinning {
                self.rerenderComposite(of: page)
            } else {
                if current.view != view { self.renderDetail(of: page) }
                if current.closeUp != near { self.renderCloseUp(of: page) }
            }
            self.onAsyncChange?()
        }
    }

    /// A canvas's zoom or pan came to rest showing `view` of the page, at
    /// more pixels than its composite has, or, for nil, at no more. The
    /// view is kept until the next report, and each composite is sent with
    /// a detail of it; a view given up drops the detail being drawn.
    package func viewSettled(on page: PageID, _ view: PageView?) {
        guard case .ready(var content) = states[page], content.view != view else { return }
        content.view = view
        content.detailGeneration += 1
        states[page] = .ready(content)
        renderDetail(of: page)
    }

    /// The page's detail alone, over its kept composite. A composite render
    /// that is out draws it instead, after its composite.
    private func renderDetail(of page: PageID) {
        guard case .ready(var content) = states[page], let view = content.view, content.composite != nil,
              !content.compositeInFlight, let record = index.record(of: page) else { return }
        content.detailGeneration += 1
        states[page] = .ready(content)
        let generation = content.renderGeneration, detailGeneration = content.detailGeneration
        let layers = shown(content.layersWithoutTyping, on: page), beside = shown(content.besidePictured(on: page), on: page)
        let renderer = self.renderer
        let appearance = drawnAppearance
        let notes = noteOpacity
        Task { [weak self] in
            let detail = await renderer.detail(
                geometry: record.geometry, paper: record.paper, layers: layers, beside: beside,
                view: view, appearance: appearance, notes: notes
            )
            guard let detail, let self, case .ready(let current) = self.states[page],
                  current.renderGeneration == generation, current.detailGeneration == detailGeneration,
                  let base = current.composite else { return }
            self.changes.append(.compositeUpdated(page, base.with(detail: detail), layers: self.shown(current.layers, on: page), beside: beside))
            self.onAsyncChange?()
        }
    }

    /// The zoom window came to rest on `view` of the page, or left it.
    package func closeUpSettled(on page: PageID, _ view: PageView?) {
        guard case .ready(var content) = states[page], content.closeUp != view else { return }
        content.closeUp = view
        content.closeUpGeneration += 1
        states[page] = .ready(content)
        renderCloseUp(of: page)
    }

    /// `renderDetail`, for the zoom window: neither waits for the other.
    private func renderCloseUp(of page: PageID) {
        guard case .ready(var content) = states[page], let view = content.closeUp, content.composite != nil,
              !content.compositeInFlight, let record = index.record(of: page) else { return }
        content.closeUpGeneration += 1
        states[page] = .ready(content)
        let generation = content.renderGeneration, closeUpGeneration = content.closeUpGeneration
        let layers = shown(content.layersWithoutTyping, on: page), beside = shown(content.besidePictured(on: page), on: page)
        let renderer = self.renderer
        let appearance = drawnAppearance
        let notes = noteOpacity
        Task { [weak self] in
            let closeUp = await renderer.detail(
                geometry: record.geometry, paper: record.paper, layers: layers, beside: beside,
                view: view, appearance: appearance, notes: notes
            )
            guard let closeUp, let self, case .ready(let current) = self.states[page],
                  current.renderGeneration == generation, current.closeUpGeneration == closeUpGeneration,
                  let base = current.composite else { return }
            self.changes.append(.compositeUpdated(page, base.with(detail: nil, closeUp: closeUp), layers: self.shown(current.layers, on: page), beside: beside))
            self.onAsyncChange?()
        }
    }

    /// Called when a change lands outside an intention (a composite arrived,
    /// a load installed). The binding drains on it.
    @ObservationIgnored package var onAsyncChange: (@MainActor () -> Void)?
}
