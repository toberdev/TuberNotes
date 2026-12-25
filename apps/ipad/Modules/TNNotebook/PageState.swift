import Foundation
import TNModel

/// Every page has one of these. The notebook holds custody of the newest
/// ink for every page in `ready`; a page in any other state has no ink in
/// memory and cannot be drawn on.
package enum PageState: Sendable {
    case unloaded
    case loading(generation: UInt64)
    case ready(PageContent)
    case unreadable([PageFault])

    package var content: PageContent? {
        if case .ready(let content) = self { return content }
        return nil
    }

    package var isDirty: Bool { content?.isDirty ?? false }
}

/// A page's content in custody, and the bookkeeping that makes dirty a
/// derived fact. Two sequence pairs, because two halves: `editSeq` says the
/// page's layers need saving, `inkSeq` says its ink does.
package struct PageContent: Sendable {
    /// Once a page is ready its ink is a value; empty means no strokes. On a
    /// page in plies, that of the one written on, as `layers` are.
    package var ink: Ink
    /// In the order they are drawn in (`PageStack`).
    package var layers: [Layer] {
        didSet {
            // What is folded up in a note is ink, and is saved as the rest is.
            guard layers.tucked != oldValue.tucked else { return }
            hasInk = true
            editSeq += 1
            inkSeq += 1
        }
    }
    /// The page's plies and what is on the rest of them; nil for a page nobody
    /// gave any.
    package private(set) var plies: PlyStack?
    /// The durable flag: once true, every save writes the container.
    package var hasInk: Bool
    /// The rendered backdrop, a value the renderer produced.
    package var composite: Composite?
    /// How far a ply is seen through while a hand is still on its slider:
    /// pictures have it so, and nothing else does.
    package var thinning: PlyThinning?
    /// The plies `composite` has in it.
    package var pictured = Beside.none
    package var editSeq: UInt64
    package var savedSeq: UInt64
    package var inkSeq: UInt64
    package var savedInkSeq: UInt64
    /// Layers whose files must be written by the next save.
    package var pendingLayerFiles: Set<LayerID>
    /// The runtime has reported this page's final ink, or was never given
    /// the page; it may be pruned.
    package var retired: Bool
    /// The live text session, if one is open. Never saved; it is what
    /// `rerenderComposite` reads to leave that layer out of the picture.
    package var textEditing: TextSession?
    /// Taken by every render; a result whose generation is no longer current
    /// is dropped at install. Comparison is the whole answer here: the
    /// renderer owns no droppable work of ours to cancel, and a stale
    /// composite costs nothing but the bytes it already spent.
    package var renderGeneration: UInt64
    /// Changes that ride behind the next composite that lands current:
    /// `.textEditingBegan` and `.textEditingEnded`. A superseded render
    /// leaves them for the current one, so a begin and an end milliseconds
    /// apart both arrive, in order, after the picture that reflects both.
    package var afterRender: [NotebookChange]
    /// The part of the page a canvas shows at more pixels than the
    /// composite has, as it last reported (`viewSettled`): every composite
    /// of the page is sent with a detail of it, until a report of nil.
    package var view: PageView?
    /// The part of the page the zoom window shows, or is about to, kept and
    /// drawn as `view` is (`closeUpSettled`).
    package var closeUp: PageView?
    /// Taken by every render of a detail alone, as `renderGeneration` is by
    /// a composite's: a detail whose generation is no longer current, or
    /// whose composite is not, is dropped.
    package var detailGeneration: UInt64
    /// The same for `closeUp`, whose renders cross no detail's.
    package var closeUpGeneration: UInt64
    /// A composite render is out. A detail asked for meanwhile is drawn by
    /// it, after its composite, rather than beside it on the old layers.
    package var compositeInFlight: Bool

    package var isDirty: Bool { editSeq > savedSeq }
    package var inkIsDirty: Bool { inkSeq > savedInkSeq }

    package init(_ revision: PageRevision, hasInk: Bool) {
        self.init(ink: revision.ink, layers: revision.layers, hasInk: hasInk)
        plies = revision.plies
    }

    /// A page that was never saved, all of it owed.
    init(new revision: PageRevision) {
        self.init(revision, hasInk: false)
        pendingLayerFiles = Set(everyLayer.map(\.id))
        // `setInk` rather than the initializer's flag, so the durable flag and
        // the ink sequence agree and the first save writes the container.
        if revision.hasAnyInk { setInk(ink) }
    }

    package init(ink: Ink, layers: [Layer], hasInk: Bool) {
        self.ink = ink
        self.layers = layers.stacked
        self.hasInk = hasInk
        self.composite = nil
        self.editSeq = 0
        self.savedSeq = 0
        self.inkSeq = 0
        self.savedInkSeq = 0
        self.pendingLayerFiles = []
        self.retired = false
        self.textEditing = nil
        self.renderGeneration = 0
        self.afterRender = []
        self.view = nil
        self.closeUp = nil
        self.detailGeneration = 0
        self.closeUpGeneration = 0
        self.compositeInFlight = false
    }

    /// An ink change: both sequences and the durable flag. History is the
    /// notebook's.
    package mutating func setInk(_ newInk: Ink) {
        ink = newInk
        hasInk = true
        editSeq += 1
        inkSeq += 1
    }

    /// A non-ink change: the layers. The page file is due, the ink is not.
    package mutating func edited() {
        editSeq += 1
    }

    /// A page with nothing on it. The state every new page but a duplicate
    /// starts in.
    package static var empty: PageContent {
        PageContent(ink: Ink(), layers: [], hasInk: false)
    }

    /// The layers as a picture of the page has them while text is being
    /// typed: without what is typed in, which the text view shows.
    var layersWithoutTyping: [Layer] {
        guard let open = textEditing?.layer else { return layers }
        return layers.compactMap { layer in
            guard layer.id == open else { return layer }
            if let shape = layer.shape { return layer.with(shape.with(text: .some(nil))) }
            if let table = layer.table, let cell = textEditing?.cell { return layer.with(table.without(cell)) }
            // The line stays broken for the words over it.
            if let arrow = layer.arrow {
                return layer.with(arrow.with(text: .some(arrow.typing().with(rect: arrow.text?.rect ?? ArrowLayer.gapForWords, runs: []))))
            }
            return layer.sticky.map { layer.with($0.with(text: .some(nil))) }
        }
    }

    package var revision: PageRevision {
        PageRevision(ink: ink, layers: layers, plies: plies)
    }

    /// What a picture of the page has beside the ply written on.
    func besidePictured(on page: PageID) -> Beside {
        (thinning.flatMap { revision.editing(.seeThrough($0.ply, $0.part), on: page) } ?? revision).beside
    }

    /// Whether the canvas has another ply's ink than it had at `was`, or some
    /// of it went from one to another.
    func crosses(from was: PageRevision) -> Bool {
        guard plies != nil || was.plies != nil else { return false }
        return plies?.active != was.plies?.active || revision.beside != was.beside
    }

    /// Every layer on the page, whichever ply it is on.
    package var everyLayer: [Layer] { plies == nil ? layers : revision.everyContent.flatMap(\.layers) }

    /// Puts `layer` in place of the one at `position`. The value the page
    /// already holds is no edit: nothing is owed and the sequence stays, so
    /// the page stays clean.
    package mutating func replaceLayer(at position: Int, with layer: Layer) {
        guard layers[position] != layer else { return }
        layers[position] = layer
        pendingLayerFiles.insert(layer.id)
        edited()
    }

    /// Puts every arrow's ends where the shapes they are on are, a locked
    /// arrow's too.
    package mutating func join() {
        for (index, layer) in layers.joined.enumerated() where layer != layers[index] { replaceLayer(at: index, with: layer) }
    }

    /// Puts a new layer on top of its kind: beneath the ink, over every
    /// layer there, or, raised, over every layer.
    package mutating func addLayer(_ layer: Layer) {
        layers = (layers + [layer]).stacked
        pendingLayerFiles.insert(layer.id)
        edited()
    }

    /// The layers in another order, or raised to another place in the ink. A
    /// layer whose own value changed is owed.
    package mutating func restack(_ next: [Layer]) {
        guard next != layers else { return }
        for layer in next where !layers.contains(layer) { pendingLayerFiles.insert(layer.id) }
        layers = next
        edited()
    }

    /// Takes out the layer at `position`, and what is written on it if it is
    /// a note or a table. Its record is no longer owed: the next save marks it dead, and
    /// an undo brings it back.
    package mutating func removeLayer(at position: Int) {
        let removed = layers.remove(at: position)
        pendingLayerFiles.remove(removed.id)
        edited()
        if removed.holdsInk, ink.strokes.contains(where: { $0.hold?.layer == removed.id }) {
            setInk(Ink(strokes: ink.strokes.filter { $0.hold?.layer != removed.id }))
        }
    }

    /// Moves the page to `revision`, touching only the half that differs,
    /// and says which. A restore on a ready page and one folded into a load
    /// both come here, so their pending-layer arithmetic cannot drift.
    ///
    /// On a page in plies the halves are what the canvas is to be told: the ink
    /// written on, and all else that shows. Another ply written on is no edit,
    /// so what has to be saved is told by what is on each.
    package mutating func adopt(_ revision: PageRevision) -> (ink: Bool, layers: Bool) {
        guard plies == nil, revision.plies == nil else { return adoptPlies(revision) }
        let inkDiffers = ink != revision.ink
        let layersDiffer = layers != revision.layers
        if inkDiffers { setInk(revision.ink) }
        if layersDiffer {
            // A layer the revision removes is not pending: the next save
            // marks it dead.
            for layer in revision.layers where !layers.contains(layer) {
                pendingLayerFiles.insert(layer.id)
            }
            layers = revision.layers
            edited()
        }
        return (inkDiffers, layersDiffer)
    }

    private mutating func adoptPlies(_ revision: PageRevision) -> (ink: Bool, layers: Bool) {
        let was = self.revision
        let shows = (ink: ink != revision.ink || plies?.active != revision.plies?.active, layers: layers != revision.layers || was.beside != revision.beside)
        let (before, now) = (was.filing, revision.filing)
        if before.ink != now.ink {
            hasInk = hasInk || revision.hasAnyInk
            editSeq += 1
            inkSeq += 1
        }
        if before.plies != now.plies || before.layers != now.layers {
            let held = Dictionary(uniqueKeysWithValues: was.everyContent.flatMap(\.layers).map { ($0.id, $0) })
            for layer in revision.everyContent.flatMap(\.layers) where held[layer.id] != layer { pendingLayerFiles.insert(layer.id) }
            edited()
        }
        ink = revision.ink
        layers = revision.layers
        plies = revision.plies
        return shows
    }
}

