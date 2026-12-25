import Foundation
import Testing
@testable import TNCanvas
@testable import TNFormat
@testable import TNModel
@testable import TNNotebook
import UIKit

// What the hosted canvas suites share: page and layer fixtures, the suite
// that hosts a runtime in a window, a reporter that records, and the moves a
// test makes in place of a finger and a Pencil.

/// The ball pen in black: the pen every hosted canvas opens with.
let testPen = InkEngine.defaults(.ball, color: RGBA8(red: 0, green: 0, blue: 0, alpha: 255))

let testEnvironment = CanvasEnvironment(tool: .pen(testPen), theme: .macaron, appearance: .light)

// `fast` and `waitUntil` are TNTests' own, copied: that target is not
// linked here.

var fast: SaveSchedule {
    var schedule = SaveSchedule()
    schedule.idleFloor = .milliseconds(10)
    schedule.idleCeiling = .milliseconds(20)
    schedule.backoffCap = .milliseconds(50)
    return schedule
}

/// The deadline is only how long a wait that will never end takes to say so:
/// long enough that a busy Mac is not taken for one.
@MainActor
func waitUntil(_ timeout: Duration = .seconds(30), _ condition: @MainActor () -> Bool) async throws {
    let clock = ContinuousClock()
    let deadline = clock.now + timeout
    while !condition() {
        try #require(clock.now < deadline, "timed out")
        try await Task.sleep(for: .milliseconds(5))
    }
}

extension Notebook {
    /// TNTests' `create`, copied for the same reason as `fast`: a new
    /// one-page notebook in a space of its own at `root`. Its `store` is the
    /// way back to it.
    static func create(at root: URL, schedule: SaveSchedule) async throws(FormatFault) -> Notebook {
        let index = NotebookIndex.new(notebookID: NotebookID(), firstPage: PageID(), createdAt: Date(), geometry: .letter, paper: .blank)
        let store = try await NotebookStore.create(in: try SpaceStore(base: root), index: index)
        return try await open(store: store, schedule: schedule)
    }
}

extension SpaceStore {
    /// TNTests' `breakPage`, copied for the same reason: a layer under
    /// `page` whose record does not read, so the page loads refused.
    func breakPage(_ page: PageID, of notebook: NotebookID) throws {
        let layer = LayerID()
        try space.commit(scope: notebook.raw) { sets throws(SpaceFault) in
            sets.kind(layer.raw, SpaceStore.Kind.layer)
            sets.place(layer.raw, under: page.raw, at: Data([1]))
            sets.set(layer.raw, SpaceStore.Field.layer, Data("{".utf8))
        }
    }
}

func descriptors(_ count: Int) -> [PageDescriptor] {
    (0..<count).map { _ in
        PageDescriptor(id: PageID(), geometry: .letter)
    }
}

/// `strokes` horizontal lines, 20 points apart, drawn by the engine.
func strokeDrawing(strokes: Int) -> Ink {
    Ink(strokes: (0..<strokes).map { index in
        let y = Double(index) * 20 + 40
        return InkStroke.drawn(testPen, through: (0..<8).map { CGPoint(x: Double($0) * 40 + 40, y: y) })
    })
}

/// A sample where the Pencil is, `t` seconds in.
func penSample(_ point: CGPoint, t: Double = 0) -> PenSample {
    PenSample(x: Float(point.x), y: Float(point.y), t: t, force: PenSample.ordinaryForce, altitude: 1.1, azimuth: 0, roll: 0)
}

func textLayer(_ string: String, x: Double, y: Double, width: Double = 200, height: Double = 60) -> Layer {
    Layer(id: LayerID(), transform: .identity, payload: .text(TextLayer(
        rect: PageRect(x: x, y: y, width: width, height: height),
        runs: [TextRun(string: string, style: .body)], alignment: .leading
    )))
}

func linkLayer(x: Double, y: Double) -> Layer {
    Layer(id: LayerID(), transform: .identity, payload: .link(LinkLayer(
        rect: PageRect(x: x, y: y, width: 100, height: 40), target: .internalPage(PageID())
    )))
}

