import CoreGraphics
import QuartzCore
import TNCore
import TNModel
import UIKit

/// What a retire did: delivered the final report, or waited for a stroke in
/// flight, after whose end the owner retires the canvas again.
enum RetireOutcome {
    case retired
    case deferred
}

/// The driven canvas runtime: a run of page slots, across or down, or one
/// strip of pages, a bounded window of live canvases inside it, and one
/// reporter it answers to.
///
/// It is told and it reports. It has no notion of a notebook, no file, no
/// renderer, and no page numbers beyond the positions of the list it was last
/// given: its whole state is reconstructible from one `setPages` and N
/// installs, except the viewport, which is the tab's.
@MainActor
package final class PagedCanvasController: UIViewController, CanvasSurface, PageCanvasOwner, UIScrollViewDelegate {
    /// The reporter owns the binding that owns this runtime and outlives it, so
    /// the reference back up is unowned: a runtime that reports nowhere is a
    /// page whose ink is edited and never saved, and that state does not exist
    /// to be reached.
    private unowned let reporter: any CanvasReporting

    let scrollView = PagesScrollView()
    private lazy var canvasEditMenu = UIEditMenuInteraction(delegate: self)
    /// The tap that menu was asked for with, while it is up.
    private var editMenuTap: CGPoint?

    /// The page list, in order. Identity, never position: every lookup below
    /// keys on `PageID` and positions are derived from this array.
    private var order: [PageID] = []
    private var positions: [PageID: Int] = [:]
    private var descriptors: [PageID: PageDescriptor] = [:]

    /// What the notebook has pushed down for a page, kept whether or not the
    /// page currently has a canvas, until the notebook unloads the page: a
    /// page outside the live window keeps its snapshot and builds a canvas
    /// when it enters. Readable for the same reason `canvases` is.
    private(set) var snapshots: [PageID: PageSnapshot] = [:]

    /// The links in the PDFs on each page there is a snapshot for, kept and
    /// dropped with it.
    private(set) var links: [PageID: PageLinks] = [:]

    /// The live canvases, by page. Internal rather than private so a test can
    /// ask what the window built without a `…ForTesting` member existing in the
    /// build people hold.
    private(set) var canvases: [PageID: PageCanvasController] = [:]
    private(set) var placeholders: [PageID: PagePlaceholderView] = [:]

    /// A canvas whose retire was deferred by a stroke in flight, and whose page
    /// has already left the list. It is retired, and released, when the stroke
    /// ends.
    private var retiring: [PageID: PageCanvasController] = [:]
    private var pagesToRetireWhenStrokeEnds: Set<PageID> = []

    /// Pages the notebook has given content for and has not been told the
    /// runtime let go of. It is what keeps a page from being retired twice: a
    /// canvas leaving the window reports the ink, and the page leaving the list
    /// afterwards reports nothing more.
    private var pagesAwaitingRetireReport: Set<PageID> = []

    package private(set) var currentPageID: PageID?

    /// The page the window is centred on: where the pages are going. At
    /// rest it is the current page; under a finger, the page nearest the
    /// middle; in a jump, the page the jump goes to; before the first
    /// layout, the page a scroll asked for. Nil means the current page.
    private var focusPageID: PageID?
    /// The page the focus left, kept live while the pages move on from it,
    /// so a finger rocking across the middle builds nothing twice and a
    /// jump keeps the page it leaves on the screen until the slide.
    private var previousFocusPageID: PageID?
    /// Which way the pages last moved, +1 forward and -1 back, so the
    /// decoded window reaches further that way. 0 until they first move.
    private var travel = 0

    /// A jump waiting for its page's canvas, built as it was asked for, to
    /// draw its first frame before it slides.
    private struct Jump {
        let page: PageID
        /// The page the slide starts on: the target's neighbour on the side
        /// the jump comes from, for a jump further than `slideReach`; nil
        /// when the pages slide all the way from where they are.
        let entry: PageID?
        let number: UInt64
    }
    private var jump: Jump?
    private var jumpsBegun: UInt64 = 0

    /// How many slots a jump slides across from where the pages are. A
    /// jump further than this slides one slot, onto the target from its
    /// neighbour: a slide across a hundred pages passes each in a frame, a
    /// blur of pages nobody could have read.
    static let slideReach = 2

    /// Where the pages are going while they move, as last reported, and
    /// nil at rest. `pagesTurning` is sent when this changes and never per
    /// frame.
    private var turningToward: PageID?
    /// Whether a finger is turning them, from the drag's start to their
    /// rest, so the page nearest the middle is followed. A slide this
    /// runtime started has named where it goes, and is not followed.
    private var followsFinger = false

    /// Live pages whose canvas waits for the pages to rest or to come near
    /// the screen (`mayBuild`).
    private var waitingToBuild: Set<PageID> = []

    /// The decoded window as last reported. `windowChanged` is sent when this
    /// changes and never per frame.
    private var reportedWindow: [PageID] = []

    /// The tool and the theme last told, for every canvas built after.
    private var environment: CanvasEnvironment
    private var temporaryTool: CanvasTool?
    /// The page about to be rotated, as it lay, until the structure that
    /// has it rotated lands.
    private var rotationFlight: PageRotationFlight?
    private var usedTemporaryTool = false
    /// The wheel, while it is up.
    private(set) var wheel: WheelInput?
    /// The ruler, from the first time it is out. It keeps where it lies.
    private(set) var ruler: CanvasRuler?
    /// The zoom window, from the first time it is out. It keeps what it
    /// showed, and how large.
    private(set) var zoomWindow: CanvasZoomWindow?
    /// Where it stands while it is out, as last told; nil in a window with no
    /// room for it.
    private(set) var zoomWindowPlace: CGRect?
    /// How much of the canvas's foot it covers while it is out, with a gap
    /// over it.
    private var windowRoom: CGFloat = 0
    /// What a card over the page covers, from the top edge or from the foot,
    /// and as it was last told: room is given at once and taken back later
    /// (`setCardCover`).
    private var cardCover = UIEdgeInsets.zero
    private var toldCover = UIEdgeInsets.zero
    private var coverGoing: DispatchWorkItem?
    /// How far the pages may be scrolled up past the foot, and down past the
    /// head, to be clear of both.
    private var footRoom: CGFloat { max(windowRoom, cardCover.bottom) }
    private var headRoom: CGFloat { cardCover.top }

    private let undoFilter: FilteringUndoManager

    private let audienceViews = NSHashTable<AudienceView>.weakObjects()
    /// What My notes are written in, once somebody has presented.
    private var aside: AsideCanvas?

    /// The pasteboard the edit menu asks which kinds it holds: the general
    /// one in the app, a named one in a test.
    private let pasteboard: UIPasteboard

    private var lastStructureSeq: StructureSeq?
    private var nextReportSeqRaw: UInt64 = 0

    /// The boundary report that has not been answered yet.
    private var pendingBoundary: (seq: ReportSeq, end: NotebookEnd)?

    /// A window refresh that arrived while a stroke was in flight.
    private var windowRefreshDeferred = false

    /// Set by `retireAll` and never cleared. A canvas built after the
    /// teardown would go out with the tab without its final report and trap,
    /// so from here on every page is a placeholder, whatever install, settle,
    /// layout pass or stroke end arrives.
    private var isTornDown = false

    /// Off the screen, and holding no page: no canvas, no picture and no ink
    /// (`setResting`).
    private(set) var isResting = false
    /// Where a page that was zoomed into was looked at when its canvas went to
    /// rest, for the canvas built when it is up again.
    private var sights: [PageID: PageSight] = [:]

    /// The bounds the slots were laid out for.
    private var layoutBounds: CGSize = .zero

    /// How far in from each edge the editor's chrome covers the canvas, as
    /// last told, for every canvas built after: the page is fitted inside
    /// them, and they clip nothing.
    private var chromeInsets = UIEdgeInsets.zero
    /// Where the chrome went while a stroke was being drawn: the page moves
    /// for it once the Pencil is up, and not from under it.
    private var waitingChrome: (insets: UIEdgeInsets, toolbar: UIEdgeInsets)?
    /// The toolbar's share of them, which a page makes room for only at its
    /// fit (`CanvasRoom`).
    private var toolbarInsets = UIEdgeInsets.zero

    /// What a pull past either end will do, in the ground it uncovers.
    /// Readable for the reason `canvases` is.
    private(set) lazy var pullIndicator = PullToAddIndicator(theme: environment.theme)
    /// Over boards alone.
    private(set) lazy var zoomPill = ZoomPill(theme: environment.theme) { [weak self] action in
        guard let self, let board = currentPageID, let canvas = canvases[board] else { return }
        switch action {
        case .actualSize: canvas.showActualSize()
        case .fit: canvas.fitInk()
        }
    }

    /// The side tabs, while the notebook has some, and the sections they are
    /// for, as last told.
    private(set) var sideTabs: CanvasSideTabs?
    private var sections: [NotebookSection] = []
    /// The tags on each page that has some.
    private var pageTags: [PageID: [NoteTag]] = [:]

    /// A scroll asked for before the first layout existed. Consumed by the
    /// first `viewDidLayoutSubviews`, dropped by a `setPages` that no longer
    /// lists the page. Owner: this runtime, like its other scroll state.
    ///
    /// Without it the opening `scroll(to:)` — the one that puts a reopened
    /// notebook on the page it was left on — arrives while every slot is still
    /// zero-sized and is silently discarded.
    private var pendingScroll: PageID?
    /// What a search opened at, until its page is at rest with a canvas to
    /// mark. The next scroll, by a person or by the app, takes it.
    private var pendingMark: (page: PageID, rects: [CGRect])?

    /// Two fingers' tap, which undoes as it comes.
    private let undoTap = TwoFingerTapRecognizer()
    /// The Pencil held still where it landed.
    private let tipHold = TipHoldRecognizer()
    /// Three fingers' tap.
    private let menuTap = UITapGestureRecognizer()
    /// When the pages last moved.
    private var scrolledLast: CFTimeInterval = -.infinity

    // MARK: The strip's state

    /// In every layout, what the placeholders sit in; in a strip, also the
    /// view the scroll view zooms: an empty view the strip's size at a zoom
    /// of one, so a placeholder grows with the strip. The canvases are not
    /// in it: a canvas scaled by a transform would draw its ink blurred, so
    /// in a strip each canvas covers the viewport and is told where its page
    /// is (`placeStrip`).
    private let stripView = UIView()

    /// The continuous layouts' arithmetic as last laid out, and nil in the
    /// layouts that turn a page at a time.
    private(set) var strip: StripLayout?

    /// The page point in the middle of the clear area, in a strip, as the
    /// strip last moved: what a resize, a move of the chrome or an insert
    /// keeps where it is.
    private var stripAnchor: StripAnchor?

    private struct StripAnchor {
        let page: PageID
        /// From the page's start to the middle, as a share of its length.
        let along: CGFloat
        /// From the strip's side to the middle, as a share of its width.
        let across: CGFloat
    }

    /// Set while the runtime lays the strip out, so the scroll callbacks
    /// that fire inside take no anchor from a half-made layout.
    private var isRestatingStrip = false

    /// The page a jump, the opening or an added page lands on in a strip:
    /// it is the current page when the strip comes to rest with it on the
    /// screen, even where a taller one beside it fills more of the view.
    private var landing: PageID?

    /// The room a caret lift has added to the strip at either end.
    private var liftRoom = UIEdgeInsets.zero
    /// The range of one page for a zoomed drag that started inside its edges.
    private var stripDragRange: ClosedRange<CGFloat>?

    /// The strip's offset the canvases were last placed at, which a spring
    /// has behind the scroll view's own.
    private var placedOffset = CGPoint.zero

    /// While Core Animation springs the strip's zoom back, no scroll
    /// callback comes: this follows the spring each frame, so the pages
    /// drawn by Metal move with it.
    private var stripFollower: CADisplayLink?

    /// A change of layout that arrived while a stroke was in flight.
    private var scrollingChangeDeferred = false
    /// The layout in use while an open stroke defers the one just received.
    private var scrolling: PageScrolling
    /// Whether the pages are a whiteboard's boards: one is up at a time, and
    /// no finger turns to the next (`Docs/Contract.md`, *A board is panned
    /// and zoomed freely*).
    private var showsBoards = false
    private var wantedScrolling: PageScrolling { showsBoards ? .boards : environment.scrolling }
    /// Where each board was last looked at: as the binding told it, and as
    /// its canvas reports it, so a canvas built again opens where the last
    /// one was. The notebook holds what is saved.
    private var cameras: [PageID: BoardCamera] = [:]

    package init(reporter: any CanvasReporting, environment: CanvasEnvironment, pasteboard: UIPasteboard = .general) {
        self.reporter = reporter
        self.environment = environment
        self.scrolling = environment.scrolling
        self.undoFilter = FilteringUndoManager(reporter: reporter)
        self.pasteboard = pasteboard
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("PagedCanvasController is created in code only")
    }

    package override func viewDidLoad() {
        super.viewDidLoad()

        // Everything under the runtime sits on the page, so it is drawn for
        // the page's trait, whatever the window is: a light page under a
        // dark theme keeps light text views and menus, and a dark page under
        // a light theme takes dark ones.
        paintTrait()

        scrollView.showsHorizontalScrollIndicator = false
        scrollView.showsVerticalScrollIndicator = false
        scrollView.contentInsetAdjustmentBehavior = .never
        scrollView.bouncesZoom = true
        stripView.isUserInteractionEnabled = false
        scrollView.addSubview(stripView)
        scrollView.route = { [unowned self] point in self.canvasView(under: point) }
        scrollView.permitsPan = { [weak self] velocity in self?.permitsSnapPan(velocity) ?? false }
        configureScrolling()
        // Finger navigates, Pencil writes. A scroll view's pan accepts the
        // Pencil by default, so a Pencil drag the canvas did not claim (at a
        // page's horizontal edge, or under the text tool, which turns the
        // Pencil's recognizer off) turned the page. Only a finger or a
        // pointer turns it, but in a notebook open to read only.
        scrollView.panGestureRecognizer.allowedTouchTypes = CanvasTouches.navigating(isReading: environment.isReading)
        scrollView.panGestureRecognizer.maximumNumberOfTouches = 2
        scrollView.pinchGestureRecognizer?.allowedTouchTypes = CanvasTouches.navigating(isReading: false)
        scrollView.backgroundColor = .clear
        paintGround()
        scrollView.delegate = self

        scrollView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scrollView)
        NSLayoutConstraint.activate([
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.topAnchor.constraint(equalTo: view.topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        // Above the scroll view, so it stays where the pull uncovers ground
        // while the pages slide under it.
        view.addSubview(pullIndicator)
        if showsBoards { view.addSubview(zoomPill) }
        showSideTabs()

        menuTap.addTarget(self, action: #selector(threeFingersTapped(_:)))
        menuTap.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        menuTap.numberOfTouchesRequired = 3
        menuTap.cancelsTouchesInView = false
        view.addGestureRecognizer(menuTap)
        setGestures()
        undoTap.surroundings = { [weak self] in self?.aroundFingers() ?? TwoFingerTap.Surroundings(isBusy: true) }
        undoTap.tapped = { [weak self] fingers in
            guard let self else { return }
            perform(self.environment.fingerTaps.two, at: fingers)
        }
        view.addGestureRecognizer(undoTap)
        tipHold.held = { [weak self] point in self?.tipHeld(at: point) ?? false }
        tipHold.moved = { [weak self] point in self?.wheel?.move(to: point) }
        tipHold.lifted = { [weak self] in self?.wheel?.letGo() }
        tipHold.cancelled = { [weak self] in self?.putWheelAway() }
        view.addGestureRecognizer(tipHold)
        view.addInteraction(canvasEditMenu)
        if environment.isRulerOut { showRuler() }
        if environment.zoomWindow != nil { showZoomWindow() }
    }

    /// One per runtime: every view under every canvas finds it on the chain.
    package override var undoManager: UndoManager? { undoFilter }

    package override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        putWheelAway()
        endToolUses(because: "the canvas left the window")
    }

    private func paintTrait() {
        view.overrideUserInterfaceStyle = environment.appearance.isDark ? .dark : .light
    }

    /// The one ground in the runtime. Every page controller above it is
    /// clear, so the ground is one surface across a page turn.
    private func paintGround() {
        // Under the scroll view, with the side tabs between the two.
        view.backgroundColor = MacaronGround.colour(environment.theme)
    }

    /// The viewport-change hook, and the reason it is this one: every offset in
    /// this runtime is `slot width × index`, so a width change invalidates the
    /// standing `contentOffset`. Left alone, a Split View resize shows the
    /// wrong page and then reports a turn the user never made. A resize is not
    /// a page turn, so nothing here reports one; the offset is restated for the
    /// page that was already current.
    package override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        // A Pencil drag on a page also asks for a layout pass, and in a
        // strip, so does every pinned canvas; only a new viewport is news.
        let bounds = scrollView.bounds.size
        guard bounds != layoutBounds else { return }
        // Where the wheel stood means nothing in another size of window.
        putWheelAway()
        layoutBounds = bounds
        for canvas in canvases.values { canvas.dropFoundMark() }
        makeFootRoom(animated: false)
        placeZoomPill()
        layoutSlots()
        anchorOnCurrentPage()
        // The first layout is also the first viewport this runtime has ever
        // had: before it, every slot is zero-sized and the window is empty
        // unless a scroll asked for a page, so a `setPages` that arrived first
        // built nothing. This is where it gets built, and where a resize
        // re-establishes it: around the page asked for, when one was, so the
        // first window is never one around the first page.
        consumePendingScroll()
        refreshWindow()
        ruler?.windowChanged(animated: false)
        if isZoomWindowPlaceOurs {
            zoomWindow?.placeChanged()
            zoomWindow?.keepInSight(animated: false)
        }
        tellWritingPlace()
    }

    // MARK: - CanvasSurface

    package func setPages(_ pages: [PageDescriptor], seq: StructureSeq, answering: ReportSeq?) {
        if let last = lastStructureSeq {
            TNPrecondition.require(
                seq >= last,
                "setPages arrived with sequence \(seq.raw) behind \(last.raw)"
            )
        }
        lastStructureSeq = seq
        if let first = pages.first, showsBoards != (first.board != nil) {
            TNPrecondition.require(order.isEmpty && !isViewLoaded, "a runtime of pages was given boards, or one of boards pages")
            showsBoards = first.board != nil
            scrolling = wantedScrolling
        }

        var seen = Set<PageID>()
        for page in pages {
            TNPrecondition.require(seen.insert(page.id).inserted, "setPages named page \(page.id) twice")
        }

        let previousOrder = order
        let previousIndex = currentPageID.flatMap { previousOrder.firstIndex(of: $0) }
        let answered = answering.flatMap { seq in pendingBoundary.flatMap { $0.seq == seq ? $0.end : nil } }
        let pulledBack = answered == .start ? pull?.points ?? 0 : 0

        order = pages.map(\.id)
        positions = Dictionary(uniqueKeysWithValues: order.enumerated().map { ($0.element, $0.offset) })
        descriptors = Dictionary(uniqueKeysWithValues: pages.map { ($0.id, $0) })

        // A scroll still waiting for a viewport names a page this list may no
        // longer have. It is dropped rather than clamped: the request was for
        // that page, and nothing else answers it. So is a jump waiting for its
        // pages, and a focus on a page that has gone falls back to the current
        // page.
        if let pending = pendingScroll, !seen.contains(pending) {
            pendingScroll = nil
        }
        if let waiting = jump, !seen.contains(waiting.page) || waiting.entry.map({ !seen.contains($0) }) == true {
            jump = nil
        }
        if let focus = focusPageID, !seen.contains(focus) { focusPageID = nil }
        if let previous = previousFocusPageID, !seen.contains(previous) { previousFocusPageID = nil }

        // One page is rotated at a time, by the structure said right after.
        let flight = rotationFlight
        rotationFlight = nil

        // Departures. A page that leaves the list hands its ink over before its
        // canvas is released: releasing first would discard edits made on a
        // page the user simply had open when the page was deleted elsewhere.
        for page in previousOrder where !seen.contains(page) {
            retireDepartedPage(page)
        }

        // Survivors keep their canvases, and a geometry that changed under one
        // is restated rather than rebuilt.
        for page in order {
            guard let canvas = canvases[page], let descriptor = descriptors[page] else { continue }
            canvas.updateGeometry(descriptor.geometry)
            canvas.setBoardGround(descriptor.board)
            canvas.lines = descriptor.lines
            // Another paper can turn a page light or dark, or tint it.
            canvas.apply(appearance(of: page), fill: fill(of: page))
        }

        // The current page follows the *page*, not the position. If it is gone,
        // its successor at the same position takes over — the same page the
        // user is looking at after a delete.
        //
        // No turn is reported for any of this. A reconcile is not a page turn:
        // the user turned nothing, and `pageBecameCurrent` means the viewport
        // settled somewhere new. That includes a page a pull past the end
        // appended: the slide to it reports the turn when it settles.
        if let current = currentPageID, order.contains(current) {
            // Unchanged.
        } else if order.isEmpty {
            currentPageID = nil
        } else {
            // Its place is after the nearest one before it that stayed: pages
            // before it can have gone with it.
            let before = previousOrder.prefix(previousIndex ?? 0).last { seen.contains($0) }
            let place = before.flatMap { positions[$0] }.map { $0 + 1 } ?? 0
            currentPageID = order[min(place, order.count - 1)]
        }

        layoutSlots()
        // The offset is restated only when the current page moved in the
        // list, by an insert or a delete before it, because only then is the
        // standing offset showing a different page. A list that leaves the
        // current page where it was leaves the scroll alone: the answer to a
        // pull past the end arrives while the view is still stretched past
        // the old last page, and restating the offset there cut it back to
        // that page before the slide to the new one began. The answer to a
        // pull past the start does move it, and keeps the stretch.
        if currentIndex != previousIndex {
            anchorOnCurrentPage(pulledBack: pulledBack)
        }
        refreshWindow()
        noteRests()
        if let flight, let canvas = canvases[flight.page] {
            canvas.view.layoutIfNeeded()
            flight.land(in: view)
        }

        zoomWindow?.pagesChanged()
        tellAudience()
        TNLog.event(.canvas, "setPages seq=\(seq.raw) pages=\(order.count) current=\(currentPageID.map(String.init(describing:)) ?? "none")")

        if let answered { answerBoundary(answered) }
    }

    package func willRotate(_ page: PageID, by turn: PageRotation) {
        guard isViewLoaded, let canvas = canvases[page] else { return }
        canvas.willRotate()
        rotationFlight = PageRotationFlight(page: page, by: turn, canvas: canvas, in: view)
    }

    package func installContent(_ snapshot: PageSnapshot) {
        TNPrecondition.require(
            descriptors[snapshot.id] != nil,
            "content arrived for page \(snapshot.id), which this runtime has not been told about"
        )
        snapshots[snapshot.id] = snapshot
        pagesAwaitingRetireReport.insert(snapshot.id)

        // An install waits for a stroke in flight. Storing the value does not:
        // it is the canvas that must not be touched, and the snapshot is a
        // value nobody else can see.
        if isStrokeInFlight {
            windowRefreshDeferred = true
            return
        }
        applyContent(for: snapshot.id)
        layoutSlots()
        endWaits()
    }

    package func restoreInk(on page: PageID, _ ink: Ink, seq: InkSeq, crossing: PlyCrossing?) {
        TNPrecondition.require(
            descriptors[page] != nil,
            "ink was restored on page \(page), which this runtime has not been told about"
        )
        // The value is remembered whether or not the page is live: a canvas
        // built when the page enters the window carries the restored ink
        // rather than the ink the last install described.
        if let snapshot = snapshots[page], snapshot.isEditable {
            snapshots[page] = PageSnapshot.editable(
                id: page,
                ink: ink,
                layers: crossing?.layers ?? snapshot.layers,
                beside: crossing?.beside ?? snapshot.beside,
                composite: snapshot.composite,
                inkSeq: seq
            )
        }
        // Nothing defers a restore. The binding ignores undo while a stroke
        // is in flight, and a report that lands under a stroke runs no
        // gesture, so no restore reaches a canvas mid-stroke; the canvas
        // traps if one does.
        canvases[page]?.restoreInk(ink, seq: seq, crossing: crossing)
    }

    package func updateComposite(on page: PageID, _ composite: Composite, layers: [Layer], beside: Beside) {
        TNPrecondition.require(
            descriptors[page] != nil,
            "a composite arrived for page \(page), which this runtime has not been told about"
        )
        if let snapshot = snapshots[page], snapshot.isEditable,
           let ink = snapshot.ink, let inkSeq = snapshot.inkSeq {
            snapshots[page] = PageSnapshot.editable(
                id: page,
                ink: ink,
                layers: layers,
                beside: beside,
                // The page alone: a detail is the canvas's, as a texture.
                composite: composite.base,
                inkSeq: inkSeq
            )
        }
        // A composite waits for this page's stroke, so the picture and the
        // hit rects that match it land on the canvas together. Only this
        // page's stroke holds it: the `.textEditingEnded` behind a commit's
        // picture does not wait, so the picture must not wait on a neighbour.
        guard let canvas = canvases[page] else { return }
        if canvas.isStrokeInFlight {
            windowRefreshDeferred = true
            return
        }
        canvas.setLayers(layers, beside: beside)
        canvas.updateComposite(composite)
        if page == currentPageID { tellAudience() }
    }

    package func beginTextEditing(on page: PageID, _ start: TextEditStart) {
        TNPrecondition.require(
            descriptors[page] != nil,
            "text editing began on page \(page), which this runtime has not been told about"
        )
        guard let canvas = canvases[page] else {
            // The page left the live window between the request and the
            // render. Answered on the canvas's behalf with the value unchanged,
            // so the notebook's session closes the one way a session closes.
            reporter.textEditingEnded(on: page, layer: start.layer, start.text)
            return
        }
        canvas.beginTextEditing(start)
    }

    package func installMovingLayers(_ moving: [MovingLayers], on page: PageID, answering request: UUID) {
        canvases[page]?.installMovingLayers(moving, answering: request)
    }

    package func endTextEditing(on page: PageID, layer: LayerID) {
        canvases[page]?.endTextEditing(layer: layer)
    }

    package func undoTyping() {
        for canvas in canvases.values { canvas.undoTyping() }
    }

    package func redoTyping() {
        for canvas in canvases.values { canvas.redoTyping() }
    }

    /// `rects` of `page` on the screen, clear of the chrome, and marked for a
    /// moment. The page is turned to first if it is another one. Nothing is
    /// reported but the turn: the mark is no part of the page.
    package func mark(_ rects: [CGRect], on page: PageID) {
        TNPrecondition.require(!rects.isEmpty, "a mark over nothing on \(page)")
        clearFoundMarks()
        scroll(to: page, marking: rects)
        // Already there, or there before it had a screen.
        showPendingMark()
    }

    package func scroll(to page: PageID) { scroll(to: page, marking: nil) }

    /// Marks what is waiting to be, once its page is at rest and drawn. A
    /// strip still sliding to the page has it on the screen already, and its
    /// first frame may come on the way, so the place it slides to is asked for.
    /// A test asks on the way, as a late first frame does.
    func showPendingMark() {
        guard let mark = pendingMark, jump == nil, pendingScroll == nil, !isTornDown,
              let index = indexAtRest(), order[index] == mark.page, isResting(at: arrivalOffset(at: index)),
              let canvas = canvases[mark.page]
        else { return }
        guard canvas.surface.hasDrawn else {
            canvas.surface.afterFirstFrame { [weak self] in self?.showPendingMark() }
            return
        }
        pendingMark = nil
        canvas.mark(mark.rects, animated: true)
    }

    private func clearFoundMarks() {
        pendingMark = nil
        for canvas in canvases.values { canvas.clearFoundMark() }
    }

    private func scroll(to page: PageID, marking rects: [CGRect]?) {
        stripDragRange = nil
        pendingMark = rects.map { (page, $0) }
        guard let index = order.firstIndex(of: page) else {
            TNPrecondition.fail("scroll(to:) named page \(page), which this runtime has not been told about")
        }
        guard !isTornDown else { return }
        let layout = currentLayout
        guard !layout.isEmpty else {
            // No viewport yet, so no offset exists to write. The request is
            // kept for the first layout instead of being dropped, and the
            // window is centred on it now, so the page the notebook opens on
            // loads, and builds its canvas, before there is a screen to show
            // it on.
            pendingScroll = page
            focusPageID = page
            previousFocusPageID = page
            refreshWindow()
            return
        }
        let target = arrivalOffset(at: index)
        if isResting(at: target) {
            // Already there: no animation would run and no settle callback
            // would fire, so the turn is settled here instead.
            jump = nil
            if strip != nil { landing = page }
            settle()
            return
        }
        // The page count moves as the jump is asked for, and the window
        // moves to the target at once, so its pages start loading at the
        // tap; the pages slide at once, and a page not yet read comes on as
        // its placeholder and draws as it arrives.
        turn(toward: page)
        let from = indexInView() ?? index
        let far = abs(index - from) > Self.slideReach
        let entry = far ? order[index > from ? index - 1 : index + 1] : nil
        jumpsBegun += 1
        let number = jumpsBegun
        jump = Jump(page: page, entry: entry, number: number)
        moveFocus(to: page, from: order[from])
        // A page the window move has just built a canvas for, one the
        // notebook holds, or one added and scrolled to in one turn from
        // Insert, has a render thread that has not drawn yet: slid on at
        // once, it came in as two frames of bare ground before its paper.
        // The slide waits for that first frame, two frames at most.
        if let canvas = canvases[page], !canvas.surface.hasDrawn {
            canvas.surface.afterFirstFrame { [weak self] in
                guard let self, self.jump?.number == number else { return }
                self.slide()
            }
            return
        }
        slide()
    }

    private func slide() {
        guard let waiting = jump, !isTornDown, let index = order.firstIndex(of: waiting.page) else {
            jump = nil
            return
        }
        jump = nil
        guard !currentLayout.isEmpty else { return }
        if strip != nil { landing = waiting.page }
        if let entry = waiting.entry, let start = order.firstIndex(of: entry) {
            scrollView.setContentOffset(restingOffset(at: start), animated: false)
        }
        let target = arrivalOffset(at: index)
        if isResting(at: target) {
            settle()
        } else {
            scrollView.setContentOffset(target, animated: true)
        }
    }

    /// Where `board` opens. Said before the scroll that opens it.
    package func setCamera(_ camera: BoardCamera, on board: PageID) {
        TNPrecondition.require(descriptors[board]?.board != nil, "a camera was given to \(board), which is no board here")
        cameras[board] = camera
        canvases[board]?.look(from: camera, animated: false)
    }

    /// `rect` of `board` brought on the screen if it is not all there
    /// already: what an undo changed, shown. A board not built yet opens on
    /// it.
    package func reveal(_ rect: CGRect, on board: PageID) {
        TNPrecondition.require(descriptors[board]?.board != nil, "\(board) was asked to show a place, and is no board here")
        if let canvas = canvases[board] {
            canvas.reveal(rect)
        } else if !rect.isNull {
            let camera = cameras[board] ?? .home
            let clear = PageFit.clear(scrollView.bounds.size, insets: chromeInsets).size
            let shown = CGRect(origin: camera.centre, size: .zero).insetBy(dx: -clear.width / 2 / camera.zoom, dy: -clear.height / 2 / camera.zoom)
            guard !shown.contains(rect) else { return }
            cameras[board] = BoardCamera(centre: PageCanvasController.onBoard(CGPoint(x: rect.midX, y: rect.midY)), zoom: camera.zoom)
        }
    }

    /// The page waits, as a placeholder if it is in the decoded window, for
    /// an install. A canvas built from a snapshot the notebook has dropped
    /// would be ink the notebook cannot take: it reloads the page only when
    /// the window report arrives, after the canvas exists.
    package func unload(_ page: PageID) {
        TNPrecondition.require(
            canvases[page] == nil && retiring[page] == nil,
            "page \(page) was unloaded while it has a canvas"
        )
        snapshots[page] = nil
        links[page] = nil
        placeholders[page]?.text = PlaceholderCopy.waiting
    }

    /// Kept for a page with no canvas yet, which is built with them. Nothing
    /// is drawn, so it need not wait for a stroke.
    package func liftTapes(_ isLifted: Bool, on page: PageID) { canvases[page]?.liftTapes(isLifted) }

    package func setLinks(_ links: PageLinks, on page: PageID) {
        guard snapshots[page] != nil else { return }
        self.links[page] = links
        canvases[page]?.links = links
    }

    /// One page's retire. Not on the seam: nothing outside the runtime
    /// retires a single page, and `retireAll` is how the binding closes.
    func retire(_ page: PageID) -> RetireOutcome {
        if let canvas = canvases[page] {
            switch canvas.retire() {
            case .deferred:
                pagesToRetireWhenStrokeEnds.insert(page)
                return .deferred
            case .retired:
                releaseCanvas(page, canvas)
                showPlaceholderIfNeeded(for: page)
                layoutSlots()
                return .retired
            }
        }
        // No canvas: the page was a placeholder, and its final report says so.
        if pagesAwaitingRetireReport.remove(page) != nil {
            reporter.retired(page, finalInk: nil)
        }
        return .retired
    }

    /// Tears the runtime down and retires every live page, delivering final
    /// reports. Returns the pages whose retire was deferred because a stroke
    /// is in flight; the notebook defers its own check by exactly those.
    package func retireAll() -> [PageID] {
        // While there is still somebody to tell: the view goes later, and what
        // it reports to may have gone by then.
        putWheelAway()
        isTornDown = true
        tellAudience()
        aside?.stop()
        stopFollowingStrip()
        scrollView.isScrollEnabled = false
        pendingScroll = nil
        // Close is reached from the library, where no canvas is in a window. A
        // use still drawing there is one UIKit never ended, and nothing can
        // touch it now: it ends here, so close does not wait on it.
        for canvas in Array(canvases.values) + Array(retiring.values) where canvas.view.window == nil {
            canvas.endUntouchableToolUseNow("closed outside the window")
        }
        var deferred: [PageID] = []
        for page in order where canvases[page] != nil || pagesAwaitingRetireReport.contains(page) {
            if retire(page) == .deferred { deferred.append(page) }
        }
        TNLog.event(.canvas, "retireAll: \(order.count) pages, \(deferred.count) deferred")
        return deferred
    }

    // MARK: - Told

    /// The editing environment, on every live canvas and on every canvas
    /// built after this. Each half goes down only when it changed: a canvas
    /// handed a tool commits an open session, clears a selection, or
    /// restyles selected words, so a theme alone must not hand it one.
    package func apply(_ environment: CanvasEnvironment) {
        let told = self.environment
        self.environment = environment
        if environment.theme != told.theme {
            if isViewLoaded { paintGround() }
            for canvas in canvases.values { canvas.apply(environment.theme) }
            pullIndicator.apply(environment.theme)
            if showsBoards { zoomPill.apply(environment.theme) }
            ruler?.apply(environment.theme)
            zoomWindow?.apply(environment.theme)
            sideTabs?.view.apply(environment.theme)
            sideTabs?.tags.apply(environment.theme)
        }
        if environment.appearance != told.appearance {
            if isViewLoaded { paintTrait() }
            for (page, canvas) in canvases { canvas.apply(appearance(of: page), fill: fill(of: page)) }
            if let page = zoomWindow?.page, descriptors[page] != nil { zoomWindow?.paint(fill(of: page)) }
        }
        if environment.theme != told.theme || environment.appearance != told.appearance {
            for (page, placeholder) in placeholders { placeholder.apply(environment.theme, appearance: appearance(of: page), fill: fill(of: page)) }
        }
        if environment.tool != told.tool {
            for canvas in canvases.values { canvas.apply(tool: environment.tool) }
        }
        if environment.lassoSensitivity != told.lassoSensitivity {
            for canvas in canvases.values { canvas.lassoSensitivity = environment.lassoSensitivity }
        }
        setGestures()
        if environment.isReading != told.isReading {
            if environment.isReading { putWheelAway() }
            for canvas in canvases.values { canvas.setReading(environment.isReading) }
        }
        if environment.fingerTaps.double != told.fingerTaps.double {
            for canvas in canvases.values { canvas.doubleTap = environment.fingerTaps.double }
        }
        if environment.linesUp != told.linesUp {
            for canvas in canvases.values { canvas.linesUp = environment.linesUp }
        }
        if environment.typing != told.typing {
            for canvas in canvases.values { canvas.typing = environment.typing }
        }
        for canvas in canvases.values { canvas.arrowLook = environment.arrows }
        if environment.typingColors != told.typingColors {
            for canvas in canvases.values { canvas.typingColors = environment.typingColors }
        }
        if environment.fonts != told.fonts {
            for canvas in canvases.values { canvas.fonts = environment.fonts }
        }
        if environment.scrolling != told.scrolling, !showsBoards, isViewLoaded, !isTornDown {
            rearrangeScrolling()
        }
        if environment.isRulerOut != told.isRulerOut, isViewLoaded { showRuler() }
        if environment.zoomWindow != told.zoomWindow, isViewLoaded { showZoomWindow() }
        if environment.tool != told.tool || environment.scrolling != told.scrolling { zoomWindow?.offer() }
        if environment.audience != told.audience || environment.appearance != told.appearance { tellAudience() }
        if environment.asideTool != told.asideTool || environment.theme != told.theme || environment.isReading != told.isReading {
            aside?.apply(asideTool, theme: environment.theme)
        }
    }

    /// The gestures of two fingers and of a Pencil held still, while they are
    /// for something.
    private func setGestures() {
        undoTap.isEnabled = isAllowed(environment.fingerTaps.two)
        // The laser held still is somebody making a point.
        tipHold.isEnabled = environment.tipHolds && !environment.isReading && !isLaser
        #if targetEnvironment(simulator)
        // One finger is the Pencil there, and turns no page under what it draws.
        scrollView.panGestureRecognizer.minimumNumberOfTouches = environment.isReading && !isLaser ? 1 : 2
        #else
        scrollView.panGestureRecognizer.minimumNumberOfTouches = isLaser ? 2 : 1
        #endif
        scrollView.panGestureRecognizer.allowedTouchTypes = CanvasTouches.navigating(isReading: environment.isReading, isLaser: isLaser)
    }

    /// Whether a tap of the fingers may do `effect` now: in a notebook open to
    /// read only there is nothing to undo, to redo or to paste.
    private func isAllowed(_ effect: FingerTapEffect) -> Bool {
        switch effect {
        case .nothing: false
        case .fitPage: true
        case .undo, .redo, .editMenu: !environment.isReading
        }
    }

    // MARK: The side tabs

    package func setSideTabs(_ sections: [NotebookSection]) {
        guard sections != self.sections else { return }
        let before = self.sections
        self.sections = sections
        guard isViewLoaded, !isTornDown else { return }
        // One that is renamed or recolored stays, and one that comes or goes
        // moves the ones below it.
        let isSeen = view.window != nil && !before.isEmpty && sections.map(\.id) != before.map(\.id)
        if isSeen { CanvasMotion.animate(on: Motion.settle) { self.showSideTabs() } } else { showSideTabs() }
    }

    package func setPageTags(_ tags: [PageID: [NoteTag]]) {
        guard tags != pageTags else { return }
        pageTags = tags
        guard isViewLoaded, !isTornDown else { return }
        showSideTabs()
    }

    /// The tags of the page the column is for.
    var tagsShown: [NoteTag] { sideTabPage.map { pageTags[order[$0]] ?? [] } ?? [] }

    private func showSideTabs() {
        guard !sections.isEmpty || !pageTags.isEmpty, !showsBoards else {
            sideTabs?.putAway()
            sideTabs = nil
            return
        }
        let isNew = sideTabs == nil
        let tabs = sideTabs ?? CanvasSideTabs(over: self, theme: environment.theme)
        sideTabs = tabs
        tabs.view.show(sections)
        tabs.place(follows: true)
        guard isNew, view.window != nil else { return }
        // Out from under the page.
        tabs.view.transform = CGAffineTransform(translationX: UIAccessibility.isReduceMotionEnabled ? 0 : -SideTabLayout.mostWide / 2, y: 0)
        tabs.view.alpha = 0
        CanvasMotion.animate(on: Motion.arrive) {
            tabs.view.transform = .identity
            tabs.place(follows: false)
        }
    }

    /// The page the tabs are for: the one being read, or where the pages are
    /// going.
    var sideTabPage: Int? { sideTabPageID.flatMap { positions[$0] } }
    var sideTabPageID: PageID? { turningToward ?? currentPageID }

    var isStripAtFit: Bool { CanvasRoom.isAtFit(zoom: scrollView.zoomScale, fit: scrollView.minimumZoomScale) }

    /// The room beside the page at its fit, where the tabs stand whatever the
    /// page does meanwhile.
    var sideTabRoom: SideTabLayout.Room? {
        let size = view.bounds.size
        guard size.width > 0, size.height > 0, let index = sideTabPage, order.indices.contains(index),
              let geometry = descriptors[order[index]]?.geometry else { return nil }
        let clear = PageFit.clear(size, insets: chromeInsets)
        let limit = min(size.width, clear.maxX + SideTabColumn.reserve)
        let foot = size.height - max(size.height - clear.maxY, footRoom) - 12
        if let strip, strip.pages.indices.contains(index) {
            if strip.direction == .horizontal {
                return SideTabLayout.Room(edge: limit - SideTabColumn.reserve, limit: limit, top: clear.minY + 12, foot: foot, isOver: true)
            }
            return SideTabLayout.Room(edge: clear.minX + strip.pages[index].maxX, limit: limit, top: clear.minY + 12, foot: foot)
        }
        let page = PageFit.rect(geometry, in: size, insets: chromeInsets)
        return SideTabLayout.Room(edge: page.maxX, limit: limit, top: max(clear.minY, page.minY) + 12, foot: min(foot, page.maxY - 12))
    }

    /// Whether a page on the screen lies over any of `rect` that a person
    /// would see.
    func isCovered(_ rect: CGRect) -> Bool {
        let inner = rect.insetBy(dx: min(4, rect.width / 3), dy: 2)
        return canvases.keys.contains { page in
            guard let place = placeOnGlass(of: page), let size = descriptors[page]?.geometry else { return false }
            return CGRect(origin: place.origin, size: CGSize(width: size.width * place.zoom, height: size.height * place.zoom)).intersects(inner)
        }
    }

    /// A button, a bar or words over the page, which keep their own touches.
    func isOnControl(_ touch: UITouch) -> Bool {
        var at = touch.view
        while let view = at, view !== scrollView {
            if view is UIControl || view is SelectionBar || view is UITextView { return true }
            at = view.superview
        }
        return false
    }

    func sideTabsTake(_ touch: UITouch) -> Bool { sideTabs?.takes(touch) ?? false }
    func sideTabTouched(_ tab: SideTabID, at frame: CGRect, isHeld: Bool) { reporter.sideTabTouched(tab, at: frame, isHeld: isHeld) }
    func tagTouched(_ tag: TagID?, at frame: CGRect) { reporter.tagTouched(tag, at: frame) }

    /// The tabs moved with what they stand beside, or to another page's edge.
    private func moveSideTabs(to page: Bool = false) {
        guard let sideTabs else { return }
        guard page, view.window != nil else { return sideTabs.place(follows: page) }
        CanvasMotion.animate(on: Motion.settle) { sideTabs.place(follows: true) }
    }

    // MARK: The ruler

    private func showRuler() {
        guard environment.isRulerOut else {
            ruler?.putAway()
            return
        }
        let ruler = ruler ?? CanvasRuler(over: self, theme: environment.theme)
        self.ruler = ruler
        undoTap.delegate = ruler
        menuTap.delegate = ruler
        ruler.bringOut()
    }

    func rulerPutAway() { reporter.rulerPutAway() }

    /// Over the pages and the zoom window, and under what floats over them.
    func placeRulerView(_ view: UIView) {
        let under = zoomWindow.flatMap { $0.view.superview === self.view ? $0.view : nil }
        self.view.insertSubview(view, aboveSubview: under ?? scrollView)
    }

    /// Where the ruler's middle is kept: the part of the window the chrome
    /// leaves clear, a finger's width in from its edges.
    var rulerWindow: CGRect {
        let clear = PageFit.clear(view.bounds.size, insets: chromeInsets)
        return clear.insetBy(dx: min(44, clear.width / 2), dy: min(44, clear.height / 2))
    }

    /// The page a ruler lying at `point` lies on: the current one, or in a
    /// strip the one under it or nearest to it.
    func pageUnderRuler(at point: CGPoint) -> PageID? {
        guard let strip, !strip.isEmpty else { return currentPageID }
        let shown = canvases.filter { !$0.value.view.isHidden }.keys
        return shown.min { rulerDistance(from: point, to: $0) < rulerDistance(from: point, to: $1) }
    }

    private func rulerDistance(from point: CGPoint, to page: PageID) -> CGFloat {
        guard let place = placeOnGlass(of: page), let size = descriptors[page]?.geometry else { return .infinity }
        let rect = CGRect(origin: place.origin, size: CGSize(width: size.width * place.zoom, height: size.height * place.zoom))
        return hypot(max(rect.minX - point.x, 0, point.x - rect.maxX), max(rect.minY - point.y, 0, point.y - rect.maxY))
    }

    /// Where a page is drawn on the canvas. Between two pages turned one at a
    /// time it is where the page rests, so the ruler stays while they pass
    /// under it.
    func placeOnGlass(of page: PageID) -> PageCanvasController.PagePlace? {
        guard let canvas = canvases[page], !canvas.view.isHidden else { return nil }
        var place = canvas.shown
        if strip != nil {
            place.origin.x += canvas.view.frame.minX - placedOffset.x
            place.origin.y += canvas.view.frame.minY - placedOffset.y
        }
        return place
    }

    var isPencilWriting: Bool { canvases.values.contains(where: \.isToolInUse) }

    /// Whether fingers are already moving the pages.
    var isMovingPages: Bool {
        scrollView.isDragging || scrollView.isZooming || canvases.values.contains { $0.scrollView.isDragging || $0.scrollView.isZooming }
    }

    func pageDidMove(_ page: PageID) {
        ruler?.pageMoved(page)
        if page == currentPageID { for view in audience { view.moved() } }
    }
    /// The ruler's, or the zoom window's frame's.
    func rulerTakes(_ touch: UITouch) -> Bool { rulerCovers(touch) || zoomWindow?.takes(touch) == true }
    func rulerCovers(_ touch: UITouch) -> Bool { ruler?.takes(touch) ?? false }
    func rulerLine(on page: PageID, at point: CGPoint, halfWidth: CGFloat, limit: CGRect?, inZoomWindow: Bool) -> RulerLine? {
        guard let place = inZoomWindow ? zoomWindow?.placeOnGlass : placeOnGlass(of: page) else { return nil }
        return ruler?.line(at: point, on: place, halfWidth: halfWidth, limit: limit)
    }

    // MARK: Presenting

    private var isLaser: Bool {
        if case .laser = environment.tool { true } else { false }
    }

    /// Every view of the page for an audience that is up.
    private var audience: [AudienceView] { audienceViews.allObjects }
    var audienceSetup: AudienceSetup? { isTornDown ? nil : environment.audience }

    package func audienceView(frames: Float) -> UIView {
        let view = AudienceView(of: self, frames: frames)
        audienceViews.add(view)
        return view
    }

    private func tellAudience() {
        for view in audience { view.follow() }
    }

    /// Where `canvas`'s page is looked at from in an audience's view of `size`.
    func audienceCamera(of canvas: PageCanvasController, in size: CGSize, whole: Bool) -> AudienceCamera? {
        guard isViewLoaded, layoutBounds != .zero else { return nil }
        let page = canvas.geometry.rect, isBoard = canvas.geometry.isBoard
        if whole {
            guard isBoard else { return .whole(page, in: size) }
            let content = canvas.content
            // Not every scrap larger than life.
            if !content.isEmpty { return .whole(content.insetBy(dx: min(-40, 320 - content.width / 2), dy: min(-40, 240 - content.height / 2)), in: size) }
        }
        return .following(shownPage(canvas.pageID), on: page, isBoard: isBoard, in: size)
    }

    package func asideView() -> UIView { asideCanvas }

    private var asideCanvas: AsideCanvas {
        let view = aside ?? AsideCanvas(reporter: reporter, tool: asideTool, theme: environment.theme)
        aside = view
        return view
    }

    package func installAside(_ ink: Ink?, beside page: PageID) {
        // It can be known before the app has put the canvas up.
        if !isTornDown { asideCanvas.install(ink, beside: page) }
    }

    /// What writes in My notes, where nothing does in a notebook open to read.
    private var asideTool: CanvasTool? { environment.isReading ? nil : environment.asideTool }

    // MARK: The zoom window

    private func showZoomWindow() {
        guard !isTornDown, let setup = environment.zoomWindow, zoomWindowPlace != nil else {
            zoomWindow?.putAway()
            makeFootRoom()
            return
        }
        let window = zoomWindow ?? CanvasZoomWindow(over: self, theme: environment.theme)
        zoomWindow = window
        // First the room at the foot, so the page can go where it is asked.
        makeFootRoom()
        window.bringOut(setup)
    }

    package func setZoomWindowPlace(_ place: CGRect?) {
        guard place != zoomWindowPlace else { return }
        zoomWindowPlace = place
        guard isViewLoaded, environment.zoomWindow != nil else { return }
        guard let window = zoomWindow, window.isOut, place != nil else { return showZoomWindow() }
        guard isZoomWindowPlaceOurs else { return }
        makeFootRoom()
        // With what moved beside it, on the pane's spring; what it shows is
        // drawn at its new size at once.
        if view.window != nil { CanvasMotion.animate(on: Motion.pane) { window.placeChanged() } } else { window.placeChanged() }
        window.keepInSight(animated: view.window != nil)
    }

    /// Whether the place told is one in this canvas. As the app's window
    /// turns, the canvas is laid out and the place is told one after the
    /// other, in either order: one that isn't at the canvas's foot is for the
    /// other size, and nothing is moved for it until both have come.
    private var isZoomWindowPlaceOurs: Bool {
        guard let place = zoomWindowPlace else { return false }
        return view.bounds.contains(place) && view.bounds.maxY - place.maxY < place.height
    }

    /// The pages may be scrolled clear of the window while it is out, and
    /// none is fitted anew for it: nothing on the page moves as it comes.
    private func makeFootRoom(animated: Bool = true) {
        let place = environment.zoomWindow == nil ? nil : zoomWindowPlace
        guard place == nil || isZoomWindowPlaceOurs else { return }
        // A toolbar along the foot stands over the window, by its own share.
        let room = place.map { view.bounds.height - $0.minY + max(12, toolbarInsets.bottom) } ?? 0
        guard room != windowRoom else { return }
        windowRoom = room
        giveRoom(animated: animated)
    }

    private func giveRoom(animated: Bool) {
        let animated = animated && view.window != nil && layoutBounds != .zero
        for canvas in canvases.values { canvas.setRoom(window: windowRoom, card: cardCover, animated: animated) }
        let move = { [self] in
            placeZoomPill()
            if strip != nil { layoutStrip() }
            moveSideTabs()
        }
        if animated { CanvasMotion.animate(on: Motion.pane, move) } else { move() }
        tellWritingPlace()
    }

    /// A card came up over the page, changed its height, went to the other end
    /// of it, or left. The pages may be scrolled clear of it, and none is moved
    /// as it comes. What was scrolled into that room goes back when it leaves,
    /// and only once no hand has been on the page for a moment: a tap that puts
    /// a shape down may be the start of a loop, and nothing moves under it.
    package func setCardCover(_ cover: UIEdgeInsets) {
        guard cover != toldCover else { return }
        toldCover = cover
        coverGoing?.cancel()
        coverGoing = nil
        let both = UIEdgeInsets(top: max(cardCover.top, cover.top), left: 0, bottom: max(cardCover.bottom, cover.bottom), right: 0)
        takeCover(both)
        if both != cover { letCoverGo() }
    }

    private func letCoverGo() {
        let go = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self, !self.isTornDown else { return }
                if self.isUnderHand { self.letCoverGo() } else { self.takeCover(self.toldCover) }
            }
        }
        coverGoing = go
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.coverPause, execute: go)
    }

    /// As long as the zoom window waits before it goes on.
    static let coverPause: TimeInterval = 0.4

    private var isUnderHand: Bool {
        isPencilWriting || scrollView.isDragging || scrollView.isDecelerating || scrollView.isZooming || canvases.values.contains(where: \.isUnderHand)
    }

    private func takeCover(_ cover: UIEdgeInsets) {
        guard cover != cardCover else { return }
        cardCover = cover
        if isViewLoaded { giveRoom(animated: true) }
    }

    /// The chrome's insets with the zoom window's and a card's among them:
    /// where the page is seen.
    var openInsets: UIEdgeInsets {
        var insets = chromeInsets
        insets.bottom = max(insets.bottom, footRoom)
        insets.top = max(insets.top, headRoom)
        return insets
    }

    private var openArea: CGRect { CanvasRoom.open(view.bounds.size, insets: chromeInsets, foot: footRoom, head: headRoom) }

    /// Over the pages, and under the ruler and what floats over them.
    func placeZoomWindow(_ window: UIView) {
        if let ruler, ruler.view.superview === view {
            view.insertSubview(window, belowSubview: ruler.view)
        } else {
            view.insertSubview(window, aboveSubview: scrollView)
        }
    }

    func descriptor(of page: PageID) -> PageDescriptor? { descriptors[page] }
    func canvas(of page: PageID?) -> PageCanvasController? { page.flatMap { canvases[$0] } }
    func fillShown(of page: PageID) -> RGBA8 { fill(of: page) }
    var canUndo: Bool { undoFilter.canUndo }

    /// Whether the tool in hand has a thickness to set.
    var toolHasWidth: Bool {
        switch environment.tool {
        case .pen, .eraser: true
        case .bucket, .lasso, .text, .tape, .laser: false
        }
    }

    /// Whether the hand on the glass may be the one that writes.
    func isPencilNear(_ page: PageID?) -> Bool { isPencilWriting || canvas(of: page)?.isHandNear == true }

    func undoFromZoomWindow() { reporter.undoRequested() }
    func zoomWindowPutAway() { reporter.zoomWindowPutAway() }
    func zoomWindowWidths(at frame: CGRect) { reporter.zoomWindowWidthsRequested(at: frame) }

    /// The part of `page` that is seen, the zoom window over it or not, or
    /// the whole of one that is not.
    func shownPage(_ page: PageID) -> CGRect {
        guard let shown = canvases[page]?.shownPart(in: view, clearOf: chromeInsets) else { return descriptors[page]?.geometry.rect ?? .zero }
        return CGRect(x: shown.x, y: shown.y, width: shown.width, height: shown.height)
    }

    private func onGlass(_ rect: CGRect, of page: PageID) -> CGRect? {
        placeOnGlass(of: page).map {
            CGRect(x: $0.origin.x + rect.minX * $0.zoom, y: $0.origin.y + rect.minY * $0.zoom, width: rect.width * $0.zoom, height: rect.height * $0.zoom)
        }
    }

    func isInSight(_ rect: CGRect, on page: PageID) -> Bool {
        // Where pages turn one at a time, only one is.
        guard strip != nil || page == currentPageID else { return false }
        return onGlass(rect, of: page).map { openArea.intersects($0) && openArea.minY <= $0.midY && openArea.maxY >= $0.midY } ?? false
    }

    /// The zoom window's part of `page` brought where it can be seen, unless
    /// the pages are going somewhere already: as it `goesOn` down the page,
    /// or because the window, the chrome or the canvas changed round it
    /// (`PageCanvasController.bringClear`).
    func bringClear(_ rect: CGRect, on page: PageID, goesOn: Bool = true, animated: Bool = true) {
        let isGoing = isMovingPages || jump != nil || scrollView.isDecelerating
        guard let strip, !strip.isEmpty else {
            // Turned with the pages in hand, the page still goes to its rest.
            guard let canvas = canvases[page], goesOn ? !isGoing : !canvas.scrollView.isDragging else { return }
            // As large as the canvas is now, before its place is read.
            canvas.view.layoutIfNeeded()
            return canvas.bringClear(rect, goesOn: goesOn, animated: animated)
        }
        guard !isGoing, goesOn || liftRoom == .zero, let index = positions[page], let geometry = descriptors[page]?.geometry else { return }
        let now = scrollView.contentOffset, zoom = scrollView.zoomScale
        // At the fit, back from the room under the last page.
        let from = !goesOn && CanvasRoom.isAtFit(zoom: zoom, fit: 1) ? strip.clamped(now, zoom: zoom, overZoomWindow: true) : now
        // Off the strip itself: a turn may leave it too far off for its canvas
        // to be told where it is.
        let sheet = strip.rect(at: index, zoom: zoom), scale = sheet.width / geometry.width
        let place = CGRect(
            x: sheet.minX + rect.minX * scale - from.x, y: sheet.minY + rect.minY * scale - from.y, width: rect.width * scale, height: rect.height * scale
        )
        let shift = CanvasRoom.shift(bringing: place, into: openArea, goesOn: goesOn) ?? .zero
        let to = strip.clamped(CGPoint(x: from.x + shift.dx, y: from.y + shift.dy), zoom: zoom)
        // There already, and still on the way to where it was brought before
        // the last change, it stays.
        let isThere = isResting(at: to)
        guard !isThere || isBringingClear && scrollView.isScrollAnimating else { return }
        isBringingClear = animated && view.window != nil && !isThere
        scrollView.setContentOffset(to, animated: isBringingClear)
        // No callback ends a move that is not seen, and it may be made in a
        // layout, where nothing is reported.
        if !isBringingClear { DispatchQueue.main.async { @MainActor [weak self] in self?.settle() } }
    }

    func pageCameDown(_ page: PageID) { zoomWindow?.keepInSight(animated: true) }

    /// The strip is scrolling the zoom window's part into sight, and is going
    /// to no page.
    private var isBringingClear = false

    private func pageAfter(_ page: PageID) -> PageID? {
        guard let index = positions[page], index + 1 < order.count else { return nil }
        return order[index + 1]
    }

    /// Whether there is a page after `page`, or a pull would add one.
    func canGoPast(_ page: PageID?) -> Bool {
        guard let page, !showsBoards else { return false }
        return pageAfter(page) != nil || environment.scrolling.pullsToAddPage && !environment.isReading
    }

    /// On to the next page, or past the last one as a pull past it goes.
    func goPast(_ page: PageID?) {
        guard let page, canGoPast(page), pendingBoundary == nil else { return }
        if let next = pageAfter(page) { scroll(to: next) } else { reportBoundary(.end) }
    }

    func pagePencilLands(_ page: PageID, inZoomWindow: Bool) {
        if inZoomWindow { zoomWindow?.pencilLands() } else { zoomWindow?.pageUsed(page) }
    }

    func pageZoomWindowUsed(_ page: PageID, wrote stroke: InkStroke?) { zoomWindow?.pencilUsed(wrote: stroke) }

    func pageDidSettleCloseUp(_ page: PageID, _ view: PageView?) { reporter.closeUpSettled(on: page, view) }

    package func setTemporaryTool(_ tool: CanvasTool?) -> Bool {
        if tool != nil {
            guard temporaryTool == nil, !usedTemporaryTool else { return false }
            temporaryTool = tool
            for canvas in canvases.values { canvas.temporaryTool = tool }
            return false
        }
        let used = usedTemporaryTool
        usedTemporaryTool = false
        temporaryTool = nil
        for canvas in canvases.values { canvas.temporaryTool = nil }
        return used
    }

    func pageUsedTemporaryTool() {
        temporaryTool = nil
        usedTemporaryTool = true
        for canvas in canvases.values { canvas.temporaryTool = nil }
        TNLog.event(.canvas, "Pencil contact started the squeeze's tool")
    }

    // MARK: The wheel

    package func openWheel(_ ring: WheelRing) {
        // One that stood gives way, and nothing is said of it: the editor holds
        // the new one already, and would take the word for that one's.
        closeWheel()
        // Under a sheet or a popover there is nothing to point into.
        guard !isTornDown, isViewLoaded, let window = view.window, window.rootViewController?.presentedViewController == nil else {
            reporter.wheelClosed()
            return
        }
        wheel = WheelInput(ring, over: view, in: window) { [weak self] sight in
            self?.reporter.wheelMoved(sight)
        } ended: { [weak self] end in
            guard let self else { return }
            wheel = nil
            switch end {
            case .picked(let spot, let seen): reporter.wheelPicked(spot, seen: seen)
            case .closed: reporter.wheelClosed()
            }
        }
    }

    package func letGoOfWheel() { wheel?.letGo() }

    package var lastTip: CGPoint? {
        guard let canvas = canvases.values.max(by: { $0.usedLast < $1.usedLast }) else { return nil }
        return canvas.lastTip(in: view)
    }

    package var pencilWasHere: CFTimeInterval {
        canvases.values.contains { $0.isPencilOver || $0.isStrokeInFlight } ? .infinity : canvases.values.map(\.usedLast).max() ?? -.infinity
    }

    package func closeWheel() {
        wheel?.remove()
        wheel = nil
    }

    /// Nothing can touch the wheel any more, or it is out of place.
    private func putWheelAway() {
        guard wheel != nil else { return }
        closeWheel()
        reporter.wheelClosed()
    }

    /// The Pencil has rested where it landed. The page gives up what it began
    /// there, or keeps the touch, and then this is no gesture.
    private func tipHeld(at point: CGPoint) -> Bool {
        guard !isTornDown, canvas(under: point)?.giveUpHeldTip() == true else { return false }
        reporter.tipHeld(at: point)
        return true
    }

    private func canvas(under point: CGPoint) -> PageCanvasController? {
        if let zoomWindow, zoomWindow.isOut, zoomWindow.view.frame.contains(point) { return canvas(of: zoomWindow.page) }
        return canvases.values.first { $0.isToolInUse } ?? canvases.values.first { canvas in
            canvas.view.superview != nil && canvas.view.convert(canvas.view.bounds, to: view).contains(point)
        }
    }

    /// The appearance one page is drawn in: the tab's, unless the page's
    /// ground says which, as a photo, a PDF page and dark paper do.
    private func appearance(of page: PageID) -> PageAppearance {
        environment.appearance.page(ground(of: page))
    }

    /// The colour under the page until its composite lands.
    private func fill(of page: PageID) -> RGBA8 {
        environment.appearance.fill(ground(of: page))
    }

    private func ground(of page: PageID) -> PageGround {
        guard let descriptor = descriptors[page] else {
            TNPrecondition.fail("page \(page) has a surface and no place in the page list")
        }
        return descriptor.ground
    }

    /// Told when the app leaves the foreground: every touch was cancelled,
    /// and a tool use UIKit did not end, ends.
    package func endToolUses() {
        _ = setTemporaryTool(nil)
        putWheelAway()
        endToolUses(because: "the app left the foreground")
    }

    private func endToolUses(because reason: String) {
        for canvas in Array(canvases.values) + Array(retiring.values) {
            canvas.endUntouchableToolUse(reason)
        }
    }

    /// Every open text box commits, as a tap away commits it, and its
    /// report reaches the notebook before this returns.
    package func commitTextEditing() {
        for canvas in canvases.values { canvas.commitTextEditing() }
    }

    /// The pages in view over their ground, at rest: nil while the Pencil is
    /// on one of them, or there is nothing yet to see.
    package func pictureShown() -> CanvasPicture? {
        guard isViewLoaded, !isTornDown, !isStrokeInFlight, !view.bounds.isEmpty, let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        let scale = max(traitCollection.displayScale, 1)
        let width = Int((view.bounds.width * scale).rounded()), height = Int((view.bounds.height * scale).rounded())
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.interpolationQuality = .none
        context.setFillColor(MacaronGround.colour(environment.theme).cgColor)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        var things: [CanvasPicture.Thing] = []
        for canvas in canvases.values where !canvas.view.isHidden {
            let frame = canvas.view.convert(canvas.view.bounds, to: view)
            guard frame.intersects(view.bounds), let image = canvas.frameShown() else { continue }
            context.draw(image, in: CGRect(
                x: (frame.minX * scale).rounded(), y: CGFloat(height) - (frame.minY * scale).rounded() - CGFloat(image.height),
                width: CGFloat(image.width), height: CGFloat(image.height)
            ))
            things += canvas.thingsShown(at: frame.origin)
        }
        guard let data = context.data else { return nil }
        let bytes = Array(UnsafeRawBufferPointer(start: data, count: width * height * 4))
        return CanvasPicture(width: width, height: height, scale: scale, bytes: bytes, things: things)
    }

    package func shownPart(of page: PageID) -> PageRect? {
        guard isViewLoaded else { return nil }
        return canvases[page]?.shownPart(in: view, clearOf: openInsets)
    }

    package func selectInserted(_ selection: CanvasSelection, on page: PageID) {
        canvases[page]?.selectInserted(selection)
        takeEditMenu()
    }

    package func requestElement(on page: PageID) { canvases[page]?.performSelectionAction(.saveElement) }

    package func requestCard(on page: PageID) { canvases[page]?.performSelectionAction(.makeCard) }

    package func requestDuplicate(on page: PageID) {
        if let canvas = canvases[page], canvas.canDuplicate { canvas.performSelectionAction(.duplicate) }
    }

    package func place(at point: CGPoint) -> PageSpot? {
        guard isViewLoaded else { return nil }
        for (page, canvas) in canvases where retiring[page] == nil && !canvas.view.isHidden {
            if let there = canvas.pagePoint(at: point, in: view) { return PageSpot(page: page, point: there) }
        }
        return nil
    }

    package func showAsking(_ isWorking: Bool, on page: PageID) { canvases[page]?.showAsking(isWorking) }

    package func showWriting(_ isUp: Bool, on page: PageID) { canvases[page]?.showWriting(isUp) }

    package func straighten(_ groups: [CarriedStrokes], over seconds: Double, on page: PageID) {
        canvases[page]?.straighten(groups, over: UIAccessibility.isReduceMotionEnabled ? 0 : seconds)
    }

    package func writingPlace(on page: PageID) -> (bar: CGRect, around: CGRect)? {
        guard let canvas = canvases[page], let place = canvas.writingPlace else { return nil }
        return (view.convert(place.bar, from: canvas.view), view.convert(place.around, from: canvas.view))
    }

    package func finishWriting(_ edit: SelectionEdit?, over seconds: Double, on page: PageID) -> Bool {
        canvases[page]?.finishWriting(edit, over: UIAccessibility.isReduceMotionEnabled ? 0 : seconds) ?? false
    }

    package func zoomToFit() {
        guard !isTornDown, !isStrokeInFlight, let page = currentPageID, let canvas = canvases[page] else { return }
        if showsBoards {
            canvas.fitInk()
        } else if strip != nil {
            guard !CanvasRoom.isAtFit(zoom: scrollView.zoomScale, fit: scrollView.minimumZoomScale) else { return }
            scrollView.setZoomScale(scrollView.minimumZoomScale, animated: true)
            followStripIfAnimating()
        } else {
            canvas.zoomToFit()
        }
    }

    /// What the system undo gesture is allowed to offer. The depth of the
    /// stack is the notebook's, so the answer is told rather than computed.
    /// The chrome moved over the canvas: `insets` is all of it, `toolbar`
    /// the toolbar's share. Every live page moves by the rules of
    /// `PageCanvasController.setChromeInsets`, and every placeholder, which
    /// is a page at its fit, with it; nothing is reported, because no page
    /// turned. Not animated before the first layout, which has no place to
    /// move from.
    package func setChromeInsets(_ insets: UIEdgeInsets, toolbar: UIEdgeInsets = .zero) {
        waitingChrome = nil
        if isStrokeInFlight {
            waitingChrome = (insets, toolbar)
            return
        }
        guard insets != chromeInsets || toolbar != toolbarInsets else { return }
        let roomChanged = insets.subtracting(toolbar) != chromeInsets.subtracting(toolbarInsets)
        chromeInsets = insets
        toolbarInsets = toolbar
        if isViewLoaded { makeFootRoom() }
        let animated = isViewLoaded && view.window != nil && layoutBounds != .zero
        for canvas in canvases.values { canvas.setChromeInsets(insets, toolbar: toolbar, animated: animated) }
        if animated {
            // In a strip the chrome moves the whole strip: the page point in
            // the middle of the old clear area goes to the middle of the new
            // one, as a page in a slot does, on the same spring, and every
            // view it moves, the pinned canvases and what they are told
            // among them, moves on it together.
            CanvasMotion.animate(on: roomChanged ? Motion.pane : Motion.land) {
                self.placeZoomPill()
                self.layoutSlots()
            } completion: { _ in
                // It has gone along with its page; now it is kept clear of
                // the chrome.
                self.ruler?.windowChanged(animated: true)
            }
        } else {
            if isViewLoaded { placeZoomPill() }
            layoutSlots()
            ruler?.windowChanged(animated: false)
        }
        if isViewLoaded, isZoomWindowPlaceOurs { zoomWindow?.keepInSight(animated: animated) }
        tellWritingPlace()
    }

    /// In the bottom-left corner the chrome leaves, where a notebook's page
    /// count is.
    private func placeZoomPill() {
        guard showsBoards else { return }
        zoomPill.frame.origin = CGPoint(
            x: chromeInsets.left + ZoomPill.margin,
            y: view.bounds.height - max(chromeInsets.bottom + ZoomPill.margin, footRoom) - ZoomPill.size.height
        )
    }

    package func setUndoAvailability(canUndo: Bool, canRedo: Bool) {
        undoFilter.setAvailability(canUndo: canUndo, canRedo: canRedo)
        zoomWindow?.offer()
    }

    // MARK: - Layout

    var currentLayout: SlotLayout {
        SlotLayout(slot: scrollView.bounds.size, pageCount: order.count, direction: scrolling.direction)
    }

    /// The pages held now, nearest the focus first. None before the first
    /// layout, unless a scroll has asked for a page.
    private var currentWindow: PageWindow? {
        guard !isResting else { return nil }
        let layout = currentLayout
        guard !layout.isEmpty || pendingScroll != nil else { return nil }
        guard let focus = (focusPageID ?? currentPageID).flatMap({ order.firstIndex(of: $0) }) else { return nil }
        let previous = (previousFocusPageID ?? currentPageID).flatMap { order.firstIndex(of: $0) }
        if showsBoards {
            // A board can hold as much ink as a notebook, so its neighbours
            // are not kept ready: only the one shown, and the one it slides
            // away from.
            let shown = previous.map { $0 == focus ? [focus] : [focus, $0] } ?? [focus]
            return PageWindow(live: shown, decoded: shown)
        }
        return SlotLayout.window(focus: focus, previous: previous, travel: travel, pageCount: order.count, shown: strip == nil ? nil : shownIndices())
    }

    /// The window centred on `page`, moved from the page it was centred on.
    private func moveFocus(to page: PageID, from previous: PageID? = nil) {
        let leaving = previous ?? focusPageID ?? currentPageID
        guard page != (focusPageID ?? currentPageID) || previous != nil else { return }
        if let leaving, let from = order.firstIndex(of: leaving), let to = order.firstIndex(of: page), from != to {
            travel = to > from ? 1 : -1
        }
        previousFocusPageID = leaving
        focusPageID = page
        refreshWindow()
    }

    private var currentIndex: Int? {
        currentPageID.flatMap { order.firstIndex(of: $0) }
    }

    private func layoutSlots() {
        defer { moveSideTabs() }
        if scrolling.isContinuous {
            layoutStrip()
            return
        }
        let layout = currentLayout
        strip = nil
        stripView.transform = .identity
        stripView.frame = CGRect(origin: .zero, size: layout.contentSize)
        if scrollView.contentInset != .zero { scrollView.contentInset = .zero }
        scrollView.contentSize = layout.contentSize
        guard !layout.isEmpty else { return }
        for (index, page) in order.enumerated() {
            let slot = layout.frame(at: index)
            canvases[page]?.view.frame = slot
            if let placeholder = placeholders[page], let descriptor = descriptors[page] {
                // A board's placeholder is as large as the board looks.
                placeholder.frame = descriptor.geometry.isBoard ? slot.insetBy(dx: -MacaronPage.radius, dy: -MacaronPage.radius) : PageFit.rect(descriptor.geometry, in: layout.slot, insets: chromeInsets)
                    .offsetBy(dx: slot.minX, dy: slot.minY)
            }
        }
    }

    /// Restates the offset for the page that is already current. Not a turn,
    /// and nothing is reported. In a strip, the page point the strip was
    /// anchored on stays in the middle; one with no anchor yet shows the
    /// current page from its start.
    ///
    /// `pulledBack` is how far the view is stretched past the start, which a
    /// slot's offset is short of its page by. A strip's anchor holds it.
    private func anchorOnCurrentPage(pulledBack: CGFloat = 0) {
        let layout = currentLayout
        guard !layout.isEmpty, let index = currentIndex else { return }
        let target: CGPoint
        if let strip {
            target = stripAnchor.flatMap { offset(holding: $0, in: strip) }
                ?? strip.offset(showing: index, zoom: scrollView.zoomScale, from: scrollView.contentOffset)
        } else {
            target = layout.direction.point(along: layout.start(at: index) - pulledBack, across: 0)
        }
        guard !isResting(at: target) else { return }
        scrollView.setContentOffset(target, animated: false)
        // A restated offset cuts short whatever motion was under way, and
        // fires none of the callbacks that would have ended it.
        endTurn()
    }

    /// Answers the scroll that arrived before there was a viewport to answer
    /// it in. Not animated: this is the opening position, not a turn the user
    /// made, and an animation from page one would be a page turn nobody asked
    /// for. `settle()` is what reports it, so the turn is reported exactly once
    /// and by the one place that reports turns.
    private func consumePendingScroll() {
        guard let page = pendingScroll else { return }
        pendingScroll = nil
        guard !currentLayout.isEmpty, let index = order.firstIndex(of: page) else { return }
        if strip != nil { landing = page }
        scrollView.setContentOffset(arrivalOffset(at: index), animated: false)
        settle()
    }

    // MARK: - The window

    /// Whether any canvas, a departing one included, has a tool use open.
    /// The binding asks before it undoes and before it lets a gesture run.
    package var isStrokeInFlight: Bool {
        canvases.values.contains(where: \.isStrokeInFlight)
            || retiring.values.contains(where: \.isStrokeInFlight)
    }

    /// Builds the canvases the live window wants, retires the ones it does not,
    /// keeps a placeholder under every other slot in the decoded window, and
    /// tells the notebook the complete decoded window when it changes.
    ///
    /// The report is the last thing this does, because a handler answers by
    /// pushing content straight back down and must find the runtime's state
    /// already settled.
    private func refreshWindow() {
        if isStrokeInFlight {
            windowRefreshDeferred = true
            return
        }
        windowRefreshDeferred = false

        guard let window = currentWindow else {
            for (page, canvas) in canvases { retireLiveCanvas(page, canvas) }
            for (page, placeholder) in placeholders {
                placeholder.removeFromSuperview()
                placeholders[page] = nil
            }
            reportWindow([])
            return
        }

        let liveIDs = Set(window.live.map { order[$0] })
        let decodedIDs = window.decoded.map { order[$0] }

        for (page, canvas) in canvases where !liveIDs.contains(page) {
            retireLiveCanvas(page, canvas)
        }

        // Nearest the focus first: build order is the order the person will
        // reach them in.
        for position in window.live {
            applyContent(for: order[position])
        }

        for (page, placeholder) in placeholders where !decodedIDs.contains(page) {
            placeholder.removeFromSuperview()
            placeholders[page] = nil
        }
        for page in decodedIDs where canvases[page] == nil {
            showPlaceholderIfNeeded(for: page)
        }

        layoutSlots()
        noteVisiblePages()
        reportWindow(decodedIDs)
    }

    /// Lets every page go while the notebook is on no screen, or takes up those
    /// there would be now. Where the pages stand, and how far one is zoomed
    /// into, is kept. A stroke still being drawn is waited for, as by any other
    /// change of the window.
    package func setResting(_ isResting: Bool) {
        guard isResting != self.isResting, !isTornDown else { return }
        if isResting { sights = canvases.compactMapValues(\.sight) }
        self.isResting = isResting
        refreshWindow()
    }

    /// Tells the notebook the decoded window when it changed. A page outside
    /// it with no canvas reports its retire first, with no ink: one only ever
    /// in the outer ring never had a canvas to retire, and the notebook
    /// prunes, in the handler of this very report, only what has reported.
    private func reportWindow(_ pages: [PageID]) {
        for page in pagesAwaitingRetireReport where canvases[page] == nil && !pages.contains(page) {
            _ = retire(page)
        }
        // The set is what the notebook holds; the order, nearest first, is
        // the order it loads them in, and a change of order alone is no news.
        guard Set(pages) != Set(reportedWindow) else { return }
        reportedWindow = pages
        TNLog.event(.canvas, "window \(pages.count) pages")
        reporter.windowChanged(to: pages)
    }

    /// Gives a page the surface its snapshot describes: a canvas for editable
    /// content inside the live window, a placeholder for everything else.
    ///
    /// An existing canvas is never rebuilt, and its ink is touched only when
    /// the notebook has pushed ink the canvas has not taken. Its backdrop and
    /// its layers are restated, because the live ink is the runtime's working
    /// copy and an install is not an edit.
    private func applyContent(for page: PageID) {
        guard let snapshot = snapshots[page], let descriptor = descriptors[page] else { return }

        guard snapshot.isEditable else {
            // Placeholder, never blank, and never an editable canvas over bytes
            // the notebook refused.
            if let canvas = canvases[page] { retireLiveCanvas(page, canvas) }
            showPlaceholderIfNeeded(for: page)
            return
        }

        guard isLive(page) else {
            showPlaceholderIfNeeded(for: page)
            return
        }

        if let canvas = canvases[page] {
            canvas.setLayers(snapshot.layers, beside: snapshot.beside)
            // The picture the canvas already shows is not uploaded again: a
            // page the notebook kept is pushed again on entry with the
            // composite its canvas was built from.
            if let composite = snapshot.composite, composite.image !== canvas.backdrop {
                canvas.updateComposite(composite)
            }
            // The sequence names the ink value the notebook last pushed, and
            // the canvas holds the one it last took. They differ when a page
            // the notebook kept comes back into the decoded window and the
            // live one together: its canvas is built from the snapshot it
            // retired with, then the window push sends its ink again under a
            // new sequence. A trap here first needs `windowChanged` to skip a
            // page the runtime still holds.
            if let ink = snapshot.ink, let seq = snapshot.inkSeq, seq != canvas.inkSeq {
                // The same strokes under a new sequence are the push of a
                // kept page, and the canvas takes the sequence alone: its
                // curves are already the strokes'.
                if ink == canvas.ink { canvas.takeInkSeq(seq) } else { canvas.restoreInk(ink, seq: seq) }
            }
            return
        }

        guard mayBuild(page) else {
            waitingToBuild.insert(page)
            showPlaceholderIfNeeded(for: page)
            return
        }
        waitingToBuild.remove(page)

        guard let ink = snapshot.ink, let inkSeq = snapshot.inkSeq else {
            TNPrecondition.fail("page \(page) is editable with no ink")
        }
        let build = PageSteps.begin(.build)
        let canvas = PageCanvasController(
            pageID: page,
            geometry: descriptor.geometry,
            ink: ink,
            inkSeq: inkSeq,
            composite: snapshot.composite,
            layers: snapshot.layers,
            beside: snapshot.beside,
            environment: CanvasEnvironment(
                tool: environment.tool, theme: environment.theme, appearance: appearance(of: page),
                lassoSensitivity: environment.lassoSensitivity, linesUp: environment.linesUp, typing: environment.typing,
                fonts: environment.fonts, isReading: environment.isReading
            ),
            fill: fill(of: page),
            board: descriptor.board.map { ($0, cameras[page] ?? .home) },
            owner: self
        )
        canvas.temporaryTool = temporaryTool
        canvas.doubleTap = environment.fingerTaps.double
        canvas.arrowLook = environment.arrows
        canvas.typingColors = environment.typingColors
        canvas.links = links[page] ?? .none
        canvas.lines = descriptor.lines
        canvas.setChromeInsets(chromeInsets, toolbar: toolbarInsets, animated: false)
        canvas.setPlacedByOwner(scrolling.isContinuous)
        canvas.setRoomPastEnd(scrolling.hasRoomPastEnd)
        canvas.setRoom(window: windowRoom, card: cardCover, animated: false)
        canvas.opensAt = sights.removeValue(forKey: page)
        addChild(canvas)
        scrollView.addSubview(canvas.view)
        canvas.didMove(toParent: self)
        canvases[page] = canvas
        canvas.surface.rest = rest(of: page)
        if descriptor.board != nil { pageDidZoom(page, to: canvas.camera.zoom) }
        if let placeholder = placeholders.removeValue(forKey: page) {
            placeholder.removeFromSuperview()
        }
        PageSteps.end(build)
        let firstFrame = PageSteps.begin(.firstFrame)
        canvas.surface.afterFirstFrame { [weak self] in
            PageSteps.end(firstFrame)
            self?.endWaits()
            self?.showPendingMark()
            // A canvas in a strip far from the screen is shown until it
            // has drawn, and hidden after.
            self?.placeStrip()
        }
        zoomWindow?.canvasCame(for: page)
        if page == currentPageID { tellAudience() }
        TNLog.event(.canvas, "canvas built for page \(page)")
    }

    private func isLive(_ page: PageID) -> Bool {
        guard !isTornDown, let window = currentWindow, let position = order.firstIndex(of: page) else { return false }
        return window.live.contains(position)
    }

    /// Whether a live page may have its canvas built now: always while the
    /// pages rest, and while a finger or a fling moves them only once its
    /// slot is within `buildReachInMotion` of the screen. A canvas built
    /// under a finger costs the frame it is built in, so the pages a turn
    /// may never reach wait for it to land, and those it is about to show
    /// are built at once.
    private func mayBuild(_ page: PageID) -> Bool {
        guard followsFinger || scrollView.isDecelerating else { return true }
        guard let index = order.firstIndex(of: page) else { return true }
        return isNear(index, reach: SlotLayout.buildReachInMotion)
    }

    /// Builds the live pages that waited for the pages to rest or to come
    /// near the screen, once they may be built.
    private func buildWhatWaited() {
        guard !waitingToBuild.isEmpty, !isTornDown, !isStrokeInFlight else { return }
        var built = false
        for page in waitingToBuild {
            guard isLive(page), canvases[page] == nil else {
                waitingToBuild.remove(page)
                continue
            }
            guard mayBuild(page) else { continue }
            applyContent(for: page)
            built = built || canvases[page] != nil
        }
        if built { layoutSlots() }
    }

    private func showPlaceholderIfNeeded(for page: PageID) {
        guard canvases[page] == nil, descriptors[page] != nil else { return }
        let text: String
        if let snapshot = snapshots[page], let fault = snapshot.faults.first {
            text = PlaceholderCopy.text(for: fault)
        } else {
            text = PlaceholderCopy.waiting
        }
        if let existing = placeholders[page] {
            existing.text = text
            return
        }
        let placeholder = PagePlaceholderView(theme: environment.theme, appearance: appearance(of: page), fill: fill(of: page))
        placeholder.text = text
        stripView.addSubview(placeholder)
        placeholders[page] = placeholder
    }

    // MARK: - Retiring

    /// A canvas leaving the live window. The page stays; its working copy does
    /// not, so the ink goes home first.
    private func retireLiveCanvas(_ page: PageID, _ canvas: PageCanvasController) {
        switch canvas.retire() {
        case .deferred:
            pagesToRetireWhenStrokeEnds.insert(page)
        case .retired:
            releaseCanvas(page, canvas)
            showPlaceholderIfNeeded(for: page)
        }
    }

    /// A page leaving the list. Its canvas, its snapshot, and its placeholder
    /// all go, and exactly one final report is delivered for it.
    private func retireDepartedPage(_ page: PageID) {
        if let canvas = canvases[page] {
            // Held aside before the retire, so every report the retire makes
            // on the way out, a text session committing in particular, is a
            // dead letter: the notebook has already let the page go.
            canvases[page] = nil
            retiring[page] = canvas
            switch canvas.retire() {
            case .deferred:
                // Never interrupt a stroke, even for a page that is gone: the
                // canvas stays aside, out of the layout, until the stroke
                // commits and its ink can be reported.
                pagesToRetireWhenStrokeEnds.insert(page)
            case .retired:
                releaseCanvas(page, canvas)
            }
        } else if pagesAwaitingRetireReport.remove(page) != nil {
            reporter.retired(page, finalInk: nil)
        }
        snapshots[page] = nil
        links[page] = nil
        pagesAwaitingRetireReport.remove(page)
        if let placeholder = placeholders.removeValue(forKey: page) {
            placeholder.removeFromSuperview()
        }
    }

    private func releaseCanvas(_ page: PageID, _ canvas: PageCanvasController) {
        canvas.willMove(toParent: nil)
        canvas.view.removeFromSuperview()
        canvas.removeFromParent()
        canvases[page] = nil
        retiring[page] = nil
        zoomWindow?.canvasGone(from: page)
    }

    // MARK: - PageCanvasOwner

    /// The Pencil landed on a page still sliding, from a fling, a jump or a
    /// page just added: a page in a slot is at its place at once, and a strip
    /// stops where it is. A finger that still has the pages keeps them. The
    /// turn is told once the first point is drawn.
    func pageToolLands(_ page: PageID, inZoomWindow: Bool) {
        guard !(inZoomWindow && isBringingClear) else { return }
        isBringingClear = false
        guard !scrollView.isTracking, scrollView.isDecelerating || scrollView.isScrollAnimating else { return }
        jump = nil
        scrollView.stopScrollingAndZooming()
        if strip == nil, let index = order.firstIndex(of: page) {
            scrollView.setContentOffset(restingOffset(at: index), animated: false)
        }
        DispatchQueue.main.async { @MainActor [weak self] in self?.settle() }
    }

    func pageDidEditSelection(_ page: PageID, _ selection: CanvasSelection, edit: SelectionEdit) -> SelectionEditOutcome {
        guard retiring[page] == nil, !isStrokeInFlight else { return .refused(reason: "the page is busy") }
        return reporter.selectionEdited(on: page, selection, edit: edit)
    }

    func pageSelectionCanPaste(_ page: PageID) -> Bool {
        currentPageID == page && canPerformAction(#selector(paste(_:)), withSender: nil)
    }

    func pageIsPicture(_ page: PageID) -> Bool { ground(of: page) == .picture }

    func pageSelectionClipboard(_ page: PageID, _ action: SelectionAction) {
        guard currentPageID == page else { return }
        switch action {
        case .cut: cut(nil)
        case .copy: copy(nil)
        case .paste: paste(nil)
        default: TNPrecondition.fail("an action outside the clipboard reached the edit menu")
        }
    }

    func pageDidRequestExport(_ page: PageID, _ selection: CanvasSelection) {
        guard retiring[page] == nil else { return }
        reporter.exportRequested(on: page, selection)
    }

    func pageDidRequestElement(_ page: PageID, _ selection: CanvasSelection) {
        guard retiring[page] == nil else { return }
        reporter.elementRequested(on: page, selection)
    }

    func pageDidRequestCard(_ page: PageID, _ selection: CanvasSelection) {
        guard retiring[page] == nil else { return }
        reporter.cardRequested(on: page, selection)
    }

    func pagePlies(_ page: PageID) -> [Ply] { retiring[page] == nil ? reporter.pliesRequested(on: page) : [] }

    func pageDidMove(_ page: PageID, _ selection: CanvasSelection, to ply: PlyID) -> Bool {
        guard retiring[page] == nil, !isStrokeInFlight else { return false }
        return reporter.plyMoveRequested(on: page, selection, to: ply)
    }

    func pageTakesOver(_ page: PageID) {
        for (other, canvas) in canvases where other != page { canvas.commitTextEditing() }
    }

    private var isLettingSelectionsGo = false

    /// The editor knows of one selection, so there is one among the pages: what
    /// is selected on another goes, and says so, before this one is told of.
    func pageDidSelect(_ page: PageID, isSelecting: Bool) {
        // Writing put away on another page is selected there for a moment as it
        // lands, which is no reason for this one to go.
        if isSelecting, !isLettingSelectionsGo {
            isLettingSelectionsGo = true
            defer { isLettingSelectionsGo = false }
            for (other, canvas) in canvases where other != page { canvas.letSelectionGo() }
        }
        reporter.selectionChanged(on: page, isSelecting: isSelecting)
    }

    func pageDidChangeInk(_ page: PageID, _ ink: Ink, drawn: InkStroke?) {
        // A canvas in `retiring` belongs to a page the list no longer names, so
        // the notebook has already let the page go and would trap on a report
        // for it. The stroke's ink is not lost: the retire that follows the
        // stroke's end carries the whole drawing in its final report.
        guard retiring[page] == nil else { return }
        reporter.inkChanged(on: page, ink, drawn: drawn)
        // A board's grows with what is on it.
        if showsBoards, page == currentPageID { for view in audience { view.moved() } }
    }

    // The same rule for the text reports: a canvas in `retiring` is a dead
    // letter. A draft it commits on the way out is not carried anywhere; the
    // page is gone, and so is the box.
    func pageDidRequestTextBox(_ page: PageID, at point: PagePoint, typing: TextTyping) {
        guard retiring[page] == nil else { return }
        reporter.textBoxRequested(on: page, at: point, typing: typing)
    }

    func pageDidRequestTick(_ page: PageID, layer: LayerID, cell: TableCell?, paragraph: Int) {
        guard retiring[page] == nil else { return }
        reporter.textTickRequested(on: page, layer: layer, cell: cell, paragraph: paragraph)
    }

    func pageDidRequestTick(_ page: PageID, task: TaskID) {
        guard retiring[page] == nil else { return }
        reporter.taskTickRequested(on: page, task: task)
    }

    func pageDidRequestTaskDay(_ page: PageID, _ held: TaskDay?, from view: UIView, choose: @escaping @MainActor (TaskDay?) -> Void) {
        guard retiring[page] == nil else { return }
        reporter.taskDayRequested(on: page, held, at: view.convert(view.bounds, to: self.view), choose: choose)
    }

    func pageDidChooseTextStyle(_ style: TextStyle, _ alignment: TextAlignment) {
        reporter.textStyleChosen(style, alignment)
    }

    func pageTextMadeRoom(_ page: PageID, below y: Double, by distance: Double) -> Double? {
        guard retiring[page] == nil else { return nil }
        return reporter.textMadeRoom(on: page, below: y, by: distance)
    }

    func pageTextRanOver(_ page: PageID, _ rest: TextPassage, caret: Int?) -> Bool {
        guard retiring[page] == nil else { return false }
        return reporter.textRanOver(from: page, rest, caret: caret)
    }

    func pageDidRequestTextEdit(_ page: PageID, layer: LayerID) {
        guard retiring[page] == nil else { return }
        reporter.textEditRequested(on: page, layer: layer)
    }

    func pageDidRequestCell(_ page: PageID, layer: LayerID, _ cell: TableCell) {
        guard retiring[page] == nil else { return }
        reporter.cellTyped(on: page, layer: layer, cell)
    }

    func pageDidEditTable(_ page: PageID, layer: LayerID, _ edit: TableEdit) -> Bool {
        guard retiring[page] == nil else { return false }
        return reporter.tableEdited(on: page, layer: layer, edit)
    }

    func pageDidWriteInTable(_ page: PageID, layer: LayerID, _ strokes: Set<StrokeID>) {
        guard retiring[page] == nil else { return }
        reporter.tableWritten(on: page, layer: layer, strokes)
    }

    func pageDidEndTextEditing(_ page: PageID, layer: LayerID, _ text: TextLayer) {
        guard retiring[page] == nil else { return }
        reporter.textEditingEnded(on: page, layer: layer, text)
    }

    func pageDidSettleView(_ page: PageID, _ view: PageView?) {
        guard retiring[page] == nil else { return }
        reporter.viewSettled(on: page, view)
    }

    func pageFoundNothingToFill(_ page: PageID, at rect: CGRect, in view: UIView) {
        guard retiring[page] == nil else { return }
        reporter.foundNothingToFill(on: page, at: view.convert(rect, to: self.view))
    }

    func pageDidLayTape(_ page: PageID, over rect: PageRect, color: RGBA8) -> Bool {
        guard retiring[page] == nil else { return false }
        return reporter.tapeLaid(on: page, over: rect, color: color)
    }

    func pageDidLiftTapes(_ page: PageID, _ layers: Set<LayerID>, isLifted: Bool) {
        guard retiring[page] == nil else { return }
        reporter.tapesLifted(on: page, layers: layers, isLifted: isLifted)
    }

    func pageDidFoldSticky(_ page: PageID, layer: LayerID, isFolded: Bool) {
        guard retiring[page] == nil else { return }
        reporter.stickyFolded(on: page, layer: layer, isFolded: isFolded)
    }

    func pageDidDrawArrow(_ page: PageID, _ drawing: ArrowDrawing) -> LayerID? {
        guard retiring[page] == nil else { return nil }
        return reporter.arrowDrawn(on: page, drawing)
    }

    func pageDidSelectStyled(_ page: PageID, _ selection: StyledSelection?) {
        guard selection == nil || retiring[page] == nil else { return }
        reporter.styledSelected(on: page, selection)
    }

    func pageDidRequestFit(_ page: PageID) { zoomToFit() }

    func pageDidZoom(_ page: PageID, to zoom: CGFloat) {
        if page == focusPageID ?? currentPageID { zoomPill.show(zoom: zoom) }
    }

    func pageDidSettleCamera(_ page: PageID, _ camera: BoardCamera) {
        guard retiring[page] == nil, cameras[page] != camera else { return }
        cameras[page] = camera
        reporter.cameraSettled(on: page, camera)
    }

    /// The same rule again, and the reason a transform can be refused
    /// without the notebook ever hearing of it: a canvas in `retiring`
    /// belongs to a page the notebook has let go, and reporting for one is
    /// the trap the contract asks for.
    func pageDidTransformLayer(_ page: PageID, layer: LayerID, to transform: PageSpaceTransform) -> TransformOutcome {
        guard retiring[page] == nil else { return .refused(reason: "page \(page) is retiring") }
        return reporter.layerTransformed(on: page, layer: layer, to: transform)
    }

    func pageDidMoveLayer(_ page: PageID, layer: LayerID, to origin: PagePoint) -> TransformOutcome {
        guard retiring[page] == nil else { return .refused(reason: "page \(page) is retiring") }
        return reporter.layerMoved(on: page, layer: layer, to: origin)
    }

    func pageDidRequestLayerDelete(_ page: PageID, layer: LayerID) {
        guard retiring[page] == nil else { return }
        reporter.layerDeleteRequested(on: page, layer: layer)
    }

    func pageDidRequestLayerLock(_ page: PageID, layer: LayerID, locked: Bool) {
        guard retiring[page] == nil else { return }
        reporter.layerLockRequested(on: page, layer: layer, locked: locked)
    }

    func pageDidRequestNoteKeep(_ page: PageID, layer: LayerID) {
        guard retiring[page] == nil else { return }
        reporter.noteKeepRequested(on: page, layer: layer)
    }

    func pageDidRequestImageBackgroundRemoval(_ page: PageID, layer: LayerID, placement: CGAffineTransform) {
        guard retiring[page] == nil else { return }
        reporter.imageBackgroundRemovalRequested(on: page, layer: layer, placement: placement)
    }

    func pageDidRequestImageCrop(_ page: PageID, layer: LayerID, placement: CGAffineTransform) {
        guard retiring[page] == nil else { return }
        reporter.imageCropRequested(on: page, layer: layer, placement: placement)
    }

    func pageDidRequestMovingLayers(_ page: PageID, layers: [LayerID], request: UUID) {
        guard retiring[page] == nil else { return }
        reporter.movingLayersRequested(on: page, layers: layers, request: request)
    }

    #if DEBUG
    /// Whether `page` is on the screen, for a launch hook to wait for: a pose
    /// struck before then is dropped.
    package func canPose(on page: PageID) -> Bool { canvases[page]?.viewIfLoaded?.window != nil }

    /// A launch hook's stroke on `page` with the tool in hand, for a
    /// screenshot of an ink tool: driven through the canvas's own Pencil
    /// entry points, as a test drives them, a 120th of a second a point. It
    /// rests `hold` seconds at the end, and lifts unless `lifting` is false,
    /// which leaves the use open to show it in flight.
    package func poseStroke(on page: PageID, through points: [CGPoint], hold: Double = 0, lifting: Bool = true) {
        guard let canvas = canvases[page], let first = points.first, let last = points.last else { return }
        func sample(_ point: CGPoint, _ t: Double) -> PenSample {
            PenSample(x: Float(point.x), y: Float(point.y), t: t, force: PenSample.ordinaryForce, altitude: 1.1, azimuth: 0, roll: 0)
        }
        var t = CACurrentMediaTime()
        canvas.toolBegan([sample(first, t)])
        for point in points.dropFirst() {
            t += 1.0 / 120
            canvas.toolMoved([sample(point, t)])
        }
        for _ in 0..<Int(hold * 60) {
            t += 1.0 / 60
            canvas.toolMoved([sample(last, t)])
        }
        if lifting { canvas.toolEnded([sample(last, t + 1.0 / 120)]) }
    }

    /// The laser going round an oval until the app ends, a frame at a time, so
    /// the light it leaves is there to see whenever a picture is taken.
    package func poseLaser(on page: PageID, round centre: CGPoint, width: Double, height: Double) {
        var turn = 0.0
        Timer.scheduledTimer(withTimeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                let at = CGPoint(x: centre.x + cos(turn) * width / 2, y: centre.y + sin(turn) * height / 2)
                self?.canvases[page]?.point(turn == 0 ? .began : .moved, at: [PenSample(
                    x: Float(at.x), y: Float(at.y), t: turn, force: PenSample.ordinaryForce, altitude: 1.1, azimuth: 0, roll: 0
                )])
                turn += 0.07
            }
        }
    }

    /// A finger's tap at `point`, for a screenshot.
    package func poseTap(on page: PageID, at point: CGPoint) { canvases[page]?.tapped(at: point, withFinger: true) }

    /// Crop, for the photo that is selected.
    package func poseCrop(on page: PageID) { canvases[page]?.performSelectionAction(.crop) }

    /// The table on `page` picked up, with its column or row at `index` picked
    /// as a tap on its grip does, or neither.
    package func poseTable(on page: PageID, column: Int? = nil, row: Int? = nil) {
        guard let canvas = canvases[page], let layer = canvas.layers.last(where: { $0.table != nil }), let table = layer.table else { return }
        canvas.selectInserted(.layer(layer.id))
        guard case .selected(_, let frame) = canvas.phase else { return }
        if let column { frame.act(.grip(.column(table.columns[column].id))) }
        if let row { frame.act(.grip(.row(table.rows[row].id))) }
    }

    /// A launch hook's lasso, for a screenshot of what its toolbar opens:
    /// every stroke on `page` selected and `action` chosen, as a lasso and
    /// the toolbar would, since the simulator takes no drawn lasso from a
    /// script.
    package func poseSelection(_ action: SelectionAction, on page: PageID) {
        guard let canvas = canvases[page] else { return }
        canvas.selectStrokes(Set(canvas.ink.strokes.map(\.id)))
        canvas.performSelectionAction(action)
    }
    #endif

    func pageDidRequestAsk(_ page: PageID, about region: PageRect, from frame: UIView) {
        guard retiring[page] == nil else { return }
        reporter.askRequested(on: page, about: region, at: frame.convert(frame.bounds, to: self.view))
    }

    func pageDidRequestColors(_ page: PageID, _ held: SelectionColors, from view: UIView, choose: @escaping @MainActor (SelectionColor) -> Void) {
        guard retiring[page] == nil else { return }
        reporter.selectionColorsRequested(on: page, held, at: view.convert(view.bounds, to: self.view), choose: choose)
    }

    func pageDidRequestWriting(_ page: PageID, _ selection: CanvasSelection, from bar: UIView, around frame: CGRect) {
        guard retiring[page] == nil else { return }
        reporter.writingRequested(on: page, selection, bar: bar.convert(bar.bounds, to: view), around: bar.convert(frame, to: view))
    }

    /// The pages were moved, by something else than fingers, which leave the
    /// card where it is: the writing it is about has it come along.
    private func tellWritingPlace() {
        for page in canvases.keys {
            guard let place = writingPlace(on: page) else { continue }
            reporter.writingMoved(on: page, bar: place.bar, around: place.around)
        }
    }

    func pageDidPutWritingAway(_ page: PageID, keeping: Bool) { reporter.writingPutAway(on: page, keeping: keeping) }

    func pagingPanGestureRecognizer() -> UIGestureRecognizer? {
        scrollView.panGestureRecognizer
    }

    /// The canvas's one final report, on its way to the notebook.
    ///
    /// The stored snapshot takes the same value, so a page that leaves the live
    /// window and comes back is rebuilt from the ink it left with rather than
    /// from the ink the last install described. The notebook pushes content
    /// again for every page entering the decoded window, so a canvas is built
    /// from here only for a page that left the live window but stayed in the
    /// decoded one, and for a page coming back from further out until that
    /// window push lands.
    func pageDidRetire(_ page: PageID, finalInk: Ink) {
        if let snapshot = snapshots[page], snapshot.isEditable, let inkSeq = snapshot.inkSeq {
            snapshots[page] = PageSnapshot.editable(
                id: page,
                ink: finalInk,
                layers: snapshot.layers,
                beside: snapshot.beside,
                composite: snapshot.composite,
                inkSeq: inkSeq
            )
        }
        pagesAwaitingRetireReport.remove(page)
        TNLog.event(.canvas, "retired page \(page)")
        reporter.retired(page, finalInk: finalInk)
    }

    /// The stroke committed. Everything that waited for it runs now, retires
    /// first: a page that is already gone must not be given a canvas again by
    /// the window refresh that follows.
    func pageStrokeDidEnd(_ page: PageID) {
        if pagesToRetireWhenStrokeEnds.remove(page) != nil {
            if let canvas = retiring[page] ?? canvases[page] {
                if canvas.retire() == .retired {
                    releaseCanvas(page, canvas)
                }
            }
        }
        if windowRefreshDeferred {
            for page in order { applyContent(for: page) }
            refreshWindow()
        }
        if scrollingChangeDeferred, !isStrokeInFlight { rearrangeScrolling() }
        if let waitingChrome, !isStrokeInFlight { setChromeInsets(waitingChrome.insets, toolbar: waitingChrome.toolbar) }
        buildWhatWaited()
    }

    func pageDidActivateLink(_ page: PageID, layer: LayerID) {
        reporter.linkActivated(on: page, layer: layer)
    }

    func pageDidRequestLinkTarget(_ page: PageID, layer: LayerID) {
        guard retiring[page] == nil else { return }
        reporter.linkTargetRequested(on: page, layer: layer)
    }

    func pageDidTouchLink(_ page: PageID, _ link: TouchedLink, _ touch: LinkTouch, in view: UIView) {
        guard retiring[page] == nil else { return }
        reporter.linkTouched(on: page, link.at(view.convert(link.frame, to: self.view)), touch)
    }

    func pageDidRequestAddress(
        _ page: PageID, held: String?, at rect: CGRect, in view: UIView, choose: @escaping @MainActor (String?) -> Void, end: @escaping @MainActor () -> Void
    ) {
        guard retiring[page] == nil else { return }
        reporter.linkAddressRequested(on: page, held: held, at: view.convert(rect, to: self.view), choose: choose, end: end)
    }

    func pageDidRequestFonts(
        _ page: PageID, held: TextFont, choose: @escaping @MainActor (TextFont) -> Void, end: @escaping @MainActor () -> Void
    ) {
        guard retiring[page] == nil else { return }
        reporter.fontsRequested(held: held, choose: choose, end: end)
    }

    // MARK: - UIScrollViewDelegate

    /// Per frame of a turn or a pull: the pull's indicator, which is drawn
    /// from where the scroll view is, and under a finger the page nearest
    /// the middle, reported only when another passes it. A slide this
    /// runtime started already named where it goes.
    package func scrollViewDidScroll(_ scrollView: UIScrollView) {
        scrolledLast = CACurrentMediaTime()
        if strip != nil, !isRestatingStrip {
            if let range = stripDragRange {
                let offset = confined(scrollView.contentOffset, to: range)
                if offset != scrollView.contentOffset { scrollView.contentOffset = offset }
            }
            placeStrip()
            noteStripAnchor()
        }
        showPull()
        if followsFinger { followTurn() }
        buildWhatWaited()
        noteVisiblePages()
    }

    /// A finger has started to turn the pages.
    package func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        // A finger on the pages takes them from a jump still waiting.
        jump = nil
        landing = nil
        zoomWindow?.fingersTookPages()
        clearFoundMarks()
        stripDragRange = dragRangeForCurrentSwipe()
        followsFinger = true
        followTurn()
    }

    package func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        settle()
    }

    /// The strip is what a pinch zooms, in the continuous layouts; a page
    /// in a slot zooms itself.
    package func viewForZooming(in scrollView: UIScrollView) -> UIView? {
        strip == nil ? nil : stripView
    }

    package func scrollViewWillBeginZooming(_ scrollView: UIScrollView, with view: UIView?) {
        jump = nil
        landing = nil
        clearFoundMarks()
        stripDragRange = nil
        followsFinger = true
    }

    /// Per frame of a pinch: every page in the strip zooms with it. A
    /// pinch released past the strip's floor or ceiling springs back in
    /// Core Animation with no callback until it lands, and is followed.
    package func scrollViewDidZoom(_ scrollView: UIScrollView) {
        guard let strip, !isRestatingStrip else { return }
        applyStripInsets(strip)
        placeStrip()
        noteStripAnchor()
        sideTabs?.stripZoomed()
        if followsFinger { followTurn() }
        buildWhatWaited()
        noteVisiblePages()
        followStripIfAnimating()
    }

    package func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) {
        guard strip != nil else { return }
        settle()
    }

    package func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
        settle()
    }

    package func scrollViewWillEndDragging(
        _ scrollView: UIScrollView, withVelocity velocity: CGPoint, targetContentOffset: UnsafeMutablePointer<CGPoint>
    ) {
        if let range = stripDragRange {
            targetContentOffset.pointee = confined(targetContentOffset.pointee, to: range)
        }
    }

    /// A drag that ends past either end asks for a page there. Reported,
    /// never acted on here: growing the notebook is the notebook's decision. An
    /// ordinary drag that ends without deceleration is already at rest, so it
    /// settles here.
    package func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate: Bool) {
        if let pull, pull.asks {
            reportBoundary(pull.end)
            return
        }
        if !willDecelerate { settle() }
    }

    /// The current page at rest, and the one place a turn is reported.
    ///
    /// Called from the three settle callbacks and from the programmatic offset
    /// writes that fire none of them. Never per frame. A slide can outlast a
    /// notebook closed on the way, whose binding may be gone by its end: it
    /// says nothing then.
    private func settle() {
        guard !isTornDown else { return }
        stripDragRange = nil
        // The pages are at rest whether or not they landed somewhere new,
        // and that is said after the turn is.
        defer {
            endTurn()
            showPendingMark()
            ruler?.pagesSettled()
            isBringingClear = false
            zoomWindow?.pagesSettled()
            tellAudience()
        }
        if strip != nil {
            // The part in view is drawn at the screen's pixels once the
            // strip rests, as a page's own pan or zoom does at its end.
            for canvas in canvases.values { canvas.placementSettled() }
        }
        guard let index = indexAtRest() else { return }
        landing = nil
        let settled = order[index]
        // At rest the window is centred on the page at rest, and the page the
        // focus left is let go.
        let refocused = focusPageID != settled || previousFocusPageID != settled
        if let from = currentIndex, from != index { travel = index > from ? 1 : -1 }
        focusPageID = settled
        previousFocusPageID = settled
        guard settled != currentPageID else {
            if refocused { refreshWindow() }
            return
        }

        currentPageID = settled
        noteRests()
        moveSideTabs(to: true)
        refreshWindow()
        TNLog.event(.canvas, "current page \(settled)")
        reporter.pageBecameCurrent(settled)
    }

    // MARK: - Pages in view

    /// The pages whose slots are on the screen, as last noted.
    private var pagesInView: [PageID] = []
    /// Pages on the screen with no frame of their own drawn yet, from the
    /// frame each came into view: what a person sees as a page still
    /// loading. Timed, so a capture says how often and for how long.
    private var pagesWaitingInView: [PageID: PageSteps.Interval] = [:]

    #if DEBUG
    /// How many times a page came into view before it was drawn, since the
    /// runtime was built. The benchmark reads it; nothing else does.
    private(set) var pagesShownBeforeDrawn = 0
    #endif

    /// Per frame of a turn: which slots are on the screen, by arithmetic on
    /// the offset. Only a change does more, and only for the pages that
    /// changed.
    private func noteVisiblePages() {
        guard !currentLayout.isEmpty, !isTornDown else { return }
        let shown = shownIndices().map { Array(order[$0]) } ?? []
        guard shown != pagesInView else { return }
        pagesInView = shown
        noteRests()
        for page in shown where pagesWaitingInView[page] == nil && !isShownWhole(page) {
            pagesWaitingInView[page] = PageSteps.begin(.shownWaiting)
            #if DEBUG
            pagesShownBeforeDrawn += 1
            #endif
            let what = canvases[page] != nil ? "a canvas not yet drawn" : placeholders[page] != nil ? "a placeholder" : "bare ground"
            TNLog.event(.pages, "page \(page) came into view as \(what)")
        }
        endWaits()
    }

    /// The page read is where the hand comes down.
    private func rest(of page: PageID) -> InkGlass.Rest {
        !pagesInView.contains(page) ? .atOnce : page == currentPageID ? .never : .afterAWhile
    }

    private func noteRests() {
        for (page, canvas) in canvases { canvas.surface.rest = rest(of: page) }
    }

    private func isDrawn(_ page: PageID) -> Bool {
        canvases[page]?.surface.hasDrawn == true
    }

    /// Drawn, or refused: a page the notebook refused is shown whole by the
    /// placeholder that says why, as soon as it is up.
    private func isShownWhole(_ page: PageID) -> Bool {
        isDrawn(page) || snapshots[page].map { !$0.isEditable } == true
    }

    /// A page in view that has drawn, or that left the view, stops waiting.
    private func endWaits() {
        for (page, interval) in pagesWaitingInView where isShownWhole(page) || !pagesInView.contains(page) {
            pagesWaitingInView[page] = nil
            PageSteps.end(interval)
        }
    }

    // MARK: - Pages in motion

    /// The page nearest the middle, when it is not the one last named, and
    /// the window centred on it: the page after it is built while this one
    /// is still coming on, so a finger that carries on past it finds it
    /// drawn.
    private func followTurn() {
        guard let index = indexInView() else { return }
        turn(toward: order[index])
        moveFocus(to: order[index])
    }

    /// Nothing is said once the runtime is torn down: the editor is going,
    /// and its count with it.
    private func turn(toward page: PageID) {
        guard !isTornDown, page != turningToward else { return }
        turningToward = page
        reporter.pagesTurning(toward: page)
        moveSideTabs(to: true)
    }

    private func endTurn() {
        followsFinger = false
        buildWhatWaited()
        guard !isTornDown, turningToward != nil else { return }
        turningToward = nil
        reporter.pagesTurning(toward: nil)
    }

    // MARK: - The boundaries

    /// How far the view is pulled past the first page or the last, in
    /// points, and whether a drag ending now asks for a page there: nil
    /// while it is on a page or turning between two, and nil with Pull to
    /// add page off, when the pull is only the scroll view's own give.
    var pull: (end: NotebookEnd, points: CGFloat, asks: Bool)? {
        guard scrolling.pullsToAddPage else { return nil }
        let offset = scrollView.contentOffset, zoom = scrollView.zoomScale, layout = currentLayout
        for end in [NotebookEnd.start, .end] {
            let points = strip.map { $0.pull(past: end, at: offset, zoom: zoom) } ?? layout.pull(past: end, at: offset)
            guard points > 0 else { continue }
            return (end, points, strip.map { $0.isPast(end, at: offset, zoom: zoom) } ?? layout.isPast(end, at: offset))
        }
        return nil
    }

    #if DEBUG
    /// The view held `points` past the last page, or before the first when
    /// they are negative, as a finger would hold it, for a screenshot of the
    /// indicator. Nothing is reported: no drag ended.
    package func holdPull(_ points: CGFloat) {
        let layout = currentLayout
        guard !layout.isEmpty else { return }
        let direction = layout.direction
        let from: CGFloat = if let strip {
            direction.along(points < 0 ? strip.offsets(zoom: scrollView.zoomScale).low : strip.offsets(zoom: scrollView.zoomScale).high)
        } else {
            layout.start(at: points < 0 ? 0 : layout.pageCount - 1)
        }
        let across = direction.across(scrollView.contentOffset)
        scrollView.setContentOffset(direction.point(along: from + points, across: across), animated: false)
    }

    package func leanForScreenshot(to point: CGPoint) { wheel?.move(to: point) }

    package func poseSideTab(_ tab: SideTabID) { sideTabs?.view.touched?(tab, true) }
    package func poseTag() { sideTabs?.tags.touched?(sideTabs?.tags.tags.first?.id) }

    package func poseTask(datesIt: Bool) {
        guard let page = currentPageID, let canvas = canvases[page], let task = canvas.ink.strokes.first(where: \.isTaskMark)?.task?.id else { return }
        canvas.selectStrokes(Set(canvas.ink.strokes(of: task).map(\.id)))
        if datesIt { canvas.performSelectionAction(.chooseDay) }
    }

    package func turnRulerForScreenshot(to degrees: Int) { ruler?.turn(to: degrees) }

    package func zoomForScreenshot(_ ratio: Double) {
        if let strip {
            scrollView.setZoomScale(min(CGFloat(ratio), strip.maximumZoom), animated: false)
            settle()
            return
        }
        guard let page = currentPageID else { return }
        canvases[page]?.zoomForScreenshot(ratio)
    }
    #endif

    /// The indicator, as the pull stands: in the middle of the ground the
    /// pull uncovers, and in the middle of the clear area top to bottom. It
    /// reads armed exactly when `scrollViewDidEndDragging` would report the
    /// boundary, from the one predicate both ask.
    private func showPull() {
        guard let pull else {
            if pullIndicator.alpha > 0 {
                pullIndicator.show(progress: 0, armed: false)
            }
            return
        }
        let layout = currentLayout
        let reach = SlotLayout.boundaryFraction * layout.slotLength
        pullIndicator.setWay(layout.direction, past: pull.end)
        pullIndicator.show(progress: pull.points / reach, armed: pull.asks)
        let clear = PageFit.clear(layout.slot, insets: chromeInsets)
        // In the middle of the ground the pull uncovers, at the edge it is
        // pulled from, and in the middle of the clear area across. The start
        // of the pages is where the chrome is, so there the ground begins
        // clear of it.
        switch layout.direction {
        case .horizontal:
            let band = min(max(pull.points, PullToAddIndicator.width * pullIndicator.transform.a + 16), view.bounds.width)
            pullIndicator.center = CGPoint(x: pull.end == .start ? clear.minX + band / 2 : view.bounds.width - band / 2, y: clear.midY)
        case .vertical:
            let band = min(max(pull.points, pullIndicator.bounds.height * pullIndicator.transform.d + 16), view.bounds.height)
            pullIndicator.center = CGPoint(x: clear.midX, y: pull.end == .start ? clear.minY + band / 2 : view.bounds.height - footRoom - band / 2)
        }
    }

    private func nextReportSeq() -> ReportSeq {
        nextReportSeqRaw += 1
        return ReportSeq(nextReportSeqRaw)
    }

    private func reportBoundary(_ end: NotebookEnd) {
        let seq = nextReportSeq()
        pendingBoundary = (seq, end)
        TNLog.event(.canvas, "the \(end) boundary reached seq=\(seq.raw)")
        reporter.boundaryReached(end, seq: seq)
        // Answered synchronously inside the report, or not at all: a `setPages`
        // that arrives later in this same turn still finds the latch. If none
        // comes, the rubber-band settles back on its own and the latch is
        // dropped so a much later push cannot yank the user forward.
        guard pendingBoundary?.seq == seq else { return }
        DispatchQueue.main.async { @MainActor [weak self] in
            guard let self, self.pendingBoundary?.seq == seq else { return }
            self.pendingBoundary = nil
        }
    }

    /// The notebook added a page at the end that was pulled. The view slides
    /// on from where the pull left it to the new page, the way a turn
    /// arrives, and the turn is reported where every turn is, by `settle()`
    /// when the slide ends.
    ///
    /// The new page is already in the live window: the page the pull began
    /// on is still current, and the new one is its neighbour, so its canvas
    /// was built by the `setPages` that answered and has drawn by the time
    /// the slide brings it on. Writing the offset at once, as this did,
    /// cut from the stretched last page to two frames of bare ground, the
    /// new canvas's first Metal frame not yet drawn, and then to the page.
    private func answerBoundary(_ end: NotebookEnd) {
        pendingBoundary = nil
        guard let added = end == .start ? order.first : order.last else { return }
        let left = scrollView.contentOffset

        // UIKit computed this gesture's deceleration target *before* the
        // delegate call that reported the boundary, against a contentSize
        // that still ended at the old last page, and it arms that animation
        // after the callback returns: an offset written inside the callback
        // is overridden and the view springs back. So the slide starts on
        // the next runloop turn, where an animated programmatic offset
        // replaces the spring that has started by then. Once per append
        // gesture, not per frame.
        DispatchQueue.main.async { @MainActor [weak self] in
            guard let self, !self.isTornDown, let position = self.order.firstIndex(of: added) else { return }
            guard !self.currentLayout.isEmpty else { return }
            TNLog.event(.canvas, "added page \(added), sliding to it")
            // A page before the first moved every other along, and the
            // spring runs toward where the first page was: from there the
            // slide would start on the new page.
            if end == .start, !self.isResting(at: left) { self.scrollView.setContentOffset(left, animated: false) }
            self.turn(toward: added)
            if self.strip != nil { self.landing = added }
            self.scrollView.setContentOffset(self.restingOffset(at: position), animated: true)
        }
    }
}

