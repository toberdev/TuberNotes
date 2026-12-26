import CoreGraphics
import QuartzCore
import TNCore
import TNModel
import UIKit

/// A place on a page: what is in the middle of the clear area, and the zoom as
/// so many times the fit.
struct PageSight: Equatable {
    let centre: CGPoint
    let ratio: CGFloat
}

/// What a page canvas reports to. Implemented by `PagedCanvasController`, which
/// is the one place that names the seam's reporter: a page controller is told
/// which page it is and reports to whoever placed it, and it never learns its
/// own index, its neighbours, or how many pages exist.
@MainActor
protocol PageCanvasOwner: AnyObject {
    /// The Pencil or a finger is about to do something here, or a box opens, so
    /// what is being typed on another page is done.
    func pageTakesOver(_ page: PageID)
    /// `drawn`: the landed stroke as the hand drew it, when a hold turned it.
    func pageDidChangeInk(_ page: PageID, _ ink: Ink, drawn: InkStroke?)
    func pageDidRetire(_ page: PageID, finalInk: Ink)
    func pageStrokeDidEnd(_ page: PageID)
    func pageDidActivateLink(_ page: PageID, layer: LayerID)
    /// A finger touched a link, whose frame is in `view`
    /// (`CanvasReporting.linkTouched`).
    func pageDidTouchLink(_ page: PageID, _ link: TouchedLink, _ touch: LinkTouch, in view: UIView)
    /// Link, in the bar over the keyboard (`CanvasReporting.linkAddressRequested`).
    func pageDidRequestAddress(
        _ page: PageID, held: String?, at rect: CGRect, in view: UIView, choose: @escaping @MainActor (String?) -> Void, end: @escaping @MainActor () -> Void
    )
    /// More fonts, in the same bar (`CanvasReporting.fontsRequested`).
    func pageDidRequestFonts(
        _ page: PageID, held: TextFont, choose: @escaping @MainActor (TextFont) -> Void, end: @escaping @MainActor () -> Void
    )
    /// The selection frame's drag ended. Answered synchronously, and the one
    /// report a drag makes: this for an image or a PDF clipping, and
    /// `pageDidMoveLayer` for a layer placed by a rect.
    func pageDidTransformLayer(_ page: PageID, layer: LayerID, to transform: PageSpaceTransform) -> TransformOutcome
    func pageDidMoveLayer(_ page: PageID, layer: LayerID, to origin: PagePoint) -> TransformOutcome
    /// Delete, from the selected object's menu. Answered by the composite
    /// that omits the layer.
    func pageDidRequestLayerDelete(_ page: PageID, layer: LayerID)
    /// Lock or Unlock, from the same menu. Answered by the composite whose
    /// layer list carries the flag.
    func pageDidRequestLayerLock(_ page: PageID, layer: LayerID, locked: Bool)
    /// Keep as text, from a selected note's menu. Answered by the composite
    /// whose layer list holds the text box in its place.
    func pageDidRequestNoteKeep(_ page: PageID, layer: LayerID)
    func pageDidRequestImageBackgroundRemoval(_ page: PageID, layer: LayerID, placement: CGAffineTransform)
    func pageDidRequestImageCrop(_ page: PageID, layer: LayerID, placement: CGAffineTransform)
    /// Edit link, from a selected link's toolbar.
    func pageDidRequestLinkTarget(_ page: PageID, layer: LayerID)
    func pageDidRequestMovingLayers(_ page: PageID, layers: [LayerID], request: UUID)
    /// Ask, from a lasso's toolbar: the region's rect on the page, and
    /// the frame itself, for the question to be asked beside it.
    func pageDidRequestAsk(_ page: PageID, about region: PageRect, from view: UIView)
    /// Color, from the selection's toolbar: the choices are put up at `view`,
    /// and `choose` takes each one picked, as often as one is.
    func pageDidRequestColors(_ page: PageID, _ held: SelectionColors, from view: UIView, choose: @escaping @MainActor (SelectionColor) -> Void)
    /// Writing, from a lasso's toolbar: the toolbar, and the selection's rect
    /// in it, for the card to come up beside them.
    func pageDidRequestWriting(_ page: PageID, _ selection: CanvasSelection, from bar: UIView, around frame: CGRect)
    /// The card has to go (`CanvasReporting.writingPutAway`).
    func pageDidPutWritingAway(_ page: PageID, keeping: Bool)
    func pageDidRequestTextBox(_ page: PageID, at point: PagePoint, typing: TextTyping)
    /// A checklist item's circle was tapped, on text that isn't open.
    func pageDidRequestTick(_ page: PageID, layer: LayerID, cell: TableCell?, paragraph: Int)
    /// A handwritten task's circle was.
    func pageDidRequestTick(_ page: PageID, task: TaskID)
    /// *Choose a day*, from the selection's toolbar: a calendar is put up at
    /// `view`, and `choose` takes each day picked in it.
    func pageDidRequestTaskDay(_ page: PageID, _ held: TaskDay?, from view: UIView, choose: @escaping @MainActor (TaskDay?) -> Void)
    /// A style was picked in the bar over the keyboard.
    func pageDidChooseTextStyle(_ style: TextStyle, _ alignment: TextAlignment)
    /// The page's own text grew or shrank above `y` (`CanvasReporting.textMadeRoom`).
    func pageTextMadeRoom(_ page: PageID, below y: Double, by distance: Double) -> Double?
    /// The page's own text reached its foot (`CanvasReporting.textRanOver`).
    func pageTextRanOver(_ page: PageID, _ rest: TextPassage, caret: Int?) -> Bool
    func pageDidRequestTextEdit(_ page: PageID, layer: LayerID)
    /// A cell to be typed in (`CanvasReporting.cellTyped`).
    func pageDidRequestCell(_ page: PageID, layer: LayerID, _ cell: TableCell)
    /// A table's rows, columns or header (`CanvasReporting.tableEdited`).
    func pageDidEditTable(_ page: PageID, layer: LayerID, _ edit: TableEdit) -> Bool
    /// Strokes written in a table (`CanvasReporting.tableWritten`).
    func pageDidWriteInTable(_ page: PageID, layer: LayerID, _ strokes: Set<StrokeID>)
    func pageDidEndTextEditing(_ page: PageID, layer: LayerID, _ text: TextLayer)
    /// A zoom or a pan came to rest, showing `view` at more pixels than the
    /// composite has, or, for nil, at no more (`CanvasReporting.viewSettled`).
    func pageDidSettleView(_ page: PageID, _ view: PageView?)
    func pageDidSettleCloseUp(_ page: PageID, _ view: PageView?)
    /// Paint bucket was tapped where nothing closes the place: `rect` of
    /// `view` is what the tap covered (`CanvasReporting.foundNothingToFill`).
    func pageFoundNothingToFill(_ page: PageID, at rect: CGRect, in view: UIView)
    /// A strip of tape was laid (`CanvasReporting.tapeLaid`).
    func pageDidLayTape(_ page: PageID, over rect: PageRect, color: RGBA8) -> Bool
    /// Strips were lifted or put back (`CanvasReporting.tapesLifted`).
    func pageDidLiftTapes(_ page: PageID, _ layers: Set<LayerID>, isLifted: Bool)
    /// A sticky note was folded up, or opened (`CanvasReporting.stickyFolded`).
    func pageDidFoldSticky(_ page: PageID, layer: LayerID, isFolded: Bool)
    /// An arrow was drawn, or an end of one let go (`CanvasReporting.arrowDrawn`).
    func pageDidDrawArrow(_ page: PageID, _ drawing: ArrowDrawing) -> LayerID?
    /// A shape or an arrow is what is selected, or no longer is
    /// (`CanvasReporting.styledSelected`).
    func pageDidSelectStyled(_ page: PageID, _ selection: StyledSelection?)
    /// A board's zoom changed, on every step of a pinch, for the pill.
    func pageDidZoom(_ page: PageID, to zoom: CGFloat)
    /// A board's pan or zoom came to rest (`CanvasReporting.cameraSettled`).
    func pageDidSettleCamera(_ page: PageID, _ camera: BoardCamera)
    /// The outer page-turn pan, which a border drag must not start.
    func pagingPanGestureRecognizer() -> UIGestureRecognizer?
    /// The Pencil is about to begin on the page, which rests from here on.
    /// In the zoom window only a page being turned rests.
    func pageToolLands(_ page: PageID, inZoomWindow: Bool)
    /// The page went somewhere in its viewport, on every pan and zoom tick.
    func pageDidMove(_ page: PageID)
    /// A finger that is on the ruler, and not for the page under it.
    func rulerTakes(_ touch: UITouch) -> Bool
    /// A touch on one of the notebook's side tabs, beside the page.
    func sideTabsTake(_ touch: UITouch) -> Bool
    /// The line along the ruler that a pen `halfWidth` either side of its
    /// middle draws, for a stroke that begins at `point`; nil away from it.
    /// `inZoomWindow` for one that begins there, where the page is larger.
    func rulerLine(on page: PageID, at point: CGPoint, halfWidth: CGFloat, limit: CGRect?, inZoomWindow: Bool) -> RulerLine?
    /// The keyboard went, and the page it lifted is back.
    func pageCameDown(_ page: PageID)
    /// The Pencil is about to begin on the page, or on it in the zoom window,
    /// which holds still from here on.
    func pagePencilLands(_ page: PageID, inZoomWindow: Bool)
    /// What the Pencil did in the zoom window is over: with the stroke a pen
    /// left on the page, or nothing.
    func pageZoomWindowUsed(_ page: PageID, wrote stroke: InkStroke?)
    /// The person worked on the page: a tap landed, a tool use ended, or a
    /// text box closed. The runtime answers the edit menu from here on,
    /// unless something is being typed into.
    func pageWantsEditMenu(_ page: PageID)
    func pageUsedTemporaryTool()
    /// A finger's double tap that fits the page.
    func pageDidRequestFit(_ page: PageID)
    func pageDidEditSelection(_ page: PageID, _ selection: CanvasSelection, edit: SelectionEdit) -> SelectionEditOutcome
    func pageSelectionCanPaste(_ page: PageID) -> Bool
    /// Whether the page's paper is a photo or a PDF page.
    func pageIsPicture(_ page: PageID) -> Bool
    func pageSelectionClipboard(_ page: PageID, _ action: SelectionAction)
    func pageDidRequestExport(_ page: PageID, _ selection: CanvasSelection)
    func pageDidRequestElement(_ page: PageID, _ selection: CanvasSelection)
    func pageDidRequestCard(_ page: PageID, _ selection: CanvasSelection)
    func pagePlies(_ page: PageID) -> [Ply]
    func pageDidMove(_ page: PageID, _ selection: CanvasSelection, to ply: PlyID) -> Bool
    /// Something is selected, or nothing is (`CanvasReporting.selectionChanged`).
    func pageDidSelect(_ page: PageID, isSelecting: Bool)
    /// A page the runtime places (`placedByOwner`) has a caret the docked
    /// keyboard would cover: the pages move `lift` points up, or down for
    /// a negative one, on the keyboard's curve.
    func pageWantsLift(_ page: PageID, by lift: CGFloat, motion: CanvasMotion.Keyboard)
    /// The keyboard went: the room a lift took is given back.
    func pageGivesBackLift(_ page: PageID, motion: CanvasMotion.Keyboard)
}

/// The one overlay a page canvas may have up, structurally: a text session
/// needs the text tool, or a finger's double tap with a pen, and a selection
/// needs the lasso, and `apply(tool:)` ends whichever is open before the
/// other can be asked for. The draft or
/// the placement is the canvas's until it ends, the way a stroke in flight
/// is.
enum OverlayPhase {
    case idle
    /// Reported a text request; no view yet. The overlay goes up when the
    /// omitting composite lands. A create request has no layer id until the
    /// notebook answers, so the case names none.
    case opening
    /// The text overlay is up and first responder.
    case editing(layer: LayerID, view: TextEditingView)
    /// An object is selected and its frame is up.
    case selected(layer: LayerID, view: LayerSelectionView)
    /// A lasso region, with or without content.
    case strokes(LassoSelectionView)
    /// What a lasso took, in a frame that fits it, to be scaled and turned.
    case resizing(ResizedSelection, view: LayerSelectionView)
}

/// A lasso's content while its frame is up. `layers` are as this canvas last
/// knew them, so a composite that brings anything else, as an Undo's does,
/// is seen to, and the frame put round what is there now.
struct ResizedSelection {
    var strokes: Set<StrokeID>
    var layers: [Layer]

    var selection: CanvasSelection { .region(strokes, layers.map(\.id)) }
}

/// What a tap with the text tool means.
enum TextTap: Equatable {
    case edit(LayerID)
    /// A cell of a table.
    case cell(LayerID, TableCell)
    case create(PagePoint)

    var isEdit: Bool { if case .create = self { false } else { true } }
}