func imageLayer(x: Double, y: Double, width: Double = 120, height: Double = 80) -> Layer {
    Layer(
        id: LayerID(),
        transform: .placing(sourceWidth: width, sourceHeight: height, at: (x, y), scale: 1),
        payload: .image(ImageLayer(
            asset: AssetRef(id: AssetID(), format: .heic),
            naturalSize: PixelSize(width: Int(width), height: Int(height))
        ))
    )
}

/// A page's first content: no ink, and `layers` over the paper.
@MainActor
func installBlank(_ page: PageID, on runtime: PagedCanvasController, layers: [Layer] = []) {
    runtime.installContent(.editable(id: page, ink: Ink(), layers: layers, composite: nil, inkSeq: InkSeq(1)))
}

/// What a suite that hosts runtimes is built on. Swift Testing makes one
/// instance per test and lets it go when the test ends, and the windows that
/// test hosted go with it. A runtime left holding a canvas it never retired
/// then traps in PageCanvasController's deinit. UIKit keeps a dropped window
/// and its old root until the main queue next goes idle, so the trap can land
/// a few tests later; its violation line names the page.
@MainActor
class HostingSuite {
    /// Kept for the whole test: a window that goes away mid-test takes
    /// first-responder status with it.
    private var windows: [UIWindow] = []
    /// A runtime holds its reporter unowned, since the binding that is one in
    /// the app owns the runtime. A test's reporter lasts as long as its
    /// runtime does here, whether or not the test reads it again.
    private var reporters: [RecordingReporter] = []

    isolated deinit {
        for window in windows { window.rootViewController = nil }
    }

    /// A laid-out runtime in a key window. The first layout is the first
    /// viewport it has ever had, and the window is built there; the window is
    /// what lets a text view become first responder.
    func hosted(_ reporter: RecordingReporter, scrolling: PageScrolling = .builtIn) -> PagedCanvasController {
        reporters.append(reporter)
        let runtime = PagedCanvasController(reporter: reporter, environment: CanvasEnvironment(
            tool: testEnvironment.tool, theme: testEnvironment.theme, appearance: testEnvironment.appearance, scrolling: scrolling
        ))
        host(runtime)
        return runtime
    }

    /// Gives a runtime its first viewport. Split out so a test can drive a
    /// runtime that has been told things before any layout existed, which is
    /// the state every tab opens in.
    @discardableResult
    func host(_ runtime: PagedCanvasController) -> UIWindow {
        // The host app's scene: these tests run inside it, and a window
        // without a scene is not a key window.
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first!
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 820, height: 1180)
        window.rootViewController = runtime
        window.makeKeyAndVisible()
        windows.append(window)
        runtime.view.layoutIfNeeded()
        return window
    }

    /// One live page holding `layers`, with `tool` applied. The lasso is the
    /// only tool an object answers.
    func livePage(_ reporter: RecordingReporter, layers: [Layer], tool: CanvasTool = .lasso(.freehand)) throws
        -> (PagedCanvasController, PageID, PageCanvasController)
    {
        let runtime = hosted(reporter)
        let pages = descriptors(1)
        runtime.setPages(pages, seq: StructureSeq(1), answering: nil)
        installBlank(pages[0].id, on: runtime, layers: layers)
        runtime.apply(CanvasEnvironment(tool: tool, theme: .macaron, appearance: .light))
        let canvas = try #require(runtime.canvases[pages[0].id])
        return (runtime, pages[0].id, canvas)
    }
}

/// A finger turn that comes to rest on `index`.
@MainActor
func settle(_ runtime: PagedCanvasController, at index: Int) {
    runtime.scrollView.setContentOffset(runtime.restingOffset(at: index), animated: false)
    runtime.scrollViewDidEndDecelerating(runtime.scrollView)
}

/// One trip through the main queue: everything queued on it before this
/// call has run when it returns.
@MainActor
func hop() async {
    await withCheckedContinuation { continuation in
        DispatchQueue.main.async { continuation.resume() }
    }
}