private extension PageRevision {
    /// What of it is kept, a ply at a time: which of them is written on is not.
    var filing: (plies: [Ply], ink: [Ink], layers: [[Layer]]) {
        guard plies != nil else { return ([], [ink], [layers]) }
        let every = everyPly
        return (every.map(\.ply), every.flatMap { [$0.content.ink] + $0.content.layers.compactMap { $0.sticky?.tucked } }, every.map(\.content.layers))
    }
}

package struct PlyThinning: Sendable, Equatable {
    package let ply: PlyID
    package let part: Int
}

/// A text box being edited, and the revision the page had when the
/// session opened. One value, so the open layer and the revision the
/// commit records against cannot drift apart. For a box the session
/// created, `before` predates the box: the creation and the typing undo
/// as one step.
package struct TextSession: Sendable, Equatable {
    package let layer: LayerID
    /// The cell being typed in, on a table.
    package let cell: TableCell?
    package let before: PageRevision
}

/// What an entry did to the page itself, beside or instead of what is on it
/// (`Notebook+PageActions.swift`).
package enum PageStep: Sendable, Equatable {
    /// Rotated, with the paper it had and the rotation it had before.
    case rotated(PageRotation, paper: Paper, from: PageRotation?)
    case trashed
    case restored
    /// Several at once, in the order they went.
    case trashedTogether([PageID])
    /// Carried to another place in the list, one or several: the order the
    /// pages were in, and the one it left them in.
    case moved([PageID], from: [PageID], to: [PageID])
    /// Put in the notebook.
    case putIn(PagesPutIn)
    /// A board taken out, which has no trash to go to.
    case takenOut(PagesPutIn)
    /// Written on, or rubbed out, beside the page and not on it: all of it
    /// before, and after.
    case aside(from: Ink, to: Ink)
}