/// The live runtime for exactly one page.
///
/// It holds the working copy of the ink, the pan, and the zoom. Pan and
/// zoom are a `UIScrollView`'s, driven by fingers only; its content is the
/// page in page points, so a touch measured in `pageView` is already in
/// page space at any zoom. The Pencil draws through `InkInputRecognizer`
/// into the ink engine, and `InkSurfaceView` draws the paper, the backdrop
/// and the ink with Metal beneath it all.
@MainActor
package final class PageCanvasController: UIViewController, UIScrollViewDelegate, UIGestureRecognizerDelegate {
    package let pageID: PageID

    /// Pan and zoom inside the page.
    let scrollView: UIScrollView = PageScrollView()

    /// The page, in page points, zoomed by the scroll view: what touches are
    /// measured in, and where the text box, the selection frames and the
    /// lasso's line sit, above the ink.
    let pageView = PageMirrorView()

    /// Paper, backdrop and ink, drawn by Metal under the scroll view.
    let surface = PageCanvasController.view()

    /// The one place a view of ink is made: a page's, another view of the page
    /// a renderer draws, or the one My notes are written in.
    static func view(_ role: InkSurfaceView.Role = .page) -> InkSurfaceView { InkSurfaceView(role) }

    /// The text box goes here, and what a search found.
    var overlayView: UIView { pageView }

    /// The page as the zoom window shows it, while it shows this one.
    private(set) var closeUp: CloseUpView?
    /// Whether the hand was last in the zoom window: the Pencil or a finger
    /// that worked there, until one works on the page itself.
    private var isAtCloseUp = false
    /// Where the hand is, which is where a use is measured and drawn and a
    /// selection has its frame, and the screen points a page point has there.
    private var handView: UIView { isAtCloseUp ? closeUp?.overlay ?? pageView : pageView }
    private var handZoom: CGFloat { max(isAtCloseUp ? closeUp?.zoom ?? scrollView.zoomScale : scrollView.zoomScale, 0.01) }
    /// The Pencil's recognizer that has the open use, the page's own or the
    /// zoom window's: the other one's touches are nothing until it ends.
    private weak var drivenBy: InkInputRecognizer?
    /// What the pen left on the page as its use in the zoom window ended.
    private var wroteInCloseUp: InkStroke?

    /// The zoom window's frame round the part it shows, which lies on the page
    /// under everything else that does.
    var zoomFrame: ZoomFrameView? {
        didSet {
            guard zoomFrame !== oldValue else { return }
            if oldValue?.superview === pageView { oldValue?.removeFromSuperview() }
            guard let zoomFrame else { return }
            pageView.insertSubview(zoomFrame, at: 0)
            zoomFrame.setZoom(scrollView.zoomScale)
        }
    }

    private let inputRecognizer = InkInputRecognizer(target: nil, action: nil)
    /// One finger with the laser in hand.
    private let laserFinger = InkInputRecognizer(target: nil, action: nil)
    /// What points now: the Pencil's recognizer or the finger's.
    private weak var pointedBy: InkInputRecognizer?
    private let hoverRecognizer = UIHoverGestureRecognizer()
    private let lassoLine = CAShapeLayer()
    /// A pressed loop's ink while the press turns it into the lasso's line.
    private let pressInk = CAShapeLayer()
    /// Where a search opened the page, marked for a moment.
    private(set) var foundMark: FoundMark?
    /// Places to mark when the page has come to rest at them.
    private var markAtRest: [CGRect]?
    /// A frame tick while a stroke a hold may turn is open, so a Pencil held
    /// still, which sends nothing, still turns it.
    private var holdTicker: Timer?
    /// A press on a loop that has landed, while it may still become the
    /// lasso: circle to select after drawing.
    private var press: RingPress?
    /// What the Pencil feels when a hold does something under the nib.
    /// A test puts its own in.
    lazy var feel: any CanvasFeel = PencilFeel(touches: scrollView, page: pageView)
    /// The same in the zoom window, whose touches are in another view.
    private var closeUpFeel: (any CanvasFeel)?
    private var nib: any CanvasFeel { isAtCloseUp ? closeUpFeel ?? feel : feel }

    /// The ink this canvas holds: the notebook's, plus whatever a tool use
    /// has done to it since. Reported whole when a use changes it.
    private(set) var ink: Ink

    /// Paper and every static layer, as pixels, beneath the ink.
    private(set) var backdrop: CGImage?
    /// The pictures the raised layers have, and on a board every layer's.
    private var raised: [RaisedPicture] = []
    /// The one request for the selection's layers as pictures of their own
    /// that an answer is taken for.
    private var movingRequest: UUID?
    /// How far a drag has the selection's layers from where the notebook
    /// holds them.
    private var heldMove: CGAffineTransform?
    /// How far the notebook has them, by the drags it took, from where its
    /// last picture shows them.
    private var landedMove = CGAffineTransform.identity
    /// The composite's detail the surface draws: where it reaches and its
    /// pixels a page point. Its pixels are the surface's alone.
    private(set) var detailView: PageView?
    /// The view last asked to be drawn sharper, on its way or landed, until
    /// a composite without a detail says the notebook holds none (`SharpView`).
    private(set) var askedView: PageView?
    /// The same two for the zoom window.
    private(set) var closeUpHeld: PageView?
    private(set) var askedCloseUp: PageView?

    private(set) var geometry: PageGeometry
    private unowned let owner: any PageCanvasOwner

    /// Every layer of the installed snapshot, in stack order, hit by its
    /// placement. A tap that lands inside one is an intention, reported and
    /// never acted on here. A locked layer is still hit: the lasso raises a
    /// frame with no handles and an Unlock action. That Unlock, or an Undo of
    /// the lock, is the way back.
    private(set) var layers: [Layer] = []
    /// What shows of the page's other plies, for what looks at the page and
    /// changes nothing.
    private var beside = Beside.none
    /// Every layer in sight, whichever ply it is on, from the lowest.
    private var inSight: [Layer] { beside.layers(around: layers) }
    private var covers: [InkCover] { layers.covers(under: beside) }
    /// Another ply is written on than the page's picture was made for.
    private(set) var crossing: PlyCrossing?

    private(set) var tool: CanvasTool
    var temporaryTool: CanvasTool?
    /// How far apart the lines written along here are, which tape is as tall
    /// as (`PageDescriptor.lines`).
    var lines: Double?
    /// The strips of tape on their way onto the page or off what they hide.
    private lazy var tapes = TapeStrips(on: overlayView)
    private lazy var folds = NoteFolds(on: overlayView)
    /// What a finger's double tap does with a pen or an eraser in hand.
    var doubleTap = FingerDoubleTapEffect.typeHere
    var lassoSensitivity: LassoSensitivity
    /// Whether a drag lines up with what is around it.
    var linesUp: Bool
    /// The notebook is open to read only: no ink, no selection and no text
    /// box, and the Pencil is one more finger.
    private(set) var isReading: Bool
    /// Told as a tool use begins, while the page is still going round
    /// (`PageRotationFlight`).
    var onToolBegan: (() -> Void)?
    /// What a text begins with, whichever tool is in hand.
    var typing: TextTyping
    /// The colors it offers.
    var typingColors = TypingColors() {
        didSet {
            guard typingColors != oldValue, case .editing(_, let view) = phase else { return }
            (view.bar as? TextBar)?.colors = typingColors
        }
    }

    /// The fonts the bar over the keyboard lists.
    var fonts: [TextFont] {
        didSet {
            guard fonts != oldValue, case .editing(_, let view) = phase else { return }
            (view.bar as? TextBar)?.fonts = fonts
            view.reface()
        }
    }
    /// The font or color picker that is up, or was last.
    private var textPicker: TextPicker?
    /// Where the tap that asked for text was, for its caret.
    private var openedAt: CGPoint?
    private(set) var selectionBar: SelectionBar?
    /// What Duplicate made, waiting for the composite that names its layers.
    private var awaitedCopies: CanvasSelection?
    /// The selection is being changed from here, so the ink that comes back
    /// with new identities or places is no news to its frame.
    private var isEditingSelection = false
    /// The card for the selection's writing is up.
    private var isWritingUp = false
    /// The strokes it has off the page and where it has them drawn, a group
    /// for each word.
    private var straightened: [CarriedStrokes]?
    /// Puts them back once they have gone back.
    private var returning: DispatchWorkItem?
    /// What the object being dragged can line up with, while one is.
    private var guides: AlignmentGuides?
    private let guideLine = CAShapeLayer()
    private var theme: Theme
    private(set) var appearance: PageAppearance
    /// The colour under the page until its composite lands.
    private(set) var fill: RGBA8
    private(set) var phase: OverlayPhase = .idle
    /// Overlays whose end was reported and whose composite has not landed.
    /// Inert. A side map, not a phase: closing A and editing B happen in one
    /// tap.
    private(set) var closing: [LayerID: [TextEditingView]] = [:]
    /// The docked keyboard's top, in this view, while it is up; nil while
    /// there is none, or it floats, is split, or is a hardware keyboard's
    /// bar. The keyboard never moves the page, but for a text box's caret
    /// it would cover (*The keyboard moves the page only for a caret*).
    private var keyboardTop: CGFloat?
    /// How the keyboard last moved, so the page lifts on its curve.
    private var keyboardMotion = CanvasMotion.Keyboard.standard
    /// Where the page was scrolled to so the caret clears the keyboard: the
    /// insets make room for it while the keyboard is up, and give it back
    /// as it goes.
    private var liftedOffsetY: CGFloat?
    private var keyboardObservers: [any NSObjectProtocol] = []

    /// What the Pencil is doing on this canvas. The number names one tool
    /// use, so a hop armed for one use can never end the next.
    private enum ToolUse: Equatable {
        case idle
        /// From the touch that began the use to the touch that ended it.
        case drawing(UInt64)
    }

    /// What the open use is doing.
    private enum Use {
        /// A stroke under the Pencil, in the renderer, and for a pen a hold
        /// may turn or that straightens, its ends, where it rests and what
        /// the hold made of it.
        case pen(Pen, HoldUse?)
        /// Paint bucket down at a place, which is a tap until it is drawn
        /// too far.
        case bucket(CGPoint)
        case erase(EraseUse)
        case lasso(LassoShape, [CGPoint])
        /// A strip of tape from where the Pencil came down to where it is, or
        /// a tap until it has gone far enough to be one.
        case tape(TapeUse)
        /// A pen stroke a hold read as a loop round ink, with circle to
        /// select on: drawn as the lasso's line, and the strokes it caught
        /// are selected when the Pencil lifts. Nothing is drawn.
        /// With `removing`, the loop was a stroke on the page a press
        /// turned into the lasso's line: it goes when the Pencil lifts, in
        /// the same change.
        case circled([CGPoint], Set<StrokeID>, removing: StrokeID?)
        /// A pen's touch outside a selection circle to select made: it
        /// takes the selection down, as a lasso's touch outside its own
        /// does, and draws nothing.
        case dismissed
    }

    /// Installs, window changes and teardown wait while a use is open, and the
    /// editor ignores undo: the stroke under the Pencil is the one piece of ink
    /// no report can carry until it ends. So they do for the moment it takes to
    /// find what a tap of paint bucket fills, though the next use may begin.
    private var toolUse: ToolUse = .idle
    private var toolUsesBegun: UInt64 = 0
    private var use: Use?
    /// The ruler's edge the stroke under the Pencil runs along.
    private var rulerLine: RulerLine?
    var isStrokeInFlight: Bool { toolUse != .idle || !bucketTaps.isEmpty }
    private lazy var bucketTaps = BucketTaps(
        page: { [unowned self] point in
            // On tape only what was written on it is there to be filled.
            let under = covers.last { $0.contains(point) }
            let ink = under.map { cover in Ink(strokes: self.ink.strokes.filter { !cover.covers($0) }) } ?? self.ink
            let others = under == nil ? Ink(strokes: beside.strokes) : Ink()
            return .init(ink: ink, beside: others, times: PageStack(layers).raised.map(\.raised), zoom: Double(handZoom))
        },
        mayLand: { [unowned self] in toolUse == .idle },
        land: { [unowned self] in fill($0, $1) },
        ended: { [unowned self] in finishToolUse() }
    )

    /// The strokes the page's ink was last drawn without: a drag has them.
    private var inkAway: Set<StrokeID> = []

    private func drawInk(_ ink: Ink, hidden: Set<StrokeID> = []) {
        inkAway = hidden
        surface.renderer.setInk(crossing?.drawn(ink) ?? ink, hidden: hidden)
    }

    /// Whether the Pencil draws here: off under the text tool.
    var pencilIsEnabled: Bool { inputRecognizer.isEnabled }

    /// A tool told while a use is open, applied when it ends.
    private var toolAwaitingStrokeEnd: CanvasTool?

    /// The sequence of the ink this canvas last took from the notebook, at
    /// build or restore. The owner reads it against the snapshot's to find
    /// ink pushed that this canvas has not taken.
    private(set) var inkSeq: InkSeq?

    /// The final report was delivered. `deinit` traps if it is false: a page
    /// controller released without one is ink nobody has custody of.
    private var hasRetired = false

    /// The bounds and the chrome's insets the zoom range was established
    /// for. A viewport change or a move of the chrome re-establishes it; a
    /// scroll does not.
    private var zoomRange: ZoomRange?

    private struct ZoomRange: Equatable {
        var bounds: CGSize
        var insets: UIEdgeInsets
    }

    /// How far in from each edge the editor's chrome covers this canvas.
    /// The page is fitted and centred inside them, and they clip nothing: the
    /// scroll view runs to every edge, and the insets only let the page's
    /// edges be scrolled clear of the chrome.
    private(set) var chromeInsets = UIEdgeInsets.zero

    /// The toolbar's share of `chromeInsets`: where it is parked on an edge.
    /// The page makes room for it only at the fit (`CanvasRoom`).
    private(set) var toolbarInsets = UIEdgeInsets.zero

    /// How much say the toolbar has in where the page is centred: all of it
    /// at the fit, none once the person has zoomed in (`CanvasRoom.toolbarSay`).
    private(set) var toolbarSay: CGFloat = 1
    /// The zoom, as a multiple of the fit, the say was last moved at.
    private var sayRatio: CGFloat = 1
    /// Set while the canvas itself sets the zoom, for the chrome or a new
    /// viewport: that is not the person's zoom, and moves no say.
    private var isRestatingZoom = false

    /// Whether the runtime places the page, in the continuous layouts,
    /// where the strip pans and zooms every page together: this canvas's
    /// own scroll view then takes no pan and no pinch, its zoom and offset
    /// are what `place(zoom:origin:)` last said, and the room the chrome
    /// takes is the strip's to make (`setPlacedByOwner`). Otherwise the
    /// page pans and zooms itself, fitted in its slot.
    private(set) var placedByOwner = false
    private var hasRoomPastEnd = true

    /// Where a board is looked at (`Docs/Contract.md`, *A board is panned and
    /// zoomed freely*): what it opens at, then what the last pan or zoom
    /// left. A page's never moves from home. The point is the one in the
    /// middle of the clear area.
    private(set) var camera = BoardCamera.home
    /// What a board is marked with.
    private var boardGround: BoardGround?

    init(
        pageID: PageID,
        geometry: PageGeometry,
        ink: Ink,
        inkSeq: InkSeq?,
        composite: Composite?,
        layers: [Layer],
        beside: Beside,
        environment: CanvasEnvironment,
        fill: RGBA8,
        board: (ground: BoardGround, camera: BoardCamera)? = nil,
        owner: any PageCanvasOwner
    ) {
        TNPrecondition.require(geometry.isBoard == (board != nil), "a board opens on its ground at its camera, and a page has neither")
        self.pageID = pageID
        self.geometry = geometry
        self.owner = owner
        self.inkSeq = inkSeq
        self.ink = ink
        self.tool = environment.tool
        self.lassoSensitivity = environment.lassoSensitivity
        self.linesUp = environment.linesUp
        self.isReading = environment.isReading
        self.fonts = environment.fonts
        self.typing = environment.typing
        self.theme = environment.theme
        self.appearance = environment.appearance
        self.fill = fill
        self.backdrop = composite?.image
        self.hasBeenPictured = composite != nil
        self.raised = composite?.raised ?? []
        if let board {
            boardGround = board.ground
            camera = board.camera
            hasRoomPastEnd = false
        }
        super.init(nibName: nil, bundle: nil)

        // Page space is established before the view loads: a canvas that
        // has not been displayed yet already measures in page points.
        scrollView.contentSize = CGSize(width: geometry.width, height: geometry.height)
        pageView.frame = CGRect(x: 0, y: 0, width: geometry.width, height: geometry.height)
        pageView.bounds = geometry.rect
        surface.renderer.setAppearance(environment.appearance)
        let inkStep = PageSteps.begin(.ink)
        surface.renderer.setInk(ink)
        PageSteps.end(inkStep)
        let backdropStep = PageSteps.begin(.backdrop)
        surface.renderer.setBackdrop(
            geometry.isBoard ? nil : composite?.image, raised: composite?.raised ?? [], over: composite?.over, opacity: composite?.opacity ?? 1
        )
        PageSteps.end(backdropStep)
        setLayers(layers, beside: beside)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("PageCanvasController is created in code only")
    }

    deinit {
        // The one check that catches a dropped controller. A leaked one is
        // caught by the notebook, which asserts that every retire it asked for
        // has reported.
        if !hasRetired {
            TNPrecondition.fail("page \(pageID) was released without delivering its final ink report")
        }
    }

    package override func viewDidLoad() {
        super.viewDidLoad()

        // The surround is clear: the ground belongs to the paging scroll
        // view underneath, and a second copy of it here would break the
        // grid's register at every slot boundary.
        view.backgroundColor = .clear

        surface.frame = view.bounds
        surface.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(surface)

        scrollView.backgroundColor = .clear
        scrollView.showsVerticalScrollIndicator = false
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.contentInsetAdjustmentBehavior = .never
        // A Pencil touch must reach the ink at once, not after the scroll
        // view has waited to see whether it pans.
        scrollView.delaysContentTouches = false
        // `bouncesZoom` stays true, and the reason is a device finding
        // (2026-08-08, iPad Air 5): with the canvas sitting exactly at its zoom
        // floor — which is where every page opens — `false` killed pinch zoom
        // outright. Not stiff at the limit: dead, in either direction. The
        // price paid back is that a rubber-band can briefly present a scale
        // past the limit while the model reads the limit.
        scrollView.bouncesZoom = true
        scrollView.delegate = self
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scrollView)
        NSLayoutConstraint.activate([
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.topAnchor.constraint(equalTo: view.topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        pageView.backgroundColor = .clear
        scrollView.addSubview(pageView)

        // Finger navigates, Pencil writes. The simulator has no Pencil, so
        // there a finger writes and two fingers pan.
        let pencil = NSNumber(value: UITouch.TouchType.pencil.rawValue)
        let finger = NSNumber(value: UITouch.TouchType.direct.rawValue)
        let pointer = NSNumber(value: UITouch.TouchType.indirectPointer.rawValue)
        #if targetEnvironment(simulator)
        inputRecognizer.allowedTouchTypes = [pencil, finger]
        #else
        inputRecognizer.allowedTouchTypes = [pencil]
        #endif
        setPan()
        scrollView.panGestureRecognizer.maximumNumberOfTouches = 2
        inputRecognizer.delegate = self
        inputRecognizer.onTouches = { [weak self] phase, real, predicted in
            guard let self else { return }
            self.pencil(phase, real, predicted, by: self.inputRecognizer)
        }
        inputRecognizer.onEstimatesUpdated = { [weak self] touches in
            self?.forcesArrived(touches)
        }
        scrollView.addGestureRecognizer(inputRecognizer)

        laserFinger.allowedTouchTypes = [finger]
        laserFinger.isEnabled = false
        laserFinger.delegate = self
        laserFinger.onTouches = { [weak self] phase, real, _ in
            guard let self else { return }
            self.point(phase, real, by: self.laserFinger)
        }
        scrollView.addGestureRecognizer(laserFinger)

        hoverRecognizer.allowedTouchTypes = [pencil]
        hoverRecognizer.addTarget(self, action: #selector(hovered(_:)))
        scrollView.addGestureRecognizer(hoverRecognizer)

        // Allowed to recognize alongside the Pencil's own: a tap that is not
        // on a link must still reach the canvas, and a tap that is must not
        // have to win a race to be reported.
        pencilTap.allowedTouchTypes = [pencil]
        fingerTap.allowedTouchTypes = [finger, pointer]
        fingerDoubleTap.allowedTouchTypes = [finger, pointer]
        fingerDoubleTap.numberOfTapsRequired = 2
        imagePress.allowedTouchTypes = [finger]
        for recognizer in [pencilTap, fingerTap, fingerDoubleTap, imagePress] {
            recognizer.delegate = self
            scrollView.addGestureRecognizer(recognizer)
        }

        lassoLine.fillColor = nil
        lassoLine.lineCap = .round
        lassoLine.lineJoin = .round
        lassoLine.actions = ["path": NSNull(), "lineWidth": NSNull(), "lineDashPattern": NSNull(), "strokeColor": NSNull()]
        pressInk.fillColor = nil
        pressInk.lineCap = .round
        pressInk.lineJoin = .round
        pressInk.actions = ["path": NSNull(), "lineWidth": NSNull(), "strokeColor": NSNull(), "strokeStart": NSNull()]

        paint()
        apply(tool: tool)

        // Where the docked keyboard is, so a caret it would cover is lifted
        // clear of it. A frame change covers a keyboard floated or docked
        // while it is up, which neither show nor hide announces.
        let center = NotificationCenter.default
        for name in [UIResponder.keyboardWillChangeFrameNotification, UIResponder.keyboardWillHideNotification] {
            keyboardObservers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] notification in
                let hides = notification.name == UIResponder.keyboardWillHideNotification
                let frame = (notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?.cgRectValue
                let motion = CanvasMotion.Keyboard(notification.userInfo)
                MainActor.assumeIsolated {
                    self?.keyboardWillChange(to: hides ? nil : frame, motion: motion)
                }
            })
        }
    }

    /// The Pencil on the page or in the zoom window: one use at a time, and
    /// the recognizer it began in has it to its end.
    private func pencil(_ phase: InkInputRecognizer.Phase, _ real: [UITouch], _ predicted: [UITouch], by recognizer: InkInputRecognizer) {
        if isLaser { return point(phase, real, by: recognizer) }
        if phase == .began {
            guard !isToolInUse else { return }
            drivenBy = recognizer
            // Before its first point is read off the page.
            pencilLands(inZoomWindow: recognizer === closeUp?.input)
        }
        guard drivenBy === recognizer else { return }
        received(phase, real: real.map(sample), predicted: predicted.map(sample), pencil: real.first?.type == .pencil)
        guard phase == .ended || phase == .cancelled else { return }
        drivenBy = nil
        pencilLeft()
    }

    // MARK: The laser

    /// The laser is no use of a tool: nothing waits for it, it reports nothing
    /// and an undo knows nothing of it.
    private func point(_ phase: InkInputRecognizer.Phase, _ real: [UITouch], by recognizer: InkInputRecognizer) {
        if phase == .began {
            // The Pencil has the light from a finger, and no finger from it.
            guard isLaser, pointedBy == nil || pointedBy === laserFinger else { return }
            pointedBy = recognizer
            isAtCloseUp = closeUp != nil && recognizer === closeUp?.input
        }
        guard pointedBy === recognizer else { return }
        if recognizer !== laserFinger { notePencil(phase) }
        point(phase, at: real.map(sample))
        if phase == .ended || phase == .cancelled { pointedBy = nil }
    }

    /// What a test drives without a touch.
    func point(_ phase: InkInputRecognizer.Phase, at samples: [PenSample]) {
        guard case .laser(let color) = tool else { return }
        surface.renderer.pointLaser(at: samples.map { SIMD2($0.x, $0.y) }, drawing: true, color: color.premultiplied)
        if phase == .ended || phase == .cancelled { surface.renderer.liftLaser() }
    }

    /// Two fingers have the page, or another tool is in hand.
    private func dropLaser() {
        pointedBy = nil
        surface.renderer.liftLaser()
    }

    // MARK: - For an audience

    /// A view of this page for whoever it is presented to, until its `stop`.
    func openAudience(frames: Float) -> InkSurfaceView { Self.view(.audience(surface.renderer, frames: frames)) }

    /// One of them has gone.
    func dropAudience() { if surface.renderer.audienceCount == 0 { hasAudience = false } }

    /// Whether there is a picture of the page yet: before it, ink that tape
    /// hides would be seen.
    var hasPicture: Bool { geometry.isBoard ? hasBeenPictured : backdrop != nil }
    /// A board's composite has come, which a board with nothing on it has too.
    private var hasBeenPictured = false

    /// All there is on it, or nothing for a page with nothing.
    var content: CGRect {
        inSight.reduce(Ink(strokes: ink.strokes + beside.strokes).bounds) { $0.union(CGRect(x: 0, y: 0, width: 1, height: 1).applying($1.placement.affine)) }
    }

    /// Whether what is typed here is seen anywhere but in its box.
    var hasAudience = false {
        didSet { if hasAudience != oldValue { showTyped() } }
    }
    private var typedLater: Task<Void, Never>?

    /// The words in the open box for an audience, a few times a second at most
    /// and drawn away from the main thread; none once the box is closed and the
    /// page's picture has them.
    private func showTyped() {
        guard hasAudience, case .editing(_, let view) = phase else {
            guard closing.isEmpty || !hasAudience else { return }
            typedLater?.cancel()
            typedLater = nil
            return surface.renderer.setTyped(nil)
        }
        guard typedLater == nil else { return }
        let renderer = surface.renderer
        typedLater = Task { [weak self, weak view] in
            try? await Task.sleep(for: .milliseconds(100))
            guard let self, let view, !Task.isCancelled else { return }
            typedLater = nil
            let words = await TypedWords.drawn(view.committedLayer, toPage: (view.superview as? NotePaper)?.toPage ?? .identity, appearance: appearance)
            guard hasAudience, view.superview != nil else { return }
            renderer.setTyped(words)
        }
    }

    /// The Pencil comes down, here or in the zoom window. This, `received` and
    /// `pencilLeft` are what a test drives without one.
    func pencilLands(inZoomWindow: Bool) {
        isAtCloseUp = inZoomWindow && closeUp != nil
        // Written on in the zoom window, the page may still be coming clear
        // of it: nothing of the page is under the Pencil.
        if isAtCloseUp { owner.pageToolLands(pageID, inZoomWindow: true) } else { toolLands() }
        owner.pagePencilLands(pageID, inZoomWindow: isAtCloseUp)
    }

    func pencilLeft() {
        guard isAtCloseUp else { return }
        let stroke = wroteInCloseUp
        wroteInCloseUp = nil
        owner.pageZoomWindowUsed(pageID, wrote: stroke)
    }

    // MARK: - In the zoom window

    /// The zoom window's view of this page, answering the Pencil and a
    /// finger's taps there as the page does.
    func openCloseUp() -> CloseUpView {
        if let closeUp { return closeUp }
        let view = CloseUpView(surface: Self.view(.closeUp(surface.renderer)), page: geometry.rect)
        view.input.delegate = self
        view.input.isEnabled = inputRecognizer.isEnabled
        view.input.onTouches = { [weak self, weak view] phase, real, predicted in
            guard let self, let view else { return }
            self.pencil(phase, real, predicted, by: view.input)
        }
        view.input.onEstimatesUpdated = { [weak self] in self?.forcesArrived($0) }
        view.hover.addTarget(self, action: #selector(hovered(_:)))
        for tap in [view.pencilTap, view.fingerTap] {
            tap.addTarget(self, action: #selector(handleTap(_:)))
            tap.delegate = self
        }
        view.press.addTarget(self, action: #selector(handleImagePress(_:)))
        view.press.delegate = self
        closeUp = view
        closeUpFeel = PencilFeel(touches: view.floor, page: view.overlay)
        closeUpArrows = LiveArrows(on: view.overlay)
        return view
    }

    /// The zoom window is about to move or to go from under the Pencil, by a
    /// key or a window made smaller: what is being done in it ends here, as
    /// if the Pencil had lifted, so no point is read off a moving view.
    func liftFromCloseUp() {
        guard isAtCloseUp, isToolInUse else { return }
        received(.ended, real: [], pencil: true)
        drivenBy = nil
        pencilLeft()
    }

    /// The zoom window has gone, or shows another page. What was selected
    /// there is put down: its frame was drawn at the window's size.
    func closeCloseUp() {
        guard let view = closeUp else { return }
        liftFromCloseUp()
        if isShownInCloseUp { clearSelection() }
        isAtCloseUp = false
        drivenBy = nil
        closeUp = nil
        closeUpFeel = nil
        closeUpArrows = nil
        view.surface.stop()
        hideHoverDot()
        guard askedCloseUp != nil || closeUpHeld != nil else { return }
        askedCloseUp = nil
        closeUpHeld = nil
        owner.pageDidSettleCloseUp(pageID, nil)
    }

    /// The zoom window came to rest, or is about to go: the part of the page
    /// it asks to have drawn at its own pixels, past the composite's.
    func settleCloseUp(on part: CGRect) {
        guard let closeUp, !geometry.isBoard, let backdrop, !part.isEmpty else { return }
        let decision = SharpView.decide(
            visible: part, page: geometry, zoom: Double(closeUp.zoom),
            displayScale: Double(max(traitCollection.displayScale, 1)), compositeScale: Double(backdrop.width) / geometry.width,
            held: closeUpHeld, asked: askedCloseUp, margin: 0
        )
        guard case .ask(let view) = decision else { return }
        askedCloseUp = view
        owner.pageDidSettleCloseUp(pageID, view)
    }

    /// The recognizer of the page's own or of the zoom window's that is the
    /// same as `own`.
    private func isOne(_ recognizer: UIGestureRecognizer, of own: UIGestureRecognizer, _ enlarged: KeyPath<CloseUpView, some UIGestureRecognizer>) -> Bool {
        recognizer === own || closeUp.map { $0[keyPath: enlarged] === recognizer } ?? false
    }

    private func isPencilTap(_ recognizer: UIGestureRecognizer) -> Bool { isOne(recognizer, of: pencilTap, \.pencilTap) }
    private func isFingerTap(_ recognizer: UIGestureRecognizer) -> Bool { isOne(recognizer, of: fingerTap, \.fingerTap) }
    private func isPress(_ recognizer: UIGestureRecognizer) -> Bool { isOne(recognizer, of: imagePress, \.press) }
    private func isInput(_ recognizer: UIGestureRecognizer) -> Bool { isOne(recognizer, of: inputRecognizer, \.input) }

    /// Where `recognizer` is on the page, whichever view of it that was in.
    private func place(of recognizer: UIGestureRecognizer) -> CGPoint { recognizer.location(in: view(of: recognizer)) }

    private func view(of recognizer: UIGestureRecognizer) -> UIView { isInCloseUp(recognizer) ? closeUp?.overlay ?? pageView : pageView }

    private func isInCloseUp(_ recognizer: UIGestureRecognizer) -> Bool { closeUp.map { recognizer.view === $0.floor } ?? false }

    /// The selection's frame, and the screen points a page point has round
    /// it.
    private var selectionFrame: UIView? {
        switch phase {
        case .selected(_, let frame), .resizing(_, let frame): frame
        case .strokes(let frame): frame
        case .idle, .opening, .editing: nil
        }
    }

    private var isShownInCloseUp: Bool { selectionFrame.map { $0.superview === closeUp?.overlay && closeUp != nil } ?? false }
    private var selectionZoom: CGFloat { max(isShownInCloseUp ? closeUp?.zoom ?? 1 : scrollView.zoomScale, 0.01) }

    /// Finger navigates, Pencil writes; in a notebook open to read only the
    /// Pencil navigates too.
    private func setPan() {
        let pan = scrollView.panGestureRecognizer
        #if targetEnvironment(simulator)
        pan.minimumNumberOfTouches = isReading && !isLaser ? 1 : 2
        #else
        pan.allowedTouchTypes = CanvasTouches.navigating(isReading: isReading, isLaser: isLaser)
        // One finger points.
        pan.minimumNumberOfTouches = isLaser ? 2 : 1
        #endif
    }

    /// Open to read only, or to write again with the tool in hand. The editor
    /// asks for neither while a tool is in use.
    func setReading(_ isReading: Bool) {
        guard isReading != self.isReading else { return }
        self.isReading = isReading
        guard isViewLoaded else { return }
        setPan()
        apply(tool: tool)
    }

    /// The theme changed under it. Only colours change: an open session
    /// and a selection stay as they are, and no tool is applied.
    func apply(_ theme: Theme) {
        self.theme = theme
        if isViewLoaded { paint() }
    }

    /// The page turned light or dark under it, or took another paper's
    /// color. Only colours change: the
    /// paper, the kept ink drawn again in the new colours, an open box's
    /// words and a frame's paper. The ink is the same ink, so nothing is
    /// reported; a stroke under the Pencil keeps the colour it began in and
    /// lands in the new one with the next `setInk`. The backdrop is the
    /// notebook's, and its composite in the new appearance follows.
    func apply(_ appearance: PageAppearance, fill: RGBA8) {
        guard appearance != self.appearance || fill != self.fill else { return }
        self.fill = fill
        if appearance != self.appearance {
            self.appearance = appearance
            surface.renderer.setAppearance(appearance)
            drawInk(ink)
        }
        if isViewLoaded { paint() }
    }

    private func paint() {
        // A board has no edge to round or to draw.
        surface.renderer.setPage(
            geometry.rect,
            paper: Self.premultiplied(fill.uiColor),
            outline: geometry.isBoard ? .zero : Self.premultiplied(MacaronPage.outline(theme)),
            radius: geometry.isBoard ? 0 : MacaronPage.radius,
            lineWidth: geometry.isBoard ? 0 : MacaronPage.lineWidth,
            ground: boardGround.map { ($0, Self.premultiplied(appearance.markColor(of: $0.pattern).uiColor)) }
        )
        lassoLine.strokeColor = theme.accent.uiColor.cgColor
        switch phase {
        case .editing(_, let box):
            box.apply(theme)
            box.apply(appearance)
        case .selected(_, let frame): frame.apply(theme, appearance: appearance)
        case .strokes(let frame): frame.apply(theme)
        case .resizing(_, let frame): frame.apply(theme, appearance: appearance)
        case .idle, .opening: break
        }
    }

    static func premultiplied(_ color: UIColor) -> SIMD4<Float> {
        var (r, g, b, a): (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0)
        color.resolvedColor(with: UITraitCollection(userInterfaceStyle: .light)).getRed(&r, green: &g, blue: &b, alpha: &a)
        return SIMD4(Float(r * a), Float(g * a), Float(b * a), Float(a))
    }

    package override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        // A page the runtime places has no fit of its own to establish.
        guard !placedByOwner else {
            // Told its place before it had the size it is for, the scroll view
            // has pulled it back inside the page.
            if let placedOffset, scrollView.contentOffset != placedOffset { scrollView.contentOffset = placedOffset }
            showPage()
            return
        }
        let isFirst = zoomRange == nil
        let camera = camera, range = zoomRange
        establishZoomIfNeeded()
        centerPageInViewport()
        // The first layout rests the page at its fit, which is the top
        // leading corner of the range the insets allow: written, because the
        // scroll view does not move its offset when its insets change, and
        // an offset of zero would leave the top of the page under the chrome.
        if geometry.isBoard {
            // Only for a new viewport: a layout pass during a fling is not one.
            if zoomRange != range { scrollView.contentOffset = restingOffset(showing: camera.centre) }
        } else if isFirst, zoomRange != nil {
            scrollView.contentOffset = opensAt.map { restingOffset(showing: $0.centre) } ?? CGPoint(x: -scrollView.contentInset.left, y: -restingTop)
            opensAt = nil
        } else if zoomRange != range, hasRoom, let rest = fitRest {
            // In the room the zoom window or a card adds, UIKit would leave it
            // anywhere.
            scrollView.contentOffset = rest
        }
        showPage()
    }

    /// Tells the surface where the page is: the zoom, and the page's origin
    /// in the viewport, which the scroll view moves on every pan and zoom
    /// tick.
    ///
    /// While UIKit animates the page, the place is read from what is on the
    /// screen rather than from the model. A pinch released past the zoom
    /// floor or the ceiling springs back in a Core Animation animation: the
    /// model takes the final zoom and offset at once and no delegate call
    /// comes until the spring ends, a quarter of a second later. The page is
    /// drawn by Metal from what it was told, so read from the model it
    /// jumped to the end of the spring in one frame while the overlays above
    /// it sprang back over the empty place it left. `zoom(to:)` and
    /// `setZoomScale(_:animated:)` animate the same way.
    private func showPage() {
        guard isViewLoaded else { return }
        let place: PagePlace
        if isPageAnimating, let presented = presentedPlace() {
            place = presented
            followAnimation()
        } else {
            place = PagePlace(zoom: scrollView.zoomScale, origin: surface.convert(CGPoint.zero, from: pageView))
        }
        shown = place
        noteCamera()
        surface.show(zoom: place.zoom, offset: place.origin)
        positionSelectionBar()
        owner.pageDidMove(pageID)
    }

    /// The zoom and the page's origin in the surface, as last told to it.
    struct PagePlace: Equatable {
        var zoom: CGFloat
        var origin: CGPoint
    }

    /// What the surface was last told. Readable for the reason `canvases`
    /// is on the runtime.
    private(set) var shown = PagePlace(zoom: 1, origin: .zero)

    /// Whether UIKit has an animation in flight on the page or on the scroll
    /// view that moves it: a zoom springing back, or an animated zoom.
    private var isPageAnimating: Bool {
        pageView.layer.animationKeys()?.isEmpty == false || scrollView.layer.animationKeys()?.isEmpty == false
    }

    /// The page's place as Core Animation is drawing it this frame. Nil
    /// before anything has been committed to the screen, when the model is
    /// what is drawn.
    private func presentedPlace() -> PagePlace? {
        guard let page = pageView.layer.presentation(),
              let surfaceLayer = surface.layer.presentation()
        else { return nil }
        let origin = page.convert(CGPoint.zero, to: surfaceLayer)
        // Measured across what the page covers right of the origin.
        let width = geometry.rect.maxX
        let corner = page.convert(CGPoint(x: width, y: 0), to: surfaceLayer)
        let zoom = (corner.x - origin.x) / width
        guard zoom > 0, zoom.isFinite else { return nil }
        return PagePlace(zoom: zoom, origin: origin)
    }

    /// One display link, alive only while an animation moves the page, that
    /// tells the surface each frame where the animation has the page. It
    /// ends itself on the first frame with no animation left, after telling
    /// the surface the model's place, which is where the animation ended.
    /// Per frame and never per Pencil sample: a spring cannot run while the
    /// Pencil draws, because it starts when the fingers lift.
    private var animationFollower: CADisplayLink?

    private func followAnimation() {
        guard animationFollower == nil else { return }
        let link = CADisplayLink(target: AnimationFollower(self), selector: #selector(AnimationFollower.tick))
        link.add(to: .main, forMode: .common)
        animationFollower = link
    }

    fileprivate func followAnimationFrame() {
        if !isPageAnimating {
            animationFollower?.invalidate()
            animationFollower = nil
        }
        showPage()
        if !isPageAnimating, let rects = markAtRest {
            markAtRest = nil
            showMark(rects)
        }
    }

    private func stopFollowingAnimation() {
        animationFollower?.invalidate()
        animationFollower = nil
    }

    package func viewForZooming(in scrollView: UIScrollView) -> UIView? {
        pageView
    }

    package func scrollViewDidScroll(_ scrollView: UIScrollView) {
        scrolledLast = CACurrentMediaTime()
        showPage()
    }

    /// The inset that centres the page is restated as the zoom changes: it
    /// was set for the zoom the page opened at, so a page zoomed in kept the
    /// fit's margins and could be panned that far past its own edge onto the
    /// ground (in landscape, about 280 points each side), and a page zoomed
    /// back out after a rotation sat off centre until the next layout.
    package func scrollViewDidZoom(_ scrollView: UIScrollView) {
        if placedByOwner {
            showPage()
            updateSelectionZoom()
            return
        }
        if !isRestatingZoom, scrollView.minimumZoomScale > 0 {
            let ratio = scrollView.zoomScale / scrollView.minimumZoomScale
            toolbarSay = CanvasRoom.toolbarSay(toolbarSay, from: sayRatio, to: ratio)
            sayRatio = ratio
        }
        centerPageInViewport()
        showPage()
        updateSelectionZoom()
        if geometry.isBoard { owner.pageDidZoom(pageID, to: scrollView.zoomScale) }
    }

    private func updateSelectionZoom() {
        zoomFrame?.setZoom(scrollView.zoomScale)
        switch phase {
        case .selected(_, let frame): frame.setZoom(selectionZoom)
        case .strokes(let frame): frame.setZoom(selectionZoom)
        case .resizing(_, let frame): frame.setZoom(selectionZoom)
        case .idle, .opening, .editing: break
        }
    }

    /// The zoom window slid or was sized under a selection made in it.
    func closeUpMoved() {
        guard isShownInCloseUp else { return }
        updateSelectionZoom()
        positionSelectionBar()
    }

    // MARK: - Told, never asked

    /// A refreshed backdrop. Ink is untouched, at every zoom.
    func updateComposite(_ composite: Composite) {
        // A new picture with no detail is one the notebook drew with no
        // view of this canvas's in hand: the view is asked for again.
        let changed = composite.image !== backdrop
        if !changed, composite.detail == nil, let closeUp = composite.closeUp { return install(closeUp, over: composite) }
        if changed, composite.detail == nil { askedView = nil }
        if changed, composite.closeUp == nil { askedCloseUp = nil }
        backdrop = composite.image
        hasBeenPictured = true
        raised = composite.raised
        if changed || composite.detail != nil { detailView = composite.detail?.view }
        if changed || composite.closeUp != nil { closeUpHeld = composite.closeUp?.view }
        surface.renderer.setBackdrop(
            geometry.isBoard ? nil : composite.image, raised: composite.raised, detail: composite.detail, closeUp: composite.closeUp, over: composite.over,
            opacity: composite.opacity, discardMoving: changed
        )
        if changed, crossing != nil {
            crossing = nil
            drawInk(ink, hidden: inkAway)
        }
        if changed {
            landedMove = .identity
            clearArrows()
            requestMovingLayers()
        }
        settleView()
    }

    /// The zoom window's part of a picture the canvas has. It comes as someone
    /// writes, so it is made ready for the GPU away from the main thread.
    private func install(_ detail: CompositeDetail, over composite: Composite) {
        guard closeUp != nil else { return }
        let renderer = surface.renderer
        Task { [weak self] in
            let ready = await renderer.prepared(detail)
            guard let self, let ready, self.closeUp != nil, composite.image === self.backdrop else { return }
            self.closeUpHeld = detail.view
            renderer.setCloseUp(ready)
        }
    }

    func installMovingLayers(_ moving: [MovingLayers], answering request: UUID) {
        guard movingRequest == request else { return }
        surface.renderer.setMoving(moving)
        showMovingLayers()
        if heldMove != nil { showFollowers() }
        liftArrow()
    }

    /// Asked for as layers are selected, before a drag needs them, and again
    /// for every new picture of the page.
    private func requestMovingLayers() {
        let layers: [LayerID] = switch phase {
        case .selected(let layer, let frame): frame.isLocked ? [] : [layer]
        case .strokes(let frame): frame.layers
        case .resizing(let items, _): items.layers.map(\.id)
        case .idle, .opening, .editing: []
        }
        movingRequest = nil
        guard !layers.isEmpty else { return }
        let request = UUID()
        movingRequest = request
        owner.pageDidRequestMovingLayers(pageID, layers: layers, request: request)
    }

    /// A drag has the selection's layers `move` from where the notebook
    /// holds them.
    private func holdLayers(at move: CGAffineTransform) {
        heldMove = move
        showMovingLayers()
        showFollowers()
    }

    /// The drag ended, and the notebook took `move`, or nothing. The layers
    /// stay where they were let go until its picture has them there.
    private func landLayers(by move: CGAffineTransform?) {
        heldMove = nil
        if let move { landedMove = landedMove.concatenating(move) } else { clearArrows() }
        showMovingLayers()
    }

    private func showMovingLayers() {
        let move = landedMove.concatenating(heldMove ?? .identity)
        surface.renderer.moveLayers(by: move.isIdentity ? nil : move)
    }

    /// The zoom or the pan came to rest: past the composite's pixels, the
    /// part in view is asked for at the screen's, and at them or under, a
    /// detail goes (`SharpView`). Never per frame.
    private func settleView() {
        if geometry.isBoard, zoomRange != nil { owner.pageDidSettleCamera(pageID, camera) }
        guard isViewLoaded, let backdrop, zoomRange != nil || placedByOwner,
              scrollView.bounds.width > 0, scrollView.bounds.height > 0
        else { return }
        let visible = scrollView.convert(scrollView.bounds, to: pageView)
        let decision = SharpView.decide(
            visible: visible,
            page: geometry,
            zoom: Double(scrollView.zoomScale),
            displayScale: Double(max(traitCollection.displayScale, 1)),
            compositeScale: geometry.isBoard ? sharpness(in: visible) : Double(backdrop.width) / geometry.width,
            held: detailView, asked: askedView
        )
        switch decision {
        case .keep:
            break
        case .giveUp:
            askedView = nil
            detailView = nil
            surface.renderer.dropDetail()
            owner.pageDidSettleView(pageID, nil)
        case .ask(let view):
            askedView = view
            owner.pageDidSettleView(pageID, view)
        }
    }

    /// Pixels a point the coarsest picture in `visible` has that could show
    /// more. The rest of what is on a board is already as sharp as it is drawn
    /// (`Renderer.boardComposite`), so with none in sight there is nothing to
    /// draw again.
    private func sharpness(in visible: CGRect) -> Double {
        raised.lazy.filter { $0.isThinned && $0.rect.rect.intersects(visible) }
            .map { Double($0.image.width) / $0.rect.width }.min() ?? .infinity
    }

    /// The layer list the picture was rendered from, which is also what the
    /// selection is rebuilt against: a selected layer the list still names is
    /// restated at whatever placement the notebook now holds, and one the
    /// list no longer names takes the frame down with it. That is how a
    /// delete, an undo, and a restore all reach the frame — through the
    /// composite, with nothing else to keep in step.
    func setLayers(_ layers: [Layer], beside: Beside) {
        let previous = self.layers
        self.layers = layers
        self.beside = beside
        tapes.pictureArrived(layers)
        folds.pictureArrived(layers)
        if let awaitedCopies { selectCopies(awaitedCopies) }
        if case .strokes(let frame) = phase {
            frame.retain(layers: Set(layers.filter { !$0.locked }.map(\.id)))
            if frame.isEmpty, frame.outlineOnPage == nil { clearSelection() }
        }
        if case .resizing(let items, _) = phase {
            let known = items.layers
            let now = known.compactMap { layer in layers.first { $0.id == layer.id && !$0.locked } }
            if now != known { refit(ResizedSelection(strokes: items.strokes, layers: now)) }
        }
        guard case .selected(let selected, let frame) = phase else { return }
        let was = previous.first { $0.id == selected }
        // A note folded or opened is another shape under the frame. One that
        // has only now arrived was selected a moment ago.
        if let layer = layers.first(where: { $0.id == selected }), was == nil || layer.sticky?.isFolded == was?.sticky?.isFolded {
            frame.paper = layer.paperSize
            frame.drawn = layer.shape != nil || layer.arrow != nil ? layer : nil
            if layer.table != nil {
                frame.table = layer
                if let picked = frame.picked, !layer.holds(picked) { frame.picked = nil }
            }
            frame.adopt(layer.placement)
            frame.setLocked(layer.locked)
            // Unlocked in its frame, it can be worked on again.
            if was?.locked == true, !layer.locked, selectionBar == nil { showSelectionBar() }
            // Its buttons say what color it is and whether it is lifted.
            if let selectionBar, layer.tape != was?.tape || layer.sticky?.color != was?.sticky?.color || layer.table != was?.table, let offer = selectionOffer {
                selectionBar.fill(with: offer)
            }
            // A crop leaves it smaller under the bar.
            if selectionBar != nil, was?.placement != layer.placement { positionSelectionBar() }
            reportStyled()
        } else {
            clearSelection()
        }
    }

    /// The Pencil follows the tool, not the session: there is no window
    /// where the text tool is selected and the Pencil draws. Switching to a
    /// pen commits an open session first, so a stroke never lands under a
    /// live overlay.
    ///
    /// A use that is open keeps the tool it began with, and takes this one
    /// when it ends.
    func apply(tool: CanvasTool) {
        guard toolUse == .idle else {
            toolAwaitingStrokeEnd = tool
            return
        }
        self.tool = tool
        clearFoundMark()
        dropLaser()
        setPan()
        #if !targetEnvironment(simulator)
        laserFinger.isEnabled = isLaser
        #endif
        if isReading {
            commitTextEditing()
            clearSelection()
            setsPencil(isLaser)
            hideHoverDot()
            return
        }
        switch tool {
        case .laser:
            commitTextEditing()
            clearSelection()
            setsPencil(true)
        case .pen, .bucket, .eraser, .tape:
            commitTextEditing()
            clearSelection()
            setsPencil(true)
        case .lasso:
            // A selection belongs to the lasso, so lasso to lasso keeps it.
            commitTextEditing()
            setsPencil(true)
        case .text(let style, let alignment):
            clearSelection()
            setsPencil(false)
            if case .editing(_, let view) = phase {
                view.applyStyle(style, alignment: alignment)
            }
        }
        hideHoverDot()
    }

    /// Whether the Pencil draws, on the page and in the zoom window alike.
    private func setsPencil(_ draws: Bool) {
        inputRecognizer.isEnabled = draws
        closeUp?.input.isEnabled = draws
    }

    /// The omitting composite has landed; the overlay goes up over it.
    ///
    /// A begin the runtime cannot honour, because a tool switch or a retire
    /// raced the render, is answered with the value unchanged: the notebook's
    /// session closes the one way a session closes, and the picture regains
    /// the layer.
    func beginTextEditing(_ start: TextEditStart) {
        // Text that ran over from the page before was asked for there, so
        // this canvas was never told to wait for it.
        if start.caret != nil, case .idle = phase { phase = .opening }
        guard case .opening = phase else {
            owner.pageDidEndTextEditing(pageID, layer: start.layer, start.text)
            return
        }
        owner.pageTakesOver(pageID)
        let held: TextStyle = if case .text(let style, _) = tool { style } else { typing.style }
        let style = start.paper?.begins ?? held
        let view = TextEditingView(
            text: start.text, typing: style, theme: theme, appearance: appearance, geometry: geometry, paper: start.paper
        )
        if let paper = start.paper {
            let host = NotePaper(
                holding: view, size: CGSize(width: start.text.rect.width + 2 * StickyNote.margin, height: max(paper.height, 44)), toPage: paper.toPage
            )
            overlayView.addSubview(host)
            setOverlayScale(host)
            view.setZoom(scrollView.zoomScale * host.scale)
        } else {
            overlayView.addSubview(view)
            setOverlayScale(view)
            view.setZoom(scrollView.zoomScale)
        }
        // A border drag neither pans the page nor turns it. Turning the page
        // would retire this canvas and destroy the view mid-gesture.
        for pan in [scrollView.panGestureRecognizer, owner.pagingPanGestureRecognizer()].compactMap({ $0 }) {
            pan.require(toFail: view.leadingRecognizer)
            pan.require(toFail: view.trailingRecognizer)
        }
        phase = .editing(layer: start.layer, view: view)
        // Typing on past the keyboard's top, or a line added under it,
        // lifts the caret clear again.
        view.onCaretMove = { [weak self] in
            self?.liftCaret()
            self?.showTyped()
        }
        if let cell = start.paper?.cell { view.onStep = { [weak self] in self?.type(after: cell, by: $0, of: start.layer) } }
        putBar(over: view)
        if start.text.mode == .page || start.paper != nil { flow(view) }
        view.becomeFirstResponder()
        if let caret = start.caret {
            view.selectedRange = NSRange(location: min(caret, view.textStorage.length), length: 0)
        } else if let openedAt {
            view.putCaret(at: view.convert(openedAt, from: pageView), clearOf: start.text.mode == .page ? thingsOnPage(but: start.layer) : [])
        }
        openedAt = nil
        // With the keyboard already up, from the box before, no notification
        // comes to lift the caret of this one.
        liftCaret()
        showTyped()
        TNLog.event(.canvas, "text editing began on page \(pageID)")
    }

    /// The bar over the keyboard, for what `view` is typing.
    private func putBar(over view: TextEditingView) {
        let bar = TextBar(mode: view.mode, theme: theme, appearance: appearance, fonts: fonts, colors: typingColors) { [weak self, weak view] action in
            guard let self, let view else { return }
            view.perform(action)
            if action.isStyle, view.selectedRange.length == 0 { owner.pageDidChooseTextStyle(view.plainStyle, view.alignment) }
        } onPick: { [weak self, weak view] picker in
            guard let self, let view else { return }
            switch picker {
            case .link: askAddress(for: view)
            case .fonts, .colors: pick(picker, for: view)
            }
        }
        view.bar = bar
        view.onStyleChange = { [weak view, weak bar] in
            guard let view, let bar else { return }
            bar.show(view.shownStyle, kind: view.shownKind, alignment: view.alignment, appearance: view.appearance)
            bar.showLink(held: view.linkHeld != nil, canChange: view.linkRange != nil)
        }
        view.onStyleChange?()
    }

    /// The address of the words selected, or of the link or the word the
    /// caret is in, asked for beside them.
    private func askAddress(for view: TextEditingView) {
        view.settleCorrection()
        guard let range = view.linkRange else { return }
        let held = view.selectedRange
        owner.pageDidRequestAddress(pageID, held: view.linkHeld, at: view.place(of: range), in: view) { [weak self, weak view] address in
            guard let self, let view, isOpen(view), NSMaxRange(range) <= view.textStorage.length else { return }
            view.selectedRange = range
            view.perform(.link(address))
        } end: { [weak self, weak view] in
            guard let self, let view, isOpen(view) else { return }
            view.becomeFirstResponder()
            if NSMaxRange(held) <= view.textStorage.length { view.selectedRange = held }
        }
    }

    private func isOpen(_ view: TextEditingView) -> Bool {
        if case .editing(_, let open) = phase { open === view } else { false }
    }

    /// The app's fonts, or the system's color picker out of the box it is
    /// for. The keyboard goes while one is up and comes back after it, with
    /// the same words selected.
    private func pick(_ picker: TextBar.Picker, for view: TextEditingView) {
        view.settleCorrection()
        let held = view.selectedRange
        let choose: @MainActor (TextAction) -> Void = { [weak self, weak view] action in
            guard let self, let view, isOpen(view), NSMaxRange(held) <= view.textStorage.length else { return }
            view.selectedRange = held
            view.perform(action)
            if held.length == 0 { owner.pageDidChooseTextStyle(view.plainStyle, view.alignment) }
        }
        let end: @MainActor () -> Void = { [weak self, weak view] in
            guard let self, let view, isOpen(view) else { return }
            view.becomeFirstResponder()
            if NSMaxRange(held) <= view.textStorage.length { view.selectedRange = held }
        }
        if picker == .fonts {
            owner.pageDidRequestFonts(pageID, held: view.shownStyle.font, choose: { choose(.font($0)) }, end: end)
            return
        }
        let chooser = TextPicker(style: view.shownStyle, onAction: choose, onEnd: end)
        let caret = view.selectedTextRange.map { view.caretRect(for: $0.end) } ?? view.bounds
        textPicker = chooser
        present(chooser.controller(from: view, at: caret), animated: true)
    }

    // MARK: - Page text

    /// The page's own column moves what is beside it as it grows, and hands
    /// the next page what no longer fits.
    private func flow(_ view: TextEditingView) {
        view.onMakeRoom = { [weak self] y, distance in
            guard let self else { return nil }
            return owner.pageTextMadeRoom(pageID, below: Double(y), by: Double(distance)).map { CGFloat($0) }
        }
        view.onRunOver = { [weak self] rest, caret in
            guard let self else { return false }
            return owner.pageTextRanOver(pageID, rest, caret: caret)
        }
        // The caret went with the words, so this page's session is over.
        view.onLeave = { [weak self] in self?.commitTextEditing() }
    }

    /// The boxes of everything on the page but `layer`, which the page's
    /// text begins below when it is tapped below them.
    private func thingsOnPage(but layer: LayerID) -> [CGRect] {
        ink.strokes.map(\.bounds) + layers.filter { $0.id != layer }.map { CGRect(x: 0, y: 0, width: 1, height: 1).applying($0.placement.affine) }
    }

    /// The committed composite has landed; the inert overlay comes down. An
    /// end for a layer with no overlay coming down answers a begin instead:
    /// the notebook refused it because the tap landed on a rect a restore
    /// had already removed, or on a box an undo had relocked, and the
    /// session it never opened is over.
    func endTextEditing(layer: LayerID) {
        if closing[layer] == nil, case .opening = phase { phase = .idle }
        // The first of them, for cells of one table left one after another.
        if var views = closing[layer] {
            views.removeFirst().leave()
            closing[layer] = views.isEmpty ? nil : views
        }
        showTyped()
    }

    /// Typing's undo is the text view's own manager, which it supplies only
    /// while it is first responder. Resigned, `undoManager` walks the chain
    /// to the runtime's `FilteringUndoManager`, whose undo reports back up
    /// and would arrive here again; so a resigned view answers nothing, as
    /// `.opening` does with no view at all.
    func undoTyping() {
        if case .editing(_, let view) = phase, view.isFirstResponder { view.undoManager?.undo() }
    }

    func redoTyping() {
        if case .editing(_, let view) = phase, view.isFirstResponder { view.undoManager?.redo() }
    }

    /// Reports the draft whole and leaves the view up, inert, until the
    /// composite that has the text lands. State settles before the report
    /// leaves. With no box open, it does nothing. One still on its way is
    /// not wanted any more: the begin is answered as it lands.
    func commitTextEditing() {
        if case .opening = phase { phase = .idle }
        guard case .editing(let layer, let view) = phase else { return }
        view.resignFirstResponder()
        closing[layer, default: []].append(view)
        phase = .idle
        TNLog.event(.canvas, "text editing ended on page \(pageID)")
        owner.pageDidEndTextEditing(pageID, layer: layer, view.committedLayer)
        owner.pageWantsEditMenu(pageID)
    }

    #if DEBUG
    /// `ratio` times the fit, capped at the deepest zoom, centred on the
    /// first text box, or on the page if it has none: a pinch's end, without
    /// the pinch.
    func zoomForScreenshot(_ ratio: Double) {
        let zoom = min(scrollView.minimumZoomScale * CGFloat(ratio), scrollView.maximumZoomScale)
        let box = layers.lazy.compactMap { layer -> CGRect? in
            guard case .text(let text) = layer.payload else { return nil }
            return CGRect(x: text.rect.x, y: text.rect.y, width: text.rect.width, height: text.rect.height)
        }.first ?? geometry.rect
        let size = CGSize(width: scrollView.bounds.width / zoom, height: scrollView.bounds.height / zoom)
        scrollView.zoom(to: CGRect(x: box.midX - size.width / 2, y: box.midY - size.height / 2, width: size.width, height: size.height), animated: false)
        scrollViewDidEndZooming(scrollView, with: pageView, atScale: scrollView.zoomScale)
    }
    #endif

    /// Glyphs rasterize at the zoom, once per gesture, never per frame.
    ///
    /// Every view under the overlay takes the scale, not only its children:
    /// a text view draws its glyphs in views of its own, two and three
    /// levels down, which kept the screen's scale and went soft under zoom.
    private func setOverlayScale(_ view: UIView) {
        let zoom = if let closeUp, view.superview === closeUp.overlay { closeUp.zoom } else { scrollView.zoomScale }
        let scale = zoom * traitCollection.displayScale
        func apply(_ view: UIView) {
            view.contentScaleFactor = scale
            view.subviews.forEach(apply)
        }
        apply(view)
    }

    package func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) {
        switch phase {
        case .editing(_, let overlay):
            setOverlayScale(overlay)
            overlay.setZoom(scale)
        case .selected(_, let frame):
            setOverlayScale(frame)
            frame.setZoom(selectionZoom)
        case .strokes(let frame): frame.setZoom(selectionZoom)
        case .resizing(_, let frame): frame.setZoom(selectionZoom)
        case .idle, .opening: break
        }
        for overlay in closing.values.joined() { setOverlayScale(overlay.outermost) }
        settleView()
    }

    package func scrollViewWillBeginDragging(_ scrollView: UIScrollView) { fingersTookPage() }

    package func scrollViewWillBeginZooming(_ scrollView: UIScrollView, with view: UIView?) { fingersTookPage() }

    /// The page goes with the fingers, and a light one of them had goes out.
    func fingersTookPage() {
        clearFoundMark()
        if pointedBy === laserFinger { dropLaser() }
    }

    package func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if !decelerate { settleView() }
    }

    package func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        settleView()
    }

    /// UIKit's own scrolls, such as bringing a text box's caret into view.
    package func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
        settleView()
    }

    // MARK: - Keyboard

    /// The keyboard will be at `frame`, in the screen's coordinates, or
    /// gone. Only the docked keyboard counts, and it moves the page only to
    /// lift a caret it would cover; going, it gives the lift back.
    private func keyboardWillChange(to frame: CGRect?, motion: CanvasMotion.Keyboard) {
        guard isViewLoaded, let screen = view.window?.windowScene?.screen else { return }
        keyboardMotion = motion
        keyboardTop = CanvasRoom.dockedKeyboardTop(frame, screen: screen.bounds).map {
            view.convert(CGPoint(x: 0, y: $0), from: screen.coordinateSpace).y
        }
        if keyboardTop == nil {
            dropLift()
        } else {
            liftCaret()
        }
    }

    /// The open box's caret, if the docked keyboard would cover it or the
    /// chrome along the top is too close, is scrolled to a comfortable
    /// height: up or down, never sideways, on the keyboard's curve. Nothing
    /// else the keyboard does moves the page: an Ask question, a floating
    /// keyboard and a hardware one leave it where it is.
    private func liftCaret() {
        guard let keyboardTop, case .editing(_, let box) = phase, box.isFirstResponder,
              let caretAt = box.selectedTextRange?.end
        else { return }
        let caret = view.convert(box.caretRect(for: caretAt), from: box)
        let lift = CanvasRoom.caretLift(
            box: view.convert(box.bounds, from: box), caret: caret, top: clearArea.minY, keyboardTop: keyboardTop
        )
        guard abs(lift) > 0.5 else { return }
        if placedByOwner {
            // The strip moves, and every page with it.
            liftedOffsetY = (liftedOffsetY ?? 0) + lift
            owner.pageWantsLift(pageID, by: lift, motion: keyboardMotion)
            return
        }
        let target = scrollView.contentOffset.y + lift
        liftedOffsetY = target
        centerPageInViewport()
        let x = scrollView.contentOffset.x
        keyboardMotion.animate { [self] in scrollView.contentOffset = CGPoint(x: x, y: target) }
        showPage()
        settleView()
    }

    /// The keyboard went, or floated: the room the lift took is given back,
    /// and the page comes back inside its own range, as little as it must.
    private func dropLift() {
        guard liftedOffsetY != nil else { return }
        liftedOffsetY = nil
        if placedByOwner {
            owner.pageGivesBackLift(pageID, motion: keyboardMotion)
            return
        }
        centerPageInViewport()
        let back = (hasRoom ? fitRest : nil) ?? CanvasRoom.clamped(
            scrollView.contentOffset, content: scrollView.contentSize, bounds: scrollView.bounds.size, inset: scrollView.contentInset
        )
        if back != scrollView.contentOffset {
            keyboardMotion.animate { [self] in scrollView.contentOffset = back }
            showPage()
            settleView()
        }
        owner.pageCameDown(pageID)
    }

    /// The page in `view`'s coordinates, all of it, on the screen or off.
    func pageFrame(in view: UIView) -> CGRect { pageView.convert(pageView.bounds, to: view) }

    /// The page is about to be rotated. What is selected is let go: its
    /// outline is where things lay.
    func willRotate() { clearSelection() }

    /// The page's geometry changed under it: rotated, or given an asset's
    /// shape. Rare enough to be a full re-establish rather than an
    /// incremental one.
    func updateGeometry(_ geometry: PageGeometry) {
        guard geometry != self.geometry else { return }
        self.geometry = geometry
        let zoom = scrollView.zoomScale
        pageView.bounds = geometry.rect
        pageView.frame.origin = .zero
        scrollView.contentSize = CGSize(width: geometry.width * zoom, height: geometry.height * zoom)
        paint()
        // The overlay's frame is its rect in page space, which a geometry
        // change does not move.
        zoomRange = nil
        closeUp?.setPage(geometry.rect)
        view.setNeedsLayout()
    }

    /// An install, never an edit: the value is set and nothing is reported.
    /// A stroke selection keeps the strokes the new ink still has.
    /// The sequence of a push whose strokes this canvas already holds: the
    /// value is the same, so nothing is drawn again.
    func takeInkSeq(_ seq: InkSeq) {
        inkSeq = seq
    }

    func restoreInk(_ ink: Ink, seq: InkSeq, crossing: PlyCrossing? = nil) {
        TNPrecondition.require(
            !isStrokeInFlight,
            "ink was installed on page \(pageID) while a stroke was in flight "
                + "(undo is gated and gestures are skipped under a stroke; see EditorBinding)"
        )
        inkSeq = seq
        self.ink = ink
        if let crossing { self.crossing = crossing }
        drawInk(ink)
        guard !isEditingSelection else { return }
        // The card is about the ink as it was.
        if isWritingUp || straightened != nil {
            putWritingBack()
            owner.pageDidPutWritingAway(pageID, keeping: false)
        }
        if let crossing {
            // What was selected is on another ply now, or nowhere.
            clearSelection()
            setLayers(crossing.layers, beside: crossing.beside)
            return
        }
        switch phase {
        case .strokes(let frame):
            frame.retain(strokes: Set(ink.strokes.map(\.id)))
            if frame.isEmpty {
                if frame.outlineOnPage == nil || frame.fromCircle { clearSelection() } else { hideSelectionBar() }
            } else {
                selectionBar?.show(selectedColors.shown)
            }
        case .resizing(let items, _):
            refit(ResizedSelection(strokes: items.strokes.intersection(ink.strokes.map(\.id)), layers: items.layers))
        case .idle, .opening, .editing, .selected:
            break
        }
    }

    // MARK: - The one retire path

    /// Delivers the final ink report synchronously and records that it did.
    ///
    /// Refusable: while a stroke is in flight it answers `.deferred` and the
    /// owner retires it again when the stroke ends. Never interrupt a stroke.
    func retire() -> RetireOutcome {
        if isStrokeInFlight { return .deferred }
        guard !hasRetired else { return .retired }
        // The draft goes home before the ink does. A session still opening
        // has no draft; the begin that arrives later finds no canvas, and the
        // owner answers it.
        commitTextEditing()
        folds.drop()
        // A selection is not a value, so nothing is reported for it.
        clearSelection()
        clearFoundMark()
        phase = .idle
        for view in closing.values.joined() { view.leave() }
        closing.removeAll()
        for observer in keyboardObservers { NotificationCenter.default.removeObserver(observer) }
        keyboardObservers.removeAll()
        hoverLater?.cancel()
        stopFollowingAnimation()
        hasRetired = true
        inputRecognizer.onTouches = nil
        laserFinger.onTouches = nil
        typedLater?.cancel()
        closeUp?.input.onTouches = nil
        closeCloseUp()
        surface.stop()
        owner.pageDidRetire(pageID, finalInk: ink)
        return .retired
    }

    // MARK: - Zoom

    /// The zoom floor is this page's own fit scale, and the ceiling is the
    /// document's detail cap.
    ///
    /// Per page, not per document: a shared *scale* across pages of different
    /// sizes would mean turning the page changes how much of a page you can
    /// see.
    ///
    /// KNOWN DEFECT: a resize keeps the zoom's ratio to the fit but not the
    /// place. The offset is left where UIKit puts it, so a rotation of a
    /// zoomed page moves what is under the middle of the viewport: measured
    /// in the simulator (2026-12-18, iPad Pro 11-inch, Letter at 2.3 times
    /// fit), the page point at the centre moved 56 by 60 page points, about
    /// 140 screen points each way. Keeping the page point at the viewport's
    /// centre across the resize, within the range the new insets allow, is
    /// the fix.
    ///
    /// A board has no fit. Its floor is its own (`BoardCamera.minimumZoom`),
    /// and it opens, and stays through a resize, at its camera.
    private func establishZoomIfNeeded() {
        let bounds = scrollView.bounds.size
        guard bounds.width > 0, bounds.height > 0 else { return }
        let range = ZoomRange(bounds: bounds, insets: chromeInsets)
        guard range != zoomRange else { return }

        let fit = floor(in: bounds, insets: chromeInsets)

        // The scale the previous viewport was showing, carried across a resize
        // or a move of the chrome, so a Split View drag or a sidebar opening
        // does not also re-zoom the page.
        // The iPad turned with a pane at the side fits a page the pane found at
        // its fit: the zoom it kept was for the other way up.
        let turned = zoomRange.map { $0.bounds == CGSize(width: bounds.height, height: bounds.width) } == true
        let refits = turned && keptZoom != nil && keptZoom == scrollView.zoomScale
        let ratio = geometry.isBoard ? camera.zoom / fit
            : refits ? 1
            : zoomRange.map { scrollView.zoomScale / floor(in: $0.bounds, insets: $0.insets) } ?? opensAt?.ratio ?? 1

        let displayScale = Double(max(traitCollection.displayScale, 1))
        let ceiling = ZoomCap.maximumZoomScale(displayScale: displayScale)

        // A page so small that fitting it already exceeds the deepest zoom the
        // document allows would open above its own ceiling. `PageBounds.minEdge`
        // is derived so this cannot happen on a supported viewport; this is the
        // one place it could be observed failing.
        TNPrecondition.require(
            CGFloat(ceiling) >= fit,
            "page \(geometry.width)x\(geometry.height) fits at \(fit), past the zoom ceiling \(ceiling)"
        )

        isRestatingZoom = true
        setZoom(fit * ratio, fit: fit, ceiling: CGFloat(ceiling))
        isRestatingZoom = false
        sayRatio = scrollView.zoomScale / fit
        zoomRange = range
        if refits {
            keptZoom = nil
            toolbarSay = 1
            centerPageInViewport()
            if let fitRest { scrollView.contentOffset = fitRest }
        }
        settleView()
    }

    /// Where a page that is zoomed into is looked at, and nil at its fit, where
    /// a strip places it, and for a board, which has a camera.
    var sight: PageSight? {
        guard isViewLoaded, !geometry.isBoard, !placedByOwner, zoomRange != nil,
              !CanvasRoom.isAtFit(zoom: scrollView.zoomScale, fit: scrollView.minimumZoomScale) else { return nil }
        return PageSight(centre: pageView.convert(Self.middle(of: clearArea), from: view), ratio: scrollView.zoomScale / scrollView.minimumZoomScale)
    }

    /// Where it is first looked at, for one built again.
    var opensAt: PageSight?

    /// The zoom a pane at the side kept for a page it found at its fit, while
    /// nobody has zoomed since: the scroll view then has another.
    private var keptZoom: CGFloat?

    /// The zoom floor in a viewport: the page's fit, or a board's own.
    private func floor(in bounds: CGSize, insets: UIEdgeInsets) -> CGFloat {
        geometry.isBoard ? BoardCamera.minimumZoom : PageFit.scale(geometry, in: bounds, insets: insets)
    }

    /// The board looked at from `next`, moved there on `Motion.pane` if the
    /// person is to see it go. Reported as a pan's end is.
    func look(from next: BoardCamera, animated: Bool) {
        TNPrecondition.require(geometry.isBoard, "page \(pageID) was given a camera")
        guard isViewLoaded, zoomRange != nil else {
            camera = next
            return
        }
        stopScrolling()
        let move = { [self] in
            isRestatingZoom = true
            scrollView.zoomScale = min(max(next.zoom, scrollView.minimumZoomScale), scrollView.maximumZoomScale)
            isRestatingZoom = false
            centerPageInViewport()
            scrollView.contentOffset = restingOffset(showing: next.centre)
        }
        if animated, view.window != nil {
            CanvasMotion.animate(on: Motion.pane, move)
        } else {
            move()
        }
        showPage()
        scrollViewDidEndZooming(scrollView, with: pageView, atScale: scrollView.zoomScale)
    }

    /// `rect` brought to the middle, and the zoom let out as far as it takes
    /// to show all of it, unless it is all on the screen and clear of the
    /// chrome already.
    func reveal(_ rect: CGRect) {
        guard !rect.isNull, zoomRange != nil else { return }
        let clear = openArea.insetBy(dx: Self.revealMargin, dy: Self.revealMargin)
        guard !pageView.convert(clear, from: view).contains(rect) else { return }
        let zoom = min(scrollView.zoomScale, clear.width / max(rect.width, 1), clear.height / max(rect.height, 1))
        look(from: BoardCamera(centre: Self.onBoard(CGPoint(x: rect.midX, y: rect.midY)), zoom: max(zoom, BoardCamera.minimumZoom)), animated: true)
    }

    /// Everything on the board in the clear area with a margin round it, no larger than
    /// it was written; a board with none is looked at where it opened.
    func fitInk() {
        let bounds = layers.reduce(ink.bounds) { $0.union(CGRect(x: 0, y: 0, width: 1, height: 1).applying($1.placement.affine)) }
        guard !bounds.isNull, zoomRange != nil else { return look(from: .home, animated: true) }
        let clear = clearArea.insetBy(dx: Self.revealMargin, dy: Self.revealMargin)
        let zoom = min(1, clear.width / max(bounds.width, 1), clear.height / max(bounds.height, 1))
        look(from: BoardCamera(centre: Self.onBoard(CGPoint(x: bounds.midX, y: bounds.midY)), zoom: max(zoom, BoardCamera.minimumZoom)), animated: true)
    }

    /// A page out to its fit, on the pane's spring, as a pinch all the way
    /// out leaves it.
    func zoomToFit() {
        guard !geometry.isBoard, !placedByOwner, zoomRange != nil, !isStrokeInFlight,
              !CanvasRoom.isAtFit(zoom: scrollView.zoomScale, fit: scrollView.minimumZoomScale) else { return }
        stopScrolling()
        CanvasMotion.animate(on: Motion.pane) { [self] in
            scrollView.zoomScale = scrollView.minimumZoomScale
            scrollView.contentOffset = CGPoint(x: -scrollView.contentInset.left, y: -restingTop)
        }
        showPage()
        scrollViewDidEndZooming(scrollView, with: pageView, atScale: scrollView.zoomScale)
    }

    /// 100%, about what is in the middle.
    func showActualSize() {
        look(from: BoardCamera(centre: camera.centre, zoom: 1), animated: true)
    }

    /// From what is revealed to the edge of the clear area, in screen points.
    private static let revealMargin: CGFloat = 24

    /// The nearest point of a board to `point`.
    static func onBoard(_ point: CGPoint) -> CGPoint {
        let edge = BoardExtent.halfEdge
        return CGPoint(x: min(max(point.x, -edge), edge), y: min(max(point.y, -edge), edge))
    }

    /// The board took another ground.
    func setBoardGround(_ ground: BoardGround?) {
        guard ground != boardGround else { return }
        TNPrecondition.require((ground != nil) == geometry.isBoard, "a page has no ground of its own")
        boardGround = ground
        if isViewLoaded { paint() }
    }

    /// The Pencil comes down: whatever a finger left moving is at rest under
    /// it, or a line would be drawn as long as the page still had to go.
    func toolLands() {
        stopScrolling()
        if isBroughtClear, isPageAnimating, let seen = scrollView.layer.presentation()?.bounds.origin {
            pageView.layer.removeAllAnimations()
            scrollView.layer.removeAllAnimations()
            scrollView.contentOffset = seen
            showPage()
        }
        isBroughtClear = false
        owner.pageToolLands(pageID, inZoomWindow: false)
    }

    /// A fling stops where it is.
    private func stopScrolling() {
        if scrollView.isDecelerating { scrollView.setContentOffset(scrollView.contentOffset, animated: false) }
    }

    /// Keeps a board's camera in step with its scroll view: what a resize
    /// and the next opening come back to. Not while the viewport is another
    /// one than the zoom range was made for, when what is in the middle is
    /// not what the person left there.
    private func noteCamera() {
        guard geometry.isBoard, !isRestatingZoom, let zoomRange,
              zoomRange == ZoomRange(bounds: scrollView.bounds.size, insets: chromeInsets)
        else { return }
        camera = BoardCamera(
            centre: Self.onBoard(pageView.convert(Self.middle(of: clearArea), from: view)),
            zoom: min(max(scrollView.zoomScale, scrollView.minimumZoomScale), scrollView.maximumZoomScale)
        )
    }

    /// The zoom range set to run from `fit` to `ceiling`, and the zoom to
    /// `zoom` inside it. Order matters: the range must admit the new scale
    /// before it is set, or UIScrollView clamps it to the range still
    /// describing the old viewport.
    private func setZoom(_ zoom: CGFloat, fit: CGFloat, ceiling: CGFloat) {
        scrollView.minimumZoomScale = fit
        scrollView.maximumZoomScale = ceiling
        scrollView.zoomScale = min(max(zoom, fit), ceiling)
    }

    /// The chrome moved over this canvas: a sidebar opened or a pane
    /// docked, the toolbar was parked on another edge, the other layout was
    /// chosen. `insets` is all of it and `toolbar` the toolbar's share.
    ///
    /// A change of room, a pane or the bars, keeps the page point that was
    /// in the middle of the clear area in the middle of the new one, as far
    /// as the new insets let it, on the pane's spring, so the page arrives
    /// with the pane. A pane keeps the zoom, raised to the new fit if it fell
    /// below it: docking one slides the page by half its width. The bars
    /// changing re-fit a page at its fit.
    ///
    /// A toolbar's move alone changes the page only at the fit, where the
    /// page re-fits beside the toolbar in its new place, on the toolbar's own
    /// landing spring. Zoomed in, the page stays exactly where it was
    /// (`CanvasRoom`).
    func setChromeInsets(_ insets: UIEdgeInsets, toolbar: UIEdgeInsets = .zero, animated: Bool) {
        guard insets != chromeInsets || toolbar != toolbarInsets else { return }
        guard isViewLoaded, scrollView.bounds.width > 0, scrollView.bounds.height > 0, zoomRange != nil else {
            chromeInsets = insets
            toolbarInsets = toolbar
            if isViewLoaded { view.setNeedsLayout() }
            return
        }
        let room = insets.subtracting(toolbar), oldRoom = chromeInsets.subtracting(toolbarInsets)
        let roomChanged = room != oldRoom
        let paneMoved = room.left != oldRoom.left || room.right != oldRoom.right
        let oldFit = scrollView.minimumZoomScale
        let zoom = scrollView.zoomScale
        let recentres = roomChanged || CanvasRoom.isAtFit(zoom: zoom, fit: oldFit)
        let wasFitted = CanvasRoom.isAtFit(zoom: zoom, fit: oldFit) || keptZoom == zoom
        let held = pageView.convert(Self.middle(of: clearArea), from: view)
        let offset = scrollView.contentOffset
        let move = { [self] in
            chromeInsets = insets
            toolbarInsets = toolbar
            let bounds = scrollView.bounds.size
            let fit = floor(in: bounds, insets: insets)
            let next = CanvasRoom.zoom(zoom, oldFit: oldFit, newFit: fit, paneMoved: paneMoved)
            isRestatingZoom = true
            setZoom(next, fit: fit, ceiling: scrollView.maximumZoomScale)
            isRestatingZoom = false
            sayRatio = scrollView.zoomScale / fit
            let isAtFit = CanvasRoom.isAtFit(zoom: scrollView.zoomScale, fit: fit)
            keptZoom = wasFitted && !isAtFit ? scrollView.zoomScale : nil
            if isAtFit { toolbarSay = 1 }
            zoomRange = ZoomRange(bounds: bounds, insets: insets)
            centerPageInViewport()
            scrollView.contentOffset = recentres
                ? (hasRoom ? fitRest : nil) ?? restingOffset(showing: held)
                : CanvasRoom.clamped(offset, content: scrollView.contentSize, bounds: bounds, inset: scrollView.contentInset)
        }
        if animated {
            // On the spring of what moved the chrome, so the page arrives
            // with it: the pane's for a pane or a sidebar, the toolbar's
            // landing for the toolbar.
            CanvasMotion.animate(on: roomChanged ? Motion.pane : Motion.land, move)
        } else {
            move()
        }
        showPage()
        settleView()
    }

    /// The part of the viewport the chrome leaves clear, in this view's
    /// coordinates.
    private var clearArea: CGRect {
        PageFit.clear(scrollView.bounds.size, insets: chromeInsets)
    }

    /// How much of the page's foot the zoom window covers, from the bottom
    /// edge, and what a card covers from the top edge or the bottom one, as
    /// last told; 0 while they are away. They move no page: the page may be
    /// scrolled clear of them, and what comes up over the page keeps to the
    /// rest.
    private var windowRoom: CGFloat = 0
    private var cardCover = UIEdgeInsets.zero
    var footRoom: CGFloat { max(windowRoom, cardCover.bottom) }
    var headRoom: CGFloat { cardCover.top }
    private var hasRoom: Bool { footRoom > 0 || headRoom > 0 }

    func setRoom(window: CGFloat, card: UIEdgeInsets, animated: Bool) {
        guard window != windowRoom || card != cardCover else { return }
        windowRoom = window
        cardCover = card
        guard isViewLoaded else { return }
        let movesPage = !placedByOwner && zoomRange != nil
        let move = { [self] in
            if movesPage {
                centerPageInViewport()
                let kept = CanvasRoom.clamped(
                    scrollView.contentOffset, content: scrollView.contentSize, bounds: scrollView.bounds.size, inset: scrollView.contentInset
                )
                if kept != scrollView.contentOffset {
                    scrollView.contentOffset = kept
                    isBroughtClear = animated
                }
            }
            // Which keeps clear of them too.
            positionSelectionBar()
        }
        if animated { CanvasMotion.animate(on: Motion.pane, move) } else { move() }
        guard movesPage else { return }
        showPage()
        settleView()
    }

    /// Whether a hand is on the page, or has only just left it.
    var isUnderHand: Bool {
        if isStrokeInFlight || isHandNear || scrollView.isDragging || scrollView.isDecelerating || scrollView.isZooming { return true }
        return switch phase {
        case .selected(_, let frame), .resizing(_, let frame): frame.isDragging
        case .strokes(let frame): frame.isDragging
        case .idle, .opening, .editing: false
        }
    }

    /// Where a page at its fit rests, the zoom window or a card over it or
    /// not: the top leading corner of the range the chrome allows. Nil for one
    /// that is zoomed, for a board, and while the keyboard holds the page up.
    private var fitRest: CGPoint? {
        guard !geometry.isBoard, liftedOffsetY == nil,
              CanvasRoom.isAtFit(zoom: scrollView.zoomScale, fit: scrollView.minimumZoomScale) else { return nil }
        return CGPoint(x: -scrollView.contentInset.left, y: -restingTop)
    }

    /// The top inset without the room a card at the head adds, which nothing
    /// rests in by itself.
    private var restingTop: CGFloat = 0

    /// `rect` of the page brought clear of the chrome and of the zoom window.
    /// One that `goesOn` down the page goes well up the screen where the page
    /// has to move, so that it need not again for every line. For one that
    /// does not, a page at its fit goes back to its rest, and from there only
    /// as far as shows all of `rect`. A page the runtime places is moved by
    /// the runtime.
    func bringClear(_ rect: CGRect, goesOn: Bool, animated: Bool) {
        guard isViewLoaded, !placedByOwner, zoomRange != nil, goesOn || liftedOffsetY == nil else { return }
        let now = scrollView.contentOffset, from = goesOn ? now : fitRest ?? now
        let there = view.convert(rect, from: pageView).offsetBy(dx: now.x - from.x, dy: now.y - from.y)
        let shift = CanvasRoom.shift(bringing: there, into: openArea, goesOn: goesOn) ?? .zero
        guard shift != .zero || hypot(from.x - now.x, from.y - now.y) > 0.5 else { return }
        stopScrolling()
        let to = CanvasRoom.clamped(
            CGPoint(x: from.x + shift.dx, y: from.y + shift.dy),
            content: scrollView.contentSize, bounds: scrollView.bounds.size, inset: scrollView.contentInset
        )
        guard to != scrollView.contentOffset else { return }
        if animated, view.window != nil {
            isBroughtClear = true
            CanvasMotion.animate(on: Motion.pane) { self.scrollView.contentOffset = to }
        } else {
            scrollView.contentOffset = to
        }
        showPage()
        settleView()
    }

    /// Whether the page's last move was that one, which a Pencil that lands
    /// on the page itself stops where it is seen to be.
    private var isBroughtClear = false

    /// The clear area less what the zoom window and a card cover.
    private var openArea: CGRect {
        CanvasRoom.open(scrollView.bounds.size, insets: chromeInsets, foot: footRoom, head: headRoom)
    }

    private static func middle(of rect: CGRect) -> CGPoint {
        CGPoint(x: rect.midX, y: rect.midY)
    }

    /// The offset that puts `point`, in page space, in the middle of the
    /// clear area, kept inside the range the content and its insets allow.
    private func restingOffset(showing point: CGPoint) -> CGPoint {
        let zoom = scrollView.zoomScale
        let middle = Self.middle(of: clearArea)
        let inset = scrollView.contentInset
        let size = scrollView.contentSize
        let bounds = scrollView.bounds.size
        func within(_ value: CGFloat, lead: CGFloat, trail: CGFloat, content: CGFloat, viewport: CGFloat) -> CGFloat {
            let low = -lead
            let high = max(low, content + trail - viewport)
            return min(max(value, low), high)
        }
        return CGPoint(
            x: within((point.x - geometry.rect.minX) * zoom - middle.x, lead: inset.left, trail: inset.right, content: size.width, viewport: bounds.width),
            y: within((point.y - geometry.rect.minY) * zoom - middle.y, lead: inset.top, trail: inset.bottom, content: size.height, viewport: bounds.height)
        )
    }

    /// The zoom: screen points per page point.
    var zoomScale: CGFloat { scrollView.zoomScale }

    // MARK: - Placed by the runtime

    /// The runtime places the page from now on, or stops. Placed, the
    /// page's own scroll view takes no pan and no pinch, which go to the
    /// strip around it, and nothing here moves the page: not a fit, not the
    /// chrome, not a caret, which asks the runtime instead. Given back, the
    /// page is fitted in its slot again, as a page that has just been built
    /// is.
    func setPlacedByOwner(_ placed: Bool) {
        guard placed != placedByOwner else { return }
        placedByOwner = placed
        (scrollView as? PageScrollView)?.isPlacedFromOutside = placed
        scrollView.isScrollEnabled = !placed
        scrollView.pinchGestureRecognizer?.isEnabled = !placed
        // A lift the keyboard holds belongs to whoever moved the page.
        liftedOffsetY = nil
        zoomRange = nil
        placedOffset = nil
        toolbarSay = 1
        sayRatio = 1
        if placed {
            scrollView.contentInset = .zero
        }
        if isViewLoaded { view.setNeedsLayout() }
    }

    func setRoomPastEnd(_ enabled: Bool) {
        guard hasRoomPastEnd != enabled else { return }
        hasRoomPastEnd = enabled
        if isViewLoaded, !placedByOwner { centerPageInViewport() }
    }

    func canTurnPage(_ direction: PageScrolling.Direction, movingBy travel: CGFloat) -> Bool {
        let view = scrollView
        guard hasRoom || !CanvasRoom.isAtFit(zoom: view.zoomScale, fit: view.minimumZoomScale) else { return true }
        let inset = view.contentInset
        let leading = direction == .horizontal ? inset.left : inset.top
        let trailing = direction == .horizontal ? inset.right : inset.bottom
        let low = -leading
        let high = max(low, direction.along(view.contentSize) + trailing - direction.along(view.bounds.size))
        return CanvasRoom.canLeavePage(from: direction.along(view.contentOffset), toward: travel, within: low...high)
    }

    /// Where the runtime has the page: `zoom` screen points per page point,
    /// its origin at `origin` in this canvas's view. Per frame of a strip's
    /// scroll or zoom, and never per Pencil sample. The surface is told the
    /// same frame.
    func place(zoom: CGFloat, origin: CGPoint) {
        guard placedByOwner, zoom > 0, zoom.isFinite else { return }
        if scrollView.zoomScale != zoom {
            isRestatingZoom = true
            // The range admits the zoom before it is set, or the scroll
            // view clamps it to the one it had.
            scrollView.minimumZoomScale = min(zoom, scrollView.minimumZoomScale)
            scrollView.maximumZoomScale = max(zoom, scrollView.maximumZoomScale)
            scrollView.zoomScale = zoom
            scrollView.minimumZoomScale = zoom
            scrollView.maximumZoomScale = zoom
            isRestatingZoom = false
        }
        // The page sits at the content's origin, so the offset that shows
        // it at `origin` is the origin turned round. Written whatever the
        // insets: nothing scrolls this view but this.
        let offset = CGPoint(x: -origin.x, y: -origin.y)
        if scrollView.contentOffset != offset { scrollView.contentOffset = offset }
        placedOffset = scrollView.contentOffset
        showPage()
    }

    /// Where that has the scroll view, as it rounded it.
    private var placedOffset: CGPoint?

    /// The strip came to rest: what a zoom's or a pan's end does here, the
    /// overlays drawn at the zoom and the part in view asked for sharper.
    func placementSettled() {
        guard placedByOwner, isViewLoaded else { return }
        scrollViewDidEndZooming(scrollView, with: pageView, atScale: scrollView.zoomScale)
    }

    /// Keeps the page centred in the clear area once it is smaller than it,
    /// heeding the toolbar only near the fit, and lets each edge of a larger
    /// page be scrolled clear of the chrome (`CanvasRoom.contentInset`).
    ///
    /// `contentInset` is the mechanism rather than a content transform, because
    /// it moves only where the scroll view may rest, leaving content
    /// coordinates — and therefore page space, the backdrop, and every layer
    /// rect — alone. The chrome's share of it is placement and nothing else:
    /// the scroll view still runs under the chrome to every edge.
    private func centerPageInViewport() {
        let content = scrollView.contentSize
        let bounds = scrollView.bounds.size
        guard bounds.width > 0, bounds.height > 0 else { return }
        var inset = CanvasRoom.contentInset(
            content: content, bounds: bounds, insets: chromeInsets, toolbar: toolbarInsets, weight: toolbarSay
        )
        if hasRoomPastEnd, !CanvasRoom.isAtFit(zoom: scrollView.zoomScale, fit: scrollView.minimumZoomScale) {
            inset.bottom = max(inset.bottom, CanvasRoom.roomPastEnd(viewport: bounds, clear: PageFit.clear(bounds, insets: chromeInsets)))
        }
        restingTop = inset.top
        inset.bottom = max(inset.bottom, footRoom)
        inset.top = max(inset.top, headRoom)
        // A caret lifted clear of the keyboard keeps the room it was lifted
        // into while the keyboard is up.
        if let lifted = liftedOffsetY {
            inset.top = max(inset.top, -lifted)
            inset.bottom = max(inset.bottom, lifted + bounds.height - content.height)
        }
        guard scrollView.contentInset != inset else { return }
        scrollView.contentInset = inset
    }

    // MARK: - Taps

    private lazy var pencilTap = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
    private lazy var fingerTap = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
    private lazy var fingerDoubleTap = UITapGestureRecognizer(target: self, action: #selector(handleDoubleTap(_:)))
    private lazy var imagePress = UILongPressGestureRecognizer(target: self, action: #selector(handleImagePress(_:)))

    @objc private func handleTap(_ recognizer: UITapGestureRecognizer) {
        guard recognizer.state == .ended else { return }
        isAtCloseUp = isInCloseUp(recognizer)
        tapped(at: place(of: recognizer), withFinger: isFingerTap(recognizer))
    }

    /// Beside the single tap, which never waits for it.
    @objc private func handleDoubleTap(_ recognizer: UITapGestureRecognizer) {
        guard recognizer.state == .ended else { return }
        isAtCloseUp = false
        doubleTapped(at: recognizer.location(in: pageView))
    }

    @objc private func handleImagePress(_ recognizer: UILongPressGestureRecognizer) {
        guard recognizer.state == .began else { return }
        isAtCloseUp = isInCloseUp(recognizer)
        pressImage(at: place(of: recognizer))
    }

    /// A tap in page space. With the text tool a text rect is edited and
    /// paper gets a box, either one after the open session commits; with the
    /// lasso an object is selected; with a pen or an eraser a link is
    /// activated.
    ///
    /// An unlocked image also answers a finger tap while drawing. A Pencil
    /// writing over an image leaves the image alone.
    ///
    /// With paint bucket a finger fills, but for a tap that puts something
    /// away: a line drawn on a picture or round a link is there to be filled.
    /// The Pencil's own tap has reached the page by then (`toolBegan`).
    func tapped(at pagePoint: CGPoint, withFinger: Bool = false) {
        clearFoundMark()
        owner.pageTakesOver(pageID)
        owner.pageWantsEditMenu(pageID)
        if isReading, !isLaser { return readTap(at: pagePoint) }
        if takesOverlayDown() { return }
        let isPalm = withFinger && pencilIsNear
        // A finger does with the laser in hand what it does on a page open to
        // read; the Pencil's tap is a point of light.
        if isLaser {
            if withFinger, !isPalm { readTap(at: pagePoint) }
            return
        }
        // The Pencil opens one too, with a tool that does not mark.
        if withFinger ? !isPalm : !tool.marks, let note = foldedNote(at: pagePoint) {
            commitTextEditing()
            self.open(note)
            return
        }
        // From one cell to the next, whichever tool the typing began with.
        if case .editing(let layer, _) = phase, layers.contains(where: { $0.id == layer && $0.table != nil }),
           case .cell(layer, _)? = Self.textHit(at: pagePoint, layers: layers) {
            openText(at: pagePoint, typing: typing)
            return
        }
        switch tool {
        case .text(let style, let alignment):
            // A press picked something up: the tap puts it down.
            if case .selected = phase {
                clearSelection()
                return
            }
            // Nothing is typed under a strip that is down, by the Pencil
            // either, whose tap is all it does with this tool.
            if let strip = strip(at: pagePoint), !isLifted(strip) || Self.textHit(at: pagePoint, layers: layers)?.isEdit != true {
                if case .editing = phase { commitTextEditing() }
                if !isPalm { flip(strip) }
                return
            }
            if tick(at: pagePoint) { return }
            openText(at: pagePoint, typing: TextTyping(style: style, alignment: alignment, mode: typing.mode))
        case .lasso:
            // Typing on a note that began from its toolbar ends with a tap away.
            if case .editing = phase {
                commitTextEditing()
                return
            }
            // A link in the paper is under everything the lasso can take.
            if withFinger, !isPalm, case .idle = phase, Self.topmost(at: pagePoint, layers: inSight) == nil, let link = pdfLink(at: pagePoint) {
                touched(link, .tap)
                return
            }
            // There is nothing in a circle for a tap to take.
            if !isPalm, case .idle = phase, let task = task(at: pagePoint) {
                owner.pageDidRequestTick(pageID, task: task)
                return
            }
            selectObject(at: pagePoint)
        case .bucket(let color):
            switch phase {
            case .editing: commitTextEditing()
            case .selected, .strokes, .resizing: clearSelection()
            case .idle, .opening:
                guard withFinger, !isPalm, toolUse == .idle else { return }
                pressBucket(color, at: geometry.isBoard ? Self.onBoard(pagePoint) : pagePoint)
                bucketTaps.lift()
                finishToolUse()
            }
        case .pen, .eraser, .tape:
            // A task written on a photo has its circle over the photo.
            if withFinger, isPalm || task(at: pagePoint) == nil, let image = image(at: pagePoint), !image.locked {
                select(image)
                return
            }
            switch phase {
            case .strokes, .resizing:
                // A tap off the selection circle to select made takes it
                // down, as a tap off the lasso's does.
                clearSelection()
                return
            case .editing:
                // Typing that began with a double tap ends with a tap away,
                // and the pen is still in hand.
                commitTextEditing()
                return
            case .idle, .opening, .selected:
                break
            }
            if withFinger, case .selected = phase { clearSelection() }
            // Never the Pencil's, which writes there, and with the tape has
            // done it by now (`toolEnded`).
            if withFinger, !isPalm, let strip = strip(at: pagePoint) {
                flip(strip)
                return
            }
            if withFinger, !isPalm, tick(at: pagePoint) { return }
            // Never the Pencil's: a dot over a linked word is a dot. Nor the
            // hand's that is writing.
            if withFinger, !isPalm, let link = typedLink(at: pagePoint) ?? pdfLink(at: pagePoint) {
                touched(link, .tap)
                return
            }
            if let hit = self.link(at: pagePoint) {
                TNLog.event(.canvas, "link activated on page \(pageID)")
                owner.pageDidActivateLink(pageID, layer: hit)
            } else if withFinger, !isPalm, let thing = Self.topmost(at: pagePoint, layers: layers, reach: lineReach), !thing.locked,
                      thing.holdsInk || thing.arrow != nil || thing.shape != nil && !thing.isSeenThrough(at: pagePoint, reach: lineReach) {
                select(thing)
            }
        case .laser:
            break
        }
    }

    /// A tap in a notebook open to read only, a finger's or the Pencil's: a
    /// strip of tape is lifted or put back, which is how a page is looked at
    /// and changes nothing, a link opens, and anything else is only looked at.
    /// A folded note stays folded, since that is kept.
    private func readTap(at pagePoint: CGPoint) {
        if let strip = strip(at: pagePoint) {
            flip(strip)
        } else if let link = typedLink(at: pagePoint) ?? pdfLink(at: pagePoint) {
            touched(link, .tap)
        } else if let hit = self.link(at: pagePoint) {
            owner.pageDidActivateLink(pageID, layer: hit)
        }
    }

    /// A finger's double tap with a pen or an eraser in hand types there. On
    /// a picture or a link the first tap already did something.
    func doubleTapped(at pagePoint: CGPoint) {
        if isReading || isLaser {
            if doubleTap == .fitPage, !hasLink(at: pagePoint), strip(at: pagePoint) == nil { owner.pageDidRequestFit(pageID) }
            return
        }
        switch tool {
        case .pen, .eraser, .tape: break
        case .bucket, .lasso, .text, .laser: return
        }
        guard case .idle = phase, !isStrokeInFlight, image(at: pagePoint) == nil, strip(at: pagePoint) == nil, link(at: pagePoint) == nil,
              !tickIsAt(pagePoint), typedLink(at: pagePoint) == nil, pdfLink(at: pagePoint) == nil else { return }
        switch doubleTap {
        case .typeHere:
            // Nothing is typed on a board.
            if !geometry.isBoard { openText(at: pagePoint, typing: typing) }
        case .fitPage: owner.pageDidRequestFit(pageID)
        case .nothing: break
        }
    }

    /// The text at `pagePoint`, or a new one there, after the open one is
    /// committed.
    private func openText(at pagePoint: CGPoint, typing: TextTyping) {
        // One is on its way already, and a second would be asked for in a
        // page whose box is open.
        if case .opening = phase { return }
        guard let hit = Self.textHit(at: pagePoint, layers: layers) else { return }
        commitTextEditing()
        phase = .opening
        openedAt = pagePoint
        switch hit {
        case .edit(let layer): owner.pageDidRequestTextEdit(pageID, layer: layer)
        case .cell(let layer, let cell): owner.pageDidRequestCell(pageID, layer: layer, cell)
        case .create(let point): owner.pageDidRequestTextBox(pageID, at: point, typing: typing)
        }
    }

    // MARK: Links

    /// The links in the PDFs on this page, as the runtime was told them.
    var links = PageLinks.none

    /// How far a fingertip may miss a link in a PDF, in screen points.
    private static let linkReach: CGFloat = 8
    /// How long after the Pencil lifts a touch is still taken for the hand
    /// that holds it.
    private static let palmLinger: CFTimeInterval = 0.5
    private var pencilIsDown = false
    private var pencilLifted: CFTimeInterval = -.infinity

    /// When the finger on the page came down: a hand that landed with the
    /// Pencil and lifts long after it is still that hand. Now, for one that
    /// was not seen to.
    var fingerLanded: CFTimeInterval?

    /// Whether the Pencil is on the page, or was when this finger came down
    /// or since, or had just left it. A link opened by a palm would take the
    /// page from under someone writing.
    private var pencilIsNear: Bool { pencilIsDown || (fingerLanded ?? CACurrentMediaTime()) - pencilLifted < Self.palmLinger }

    /// The same for a hand that comes down now.
    var isHandNear: Bool { pencilIsDown || CACurrentMediaTime() - pencilLifted < Self.palmLinger }

    private func notePencil(_ phase: InkInputRecognizer.Phase) {
        switch phase {
        case .began: pencilIsDown = true
        case .moved: break
        case .ended, .cancelled:
            pencilIsDown = false
            pencilLifted = CACurrentMediaTime()
        }
    }

    private func touched(_ link: TouchedLink, _ touch: LinkTouch) {
        TNLog.event(.canvas, "a link was touched on page \(pageID)")
        owner.pageDidTouchLink(pageID, link, touch, in: handView)
    }

    /// The linked words at `point`, their frame on the page.
    private func typedLink(at point: CGPoint) -> TouchedLink? {
        guard let layer = Self.topmost(at: point, layers: inSight), let words = layer.passage(at: point),
              let found = TextTypesetting.link(at: point.applying(words.toPage.inverted()), in: words.text, of: layer.id, cell: words.cell) else { return nil }
        return TouchedLink(target: .address(found.address), origin: .words(found.words), frame: found.frame.applying(words.toPage))
    }

    /// The link of a PDF at `point`, its frame on the page. The topmost
    /// layer there has it if it is a clipping, and hides the paper's if it is
    /// anything else.
    func pdfLink(at point: CGPoint) -> TouchedLink? {
        guard !links.links.isEmpty else { return nil }
        let place: PDFPlace, placement: PageSpaceTransform
        if let layer = Self.topmost(at: point, layers: inSight) {
            guard case .pdf(let clipping) = layer.payload else { return nil }
            place = PDFPlace(asset: clipping.asset, page: clipping.sourcePageIndex)
            placement = layer.placement
        } else {
            guard let paper = links.paper else { return nil }
            place = paper
            placement = geometry.paperPlacement
        }
        guard let own = links.links[place], !own.isEmpty, let inverse = placement.inverted else { return nil }
        let at = inverse.apply(x: point.x, y: point.y), size = placement.unitExtents
        let reach = Self.linkReach / handZoom
        guard let hit = own.link(at: CGPoint(x: at.x, y: at.y), within: CGSize(width: reach / size.width, height: reach / size.height)) else { return nil }
        return TouchedLink(target: hit.link.target, origin: .pdf(place, area: hit.area), frame: hit.area.applying(placement.affine))
    }

    private func hasLink(at point: CGPoint) -> Bool {
        typedLink(at: point) != nil || pdfLink(at: point) != nil || link(at: point) != nil
    }

    private func tickHit(at point: CGPoint) -> (layer: LayerID, cell: TableCell?, paragraph: Int)? {
        guard let layer = Self.topmost(at: CGPoint(x: point.x + 8, y: point.y), layers: layers) ?? Self.topmost(at: point, layers: layers),
              !layer.locked, let words = layer.passage(at: point),
              let paragraph = TextTypesetting.tick(at: point.applying(words.toPage.inverted()), in: words.text) else { return nil }
        return (layer.id, words.cell, paragraph)
    }

    /// The handwritten task whose circle is at `point`, or as near as a
    /// fingertip is wide, and in sight.
    private func task(at point: CGPoint) -> TaskID? {
        guard let task = ink.task(at: point, within: Self.tickReach / handZoom), let circle = ink.strokes.first(where: { $0.id == task.circle }) else { return nil }
        let middle = circle.transform.affine
        return layers.covers.contains { $0.covers(circle) && $0.contains(CGPoint(x: middle.tx, y: middle.ty)) } ? nil : task
    }

    private static let tickReach: CGFloat = 22

    private func tickIsAt(_ point: CGPoint) -> Bool { task(at: point) != nil || tickHit(at: point) != nil }

    /// Ticks the task or the checklist item whose circle is at `point`, if one
    /// is.
    private func tick(at point: CGPoint) -> Bool {
        if let task = task(at: point) {
            commitTextEditing()
            owner.pageDidRequestTick(pageID, task: task)
            return true
        }
        guard let hit = tickHit(at: point) else { return false }
        commitTextEditing()
        owner.pageDidRequestTick(pageID, layer: hit.layer, cell: hit.cell, paragraph: hit.paragraph)
        return true
    }

    /// Topmost first: the stack is bottom-to-top and the layer a finger lands
    /// on is the one drawn last. A link or a locked text box under the text
    /// tool is nothing, and an image or a PDF clipping is paper — a box goes
    /// on top of it, which is why an image over a text box gets a new box
    /// rather than opening the one it hides.
    static func textHit(at point: CGPoint, layers: [Layer]) -> TextTap? {
        let create = TextTap.create(PagePoint(x: point.x, y: point.y))
        guard let hit = Self.topmost(at: point, layers: layers) else { return create }
        // A box with nothing in it is typed in, whatever its middle shows but
        // words.
        let box = layers.last { $0.shape != nil && $0.isTouched(at: point) }
        switch hit.payload {
        case .text: return hit.locked ? nil : .edit(hit.id)
        case .link: return nil
        // A note is the assistant's, not text to edit: a box goes on top of
        // it, as on an image, and as on tape.
        case .image, .pdf, .note, .tape, .leaf: return box.map { $0.locked ? nil : .edit($0.id) } ?? create
        case .shape: return hit.locked ? nil : .edit(hit.id)
        case .arrow: return hit.locked ? nil : .edit(hit.id)
        case .sticky(let note): return hit.locked || note.isFolded ? nil : .edit(hit.id)
        case .table: return hit.locked ? nil : TablePlaces(hit)?.cell(at: point).map { .cell(hit.id, $0) }
        }
    }

    /// A link under a strip that is down is as out of sight as anything else
    /// there.
    ///
    /// `reach` is how far from a link's label a tap still means it: the label
    /// is small on the page, and never a small target. On it comes first.
    static func linkHit(at point: CGPoint, layers: [Layer], reach: CGFloat = 0) -> LayerID? {
        let hit = layers.last { ($0.payload.kind == .link || $0.hides) && $0.placement.contains(PagePoint(x: point.x, y: point.y)) }
        if let hit { return hit.hides ? nil : hit.id }
        guard reach > 0 else { return nil }
        let near = layers.compactMap { layer -> (LayerID, CGFloat)? in
            guard case .link(let link) = layer.payload else { return nil }
            let shown = CGRect(x: link.shown.x, y: link.shown.y, width: link.shown.width, height: link.shown.height)
            let x = max(shown.minX - point.x, 0, point.x - shown.maxX), y = max(shown.minY - point.y, 0, point.y - shown.maxY)
            // Little past its ends, where the writing goes on.
            return y <= max(0, reach - shown.height / 2) && x <= reach / 2 ? (layer.id, hypot(x, y)) : nil
        }
        return near.min { $0.1 < $1.1 }?.0
    }

    private func link(at point: CGPoint) -> LayerID? {
        Self.linkHit(at: point, layers: inSight, reach: 22 / handZoom)
    }

    /// What is seen at `point`: a lifted strip is seen through, and so is the
    /// middle of a shape with no fill, which has the touch when nothing under
    /// it does. `reach` is how near a line means it.
    static func topmost(at point: CGPoint, layers: [Layer], reach: Double = 0) -> Layer? {
        let here = layers.filter { $0.tape?.isLifted != true && $0.isTouched(at: point, reach: reach) }
        return here.last { !$0.isSeenThrough(at: point, reach: reach) } ?? here.last
    }

    /// How near a tap has to be to an arrow or a border, on the page.
    private var lineReach: Double { 10 / handZoom }

    // MARK: - Selection

    private func image(at point: CGPoint) -> Layer? {
        guard let layer = Self.topmost(at: point, layers: layers), case .image = layer.payload else { return nil }
        return layer
    }

    /// What a press picks up: an image, or typed text, which has no frame of
    /// its own until it is held.
    private func held(at point: CGPoint) -> Layer? {
        if let strip = strip(at: point) { return isWrittenOn(strip) ? strip : nil }
        guard let layer = Self.topmost(at: point, layers: layers, reach: lineReach) else { return nil }
        switch layer.payload {
        case .image, .tape, .sticky, .shape, .arrow, .table: return layer
        case .text(let text): return text.mode == .page ? nil : layer
        case .pdf, .link, .note, .leaf: return nil
        }
    }

    func pressImage(at pagePoint: CGPoint) {
        guard !isStrokeInFlight else { return }
        if isReading || isLaser {
            if let link = typedLink(at: pagePoint) ?? pdfLink(at: pagePoint) { hold(link) }
            return
        }
        switch phase {
        case .opening, .editing: return
        case .idle, .selected, .strokes, .resizing: break
        }
        guard let held = held(at: pagePoint) else {
            guard !pencilIsNear, let link = pdfLink(at: pagePoint) else { return }
            clearSelection()
            hold(link)
            return
        }
        let frame = select(held)
        hideSelectionBar()
        // Held on linked words, the text's menu begins with what can be done
        // about the link.
        frame.link = typedLink(at: pagePoint)
        frame.presentMenu(at: frame.convert(pagePoint, from: handView))
    }

    /// Nothing is under the finger to take the tap its lift would be, which
    /// would follow the link being asked about.
    private func hold(_ link: TouchedLink) {
        for tap in [fingerTap, closeUp?.fingerTap].compactMap({ $0 }) {
            tap.isEnabled = false
            tap.isEnabled = true
        }
        touched(link, .hold)
    }

    /// A tap with the lasso selects the topmost layer it can take.
    private func selectObject(at pagePoint: CGPoint) {
        let here = layers.filter { !($0.payload.kind == .image && $0.locked) && $0.isTouched(at: pagePoint, reach: lineReach) }
        // What a lifted strip hid comes before the strip.
        let near = { [self] in link(at: pagePoint).flatMap { id in layers.first { $0.id == id } } ?? line(at: pagePoint) }
        guard let layer = Self.topmost(at: pagePoint, layers: here, reach: lineReach) ?? here.last ?? foldedNote(at: pagePoint) ?? near() else {
            clearSelection()
            return
        }
        if layer.sticky?.isFolded == true { self.open(layer) } else if layer.leaf != nil, !layer.locked { takeUp(layer) } else { select(layer) }
    }

    /// A page on a board is taken up with everything on it, by a tap on its
    /// bare paper: from there it is a selection like any other, so it moves,
    /// is sized, copied and deleted as one thing.
    private func takeUp(_ leaf: Layer) {
        guard let position = layers.firstIndex(where: { $0.id == leaf.id }) else { return }
        let on = layers.contents(ofLeafAt: position, ink), outline = LassoCoverage.path(of: leaf)
        showLasso(strokes: on.strokes, layers: [leaf.id] + on.layers, bounds: outline.boundingBoxOfPath, outline: outline)
    }

    /// The one page among what is selected, whatever is on it.
    private var selectedLeaf: Layer? {
        guard let selection else { return nil }
        let leaves = layers.filter { $0.leaf != nil && !$0.locked && selection.layerIDs.contains($0.id) }
        return leaves.count == 1 ? leaves[0] : nil
    }

    @discardableResult
    private func select(_ layer: Layer) -> LayerSelectionView {
        if case .selected(let current, let frame) = phase, current == layer.id {
            showSelectionBar()
            return frame
        }
        clearSelection()
        let frame = LayerSelectionView(
            layer: layer.id, transform: layer.placement, locked: layer.locked, movesOnly: layer.rect != nil || layer.sticky?.isFolded == true,
            isNote: layer.isNote, isImage: layer.payload.kind == .image, hasSides: layer.payload.kind == .image || layer.tape != nil || layer.sticky?.isFolded == false,
            paper: layer.paperSize, drawn: layer.shape != nil || layer.arrow != nil ? layer : nil, table: layer.table == nil ? nil : layer, theme: theme, appearance: appearance
        )
        connect(frame, layer.id)
        if layer.table != nil { connect(frame, table: layer.id) }
        frame.takesInk = { [weak self] in self?.tool.marks == true }
        putUp(frame)
        var isCarrying = false
        frame.align = { [weak self, weak frame] placement in
            guard let self, let frame else { return placement }
            let lined = self.lineUp(placement, of: Self.box(round: placement.affine), leaving: [layer.id], [])
            return self.kept(lined, from: frame.accepted, of: Self.box(round: frame.accepted.affine))
        }
        frame.onDragEnded = { [weak self, weak frame] placement in
            guard let self, let frame else { return }
            self.endGuides()
            self.reportDrag(of: frame, on: layer.id, to: placement)
            if isCarrying {
                isCarrying = false
                self.landInk()
            }
            self.showSelectionBar()
        }
        frame.onDeleteRequested = { [weak self] in
            guard let self else { return }
            self.owner.pageDidRequestLayerDelete(self.pageID, layer: layer.id)
        }
        frame.onLockRequested = { [weak self] locked in
            guard let self else { return }
            self.owner.pageDidRequestLayerLock(self.pageID, layer: layer.id, locked: locked)
        }
        frame.onKeepRequested = { [weak self] in
            guard let self else { return }
            self.owner.pageDidRequestNoteKeep(self.pageID, layer: layer.id)
        }
        frame.onDragChanged = { [weak self, weak frame] placement in
            guard let self, let frame else { return }
            self.hideSelectionBar()
            // A side pulled leaves what is written on a note where it is.
            let carried = isCarrying || frame.isPulling ? [] : self.written(on: [layer.id])
            if !carried.isEmpty {
                isCarrying = true
                self.liftInk(carried)
            }
            if let move = Self.move(from: frame.accepted, to: placement) {
                if isCarrying { self.surface.renderer.moveFloating(by: move) }
                if frame.isReshaping { self.reshape(layer.id, to: placement, by: move) }
                self.holdLayers(at: move)
            }
        }
        if frame.isImage {
            frame.onRemoveBackgroundRequested = { [weak self, weak frame] in
                guard let self, let frame else { return }
                self.owner.pageDidRequestImageBackgroundRemoval(self.pageID, layer: layer.id, placement: frame.imagePlacementInWindow)
            }
            frame.onCropRequested = { [weak self, weak frame] in
                guard let self, let frame else { return }
                self.owner.pageDidRequestImageCrop(self.pageID, layer: layer.id, placement: frame.imagePlacementInWindow)
            }
        }
        frame.onLinkChosen = { [weak self] link, touch in self?.touched(link, touch) }
        frame.onMenuRequested = { [weak self] in self?.toggleSelectionBar() }
        phase = .selected(layer: layer.id, view: frame)
        requestMovingLayers()
        TNLog.event(.canvas, "object selected on page \(pageID)")
        showSelectionBar()
        reportStyled()
        return frame
    }

    /// A drag on the frame neither pans the page nor turns it. Turning
    /// would retire this canvas and destroy the view mid-gesture. The
    /// Pencil's own recognizer never receives a touch that lands on it.
    private func putUp(_ frame: LayerSelectionView) {
        handView.addSubview(frame)
        setOverlayScale(frame)
        frame.setZoom(handZoom)
        frame.onNudged = { [weak self] way in self?.nudge(by: way) }
        for recognizer in [scrollView.panGestureRecognizer, owner.pagingPanGestureRecognizer(), closeUp?.pan].compactMap({ $0 }) {
            recognizer.require(toFail: frame.panRecognizer)
        }
        frame.onSettled = { [weak self, weak frame] in
            guard let self, let frame else { return }
            self.nib.snapped(at: CGPoint(x: frame.pageCentre.x, y: frame.pageCentre.y))
        }
    }

    private static func box(round placement: CGAffineTransform) -> CGRect {
        CGRect(x: 0, y: 0, width: 1, height: 1).applying(placement)
    }

    // MARK: Shapes and arrows

    /// What an arrow drawn from the side of a shape looks like.
    var arrowLook = ArrowLook()
    /// The arrows of what is being dragged, and one being drawn: on the page,
    /// and in the zoom window too while it shows this one.
    private lazy var liveArrows = LiveArrows(on: overlayView)
    private var closeUpArrows: LiveArrows?

    @discardableResult
    private func showArrows(_ arrows: [Layer], port: CGPoint? = nil) -> Bool {
        if let closeUp { closeUpArrows?.show(arrows, port: port, appearance: appearance, zoom: closeUp.zoom) }
        return liveArrows.show(arrows, port: port, appearance: appearance, zoom: scrollView.zoomScale)
    }

    private func clearArrows() {
        liveArrows.clear()
        closeUpArrows?.clear()
    }

    /// The shape or arrow the card was last told of.
    private var styled: StyledSelection?

    /// The arrow or the border of an unfilled shape a tap came near, as far
    /// from it as a link may be missed.
    private func line(at point: CGPoint) -> Layer? {
        let reach = 22 / handZoom
        return layers.last { $0.arrow.map { $0.distance(to: point) <= reach } ?? false }
    }

    /// Tells the card what it is for. It is for one thing, and gone with it.
    private func reportStyled() {
        let isSelecting = selection.map { !$0.strokeIDs.isEmpty || !$0.layerIDs.isEmpty } ?? false
        if isSelecting != wasSelecting {
            wasSelecting = isSelecting
            owner.pageDidSelect(pageID, isSelecting: isSelecting)
        }
        let layer = selectedAlone.flatMap { $0.shape != nil || $0.arrow != nil ? $0 : nil }
        var next: StyledSelection?
        if let layer {
            // In the zoom window it is under none of the page a card covers. The
            // card is where it is because of this, so its own room is no part
            // of it.
            let clear = CanvasRoom.open(scrollView.bounds.size, insets: chromeInsets, foot: windowRoom), box = view.convert(Self.box(round: layer.placement.affine), from: pageView)
            next = StyledSelection(layer: layer, isLow: !isShownInCloseUp && box.maxY > clear.maxY - Self.cardRoom && box.minY > clear.minY + Self.cardRoom)
        }
        guard next != styled else { return }
        styled = next
        owner.pageDidSelectStyled(pageID, next)
    }

    private var wasSelecting = false

    /// How much of the screen's foot a card covers.
    private static let cardRoom: CGFloat = 220

    /// What a frame round a shape or an arrow asks of the page.
    private func connect(_ frame: LayerSelectionView, _ id: LayerID) {
        guard frame.drawn != nil else { return }
        frame.onArrowDragged = { [weak self] pull, point in
            guard let self, let drawn = self.arrow(pull, of: id, to: point) else { return }
            self.hideSelectionBar()
            if case .end = pull, self.liftedArrow == nil {
                self.liftedArrow = id
                self.liftArrow()
            }
            let isNew = self.showArrows([drawn.layer], port: drawn.port)
            if isNew, let port = drawn.port { self.nib.snapped(at: port) }
        }
        frame.onArrowEnded = { [weak self, weak frame] pull, point in
            guard let self else { return }
            self.liftedArrow = nil
            let drawn = point.flatMap { self.arrow(pull, of: id, to: $0) }
            let drawing: ArrowDrawing? = switch pull {
            case .side: drawn.flatMap { drawn in drawn.layer.arrow.flatMap { self.isLong($0) ? .new($0) : nil } }
            case .end(let which): drawn.flatMap { $0.layer.arrow }.map { .end(id, which, $0.end(which)) }
            }
            guard let drawing, let made = self.owner.pageDidDrawArrow(self.pageID, drawing) else {
                self.clearArrows()
                self.surface.renderer.moveLayers(by: nil)
                frame?.endArrow()
                self.showSelectionBar()
                return
            }
            // Drawn where it was let go until the page has it, and selected
            // then.
            self.showArrows(drawn.map { [$0.layer] } ?? [])
            if case .side = pull { self.selectCopies(.layer(made)) } else { self.showSelectionBar() }
        }
    }

    /// The arrow an end of which is being dragged.
    private var liftedArrow: LayerID?

    /// The page without that arrow, for it to be drawn where the hand is.
    private func liftArrow() {
        guard let liftedArrow, let arrow = layers.first(where: { $0.id == liftedArrow }) else { return }
        surface.renderer.redrawMoving(liftedArrow, raised: arrow.raised, nil, at: .identity, by: .identity)
    }

    /// An arrow shorter than this was a touch on the dot that slipped.
    private func isLong(_ arrow: ArrowLayer) -> Bool {
        arrow.to.hold != nil || hypot(arrow.to.at.x - arrow.from.at.x, arrow.to.at.y - arrow.from.at.y) * selectionZoom >= 16
    }

    /// The arrow a drag from a shape's side, or of an arrow's end, has drawn
    /// with the hand at `point`, and the side of a shape it is on there.
    private func arrow(_ pull: LayerSelectionView.ArrowPull, of id: LayerID, to point: CGPoint) -> (layer: Layer, port: CGPoint?)? {
        guard let layer = layers.first(where: { $0.id == id }) else { return nil }
        let which: ArrowEnd.Which, held: ArrowLayer
        switch pull {
        case .side(let side):
            guard let from = ArrowEnd(on: side, of: layer) else { return nil }
            which = .to
            held = ArrowLayer(from: from, to: ArrowEnd(at: from.at), arrowLook, scale: layer.shapeScale)
        case .end(let end):
            guard let arrow = layer.arrow else { return nil }
            which = end
            held = arrow
        }
        let fixed = held.end(which.other)
        var end = ArrowEnd(at: PagePoint(x: point.x, y: point.y)), port: CGPoint?
        if let shape = target(at: point), shape.id != fixed.hold?.layer, let side = shape.side(nearest: point)?.side, let on = ArrowEnd(on: side, of: shape) {
            end = on
            port = CGPoint(x: on.at.x, y: on.at.y)
        } else if held.route == .straight, linesUp {
            // Near enough level or upright is meant to be.
            let near = Self.guideReach / selectionZoom
            let x = abs(point.x - fixed.at.x) <= near ? fixed.at.x : point.x, y = abs(point.y - fixed.at.y) <= near ? fixed.at.y : point.y
            end = ArrowEnd(at: PagePoint(x: x, y: y))
        }
        let arrow = held.with(end, at: which)
        return (Layer(id: pull.isNew ? LayerID() : id, transform: .identity, payload: .arrow(arrow), raised: layer.raised ?? 0), port)
    }

    /// The shape an arrow let go at `point` is put on: the topmost there, or
    /// the one whose edge is nearest within a fingertip.
    private func target(at point: CGPoint) -> Layer? {
        let shapes = layers.filter { $0.shape != nil }
        if let on = shapes.last(where: { $0.isTouched(at: point) }) { return on }
        let reach = 18 / selectionZoom
        return shapes.compactMap { shape in shape.side(nearest: point).map { (shape, $0.distance) } }.filter { $0.1 <= reach }.min { $0.1 < $1.1 }?.0
    }

    /// The arrows on what is being dragged go where it does.
    private func showFollowers() {
        guard surface.renderer.hasMovingLayers else { return }
        let moving: [Layer] = switch phase {
        case .selected(let id, let frame): layers.first { $0.id == id }.flatMap { $0.shape == nil ? nil : $0.reshaped(to: frame.working) }.map { [$0] } ?? []
        case .strokes(let frame): held(frame.layers)
        case .resizing(let items, _): held(items.layers.map(\.id))
        case .idle, .opening, .editing: []
        }
        let ids = Set(moving.map(\.id)), following = layers.arrowsFollowing(ids)
        guard !following.isEmpty else { return }
        let now = Dictionary(uniqueKeysWithValues: moving.map { ($0.id, $0) })
        let there = layers.compactMap { layer in layer.shape != nil || following.contains(layer.id) ? now[layer.id] ?? layer : nil }.joined
        showArrows(there.filter { following.contains($0.id) })
    }

    /// `ids` where the drag has them.
    private func held(_ ids: [LayerID]) -> [Layer] {
        let move = PageSpaceTransform(heldMove ?? .identity)
        return layers.filter { ids.contains($0.id) }.compactMap { $0.moved(by: move) }
    }

    /// The shape as large as the hand has it, its border and its words the
    /// size they are, drawn again at each step: a picture made longer would
    /// stretch them.
    private func reshape(_ id: LayerID, to placement: PageSpaceTransform, by move: CGAffineTransform) {
        guard let next = layers.first(where: { $0.id == id })?.reshaped(to: placement),
              let (image, rect) = ShapeDrawing.picture(of: next, appearance: appearance, scale: selectionZoom * traitCollection.displayScale) else { return }
        surface.renderer.redrawMoving(id, raised: next.raised, image, at: .unitSquare(to: rect), by: landedMove.concatenating(move))
    }

    // MARK: Lining up

    /// How near two things come before they line up, in screen points.
    private static let guideReach: CGFloat = 5

    /// `placement`, moved onto the nearest line `box` can share with
    /// something that is staying where it is, with that line drawn. What is
    /// there is read once, as the drag's first step asks.
    private func lineUp(_ placement: PageSpaceTransform, of box: CGRect, leaving layers: Set<LayerID>, _ strokes: Set<StrokeID>) -> PageSpaceTransform {
        guard linesUp else { return placement }
        let guides = self.guides ?? AlignmentGuides(
            page: geometry.isBoard ? nil : CGSize(width: geometry.width, height: geometry.height),
            // The box round an arrow is no thing to line up with.
            items: self.layers.filter { !layers.contains($0.id) && $0.arrow == nil }.map { LassoCoverage.path(of: $0).boundingBoxOfPath },
            strokes: ink.strokes.filter { !strokes.contains($0.id) }.map(\.bounds)
        )
        self.guides = guides
        let zoom = selectionZoom
        let (shift, lines) = guides.align(box, within: Self.guideReach / zoom)
        draw(lines, zoom: zoom)
        return PageSpaceTransform(placement.affine.concatenating(CGAffineTransform(translationX: shift.dx, y: shift.dy)))
    }

    private func draw(_ lines: [AlignmentGuides.Line], zoom: CGFloat) {
        let path = CGMutablePath()
        for line in lines {
            path.move(to: line.from)
            path.addLine(to: line.to)
        }
        let wasEmpty = guideLine.path?.isEmpty ?? true
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        guideLine.path = path
        guideLine.lineWidth = 1 / zoom
        // macaron: one-off a guide is not the selection's own line, so it is not the accent.
        guideLine.strokeColor = UIColor.systemRed.cgColor
        if guideLine.superlayer == nil { (selectionFrame?.superview ?? pageView).layer.addSublayer(guideLine) }
        CATransaction.commit()
        if wasEmpty, let line = lines.first {
            nib.snapped(at: CGPoint(x: (line.from.x + line.to.x) / 2, y: (line.from.y + line.to.y) / 2))
        }
    }

    private func endGuides() {
        guides = nil
        guideLine.path = nil
        guideLine.removeFromSuperlayer()
    }

    /// The drag's one report: a rect-placed layer's new origin, any other
    /// layer's whole transform. A refusal is answered by restating the
    /// placement the notebook holds; an acceptance is answered by the
    /// composite that follows, which restates the same value through
    /// `setLayers`.
    private func reportDrag(of frame: LayerSelectionView, on layer: LayerID, to placement: PageSpaceTransform) {
        guard placement != frame.accepted else { return landLayers(by: nil) }
        let move = Self.move(from: frame.accepted, to: placement)
        // An arrow has no transform: it is moved by where its box is.
        let outcome = if frame.movesOnly || frame.drawn?.arrow != nil {
            owner.pageDidMoveLayer(pageID, layer: layer, to: PagePoint(x: placement.tx, y: placement.ty))
        } else {
            owner.pageDidTransformLayer(pageID, layer: layer, to: placement)
        }
        if case .refused = outcome { frame.adopt(frame.accepted) }
        landLayers(by: outcome == .accepted ? move : nil)
    }

    /// Ink selected by circle to select or by the editor's Ask preview.
    func selectStrokes(_ strokes: Set<StrokeID>, outline: CGPath? = nil, fromCircle: Bool = false) {
        let strokes = ink.takingTasksWhole(strokes)
        let selected = ink.strokes.filter { strokes.contains($0.id) }
        let bounds = outline?.boundingBoxOfPath ?? selected.reduce(CGRect.null) { $0.union($1.bounds) }
        guard !selected.isEmpty else { clearSelection(); return }
        showLasso(strokes: Set(selected.map(\.id)), layers: [], bounds: bounds, outline: outline, fromCircle: fromCircle)
    }

    private func showLasso(
        strokes: Set<StrokeID>, layers: [LayerID], bounds: CGRect, outline: CGPath?, fromCircle: Bool = false, overPicture: Bool = false
    ) {
        clearSelection()
        let frame = LassoSelectionView(strokes: strokes, layers: layers, around: bounds, outline: outline, theme: theme, fromCircle: fromCircle)
        handView.addSubview(frame)
        frame.setZoom(handZoom)
        frame.appear()
        for recognizer in [scrollView.panGestureRecognizer, owner.pagingPanGestureRecognizer(), closeUp?.pan].compactMap({ $0 }) {
            recognizer.require(toFail: frame.panRecognizer)
        }
        // Read once a drag: it stays what it was until the lift.
        var content: CGRect?
        frame.limit = { [weak self] shift in
            guard let self else { return shift }
            content = content ?? self.selectedBounds
            return content.map { self.kept(shift, of: $0) } ?? shift
        }
        frame.onNudged = { [weak self] way in self?.nudge(by: way) }
        var isLifted = false
        frame.onDragged = { [weak self, weak frame] shift in
            guard let self, let frame else { return }
            self.hideSelectionBar()
            if !isLifted {
                isLifted = true
                // Words let go of a moment ago are still on their way back.
                self.putWritingBack()
                self.liftInk(frame.strokes.union(self.written(on: frame.layers)))
            }
            let move = CGAffineTransform(translationX: shift.dx, y: shift.dy)
            self.surface.renderer.moveFloating(by: move)
            self.holdLayers(at: move)
        }
        frame.onDragEnded = { [weak self, weak frame] shift in
            guard let self, let frame else { return }
            isLifted = false
            content = nil
            if frame.layers.isEmpty {
                self.moveSelection(frame.strokes, by: shift)
            } else if shift == .zero {
                self.landLayers(by: nil)
                self.landInk()
            } else {
                let move = PageSpaceTransform(CGAffineTransform(translationX: shift.dx, y: shift.dy))
                switch self.editSelection(frame.selection, .transform(move)) {
                case .refused:
                    frame.shift(by: CGVector(dx: -shift.dx, dy: -shift.dy))
                    self.landLayers(by: nil)
                case .accepted(let moved):
                    frame.adoptStrokes(moved.strokeIDs)
                    self.landLayers(by: move.affine)
                }
                self.landInk()
            }
            self.showSelectionBar()
        }
        frame.onDeleteRequested = { [weak self, weak frame] in
            guard let self, let frame else { return }
            self.delete(frame.selection)
        }
        frame.onAskRequested = { [weak self, weak frame] in
            guard let self, let frame else { return }
            let rect = frame.regionOnPage
            let region = PageRect(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height)
            guard region.width > 0, region.height > 0 else { return }
            self.owner.pageDidRequestAsk(self.pageID, about: region, from: frame)
        }
        frame.onMenuRequested = { [weak self] in self?.toggleSelectionBar() }
        phase = .strokes(frame)
        requestMovingLayers()
        TNLog.event(.canvas, "\(strokes.count) strokes and \(layers.count) layers selected on page \(pageID)")
        frame.isOverPicture = overPicture && !geometry.isBoard
        if frame.comesUp { showSelectionBar() }
        reportStyled()
    }

    /// What is written on the notes among `layers`, which goes where they go.
    private func written(on layers: [LayerID]) -> Set<StrokeID> {
        let notes = Set(self.layers.filter { $0.holdsInk && layers.contains($0.id) }.map(\.id))
        return notes.isEmpty ? [] : Set(ink.strokes.lazy.filter { $0.hold.map { notes.contains($0.layer) } ?? false }.map(\.id))
    }

    /// Takes `strokes` off the page's ink, to be drawn wherever a drag has
    /// them until `landInk`.
    private func liftInk(_ strokes: Set<StrokeID>) {
        guard !strokes.isEmpty else { return }
        lift([ink.strokes.filter { strokes.contains($0.id) }], strokes)
    }

    /// Each of `groups` to be carried by a move of its own. They float before
    /// the page is without them, so no frame between the two is.
    private func lift(_ groups: [[InkStroke]], _ strokes: Set<StrokeID>) {
        surface.renderer.setFloating(groups: groups)
        drawInk(ink, hidden: strokes)
    }

    /// The page's ink is whole again, and then nothing floats: a frame drawn
    /// between the two shows the strokes where they land, never missing.
    private func landInk() {
        drawInk(ink)
        surface.renderer.setFloating([])
    }

    /// An edit of the selection from here, whose ink comes back while its
    /// frame waits for the answer.
    private func editSelection(_ selection: CanvasSelection, _ edit: SelectionEdit) -> SelectionEditOutcome {
        isEditingSelection = true
        defer { isEditingSelection = false }
        return owner.pageDidEditSelection(pageID, selection, edit: edit)
    }

    private func delete(_ selection: CanvasSelection) {
        if selection.layerIDs.isEmpty {
            guard !selection.strokeIDs.isEmpty else { return }
            deleteStrokes(selection.strokeIDs)
        } else if case .accepted = editSelection(selection, .delete) {
            clearSelection()
        }
    }

    // MARK: Resizing what a lasso took

    /// Resize: the lasso's outline gives way to a frame that fits what it
    /// took, with corners to scale it by and a control to turn it. The ink
    /// follows the hand; the notebook takes the change at the lift.
    private func resizeSelection() {
        guard case .strokes(let lasso) = phase, !lasso.isEmpty else { return }
        let items = ResizedSelection(strokes: lasso.strokes, layers: layers.filter { lasso.layers.contains($0.id) })
        guard let fit = fit(items) else { return }
        clearSelection()
        let frame = LayerSelectionView(layer: nil, transform: fit, locked: false, movesOnly: false, theme: theme, appearance: appearance)
        putUp(frame)
        frame.alpha = 0
        CanvasMotion.fade(over: Motion.fadeIn) { frame.alpha = 1 }
        var isLifted = false
        frame.align = { [weak self, weak frame] placement in
            guard let self, let frame, let items = self.resized, let move = Self.move(from: frame.accepted, to: placement),
                  let content = self.bounds(of: items) else { return placement }
            let lined = self.lineUp(placement, of: content.applying(move), leaving: Set(items.layers.map(\.id)), items.strokes)
            return self.kept(lined, from: frame.accepted, of: content)
        }
        frame.onDragChanged = { [weak self, weak frame] placement in
            guard let self, let frame, let items = self.resized, let move = Self.move(from: frame.accepted, to: placement) else { return }
            self.hideSelectionBar()
            if !isLifted {
                isLifted = true
                self.liftInk(items.strokes.union(self.written(on: items.layers.map(\.id))))
            }
            self.surface.renderer.moveFloating(by: move)
            self.holdLayers(at: move)
        }
        frame.onDragEnded = { [weak self, weak frame] placement in
            guard let self, let frame, var items = self.resized else { return }
            isLifted = false
            self.endGuides()
            if placement != frame.accepted, let move = Self.move(from: frame.accepted, to: placement).map(PageSpaceTransform.init),
               case .accepted(let moved) = self.editSelection(items.selection, .transform(move)) {
                items.strokes = moved.strokeIDs
                items.layers = items.layers.compactMap { $0.moved(by: move) }
                self.phase = .resizing(items, view: frame)
                frame.adopt(placement)
                self.landLayers(by: move.affine)
            } else {
                frame.adopt(frame.accepted)
                self.landLayers(by: nil)
            }
            self.landInk()
            self.showSelectionBar()
        }
        frame.onDeleteRequested = { [weak self] in
            guard let self, let items = self.resized else { return }
            self.delete(items.selection)
        }
        frame.onMenuRequested = { [weak self] in self?.toggleSelectionBar() }
        phase = .resizing(items, view: frame)
        requestMovingLayers()
        showSelectionBar()
    }

    private var resized: ResizedSelection? {
        if case .resizing(let items, _) = phase { items } else { nil }
    }

    /// The change of the page that takes one placement of the frame to
    /// another.
    private static func move(from: PageSpaceTransform, to: PageSpaceTransform) -> CGAffineTransform? {
        guard from.determinant != 0 else { return nil }
        return from.affine.inverted().concatenating(to.affine)
    }

    private func bounds(of items: ResizedSelection) -> CGRect? {
        bounds(ofInk: items.strokes, layers: items.layers)
    }

    /// Round what is selected, and no farther out.
    private var selectedBounds: CGRect? {
        selection.flatMap { selection in bounds(ofInk: selection.strokeIDs, layers: layers.filter { selection.layerIDs.contains($0.id) }) }
    }

    // MARK: Staying in sight

    /// How far what is in `bounds` may go of `shift`: a quarter of it stays on
    /// the page each way, or it would be let go where it is neither seen nor
    /// taken up again. What is past the edge already may always come back.
    private func kept(_ shift: CGVector, of bounds: CGRect) -> CGVector {
        let page = geometry.rect
        func along(_ way: CGFloat, _ low: CGFloat, _ size: CGFloat, _ from: CGFloat, _ to: CGFloat) -> CGFloat {
            let stays = min(size, max(24, size / 4))
            return min(max(way, min(0, from + stays - low - size)), max(0, to - stays - low))
        }
        return CGVector(
            dx: along(shift.dx, bounds.minX, bounds.width, page.minX, page.maxX), dy: along(shift.dy, bounds.minY, bounds.height, page.minY, page.maxY)
        )
    }

    /// The same, for a frame moved to `placement` from where it was.
    private func kept(_ placement: PageSpaceTransform, from held: PageSpaceTransform, of bounds: CGRect) -> PageSpaceTransform {
        let shift = kept(CGVector(dx: placement.tx - held.tx, dy: placement.ty - held.ty), of: bounds)
        return PageSpaceTransform(a: placement.a, b: placement.b, c: placement.c, d: placement.d, tx: held.tx + shift.dx, ty: held.ty + shift.dy)
    }

    // MARK: Without a drag

    /// Whether an arrow key moves what is selected. An arrow on a shape goes
    /// where the shape does, and with a row of a table picked the keys are not
    /// about the table.
    var canNudge: Bool {
        guard !isStrokeInFlight, selection != nil else { return false }
        return switch phase {
        case .strokes(let frame): !frame.isDragging
        case .resizing(_, let frame): !frame.isDragging
        case .selected(let id, let frame):
            !frame.isLocked && !frame.isDragging && frame.picked == nil && layers.first { $0.id == id }?.arrow?.held.isEmpty ?? true
        case .idle, .opening, .editing: false
        }
    }

    /// Moves what is selected by `way`, in points of the screen, with its
    /// frame and its toolbar.
    func nudge(by way: CGVector) {
        guard canNudge, let selection, let content = selectedBounds else { return }
        let way = kept(CGVector(dx: way.dx / selectionZoom, dy: way.dy / selectionZoom), of: content)
        let move = PageSpaceTransform(CGAffineTransform(translationX: way.dx, y: way.dy))
        guard way != .zero, case .accepted(let moved) = editSelection(selection, .nudge(move)) else { return }
        switch phase {
        case .strokes(let frame):
            frame.adoptStrokes(moved.strokeIDs)
            frame.shift(by: way)
        case .resizing(var items, let frame):
            items.strokes = moved.strokeIDs
            items.layers = items.layers.compactMap { $0.moved(by: move) }
            phase = .resizing(items, view: frame)
            frame.adopt(PageSpaceTransform(frame.accepted.affine.concatenating(move.affine)))
        case .selected(_, let frame):
            frame.adopt(PageSpaceTransform(frame.accepted.affine.concatenating(move.affine)))
        case .idle, .opening, .editing:
            break
        }
        if !selection.layerIDs.isEmpty {
            holdLayers(at: move.affine)
            landLayers(by: move.affine)
        }
        positionSelectionBar()
    }

    /// Duplicate, where the toolbar has it.
    var canDuplicate: Bool { !isStrokeInFlight && selectionOffer?.cut == true }

    var canSelectAll: Bool {
        if isStrokeInFlight { return false }
        return switch phase {
        case .opening, .editing: false
        case .idle, .selected, .strokes, .resizing: !ink.isEmpty || layers.contains { !$0.locked }
        }
    }

    /// Everything on the page a loop round all of it would take, in a box that
    /// fits it.
    func selectAll() {
        guard canSelectAll, let everything = bounds(ofInk: Set(ink.strokes.map(\.id)), layers: layers) else { return }
        let loop = LassoCoverage(outline: CGPath(rect: everything.insetBy(dx: -1, dy: -1), transform: nil), reach: 0)
        let (seen, held) = inReach(of: loop, among: layers), strokes = ink.takingTasksWhole(loop.strokes(in: seen))
        guard !strokes.isEmpty || !held.isEmpty else { return }
        selectInserted(.region(strokes, held))
    }

    private func bounds(ofInk strokes: Set<StrokeID>, layers: [Layer]) -> CGRect? {
        let ink = ink.strokes.filter { strokes.contains($0.id) }.map(\.bounds)
        let bounds = (ink + layers.map { LassoCoverage.path(of: $0).boundingBoxOfPath }).reduce(CGRect.null) { $0.union($1) }
        return bounds.isNull ? nil : bounds
    }

    /// The frame round `items`, as far out as a lasso's box is.
    private func fit(_ items: ResizedSelection) -> PageSpaceTransform? {
        bounds(of: items).map {
            let box = $0.insetBy(dx: -LassoSelectionView.margin, dy: -LassoSelectionView.margin)
            return PageSpaceTransform(a: box.width, b: 0, c: 0, d: box.height, tx: box.minX, ty: box.minY)
        }
    }

    /// The page changed under the frame, as an Undo does: it goes round
    /// what is there now, and away if nothing is.
    private func refit(_ items: ResizedSelection) {
        guard case .resizing(_, let frame) = phase else { return }
        guard !(items.strokes.isEmpty && items.layers.isEmpty), let fit = fit(items) else { clearSelection(); return }
        phase = .resizing(items, view: frame)
        frame.adopt(fit)
        positionSelectionBar()
    }

    /// The selection's drag ended: its strokes take the move, and the ink
    /// is reported once.
    func moveSelection(_ strokes: Set<StrokeID>, by shift: CGVector) {
        let move = CGAffineTransform(translationX: shift.dx, y: shift.dy)
        let moved = shift.dx != 0 || shift.dy != 0
        if moved {
            ink.strokes = ink.strokes.map { strokes.contains($0.id) ? ($0.transformed(by: move) ?? $0) : $0 }
            // On the note they came to rest on, and off the one they left.
            ink = ink.settling(strokes, on: layers)
        }
        landInk()
        if moved { owner.pageDidChangeInk(pageID, ink, drawn: nil) }
    }

    /// Delete, from the selection's menu.
    func deleteStrokes(_ strokes: Set<StrokeID>) {
        clearSelection()
        let before = ink.strokes.count
        ink.strokes.removeAll { strokes.contains($0.id) }
        guard ink.strokes.count != before else { return }
        drawInk(ink)
        owner.pageDidChangeInk(pageID, ink, drawn: nil)
    }

    static func strokes(in lasso: [CGPoint], of ink: Ink) -> Set<StrokeID> {
        guard let path = Self.lassoPath(lasso) else { return [] }
        return LassoCoverage(outline: path, reach: 0).strokes(in: ink)
    }

    private static func lassoPath(_ points: [CGPoint]) -> CGPath? {
        guard let first = points.first else { return nil }
        let path = CGMutablePath()
        path.move(to: first)
        for point in points.dropFirst() { path.addLine(to: point) }
        path.closeSubpath()
        return path
    }

    /// How wide a loop is on the whole: its diameter if it is a circle, twice
    /// its width if it is long and thin.
    private static func width(of loop: [CGPoint]) -> CGFloat {
        let sides = zip(loop, loop.dropFirst() + loop.prefix(1))
        let area = sides.reduce(0) { $0 + $1.0.x * $1.1.y - $1.1.x * $1.0.y } / 2
        let around = sides.reduce(0) { $0 + hypot($1.1.x - $1.0.x, $1.1.y - $1.0.y) }
        return around > 0 ? 4 * abs(area) / around : 0
    }

    /// The layers of `among` a loop takes, and the ink it can: not what is
    /// written on a note that is taken, which goes with it, nor what is under
    /// tape, but with the strip, when the loop goes round all of it.
    private func inReach(of coverage: LassoCoverage, among: [Layer], since oldest: Int64 = .min) -> (ink: Ink, layers: [LayerID]) {
        let held = coverage.layers(in: among)
        let over = covers.filter { cover in
            !(held.contains(cover.layer) && layers.contains { $0.id == cover.layer && $0.tape != nil && coverage.holds($0) })
        }
        return (Ink(strokes: Self.seen(ink, under: over).strokes.filter { stroke in
            stroke.order >= oldest && !(stroke.hold.map { held.contains($0.layer) } ?? false)
        }), held)
    }

    func finishLasso(_ shape: LassoShape, through points: [CGPoint]) {
        guard let path = Self.lassoPath(Self.loop(shape, through: points)) else { return }
        let reach = CGFloat(lassoSensitivity.rawValue) / handZoom
        let coverage = LassoCoverage(outline: path, reach: reach)
        let bounds = path.boundingBoxOfPath
        // A tap that slipped is no question about the print under it.
        let isLoop = min(bounds.width, bounds.height) >= 8
        // A loop drawn on a note or a table is about what is on it.
        let paper = layers.lastIndex { ($0.sticky?.isFolded == false || $0.table != nil) && coverage.isOn($0) }
        let (seen, held) = inReach(of: coverage, among: paper.map { Array(layers[($0 + 1)...]) } ?? layers, since: paper.flatMap { layers[$0].raised } ?? .min)
        var caught = (strokes: coverage.strokes(in: seen), layers: held)
        if caught.strokes.isEmpty, caught.layers.isEmpty {
            // One with no fill shows the color under it, which the loop is on.
            let shape = coverage.shape(beneath: layers)
            if shape?.shape?.fill == nil { caught.strokes = coverage.fill(beneath: seen) }
            if caught.strokes.isEmpty, let shape { caught.layers = [shape.id] }
        }
        caught.strokes = ink.takingTasksWhole(caught.strokes)
        // Bare paper is the note itself, and so is a loop round a note alone.
        let note = caught.strokes.isEmpty ? (caught.layers.isEmpty ? paper.map { layers[$0] } : layers.first { [$0.id] == caught.layers }) : nil
        if let note, note.holdsInk, !note.locked {
            select(note)
            return
        }
        // A loop round bare paper stays, for Ask and Paste. A slash through it
        // goes round nothing.
        if caught.strokes.isEmpty, caught.layers.isEmpty, Self.width(of: Self.loop(shape, through: points)) * handZoom < 8 {
            clearSelection()
            return
        }
        showLasso(strokes: caught.strokes, layers: caught.layers, bounds: bounds, outline: path,
                  overPicture: isLoop && (owner.pageIsPicture(pageID) || layers.contains { $0.locked && coverage.takes($0) }))
    }

    /// What the page has selected, or nil: a lasso round nothing selects
    /// nothing.
    var selection: CanvasSelection? {
        switch phase {
        case .strokes(let frame): frame.isEmpty ? nil : frame.selection
        case .resizing(let items, _): items.selection
        case .selected(let layer, _): .layer(layer)
        case .idle, .opening, .editing: nil
        }
    }

    /// The one thing that is all of the selection, whether it was tapped or a
    /// loop went round it. Nil for one that is locked.
    private var selectedAlone: Layer? {
        guard let selection, selection.strokeIDs.isEmpty, selection.layerIDs.count == 1,
              let layer = layers.first(where: { selection.layerIDs.contains($0.id) }), !layer.locked
        else { return nil }
        return layer
    }

    private var selectedLink: LayerID? { selectedAlone.flatMap { $0.payload.kind == .link ? $0.id : nil } }

    /// The frame of the one thing that is selected. A loop round it gives way
    /// to that, for what is done to a thing by itself.
    private var frameAlone: LayerSelectionView? {
        if case .selected(_, let frame) = phase { return frame }
        return selectedAlone.map(select)
    }

    /// The colors the selection is in, as it keeps them, each once.
    var selectedColors: SelectionColors {
        guard let selection else { return SelectionColors(kept: [], shown: [], areHighlights: false) }
        let pens = ink.strokes.filter { selection.strokeIDs.contains($0.id) }.map(\.pen)
        let words = layers.filter { selection.layerIDs.contains($0.id) }.flatMap { layer -> [RGBA8] in
            if let color = layer.shape?.border ?? layer.arrow?.color { return [color] }
            guard case .text(let text) = layer.payload else { return [] }
            return text.runs.compactMap { RGBA8(hex: $0.color) }
        }
        var kept: [RGBA8] = [], shown: [RGBA8] = []
        for (color, drawn) in pens.map({ ($0.color, appearance.draws($0)) }) + words.map({ ($0, appearance.draws($0)) }) where !kept.contains(color) {
            kept.append(color)
            shown.append(drawn)
        }
        return SelectionColors(kept: kept, shown: shown, areHighlights: words.isEmpty && !pens.isEmpty && pens.allSatisfy(\.kind.isHighlighter))
    }

    /// A tap on the selection puts its toolbar away, and another brings it
    /// back.
    private func toggleSelectionBar() {
        if selectionBar == nil { showSelectionBar() } else { hideSelectionBar() }
    }

    /// The toolbar comes up by itself wherever a selection comes to rest: at
    /// the lasso's lift, on a tapped object, and when a drag lets go.
    func showSelectionBar() {
        guard !isStrokeInFlight, var offer = selectionOffer else { return }
        if offer.cut { offer.plies = owner.pagePlies(pageID) }
        awaitedCopies = nil
        selectionBar?.dismiss()
        let bar = SelectionBar(offer: offer, theme: theme, availableWidth: selectionRoom.width - 2 * SelectionBar.gap) { [weak self] action in
            self?.performSelectionAction(action)
        }
        selectionBar = bar
        selectionHost.addSubview(bar)
        positionSelectionBar()
        bar.isWritingUp = isWritingUp
        bar.appear()
    }

    /// The view the selection's toolbar is in, and the part of it that is
    /// clear: the page's, less the zoom window over its foot, or that window.
    private var selectionHost: UIView { isShownInCloseUp ? closeUp ?? view : view }
    private var selectionRoom: CGRect { isShownInCloseUp ? closeUp?.bounds ?? openArea : openArea }

    /// The stroke that is all of what is selected, drawn as a shape.
    private var selectedDrawing: InkStroke? {
        guard let selection, selection.layerIDs.isEmpty, selection.strokeIDs.count == 1 else { return nil }
        return ink.strokes.first { selection.strokeIDs.contains($0.id) && $0.asShape(scale: 1) != nil }
    }

    /// What there is to do about tasks with `strokes` and `picked` selected.
    /// How many lines are written is read from the ink only once the menu that
    /// says it is opened.
    private func taskOffer(_ strokes: Set<StrokeID>, _ picked: [LayerID]) -> SelectionBar.Offer.Tasks? {
        let tasks = ink.tasks(among: strokes)
        let makes = ink.canMakeTask(of: strokes) || !geometry.isBoard && layers.contains { picked.contains($0.id) && !$0.locked && $0.typedText?.asChecklist != nil }
        guard makes || !tasks.isEmpty else { return nil }
        let days = Set(ink.strokes.lazy.filter { stroke in stroke.task.map { $0.part == .circle && tasks.contains($0.id) } ?? false }.map { $0.task?.due })
        return SelectionBar.Offer.Tasks(
            makes: makes, lines: { [weak self] in makes && tasks.isEmpty ? self?.ink.writtenLines(among: strokes).count ?? 0 : 0 },
            made: tasks.count, areDone: tasks.allSatisfy(ink.isDone), due: days.count == 1 ? days.first! : nil
        )
    }

    private var selectionOffer: SelectionBar.Offer? {
        var offer = selectionOfferApart
        if let selection, case .items? = offer?.subject { offer?.tasks = taskOffer(selection.strokeIDs, selection.layerIDs) }
        if case .selected(let id, _) = phase, layers.first(where: { $0.id == id })?.words != nil { offer?.tasks = taskOffer([], [id]) }
        return offer
    }

    /// The same, but for tasks.
    private var selectionOfferApart: SelectionBar.Offer? {
        let paste = owner.pageSelectionCanPaste(pageID)
        switch phase {
        case .idle, .opening, .editing:
            return nil
        case .strokes(let frame):
            // A board has no Ask: it is a page the assistant is shown.
            let ask = !geometry.isBoard && !frame.regionOnPage.isEmpty
            guard !frame.isEmpty else { return SelectionBar.Offer(subject: .nothing, ask: ask, paste: paste) }
            let alone = selectedAlone, isPhoto = alone?.payload.kind == .image
            return SelectionBar.Offer(
                subject: .items, ask: ask, writing: hasWriting(frame.strokes), colors: selectedColors.shown, resize: true,
                copy: copyableSelection != nil, cut: canCutSelection, paste: paste,
                lock: alone != nil || selectedLeaf != nil, removeBackground: isPhoto, crop: isPhoto, editLink: selectedLink != nil, export: geometry.isBoard, toShape: selectedDrawing != nil
            )
        case .resizing:
            let alone = selectedAlone, isPhoto = alone?.payload.kind == .image
            return SelectionBar.Offer(
                subject: .resizing, copy: true, cut: canCutSelection, paste: paste,
                lock: alone != nil || selectedLeaf != nil, removeBackground: isPhoto, crop: isPhoto, export: geometry.isBoard
            )
        case .selected(let id, let frame):
            guard !frame.isLocked else { return nil }
            guard !frame.isNote else { return SelectionBar.Offer(subject: .note) }
            let layer = layers.first { $0.id == id }
            if let tape = layer?.tape {
                return SelectionBar.Offer(
                    subject: .tape(.init(colors: TapeLayer.papers, chosen: tape.color), isLifted: tape.isLifted),
                    copy: copyableSelection != nil, cut: canCutSelection, paste: paste, lock: true, export: geometry.isBoard
                )
            }
            if let layer, layer.shape != nil || layer.arrow != nil {
                return SelectionBar.Offer(
                    subject: .shape(types: !geometry.isBoard, hasWords: layer.words != nil), colors: selectedColors.shown,
                    copy: copyableSelection != nil, cut: canCutSelection, paste: paste, lock: true, export: geometry.isBoard
                )
            }
            if let layer, layer.table != nil { return offer(for: layer, picked: frame.picked, paste: paste) }
            if let note = layer?.sticky {
                return SelectionBar.Offer(
                    subject: note.isFolded ? .foldedNote : .sticky(.init(colors: StickyNote.papers, chosen: note.color), types: !geometry.isBoard),
                    copy: copyableSelection != nil, cut: canCutSelection, paste: paste, lock: !note.isFolded, export: geometry.isBoard
                )
            }
            return SelectionBar.Offer(
                subject: .items, colors: selectedColors.shown, copy: copyableSelection != nil, cut: canCutSelection, paste: paste,
                lock: true, removeBackground: layer?.payload.kind == .image, crop: layer?.payload.kind == .image, editLink: selectedLink != nil, export: geometry.isBoard
            )
        }
    }

    private func offer(for layer: Layer, picked: TablePart?, paste: Bool) -> SelectionBar.Offer? {
        guard let table = layer.table else { return nil }
        let colors = TableLook.colors.map { NamedColor(name: $0.name, color: TableLook.shown($0.color, on: appearance)) }
        func paper(_ color: RGBA8?) -> SelectionBar.Offer.Paper { .init(colors: colors, chosen: color.map { TableLook.shown($0, on: appearance) }) }
        let subject: SelectionBar.Offer.Subject? = switch picked {
        case nil: .table(.init(rows: table.rows.count, columns: table.columns.count, hasHeader: table.hasHeader, isWide: layer.isWider(than: geometry)))
        case .row(let row)?: table.index(of: row).map { .row(row, at: $0, of: table.rows.count, paper(table.rows[$0].color)) }
        case .column(let column)?: table.index(of: column).map {
            .column(column, at: $0, of: table.columns.count, paper(table.columns[$0].color), table.columns[$0].alignment, types: !geometry.isBoard)
        }
        }
        guard let subject else { return nil }
        guard picked == nil else { return SelectionBar.Offer(subject: subject) }
        return SelectionBar.Offer(
            subject: subject, copy: copyableSelection != nil, cut: canCutSelection, paste: paste, lock: true, export: geometry.isBoard
        )
    }

    func performSelectionAction(_ action: SelectionAction) {
        guard !isStrokeInFlight else { return }
        awaitedCopies = nil
        // Whatever else is done to the selection is done to what is seen.
        let wasWritingUp = isWritingUp
        if wasWritingUp { owner.pageDidPutWritingAway(pageID, keeping: true) }
        switch action {
        case .writing:
            guard !wasWritingUp else { return }
            // The card is a floating panel, so the zoom window goes for it
            // and takes what was selected in it along: the same is selected
            // on the page instead.
            if isShownInCloseUp, case .strokes(let frame) = phase {
                isAtCloseUp = false
                showLasso(strokes: frame.strokes, layers: frame.layers, bounds: frame.boundsOnPage, outline: frame.outlineOnPage)
                showSelectionBar()
            }
            guard let selectionBar, case .strokes(let frame) = phase else { return }
            owner.pageDidRequestWriting(pageID, frame.selection, from: selectionBar, around: selectionBar.convert(frame.regionOnPage, from: pageView))
            return
        case .paste:
            owner.pageSelectionClipboard(pageID, action)
            return
        case .deselect:
            clearSelection()
            return
        case .ask:
            // The region is what is asked about, so one round nothing the
            // lasso takes, such as print on a PDF page, asks too.
            hideSelectionBar()
            if case .strokes(let frame) = phase { frame.askRequested() }
            return
        default:
            break
        }
        guard let selection else { return }
        switch action {
        case .copy, .cut:
            owner.pageSelectionClipboard(pageID, action)
        case .export:
            owner.pageDidRequestExport(pageID, selection)
        case .saveElement:
            owner.pageDidRequestElement(pageID, selection)
        case .makeCard:
            owner.pageDidRequestCard(pageID, selection)
        case .move(let ply):
            // The crossing that answers takes the selection down.
            _ = owner.pageDidMove(pageID, selection, to: ply)
        case .delete:
            if case .selected(_, let frame) = phase, let picked = frame.picked { return performSelectionAction(.table(.delete(picked))) }
            deleteSelection()
        case .table(let edit):
            guard case .selected(let id, let frame) = phase, owner.pageDidEditTable(pageID, layer: id, edit) else { return }
            if case .delete = edit {
                frame.picked = nil
                showSelectionBar()
            }
        case .duplicate:
            let offset = 16 / selectionZoom
            let move = PageSpaceTransform(CGAffineTransform(translationX: offset, y: offset))
            if case .accepted(let copies) = owner.pageDidEditSelection(pageID, selection, edit: .duplicate(move)) {
                selectCopies(copies)
            }
        case .toShape:
            if case .accepted(let shape) = owner.pageDidEditSelection(pageID, selection, edit: .toShape) { selectCopies(shape) }
        case .makeTask(let eachLine):
            mark(selection, .makeTask(eachLine: eachLine))
        case .tick(let isDone):
            mark(selection, .tick(isDone))
        case .due(let day):
            mark(selection, .due(day))
        case .removeTask:
            mark(selection, .unmakeTask)
        case .chooseDay:
            guard let selectionBar else { return }
            choosesColors = true
            owner.pageDidRequestTaskDay(pageID, selectionBar.offer.tasks?.due, from: selectionBar.menuAnchor) { [weak self] day in
                self?.performSelectionAction(.due(day))
            }
        case .front:
            restack(selection, by: .bringToFront)
        case .back:
            restack(selection, by: .sendToBack)
        case .colors:
            guard let selectionBar else { return }
            choosesColors = true
            owner.pageDidRequestColors(pageID, selectedColors, from: selectionBar.colorAnchor) { [weak self] color in
                self?.performSelectionAction(.color(color))
            }
        case .color(let color):
            guard case .accepted(let recolored) = editSelection(selection, .recolor(color.ink, highlights: color.highlight)) else { return }
            if case .strokes(let frame) = phase { frame.adoptStrokes(recolored.strokeIDs) }
            selectionBar?.show([selectedColors.areHighlights ? color.highlight : appearance.draws(color.ink)])
        case .paper(let color):
            _ = editSelection(selection, .recolor(color))
        case .lift(let isLifted):
            if case .selected(let id, _) = phase, let strip = layers.first(where: { $0.id == id }) { lift([strip], isLifted) }
        case .type:
            guard case .selected(let id, _) = phase else { return }
            clearSelection()
            phase = .opening
            openedAt = nil
            owner.pageDidRequestTextEdit(pageID, layer: id)
        case .fold(let isFolded):
            guard case .selected(let id, _) = phase, let note = layers.first(where: { $0.id == id }) else { return }
            if isFolded { fold(note) } else { self.open(note) }
        case .resize:
            resizeSelection()
        case .lock:
            // A page's paper is what is locked: ink never is.
            let frame = frameAlone ?? selectedLeaf.map(select)
            hideSelectionBar()
            frame?.lockRequested(true)
        case .removeBackground:
            let frame = frameAlone
            hideSelectionBar()
            frame?.removeBackgroundRequested()
        case .crop:
            // It comes up over the bar, which is there again after it.
            frameAlone?.cropRequested()
        case .editLink:
            // Put down, not held under what comes up: a loop round a link
            // that is then removed would stay round nothing.
            guard let selectedLink else { return }
            clearSelection()
            owner.pageDidRequestLinkTarget(pageID, layer: selectedLink)
        case .keepAsText:
            hideSelectionBar()
            if case .selected(_, let frame) = phase { frame.onKeepRequested?() }
        case .paste, .deselect, .ask, .writing:
            break
        }
    }

    /// An edit of the tasks in the selection, which stays, with their circles
    /// in it or without them. Its menu says what they are now.
    private func mark(_ selection: CanvasSelection, _ edit: SelectionEdit) {
        guard case .accepted(let marked) = editSelection(selection, edit) else { return }
        if case .strokes(let frame) = phase { frame.adoptStrokes(marked.strokeIDs) }
        if let offer = selectionOffer { selectionBar?.refreshMenu(with: offer) }
    }

    // MARK: The selection's writing

    /// Whether any of `strokes` could be writing, for Writing to be offered.
    private func hasWriting(_ strokes: Set<StrokeID>) -> Bool {
        HandwrittenLines.mayBe(in: ink.strokes.lazy.filter { strokes.contains($0.id) })
    }

    /// The card is up, or gone. While it is, the toolbar stays with its
    /// button lit, and a touch on the page puts the card away and does no
    /// more.
    func showWriting(_ isUp: Bool) {
        isWritingUp = isUp
        selectionBar?.isWritingUp = isUp
    }

    /// Where the card's writing and the toolbar are in this view. While the
    /// writing is straightened there is no toolbar, only the writing where
    /// its words are now.
    var writingPlace: (bar: CGRect, around: CGRect)? {
        guard isWritingUp, case .strokes(let frame) = phase else { return nil }
        view.layoutIfNeeded()
        if selectionBar == nil, let straightened {
            let strokes = Dictionary(uniqueKeysWithValues: ink.strokes.map { ($0.id, $0.bounds) })
            let words = straightened.reduce(CGRect.null) { all, word in word.strokes.reduce(all) { $0.union(strokes[$1]?.applying(word.move) ?? .null) } }
            let around = view.convert(words, from: pageView)
            return (around, around)
        }
        let around = view.convert(frame.regionOnPage, from: pageView)
        guard let selectionBar, !selectionBar.isHidden else { return (around, around) }
        return (view.convert(selectionBar.bounds, from: selectionBar), around)
    }

    /// The selection's words drawn where `groups` have them, a slider's move
    /// at a time: the renderer has their ink already and is given only where
    /// it goes. The toolbar and the lasso's line go meanwhile, since they are
    /// round where the writing was.
    func straighten(_ groups: [CarriedStrokes], over seconds: Double) {
        guard case .strokes(let frame) = phase, !isStrokeInFlight else { return }
        returning?.cancel()
        returning = nil
        let words = groups.map(\.strokes), isNew = words != straightened?.map(\.strokes)
        straightened = groups
        if isNew {
            let strokes = Dictionary(uniqueKeysWithValues: ink.strokes.map { ($0.id, $0) })
            lift(words.map { $0.compactMap { strokes[$0] } }, Set(words.joined()))
        }
        if frame.isUserInteractionEnabled {
            frame.isUserInteractionEnabled = false
            selectionBar?.dismiss()
            selectionBar = nil
            CanvasMotion.fade(over: Motion.fadeOut) { frame.alpha = 0 }
        }
        surface.renderer.moveFloating(to: groups.map { InkMove(keepingWidth: $0.move) }, over: seconds)
    }

    func finishWriting(_ edit: SelectionEdit?, over seconds: Double) -> Bool {
        guard case .strokes(let frame) = phase, !isStrokeInFlight else { return false }
        if let edit, case .accepted(let made) = editSelection(frame.selection, edit) {
            returning?.cancel()
            showWriting(false)
            clearSelection()
            selectCopies(made)
            return true
        }
        guard let words = straightened else { return edit == nil }
        surface.renderer.moveFloating(to: words.map { _ in InkMove(.identity) }, over: seconds)
        let landing = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.putWritingBack() } }
        returning = landing
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: landing)
        CanvasMotion.fade(over: Motion.fadeIn) { frame.alpha = 1 }
        frame.isUserInteractionEnabled = true
        showSelectionBar()
        return edit == nil
    }

    /// The page has its ink whole again, wherever the words had got to.
    private func putWritingBack() {
        returning?.cancel()
        returning = nil
        guard straightened != nil else { return }
        straightened = nil
        landInk()
    }

    /// Front or Back. Ink that moved in the order is new strokes, which the
    /// selection goes on holding.
    private func restack(_ selection: CanvasSelection, by edit: SelectionEdit) {
        guard case .accepted(let moved) = editSelection(selection, edit) else { return }
        switch phase {
        case .strokes(let frame):
            frame.adoptStrokes(moved.strokeIDs)
        case .resizing(var items, let frame):
            items.strokes = moved.strokeIDs
            phase = .resizing(items, view: frame)
        case .idle, .opening, .editing, .selected:
            break
        }
    }

    /// The selection moves to what Duplicate made, in a box that fits it: the
    /// lasso's outline is where the originals were gathered, and says nothing
    /// about the copies. Copied layers arrive with their composite, so until
    /// then the originals stay selected, and anything the person does
    /// meanwhile keeps the copies from taking the selection.
    private func selectCopies(_ copies: CanvasSelection) {
        // A stroke has begun since they were asked for: nothing is put up
        // under the Pencil.
        guard !isStrokeInFlight else {
            awaitedCopies = nil
            return
        }
        let copiedLayers = layers.filter { copies.layerIDs.contains($0.id) }
        guard copiedLayers.count == copies.layerIDs.count else {
            awaitedCopies = copies
            return
        }
        awaitedCopies = nil
        if case .layer = copies, let copy = copiedLayers.first {
            select(copy)
            return
        }
        guard let bounds = bounds(ofInk: copies.strokeIDs, layers: copiedLayers) else { return }
        showLasso(strokes: copies.strokeIDs, layers: copiedLayers.map(\.id), bounds: bounds, outline: nil)
    }

    /// Whether something is selected, or a text box is open, for Escape.
    var canPutDown: Bool {
        switch phase {
        case .editing, .selected, .strokes, .resizing: true
        case .idle, .opening: false
        }
    }

    func putDown() {
        commitTextEditing()
        clearSelection()
    }

    /// Something Insert put on the page, selected as soon as the composite
    /// that names it is here, unless the person has done something else by
    /// then.
    func selectInserted(_ selection: CanvasSelection) {
        clearSelection()
        // It went on the page itself, wherever the hand was last.
        isAtCloseUp = false
        selectCopies(selection)
    }

    /// Whether the question about what the lasso is round is being worked on.
    /// It is that lasso's: one drawn after it has none.
    func showAsking(_ isWorking: Bool) {
        if case .strokes(let frame) = phase { frame.isWorking = isWorking }
    }

    private func positionSelectionBar() {
        guard let bar = selectionBar else { return }
        let rect: CGRect, host = selectionHost
        var grips: [CGRect] = []
        switch phase {
        case .strokes(let frame): rect = host.convert(frame.regionOnPage, from: frame.superview ?? pageView)
        case .selected(_, let frame), .resizing(_, let frame):
            rect = host.convert(frame.occupied, from: frame)
            grips = frame.grips.map { host.convert($0, from: frame) }
        case .idle, .opening, .editing: return
        }
        let clear = selectionRoom
        let visible = rect.intersection(clear)
        bar.isHidden = visible.isNull || rect.width == 0 && rect.height == 0
        guard !bar.isHidden else { return }
        let area = clear.insetBy(dx: SelectionBar.gap, dy: SelectionBar.gap)
        let x = min(max(visible.midX - bar.bounds.width / 2, area.minX), area.maxX - bar.bounds.width)
        let above = rect.minY - SelectionBar.gap - bar.bounds.height
        let below = rect.maxY + SelectionBar.gap
        // Under the selection, where the hand that made it is, or over it.
        // One that fills the screen has it on top of it, where it leaves the
        // rotate control and the corners alone: they would lose their touch
        // to it.
        let size = bar.bounds.size
        let onIt = [area.maxY - size.height] + grips.prefix(1).flatMap { [$0.minY - SelectionBar.gap - size.height, $0.maxY + SelectionBar.gap] } + [area.minY]
        let fits = ([below, above] + onIt).filter { $0 >= area.minY && $0 <= area.maxY - size.height }
        func isClear(_ y: CGFloat, of grips: some Sequence<CGRect>) -> Bool {
            let place = CGRect(origin: CGPoint(x: x, y: y), size: size)
            return !grips.contains { $0.intersects(place) }
        }
        let y = fits.first { isClear($0, of: grips) } ?? fits.first { isClear($0, of: grips.prefix(1)) } ?? area.minY
        bar.frame.origin = CGPoint(x: x, y: y)
    }

    /// Whether a handle of the selection is within `reach` of a point in the
    /// canvas's view, wherever the page ends.
    func selectionTakes(_ point: CGPoint, within reach: LayerSelectionView.Reach) -> Bool {
        guard !isShownInCloseUp else { return false }
        return switch phase {
        case .selected(_, let frame), .resizing(_, let frame): frame.takes(view.convert(point, to: frame), within: reach)
        case .idle, .opening, .editing, .strokes: false
        }
    }

    private func hideSelectionBar() {
        awaitedCopies = nil
        // The card hangs from it.
        if isWritingUp, straightened == nil { owner.pageDidPutWritingAway(pageID, keeping: false) }
        selectionBar?.dismiss()
        selectionBar = nil
    }

    /// Color's choices, or a calendar, were put up over the page for the
    /// selection.
    private var choosesColors = false

    /// Whether this touch is the one putting away what the toolbar has up
    /// over the page, its menu or Color's choices. The system lets the
    /// touch through to the page, where it would take down the selection
    /// they are for. What is presented is asked for the choices, since they
    /// can be put away from elsewhere too.
    private func takesOverlayDown() -> Bool {
        if selectionBar?.hasMenuOut == true { return true }
        if isWritingUp {
            owner.pageDidPutWritingAway(pageID, keeping: true)
            return true
        }
        guard choosesColors else { return false }
        choosesColors = false
        return view.window?.rootViewController?.presentedViewController != nil
    }

    private var closingTap = ClosingTap()

    /// Something on another page is selected now. Writing this page has up is
    /// kept, as a touch beside it keeps it.
    func letSelectionGo() {
        guard selection != nil, !isStrokeInFlight else { return }
        if isWritingUp { owner.pageDidPutWritingAway(pageID, keeping: true) }
        awaitedCopies = nil
        clearSelection()
    }

    private func clearSelection() {
        choosesColors = false
        putWritingBack()
        hideSelectionBar()
        surface.renderer.setMoving([])
        clearArrows()
        liftedArrow = nil
        movingRequest = nil
        heldMove = nil
        landedMove = .identity
        switch phase {
        case .selected(_, let frame):
            frame.leave()
            phase = .idle
        case .strokes(let frame):
            frame.removeFromSuperview()
            surface.renderer.setFloating([])
            phase = .idle
        case .resizing(_, let frame):
            endGuides()
            surface.renderer.setFloating([])
            frame.leave()
            phase = .idle
        case .idle, .opening, .editing:
            break
        }
        reportStyled()
    }

    package func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
    ) -> Bool {
        true
    }

    /// Caret placement and selection inside the live box are the text
    /// view's. This also kills the re-begin loop where a tap in the open
    /// box's own rect would request the layer already open.
    package func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        // A selection has its frame in one view of the page and a text box is
        // on the page itself: a touch in the other view is nowhere near them.
        let isElsewhere = isInCloseUp(gestureRecognizer) != isShownInCloseUp
        if isPress(gestureRecognizer) {
            switch phase {
            case .opening, .editing: return false
            case .idle, .selected, .strokes, .resizing: break
            }
            let point = place(of: gestureRecognizer)
            if isReading || isLaser { return !pencilIsNear && (typedLink(at: point) != nil || pdfLink(at: point) != nil) }
            return held(at: point) != nil || (!pencilIsNear && pdfLink(at: point) != nil)
        }
        guard !isInput(gestureRecognizer), !isElsewhere else { return true }
        let reach: LayerSelectionView.Reach = isPencilTap(gestureRecognizer) ? .pencil : .finger
        if isFingerTap(gestureRecognizer) || isPencilTap(gestureRecognizer) {
            switch phase {
            case .selected(_, let frame) where frame.takes(gestureRecognizer.location(in: frame), within: reach): return false
            case .strokes(let frame) where frame.point(inside: gestureRecognizer.location(in: frame), with: nil): return false
            case .resizing(_, let frame) where frame.takes(gestureRecognizer.location(in: frame), within: reach): return false
            default: break
            }
        }
        switch phase {
        case .idle, .opening:
            return true
        case .editing(_, let view):
            return !view.takes(gestureRecognizer.location(in: view))
        case .selected(_, let frame), .resizing(_, let frame):
            // The frame has its own tap, which opens the menu. This one would
            // otherwise re-select the object under it, or clear it.
            return !frame.takes(gestureRecognizer.location(in: frame), within: reach)
        case .strokes(let frame):
            return !frame.point(inside: gestureRecognizer.location(in: frame), with: nil)
        }
    }

    /// A Pencil touch that lands on the open box or on a selection frame is
    /// that view's: the Pencil's recognizer never sees it, so a drag on a
    /// frame moves the frame and draws nothing.
    package func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        if owner.sideTabsTake(touch) { return false }
        // Under the text tool the Pencil only taps, and no use of it ends.
        if touch.type == .pencil { usedLast = CACurrentMediaTime() } else if owner.rulerTakes(touch) { return false }
        if isPress(gestureRecognizer) { fingerLanded = touch.timestamp }
        // The hand that holds the Pencil doesn't point.
        if gestureRecognizer === laserFinger { return !pencilIsNear && !isPencilOver && touch.majorRadius <= TwoFingerTap.fingertip }
        if isPencilTap(gestureRecognizer) && !isReading && (isLassoTool || (temporaryTool != nil && isHoldingPen)) { return false }
        #if targetEnvironment(simulator)
        if isFingerTap(gestureRecognizer) && !isReading && (isLassoTool || isBucket || isTape) && touch.type == .direct { return false }
        #endif
        guard isInput(gestureRecognizer), !isLaser else { return true }
        if touch.type == .pencil, temporaryTool != nil, isHoldingPen { return true }
        guard isInCloseUp(gestureRecognizer) == isShownInCloseUp else { return true }
        switch phase {
        case .idle, .opening:
            return true
        case .editing(_, let view):
            return !view.takes(touch.location(in: view))
        case .selected(_, let frame), .resizing(_, let frame):
            return !frame.takes(touch)
        case .strokes(let frame):
            return !frame.point(inside: touch.location(in: frame), with: nil)
        }
    }

    // MARK: - The Pencil

    /// A touch as the engine takes it: in page points, its time in seconds,
    /// its force as a fraction of the most the Pencil can report. A finger
    /// has no force and draws at ordinary pressure.
    private func sample(_ touch: UITouch) -> PenSample {
        let page = handView
        var point = touch.preciseLocation(in: page)
        // Ink stops at the board's edge: past it there is no tile.
        if geometry.isBoard { point = Self.onBoard(point) }
        return Self.sample(touch, at: point, in: page)
    }

    static func sample(_ touch: UITouch, at point: CGPoint, in view: UIView) -> PenSample {
        let force: Float = touch.type == .pencil && touch.maximumPossibleForce > 0
            ? Float(touch.force / touch.maximumPossibleForce)
            : PenSample.ordinaryForce
        let estimated = touch.type == .pencil && touch.estimatedPropertiesExpectingUpdates.contains(.force)
        return PenSample(
            x: Float(point.x), y: Float(point.y), t: touch.timestamp, force: force,
            altitude: Float(touch.altitudeAngle),
            azimuth: Float(touch.azimuthAngle(in: view)),
            roll: touch.type == .pencil ? Float(touch.rollAngle) : 0,
            forceUpdate: estimated ? touch.estimationUpdateIndex?.intValue : nil
        )
    }

    /// The Pencil's final forces for samples a stroke drew with estimates:
    /// the widths they reach are drawn again. Only a pen
    /// stroke reads force.
    private func forcesArrived(_ touches: [UITouch]) {
        guard case .drawing = toolUse, case .pen = use else { return }
        let updates = Self.forces(of: touches)
        if !updates.isEmpty { surface.renderer.updateForces(updates) }
    }

    static func forces(of touches: [UITouch]) -> [(number: Int, force: Float)] {
        touches.compactMap { touch in
            guard touch.type == .pencil, touch.maximumPossibleForce > 0,
                  !touch.estimatedPropertiesExpectingUpdates.contains(.force),
                  let number = touch.estimationUpdateIndex?.intValue
            else { return nil }
            return (number, Float(touch.force / touch.maximumPossibleForce))
        }
    }

    func received(_ phase: InkInputRecognizer.Phase, real: [PenSample], predicted: [PenSample] = [], pencil: Bool) {
        if pencil || pencilIsDown { notePencil(phase) }
        if phase == .ended, let last = real.last { lifted = CGPoint(x: Double(last.x), y: Double(last.y)) }
        switch phase {
        case .began: toolBegan(real, predicted: predicted, pencil: pencil)
        case .moved: toolMoved(real, predicted: predicted)
        case .ended: toolEnded(real)
        case .cancelled: toolCancelled()
        }
    }

    /// The Pencil touched the page with the tool in hand. Samples are in
    /// page points; this and the three after it are what the recognizer
    /// drives, and what a test drives without a Pencil.
    private var isLassoTool: Bool {
        if case .lasso = tool { true } else { false }
    }

    private var isBucket: Bool {
        if case .bucket = tool { true } else { false }
    }

    private var isTape: Bool {
        if case .tape = tool { true } else { false }
    }

    private var isLaser: Bool {
        if case .laser = tool { true } else { false }
    }

    private var isHoldingPen: Bool {
        if case .pen(let pen, _, _) = tool { !pen.kind.isHighlighter } else { false }
    }

    func toolBegan(_ real: [PenSample], predicted: [PenSample] = [], pencil: Bool = true) {
        guard toolUse == .idle, let first = real.first else { return }
        owner.pageTakesOver(pageID)
        // A note still opening is open to what is written on it.
        folds.finish()
        onToolBegan?()
        clearFoundMark()
        if takesOverlayDown() {
            toolUsesBegun &+= 1
            toolUse = .drawing(toolUsesBegun)
            use = .dismissed
            return
        }
        closingTap.began(at: first, in: view.window)
        // A text begun by a double tap is open with a pen in hand: the
        // Pencil beside it goes back to drawing.
        commitTextEditing()
        hideSelectionBar()
        let start: Use
        let useTool: CanvasTool
        if pencil, isHoldingPen, let armed = temporaryTool {
            temporaryTool = nil
            owner.pageUsedTemporaryTool()
            useTool = armed
        } else {
            useTool = tool
        }
        // A picture or words picked up are put down by writing, as they are by
        // a tap beside them.
        if case .selected = phase, useTool.marks { clearSelection() }
        if case .pen = useTool, case .strokes(let frame) = phase {
            clearSelection()
            if frame.fromCircle {
                toolUsesBegun &+= 1
                toolUse = .drawing(toolUsesBegun)
                use = .dismissed
                hideHoverDot()
                return
            }
        }
        switch useTool {
        case .text, .laser:
            return
        case .pen(let pen, let straightens, let hold):
            rulerLine = line(for: pen, from: CGPoint(x: Double(first.x), y: Double(first.y)))
            surface.renderer.begin(LiveStroke(pen: pen), inCloseUp: isAtCloseUp)
            surface.renderer.add(alongRuler(real))
            surface.renderer.predict(alongRuler(predicted))
            var holding: HoldUse?
            if rulerLine == nil, straightens || hold != nil {
                var tracked = HoldUse(first, straightens: straightens, hold: hold, at: CACurrentMediaTime())
                _ = tracked.track(real, stillness: holdStillness, now: CACurrentMediaTime())
                holding = tracked
                if let hold {
                    startHoldTicker()
                    nib.prepare()
                    if hold.selectsByPress {
                        let point = CGPoint(x: Double(first.x), y: Double(first.y))
                        let reach = Self.pressReach / Double(handZoom)
                        if let ring = RingPress.ring(under: point, in: seenInk, reach: reach) {
                            press = RingPress(ring: ring, first: first, at: CACurrentMediaTime())
                        }
                    }
                }
            }
            start = .pen(pen, holding)
        case .bucket(let color):
            let point = CGPoint(x: Double(first.x), y: Double(first.y))
            pressBucket(color, at: point)
            start = .bucket(point)
        case .eraser(let eraser):
            let point = CGPoint(x: Double(first.x), y: Double(first.y))
            start = .erase(EraseUse(eraser, at: point, ink: ink, covers: covers, zoom: Double(handZoom)))
        case .lasso(let shape):
            clearSelection()
            styleLassoLine()
            handView.layer.addSublayer(lassoLine)
            start = .lasso(shape, [])
        case .tape(let color):
            let point = CGPoint(x: Double(first.x), y: Double(first.y)), zoom = Double(handZoom)
            start = .tape(TapeUse(
                color: color, start: point, strip: TapeStrip(lines: lines, onBoardAt: geometry.isBoard ? zoom : nil), over: strip(at: point)?.id
            ))
        }
        toolUsesBegun &+= 1
        toolUse = .drawing(toolUsesBegun)
        use = start
        hideHoverDot()
        if case .pen = start { return }
        continueUse(real)
    }

    func toolMoved(_ real: [PenSample], predicted: [PenSample] = []) {
        guard case .drawing = toolUse else { return }
        closingTap.stillCloses(real, zoom: handZoom)
        if case .pen(let pen, var holding?) = use {
            if press != nil {
                // A press on a loop: the ink goes on as it comes and the
                // hold keeps count, but nothing turns while it lasts.
                pressing(real)
                if case .circled = use { return }
                surface.renderer.add(real)
                surface.renderer.predict(predicted)
                _ = holding.track(real, stillness: holdStillness, now: CACurrentMediaTime())
                use = .pen(pen, holding)
                return
            }
            guard !follow(pen, &holding, real, predicted: predicted) else { return }
            use = .pen(pen, holding)
        } else if case .pen = use {
            surface.renderer.add(alongRuler(real))
            surface.renderer.predict(alongRuler(predicted))
        } else {
            continueUse(real)
        }
    }

    /// The ruler's line for a stroke of `pen` that begins at `point`.
    private func line(for pen: Pen, from point: CGPoint) -> RulerLine? {
        owner.rulerLine(
            on: pageID, at: point, halfWidth: CGFloat(pen.widthPoints) / 2, limit: geometry.isBoard ? geometry.rect : nil, inZoomWindow: isAtCloseUp
        )
    }

    private func alongRuler(_ samples: [PenSample]) -> [PenSample] {
        guard let rulerLine else { return samples }
        return samples.map(rulerLine.takes)
    }

    /// How far the Pencil may drift and still be resting, in page points at
    /// the zoom drawn at.
    private var holdStillness: Double { StraightLine.stillness / Double(handZoom) }

    /// How near a held shape's end must come to another's to meet it, in
    /// page points at the zoom drawn at.
    private var joinReach: Double { ShapeJoin.reach / Double(handZoom) }

    private func startHoldTicker() {
        holdTicker?.invalidate()
        let ticker = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.holdTick() }
        }
        RunLoop.main.add(ticker, forMode: .common)
        holdTicker = ticker
    }

    private func stopHoldTicker() {
        holdTicker?.invalidate()
        holdTicker = nil
    }

    /// A frame with the Pencil still: the stroke is turned once it has
    /// rested long enough, and then the ticker's work is done.
    private func holdTick() {
        guard case .drawing = toolUse, case .pen(let pen, var holding?) = use else {
            stopHoldTicker()
            return
        }
        if press != nil {
            pressing([])
            return
        }
        guard holding.tick(now: CACurrentMediaTime()) else { return }
        if circle(holding) { return }
        turn(pen, &holding)
        use = .pen(pen, holding)
        if holding.isTurned { stopHoldTicker() }
    }

    /// One move of a stroke a hold may turn: drawn as it comes until the
    /// Pencil has rested long enough, then turned, and after that a
    /// straight line's end and an open shape's go with the Pencil while a
    /// closed shape stays as it was read. True when the rest made the
    /// stroke a loop that selects, which is then the use.
    private func follow(_ pen: Pen, _ holding: inout HoldUse, _ real: [PenSample], predicted: [PenSample]) -> Bool {
        let wasTurned = holding.isTurned
        let due = holding.track(real, stillness: holdStillness, now: CACurrentMediaTime())
        guard wasTurned, let turned = holding.turned else {
            surface.renderer.add(real)
            surface.renderer.predict(predicted)
            if due {
                if circle(holding) { return true }
                turn(pen, &holding)
            }
            return false
        }
        guard !real.isEmpty else { return false }
        if let shape = turned.shape {
            guard shape.isOpen else { return false }
            shape.follow(to: holding.last)
            if var join = turned.join {
                join.follow(shape, within: joinReach)
                holding.rejoin(join)
            }
            surface.renderer.restart(shape.stroke(pen, like: turned.like))
        } else {
            surface.renderer.restart(StraightLine.stroke(pen, from: holding.first, to: holding.last))
        }
        return false
    }

    /// Circle to select, at the rest: a stroke the recogniser reads as a
    /// closed loop, round ink the lasso would take, stops being a stroke and
    /// becomes the lasso's line, and what it caught is selected at the lift.
    /// Read before draw and hold, so a ring round writing selects it and a
    /// ring round nothing is a circle. True when it did; then the use is
    /// the loop.
    private func circle(_ holding: HoldUse) -> Bool {
        guard holding.selects, !holding.straightens, !holding.isTurned else { return false }
        let loop = surface.renderer.liveSamples().map(\.point)
        guard CircleReading.isCircle(loop) else { return false }
        let caught = Self.strokes(in: loop, of: seenInk)
        guard !caught.isEmpty else { return false }
        stopHoldTicker()
        surface.renderer.cancel()
        styleLassoLine()
        let path = CGMutablePath()
        path.addLines(between: loop)
        path.closeSubpath()
        lassoLine.path = path
        handView.layer.addSublayer(lassoLine)
        use = .circled(loop, caught, removing: nil)
        nib.selected(at: CGPoint(x: Double(holding.last.x), y: Double(holding.last.y)))
        TNLog.event(.canvas, "a loop held round \(caught.count) strokes selected them on page \(pageID)")
        return true
    }

    /// How near a loop's line the nib must come down for a press to be on
    /// it, in screen points from the line's edge: a fingertip's width, so a
    /// press lands without aiming.
    static let pressReach: Double = 24

    /// How far a pressing Pencil may drift, in page points at the zoom.
    private var pressStillness: Double { RingPress.drift / Double(handZoom) }

    /// One move or frame of a press on a loop that has landed. Once the nib
    /// has waited, the loop itself turns into the lasso's line: its ink goes
    /// from the page, and round from where it was drawn from, the line in
    /// the accent's dashes takes over from it at the weight of the stroke,
    /// or of a bold lasso line if the stroke is finer. When that has gone
    /// round, the loop is the lasso, and the use is the loop. Moving away
    /// puts the loop back as it was, and the stroke goes on as ink.
    private func pressing(_ real: [PenSample]) {
        guard var live = press else { return }
        switch live.step(real, stillness: pressStillness, now: CACurrentMediaTime()) {
        case .waiting:
            press = live
        case .shows:
            press = live
            showPress(live, from: 0)
        case .leaves:
            press = nil
            if live.isShown { endPress() }
        case .completes:
            press = nil
            stopHoldTicker()
            surface.renderer.cancel()
            if !live.isShown { showPress(live, from: 1) }
            pressInk.removeFromSuperlayer()
            lassoLine.removeAnimation(forKey: Self.pressRound)
            let path = CGMutablePath()
            path.addLines(between: live.line)
            path.closeSubpath()
            lassoLine.path = path
            use = .circled(live.loop, live.caught, removing: live.ring)
            nib.selected(at: CGPoint(x: Double(live.first.x), y: Double(live.first.y)))
            TNLog.event(.canvas, "a press on a loop round \(live.caught.count) strokes selected them on page \(pageID)")
        }
    }

    /// The loop as it turns: its ink, drawn here in place of the page's and
    /// eaten from its start, and the lasso's line growing behind it.
    private func showPress(_ live: RingPress, from progress: Double) {
        var shown = ink
        shown.strokes.removeAll { $0.id == live.ring }
        drawInk(shown)
        let zoom = Double(handZoom)
        let path = CGMutablePath()
        path.addLines(between: live.line)
        let width = max(live.pen.widthPoints, Self.pressLineWidth / zoom)
        pressInk.path = path
        pressInk.strokeColor = appearance.draws(live.pen).uiColor.cgColor
        pressInk.lineWidth = live.pen.widthPoints
        pressInk.strokeStart = 1
        lassoLine.path = path
        lassoLine.strokeColor = theme.accent.uiColor.cgColor
        lassoLine.lineWidth = width
        lassoLine.lineDashPattern = [NSNumber(value: 3 * width), NSNumber(value: 2 * width)]
        lassoLine.strokeEnd = 1
        if progress < 1 {
            for (layer, key) in [(pressInk, "strokeStart"), (lassoLine, "strokeEnd")] {
                let round = CABasicAnimation(keyPath: key)
                round.fromValue = progress
                round.toValue = 1
                round.duration = RingPress.turns * (1 - progress)
                layer.add(round, forKey: Self.pressRound)
            }
        }
        handView.layer.addSublayer(pressInk)
        handView.layer.addSublayer(lassoLine)
    }

    /// The press is over before the loop became the lasso: the page draws
    /// the loop again, and nothing of the press is left.
    private func endPress() {
        pressInk.removeAnimation(forKey: Self.pressRound)
        pressInk.removeFromSuperlayer()
        removeLassoLine()
        drawInk(ink)
    }

    /// The lasso's line while a press turns a loop into it, in screen
    /// points: twice the lasso's own, so it reads at a glance over ink.
    static let pressLineWidth: Double = 3

    private static let pressRound = "press"

    private func removeLassoLine() {
        lassoLine.removeAnimation(forKey: Self.pressRound)
        lassoLine.removeFromSuperlayer()
    }

    /// The Pencil has rested long enough: the stroke becomes its straight
    /// line, for a pen that straightens, or the shape the engine reads in
    /// it of the families Settings allows, at the force the hand drew with.
    /// Every stroke long enough reads as one, its lines and arcs when no
    /// clean shape fits; a dab stays as drawn until the Pencil rests
    /// somewhere else.
    private func turn(_ pen: Pen, _ holding: inout HoldUse) {
        if holding.straightens {
            let from = holding.first, rest = holding.rest
            guard hypot(Double(rest.x - from.x), Double(rest.y - from.y)) >= StraightLine.shortest else {
                holding.passOver()
                return
            }
            let drawn = surface.renderer.restart(StraightLine.stroke(pen, from: holding.first, to: holding.last))
            holding.turn(HoldUse.Turned(drawn: drawn, shape: nil, like: holding.last))
            nib.snapped(at: CGPoint(x: Double(holding.last.x), y: Double(holding.last.y)))
            TNLog.event(.canvas, "a stroke was held straight on page \(pageID)")
            return
        }
        guard holding.shapes else {
            holding.passOver()
            return
        }
        let kept = surface.renderer.liveSamples()
        guard let shape = HeldShape.read(kept.map(\.point), families: holding.families) else {
            holding.passOver()
            TNLog.event(.canvas, "a held stroke read as no shape on page \(pageID)")
            return
        }
        let forces = kept.map(\.force).sorted()
        let last = holding.last
        let like = PenSample(
            x: last.x, y: last.y, t: holding.first.t,
            force: Float(forces[forces.count / 2]) / Float(UInt16.max),
            altitude: last.altitude, azimuth: last.azimuth, roll: last.roll
        )
        var join: ShapeJoin?
        if shape.isOpen {
            var meeting = ShapeJoin(ink: ink)
            if !meeting.ends.isEmpty {
                meeting.meet(shape, within: joinReach)
                join = meeting
            }
        }
        let drawn = surface.renderer.restart(shape.stroke(pen, like: like))
        holding.turn(HoldUse.Turned(drawn: drawn, shape: shape, like: like, join: join))
        nib.snapped(at: CGPoint(x: Double(last.x), y: Double(last.y)))
        TNLog.event(.canvas, "a held stroke became a \(shape.kind) on page \(pageID)")
    }

    /// The Pencil lifted. The use's change is reported once, after the use
    /// is idle: a handler that installs, retires, or turns the page must see
    /// it so.
    func toolEnded(_ real: [PenSample]) {
        guard case .drawing = toolUse, var open = use else { return }
        if closingTap.ended(real, zoom: handZoom) { return toolCancelled() }
        if let live = press {
            press = nil
            if live.isShown {
                // Lifted while the loop was turning: it stays ink, and the
                // press leaves no dot.
                endPress()
                stopHoldTicker()
                surface.renderer.cancel()
                toolUse = .idle
                use = nil
                holdHoverAfterLift()
                finishToolUse()
                return
            }
        }
        var changed = false
        var selects = false
        var drawn: InkStroke?
        // The last move can bring the rest that makes the stroke a loop.
        if case .pen(let pen, var held?) = open {
            if follow(pen, &held, real, predicted: []), let circled = use {
                open = circled
            } else {
                open = .pen(pen, held)
            }
        }
        switch open {
        case .pen(let pen, let holding):
            stopHoldTicker()
            if holding == nil {
                surface.renderer.add(alongRuler(real))
            }
            rulerLine = nil
            // Above everything on the page, a layer just raised too.
            let created = Date(timeIntervalSince1970: Double(PageStack.time(above: ink, layers)) / 1000)
            if var stroke = surface.renderer.finish(id: StrokeID(), created: created) {
                if let turned = holding?.turned {
                    // The stroke as the hand drew it up to the hold rides
                    // the report under an identity of its own, so one undo
                    // puts it back.
                    drawn = turned.drawn.finish(id: StrokeID(), created: created).map(landed)
                    // A shape that met the pen's own shapes is one stroke
                    // with them, in the same change.
                    if let shape = turned.shape, let join = turned.join {
                        let taken = join.join(shape, pen: pen, in: ink)
                        if !taken.isEmpty || !shape.isOpen,
                           let joined = shape.stroke(pen, like: turned.like).finish(id: stroke.id, created: created) {
                            ink.strokes.removeAll { taken.contains($0.id) }
                            stroke = joined
                        }
                    }
                } else if let held = holding, held.straightens, StraightLine.isClose(stroke.samples.map(\.point)),
                   let straight = StraightLine.stroke(pen, from: held.first, to: held.last).finish(id: stroke.id, created: created) {
                    // Close to straight when it lifts: it lands as the line
                    // between its ends, the same stroke by identity and time.
                    stroke = straight
                }
                stroke = landed(stroke)
                noteWritten(stroke)
                ink.strokes.append(stroke)
                drawInk(ink)
                changed = true
                if isAtCloseUp, !pen.kind.isHighlighter, drawn == nil { wroteInCloseUp = stroke }
            }
        case .bucket:
            continueUse(real)
            if case .bucket = use { bucketTaps.lift() }
        case .erase:
            continueUse(real)
            guard case .erase(var erase) = use else { break }
            erase.end(&ink)
            // A stroke erased away is gone, not kept as an empty mask.
            if erase.changed {
                ink.strokes.removeAll { !$0.isVisible }
                drawInk(ink)
            }
            surface.renderer.setHover(nil)
            changed = erase.changed
        case .lasso:
            continueUse(real)
            lassoLine.removeFromSuperlayer()
            selects = true
            if case .lasso(let shape, let points) = use {
                if let first = points.first, points.allSatisfy({ $0 == first }), isLassoTool {
                    selectObject(at: first)
                } else {
                    finishLasso(shape, through: points)
                }
            }
        case .tape:
            continueUse(real)
            guard case .tape(let laying) = use else { break }
            if let rect = laying.rect {
                tapes.lay(over: rect)
                if !owner.pageDidLayTape(pageID, over: rect, color: laying.color) { tapes.refuseLaid() }
            } else if let strip = inSight.first(where: { $0.id == laying.over }) {
                flip(strip)
            }
        case .circled(let loop, let caught, let removing):
            lassoLine.removeFromSuperlayer()
            if let ring = removing {
                ink.strokes.removeAll { $0.id == ring }
                drawInk(ink)
                changed = true
            }
            selects = true
            selectStrokes(caught, outline: Self.lassoPath(loop), fromCircle: true)
        case .dismissed:
            break
        }
        toolUse = .idle
        use = nil
        holdHoverAfterLift()
        if changed { owner.pageDidChangeInk(pageID, ink, drawn: drawn) }
        finishToolUse()
        // The page is the person's again, so what the use selected can say
        // what may be done with it.
        if selects {
            if case .strokes(let frame) = phase, !frame.comesUp { return }
            showSelectionBar()
        }
    }

    /// Whether the Pencil is on this page with a use open.
    var isToolInUse: Bool { if case .drawing = toolUse { true } else { false } }

    /// The Pencil has rested where it landed and that is a gesture of its
    /// own: what the touch began here is taken back, and the rest of it is
    /// nothing's. False when the rest is this page's: on a loop circle to
    /// select is turning, a stroke already turned, a touch that puts a
    /// selection down, or anywhere a frame or an open box has the touch.
    func giveUpHeldTip() -> Bool {
        if isToolInUse {
            guard press == nil else { return false }
            switch use {
            case .pen(_, let holding) where holding?.isTurned != true: break
            case .bucket, .erase, .lasso, .tape: break
            case .pen, .circled, .dismissed, nil: return false
            }
            toolCancelled()
        } else {
            // With the text tool the Pencil only taps.
            guard case .text = tool, case .idle = phase else { return false }
        }
        // Lifting is not a tap any more.
        var taps = [pencilTap, closeUp?.pencilTap]
        #if targetEnvironment(simulator)
        taps += [fingerTap, closeUp?.fingerTap]
        #endif
        for tap in taps.compactMap({ $0 }) {
            tap.isEnabled = false
            tap.isEnabled = true
        }
        return true
    }

    /// The touch was cancelled: whatever the use did is undone, and nothing
    /// is reported.
    func toolCancelled() {
        guard case .drawing = toolUse else { return }
        cancelUse()
        finishToolUse()
    }

    private func cancelUse() {
        switch use {
        case .pen:
            rulerLine = nil
            stopHoldTicker()
            surface.renderer.cancel()
            if press?.isShown == true { endPress() }
            press = nil
        case .bucket:
            bucketTaps.drop()
        case .erase(let erase):
            ink = erase.before
            drawInk(ink)
            surface.renderer.setHover(nil)
        case .circled(_, _, let removing):
            lassoLine.removeFromSuperlayer()
            if removing != nil { drawInk(ink) }
        case .lasso:
            lassoLine.removeFromSuperlayer()
        case .tape:
            tapes.dropDrawn()
        case .dismissed, nil:
            break
        }
        toolUse = .idle
        use = nil
        holdHoverAfterLift()
    }

    private func continueUse(_ real: [PenSample]) {
        switch use {
        case .bucket(let start):
            let drift = Self.bucketDrift / Double(handZoom)
            if real.contains(where: { hypot(Double($0.x) - start.x, Double($0.y) - start.y) > drift }) {
                bucketTaps.drop()
                use = .dismissed
            }
        case .erase(var erase):
            let zoom = Double(handZoom)
            for sample in real {
                erase.move(to: CGPoint(x: Double(sample.x), y: Double(sample.y)), ink: &ink, minimumStep: 1 / zoom)
            }
            if erase.changedThisMove { drawInk(ink) }
            erase.changedThisMove = false
            surface.renderer.setHover(eraserOutline(radius: erase.reach, at: SIMD2(Float(erase.last.x), Float(erase.last.y)), opacity: 1))
            use = .erase(erase)
        case .lasso(let shape, var points):
            for sample in real { points.append(CGPoint(x: Double(sample.x), y: Double(sample.y))) }
            let path = CGMutablePath()
            let loop = Self.loop(shape, through: points)
            if let first = loop.first {
                path.move(to: first)
                path.addLines(between: loop)
                if shape == .rectangle { path.closeSubpath() }
            }
            lassoLine.path = path
            use = .lasso(shape, points)
        case .tape(var laying):
            guard let last = real.last else { break }
            laying.move(to: CGPoint(x: Double(last.x), y: Double(last.y)), zoom: Double(handZoom))
            if let rect = laying.rect { tapes.draw(laying.color, over: rect, and: isAtCloseUp ? closeUp?.overlay : nil) }
            use = .tape(laying)
        case .pen, .circled, .dismissed, nil:
            break
        }
    }

    // MARK: Tape

    /// The topmost strip of tape at `point` that can be seen, lifted or not.
    private func strip(at point: CGPoint) -> Layer? {
        guard let layer = inSight.last(where: { $0.placement.contains(PagePoint(x: point.x, y: point.y)) }) else { return nil }
        return layer.tape == nil ? nil : layer
    }

    /// Whether it is on the ply that is written on, and so can be changed.
    private func isWrittenOn(_ layer: Layer) -> Bool { beside == .none || layers.contains { $0.id == layer.id } }

    private func isLifted(_ strip: Layer) -> Bool { tapes.isLifting(strip.id) ?? strip.tape?.isLifted ?? false }

    /// A tap on `strip`: lifted off what it hides, or put back.
    private func flip(_ strip: Layer) { lift([strip], !isLifted(strip)) }

    private func lift(_ strips: [Layer], _ isLifted: Bool) {
        for strip in strips where !hasInkOver(strip) { tapes.move(strip, isLifted: isLifted) }
        owner.pageDidLiftTapes(pageID, Set(strips.map(\.id)), isLifted: isLifted)
        UIAccessibility.post(notification: .announcement, argument: isLifted ? "Shown" : "Hidden")
    }

    /// Whether something was written across `strip`: a strip moving over the
    /// page's picture would hide it for as long as it moved.
    private func hasInkOver(_ strip: Layer) -> Bool {
        guard let raised = strip.raised, isWrittenOn(strip) else { return true }
        let box = Self.box(round: strip.placement.affine)
        return ink.strokes.contains { $0.order >= raised && $0.bounds.intersects(box) }
            || layers.contains { ($0.raised ?? .min) >= raised && $0.tape == nil && Self.box(round: $0.placement.affine).intersects(box) }
    }

    /// Every strip on the page (`CanvasSurface.liftTapes`).
    func liftTapes(_ isLifted: Bool) {
        let strips = inSight.filter { $0.tape != nil && self.isLifted($0) != isLifted }
        if !strips.isEmpty { lift(strips, isLifted) }
    }

    // MARK: Sticky notes

    /// The folded note at `point`, which a finger need not hit exactly: its
    /// strip is as tall as a line, and shorter than a fingertip zoomed out.
    private func foldedNote(at point: CGPoint) -> Layer? {
        if let layer = Self.topmost(at: point, layers: layers) { return layer.sticky?.isFolded == true ? layer : nil }
        let reach = 44 / handZoom
        return layers.last { layer in
            guard layer.sticky?.isFolded == true else { return false }
            let strip = Self.box(round: layer.placement.affine)
            return strip.insetBy(dx: min(0, strip.width - reach) / 2, dy: min(0, strip.height - reach) / 2).contains(point)
        }
    }

    private func open(_ note: Layer) {
        clearSelection()
        folds.open(note, on: appearance) { [weak self] in
            guard let self else { return }
            owner.pageDidFoldSticky(pageID, layer: note.id, isFolded: false)
        }
    }

    private func fold(_ note: Layer) {
        clearSelection()
        folds.fold(note, on: appearance)
        owner.pageDidFoldSticky(pageID, layer: note.id, isFolded: true)
    }

    /// `stroke`, held by the note it was begun on or the cell it was written
    /// in, if it was in one.
    private func landed(_ stroke: InkStroke) -> InkStroke {
        guard layers.contains(where: \.holdsInk), let first = stroke.pagePoints.first else { return stroke }
        return layers.landing(stroke, from: first)
    }

    // MARK: Tables

    /// Strokes written in tables since the Pencil last rested, for the rows
    /// they came to the foot of.
    private var writtenInTables: [LayerID: Set<StrokeID>] = [:]
    private var growth: DispatchWorkItem?
    /// How long the Pencil is up before a row makes room, as the zoom window
    /// waits to move on.
    static let growthWait: Double = 0.4

    private func noteWritten(_ stroke: InkStroke) {
        guard let hold = stroke.hold, hold.cell != nil else { return }
        writtenInTables[hold.layer, default: []].insert(stroke.id)
    }

    /// The Pencil is up: rows make room once it has been a while.
    private func awaitGrowth() {
        guard !writtenInTables.isEmpty else { return }
        growth?.cancel()
        let next = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.makeRoom() } }
        growth = next
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.growthWait, execute: next)
    }

    /// Never while a stroke is in flight: its lift asks again.
    func makeRoom() {
        guard !isStrokeInFlight else { return }
        growth?.cancel()
        growth = nil
        let written = writtenInTables
        writtenInTables = [:]
        for (layer, strokes) in written { owner.pageDidWriteInTable(pageID, layer: layer, strokes) }
    }

    /// What a table's own frame asks of the page.
    private func connect(_ frame: LayerSelectionView, table id: LayerID) {
        frame.onPicked = { [weak self] in
            self?.showSelectionBar()
        }
        frame.onCellTapped = { [weak self] cell, point in
            guard let self else { return }
            // A board takes no words, so there a tap is the table's.
            guard !geometry.isBoard else { return toggleSelectionBar() }
            type(in: cell, of: id, at: point)
        }
        frame.onTableDragged = { [weak self] in self?.hideSelectionBar() }
        frame.onTableEdited = { [weak self] edit in
            guard let self else { return }
            if let edit { _ = owner.pageDidEditTable(pageID, layer: id, edit) }
            showSelectionBar()
        }
    }

    private func type(in cell: TableCell, of layer: LayerID, at point: CGPoint?) {
        if case .opening = phase { return }
        commitTextEditing()
        clearSelection()
        phase = .opening
        openedAt = point
        owner.pageDidRequestCell(pageID, layer: layer, cell)
    }

    /// Tab, from `cell` to the one `step` after it, a row after another. Past
    /// the last there is nothing more to type.
    private func type(after cell: TableCell, by step: Int, of layer: LayerID) {
        guard let table = layers.first(where: { $0.id == layer })?.table, let row = table.index(of: cell.row), let column = table.index(of: cell.column) else { return }
        let next = row * table.columns.count + column + step
        guard (0..<table.rows.count * table.columns.count).contains(next) else { return commitTextEditing() }
        type(in: table.cell(next / table.columns.count, next % table.columns.count), of: layer, at: nil)
    }

    /// The ink that is in sight at all.
    private var seenInk: Ink { Self.seen(ink, under: covers) }

    private static func seen(_ ink: Ink, under covers: [InkCover]) -> Ink {
        covers.isEmpty ? ink : Ink(strokes: ink.strokes.filter { !covers.hide($0) })
    }

    // MARK: Paint bucket

    /// How far the Pencil may slide and still have tapped, in screen points:
    /// a nib slips further on the glass than a finger does.
    private static let bucketDrift: Double = 24

    private func pressBucket(_ color: RGBA8, at point: CGPoint) {
        guard geometry.rect.contains(point) else { return }
        bucketTaps.press(BucketTaps.Tap(point: point, color: color))
    }

    /// A tap's answer, as one change of the ink. A fill tapped again takes the
    /// new color, and the color it has already changes nothing.
    private func fill(_ tap: BucketTaps.Tap, _ found: BucketTaps.Found) {
        let next: InkStroke, previous: RGBA8?
        switch found.answer {
        case .nothing:
            let half = Self.bucketDrift / Double(handZoom)
            owner.pageFoundNothingToFill(
                pageID, at: CGRect(x: tap.point.x, y: tap.point.y, width: 0, height: 0).insetBy(dx: -half, dy: -half), in: handView
            )
            return
        case .area(let outline, let part):
            let filled = ink.adding(fill: tap.color, outline: outline, part: part, among: found.times, above: PageStack.time(above: ink, layers))
            (ink, next, previous) = (filled.ink, layers.landing(filled.fill, from: tap.point), nil)
            ink.strokes = ink.strokes.map { $0.id == next.id ? next : $0 }
        case .fill(let id):
            guard let index = ink.strokes.firstIndex(where: { $0.id == id }), ink.strokes[index].pen.color != tap.color else { return }
            previous = ink.strokes[index].pen.color
            next = ink.strokes[index].recolored(tap.color)
            ink.strokes[index] = next
        }
        if !UIAccessibility.isReduceMotionEnabled { surface.renderer.land(next, over: previous, from: tap.point) }
        drawInk(ink)
        owner.pageDidChangeInk(pageID, ink, drawn: nil)
    }

    /// The line the lasso draws while it is dragged: the accent's dashes, a
    /// screen point and a half wide at every zoom.
    private func styleLassoLine() {
        let zoom = Double(handZoom)
        lassoLine.strokeColor = theme.accent.uiColor.cgColor
        lassoLine.lineWidth = 1.5 / zoom
        lassoLine.lineDashPattern = [NSNumber(value: 6 / zoom), NSNumber(value: 4 / zoom)]
    }

    /// The loop a lasso closes: the points by hand, or the box from the
    /// first point to the last, corner to corner.
    static func loop(_ shape: LassoShape, through points: [CGPoint]) -> [CGPoint] {
        switch shape {
        case .freehand:
            return points
        case .rectangle:
            guard let a = points.first, let b = points.last else { return [] }
            return [a, CGPoint(x: b.x, y: a.y), b, CGPoint(x: a.x, y: b.y)]
        }
    }

    // MARK: Where a search opened the page

    /// `rects` of the page marked for a moment, and brought on the screen,
    /// clear of the chrome, if they are not there. A page the runtime places
    /// is brought there by the runtime. Zoomed in, the page keeps its zoom; a
    /// board is looked at close enough to read what was found, since it was
    /// written at whatever zoom its person was at.
    func mark(_ rects: [CGRect], animated: Bool) {
        clearFoundMark()
        let around = rects.reduce(CGRect.null) { $0.union($1) }
        guard !around.isNull, !around.isEmpty, !hasRetired else { return }
        if !placedByOwner { bring(around, animated: animated) }
        // On the way there the ink is a frame behind what is over the page,
        // so the mark waits for the page to come to rest.
        guard !isPageAnimating else {
            markAtRest = rects
            followAnimation()
            return
        }
        showMark(rects)
    }

    private func showMark(_ rects: [CGRect]) {
        let mark = FoundMark(rects, appearance: appearance, zoom: scrollView.zoomScale)
        overlayView.addSubview(mark)
        foundMark = mark
        mark.come { [weak self, weak mark] in
            guard let self, let mark, self.foundMark === mark else { return }
            self.clearFoundMark()
        }
    }

    func clearFoundMark() {
        markAtRest = nil
        guard let mark = foundMark else { return }
        foundMark = nil
        mark.leave()
    }

    /// The mark gone at once, one already leaving included: the page is about
    /// to be laid out at another size, and a rotation stretches the picture
    /// of the page while what is over it stands still.
    func dropFoundMark() {
        markAtRest = nil
        foundMark = nil
        for case let mark as FoundMark in overlayView.subviews { mark.removeFromSuperview() }
    }

    /// The least height a line found on a board is shown at, in screen points.
    private static let readable: CGFloat = 18

    private func bring(_ rect: CGRect, animated: Bool) {
        guard isViewLoaded, zoomRange != nil else {
            if geometry.isBoard { camera = BoardCamera(centre: Self.onBoard(CGPoint(x: rect.midX, y: rect.midY)), zoom: Self.zoom(reading: rect, from: camera.zoom)) }
            return
        }
        let clear = openArea.insetBy(dx: Self.revealMargin, dy: Self.revealMargin)
        let isInSight = pageView.convert(clear, from: view).contains(rect)
        if geometry.isBoard {
            let wanted = min(Self.zoom(reading: rect, from: scrollView.zoomScale), max(clear.width / rect.width, BoardCamera.minimumZoom))
            guard !isInSight || wanted > scrollView.zoomScale else { return }
            look(from: BoardCamera(centre: Self.onBoard(CGPoint(x: rect.midX, y: rect.midY)), zoom: wanted), animated: animated)
            return
        }
        guard !isInSight else { return }
        stopScrolling()
        let offset = restingOffset(showing: CGPoint(x: rect.midX, y: rect.midY))
        if animated, view.window != nil {
            CanvasMotion.animate(on: Motion.pane) { self.scrollView.contentOffset = offset }
        } else {
            scrollView.contentOffset = offset
        }
        showPage()
        settleView()
    }

    /// `zoom`, or the least past it that shows a line as tall as `rect` large
    /// enough to read. The scroll view has the most a board is zoomed.
    private static func zoom(reading rect: CGRect, from zoom: CGFloat) -> CGFloat { max(zoom, readable / max(rect.height, 1)) }

    /// The eraser's outline where the Pencil is, `radius` page points round: a
    /// ring a screen point wide over a faint wash, so what it will take is the
    /// circle under the tip.
    private func eraserOutline(radius: Double, at centre: SIMD2<Float>, opacity: Float) -> InkRenderer.Spot {
        Self.eraserOutline(radius: radius, at: centre, opacity: opacity, zoom: handZoom)
    }

    static func eraserOutline(radius: Double, at centre: SIMD2<Float>, opacity: Float, zoom: CGFloat) -> InkRenderer.Spot {
        let zoom = Float(zoom)
        let grey = SIMD4<Float>(0.5, 0.5, 0.52, 1)
        return InkRenderer.Spot(
            centre: centre,
            radius: Float(radius),
            color: grey * (0.14 * opacity),
            ringWidth: 1.2 / zoom,
            ringColor: grey * (0.9 * opacity)
        )
    }

    /// After the use is idle and any report has left. Paint bucket's taps
    /// waited for it, and come here again when the last is over.
    private func finishToolUse() {
        guard bucketTaps.isEmpty else {
            bucketTaps.proceed()
            return
        }
        if let tool = toolAwaitingStrokeEnd {
            toolAwaitingStrokeEnd = nil
            apply(tool: tool)
        }
        owner.pageStrokeDidEnd(pageID)
        owner.pageWantsEditMenu(pageID)
        awaitGrowth()
    }

    /// Nothing can touch this canvas: the runtime left the window, or the app
    /// left the foreground. A use UIKit never ended is cancelled, after a
    /// hop, so UIKit's own cancel runs first and nothing is retired inside
    /// its appearance pass.
    func endUntouchableToolUse(_ reason: String) {
        guard case .drawing = toolUse else { return }
        let open = toolUse
        DispatchQueue.main.async { @MainActor [weak self] in
            guard let self, self.toolUse == open else { return }
            self.endUntouchableToolUseNow(reason)
        }
    }

    /// The same exit with no hop, for a teardown that retires next. A tap of
    /// paint bucket already made is not ended by it: its fill is moments
    /// away, and the retire waits for that as for a stroke.
    func endUntouchableToolUseNow(_ reason: String) {
        guard case .drawing = toolUse else { return }
        TNLog.event(.canvas, "tool use on page \(pageID) ended: \(reason)")
        cancelUse()
        finishToolUse()
    }

    // MARK: - Hover

    /// After the Pencil lifts, the dot waits this long before it shows, as
    /// PencilKit's does: a hand still over the page has only
    /// paused between strokes.
    private static let hoverHoldAfterLift: CFTimeInterval = 0.35
    /// The dot is drawn this far ahead along the Pencil's hover velocity, as
    /// the ink is drawn ahead through a prediction, so it does not trail a
    /// moving Pencil.
    private static let hoverLead: CGFloat = 0.016
    /// The most the lead moves the dot, in screen points.
    private static let hoverLeadLimit: CGFloat = 12
    /// Hover events stop when the Pencil stops; this long after the last,
    /// the dot settles where the Pencil is, with no lead.
    private static let hoverSettle: CFTimeInterval = 0.04

    /// The newest hover, in page points and page points a second.
    private var hoverState: (at: CGPoint, time: CFTimeInterval, velocity: CGVector, zOffset: CGFloat)?
    private var hoverHeldUntil: CFTimeInterval = 0
    private var hoverLater: DispatchWorkItem?

    /// A Pencil hovering over the page shows where the tool would land: a
    /// pen's width at ordinary pressure in its colour, or the eraser's
    /// outline at its size, fading as the Pencil rises.
    @objc private func hovered(_ hover: UIHoverGestureRecognizer) {
        switch hover.state {
        case .began, .changed:
            guard toolUse == .idle, !isReading || isLaser, pointedBy == nil else { return hideHoverDot() }
            let now = CACurrentMediaTime()
            isAtCloseUp = isInCloseUp(hover)
            let at = hover.location(in: handView)
            var velocity = CGVector.zero
            if let last = hoverState, case let dt = now - last.time, dt > 0.001, dt < 0.1 {
                let measured = CGVector(dx: (at.x - last.at.x) / dt, dy: (at.y - last.at.y) / dt)
                velocity = CGVector(dx: (last.velocity.dx + measured.dx) / 2, dy: (last.velocity.dy + measured.dy) / 2)
            }
            hoverState = (at, now, velocity, hover.zOffset)
            showHoverDot(leading: true)
            showHoverDotLater(at: max(now + Self.hoverSettle, hoverHeldUntil))
        default:
            hoverState = nil
            usedLast = CACurrentMediaTime()
            hideHoverDot()
        }
    }

    /// When the Pencil was last on this page or over it, or a tool in use.
    private(set) var usedLast: CFTimeInterval = -.infinity
    /// When the page last moved in its viewport.
    private var scrolledLast: CFTimeInterval = -.infinity
    /// This page as it is drawn, over nothing, for the eyedropper: no dot
    /// under a hovering Pencil, which is no part of it.
    func frameShown() -> CGImage? {
        hideHoverDot()
        let frame = surface.renderer.pixels()
        guard let space = CGColorSpace(name: CGColorSpace.sRGB), let data = CGDataProvider(data: Data(frame.bytes) as CFData) else { return nil }
        return CGImage(
            width: frame.width, height: frame.height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: frame.width * 4, space: space,
            bitmapInfo: CGBitmapInfo(alpha: .premultipliedFirst, component: .integer, byteOrder: .order32Little),
            provider: data, decode: nil, shouldInterpolate: false, intent: .defaultIntent
        )
    }

    /// What lies on this page, topmost first, as the eyedropper names it.
    /// Words over a photo are the page's.
    func thingsShown(at origin: CGPoint) -> [CanvasPicture.Thing] {
        let glass = CGAffineTransform(a: shown.zoom, b: 0, c: 0, d: shown.zoom, tx: origin.x + shown.origin.x, ty: origin.y + shown.origin.y)
        return inSight.reversed().map { layer in
            let source: CanvasPicture.Source = switch layer.payload {
            case .image: .photo
            case .pdf: .pdf
            case .text, .note, .link, .tape, .sticky, .shape, .arrow, .leaf, .table: .page
            }
            return CanvasPicture.Thing(source, toUnit: layer.placement.affine.concatenating(glass).inverted())
        }
    }

    /// The Pencil is hovering over the page.
    var isPencilOver: Bool { hoverState != nil }

    /// Where the Pencil last lifted from the page, on it.
    private var lifted: CGPoint?

    /// The point of the page at `point` of `view`, or nil beside it.
    func pagePoint(at point: CGPoint, in view: UIView) -> PagePoint? {
        let there = pageView.convert(point, from: view)
        return geometry.rect.contains(there) ? PagePoint(x: there.x, y: there.y) : nil
    }

    /// Where the Pencil hovers, or where it last lifted, in `view`.
    func lastTip(in view: UIView) -> CGPoint? {
        (hoverState?.at ?? lifted).map { handView.convert($0, to: view) }
    }

    /// Whether something is under way here that an undo would land in the
    /// middle of, or that the fingers are part of.
    func isBusyUnderFingers(at now: CFTimeInterval, stillAfter: CFTimeInterval) -> Bool {
        if isStrokeInFlight || pointedBy != nil || scrollView.isDragging || scrollView.isDecelerating || scrollView.isZooming || scrollView.isZoomBouncing
            || isPageAnimating || now - scrolledLast < stillAfter { return true }
        return switch phase {
        case .opening, .editing: true
        case .selected(_, let frame), .resizing(_, let frame): frame.isDragging
        case .strokes(let frame): frame.isDragging
        case .idle: false
        }
    }

    private func holdHoverAfterLift() {
        usedLast = CACurrentMediaTime()
        hoverHeldUntil = CACurrentMediaTime() + Self.hoverHoldAfterLift
        hoverState = nil
        hideHoverDot()
    }

    private func showHoverDot(leading: Bool) {
        guard let hover = hoverState, toolUse == .idle, CACurrentMediaTime() >= hoverHeldUntil else {
            return hideHoverDot()
        }
        let zoom = handZoom
        var lead = leading ? CGVector(dx: hover.velocity.dx * Self.hoverLead, dy: hover.velocity.dy * Self.hoverLead) : .zero
        let length = (lead.dx * lead.dx + lead.dy * lead.dy).squareRoot()
        let limit = Self.hoverLeadLimit / zoom
        if length > limit {
            lead = CGVector(dx: lead.dx * limit / length, dy: lead.dy * limit / length)
        }
        var tip = CGPoint(x: hover.at.x + lead.dx, y: hover.at.y + lead.dy)
        // Where the line would be, which is along the ruler when it is near.
        if case .pen(let pen, _, _) = tool, let line = line(for: pen, from: hover.at) { tip = line.nearest(to: tip) }
        let at = SIMD2(Float(tip.x), Float(tip.y))
        let opacity = Float(0.75 - 0.45 * min(1, max(0, hover.zOffset)))
        let spot: InkRenderer.Spot? = switch tool {
        case .pen(let pen, _, _):
            InkRenderer.Spot(
                centre: at,
                radius: Float(max(pen.widthPoints / 2, 1 / Double(zoom))),
                color: { let c = appearance.draws(pen); return SIMD4(Float(c.red) / 255, Float(c.green) / 255, Float(c.blue) / 255, 1) * opacity }()
            )
        case .bucket(let color):
            // A drop of the color, ringed so white shows on white paper.
            InkRenderer.Spot(
                centre: at, radius: 6 / Float(zoom), color: appearance.draws(.fill(color)).premultiplied * opacity,
                ringWidth: 1.2 / Float(zoom), ringColor: SIMD4(0.5, 0.5, 0.52, 1) * (0.9 * opacity)
            )
        case .eraser(let eraser):
            eraserOutline(radius: eraser.reach(atZoom: Double(zoom)), at: at, opacity: opacity)
        case .tape(let color):
            // The end of the strip a drag would lay from here.
            InkRenderer.Spot(
                centre: at, radius: 6 / Float(zoom), color: color.premultiplied * opacity,
                ringWidth: 1.2 / Float(zoom), ringColor: SIMD4(0.5, 0.5, 0.52, 1) * (0.9 * opacity)
            )
        case .lasso, .text, .laser:
            nil
        }
        // Over the page the light shows where it would point, on both screens.
        if case .laser(let color) = tool { surface.renderer.pointLaser(at: [at], drawing: false, color: color.premultiplied) }
        surface.renderer.setHover(spot)
    }

    private func showHoverDotLater(at time: CFTimeInterval) {
        hoverLater?.cancel()
        let later = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.showHoverDot(leading: false) }
        }
        hoverLater = later
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, time - CACurrentMediaTime()), execute: later)
    }

    private func hideHoverDot() {
        surface.renderer.setHover(nil)
        if pointedBy == nil { surface.renderer.liftLaser() }
    }
}