// MARK: - The layouts

/// How the pages scroll: a page at a time, in slots, across or down, or as
/// one strip, scrolled freely and zoomed whole (`PageScrolling`). Every
/// offset the runtime writes or reads comes through here, so the window,
/// the jumps, the turn reports and the pull past the end are the same in
/// all four, and the way the pages behave at an edge can change in one
/// place.
extension PagedCanvasController {
    /// The scroll view set up for the layout: snapping to slots, or a
    /// strip it zooms. The pages move on one axis: in a slot the other is
    /// the page's own, and letting both scroll that way would make a
    /// diagonal drag ambiguous.
    func configureScrolling() {
        scrolling = wantedScrolling
        scrollView.isScrollEnabled = !showsBoards
        scrollView.isPagingEnabled = !scrolling.isContinuous
        scrollView.alwaysBounceHorizontal = !scrolling.isVertical
        scrollView.alwaysBounceVertical = scrolling.isVertical
        if scrollView.zoomScale != 1 { scrollView.setZoomScale(1, animated: false) }
        scrollView.minimumZoomScale = 1
        scrollView.maximumZoomScale = 1
        scrollView.pinchGestureRecognizer?.isEnabled = scrolling.isContinuous
        scrollView.keepsRectsFromScrolling = scrolling.isContinuous
    }