/// The Pencil comes down at `point` with the canvas's tool: a use is in
/// flight, and nothing is reported.
@MainActor
func penDown(on canvas: PageCanvasController, at point: CGPoint = CGPoint(x: 100, y: 300)) {
    canvas.toolBegan([penSample(point)])
}

/// The Pencil moves through `points`, a hundredth of a second apart.
@MainActor
func penMoves(on canvas: PageCanvasController, through points: [CGPoint], from t: Double = 0.01) {
    for (i, point) in points.enumerated() {
        canvas.toolMoved([penSample(point, t: t + Double(i) * 0.01)])
    }
}

/// The Pencil lifts at `point`, which ends the use and reports what it did.
@MainActor
func penUp(on canvas: PageCanvasController, at point: CGPoint = CGPoint(x: 300, y: 300), t: Double = 0.5) {
    canvas.toolEnded([penSample(point, t: t)])
}

/// One whole stroke with the canvas's tool, from `from` to `to`: the use
/// begins, the Pencil moves, and the lift reports it.
@MainActor
func commitStroke(on canvas: PageCanvasController, from: CGPoint = CGPoint(x: 100, y: 300), to: CGPoint = CGPoint(x: 300, y: 300)) {
    penDown(on: canvas, at: from)
    let steps = 20
    penMoves(on: canvas, through: (1..<steps).map { i in
        let f = Double(i) / Double(steps)
        return CGPoint(x: from.x + (to.x - from.x) * f, y: from.y + (to.y - from.y) * f)
    })
    penUp(on: canvas, at: to, t: Double(steps) * 0.01)
}

@MainActor
func selectionFrame(on canvas: PageCanvasController) -> LayerSelectionView? {
    canvas.overlayView.subviews.compactMap { $0 as? LayerSelectionView }.first
}

/// The middle of a layer's placement, in page points.
func centre(of layer: Layer) -> CGPoint {
    let point = layer.placement.apply(x: 0.5, y: 0.5)
    return CGPoint(x: point.x, y: point.y)
}

/// A reporter that records what the runtime said, in the order it said it.
@MainActor
final class RecordingReporter: CanvasReporting {
    private(set) var writingRequests: [CanvasSelection] = []
    func writingRequested(on page: PageID, _ selection: CanvasSelection, bar: CGRect, around frame: CGRect) { writingRequests.append(selection) }
    var inkChanges: [(page: PageID, ink: Ink)] = []
    var retired: [(page: PageID, finalInk: Ink?)] = []
    var windows: [[PageID]] = []
    var becameCurrent: [PageID] = []
    /// Every `pagesTurning`, nil for at rest.
    var turning: [PageID?] = []
    /// The turns and the current pages together, in order, so a test can
    /// see which came first. Kept out of `sequence`, whose suffixes other
    /// tests read.
    var turns: [String] = []
    var boundaries: [NotebookEnd] = []
    var links: [(page: PageID, layer: LayerID)] = []
    var touches: [(page: PageID, link: TouchedLink, touch: LinkTouch)] = []
    /// The addresses tapped, in typed words or a PDF.
    var addresses: [String] {
        touches.compactMap { if $0.touch == .tap, case .address(let address) = $0.link.target { address.url.absoluteString } else { nil } }
    }
    /// Link's question from the bar over the keyboard, for a test to answer.
    var addressing: (held: String?, frame: CGRect, choose: @MainActor (String?) -> Void, end: @MainActor () -> Void)?
    /// Every camera a board settled at.
    var cameras: [(board: PageID, camera: BoardCamera)] = []
    func cameraSettled(on board: PageID, _ camera: BoardCamera) { cameras.append((board, camera)) }
    var undoRequests = 0
    var redoRequests = 0
    /// The tip held still, and what is said of the wheel.
    var tipsHeld: [CGPoint] = []
    var sights: [WheelSight] = []
    var picks: [(spot: WheelSpot, seen: Bool)] = []
    var wheelsClosed = 0
    func tipHeld(at point: CGPoint) { tipsHeld.append(point) }
    func wheelMoved(_ sight: WheelSight) { sights.append(sight) }
    func wheelPicked(_ spot: WheelSpot, seen: Bool) { picks.append((spot, seen)) }
    func wheelClosed() { wheelsClosed += 1 }
    var sideTabs: [(tab: SideTabID, frame: CGRect, isHeld: Bool)] = []
    func sideTabTouched(_ tab: SideTabID, at frame: CGRect, isHeld: Bool) { sideTabs.append((tab, frame, isHeld)) }
    var tags: [(tag: TagID?, frame: CGRect)] = []
    func tagTouched(_ tag: TagID?, at frame: CGRect) { tags.append((tag, frame)) }
    var rulersPutAway = 0
    func rulerPutAway() { rulersPutAway += 1 }
    /// Everything written in My notes, at each lift.
    var asides: [(page: PageID, ink: Ink)] = []
    func asideChanged(beside page: PageID, _ ink: Ink) { asides.append((page, ink)) }
    var zoomWindowsPutAway = 0
    func zoomWindowPutAway() { zoomWindowsPutAway += 1 }
    var zoomWindowWidths: [CGRect] = []
    func zoomWindowWidthsRequested(at frame: CGRect) { zoomWindowWidths.append(frame) }
    /// Every part the zoom window asked to have drawn sharp, nil for one
    /// given up.
    var closeUps: [(PageID, PageView?)] = []
    func closeUpSettled(on page: PageID, _ view: PageView?) { closeUps.append((page, view)) }
    var textBoxRequests: [(page: PageID, point: PagePoint, style: TextStyle, alignment: TextAlignment)] = []
    var textEditRequests: [(page: PageID, layer: LayerID)] = []
    var textEditsEnded: [(page: PageID, layer: LayerID, text: TextLayer)] = []
    /// Every report by name, in order, so a test can assert what came first.
    var sequence: [String] = []