/// One eraser drag: what it started from, so a cancel can put it back,
/// and for the standard and precision erasers the line swept so far.
struct EraseUse {
    let eraser: CanvasEraser
    /// How far either side of the Pencil the eraser reaches, in page points:
    /// its size on the glass at the zoom the Pencil touched down at, so one
    /// drag is one size.
    let reach: Double
    let before: Ink
    private(set) var last: CGPoint
    /// The line so far, on the page.
    private var line: [CGPoint]
    /// Each stroke this drag has erased: where on the line its area starts,
    /// the ink it had before the drag, which bounds where the eraser can
    /// still reach it, the stroke as it was, and the standard eraser's bites
    /// past its circle so far.
    private var erased: [StrokeID: Erased] = [:]
    private struct Erased {
        let start: Int
        let bounds: CGRect
        let base: InkStroke
        var bites: [EraseArea]
        /// For ink partly under something: the stretches of the line that
        /// took any of it, each with as far as it could reach there.
        var stretches: [(places: ClosedRange<Int>, reach: Double)] = []
    }
    private(set) var changed = false
    var changedThisMove = false
    /// The lines the stroke eraser has taken, and the fills it has passed
    /// over and left.
    private var lines: [InkStroke] = []
    private var passed: Set<StrokeID> = []
    /// What on the page hides ink, which the eraser takes none through.
    private let covers: [InkCover]