    /// Settings chose another layout while the notebook is open. The page
    /// that was current stays current and is shown from its start; nothing
    /// is reported, because no page turned. A stroke in flight holds it
    /// until the stroke ends.
    func rearrangeScrolling() {
        guard !isStrokeInFlight else {
            scrollingChangeDeferred = true
            return
        }
        scrollingChangeDeferred = false
        let next = wantedScrolling
        stripDragRange = nil
        if next.direction == scrolling.direction, next.turning == scrolling.turning {
            scrolling = next
            for canvas in canvases.values { canvas.setRoomPastEnd(scrolling.hasRoomPastEnd) }
            if strip != nil { layoutStrip() }
            showPull()
            return
        }
        stopFollowingStrip()
        jump = nil
        // Stops a fling where it is.
        scrollView.setContentOffset(scrollView.contentOffset, animated: false)
        stripAnchor = nil
        liftRoom = .zero
        configureScrolling()
        for canvas in canvases.values {
            canvas.setPlacedByOwner(scrolling.isContinuous)
            canvas.setRoomPastEnd(scrolling.hasRoomPastEnd)
        }
        layoutSlots()
        if strip != nil { landing = currentPageID }
        if let index = currentIndex {
            scrollView.setContentOffset(restingOffset(at: index), animated: false)
        }
        if strip != nil { placeStrip() }
        endTurn()
        refreshWindow()
        TNLog.event(.canvas, "pages scroll \(scrolling.direction.rawValue), \(scrolling.turning.rawValue)")
    }

