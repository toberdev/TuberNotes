import Foundation
import TNCore
import TNModel
import TNNotebook
import TNRender
import UIKit

/// The runtime's own controls, which are not part of the value seam.
///
/// `CanvasSurface` in `TNModel` is the value channel: descriptors,
/// snapshots, composites. Retiring every live canvas at once, telling the
/// runtime whether undo is available, asking whether a stroke is in
/// flight, ending the tool uses nothing can touch, and committing every
/// open text box are about the runtime itself, so they live here rather
/// than widening the seam. The binding holds the runtime as one of these
/// and nothing narrower, so the close a test proves is the one production
/// runs. `TNCanvas` adopts this in `CanvasRuntime.swift`, the one file in
/// this target that names `TNCanvas`.
@MainActor package protocol CanvasRuntime: CanvasSurface {
    /// Tears the runtime down, which is terminal: it builds no canvas
    /// after this. Retires every live page and returns the pages whose
    /// retire was deferred by a stroke in flight; each of those reports
    /// later.
    func retireAll() -> [PageID]
    func setUndoAvailability(canUndo: Bool, canRedo: Bool)
    /// Whether any canvas, a departing one included, has a tool use open.
    /// Asked, never mirrored: the stroke is the canvas's until it lands.
    var isStrokeInFlight: Bool { get }
    /// Nothing can touch the canvases: a tool use UIKit did not end, ends.
    func endToolUses()
    /// Arms the next Pencil contact with another tool, or disarms and reports
    /// whether it used the override.
    func setTemporaryTool(_ tool: CanvasTool?) -> Bool
    /// The wheel, held by the squeeze or the tip that opened it until it lets
    /// go. Answered by `wheelMoved`, then `wheelPicked` or `wheelClosed`. One
    /// that stood goes, and that is not reported.
    func openWheel(_ ring: WheelRing)
    /// The squeeze that opened the wheel let go.
    func letGoOfWheel()
    /// Puts the wheel away. Nothing is reported.
    func closeWheel()
    /// Where the Pencil hovers, or last touched, on the canvas; nil before it
    /// has. Asked as a wheel opens with no place of its own.
    var lastTip: CGPoint? { get }
    /// When the Pencil was last on the canvas or over it, as `CACurrentMediaTime`
    /// tells it, and no end while it is over it. Asked as a Pencil is tapped or
    /// squeezed with two windows on the glass.
    var pencilWasHere: CFTimeInterval { get }
    /// Every open text box commits, as a tap away commits it, and reports
    /// `textEditingEnded` before this returns.
    func commitTextEditing()
    /// How far in from each edge the editor's chrome covers the canvas, and
    /// how much of that is the toolbar's. The page is placed inside them;
    /// they clip nothing.
    func setChromeInsets(_ insets: UIEdgeInsets, toolbar: UIEdgeInsets)
    /// Where the zoom window stands on the canvas while it is out, which the
    /// chrome makes room over; nil in a window with no room for it.
    func setZoomWindowPlace(_ place: CGRect?)
    /// What a shape's card covers of the canvas, from its top edge or from its
    /// foot; none while there is no card. The pages may be scrolled clear of
    /// it.
    func setCardCover(_ cover: UIEdgeInsets)
    /// The notebook's sections, for the side tabs beside its pages; none for
    /// a notebook without. The runtime's own order is the one they count in.
    func setSideTabs(_ sections: [NotebookSection])
    /// The tags on each page that has some, as the library calls them.
    func setPageTags(_ tags: [PageID: [NoteTag]])
    /// Where a board opens, told before the scroll that opens it.
    func setCamera(_ camera: BoardCamera, on board: PageID)
    /// Lets every page go while the notebook is on no screen, and takes up those
    /// it was at when it comes back.
    func setResting(_ isResting: Bool)
    /// A place on a board brought on the screen, if it is not there already.
    func reveal(_ rect: CGRect, on board: PageID)
    /// The pages as they are on the glass, for the eyedropper; nil while the
    /// Pencil is on one of them.
    func pictureShown() -> CanvasPicture?
    /// A view of the page for whoever it is presented to, drawn `frames`
    /// times a second at most and black while `CanvasEnvironment.audience`
    /// has nothing to show. It follows the canvas by itself.
    func audienceView(frames: Float) -> UIView
    /// Where My notes are written: one view, which `installAside` fills.
    func asideView() -> UIView
    /// What is written beside `page`, or nil while it is not known.
    func installAside(_ ink: Ink?, beside page: PageID)
    /// The part of `page` on the screen clear of the chrome, or nil when none
    /// of it is. Asked at the moment something is put there, never mirrored:
    /// where a page is looked at is the canvas's.
    func shownPart(of page: PageID) -> PageRect?
    /// What was just inserted, selected as soon as the composite that has it
    /// is here, unless the person has done something else by then.
    func selectInserted(_ selection: CanvasSelection, on page: PageID)
    /// *Save as element* for what is selected on `page`, as its menu asks it.
    func requestElement(on page: PageID)
    /// The same, to make a flashcard of it.
    func requestCard(on page: PageID)
    /// *Duplicate* for what is selected on `page`, as its toolbar has it.
    func requestDuplicate(on page: PageID)
    /// The page at a point of the runtime's view, and where on it that is.
    func place(at point: CGPoint) -> PageSpot?
    /// The whole page in view, or a board's ink.
    func zoomToFit()
    /// Whether a question about the page's lasso is being worked on, for the
    /// lasso to say so.
    func showAsking(_ isWorking: Bool, on page: PageID)
    /// Whether the card for the selection's writing is up, for the toolbar's
    /// button to say so.
    func showWriting(_ isUp: Bool, on page: PageID)
    /// The selection's writing drawn where `moves` have it, a move for each
    /// group of strokes: from its place on the page over `seconds`, or at
    /// once. The page keeps the ink it has; only the picture moves.
    func straighten(_ groups: [CarriedStrokes], over seconds: Double, on page: PageID)
    /// Where that writing is on the canvas, as it is drawn or on its way to,
    /// and the toolbar. Asked when the card may have to make way for it,
    /// never mirrored.
    func writingPlace(on page: PageID) -> (bar: CGRect, around: CGRect)?
    /// The end of that. With an edit, the selection takes it and what it made
    /// is selected; false when the page refused it. With none, the writing
    /// goes back over `seconds`.
    @discardableResult func finishWriting(_ edit: SelectionEdit?, over seconds: Double, on page: PageID) -> Bool
    /// `rects` of a page on the screen, the page turned to first, and marked
    /// for a moment: where a search opened. No part of the page, and the
    /// notebook is not told.
    func mark(_ rects: [CGRect], on page: PageID)
    #if DEBUG
    /// The view held `points` past the last page, as a pull would hold it,
    /// for a screenshot of the pull's indicator.
    func holdPull(_ points: CGFloat)
    /// The current page zoomed to `ratio` times its fit, capped at the
    /// deepest zoom, around its first text box, for a screenshot of typed
    /// text at a zoom.
    func zoomForScreenshot(_ ratio: Double)
    /// The wheel pointed into, as a hovering Pencil would.
    func leanForScreenshot(to point: CGPoint)
    /// The ruler turned, as its menu turns it.
    func turnRulerForScreenshot(to degrees: Int)
    /// A side tab held.
    func poseSideTab(_ tab: SideTabID)
    /// The first tag beside the page tapped.
    func poseTag()
    /// The first task on the page being read lassoed, and its calendar up.
    func poseTask(datesIt: Bool)
    #endif
}