    /// Answers the end-boundary question, the way the notebook does.
    var onBoundary: (@MainActor (ReportSeq) -> Void)?

    /// Answers an ink report, synchronously and from inside it, the way a
    /// notebook that edits the ink it was just told about would.
    var onInkChanged: (@MainActor (PageID, Ink) -> Void)?

    /// The stroke as drawn that came with each report a hold turned, by
    /// the report's place in `inkChanges`.
    var drawnStrokes: [Int: InkStroke] = [:]

    func inkChanged(on page: PageID, _ ink: Ink, drawn: InkStroke?) {
        if let drawn { drawnStrokes[inkChanges.count] = drawn }
        inkChanges.append((page, ink))
        onInkChanged?(page, ink)
    }

    var transforms: [(page: PageID, layer: LayerID, transform: PageSpaceTransform)] = []
    var moves: [(page: PageID, layer: LayerID, origin: PagePoint)] = []
    var deletes: [(page: PageID, layer: LayerID)] = []
    /// What the notebook answers a transform or a move with. `.refused` is
    /// what a drag past the page's tenth edge would get.
    var transformOutcome: TransformOutcome = .accepted

    func layerTransformed(on page: PageID, layer: LayerID, to transform: PageSpaceTransform) -> TransformOutcome {
        transforms.append((page, layer, transform))
        sequence.append("layerTransformed")
        return transformOutcome
    }

    func layerMoved(on page: PageID, layer: LayerID, to origin: PagePoint) -> TransformOutcome {
        moves.append((page, layer, origin))
        sequence.append("layerMoved")
        return transformOutcome
    }

    func layerDeleteRequested(on page: PageID, layer: LayerID) {
        deletes.append((page, layer))
        sequence.append("layerDeleteRequested")
    }

    /// Answers a selection's edit, the way the notebook does; refused when
    /// a test sets nothing.
    var onSelectionEdited: (@MainActor (PageID, CanvasSelection, SelectionEdit) -> SelectionEditOutcome)?

    func selectionEdited(on page: PageID, _ selection: CanvasSelection, edit: SelectionEdit) -> SelectionEditOutcome {
        onSelectionEdited?(page, selection, edit) ?? .refused(reason: "no notebook")
    }

    var locks: [(page: PageID, layer: LayerID, locked: Bool)] = []