    init(_ eraser: CanvasEraser, at point: CGPoint, ink: Ink, covers: [InkCover], zoom: Double) {
        self.covers = covers
        self.eraser = eraser
        self.reach = eraser.reach(atZoom: zoom)
        self.before = ink
        self.last = point
        self.line = [point]
    }

    /// The eraser moved to `point`: a sweep from the last point, which
    /// takes the strokes it touches (the stroke eraser), the part of them
    /// under it and as much of the line again past it as its radius, up to
    /// where the line meets other ink (standard), or cuts them along its
    /// outline (precision). One area per stroke per drag, extended as the
    /// drag goes on, and the standard eraser's bites with it, so an undo
    /// gives each stroke back whole in one step.
    mutating func move(to point: CGPoint, ink: inout Ink, minimumStep: Double) {
        let step = hypot(point.x - last.x, point.y - last.y)
        guard step >= minimumStep || line.count == 1 else { return }
        let sweep = EraserSweep(from: last, to: point, radius: reach)
        last = point
        let kind: EraseArea.Kind
        switch eraser.kind {
        case .stroke:
            let touched = ink.strokes.filter { eraser.reaches($0) && reached($0, by: sweep).map($0.touches) == true }
            guard !touched.isEmpty else { return }
            passed.formUnion(touched.lazy.filter(\.isFill).map(\.id))
            let taken = touched.filter { !$0.isFill }
            guard !taken.isEmpty else { return }
            lines += taken
            take(Set(taken.map(\.id)), from: &ink)
            // A fill goes with the lines that close it.
            take(ink.fills(goingWith: lines), from: &ink)
            return
        case .standard: kind = .standard
        case .precision: kind = .precise
        }
        line.append(point)
        // The ink as this move found it: a bite stops short of it, writing
        // at writing and a highlight at highlights.
        let found = ink.strokes
        for index in ink.strokes.indices where eraser.reaches(ink.strokes[index]) {
            let stroke = ink.strokes[index]
            let earlier = erased[stroke.id]
            if covers.contains(where: { $0.covers(stroke) }) {
                cut(index, by: sweep, known: earlier, kind: kind, found: found, in: &ink)
                continue
            }
            if let earlier {
                guard earlier.bounds.intersects(sweep.bounds) else { continue }
            } else {
                guard stroke.touches(sweep) else { continue }
            }
            let start = earlier?.start ?? (line.count - 2)
            guard let area = area(along: line[start...], reach: reach, in: stroke, kind: kind) else { continue }
            var known = earlier ?? Erased(start: start, bounds: stroke.bounds.insetBy(dx: -reach, dy: -reach), base: stroke, bites: [])
            // A bite only where this move took ink: a stroke erased earlier
            // in the drag may lie under the sweep's bounds and not under it.
            if kind == .standard, !stroke.isFill, earlier == nil || stroke.touches(sweep) {
                let highlights = stroke.pen.kind.isHighlighter
                let near = found.filter { $0.pen.kind.isHighlighter == highlights && !$0.isFill }
                known.bites += stroke.standardBite(sweep, reach: reach, stoppingAt: near)
            }
            erased[stroke.id] = known
            ink.strokes[index] = known.base.erasing([area] + known.bites)
            changed = true
            changedThisMove = true
        }
    }