/// A page as it goes in: what it was made with is all there is of it once it is
/// taken out again.
package struct NewPage: Sendable, Equatable {
    package let record: PageRecord
    package let revision: PageRevision
    package var id: PageID { record.id }

    package init(_ record: PageRecord, holding revision: PageRevision = PageRevision(ink: Ink(), layers: [])) {
        self.record = record
        self.revision = revision
    }
}

/// Pages one step put in, in their order, and where.
package struct PagesPutIn: Sendable, Equatable {
    package enum How: Sendable, Equatable { case added, duplicated, pasted }

    package let how: How
    package let pages: [NewPage]
    package let place: PagePlace
    /// The marks, the side tabs and the tags they had when they were taken out.
    package var bookmarks: [PageBookmark] = []
    package var tabs: [SideTab] = []
    package var tags = PageTags()

    fileprivate func bytes(perStroke: Int) -> Int {
        pages.reduce(0) { $0 + HistoryEntry.entryBytes + perStroke * ($1.revision.ink.strokes.count + $1.revision.beside.strokes.count) }
    }
}

/// One undo step: the page, the revision it had before the edit and the
/// revision the edit produced. Both sides, so undo pushes a complete redo
/// entry whether or not the page is loaded. Entries are values, so the
/// stack survives a page leaving the window; it lives as long as the
/// notebook is open.
package struct HistoryEntry: Sendable {
    package let page: PageID
    package let before: PageRevision
    package let after: PageRevision
    /// What was done to the page itself; `nil` for an edit of what is on it.
    package let step: PageStep?

    /// What this entry costs, in bytes, estimated when it is recorded and
    /// never again: the byte bound below sums it on every record, so the
    /// estimate has to be a number already in hand.
    package let byteEstimate: Int

    /// Every edit, from the canvas or the notebook's own, makes a page's
    /// stroke list anew and shares every stroke it kept: a stroke is an
    /// immutable object, and an erase or a move makes a new one that
    /// shares the old one's samples. So an entry costs its own fixed
    /// overhead and a reference per stroke of the revision it produced; the
    /// stroke a pen added is the one stroke it pays for whole.
    package init(page: PageID, before: PageRevision, after: PageRevision, step: PageStep? = nil) {
        self.page = page
        self.before = before
        self.after = after
        self.step = step
        // Another ply's stroke list is the one the entry before it has, but in
        // a change of the plies themselves.
        let others = before.plies == after.plies ? 0 : after.beside.strokes.count
        let beside = if case .aside(_, let to) = step { to.strokes.count } else { 0 }
        let orders = if case .moved(_, let from, let to) = step { (from.count + to.count) * MemoryLayout<PageID>.size } else { 0 }
        let pages = switch step {
        case .putIn(let pages): pages.bytes(perStroke: Self.bytesPerStroke)
        // Nothing else has the strokes of a board that was taken out.
        case .takenOut(let pages): pages.bytes(perStroke: Self.entryBytes)
        default: 0
        }
        self.byteEstimate = Self.entryBytes + Self.bytesPerStroke * (after.ink.strokes.count + others + beside) + orders + pages
    }

    /// A step that leaves what is on the page alone, and so holds none of it.
    package init(page: PageID, step: PageStep) {
        let none = PageRevision(ink: Ink(), layers: [])
        self.init(page: page, before: none, after: none, step: step)
    }

    /// Whether `page` is one it did something to.
    fileprivate func names(_ page: PageID) -> Bool {
        switch step {
        case .putIn(let pages), .takenOut(let pages): pages.pages.contains { $0.id == page }
        default: self.page == page
        }
    }

    /// The revision's own overhead and a stroke's samples and drawn shape,
    /// about 3 KB for a word's stroke of 70 samples, rounded up.
    package static let entryBytes = 4 << 10

    /// What an entry pays per stroke of its `after` revision: a reference.
    package static let bytesPerStroke = MemoryLayout<InkStroke>.size
}