    func layerLockRequested(on page: PageID, layer: LayerID, locked: Bool) {
        locks.append((page, layer, locked))
        sequence.append("layerLockRequested")
    }

    var keeps: [(page: PageID, layer: LayerID)] = []

    func noteKeepRequested(on page: PageID, layer: LayerID) {
        keeps.append((page, layer))
        sequence.append("noteKeepRequested")
    }

    var backgroundRemovalRequests: [(page: PageID, layer: LayerID, placement: CGAffineTransform)] = []
    func imageBackgroundRemovalRequested(on page: PageID, layer: LayerID, placement: CGAffineTransform) {
        backgroundRemovalRequests.append((page, layer, placement))
    }

    var cropRequests: [(page: PageID, layer: LayerID, placement: CGAffineTransform)] = []
    func imageCropRequested(on page: PageID, layer: LayerID, placement: CGAffineTransform) {
        cropRequests.append((page, layer, placement))
    }

    var movingLayersRequests: [(page: PageID, layers: [LayerID], request: UUID)] = []
    func movingLayersRequested(on page: PageID, layers: [LayerID], request: UUID) {
        movingLayersRequests.append((page, layers, request))
    }

    var colorRequests: [(held: SelectionColors, choose: @MainActor (SelectionColor) -> Void)] = []

    func selectionColorsRequested(on page: PageID, _ held: SelectionColors, at frame: CGRect, choose: @escaping @MainActor (SelectionColor) -> Void) {
        colorRequests.append((held, choose))
        sequence.append("selectionColorsRequested")
    }

    var asks: [(page: PageID, region: PageRect, frame: CGRect)] = []

    func askRequested(on page: PageID, about region: PageRect, at frame: CGRect) {
        asks.append((page, region, frame))
        sequence.append("askRequested")
    }

    /// Every view a canvas settled on, in order, nil for one given up.
    var views: [(PageID, PageView?)] = []
    func viewSettled(on page: PageID, _ view: PageView?) {
        views.append((page, view))
    }