    /// As much of `sweep` as may reach `stroke`, or nil on top of what hides
    /// it.
    private func reached(_ stroke: InkStroke, by sweep: EraserSweep) -> EraserSweep? {
        guard !covers.isEmpty else { return sweep }
        let room = covers.reach(reach, from: sweep.from, to: sweep.to, for: stroke)
        return room > reach / 16 ? EraserSweep(from: sweep.from, to: sweep.to, radius: room) : nil
    }

    /// One move over a stroke that is partly under something: its area is not
    /// the line at one width, since beside what hides it the eraser reaches
    /// only as far as that.
    private mutating func cut(_ index: Int, by sweep: EraserSweep, known earlier: Erased?, kind: EraseArea.Kind, found: [InkStroke], in ink: inout Ink) {
        let stroke = ink.strokes[index]
        guard let sweep = reached(stroke, by: sweep), stroke.touches(sweep) else { return }
        let start = line.count - 2, end = line.count - 1
        var known = earlier ?? Erased(start: start, bounds: stroke.bounds.insetBy(dx: -reach, dy: -reach), base: stroke, bites: [])
        if let last = known.stretches.last, last.places.upperBound == start, last.reach == sweep.radius {
            known.stretches[known.stretches.count - 1].places = last.places.lowerBound...end
        } else {
            known.stretches.append((start...end, sweep.radius))
        }
        // A bite goes on past the circle, so only where that is in sight too.
        if kind == .standard, !stroke.isFill, covers.reach(3 * reach, from: sweep.from, to: sweep.to, for: stroke) == 3 * reach {
            let highlights = stroke.pen.kind.isHighlighter
            known.bites += stroke.standardBite(sweep, reach: reach, stoppingAt: found.filter { $0.pen.kind.isHighlighter == highlights && !$0.isFill })
        }
        erased[stroke.id] = known
        ink.strokes[index] = known.base.erasing(known.stretches.compactMap { area(along: line[$0.places], reach: $0.reach, in: stroke, kind: kind) } + known.bites)
        changed = true
        changedThisMove = true
    }