    /// The offset that rests on the page at `index`: its slot, or, in a
    /// strip, its start at the start of the clear area, at the zoom the
    /// strip has. Readable for a test, which turns pages through it.
    func restingOffset(at index: Int) -> CGPoint {
        if let strip, !strip.isEmpty {
            return strip.offset(showing: index, zoom: scrollView.zoomScale, from: scrollView.contentOffset)
        }
        return currentLayout.offset(at: index)
    }

    /// Where a scroll to the page at `index` comes to rest: at its start,
    /// or, in a strip, with what is about to be marked on it in the middle
    /// of the clear area when the page's start would leave it out of sight.
    private func arrivalOffset(at index: Int) -> CGPoint {
        let start = restingOffset(at: index)
        guard let strip, !strip.isEmpty, let mark = pendingMark, order[index] == mark.page, let geometry = descriptors[mark.page]?.geometry else { return start }
        let zoom = scrollView.zoomScale, page = strip.rect(at: index, zoom: zoom), scale = page.width / geometry.width
        let around = mark.rects.reduce(CGRect.null) { $0.union($1) }
        let place = CGRect(x: page.minX + around.minX * scale, y: page.minY + around.minY * scale, width: around.width * scale, height: around.height * scale)
        let margin: CGFloat = 24
        // Where it is now is as good as the page's start.
        for offset in [scrollView.contentOffset, start] where strip.clearArea(at: offset).insetBy(dx: margin, dy: margin).contains(place) { return offset }
        return strip.clamped(CGPoint(x: place.midX - strip.clear.midX, y: place.midY - strip.clear.midY), zoom: zoom)
    }