extension CanvasRuntime {
    package func setTemporaryTool(_ tool: CanvasTool?) -> Bool { false }
    package func openWheel(_ ring: WheelRing) {}
    package func letGoOfWheel() {}
    package func closeWheel() {}
    package func pictureShown() -> CanvasPicture? { nil }
    package var lastTip: CGPoint? { nil }
    package var pencilWasHere: CFTimeInterval { -.infinity }
    package func setZoomWindowPlace(_ place: CGRect?) {}
    package func setCardCover(_ cover: UIEdgeInsets) {}
    package func setSideTabs(_ sections: [NotebookSection]) {}
    package func setPageTags(_ tags: [PageID: [NoteTag]]) {}
    /// A runtime of pages has no camera to move.
    package func setCamera(_ camera: BoardCamera, on board: PageID) {}
    package func setResting(_ isResting: Bool) {}
    package func reveal(_ rect: CGRect, on board: PageID) {}
    package func audienceView(frames: Float) -> UIView { UIView() }
    package func asideView() -> UIView { UIView() }
    package func installAside(_ ink: Ink?, beside page: PageID) {}
    package func shownPart(of page: PageID) -> PageRect? { nil }
    package func selectInserted(_ selection: CanvasSelection, on page: PageID) {}
    package func requestElement(on page: PageID) {}
    package func requestCard(on page: PageID) {}
    package func requestDuplicate(on page: PageID) {}
    package func place(at point: CGPoint) -> PageSpot? { nil }
    package func zoomToFit() {}
    package func showAsking(_ isWorking: Bool, on page: PageID) {}
    package func mark(_ rects: [CGRect], on page: PageID) { scroll(to: page) }
    package func showWriting(_ isUp: Bool, on page: PageID) {}
    package func straighten(_ groups: [CarriedStrokes], over seconds: Double, on page: PageID) {}
    package func writingPlace(on page: PageID) -> (bar: CGRect, around: CGRect)? { nil }
    package func finishWriting(_ edit: SelectionEdit?, over seconds: Double, on page: PageID) -> Bool { false }
}