/// Undo and redo as one notebook-wide stack of entries, bounded by count
/// and by estimated bytes. An entry moves between the stacks whole;
/// nothing here reads a page.
///
/// The bound is a count and a byte estimate. A stroke is an immutable
/// object every revision shares, so an entry on a 20k-stroke page costs a
/// stroke list of 20k references, 160 KB, and a hundred of them 16 MB; the
/// byte bound is what keeps a stack of very large pages in check.
/// `TNTests/HistoryEntryCostTests` holds the estimate against what an entry
/// really costs; it runs only in the opt-in `TuberNotesBenchmarks` scheme,
/// so run it alone, on an idle machine, after any change to what an entry
/// holds. Equality is on stroke values, so two rebuilds of one stroke list
/// compare equal and a lasso that removed nothing records nothing.
package struct EditHistory: Sendable {
    package static let maximumEntries = 100

    /// The second limit: a hundred entries on very large pages, or a run of
    /// strokes each with thousands of samples, would be hundreds of
    /// megabytes, so the stack also holds at most 64 MB of estimates.
    package static let maximumBytes = 64 << 20

    private var undoStack: [HistoryEntry] = []
    private var redoStack: [HistoryEntry] = []

    package init() {}

    package var canUndo: Bool { !undoStack.isEmpty }
    /// The entry an undo would take.
    package var next: HistoryEntry? { undoStack.last }
    package var canRedo: Bool { !redoStack.isEmpty }

    /// The estimated bytes the undo stack holds. Redo is not summed,
    /// because a record clears it and nothing else grows it.
    package var byteEstimate: Int { undoStack.reduce(0) { $0 + $1.byteEstimate } }

    /// Every asset a layer names in either revision of an entry on either
    /// stack: what an undo or a redo can bring back.
    package var assets: Set<AssetRef> {
        Set((undoStack + redoStack).flatMap { ($0.before.everyContent + $0.after.everyContent).flatMap(\.layers) }.compactMap(\.payload.asset))
    }

    /// A new edit clears redo, and evicts the oldest entries past either
    /// bound. The entry just recorded is never the one evicted: an edit
    /// larger than the whole bound is still undoable once.
    package mutating func record(_ entry: HistoryEntry) {
        undoStack.append(entry)
        if undoStack.count > Self.maximumEntries { undoStack.removeFirst() }
        var bytes = byteEstimate
        while bytes > Self.maximumBytes, undoStack.count > 1 {
            bytes -= undoStack.removeFirst().byteEstimate
        }
        redoStack.removeAll()
    }

    /// Whether the newest entry left `page` as `was`, with nothing undone
    /// since, and leaves it as `revision` now: what came of an edit by itself
    /// is undone with it.
    package mutating func extend(_ page: PageID, from was: PageRevision, to revision: PageRevision) -> Bool {
        guard redoStack.isEmpty, let last = undoStack.last, last.page == page, last.step == nil, last.after == was else { return false }
        undoStack[undoStack.count - 1] = HistoryEntry(page: page, before: last.before, after: revision)
        return true
    }

    package mutating func undo() -> HistoryEntry? {
        guard let entry = undoStack.popLast() else { return nil }
        redoStack.append(entry)
        return entry
    }

    package mutating func redo() -> HistoryEntry? {
        guard let entry = redoStack.popLast() else { return nil }
        undoStack.append(entry)
        return entry
    }

    /// The entry just undone, restated: what a redo makes again is the page
    /// as the undo found it.
    package mutating func restateUndone(_ entry: HistoryEntry) {
        redoStack[redoStack.count - 1] = entry
    }

    /// Drops every entry naming `page` from both stacks: a page that is
    /// gone, or that cannot be read, cannot take a restore.
    package mutating func forget(_ page: PageID) {
        undoStack.removeAll { $0.names(page) }
        redoStack.removeAll { $0.names(page) }
    }

    /// `forget`, of a page that is in the list no more. The pages put in beside
    /// it stay too: they may be all there are now.
    package mutating func forgetDeleted(_ page: PageID) {
        forget(page)
        undoStack.removeAll { if case .putIn(let pages) = $0.step { pages.place.page == page } else { false } }
    }

    /// The pages something was written beside that no entry holds any more.
    package private(set) var forgottenAsides: Set<PageID> = []

    /// Drops every entry of what was written beside a page. None of the
    /// others is a step from or to one of them.
    package mutating func forgetAsides() {
        func isBeside(_ entry: HistoryEntry) -> Bool { if case .aside = entry.step { true } else { false } }
        forgottenAsides.formUnion((undoStack + redoStack).filter(isBeside).map(\.page))
        undoStack.removeAll(where: isBeside)
        redoStack.removeAll(where: isBeside)
    }
}

private extension [Layer] {
    /// The ink folded up in notes, by which it is in.
    var tucked: [LayerID: Ink] {
        reduce(into: [:]) { found, layer in
            if let ink = layer.sticky?.tucked, !ink.isEmpty { found[layer.id] = ink }
        }
    }
}

private extension PageRevision {
    /// Whether there is ink to be written for it. What is folded up in a note
    /// is some too, though none of it shows.
    var hasAnyInk: Bool {
        everyContent.contains { !$0.ink.isEmpty || !$0.layers.tucked.isEmpty }
    }
}