    /// Whether the view already rests at `offset`, closer than a rounding.
    func isResting(at offset: CGPoint) -> Bool {
        let now = scrollView.contentOffset
        return abs(now.x - offset.x) < SlotLayout.settleTolerance && abs(now.y - offset.y) < SlotLayout.settleTolerance
    }

    private func permitsSnapPan(_ velocity: CGPoint) -> Bool {
        guard scrolling.stopsAtEdge, !scrolling.isContinuous,
              let page = currentPageID, let canvas = canvases[page]
        else { return true }
        return canvas.canTurnPage(scrolling.direction, movingBy: -scrolling.direction.along(velocity))
    }

    private func dragRangeForCurrentSwipe() -> ClosedRange<CGFloat>? {
        let zoom = scrollView.zoomScale
        guard scrolling.stopsAtEdge, let strip, !CanvasRoom.isAtFit(zoom: zoom, fit: 1),
              let index = indexInView() else { return nil }
        let direction = strip.direction
        let range = strip.dragRange(on: index, zoom: zoom)
        let offset = direction.along(scrollView.contentOffset)
        let tolerance = SlotLayout.settleTolerance
        guard offset >= range.lowerBound - tolerance, offset <= range.upperBound + tolerance else { return nil }
        let travel = -direction.along(scrollView.panGestureRecognizer.velocity(in: scrollView))
        return CanvasRoom.canLeavePage(from: offset, toward: travel, within: range) ? nil : range
    }