    /// The Pencil lifted. A pass that met color and no line was for the color.
    mutating func end(_ ink: inout Ink) {
        guard lines.isEmpty, !passed.isEmpty else { return }
        take(passed, from: &ink)
    }

    private mutating func take(_ strokes: Set<StrokeID>, from ink: inout Ink) {
        guard !strokes.isEmpty else { return }
        ink.strokes.removeAll { strokes.contains($0.id) }
        changed = true
        changedThisMove = true
    }

    /// `line`, `reach` wide either side, in the stroke's own coordinates.
    private func area(along line: ArraySlice<CGPoint>, reach: Double, in stroke: InkStroke, kind: EraseArea.Kind) -> EraseArea? {
        let affine = stroke.transform.affine
        let inverse = affine.inverted()
        let scale = sqrt(abs(affine.a * affine.d - affine.b * affine.c))
        let units = StrokeSample.positionUnits
        let places = line.map { point -> EraseArea.Place in
            let local = point.applying(inverse)
            return EraseArea.Place(x: Int32((local.x * units).rounded()), y: Int32((local.y * units).rounded()))
        }
        let radius = (reach / max(scale, 1e-6) * units).rounded()
        guard radius >= 1, radius < Double(UInt32.max), !places.isEmpty else { return nil }
        return EraseArea(radius: UInt32(radius), places: places, kind: kind)
    }
}

/// The display link's target. A link holds its target strongly until it is
/// invalidated, so the canvas is held weakly through this rather than being
/// the target itself.
@MainActor
private final class AnimationFollower: NSObject {
    private weak var canvas: PageCanvasController?

    init(_ canvas: PageCanvasController) {
        self.canvas = canvas
    }

    @objc func tick(_ link: CADisplayLink) {
        guard let canvas else {
            link.invalidate()
            return
        }
        canvas.followAnimationFrame()
    }
}

/// A page-sized container that is nothing to a touch: a tap on it between its
/// subviews reaches the scroll view under it, a tap on a subview is that
/// subview's, past the page's edge as well: a selection there has handles
/// beside the page.
final class PageMirrorView: UIView {
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        super.point(inside: point, with: event) || subviews.contains {
            !$0.isHidden && $0.isUserInteractionEnabled && $0.point(inside: convert(point, to: $0), with: event)
        }
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let hit = super.hitTest(point, with: event)
        return hit === self ? nil : hit
    }
}