    func pageBecameCurrent(_ page: PageID) {
        becameCurrent.append(page)
        turns.append("current")
    }
    func pagesTurning(toward page: PageID?) {
        turning.append(page)
        turns.append(page == nil ? "rest" : "turning")
    }
    func windowChanged(to pages: [PageID]) {
        windows.append(pages)
        sequence.append("windowChanged")
    }
    func boundaryReached(_ end: NotebookEnd, seq: ReportSeq) {
        boundaries.append(end)
        onBoundary?(seq)
    }
    func linkActivated(on page: PageID, layer: LayerID) { links.append((page, layer)) }
    var linkTargetRequests: [(page: PageID, layer: LayerID)] = []
    func linkTargetRequested(on page: PageID, layer: LayerID) { linkTargetRequests.append((page, layer)) }
    func linkTouched(on page: PageID, _ link: TouchedLink, _ touch: LinkTouch) { touches.append((page, link, touch)) }
    func linkAddressRequested(
        on page: PageID, held: String?, at frame: CGRect, choose: @escaping @MainActor (String?) -> Void, end: @escaping @MainActor () -> Void
    ) {
        addressing = (held, frame, choose, end)
    }
    var fontsAsked: (held: TextFont, choose: @MainActor (TextFont) -> Void, end: @MainActor () -> Void)?
    func fontsRequested(held: TextFont, choose: @escaping @MainActor (TextFont) -> Void, end: @escaping @MainActor () -> Void) {
        fontsAsked = (held, choose, end)
    }
    func retired(_ page: PageID, finalInk: Ink?) {
        retired.append((page, finalInk))
        sequence.append("retired")
    }
    /// Tape laid, and whether the notebook takes it.
    var tapesLaid: [(page: PageID, rect: PageRect, color: RGBA8)] = []
    var takesTape = true
    func tapeLaid(on page: PageID, over rect: PageRect, color: RGBA8) -> Bool {
        tapesLaid.append((page, rect, color))
        return takesTape
    }
    var tapesFlipped: [(page: PageID, layers: Set<LayerID>, isLifted: Bool)] = []
    func tapesLifted(on page: PageID, layers: Set<LayerID>, isLifted: Bool) { tapesFlipped.append((page, layers, isLifted)) }
    var folds: [(page: PageID, layer: LayerID, isFolded: Bool)] = []
    func stickyFolded(on page: PageID, layer: LayerID, isFolded: Bool) { folds.append((page, layer, isFolded)) }
    /// Tables changed, and whether the notebook takes it; strokes written in
    /// them, and cells asked to be typed in.
    var tableEdits: [(layer: LayerID, edit: TableEdit)] = []
    var takesTableEdits = true
    func tableEdited(on page: PageID, layer: LayerID, _ edit: TableEdit) -> Bool {
        tableEdits.append((layer, edit))
        return takesTableEdits
    }
    var tablesWritten: [(layer: LayerID, strokes: Set<StrokeID>)] = []
    func tableWritten(on page: PageID, layer: LayerID, _ strokes: Set<StrokeID>) { tablesWritten.append((layer, strokes)) }
    var cellsTyped: [(layer: LayerID, cell: TableCell)] = []
    func cellTyped(on page: PageID, layer: LayerID, _ cell: TableCell) { cellsTyped.append((layer, cell)) }
    /// The arrows drawn, and what the notebook calls each.
    var arrows: [ArrowDrawing] = []
    var arrowMade: LayerID? = LayerID()
    func arrowDrawn(on page: PageID, _ drawing: ArrowDrawing) -> LayerID? {
        arrows.append(drawing)
        return arrowMade
    }
    /// What the card was told, each time.
    var styled: [StyledSelection?] = []
    func styledSelected(on page: PageID, _ selection: StyledSelection?) { styled.append(selection) }
    /// Where paint bucket found nothing to fill, on the canvas's view.
    var nothingToFill: [CGRect] = []
    func foundNothingToFill(on page: PageID, at tap: CGRect) { nothingToFill.append(tap) }
    func undoRequested() { undoRequests += 1 }
    func redoRequested() { redoRequests += 1 }
    func textBoxRequested(on page: PageID, at point: PagePoint, typing: TextTyping) {
        textBoxRequests.append((page, point, typing.style, typing.alignment))
        textModes.append(typing.mode)
        sequence.append("textBoxRequested")
    }
    private(set) var textModes: [TextMode] = []
    private(set) var ticks: [(page: PageID, layer: LayerID, paragraph: Int)] = []
    private(set) var stylesChosen: [TextStyle] = []
    private(set) var rooms: [(page: PageID, y: Double, distance: Double)] = []
    private(set) var ranOver: [(page: PageID, rest: TextPassage, caret: Int?)] = []
    var takesRunOver = true
    func textTickRequested(on page: PageID, layer: LayerID, cell: TableCell?, paragraph: Int) { ticks.append((page, layer, paragraph)) }
    private(set) var taskTicks: [(page: PageID, task: TaskID)] = []
    func taskTickRequested(on page: PageID, task: TaskID) { taskTicks.append((page, task)) }
    private(set) var dayRequests: [(held: TaskDay?, choose: @MainActor (TaskDay?) -> Void)] = []
    func taskDayRequested(on page: PageID, _ held: TaskDay?, at frame: CGRect, choose: @escaping @MainActor (TaskDay?) -> Void) {
        dayRequests.append((held, choose))
    }
    func textStyleChosen(_ style: TextStyle, _ alignment: TextAlignment) { stylesChosen.append(style) }
    func textMadeRoom(on page: PageID, below y: Double, by distance: Double) -> Double {
        rooms.append((page, y, distance))
        return PageGeometry.letter.textFoot
    }
    func textRanOver(from page: PageID, _ rest: TextPassage, caret: Int?) -> Bool {
        ranOver.append((page, rest, caret))
        return takesRunOver
    }
    func textEditRequested(on page: PageID, layer: LayerID) {
        textEditRequests.append((page, layer))
        sequence.append("textEditRequested")
    }
    func textEditingEnded(on page: PageID, layer: LayerID, _ text: TextLayer) {
        textEditsEnded.append((page, layer, text))
        sequence.append("textEditingEnded")
    }