    private func confined(_ offset: CGPoint, to range: ClosedRange<CGFloat>) -> CGPoint {
        let direction = scrolling.direction
        let along = min(max(direction.along(offset), range.lowerBound), range.upperBound)
        return direction.point(along: along, across: direction.across(offset))
    }

    /// The page nearest the middle while the pages move: the slot the
    /// offset is nearest, or the page filling most of the strip's clear
    /// area.
    func indexInView() -> Int? {
        if let strip {
            return strip.mostShown(in: strip.clearArea(at: scrollView.contentOffset), zoom: scrollView.zoomScale)
        }
        return currentLayout.settledIndex(at: scrollView.contentOffset)
    }

    /// The current page at rest. In a strip, the page a jump or an added
    /// page landed on while it is on the screen, and otherwise the one
    /// filling most of the view.
    func indexAtRest() -> Int? {
        if strip != nil, let landing, let index = order.firstIndex(of: landing), shownIndices()?.contains(index) == true {
            return index
        }
        return indexInView()
    }

    /// The pages any part of which is on the screen.
    func shownIndices() -> ClosedRange<Int>? {
        if let strip {
            return strip.pages(in: CGRect(origin: scrollView.contentOffset, size: scrollView.bounds.size), zoom: scrollView.zoomScale)
        }
        return currentLayout.shown(at: scrollView.contentOffset)
    }