/// Forwards the runtime's reports to the binding.
///
/// The runtime takes its reporter when it is built, and the production
/// binding builds its runtime inside its own initializer, before there is
/// a `self` to hand over. So the forwarder is made first, given to the
/// runtime, and pointed at the binding once the binding exists. It breaks
/// no cycle: the runtime and its undo manager hold the reporter unowned.
@MainActor package final class ReportForwarder: CanvasReporting {
    fileprivate weak var binding: EditorBinding?

    package init() {}

    /// The binding owns this forwarder, so a report that finds it gone
    /// came from a runtime that outlived its binding.
    private var target: EditorBinding {
        guard let binding else { TNPrecondition.fail("a report reached a forwarder whose binding is gone") }
        return binding
    }

    package func inkChanged(on page: PageID, _ ink: Ink, drawn: InkStroke?) {
        target.inkChanged(on: page, ink, drawn: drawn)
    }

    package func selectionEdited(on page: PageID, _ selection: CanvasSelection, edit: SelectionEdit) -> SelectionEditOutcome {
        target.selectionEdited(on: page, selection, edit: edit)
    }

    package func layerTransformed(on page: PageID, layer: LayerID, to transform: PageSpaceTransform) -> TransformOutcome {
        target.layerTransformed(on: page, layer: layer, to: transform)
    }

    package func layerMoved(on page: PageID, layer: LayerID, to origin: PagePoint) -> TransformOutcome {
        target.layerMoved(on: page, layer: layer, to: origin)
    }

    package func layerDeleteRequested(on page: PageID, layer: LayerID) {
        target.layerDeleteRequested(on: page, layer: layer)
    }

    package func layerLockRequested(on page: PageID, layer: LayerID, locked: Bool) {
        target.layerLockRequested(on: page, layer: layer, locked: locked)
    }

    package func noteKeepRequested(on page: PageID, layer: LayerID) {
        target.noteKeepRequested(on: page, layer: layer)
    }

    package func imageBackgroundRemovalRequested(on page: PageID, layer: LayerID, placement: CGAffineTransform) {
        target.imageBackgroundRemovalRequested(on: page, layer: layer, placement: placement)
    }

    package func imageCropRequested(on page: PageID, layer: LayerID, placement: CGAffineTransform) {
        target.imageCropRequested(on: page, layer: layer, placement: placement)
    }

    package func movingLayersRequested(on page: PageID, layers: [LayerID], request: UUID) {
        target.movingLayersRequested(on: page, layers: layers, request: request)
    }

    package func askRequested(on page: PageID, about region: PageRect, at frame: CGRect) {
        target.askRequested(on: page, about: region, at: frame)
    }

    package func selectionColorsRequested(on page: PageID, _ held: SelectionColors, at frame: CGRect, choose: @escaping @MainActor (SelectionColor) -> Void) {
        target.selectionColorsRequested(on: page, held, at: frame, choose: choose)
    }
    package func taskTickRequested(on page: PageID, task: TaskID) { target.taskTickRequested(on: page, task: task) }
    package func taskDayRequested(on page: PageID, _ held: TaskDay?, at frame: CGRect, choose: @escaping @MainActor (TaskDay?) -> Void) {
        target.taskDayRequested(on: page, held, at: frame, choose: choose)
    }

    package func writingRequested(on page: PageID, _ selection: CanvasSelection, bar: CGRect, around frame: CGRect) {
        target.writingRequested(on: page, selection, bar: bar, around: frame)
    }
    package func writingMoved(on page: PageID, bar: CGRect, around frame: CGRect) { target.writingMoved(on: page, bar: bar, around: frame) }
    package func writingPutAway(on page: PageID, keeping: Bool) { target.writingPutAway(on: page, keeping: keeping) }

    package func asideChanged(beside page: PageID, _ ink: Ink) { target.asideChanged(beside: page, ink) }
    package func viewSettled(on page: PageID, _ view: PageView?) { target.viewSettled(on: page, view) }
    package func closeUpSettled(on page: PageID, _ view: PageView?) { target.closeUpSettled(on: page, view) }
    package func cameraSettled(on page: PageID, _ camera: BoardCamera) { target.cameraSettled(on: page, camera) }
    package func pageBecameCurrent(_ page: PageID) { target.pageBecameCurrent(page) }
    package func sideTabTouched(_ tab: SideTabID, at frame: CGRect, isHeld: Bool) { target.sideTabTouched(tab, at: frame, isHeld: isHeld) }
    package func tagTouched(_ tag: TagID?, at frame: CGRect) { target.tagTouched(tag, at: frame) }
    package func pagesTurning(toward page: PageID?) { target.pagesTurning(toward: page) }
    package func windowChanged(to pages: [PageID]) { target.windowChanged(to: pages) }
    package func boundaryReached(_ end: NotebookEnd, seq: ReportSeq) { target.boundaryReached(end, seq: seq) }
    package func linkActivated(on page: PageID, layer: LayerID) { target.linkActivated(on: page, layer: layer) }
    package func linkTouched(on page: PageID, _ link: TouchedLink, _ touch: LinkTouch) { target.linkTouched(on: page, link, touch) }
    package func linkAddressRequested(
        on page: PageID, held: String?, at frame: CGRect, choose: @escaping @MainActor (String?) -> Void, end: @escaping @MainActor () -> Void
    ) {
        target.linkAddressRequested(on: page, held: held, at: frame, choose: choose, end: end)
    }
    package func fontsRequested(held: TextFont, choose: @escaping @MainActor (TextFont) -> Void, end: @escaping @MainActor () -> Void) {
        target.fontsRequested(held: held, choose: choose, end: end)
    }
    package func linkTargetRequested(on page: PageID, layer: LayerID) { target.linkTargetRequested(on: page, layer: layer) }
    package func retired(_ page: PageID, finalInk: Ink?) { target.retired(page, finalInk: finalInk) }
    package func undoRequested() { target.undoRequested() }
    package func redoRequested() { target.redoRequested() }
    package func undoTapped(by fingers: CGRect) { target.undoTapped(by: fingers) }
    package func foundNothingToFill(on page: PageID, at tap: CGRect) { target.foundNothingToFill(on: page, at: tap) }
    package func tapeLaid(on page: PageID, over rect: PageRect, color: RGBA8) -> Bool { target.tapeLaid(on: page, over: rect, color: color) }
    package func tapesLifted(on page: PageID, layers: Set<LayerID>, isLifted: Bool) { target.tapesLifted(on: page, layers: layers, isLifted: isLifted) }
    package func stickyFolded(on page: PageID, layer: LayerID, isFolded: Bool) { target.stickyFolded(on: page, layer: layer, isFolded: isFolded) }
    package func arrowDrawn(on page: PageID, _ drawing: ArrowDrawing) -> LayerID? { target.arrowDrawn(on: page, drawing) }
    package func tableEdited(on page: PageID, layer: LayerID, _ edit: TableEdit) -> Bool { target.tableEdited(on: page, layer: layer, edit) }
    package func tableWritten(on page: PageID, layer: LayerID, _ strokes: Set<StrokeID>) { target.tableWritten(on: page, layer: layer, strokes) }
    package func cellTyped(on page: PageID, layer: LayerID, _ cell: TableCell) { target.cellTyped(on: page, layer: layer, cell) }
    package func styledSelected(on page: PageID, _ selection: StyledSelection?) { target.styledSelected(on: page, selection) }
    package func tipHeld(at point: CGPoint) { target.tipHeld(at: point) }
    package func wheelMoved(_ sight: WheelSight) { target.wheelMoved(sight) }
    package func wheelPicked(_ spot: WheelSpot, seen: Bool) { target.wheelPicked(spot, seen: seen) }
    package func wheelClosed() { target.wheelClosed() }
    package func rulerPutAway() { target.rulerPutAway() }
    package func zoomWindowPutAway() { target.zoomWindowPutAway() }
    package func zoomWindowWidthsRequested(at frame: CGRect) { target.zoomWindowWidthsRequested(at: frame) }
    package func textBoxRequested(on page: PageID, at point: PagePoint, typing: TextTyping) { target.textBoxRequested(on: page, at: point, typing: typing) }
    package func textTickRequested(on page: PageID, layer: LayerID, cell: TableCell?, paragraph: Int) { target.textTickRequested(on: page, layer: layer, cell: cell, paragraph: paragraph) }
    package func textStyleChosen(_ style: TextStyle, _ alignment: TextAlignment) { target.textStyleChosen(style, alignment) }
    package func textMadeRoom(on page: PageID, below y: Double, by distance: Double) -> Double { target.textMadeRoom(on: page, below: y, by: distance) }
    package func textRanOver(from page: PageID, _ rest: TextPassage, caret: Int?) -> Bool { target.textRanOver(from: page, rest, caret: caret) }
    package func textEditRequested(on page: PageID, layer: LayerID) { target.textEditRequested(on: page, layer: layer) }
    package func textEditingEnded(on page: PageID, layer: LayerID, _ text: TextLayer) {
        target.textEditingEnded(on: page, layer: layer, text)
    }
    package func copyRequested(on page: PageID, _ selection: CanvasSelection) { target.copyRequested(on: page, selection) }
    package func exportRequested(on page: PageID, _ selection: CanvasSelection) { target.exportRequested(on: page, selection) }
    package func elementRequested(on page: PageID, _ selection: CanvasSelection) { target.elementRequested(on: page, selection) }
    package func cardRequested(on page: PageID, _ selection: CanvasSelection) { target.cardRequested(on: page, selection) }
    package func pliesRequested(on page: PageID) -> [Ply] { target.pliesRequested(on: page) }
    package func plyMoveRequested(on page: PageID, _ selection: CanvasSelection, to ply: PlyID) -> Bool { target.plyMoveRequested(on: page, selection, to: ply) }
    package func selectionChanged(on page: PageID, isSelecting: Bool) { target.selectionChanged(on: page, isSelecting: isSelecting) }
    package func copyBeforeCut(on page: PageID, _ selection: CanvasSelection, then: @escaping @MainActor () -> Void) {
        target.copyBeforeCut(on: page, selection, then: then)
    }
    package func pasteRequested(on page: PageID, at point: PagePoint) { target.pasteRequested(on: page, at: point) }
}