    var copies: [(page: PageID, selection: CanvasSelection)] = []
    var pastes: [(page: PageID, point: PagePoint)] = []

    func exportRequested(on page: PageID, _ selection: CanvasSelection) { sequence.append("exportRequested") }
    var elementsAsked: [CanvasSelection] = []
    func elementRequested(on page: PageID, _ selection: CanvasSelection) { elementsAsked.append(selection) }
    var cardsAsked: [CanvasSelection] = []
    func cardRequested(on page: PageID, _ selection: CanvasSelection) { cardsAsked.append(selection) }
    /// What the page's other plies are said to be, and what was moved to one.
    var plies: [Ply] = []
    var moved: [(selection: CanvasSelection, ply: PlyID)] = []
    func pliesRequested(on page: PageID) -> [Ply] { plies }
    func plyMoveRequested(on page: PageID, _ selection: CanvasSelection, to ply: PlyID) -> Bool {
        moved.append((selection, ply))
        return true
    }
    var selecting: [Bool] = []
    func selectionChanged(on page: PageID, isSelecting: Bool) { selecting.append(isSelecting) }

    func copyRequested(on page: PageID, _ selection: CanvasSelection) {
        copies.append((page, selection))
        sequence.append("copyRequested")
    }

    func pasteRequested(on page: PageID, at point: PagePoint) {
        pastes.append((page, point))
        sequence.append("pasteRequested")
    }
}

/// For a page with no plies, which is all but a few.
extension CanvasSurface {
    func restoreInk(on page: PageID, _ ink: Ink, seq: InkSeq) { restoreInk(on: page, ink, seq: seq, crossing: nil) }
    func updateComposite(on page: PageID, _ composite: Composite, layers: [Layer]) { updateComposite(on: page, composite, layers: layers, beside: .none) }
}

extension PageCanvasController {
    func setLayers(_ layers: [Layer]) { setLayers(layers, beside: .none) }
}

/// A hexagon of six lines, each drawn and held still at its end, as a
/// hand draws one: each line lands `miss` page points off where the last one ended,
/// in a different direction each time, and the last comes back as far
/// off where the first began. Answers the six corners it aimed at.
@MainActor
@discardableResult
func drawHeldHexagon(
    on canvas: PageCanvasController, centre: CGPoint = CGPoint(x: 300, y: 400), radius: Double = 120, miss: Double = 15
) -> [CGPoint] {
    let corners = (0..<6).map { i -> CGPoint in
        let a = Double(i) * .pi / 3 + 0.2
        return CGPoint(x: centre.x + radius * cos(a), y: centre.y + radius * sin(a))
    }
    let misses = (0..<6).map { i -> CGVector in
        let a = Double(i) * 2.3 + 0.7
        return CGVector(dx: miss * cos(a), dy: miss * sin(a))
    }
    for i in 0..<6 {
        let from = CGPoint(x: corners[i].x + misses[i].dx, y: corners[i].y + misses[i].dy)
        let next = corners[(i + 1) % 6]
        let to = CGPoint(x: next.x + misses[(i + 1) % 6].dx / 5, y: next.y + misses[(i + 1) % 6].dy / 5)
        let steps = Int(hypot(to.x - from.x, to.y - from.y) / 4)
        let points = (0...steps).map { k -> CGPoint in
            let f = Double(k) / Double(steps)
            return CGPoint(x: from.x + (to.x - from.x) * f + sin(Double(k) / 3), y: from.y + (to.y - from.y) * f)
        }
        canvas.toolBegan([penSample(points[0])])
        for (k, point) in points.dropFirst().enumerated() {
            canvas.toolMoved([penSample(point, t: Double(k + 1) * 0.01)])
        }
        var t = Double(points.count) * 0.01
        for k in 0...7 {
            canvas.toolMoved([penSample(CGPoint(x: to.x + Double(k % 2), y: to.y), t: t + Double(k) * 0.1)])
        }
        t += 0.8
        canvas.toolEnded([penSample(to, t: t)])
    }
    return corners
}