    /// Whether the page at `index` comes within `reach` viewports of the
    /// screen, along the way the pages move.
    func isNear(_ index: Int, reach: CGFloat) -> Bool {
        if let strip {
            let viewport = CGRect(origin: scrollView.contentOffset, size: scrollView.bounds.size)
            return strip.pages(in: viewport, zoom: scrollView.zoomScale, reach: reach)?.contains(index) == true
        }
        return currentLayout.isNear(index, at: scrollView.contentOffset, reach: reach)
    }

    // MARK: The strip

    /// The strip laid out for the viewport, the chrome and the pages: the
    /// zoom view the strip's size, the placeholders on their pages, the
    /// insets that let each end and side clear the chrome, and, when the
    /// layout changed under it, the page point that was in the middle put
    /// back there. The zoom stays what it was, inside the new range.
    func layoutStrip() {
        isRestatingStrip = true
        defer { isRestatingStrip = false }
        let ceiling = CGFloat(ZoomCap.maximumZoomScale(displayScale: Double(max(traitCollection.displayScale, 1))))
        let geometries = order.map { page -> PageGeometry in
            guard let descriptor = descriptors[page] else { TNPrecondition.fail("page \(page) is listed with no descriptor") }
            return descriptor.geometry
        }
        let laid = StripLayout(
            viewport: scrollView.bounds.size, insets: chromeInsets, geometries: geometries,
            direction: scrolling.direction, ceiling: ceiling, hasRoomPastEnd: scrolling.hasRoomPastEnd, footRoom: footRoom, headRoom: headRoom
        )
        let changed = laid != strip
        strip = laid
        guard !laid.isEmpty else {
            scrollView.contentSize = .zero
            return
        }
        scrollView.minimumZoomScale = 1
        scrollView.maximumZoomScale = laid.maximumZoom
        if scrollView.zoomScale > laid.maximumZoom { scrollView.setZoomScale(laid.maximumZoom, animated: false) }
        let zoom = scrollView.zoomScale
        stripView.transform = .identity
        stripView.bounds = CGRect(origin: .zero, size: laid.size)
        stripView.transform = CGAffineTransform(scaleX: zoom, y: zoom)
        stripView.center = CGPoint(x: laid.size.width * zoom / 2, y: laid.size.height * zoom / 2)
        scrollView.contentSize = CGSize(width: laid.size.width * zoom, height: laid.size.height * zoom)
        applyStripInsets(laid)
        for (index, page) in order.enumerated() {
            placeholders[page]?.frame = laid.pages[index]
        }
        if changed, let anchor = stripAnchor, let target = offset(holding: anchor, in: laid), !isResting(at: target) {
            scrollView.contentOffset = target
        }
        placeStrip()
    }

    private func applyStripInsets(_ strip: StripLayout) {
        let inset = strip.contentInset(at: scrollView.zoomScale)
        let room = UIEdgeInsets(
            top: inset.top + liftRoom.top, left: inset.left,
            bottom: inset.bottom + liftRoom.bottom, right: inset.right
        )
        if scrollView.contentInset != room { scrollView.contentInset = room }
    }