/// The one place the notebook and the canvas runtime meet.
///
/// Reports come up, are forwarded to the notebook, and the changes the
/// notebook queued are pushed down before the handler returns. That is
/// what makes an answer synchronous without re-entering a mutation: the
/// runtime reports last, so the notebook's state change is finished
/// before the push arrives, and the push lands in the same turn — an
/// append answers before the next frame.
@MainActor package final class EditorBinding: CanvasReporting {
    private var movingLayersTask: Task<Void, Never>?
    /// Strong: the binding is the notebook's owner for as long as a tab
    /// holds the binding, and nothing else holds either.
    package let notebook: Notebook
    /// Strong: the binding owns the runtime it drives.
    package let surface: any CanvasRuntime
    /// The canvas as a plain view controller, which is how the app gets it
    /// without ever naming `TNCanvas`.
    package let host: UIViewController
    /// Where an activated link goes. The editor resolves the layer to a
    /// target; where the app takes the reader is the app's business.
    package var onLinkActivated: @MainActor (LinkTarget) -> Void
    /// A link in typed words or a PDF, and what a finger did to it.
    package var onLinkTouched: (@MainActor (PageID, TouchedLink, LinkTouch) -> Void)?
    /// Edit link, of a link to a page, and where it goes now.
    package var onLinkTargetRequested: (@MainActor (PageID, LayerID, LinkTarget) -> Void)?
    /// Link, in the bar over the keyboard, wanting an address.
    package var onLinkAddressRequested: (@MainActor (String?, CGRect, @escaping @MainActor (String?) -> Void, @escaping @MainActor () -> Void) -> Void)?
    /// More fonts, in the same bar.
    package var onFontsRequested: (@MainActor (FontsAsk) -> Void)?
    /// Called at the end of every drain, so a view model can refresh the
    /// mirrors it stores.
    package var onDrained: (@MainActor () -> Void)?
    /// Called when a stroke somebody drew lands, which is what makes the
    /// colour it landed in a colour they have used.
    /// It is told what the ink was before it and is after.
    package var onInkReported: (@MainActor (_ before: Ink, _ after: Ink) -> Void)?
    /// Which pen gestures apply to the stroke in hand. Asked on every
    /// report rather than copied: a copy would go stale at the initialiser,
    /// at every tool change, and whenever Settings changes them. The
    /// default is no gesture at all, which is what a binding nobody has
    /// told about a tool must mean.
    package var gesturesForStroke: @MainActor () -> PenGestures = { .off }
    /// The style a note kept as text is set in: the text tool's, asked at
    /// the moment of the keep, for the reason the gestures are asked.
    package var keptNoteStyle: (@MainActor () -> TextStyle)?
    /// How the text tool types, for words begun without it.
    package var typing: (@MainActor () -> TextTyping)?
    /// One thing selected was given another color.
    package var onPaperChosen: (@MainActor (RGBA8) -> Void)?
    /// A shape or an arrow was selected, or no longer is.
    package var onStyledSelected: (@MainActor (PageID, StyledSelection?) -> Void)?
    package var onArrowDrawn: (@MainActor (LayerID) -> Void)?
    /// Something on a page is selected, or nothing is.
    package var onSelectionChanged: (@MainActor (PageID, Bool) -> Void)?
    /// *Save as element*, for what is selected on the page.
    package var onElementRequested: (@MainActor (PageID, CanvasSelection) -> Void)?
    package var onCardRequested: (@MainActor (PageID, CanvasSelection) -> Void)?
    /// A style picked in the bar over the keyboard, for the palette.
    package var onTextStyleChosen: (@MainActor (TextStyle, TextAlignment) -> Void)?
    /// A selection's Ask: the page, the region on it, and where it is on
    /// the canvas's view.
    package var onAskRequested: (@MainActor (PageID, PageRect, CGRect) -> Void)?
    package var onTaskDayRequested: (@MainActor (TaskDay?, CGRect, @escaping @MainActor (TaskDay?) -> Void) -> Void)?
    package var onSelectionColorsRequested: (@MainActor (SelectionColors, CGRect, @escaping @MainActor (SelectionColor) -> Void) -> Void)?
    /// A selection's Writing, and the end of it.
    package var onWritingRequested: (@MainActor (PageID, CanvasSelection, _ bar: CGRect, _ around: CGRect) -> Void)?
    package var onWritingMoved: (@MainActor (PageID, _ bar: CGRect, _ around: CGRect) -> Void)?
    package var onWritingPutAway: (@MainActor (PageID, _ keeping: Bool) -> Void)?
    /// Undo, before anything is undone: true when what the person sees undone
    /// was no edit yet, and nothing in the history goes.
    package var takesUndo: (@MainActor () -> Bool)?
    package var onImageBackgroundRemovalRequested: (@MainActor (PageID, LayerID, CGAffineTransform) -> Void)?
    package var onImageCropRequested: (@MainActor (PageID, LayerID, CGAffineTransform) -> Void)?
    /// Where the pages are going while they move, and nil at rest: what
    /// the page count shows.
    package var onPagesTurning: (@MainActor (PageID?) -> Void)?
    /// The edit menu's Copy, and a cut's copy: what is selected on the page.
    /// The editor holds the pasteboard and writes it.
    package var onExportRequested: (@MainActor (CanvasSelection) -> Void)?
    package var onCopyRequested: (@MainActor (PageID, CanvasSelection, (@MainActor () -> Void)?) -> Void)?
    /// The edit menu's Paste: the page, and where on it the paste lands.
    package var onPasteRequested: (@MainActor (PageID, PagePoint) -> Void)?

    /// Two fingers undid something, or found nothing to undo, and where they
    /// were on the canvas's view.
    package var onUndoTapped: (@MainActor (UndoneEdit?, CGRect) -> Void)?
    /// Paint bucket was tapped where nothing closes the place, and where that
    /// was on the canvas's view.
    package var onNothingToFill: (@MainActor (CGRect) -> Void)?
    /// The tip held still, and what the canvas says of the wheel, all of it
    /// the editor's: the notebook hears nothing until something is picked.
    package var onTipHeld: (@MainActor (CGPoint) -> Void)?
    package var onWheelMoved: (@MainActor (WheelSight) -> Void)?
    package var onWheelPicked: (@MainActor (WheelSpot, Bool) -> Void)?
    package var onWheelClosed: (@MainActor () -> Void)?
    /// Put away from the ruler itself.
    package var onRulerPutAway: (@MainActor () -> Void)?
    /// A side tab, touched on the canvas.
    package var onSideTabTouched: (@MainActor (SideTabID, _ frame: CGRect, _ isHeld: Bool) -> Void)?
    /// Closed from the zoom window itself, and its thickness asked for.
    package var onZoomWindowPutAway: (@MainActor () -> Void)?
    package var onZoomWindowWidths: (@MainActor (CGRect) -> Void)?

    /// Pages the runtime has reported retired, which is how a deferred
    /// retire is known to have landed before the notebook closes.
    private var retirementsReported: Set<PageID> = []
    private var isDraining = false

    // The production initializer, which makes the runtime it drives, is
    // in `CanvasRuntime.swift`, beside the import it needs.

    /// The designated initializer. A test passes its own surface; the
    /// production path passes the runtime and the forwarder that reports
    /// back into it.
    private let forwarder: ReportForwarder?
    /// What reads the notebook's PDFs for their outline and their links: one
    /// for both, so each PDF is opened once.
    let pdf = PDFGuide()
    /// Nil for a whiteboard, whose links are what is put on it.
    let links: PageLinkBook?

    package init(
        notebook: Notebook,
        surface: any CanvasRuntime,
        forwarder: ReportForwarder? = nil,
        isResting: Bool = false,
        onLinkActivated: @escaping @MainActor (LinkTarget) -> Void = { _ in }
    ) {
        self.notebook = notebook
        self.surface = surface
        // A surface that is not a view controller has no host to vend; the
        // app never asks one for it, because only the production path,
        // whose surface is the runtime, reaches `EditorViewModel`.
        self.host = (surface as? UIViewController) ?? UIViewController()
        self.onLinkActivated = onLinkActivated
        self.links = notebook.isWhiteboard ? nil : PageLinkBook(pdf: pdf, assets: notebook.store)
        // The runtime holds the forwarder unowned, so the binding must own
        // it for as long as it owns the runtime. Pointed here only now,
        // because the runtime was built before `self` existed.
        self.forwarder = forwarder
        forwarder?.binding = self
        links?.onRead = { [surface] links, page in surface.setLinks(links, on: page) }

        // First, or the page it opens at is read for nobody.
        if isResting { surface.setResting(true) }
        // The opening push. `StructureSeq(0)` is below every sequence the
        // notebook mints, which starts at 1, so the structure change the
        // notebook queued when it opened supersedes this one in the same
        // turn and the runtime never sees the order go backwards.
        surface.setPages(notebook.descriptors, seq: StructureSeq(0), answering: nil)
        // And the page it was left on. The runtime learns the order from
        // `setPages`, whose descriptors carry no current flag, so without this
        // every notebook opens on its first page while the toolbar, which reads
        // the notebook, says otherwise.
        for (board, camera) in notebook.cameras { surface.setCamera(camera, on: board) }
        surface.scroll(to: notebook.currentPageID)
        notebook.onAsyncChange = { [weak self] in self?.drain() }
        drain()
    }

    // MARK: The drain

    /// Pushes everything the notebook has queued, then tells the runtime
    /// what undo can do. Called after every report and on every change
    /// that lands outside one.
    package func drain() {
        // A push that reported straight back would re-enter here; the
        // outer drain's next poll picks up whatever the inner one queued,
        // so nothing is lost and nothing recurses.
        guard !isDraining else { return }
        isDraining = true
        defer { isDraining = false }

        var changes = notebook.drainChanges()
        while !changes.isEmpty {
            for change in changes { push(change) }
            changes = notebook.drainChanges()
        }
        surface.setSideTabs(notebook.index.sections)
        tellTags()
        surface.setUndoAvailability(canUndo: notebook.canUndo && !notebook.isReading, canRedo: notebook.canRedo && !notebook.isReading)
        onDrained?()
    }

    private func push(_ change: NotebookChange) {
        switch change {
        case .structure(let pages, let seq, let answering):
            surface.setPages(pages, seq: seq, answering: answering)
            links?.keep(only: Set(pages.map(\.id)))
        case .rotating(let page, let turn):
            surface.willRotate(page, by: turn)
        case .content(let snapshot):
            surface.installContent(snapshot)
            noteLinks(on: snapshot.id, layers: snapshot.beside.layers(around: snapshot.layers))
        case .unloaded(let page):
            surface.unload(page)
            links?.drop(page)
        case .inkRestored(let page, let ink, let seq, let crossing):
            surface.restoreInk(on: page, ink, seq: seq, crossing: crossing)
        case .asideRestored(let page, let ink):
            onAsideRestored?(page, ink)
        case .compositeUpdated(let page, let composite, let layers, let beside):
            surface.updateComposite(on: page, composite, layers: layers, beside: beside)
            noteLinks(on: page, layers: beside.layers(around: layers))
        case .textEditingBegan(let page, let start):
            surface.beginTextEditing(on: page, start)
        case .textEditingEnded(let page, let layer):
            surface.endTextEditing(on: page, layer: layer)
        }
    }

    /// The PDFs a page shows, whenever what it holds is pushed.
    private func noteLinks(on page: PageID, layers: [Layer]) {
        links?.holds(page, paper: notebook.index.record(of: page)?.paper, layers: layers)
    }

    /// An undo or a redo changed My notes, which the editor has up or not.
    package var onAsideRestored: (@MainActor (PageID, Ink) -> Void)?

    /// Runs a mutation of the notebook and pushes what it queued.
    package func intention(_ body: () -> Void) {
        body()
        drain()
    }

    /// The same for an edit, which a notebook open to read only does not
    /// take (`Docs/Contract.md`, *A notebook open to read is not changed*).
    package func edit(_ body: () -> Void) {
        guard mayEdit("an edit") else { return }
        intention(body)
    }

    private func mayEdit(_ what: String) -> Bool {
        if notebook.isReading { TNLog.event(.canvas, "\(what) ignored: the notebook is open to read only") }
        return !notebook.isReading
    }

    /// Delivers the tool and the theme to the runtime.
    package func apply(_ environment: CanvasEnvironment) {
        surface.apply(environment)
    }

    /// The app left the foreground.
    package func endToolUses() {
        surface.endToolUses()
    }

    /// The chrome moved over the canvas. Straight down: the notebook has
    /// nothing to say about where the chrome is.
    package func setChromeInsets(_ insets: UIEdgeInsets, toolbar: UIEdgeInsets) {
        surface.setChromeInsets(insets, toolbar: toolbar)
    }

    package func setZoomWindowPlace(_ place: CGRect?) { surface.setZoomWindowPlace(place) }

    /// An open text box commits. Its report runs `textEditingEnded`
    /// below, which drains, so the notebook holds the words when this
    /// returns.
    package func commitTextEditing() {
        surface.commitTextEditing()
    }

    // MARK: Closing

    /// Retires every live canvas. Returns the pages whose retire the
    /// runtime deferred; each of those reports its final ink later.
    package func retireAll() -> [PageID] {
        // `hasRetired` answers for this close only: a page retired earlier
        // in the session and deferred now has not reported this stroke's ink.
        retirementsReported.removeAll()
        movingLayersTask?.cancel()
        return surface.retireAll()
    }

    /// Whether every one of `pages` has since reported its retirement.
    package func hasRetired(_ pages: [PageID]) -> Bool {
        pages.allSatisfy(retirementsReported.contains)
    }

    // MARK: Reports

    package func inkChanged(on page: PageID, _ ink: Ink, drawn: InkStroke?) {
        // A report that arrives while a stroke is in flight on another page
        // is that page's: no gesture applies to it, because a gesture's
        // restore must never land under a Pencil that is still down. A
        // stroke a hold turned runs no gesture either.
        let gestures = surface.isStrokeInFlight || drawn != nil ? PenGestures.off : gesturesForStroke()
        let before = notebook.contentVersion(of: page), held = notebook.state(of: page)?.content?.ink ?? Ink()
        notebook.inkChanged(on: page, ink, drawn: drawn, gestures: gestures)
        // Only a report that moved custody is a stroke somebody drew: an
        // eraser pass over nothing restates the ink the page held.
        if notebook.contentVersion(of: page) != before { onInkReported?(held, ink) }
        drain()
    }

    package func selectionEdited(on page: PageID, _ selection: CanvasSelection, edit: SelectionEdit) -> SelectionEditOutcome {
        guard !surface.isStrokeInFlight else { return .refused(reason: "a tool use is open") }
        let result = notebook.editSelection(on: page, selection, edit: edit)
        drain()
        // The next note is made of the paper this one was given.
        if case .recolor(let color, _) = edit, case .accepted = result, case .layer = selection { onPaperChosen?(color) }
        return result
    }

    package func layerTransformed(on page: PageID, layer: LayerID, to transform: PageSpaceTransform) -> TransformOutcome {
        let outcome = notebook.transformLayer(on: page, layer: layer, to: transform)
        drain()
        return outcome
    }

    package func tapeLaid(on page: PageID, over rect: PageRect, color: RGBA8) -> Bool {
        guard mayEdit("tape") else { return false }
        do {
            try notebook.layTape(color, over: rect, on: page)
        } catch {
            TNLog.event(.canvas, "a strip of tape was refused: \(error)")
            return false
        }
        drain()
        return true
    }

    package func tapesLifted(on page: PageID, layers: Set<LayerID>, isLifted: Bool) {
        notebook.liftTapes(layers, isLifted, on: page)
        drain()
    }

    package func stickyFolded(on page: PageID, layer: LayerID, isFolded: Bool) {
        guard mayEdit("a note folded") else { return }
        notebook.foldSticky(layer, on: page, isFolded)
        drain()
    }

    package func tableEdited(on page: PageID, layer: LayerID, _ edit: TableEdit) -> Bool {
        guard mayEdit("a table"), !surface.isStrokeInFlight else { return false }
        let outcome = notebook.editTable(layer, on: page, edit)
        drain()
        return outcome == .accepted
    }

    package func tableWritten(on page: PageID, layer: LayerID, _ strokes: Set<StrokeID>) {
        guard mayEdit("a table"), !surface.isStrokeInFlight else { return }
        notebook.makeRoom(for: strokes, in: layer, on: page)
        drain()
    }

    package func cellTyped(on page: PageID, layer: LayerID, _ cell: TableCell) {
        guard mayEdit("typing"), !isTyping(on: page) else { return }
        notebook.beginTextEditing(on: page, layer: layer, cell: cell, typing: typing?())
        drain()
    }

    package func arrowDrawn(on page: PageID, _ drawing: ArrowDrawing) -> LayerID? {
        guard mayEdit("an arrow") else { return nil }
        let layer = notebook.draw(drawing, on: page)
        if let layer, case .new = drawing { onArrowDrawn?(layer) }
        drain()
        return layer
    }

    package func styledSelected(on page: PageID, _ selection: StyledSelection?) { onStyledSelected?(page, selection) }
    package func pliesRequested(on page: PageID) -> [Ply] {
        guard !notebook.isReading, let plies = notebook.plies(on: page) else { return [] }
        return plies.all.reversed().filter { $0.id != plies.writtenOn }
    }

    package func plyMoveRequested(on page: PageID, _ selection: CanvasSelection, to ply: PlyID) -> Bool {
        guard mayEdit("a move to another ply"), !surface.isStrokeInFlight else { return false }
        do {
            let isMoved = try notebook.move(selection, to: ply, on: page)
            drain()
            return isMoved
        } catch {
            TNLog.event(.canvas, "nothing was moved to another ply: \(error)")
            return false
        }
    }

    package func selectionChanged(on page: PageID, isSelecting: Bool) { onSelectionChanged?(page, isSelecting) }
    /// The library's to keep: this notebook is not touched.
    package func elementRequested(on page: PageID, _ selection: CanvasSelection) { onElementRequested?(page, selection) }
    package func cardRequested(on page: PageID, _ selection: CanvasSelection) { onCardRequested?(page, selection) }

    package func layerMoved(on page: PageID, layer: LayerID, to origin: PagePoint) -> TransformOutcome {
        let outcome = notebook.moveRectLayer(on: page, layer: layer, to: origin)
        drain()
        return outcome
    }

    /// One-way, unlike a transform: the answer is the composite that omits
    /// the layer. A locked layer is refused, and the runtime never offers
    /// Delete on one, so nothing here acts on the answer.
    package func layerDeleteRequested(on page: PageID, layer: LayerID) {
        notebook.deleteLayer(layer, on: page)
        drain()
    }

    /// One-way the same way: the composite that follows carries the flag.
    package func layerLockRequested(on page: PageID, layer: LayerID, locked: Bool) {
        _ = notebook.setLayerLock(layer, on: page, locked: locked)
        drain()
    }

    /// A note kept as text takes the style the text tool would type with,
    /// asked at that moment. One-way, like a lock: the composite that
    /// follows carries the text box.
    package func noteKeepRequested(on page: PageID, layer: LayerID) {
        _ = notebook.keepNote(layer, on: page, style: keptNoteStyle?() ?? .body)
        drain()
    }

    /// Handed to the editor, which shows the question; the notebook is not
    /// touched.
    package func askRequested(on page: PageID, about region: PageRect, at frame: CGRect) {
        onAskRequested?(page, region, frame)
    }

    package func selectionColorsRequested(on page: PageID, _ held: SelectionColors, at frame: CGRect, choose: @escaping @MainActor (SelectionColor) -> Void) {
        onSelectionColorsRequested?(held, frame, choose)
    }

    package func taskDayRequested(on page: PageID, _ held: TaskDay?, at frame: CGRect, choose: @escaping @MainActor (TaskDay?) -> Void) {
        onTaskDayRequested?(held, frame, choose)
    }

    package func writingRequested(on page: PageID, _ selection: CanvasSelection, bar: CGRect, around frame: CGRect) {
        onWritingRequested?(page, selection, bar, frame)
    }

    package func writingMoved(on page: PageID, bar: CGRect, around frame: CGRect) { onWritingMoved?(page, bar, frame) }

    package func writingPutAway(on page: PageID, keeping: Bool) { onWritingPutAway?(page, keeping) }

    package func imageBackgroundRemovalRequested(on page: PageID, layer: LayerID, placement: CGAffineTransform) {
        guard mayEdit("a background taken off") else { return }
        onImageBackgroundRemovalRequested?(page, layer, placement)
    }

    package func imageCropRequested(on page: PageID, layer: LayerID, placement: CGAffineTransform) {
        guard mayEdit("a crop") else { return }
        onImageCropRequested?(page, layer, placement)
    }

    package func movingLayersRequested(on page: PageID, layers: [LayerID], request: UUID) {
        movingLayersTask?.cancel()
        movingLayersTask = Task { [weak self, notebook] in
            guard let moving = await notebook.movingLayers(on: page, Set(layers)), !Task.isCancelled else { return }
            self?.surface.installMovingLayers(moving, on: page, answering: request)
        }
    }

    /// The notebook draws the view sharper and sends it with the page's
    /// composites; nothing changes before it lands.
    package func viewSettled(on page: PageID, _ view: PageView?) {
        notebook.viewSettled(on: page, view)
    }

    package func closeUpSettled(on page: PageID, _ view: PageView?) { notebook.closeUpSettled(on: page, view) }

    /// The colors and the eraser's own option count here as on the page.
    package func asideChanged(beside page: PageID, _ ink: Ink) {
        guard mayEdit("My notes") else { return }
        let held = notebook.aside(of: page) ?? Ink()
        notebook.asideChanged(beside: page, ink)
        onInkReported?(held, ink)
        drain()
    }

    /// Kept for the next opening; nothing is drawn or pushed for it.
    package func cameraSettled(on page: PageID, _ camera: BoardCamera) {
        notebook.cameraSettled(on: page, camera)
    }

    package func pageBecameCurrent(_ page: PageID) {
        notebook.pageBecameCurrent(page)
        drain()
    }

    /// Handed to the editor, which shows the page count; the notebook is
    /// not touched, and the current page is `pageBecameCurrent`'s.
    package func pagesTurning(toward page: PageID?) {
        onPagesTurning?(page)
    }

    package func windowChanged(to pages: [PageID]) {
        notebook.windowChanged(to: pages)
        // Content for a page that has left the window and is clean is
        // dropped here, but for the newest that fit the notebook's cache,
        // which is the only place that decision is taken.
        notebook.prune(keeping: notebook.pageCacheBudget)
        drain()
    }

    package func boundaryReached(_ end: NotebookEnd, seq: ReportSeq) {
        guard mayEdit("a pull past the end") else {
            notebook.answer(seq)
            return drain()
        }
        switch end {
        case .start: notebook.prependPage(answering: seq)
        case .end: notebook.appendPage(answering: seq)
        }
        drain()
    }

    package func linkActivated(on page: PageID, layer: LayerID) {
        guard let target = linkTarget(on: page, layer: layer) else {
            TNLog.event(.canvas, "a link was activated on page \(page) for layer \(layer), which is not a link")
            return
        }
        onLinkActivated(target)
    }

    package func linkTouched(on page: PageID, _ link: TouchedLink, _ touch: LinkTouch) { onLinkTouched?(page, link, touch) }

    package func linkAddressRequested(
        on page: PageID, held: String?, at frame: CGRect, choose: @escaping @MainActor (String?) -> Void, end: @escaping @MainActor () -> Void
    ) {
        onLinkAddressRequested?(held, frame, choose, end)
    }

    package func fontsRequested(held: TextFont, choose: @escaping @MainActor (TextFont) -> Void, end: @escaping @MainActor () -> Void) {
        onFontsRequested?(FontsAsk(held: held, choose: choose, end: end))
    }

    package func linkTargetRequested(on page: PageID, layer: LayerID) {
        guard mayEdit("a link"), let target = linkTarget(on: page, layer: layer) else { return }
        onLinkTargetRequested?(page, layer, target)
    }

    private func linkTarget(on page: PageID, layer: LayerID) -> LinkTarget? {
        guard let content = notebook.state(of: page)?.content,
              let found = content.everyLayer.first(where: { $0.id == layer }),
              case .link(let link) = found.payload
        else { return nil }
        return link.target
    }

    package func retired(_ page: PageID, finalInk: Ink?) {
        retirementsReported.insert(page)
        notebook.retired(page, finalInk: finalInk)
        drain()
    }

    package func undoRequested() {
        guard mayEdit("undo") else { return }
        // I1: ignored while a stroke is in flight. The stroke is the
        // canvas's until the Pencil lifts; a restore under it would replace
        // ink the notebook has not seen. Asked of the runtime at the moment; nothing
        // kept here.
        guard !surface.isStrokeInFlight else {
            TNLog.event(.canvas, "undo ignored: a stroke is in flight")
            return
        }
        if takesUndo?() == true { return }
        // While a box is open the text view's own manager answers, and the
        // stack is not touched: `Notebook.apply` requires no open session,
        // and this routing is what keeps that true. The runtime is not
        // asked whether its view exists yet; in that window typing has
        // nothing to undo and the request is dropped there.
        if notebook.hasTextSession {
            surface.undoTyping()
            return
        }
        let page = notebook.undo()
        drain()
        // An undo restores the page it happened on, whichever page is
        // current, so the reader is taken to the change they undid. The
        // scroll answers the undo itself, not the ink restore it may or may
        // not have queued: a layer-only undo queues none.
        if let page { show(page) }
    }

    /// The one undo, by two fingers, with what it will take back read off the
    /// history first. Not while a stroke is in flight or a text box is open,
    /// which the canvas has already asked of itself: the fingers left a
    /// moment ago.
    package func undoTapped(by fingers: CGRect) {
        guard !surface.isStrokeInFlight, !notebook.hasTextSession, mayEdit("undo") else { return }
        if takesUndo?() == true { return }
        let edit = notebook.nextUndo
        if edit != nil { undoRequested() }
        onUndoTapped?(edit, fingers)
    }

    package func foundNothingToFill(on page: PageID, at tap: CGRect) { onNothingToFill?(tap) }
    package func tipHeld(at point: CGPoint) { onTipHeld?(point) }
    package func wheelMoved(_ sight: WheelSight) { onWheelMoved?(sight) }
    package func wheelPicked(_ spot: WheelSpot, seen: Bool) { onWheelPicked?(spot, seen) }
    package func wheelClosed() { onWheelClosed?() }
    package func rulerPutAway() { onRulerPutAway?() }
    /// The library's tags as they are now, which the notebook's go by.
    package var libraryTags = LibraryTags() {
        didSet { if libraryTags != oldValue { tellTags() } }
    }

    private func tellTags() {
        // A board has no edge for them to stand at.
        guard !notebook.isWhiteboard else { return }
        surface.setPageTags(notebook.index.tags.pages.compactMapValues { marks in
            let tags = libraryTags.tags(for: marks)
            return tags.isEmpty ? nil : tags
        })
    }

    /// A tag, touched on the canvas.
    package var onTagTouched: (@MainActor (TagID?, _ frame: CGRect) -> Void)?
    package func tagTouched(_ tag: TagID?, at frame: CGRect) { onTagTouched?(tag, frame) }

    package func sideTabTouched(_ tab: SideTabID, at frame: CGRect, isHeld: Bool) { onSideTabTouched?(tab, frame, isHeld) }
    package func zoomWindowPutAway() { onZoomWindowPutAway?() }
    package func zoomWindowWidthsRequested(at frame: CGRect) { onZoomWindowWidths?(frame) }

    /// The page an undo or a redo changed, and on a board the place, which
    /// can be anywhere on it.
    private func show(_ page: PageID) {
        if let changed = notebook.takeChangedPlace(on: page) { surface.reveal(changed, on: page) }
        surface.scroll(to: page)
    }

    package func redoRequested() {
        guard mayEdit("redo") else { return }
        guard !surface.isStrokeInFlight else {
            TNLog.event(.canvas, "redo ignored: a stroke is in flight")
            return
        }
        if notebook.hasTextSession {
            surface.redoTyping()
            return
        }
        let page = notebook.redo()
        drain()
        if let page { show(page) }
    }

    package func textBoxRequested(on page: PageID, at point: PagePoint, typing: TextTyping) {
        guard mayEdit("a text box"), !isTyping(on: page) else { return }
        notebook.createTextBox(on: page, at: point, typing: typing)
        drain()
    }

    package func textTickRequested(on page: PageID, layer: LayerID, cell: TableCell?, paragraph: Int) {
        guard mayEdit("a tick") else { return }
        notebook.toggleTick(on: page, layer: layer, cell: cell, paragraph: paragraph)
        drain()
    }

    package func taskTickRequested(on page: PageID, task: TaskID) {
        guard mayEdit("a tick") else { return }
        notebook.toggleTick(on: page, task: task)
        drain()
    }

    package func textStyleChosen(_ style: TextStyle, _ alignment: TextAlignment) {
        onTextStyleChosen?(style, alignment)
    }

    package func textMadeRoom(on page: PageID, below y: Double, by distance: Double) -> Double {
        let foot = notebook.makeRoom(on: page, below: y, by: distance)
        drain()
        return foot
    }

    package func textRanOver(from page: PageID, _ rest: TextPassage, caret: Int?) -> Bool {
        guard let next = notebook.flowText(rest, from: page, caret: caret) else { return false }
        drain()
        if caret != nil { surface.scroll(to: next) }
        return true
    }

    /// A box is open there or on its way up. A canvas that forgot it asked is
    /// answered by the one it asked for.
    private func isTyping(on page: PageID) -> Bool { notebook.state(of: page)?.content?.textEditing != nil }

    package func textEditRequested(on page: PageID, layer: LayerID) {
        guard mayEdit("typing"), !isTyping(on: page) else { return }
        notebook.beginTextEditing(on: page, layer: layer, typing: typing?())
        drain()
    }

    package func textEditingEnded(on page: PageID, layer: LayerID, _ text: TextLayer) {
        notebook.endTextEditing(on: page, layer: layer, text)
        drain()
    }

    /// Handed to the editor, which writes the pasteboard from the
    /// notebook's copy; the notebook is not touched.
    package func exportRequested(on page: PageID, _ selection: CanvasSelection) {
        guard page == notebook.currentPageID else { return }
        onExportRequested?(selection)
    }

    package func copyRequested(on page: PageID, _ selection: CanvasSelection) {
        onCopyRequested?(page, selection, nil)
    }

    package func copyBeforeCut(on page: PageID, _ selection: CanvasSelection, then: @escaping @MainActor () -> Void) {
        guard mayEdit("cut") else { return }
        onCopyRequested?(page, selection, then)
    }

    /// Ignored while a stroke is in flight, as an undo is: what a paste
    /// inserts is pushed down as a restore or a composite, and neither may
    /// land under a Pencil that is still down. Otherwise handed to the
    /// editor, which reads the pasteboard, commits an open box and inserts.
    package func pasteRequested(on page: PageID, at point: PagePoint) {
        guard !surface.isStrokeInFlight else {
            TNLog.event(.canvas, "paste ignored: a stroke is in flight")
            return
        }
        guard mayEdit("paste") else { return }
        onPasteRequested?(page, point)
    }
}