    /// Every live canvas in a strip is told where its page is in the
    /// canvas's viewport, at `zoom` and `offset`, or the strip's own. A
    /// canvas whose page is further from the screen than a canvas is built
    /// for in motion is hidden, and told nothing, once it has drawn: the
    /// last place it drew showed its page off the screen, so it shows
    /// nothing stale when it comes back, and it costs the screen nothing
    /// while it is away.
    func placeStrip(zoom: CGFloat? = nil, offset: CGPoint? = nil) {
        guard let strip, !strip.isEmpty, !isTornDown else { return }
        let zoom = zoom ?? scrollView.zoomScale
        let offset = offset ?? scrollView.contentOffset
        let viewport = CGRect(origin: offset, size: scrollView.bounds.size)
        placedOffset = offset
        let near = strip.pages(in: viewport, zoom: zoom, reach: SlotLayout.buildReachInMotion)
        for (page, canvas) in canvases {
            guard let index = positions[page] else { continue }
            if near?.contains(index) == true || !canvas.surface.hasDrawn {
                canvas.view.isHidden = false
                let frame = strip.surfaceFrame(at: index, zoom: zoom, in: viewport)
                if canvas.view.frame != frame { canvas.view.frame = frame }
                let place = strip.place(of: index, zoom: zoom, at: frame.origin)
                canvas.place(zoom: place.zoom, origin: place.origin)
            } else {
                canvas.view.isHidden = true
            }
        }
    }

    /// The page point in the middle of the clear area, noted as the strip
    /// moves.
    func noteStripAnchor() {
        guard let strip, !strip.isEmpty else { return }
        let zoom = scrollView.zoomScale
        let area = strip.clearArea(at: scrollView.contentOffset)
        let middle = CGPoint(x: area.midX, y: area.midY)
        let direction = strip.direction
        guard let index = strip.pages(in: CGRect(origin: middle, size: .zero), zoom: zoom, reach: 0).map(\.lowerBound)
            ?? strip.mostShown(in: area, zoom: zoom)
        else { return }
        let page = strip.rect(at: index, zoom: zoom)
        let along = (direction.along(middle) - direction.along(page.origin)) / max(direction.along(page.size), 1)
        let across = direction.across(middle) / max(direction.across(strip.size) * zoom, 1)
        stripAnchor = StripAnchor(page: order[index], along: along, across: across)
    }

    /// The offset that puts `anchor` in the middle of the clear area, as
    /// far as the strip lets it.
    private func offset(holding anchor: StripAnchor, in strip: StripLayout) -> CGPoint? {
        guard let index = order.firstIndex(of: anchor.page), index < strip.pageCount else { return nil }
        let zoom = scrollView.zoomScale
        let direction = strip.direction
        let page = strip.rect(at: index, zoom: zoom)
        let middle = direction.point(
            along: direction.along(page.origin) + anchor.along * direction.along(page.size),
            across: anchor.across * direction.across(strip.size) * zoom
        )
        let clear = strip.clear
        return strip.clamped(CGPoint(x: middle.x - clear.midX, y: middle.y - clear.midY), zoom: zoom)
    }

    /// The view a touch at `point`, in the scroll view, is for in a strip:
    /// the canvas of the page under it, or of the nearest page for a touch
    /// in the gap between two, or the scroll view, for a page with no
    /// canvas. A selection's handles come first. Nil in slots.
    func canvasView(under point: CGPoint) -> UIView? {
        guard let strip, !strip.isEmpty else { return nil }
        let zoom = scrollView.zoomScale
        let direction = strip.direction
        let index: Int
        let under = strip.pages(in: CGRect(origin: point, size: .zero), zoom: zoom)?.lowerBound
        // A selection at a page's edge has handles past it. Over another page
        // they reach only as far as the Pencil's do, which has to be able to
        // write there.
        if let holder = canvases.values.first(where: {
            !$0.view.isHidden && $0.selectionTakes(scrollView.convert(point, to: $0.view), within: under == nil ? .finger : .pencil)
        }) { return holder.view }
        if let under {
            index = under
        } else {
            // In a gap, or past an end: the page whose edge is nearest.
            let along = direction.along(point)
            index = (0..<strip.pageCount).min { a, b in
                distance(along, to: strip.rect(at: a, zoom: zoom), direction) < distance(along, to: strip.rect(at: b, zoom: zoom), direction)
            } ?? 0
        }
        guard let canvas = canvases[order[index]], !canvas.view.isHidden else { return scrollView }
        return canvas.view
    }

    private func distance(_ along: CGFloat, to rect: CGRect, _ direction: PageScrolling.Direction) -> CGFloat {
        let start = direction.along(rect.origin), end = start + direction.along(rect.size)
        return along < start ? start - along : along > end ? along - end : 0
    }

    // MARK: Following the strip's spring

    private var isStripAnimating: Bool {
        stripView.layer.animationKeys()?.isEmpty == false || scrollView.layer.animationKeys()?.isEmpty == false
    }

    func followStripIfAnimating() {
        guard strip != nil, stripFollower == nil, isStripAnimating else { return }
        let link = CADisplayLink(target: StripFollower(self), selector: #selector(StripFollower.tick))
        link.add(to: .main, forMode: .common)
        stripFollower = link
    }

    /// One frame of the spring: the canvases told the zoom and the offset
    /// Core Animation is drawing, and pinned where the screen has the
    /// viewport. The first frame with no spring left tells them the model's,
    /// which is where it landed.
    fileprivate func followStripFrame() {
        guard isStripAnimating,
              let zoomed = stripView.layer.presentation(),
              let shown = scrollView.layer.presentation()
        else {
            stopFollowingStrip()
            placeStrip()
            return
        }
        let zoom = CGFloat(zoomed.transform.m11)
        guard zoom > 0, zoom.isFinite else { return }
        placeStrip(zoom: zoom, offset: shown.bounds.origin)
    }

    func stopFollowingStrip() {
        stripFollower?.invalidate()
        stripFollower = nil
    }

    // MARK: A caret's lift

    /// A caret the docked keyboard would cover on a page in a strip: the
    /// strip moves `lift` points, given room past its ends if it needs it.
    func pageWantsLift(_ page: PageID, by lift: CGFloat, motion: CanvasMotion.Keyboard) {
        guard let strip, !strip.isEmpty else { return }
        let zoom = scrollView.zoomScale
        let (low, high) = strip.offsets(zoom: zoom)
        let target = scrollView.contentOffset.y + lift
        liftRoom.bottom = max(liftRoom.bottom, target - high.y)
        liftRoom.top = max(liftRoom.top, low.y - target)
        applyStripInsets(strip)
        scrollView.setContentOffset(CGPoint(x: scrollView.contentOffset.x, y: target), animated: true)
    }

    /// The keyboard went: the room goes, and the strip comes back inside
    /// its own range, as little as it must.
    func pageGivesBackLift(_ page: PageID, motion: CanvasMotion.Keyboard) {
        guard let strip, !strip.isEmpty, liftRoom != .zero else { return }
        liftRoom = .zero
        let back = strip.clamped(scrollView.contentOffset, zoom: scrollView.zoomScale)
        if isResting(at: back) {
            applyStripInsets(strip)
            pageCameDown(page)
        } else {
            // The room stays until the strip is back inside, or it would
            // jump there.
            scrollView.setContentOffset(back, animated: true)
            DispatchQueue.main.asyncAfter(deadline: .now() + motion.duration + 0.1) { @MainActor [weak self] in
                guard let self, self.liftRoom == .zero, let strip = self.strip else { return }
                self.applyStripInsets(strip)
                self.pageCameDown(page)
            }
        }
    }
}

/// The display link's target, so the link does not hold the runtime.
private final class StripFollower: NSObject {
    private weak var runtime: PagedCanvasController?

    init(_ runtime: PagedCanvasController) {
        self.runtime = runtime
    }

    @MainActor @objc func tick() {
        guard let runtime else { return }
        runtime.followStripFrame()
    }
}

// MARK: - The edit menu

/// A three-finger tap presents the runtime's edit menu. The menu bar and
/// keyboard send their commands to the first responder, so the runtime is one.
/// The runtime and not a page's canvas: it holds the undo filter, it knows
/// which page is current, and a canvas leaves the window with every turn.
/// Copy and Cut take the current page's selection, and Paste lands where it
/// was asked for (`Docs/Contract.md`, *The edit menu*).
extension PagedCanvasController {
    package override var canBecomeFirstResponder: Bool { true }

    /// The editor coming on screen, a tab chosen or a notebook opened,
    /// gives the runtime the menu.
    package override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        takeEditMenu()
    }

    func pageWantsEditMenu(_ page: PageID) {
        takeEditMenu()
    }

    /// What a tap of two fingers must not be taken for, as things are now
    /// (`TwoFingerTap`).
    func aroundFingers() -> TwoFingerTap.Surroundings {
        let live = Array(canvases.values)
        let now = CACurrentMediaTime()
        let moves = scrollView.isDragging || scrollView.isDecelerating || scrollView.isZooming || scrollView.isZoomBouncing
            || isStripAnimating || jump != nil || pull != nil || now - scrolledLast < Self.stillAfterScroll
        return TwoFingerTap.Surroundings(
            pencilIsHere: live.contains(where: \.isPencilOver),
            pencilLeft: live.map(\.usedLast).max() ?? -.infinity,
            isBusy: isTornDown || isStrokeInFlight || moves || zoomWindow?.isUnderFingers == true || view.window?.rootViewController?.presentedViewController != nil
                || live.contains { $0.isBusyUnderFingers(at: now, stillAfter: Self.stillAfterScroll) }
        )
    }

    /// A finger that lands this soon after the page last moved landed to
    /// stop it.
    private static let stillAfterScroll: CFTimeInterval = 0.1

    /// First responder, unless a view that takes typing holds it: an open
    /// text box, or a field of the app's own, the Ask pane's question among
    /// them. A responder the probe could not reach is left alone too: the
    /// first responder declined the probe's action, so something holds it.
    func takeEditMenu() {
        guard !isTornDown, isViewLoaded, view.window != nil, !isFirstResponder else { return }
        if let holder = UIResponder.firstResponder, holder is UIKeyInput || !holder.isFirstResponder { return }
        becomeFirstResponder()
    }

    @objc private func threeFingersTapped(_ recognizer: UITapGestureRecognizer) {
        guard recognizer.state == .ended else { return }
        let effect = environment.fingerTaps.three
        guard isAllowed(effect) else { return }
        if effect == .undo || effect == .redo {
            // Refused near the Pencil and while anything is under way, as two
            // fingers are, which ask as they land.
            let around = aroundFingers()
            guard !around.isBusy, !around.pencilIsHere, CACurrentMediaTime() - around.pencilLeft >= TwoFingerTap.afterPencil else { return }
        }
        let points = (0..<recognizer.numberOfTouches).map { recognizer.location(ofTouch: $0, in: view) }
        let fingers = points.dropFirst().reduce(CGRect(origin: points.first ?? recognizer.location(in: view), size: .zero)) {
            $0.union(CGRect(origin: $1, size: .zero))
        }
        perform(effect, at: fingers)
    }

    /// What a tap of the fingers does, each by the call a button of the same
    /// name makes.
    private func perform(_ effect: FingerTapEffect, at fingers: CGRect) {
        switch effect {
        case .undo: reporter.undoTapped(by: fingers)
        case .redo: reporter.redoRequested()
        case .editMenu: showCanvasEditMenu(at: CGPoint(x: fingers.midX, y: fingers.midY))
        case .fitPage: zoomToFit()
        case .nothing: break
        }
    }

    func showCanvasEditMenu(at point: CGPoint) {
        takeEditMenu()
        guard isFirstResponder, !canvasEditActions().isEmpty else { return }
        editMenuTap = point
        canvasEditMenu.presentEditMenu(with: UIEditMenuConfiguration(identifier: nil, sourcePoint: point))
    }

    func canvasEditActions(suggested: [UIMenuElement] = []) -> [UIMenuElement] {
        guard isFirstResponder, let current = editMenuCanvas, !current.canvas.isOpeningTextBox else { return [] }
        let history: [(available: Bool, title: String, symbol: Icon, run: (PagedCanvasController) -> Void)] = [
            (undoFilter.canUndo, "Undo", .undo, { $0.undoFilter.undo() }),
            (undoFilter.canRedo, "Redo", .redo, { $0.undoFilter.redo() }),
        ]
        var actions: [UIMenuElement] = history.compactMap { command in
            guard command.available else { return nil }
            return UIAction(title: command.title, image: UIImage(icon: command.symbol)) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, self.editMenuCanvas != nil else { return }
                    command.run(self)
                }
            }
        }
        // Keep UIKit's clipboard commands when it supplies them. Paste
        // reaches the responder as a system edit action, with paste intent.
        let standard = suggested.flatMap { ($0 as? UIMenu)?.children ?? [$0] }.compactMap { $0 as? UICommand }
        let clipboard: [(action: Selector, title: String, symbol: Icon)] = [
            (#selector(cut(_:)), "Cut", .cut),
            (#selector(copy(_:)), "Copy", .copy),
            (#selector(paste(_:)), "Paste", .paste),
        ]
        for command in clipboard where canPerformAction(command.action, withSender: nil) {
            actions.append(standard.first { $0.action == command.action }
                ?? UICommand(title: command.title, image: UIImage(icon: command.symbol), action: command.action))
        }
        return actions
    }

    /// The current page's canvas, when it has one and no tool use is open
    /// on any: a cut's delete and a paste's restore must never land under
    /// a Pencil that is still down (*Undo waits for the stroke*).
    private var editMenuCanvas: (page: PageID, canvas: PageCanvasController)? {
        guard !isTornDown, !environment.isReading, !isStrokeInFlight, let page = currentPageID, let canvas = canvases[page] else { return nil }
        return (page, canvas)
    }

    package override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        switch action {
        case #selector(copy(_:)):
            return editMenuCanvas?.canvas.copyableSelection != nil
        case #selector(cut(_:)), #selector(delete(_:)):
            return editMenuCanvas?.canvas.canCutSelection == true
        case #selector(putDown(_:)):
            return editMenuCanvas?.canvas.canPutDown == true
        case #selector(nudge(_:)):
            return editMenuCanvas?.canvas.canNudge == true
        case #selector(selectAll(_:)):
            return editMenuCanvas?.canvas.canSelectAll == true
        case #selector(paste(_:)):
            guard let current = editMenuCanvas, !current.canvas.isOpeningTextBox else { return false }
            return PasteboardKinds.holdsSomethingToPaste(pasteboard)
        default:
            return super.canPerformAction(action, withSender: sender)
        }
    }

    /// UIKit asks `canPerformAction` before it sends any of these three,
    /// but a tool use can begin between the asking and the sending, so each
    /// asks again and does nothing when the answer has changed.
    package override func copy(_ sender: Any?) {
        guard let current = editMenuCanvas, let selection = current.canvas.copyableSelection else {
            TNLog.event(.canvas, "copy arrived with nothing to copy")
            return
        }
        reporter.copyRequested(on: current.page, selection)
    }

    /// A copy, then the selection's own Delete.
    package override func cut(_ sender: Any?) {
        guard let current = editMenuCanvas, let selection = current.canvas.copyableSelection, current.canvas.canCutSelection else {
            TNLog.event(.canvas, "cut arrived with nothing to cut")
            return
        }
        reporter.copyBeforeCut(on: current.page, selection) { [weak self, weak canvas = current.canvas] in
            guard let self, let canvas, let active = self.editMenuCanvas, active.canvas === canvas,
                  canvas.canCutSelection, canvas.copyableSelection == selection else { return }
            canvas.deleteSelection()
        }
    }

    /// Delete, the arrows and Escape, for a keyboard: what is selected goes,
    /// moves a little, or is put down, and an open text box is closed. Listed
    /// only when there is something for them to do, so one meant for anything
    /// else is never taken.
    package override var keyCommands: [UIKeyCommand]? {
        var keys: [UIKeyCommand] = []
        if isFirstResponder, canPerformAction(#selector(delete(_:)), withSender: nil) {
            keys.append(UIKeyCommand(title: "Delete", action: #selector(delete(_:)), input: UIKeyCommand.inputDelete))
        }
        if isFirstResponder, canPerformAction(#selector(nudge(_:)), withSender: nil) { keys += Nudge.keys(#selector(nudge(_:))) }
        if canPerformAction(#selector(putDown(_:)), withSender: nil) {
            // No title: iPadOS lists no Escape either. Ahead of the
            // system's own use of the key, but for a text box, where a
            // composition closes with it first.
            let escape = UIKeyCommand(input: UIKeyCommand.inputEscape, modifierFlags: [], action: #selector(putDown(_:)))
            escape.wantsPriorityOverSystemBehavior = isFirstResponder
            keys.append(escape)
        }
        return keys
    }

    package override func delete(_ sender: Any?) {
        guard let current = editMenuCanvas, current.canvas.canCutSelection else { return }
        current.canvas.deleteSelection()
    }

    @objc func putDown(_ sender: Any?) { editMenuCanvas?.canvas.putDown() }

    @objc func nudge(_ key: UIKeyCommand) {
        if let way = Nudge.way(of: key) { editMenuCanvas?.canvas.nudge(by: way) }
    }

    package override func selectAll(_ sender: Any?) { editMenuCanvas?.canvas.selectAll() }

    /// The editor reads the pasteboard inside this call, which is the
    /// person's paste, so reading it raises no prompt.
    package override func paste(_ sender: Any?) {
        guard let current = editMenuCanvas, !current.canvas.isOpeningTextBox else {
            TNLog.event(.canvas, "paste arrived with no page to take it")
            return
        }
        reporter.pasteRequested(on: current.page, at: pastePoint(on: current.canvas))
    }

    /// At the tap the edit menu came up from, in a loop round bare paper, or in
    /// the middle of what is shown (*Paste places what the pasteboard holds*).
    private func pastePoint(on canvas: PageCanvasController) -> PagePoint {
        editMenuTap.flatMap { canvas.pagePoint(at: $0, in: view) }
            ?? canvas.middleOfBareLoop(shownIn: view, clearOf: openInsets)
            ?? canvas.middleOfPage(shownIn: view, clearOf: openInsets)
    }
}

extension PagedCanvasController: UIEditMenuInteractionDelegate {
    nonisolated package func editMenuInteraction(
        _ interaction: UIEditMenuInteraction,
        menuFor configuration: UIEditMenuConfiguration,
        suggestedActions: [UIMenuElement]
    ) -> UIMenu? {
        MainActor.assumeIsolated { UIMenu(children: canvasEditActions(suggested: suggestedActions)) }
    }

    /// Once it is gone, and not as it begins to go: the row that was tapped may
    /// be sent only then. Another can be up by that time.
    nonisolated package func editMenuInteraction(
        _ interaction: UIEditMenuInteraction,
        willDismissMenuFor configuration: UIEditMenuConfiguration,
        animator: any UIEditMenuInteractionAnimating
    ) {
        MainActor.assumeIsolated {
            let tap = configuration.sourcePoint
            animator.addCompletion { [weak self] in
                if self?.editMenuTap == tap { self?.editMenuTap = nil }
            }
        }
    }
}
