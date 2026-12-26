import Foundation
import Observation
import TNCore
import TNFormat
import TNModel
import TNNotebook
import TNRender
import UIKit

/// One cell of the page navigator: what the grid draws before it has a
/// thumbnail, and what its fetch is keyed by.
package struct NavigatorPage: Identifiable, Sendable, Equatable {
    package let id: PageID
    package let geometry: PageGeometry
    package let paper: Paper
    /// The notebook's content version, the cell's `.task(id:)`.
    package let version: UInt64
    package let isCurrent: Bool
    /// False when it is the only page, which can't go to the trash.
    package let isDeletable: Bool
    /// True while the notebook is loading the page. Part of the cell's task
    /// id, so the cell asks again when the load settles instead of the
    /// notebook polling its own state.
    package let isLoading: Bool
    /// The mark's title, or nil when the page is not marked; for a board,
    /// its name, or nil when it goes by its number. A read model,
    /// not a tri-state: nil is absence from the index's list, which is the
    /// presence-is-the-flag shape the durable side has, and `""` is a mark
    /// nobody named.
    package let bookmark: String?

    /// The shape of its picture: the page's, or, for a board, its cover's.
    package var picture: CGSize {
        geometry.isBoard ? CGSize(width: 1, height: Renderer.boardAspect) : CGSize(width: geometry.width, height: geometry.height)
    }
}

/// A page in the notebook's trash, as a list of them shows it.
package struct TrashedPageCell: Identifiable, Sendable, Equatable {
    package let page: NavigatorPage
    package let trashed: Date
    package var id: PageID { page.id }
}

/// A Pencil gesture's ask for a panel. The serial makes the same panel
/// asked for twice two changes, so a second double tap closes what the
/// first opened.
package struct PanelRequest: Equatable, Sendable {
    package let panel: ToolPanel
    package let serial: UInt64
}

package struct ImageBackgroundRequest: Identifiable {
    package let id = UUID()
    let page: PageID
    let layer: LayerID
    package let placement: CGAffineTransform
}

/// What one open notebook looks like to the app: a canvas to put on
/// screen, a few observed facts to draw a toolbar from, and intentions.
///
/// Snapshots down, intentions up. Nothing here holds durable authority:
/// every method turns a tap into a notebook mutation and lets the drain
/// push the result to the runtime.
@MainActor @Observable
package final class EditorViewModel {
    @ObservationIgnored let notebook: Notebook
    /// Which opening of the notebook this is: a page's content version
    /// counts from 0 in each.
    @ObservationIgnored package let session = UUID()
    /// The chrome's insets, as last told to the canvas (`pageAtFit(in:)`).
    @ObservationIgnored private(set) var chromeInsets = UIEdgeInsets.zero
    /// The same before the side tabs' column, as the chrome told it.
    @ObservationIgnored private var toldInsets = (all: UIEdgeInsets.zero, toolbar: UIEdgeInsets.zero)
    /// The notebook's sections, in page order, each with its side tab.
    package private(set) var sections: [NotebookSection] = []
    /// The tags on the page being read, by name, as the library calls them.
    package private(set) var pageTags: [NoteTag] = []
    /// A tag's card, up until it is put away.
    package internal(set) var tagCard: TagCard?
    /// Whether anything stands at the page's edge.
    @ObservationIgnored private var hasEdge = false
    /// A side tab's card, up until it is put away.
    package internal(set) var sideTabCard: SideTabCard?
    @ObservationIgnored let binding: EditorBinding
    /// The way round the notebook's PDFs: their outline.
    @ObservationIgnored package let guide: NotebookGuide
    /// The pages as the outline and the links inside PDFs find them.
    @ObservationIgnored private(set) var outlinePages: [OutlinePage] = []
    /// Where the app opens a web page or an email: the one way out of it a
    /// link has.
    @ObservationIgnored package var onAddressActivated: @MainActor (WebAddress) -> Void = { _ in }
    /// Reads what is written in a table, a cell at a time, a row after another;
    /// nil when it does not read.
    @ObservationIgnored package var readTable: @MainActor (Layer, Ink) async -> [[String]]? = { _, _ in nil }
    /// Told when a link inside a PDF goes to a page the notebook no longer
    /// has.
    @ObservationIgnored package var onPDFPageLost: @MainActor (LostPDFPage) -> Void = { _ in }
    /// The words a PDF prints in part of a page: what a link there looks
    /// like. The app's to read, since only it imports PDFKit.
    @ObservationIgnored package var readWords: (@Sendable (PDFPlace, CGRect, @Sendable () async -> Data?) async -> String?)?
    @ObservationIgnored var linkTouches = 0

    /// The canvas, as a plain view controller. The app never names
    /// `TNCanvas`; the build would allow it, and ContractStructureTests
    /// refuses it.
    @ObservationIgnored package let canvasHost: UIViewController

    /// The active tool. Setting it applies to the runtime at once and tells
    /// the palette what to remember; the tool is the runtime's own state,
    /// held here only so the strip has something to render from.
    ///
    /// `private(set)`, so the intentions below are the only way to change
    /// it and the `didSet` is a boundary rather than a courtesy.
    package private(set) var tool: EditorTool {
        didSet {
            // Taking any tool, the one under it too, puts the laser down.
            let hadLaser = isLaserOn
            putLaserDown()
            guard tool != oldValue else { return }
            // The wheel up now is of the tool before, and so is the selection
            // the writing's card is about.
            closeWheel()
            finishHandwriting(keeping: true)
            binding.apply(environment)
            palette.remember(tool)
            let left = PencilTool(holding: oldValue)
            if !left.isSameInstrument(as: PencilTool(holding: tool)) {
                previousTool = left
                if !hadLaser { previousIsLaser = false }
            }
            if case .ink(let kind, _) = tool, kind.isPen { lastPen = kind }
            if tool.isPen || tool.isBucket { penIsBucket = tool.isBucket }
        }
    }

    /// The kind of the pen in hand, or the one held last: what the bar's
    /// pen takes up again after the eraser, the highlighter or the lasso.
    /// Per tab, like the tool, and in memory only; a tab that opens on
    /// another tool opens with the fountain pen here.
    package private(set) var lastPen: InkKind = .fountain
    /// Whether the bar's pen button was last paint bucket, and takes that up
    /// again. Per tab and in memory, as `lastPen` is.
    package private(set) var penIsBucket = false

    /// Whether the ruler is on the page. Per tab and in memory, as the tool
    /// is; where it lies is the runtime's.
    package private(set) var isRulerOut = false {
        didSet {
            guard isRulerOut != oldValue else { return }
            binding.apply(environment)
        }
    }

    /// Whether the zoom window is out, per tab and in memory as the ruler is
    /// (`EditorZoomWindow.swift`), and what its bar has up.
    package internal(set) var isZoomWindowOut = false {
        didSet { if isZoomWindowOut != oldValue { applyEnvironment() } }
    }
    package internal(set) var zoomWindowWidths: ZoomWindowWidths?
    /// Whether the window it is in is large enough for one.
    package internal(set) var hasRoomForZoomWindow = true {
        didSet { if hasRoomForZoomWindow != oldValue { applyEnvironment() } }
    }
    @ObservationIgnored var zoomWindowSetup = ZoomWindowSetup()
    package internal(set) var zoomWindowReach: CGFloat = 0

    /// Presenting (`EditorPresenting.swift`): what an audience is shown, the
    /// laser over the tool in hand, and My notes.
    package internal(set) var audience: AudienceSetup?
    package internal(set) var isLaserOn = false
    package internal(set) var laserColor = EditorViewModel.laserColors[0]
    @ObservationIgnored var previousIsLaser = false
    package internal(set) var showsAside = false
    package internal(set) var asideState = AsideState.loading
    @ObservationIgnored var asidePage: PageID?
    /// An undo changed My notes while they were folded away.
    @ObservationIgnored package var onAsideRestored: (@MainActor () -> Void)?

    /// Whether the notebook is open to read only (`EditorReadOnly.swift`). The
    /// notebook's own, which this mirrors.
    package internal(set) var isReading: Bool {
        didSet {
            guard isReading != oldValue else { return }
            refreshMirrors()
            binding.apply(environment)
        }
    }

    /// The instrument held before the one in hand, for the Pencil's "last
    /// tool" and "eraser and back". Set only when the instrument changes: a
    /// colour, a width or another of the eraser's modes is the same tool, and a
    /// pen whose colour changed is not the tool before itself. Per tab, like
    /// the tool, and in memory only.
    @ObservationIgnored private(set) var previousTool: PencilTool?

    /// A panel a Pencil gesture asked to open or close, with a serial so the
    /// same ask twice is two asks. The view that shows the panel watches it
    /// and holds the panel's own state; this holds only the ask.
    package private(set) var panelRequest: PanelRequest?
    /// The wheel that is up, and the tool last picked from one nobody saw
    /// (`ToolWheel.swift`).
    package internal(set) var wheel: ToolWheel?
    package internal(set) var wheelNote: WheelNote?
    @ObservationIgnored var wheelsOpened: UInt64 = 0
    /// The eyedropper, while it is out (`EditorEyedropper.swift`).
    package internal(set) var colorPick: ColorPick? {
        didSet { if showsZoomWindow, (colorPick == nil) != (oldValue == nil) { applyEnvironment() } }
    }
    @ObservationIgnored var colorPicksBegun: UInt64 = 0
    /// The Ask pane, which is the app's to open.
    @ObservationIgnored package var onAskPicked: (@MainActor () -> Void)?
    /// The Pencil held still, and where: the app has what it is bound to.
    @ObservationIgnored package var onTipHeld: (@MainActor (CGPoint) -> Void)?
    package var imageBackgroundRequest: ImageBackgroundRequest?
    /// The photo being cropped (`EditorCrop.swift`).
    package internal(set) var cropRequest: ImageCropRequest?
    /// Whether a photo is up off its page, over everything the window has.
    package var isPhotoLifted: Bool { imageBackgroundRequest != nil || cropRequest != nil }

    /// The theme the workspace last told this tab. It travels with the
    /// tool, so a tool change never sends the runtime a stale one.
    @ObservationIgnored private(set) var theme: Theme

    /// The pages' setting the workspace last told this tab.
    @ObservationIgnored private var pagesSetting: PagesSetting

    /// How this tab's pages are drawn: the notebook's own appearance, or
    /// the pages' setting under the theme, by `PageAppearance.resolve`.
    /// Observed, because the toolbar and the color menu show colors as
    /// the page draws them. Told to the runtime with the theme and to the
    /// notebook for its composites and thumbnails, every time it moves.
    package private(set) var appearance: PageAppearance

    /// The notebook's own appearance, which wins over the setting; nil
    /// follows it. A mirror of the notebook's index, for the panel off the
    /// tab, refreshed by the one intention that changes it.
    package private(set) var ownAppearance: PageAppearance?

    /// The one shape or arrow that is selected and at rest, whose card is up,
    /// and the page it is on.
    package internal(set) var styled: StyledSelection?
    @ObservationIgnored private(set) var styledPage: PageID?
    /// What was last put on a page, from Insert, its panel or the side of a
    /// shape.
    @ObservationIgnored package internal(set) var lastInserted: LayerID?
    /// The page something is selected on, or none.
    private var selectionPage: PageID?
    /// Whether anything on the page being read is selected.
    package var hasSelection: Bool { selectionPage == currentPageID }
    /// How much of the foot of the page a panel or a card of the chrome covers,
    /// for what else stands there, some of it outside the notebook's own view.
    package var footCover: CGFloat = 0
    /// What is to be saved as an element, while its name is asked for.
    package var elementDraft: ElementDraft?
    /// What is becoming a flashcard, while a person says what asks and what
    /// answers.
    package var cardDraft: CardDraft?

    private var environment: CanvasEnvironment {
        CanvasEnvironment(
            tool: isLaserOn ? .laser(laserColor.color) : canvasTool(of: tool),
            theme: theme,
            appearance: appearance,
            scrolling: scrolling.whileReading(isReading), lassoSensitivity: lassoSensitivity, linesUp: linesUp, typing: palette.typing,
            fingerTaps: fingerTaps, tipHolds: tipHolds, fonts: fonts, isRulerOut: isRulerOut && !isReading, isReading: isReading,
            zoomWindow: showsZoomWindow
                ? ZoomWindowSetup(isRightToLeft: zoomWindowSetup.isRightToLeft, hand: zoomWindowSetup.hand, isHidden: colorPick != nil) : nil,
            arrows: palette.arrowLook, audience: audience, asideTool: asideTool, typingColors: colors.forTyping
        )
    }

    func applyEnvironment() { binding.apply(environment) }

    /// `tool` as the runtime draws with it, a highlighter in the color it lays.
    func canvasTool(of tool: EditorTool) -> CanvasTool {
        colors.laid(tool).canvasTool(drawAndHold: drawAndHold, penGestures: penGestures, eraserOptions: palette.eraserOptions)
    }

    /// Draw and hold, as the workspace last told it: it goes down with the
    /// tool in hand.
    @ObservationIgnored private var drawAndHold: DrawAndHold

    /// Pen gestures, as the workspace last told it: circle to select goes
    /// down with the tool in hand, and the notebook asks for the scribble's
    /// part on every stroke that lands.
    @ObservationIgnored private var penGestures: PenGestures

    @ObservationIgnored private var scrolling: PageScrolling
    @ObservationIgnored private var lassoSensitivity: LassoSensitivity
    @ObservationIgnored private var linesUp: Bool
    @ObservationIgnored private var fingerTaps: FingerTaps
    @ObservationIgnored private var tipHolds: Bool
    /// The fonts the person added, which both font menus list.
    package private(set) var fonts: [TextFont]

    /// The presets and the last kind, shared by every tab.
    @ObservationIgnored package let palette: ToolPalette
    /// The palettes and the toolbar's colors, shared by every tab too.
    @ObservationIgnored package let colors: ColorBook

    /// What the edit menu copies to and pastes from: the general pasteboard
    /// in the app, a named one in a test (`EditorClipboard.swift`).
    @ObservationIgnored let pasteboard: UIPasteboard
    @ObservationIgnored var activeCopy: UUID?
    /// The title of the bookmark last taken off, for when it is put back.
    @ObservationIgnored var takenBookmark: (page: PageID, title: String)?

    // Mirrors, refreshed at the end of every drain. Undo availability is
    // not observable on the notebook — the history is ignored storage, as
    // it must be, or a stroke would invalidate every view.
    package internal(set) var canUndo = false
    package internal(set) var canRedo = false
    package private(set) var pageCount = 0
    package private(set) var currentPageIndex = 0
    /// Where the pages are going while they move, as the runtime says:
    /// the page a jump slides to, or the one nearest the middle under a
    /// finger. Nil at rest, when the page count shows the current page.
    package private(set) var turningPageIndex: Int?
    /// Rebuilt on every drain like the others: a map over five-field structs
    /// per drain is cheaper than a flag that can be stale.
    package private(set) var navigatorPages: [NavigatorPage] = []
    /// What the iPad's calendars have on pages of these dates, for an export
    /// of them. The app reads them; nil shows none.
    @ObservationIgnored package var readCalendars: (@MainActor (Set<Planner>) async -> PlannerMarks)?
    /// The pages in the notebook's trash, the newest first.
    package private(set) var trashedPages: [TrashedPageCell] = []
    /// The assistant's notes on the pages in custody, each with its page,
    /// and how the screen draws them. Assigned only when they change, so a
    /// stroke's drain does not wake the Ask pane.
    package private(set) var notesInCustody: [LayerID: PageID] = [:]
    package private(set) var noteOpacity: Double = 1
    /// A question asked about a lasso selection, waiting to be put: shown
    /// beside the selection until it is sent or set aside.
    package internal(set) var selectionAsk: SelectionAsk?
    /// The link touched and held, and the address being asked for some
    /// words: each up until it is put away.
    package internal(set) var linkCard: LinkCard?
    package internal(set) var linkAddressing: LinkAddressing?
    /// The fonts asked for from the bar over the keyboard, until they are put
    /// away.
    package private(set) var fontsAsk: FontsAsk?

    /// More fonts, from the text tool's bubble: for the text tool's style.
    package func askForFonts() {
        guard case .text(let style, _) = tool else { return }
        fontsAsk = FontsAsk(held: style.font) { [weak self] font in
            guard let self, case .text(let style, _) = tool else { return }
            setTextStyle(style.with(font: font))
        } end: {}
    }

    /// The font picked, for the words that asked.
    package func chooseFont(_ font: TextFont) { fontsAsk?.choose(font) }

    package func putFontsAway() {
        guard let asked = fontsAsk else { return }
        fontsAsk = nil
        asked.end()
    }
    /// The link to a page whose sheet is up. The view puts it away.
    package var linkEditing: LinkEditing?
    /// The colors on offer for a selection, up until they are put away.
    package internal(set) var selectionColoring: SelectionColoring?
    /// The calendar for the tasks in a selection, up until it is put away.
    package internal(set) var taskDating: TaskDating?
    /// The selection's writing, while its card is up
    /// (`EditorHandwriting.swift`).
    package internal(set) var handwriting: Handwriting?
    /// The tab the card was last on, which it opens on.
    package internal(set) var handwritingUse = HandwritingUse.text
    /// The last writing it was about, for the same writing chosen again.
    @ObservationIgnored var lastHandwriting: Handwriting?
    @ObservationIgnored var handwritings: UInt64 = 0

    /// The last refusal from a content change. Cleared when
    /// the next one is attempted, and by `clearContentError()`.
    package internal(set) var lastContentError: FormatFault?

    package var lastSaveError: SaveFailure? { notebook.lastSaveError }
    package var notebookID: NotebookID { notebook.notebookID }
    /// Whether what is open is a whiteboard, whose pages are boards.
    package var isWhiteboard: Bool { notebook.isWhiteboard }

    /// Drops what the renderer can rebuild, and every clean page the
    /// notebook keeps outside the window, on memory pressure.
    package func purgeCaches() {
        let renderer = notebook.renderer
        Task { await renderer.purge() }
        guide.forget()
        binding.intention { notebook.prune() }
    }

    /// The app went to the background with no scene of it active. The pages
    /// are saved, a save already running finishing first, and then every
    /// clean page the notebook keeps outside the window goes: the system
    /// closes the largest app in the background first, and a cache sized to
    /// the memory left would make this one the largest. The window's pages
    /// stay, so the page on the screen is there when the app comes back,
    /// and the budget is read again at the next window report.
    package func enteredBackground() async {
        await notebook.flush()
        binding.intention { notebook.prune() }
    }

    /// Whether every page of it has been let go, as nobody is looking at it.
    @ObservationIgnored package private(set) var isResting = false

    /// Lets every page go, with its canvas and its pictures, until `wake`: the
    /// notebook stays open, at the page and the zoom it was at. A page with
    /// something not saved yet goes once it is. Not from under a hand, and not
    /// while something half made is about a page.
    package func rest() {
        guard !isResting, !isUnderHand, !isPhotoLifted, handwriting == nil else { return }
        isResting = true
        binding.surface.commitTextEditing()
        binding.surface.setResting(true)
        letGo()
        Task {
            await notebook.flush()
            guard isResting else { return }
            letGo()
        }
    }

    private func letGo() {
        let renderer = notebook.renderer
        Task { await renderer.purge() }
        guide.forget()
        binding.intention { notebook.prune() }
    }

    /// It is about to be looked at: the pages it was at are read again.
    package func wake() {
        guard isResting else { return }
        isResting = false
        binding.intention { binding.surface.setResting(false) }
    }

    /// The system's memory pressure reaches the notebook's page cache: cut
    /// back on a warning, emptied when critical, free to grow again at
    /// normal. A critical level drops what the renderer can rebuild too.
    package func memoryPressure(_ level: MemoryPressure) {
        if level == .critical {
            let renderer = notebook.renderer
            Task { await renderer.purge() }
            guide.forget()
        }
        binding.intention { notebook.memoryPressure(level) }
    }

    package convenience init(
        notebook: Notebook,
        palette: ToolPalette,
        colors: ColorBook = ColorBook(),
        theme: Theme,
        pages: PagesSetting,
        drawAndHold: DrawAndHold = .builtIn,
        penGestures: PenGestures = .builtIn,
        scrolling: PageScrolling = .builtIn,
        lassoSensitivity: LassoSensitivity = .off,
        linesUp: Bool = true,
        fingerTaps: FingerTaps = .builtIn,
        tipHolds: Bool = false,
        fonts: [TextFont] = [],
        isResting: Bool = false,
        onLinkActivated: @escaping @MainActor (LinkTarget) -> Void
    ) {
        let appearance = PageAppearance.resolve(notebook: notebook.ownAppearance, setting: pages, themeIsDark: theme.invertsMix)
        // Before the runtime is built, so the first window report finds the
        // notebook rendering in the appearance the canvases draw in.
        notebook.draw(in: appearance)
        self.init(
            binding: EditorBinding(
                notebook: notebook,
                environment: CanvasEnvironment(
                    tool: colors.laid(notebook.isWhiteboard ? Self.onBoard(palette.currentTool, palette) : palette.currentTool).canvasTool(
                        drawAndHold: drawAndHold, penGestures: penGestures, eraserOptions: palette.eraserOptions
                    ),
                    theme: theme,
                    appearance: appearance,
                    scrolling: scrolling.whileReading(notebook.isReading), lassoSensitivity: lassoSensitivity, linesUp: linesUp, typing: palette.typing,
                    fingerTaps: fingerTaps, tipHolds: tipHolds, fonts: fonts, isReading: notebook.isReading,
                    arrows: palette.arrowLook, typingColors: colors.forTyping
                ),
                isResting: isResting,
                onLinkActivated: onLinkActivated
            ),
            palette: palette,
            colors: colors,
            theme: theme,
            pages: pages,
            drawAndHold: drawAndHold,
            penGestures: penGestures,
            scrolling: scrolling, lassoSensitivity: lassoSensitivity, linesUp: linesUp, fingerTaps: fingerTaps, tipHolds: tipHolds, fonts: fonts
        )
        self.isResting = isResting
    }

    /// The designated initializer. Production passes the binding that made
    /// the runtime; a test passes one over a recording surface.
    package init(
        binding: EditorBinding,
        palette: ToolPalette,
        colors: ColorBook = ColorBook(),
        theme: Theme,
        pages: PagesSetting = .matchApp,
        drawAndHold: DrawAndHold = .builtIn,
        penGestures: PenGestures = .builtIn,
        scrolling: PageScrolling = .builtIn,
        lassoSensitivity: LassoSensitivity = .off,
        linesUp: Bool = true,
        fingerTaps: FingerTaps = .builtIn,
        tipHolds: Bool = false,
        fonts: [TextFont] = [],
        pasteboard: UIPasteboard = .general
    ) {
        self.notebook = binding.notebook
        self.isReading = binding.notebook.isReading
        self.drawAndHold = drawAndHold
        self.penGestures = penGestures
        self.scrolling = scrolling
        self.lassoSensitivity = lassoSensitivity
        self.linesUp = linesUp
        self.fingerTaps = fingerTaps
        self.tipHolds = tipHolds
        self.fonts = fonts
        self.palette = palette
        self.colors = colors
        self.pasteboard = pasteboard
        self.tool = binding.notebook.isWhiteboard ? Self.onBoard(palette.currentTool, palette) : palette.currentTool
        if case .ink(let kind, _) = palette.currentTool, kind.isPen { self.lastPen = kind }
        self.theme = theme
        self.pagesSetting = pages
        self.ownAppearance = binding.notebook.ownAppearance
        let resolved = PageAppearance.resolve(notebook: binding.notebook.ownAppearance, setting: pages, themeIsDark: theme.invertsMix)
        self.appearance = resolved
        binding.notebook.draw(in: resolved)
        self.binding = binding
        self.guide = NotebookGuide(pdf: binding.pdf, assets: binding.notebook.store)
        self.canvasHost = binding.host
        binding.onDrained = { [weak self] in self?.refreshMirrors() }
        // The ink report, not the drain: a drain also runs for a page turn
        // and an undo, and neither is a pass of the eraser.
        binding.onInkReported = { [weak self] before, after in self?.inkReported(before, after) }
        // Asked, never copied: `didSet` does not run for the initial value,
        // and a second tab over the same palette would go stale anyway.
        binding.gesturesForStroke = { [weak self] in self?.strokeGestures ?? .off }
        binding.keptNoteStyle = { [weak self] in self?.keptNoteStyle ?? .body }
        binding.typing = { [weak self] in self?.palette.typing ?? TextTyping(style: .body, alignment: .leading, mode: .free) }
        binding.onPaperChosen = { [weak self] color in self?.palette.usedSticky(color) }
        binding.onArrowDrawn = { [weak self] layer in self?.lastInserted = layer }
        binding.onSelectionChanged = { [weak self] page, isSelecting in
            guard let self, isSelecting || page == selectionPage else { return }
            selectionPage = isSelecting ? page : nil
        }
        binding.onElementRequested = { [weak self] page, selection in self?.draftElement(selection, on: page) }
        binding.onCardRequested = { [weak self] page, selection in self?.draftCard(selection, on: page) }
        binding.onStyledSelected = { [weak self] page, selection in
            guard let self, selection != nil || page == styledPage else { return }
            styled = selection
            styledPage = selection == nil ? nil : page
        }
        binding.onAskRequested = { [weak self] page, region, frame in self?.askRequested(on: page, about: region, at: frame) }
        binding.onWritingRequested = { [weak self] page, selection, bar, around in
            self?.writingRequested(on: page, selection, bar: bar, around: around)
        }
        binding.onWritingMoved = { [weak self] page, bar, around in self?.writingMoved(on: page, bar: bar, around: around) }
        binding.onWritingPutAway = { [weak self] page, keeping in
            guard self?.handwriting?.page == page else { return }
            self?.finishHandwriting(keeping: keeping)
        }
        binding.takesUndo = { [weak self] in self?.undoHandwriting() ?? false }
        binding.onSelectionColorsRequested = { [weak self] held, frame, choose in
            self?.selectionColorsRequested(held, at: frame, choose: choose)
        }
        binding.onTaskDayRequested = { [weak self] held, frame, choose in self?.taskDayRequested(held, at: frame, choose: choose) }
        binding.onLinkTouched = { [weak self] page, link, touch in self?.linkTouched(on: page, link, touch) }
        binding.onLinkTargetRequested = { [weak self] page, layer, target in
            self?.linkEditing = LinkEditing(page: page, layer: layer, target: target)
        }
        binding.onLinkAddressRequested = { [weak self] held, frame, choose, end in
            self?.linkAddressRequested(held: held, at: frame, choose: choose, end: end)
        }
        binding.onFontsRequested = { [weak self] in self?.fontsAsk = $0 }
        binding.onImageBackgroundRemovalRequested = { [weak self] page, layer, placement in
            guard let self, !self.isPhotoLifted else { return }
            self.imageBackgroundRequest = ImageBackgroundRequest(page: page, layer: layer, placement: placement)
        }
        binding.onImageCropRequested = { [weak self] page, layer, placement in self?.beginCrop(on: page, layer: layer, placement: placement) }
        binding.onTextStyleChosen = { [weak self] style, alignment in self?.textStyleChosen(style, alignment) }
        binding.onExportRequested = { [weak self] selection in self?.draftExport(of: .selection(selection), named: "") }
        binding.onCopyRequested = { [weak self] page, selection, cut in self?.copy(selection, on: page, cut: cut) }
        binding.onPasteRequested = { [weak self] page, point in self?.paste(on: page, at: point) }
        binding.onUndoTapped = { [weak self] edit, fingers in self?.undoTapped(edit, by: fingers) }
        binding.onNothingToFill = { [weak self] tap in self?.say(.nothingToFill, at: tap) }
        binding.onTipHeld = { [weak self] point in self?.onTipHeld?(point) }
        binding.onWheelMoved = { [weak self] sight in self?.wheelMoved(sight) }
        binding.onWheelPicked = { [weak self] spot, seen in self?.wheelPicked(spot, seen: seen) }
        binding.onWheelClosed = { [weak self] in self?.wheelClosed() }
        binding.onRulerPutAway = { [weak self] in self?.setRuler(out: false) }
        binding.onZoomWindowPutAway = { [weak self] in self?.setZoomWindow(out: false) }
        binding.onZoomWindowWidths = { [weak self] in self?.zoomWindowWidthsRequested(at: $0) }
        binding.onAsideRestored = { [weak self] page, ink in self?.asideRestored(page, ink) }
        binding.onPagesTurning = { [weak self] page in self?.pagesTurning(toward: page) }
        binding.onTagTouched = { [weak self] tag, frame in self?.tagTouched(tag, at: frame) }
        binding.onSideTabTouched = { [weak self] tab, frame, isHeld in self?.sideTabTouched(tab, at: frame, isHeld: isHeld) }
        refreshMirrors()
        // `didSet` does not run for the initial value. The production runtime
        // was built with this environment and changes nothing; a recording
        // surface learns it here.
        binding.apply(environment)
    }

    /// The workspace resolved a theme. It goes down with the tool in hand,
    /// and the runtime sends the canvases no tool for it. Under a setting
    /// that matches the app it may turn the pages too.
    package func apply(theme: Theme) {
        guard theme != self.theme else { return }
        self.theme = theme
        resolveAppearance()
        binding.apply(environment)
    }

    /// The pages' setting changed in Settings.
    package func apply(pages: PagesSetting) {
        guard pages != pagesSetting else { return }
        pagesSetting = pages
        resolveAppearance()
        binding.apply(environment)
    }

    /// Draw and hold changed in Settings: the tool in hand goes down again
    /// with it.
    package func apply(drawAndHold: DrawAndHold) {
        guard drawAndHold != self.drawAndHold else { return }
        self.drawAndHold = drawAndHold
        binding.apply(environment)
    }

    /// Pen gestures changed in Settings: the tool in hand goes down again
    /// with circle to select.
    package func apply(penGestures: PenGestures) {
        guard penGestures != self.penGestures else { return }
        self.penGestures = penGestures
        binding.apply(environment)
    }

    /// Fonts were added or removed. The menus list what there is now, and
    /// every page is drawn again in it, since text keeps the name of a font
    /// the iPad lacks.
    package func apply(fonts: [TextFont]) {
        self.fonts = fonts
        binding.apply(environment)
        Task {
            await notebook.drawAgain()
            // The drain sends the canvases what changed, and lists the pages
            // again for their thumbnails.
            binding.intention {}
        }
    }

    package func apply(lassoSensitivity: LassoSensitivity) {
        guard lassoSensitivity != self.lassoSensitivity else { return }
        self.lassoSensitivity = lassoSensitivity
        binding.apply(environment)
    }

    /// The palettes or the toolbar's colors changed, on this tab or another, and
    /// the canvas is told those it offers and the one the highlighter lays.
    package func colorsChanged() { restateEnvironment() }

    /// What the palette says of the next arrow goes down with the tool.
    func restateEnvironment() { binding.apply(environment) }

    package func apply(linesUp: Bool) {
        guard linesUp != self.linesUp else { return }
        self.linesUp = linesUp
        binding.apply(environment)
    }

    package func apply(fingerTaps: FingerTaps) {
        guard fingerTaps != self.fingerTaps else { return }
        self.fingerTaps = fingerTaps
        binding.apply(environment)
    }

    /// Whether the Pencil held still where it landed does anything.
    package func apply(tipHolds: Bool) {
        guard tipHolds != self.tipHolds else { return }
        self.tipHolds = tipHolds
        binding.apply(environment)
    }

    package func apply(scrolling: PageScrolling) {
        guard scrolling != self.scrolling else { return }
        self.scrolling = scrolling
        binding.apply(environment)
    }

    /// The notebook's own appearance, from the panel off its tab: light,
    /// dark, or nil to match the app again. Saved with the notebook; not an
    /// edit, so nothing goes on the undo stack.
    package func setOwnAppearance(_ own: PageAppearance?) {
        notebook.setOwnAppearance(own)
        ownAppearance = notebook.ownAppearance
        resolveAppearance()
        binding.apply(environment)
    }

    /// The one resolution, and the notebook told when it moves. The
    /// runtime is told by the caller, with the tool, in one environment.
    private func resolveAppearance() {
        let resolved = PageAppearance.resolve(notebook: notebook.ownAppearance, setting: pagesSetting, themeIsDark: theme.invertsMix)
        guard resolved != appearance else { return }
        appearance = resolved
        // Drained at once: the pages the notebook lets go must be unloaded
        // in the runtime before a turn can build a canvas over one.
        binding.intention { notebook.draw(in: resolved) }
    }

    /// A color as the tool in hand shows it on the page being read: what the
    /// toolbar, the color menu and the text style show.
    package func shows(_ color: ToolColor) -> ToolColor { colors.shown(color, by: tool, on: pageAppearance) }

    /// A color picked as the page being read shows it, as it is kept: its day
    /// twin on a dark page, so it reads on white too. Tape is the same on both.
    package func keeps(_ shown: ToolColor) -> ToolColor {
        tool.isTape ? shown : ToolColor(rgba: pageAppearance.keeps(shown.rgba))
    }

    /// The appearance the page being read is drawn in: the tab's, unless its
    /// paper says which, as dark paper and a photo do.
    package var pageAppearance: PageAppearance {
        guard navigatorPages.indices.contains(currentPageIndex) else { return appearance }
        return appearance.page(navigatorPages[currentPageIndex].paper)
    }

    /// The runtime's order is the notebook's, pushed in the same turn as
    /// every change to it, so a page it names that the notebook does not
    /// hold is a bug.
    private func pagesTurning(toward page: PageID?) {
        guard let page else {
            turningPageIndex = nil
            return
        }
        guard let position = notebook.pageIDs.firstIndex(of: page) else {
            TNPrecondition.fail("the pages are turning toward \(page), which is not in the page list")
        }
        turningPageIndex = position
    }

    private func refreshMirrors() {
        // While a box is open the buttons drive the text view's own manager,
        // whose depth is not reported up: a report per keystroke is what the
        // Structure rule forbids. So they stay enabled for the session.
        canUndo = !isReading && (notebook.canUndo || notebook.hasTextSession)
        canRedo = !isReading && (notebook.canRedo || notebook.hasTextSession)
        if notebook.canUndo { hasSaidNothingToUndo = false }
        pageCount = notebook.pageCount
        guard let position = notebook.pageIDs.firstIndex(of: notebook.currentPageID) else {
            TNPrecondition.fail("the current page \(notebook.currentPageID) is not in the page list")
        }
        currentPageIndex = position
        var notes: [LayerID: PageID] = [:]
        for page in notebook.pageIDs {
            for note in notebook.notes(on: page) ?? [] { notes[note.id] = page }
        }
        if notes != notesInCustody { notesInCustody = notes }
        if notebook.noteOpacity != noteOpacity { noteOpacity = notebook.noteOpacity }
        let lifts = notebook.liftsTapes(on: notebook.currentPageID)
        if lifts != liftsTapes { liftsTapes = lifts }
        let plies = notebook.plies(on: notebook.currentPageID)
        if plies != self.plies { self.plies = plies }
        let records = notebook.index.pages
        if !isWhiteboard {
            let isSettled = switch notebook.state(of: notebook.currentPageID) {
            case .ready, .unreadable: true
            case .loading, .unloaded, nil: false
            }
            outlinePages = records.map { OutlinePage(id: $0.id, place: Self.place(of: $0.paper)) }
            guide.update(pages: outlinePages, current: position, isReady: isSettled)
        }
        let sections = notebook.index.sections
        if sections != self.sections {
            self.sections = sections
            if let card = sideTabCard, !sections.contains(where: { $0.id == card.tab }) { sideTabCard = nil }
        }
        refreshTags()
        followAside()
        // `uniqueKeysWithValues` rather than a merge: two marks for one page
        // is an index `validated()` refuses, so it cannot be reached here,
        // and a silent merge would hide it if it ever were.
        let marks = Dictionary(uniqueKeysWithValues: notebook.index.bookmarks.map { ($0.page, $0.title) })
        navigatorPages = records.map { record in
            let isLoading: Bool
            if case .loading = notebook.state(of: record.id) { isLoading = true } else { isLoading = false }
            return NavigatorPage(
                id: record.id,
                geometry: record.geometry,
                paper: record.paper,
                version: pictureVersion(of: record.id),
                isCurrent: record.id == notebook.currentPageID,
                isDeletable: records.count > 1,
                isLoading: isLoading,
                bookmark: marks[record.id]
            )
        }
        trashedPages = notebook.trash.map { trashed in
            TrashedPageCell(page: NavigatorPage(
                id: trashed.id,
                geometry: trashed.record.geometry,
                paper: trashed.record.paper,
                version: notebook.contentVersion(of: trashed.id),
                isCurrent: false,
                isDeletable: false,
                isLoading: false,
                bookmark: trashed.bookmark
            ), trashed: trashed.trashed)
        }
    }

    // MARK: The tool

    // One call per tap, so the strip computes nothing. Each restores what
    // the palette holds rather than asking the view to carry it.

    package func select(_ kind: ToolPalette.Kind) {
        switch kind {
        case .ink(let ink): tool = palette.pen(ink, like: penPreset)
        case .eraser: selectEraser()
        case .text: selectText()
        }
    }

    /// The pen in hand, or the one held last: what another kind of the pen
    /// is taken up from, so it keeps the pen's colour and width.
    private var penPreset: InkPreset {
        if case .ink(let kind, let preset) = tool, kind.isPen { return preset }
        guard case .ink(_, let preset) = palette.tool(for: lastPen) else {
            TNPrecondition.fail("the palette's \(lastPen) slot is not a pen")
        }
        return preset
    }

    /// The pen the bar's pen stands for: the one in hand, or the one a tap
    /// takes up again.
    package var penTool: EditorTool {
        tool.isPen ? tool : palette.tool(for: lastPen)
    }

    /// Paint bucket: the one in hand, or the one a tap takes up.
    package var bucketTool: EditorTool {
        tool.isBucket ? tool : palette.bucketTool
    }

    package func selectBucket() { tool = bucketTool }

    /// Tape: the one in hand, or the one a tap takes up.
    package var tapeTool: EditorTool { tool.isTape ? tool : palette.tapeTool }

    package func selectTape() { tool = tapeTool }

    /// What the button over a page with tape on it does next: true to lift
    /// every strip, false to put them back. Nil on a page with none.
    package private(set) var liftsTapes: Bool?

    /// The plies of the page being read (`EditorPlies.swift`): nil on a
    /// whiteboard, and until the page is ready.
    package private(set) var plies: Notebook.Plies?

    package func liftTapes(_ isLifted: Bool) {
        // A page the canvas has only just been given may not be up yet.
        binding.surface.liftTapes(isLifted, on: notebook.currentPageID)
    }

    /// The colors the bar offers for the tool in hand: the toolbar's, or tape's
    /// three.
    package var barColors: [ToolColor] {
        tool.isTape ? TapeLayer.colors.map(ToolColor.init(rgba:)) : colors.toolbar.map(\.color)
    }

    /// The color in hand when the bar has it nowhere else.
    package var looseColor: ToolColor? { tool.color.flatMap { barColors.contains($0) ? nil : $0 } }

    /// Which of the bar's three widths the tool in hand sits on, or nil when
    /// it takes none or sits between them. Of two set to one size, the one
    /// last picked in its set, so each can be picked (the maintainer,
    /// 20 December 2026: "you can only click on the first one").
    package var heldWidth: ToolWidth? { width(of: tool) }

    func width(of tool: EditorTool) -> ToolWidth? {
        palette.widths.width(of: tool, chosen: tool.widthRun.flatMap { pickedWidths[$0] })
    }

    /// The width last picked in each set: which of two equal sizes is held.
    /// Kept for the tab, as the tool in hand is; a size alone says the
    /// first of two.
    private var pickedWidths: [WidthRun: ToolWidth] = [:]

    /// The eraser the palette last held. An eraser already in hand stays as
    /// it is: a second tap on a tool opens its settings, and the mode is
    /// chosen there.
    package func selectEraser() {
        if case .erase = tool { return putLaserDown() }
        tool = palette.eraserTool
    }

    /// One mode of the eraser, at the size the palette keeps for it: the
    /// eraser menu's choice, and what a gesture bound to a mode puts in hand.
    package func selectEraser(_ mode: EraserMode) {
        tool = .erase(palette.eraser(for: mode))
    }

    /// The eraser in hand, at another size.
    package func setEraserDiameter(_ diameter: Double) {
        guard case .erase(let eraser) = tool else {
            TNPrecondition.fail("an eraser size was set on \(tool), which is no eraser")
        }
        tool = .erase(.sized(eraser.mode, diameter: diameter))
    }

    /// The pen in hand with every attribute of its preset replaced: the pen
    /// menu's width and settings.
    package func setInkPreset(_ preset: InkPreset) {
        guard case .ink(let kind, _) = tool else {
            TNPrecondition.fail("a pen preset was set on \(tool), which is no pen")
        }
        TNPrecondition.require(kind.pen(preset).isValid, "a \(kind) preset the engine cannot draw: \(preset)")
        tool = .ink(kind, preset)
    }

    /// The tool a kind's cap stands for: the one in hand when it is that
    /// kind, otherwise the one a tap restores. Each tab's editor holds its
    /// own tool over the one palette, so the palette can name an eraser
    /// mode this tab's eraser is not in.
    package func tool(for kind: ToolPalette.Kind) -> EditorTool {
        tool.kind == kind ? tool : palette.tool(for: kind)
    }

    /// The lasso's cap stands for: the one in hand, or the one a tap gives.
    package var lassoTool: EditorTool {
        if case .lasso = tool { tool } else { palette.lassoTool }
    }

    /// The lasso, drawn the way its menu last left it.
    package func selectLasso() { tool = palette.lassoTool }

    /// The lasso's shape, from its menu.
    package func setLassoShape(_ shape: LassoShape) {
        guard case .lasso = tool else {
            TNPrecondition.fail("a lasso shape was set on \(tool), which is no lasso")
        }
        tool = .lasso(shape)
    }

    /// The text tool, typing with what the palette last typed with.
    package func selectText() {
        guard !isWhiteboard else { return }
        tool = palette.textTool
    }

    /// The tool a whiteboard opens on: the one last in hand, or the pen when
    /// that is one a board has not.
    private static func onBoard(_ tool: EditorTool, _ palette: ToolPalette) -> EditorTool {
        switch tool {
        case .text: palette.tool(for: InkKind.fountain)
        case .ink, .bucket, .erase, .lasso, .tape: tool
        }
    }

    package func setTextStyle(_ style: TextStyle) {
        guard case .text(_, let alignment) = tool else {
            TNPrecondition.fail("a text style was set on \(tool), which has none")
        }
        tool = .text(style, alignment)
    }

    package func setTextAlignment(_ alignment: TextAlignment) {
        guard case .text(let style, _) = tool else {
            TNPrecondition.fail("a text alignment was set on \(tool), which has none")
        }
        tool = .text(style, alignment)
    }

    /// A style picked while typing is what the next text begins in. The text
    /// tool in hand takes it, since it is the palette's own; with a pen in
    /// hand, the pen stays.
    private func textStyleChosen(_ style: TextStyle, _ alignment: TextAlignment) {
        if case .text = tool {
            tool = .text(style, alignment)
        } else {
            palette.rememberTyping(style, alignment)
            binding.apply(environment)
        }
    }

    /// How the text tool types from here on. What is on the page keeps the
    /// way it was typed.
    package func setTextMode(_ mode: TextMode) {
        palette.setTextMode(mode)
        binding.apply(environment)
    }

    package func setWidth(_ width: ToolWidth) {
        let widths = palette.widths
        if let run = tool.widthRun { pickedWidths[run] = width }
        switch tool {
        case .ink(let kind, var preset):
            preset.widthMicrometres = widths.micrometres(width, for: kind)
            preset.line = widths.line(width, for: kind)
            tool = .ink(kind, preset)
        case .erase(let eraser):
            tool = .erase(.sized(eraser.mode, diameter: widths.diameter(width)))
        case .bucket, .lasso, .text, .tape:
            // `takesWidth` says no for these, so reaching here is a view
            // that offered a width the tool cannot take.
            TNPrecondition.fail("a width was set on \(tool), which takes none")
        }
    }

    /// One of the bar's widths for the tool in hand set to another size,
    /// from the popover off it: millimetres for a pen or the highlighter,
    /// page points across for an eraser. The width is that size for every
    /// tool sharing its set, and the tool in hand, sitting on it, takes it.
    package func resize(_ width: ToolWidth, to size: Double) {
        guard let run = tool.widthRun else {
            TNPrecondition.fail("a width was resized on \(tool), which takes none")
        }
        let wasHeld = heldWidth == width
        palette.resize(width, in: run, to: size)
        if wasHeld { setWidth(width) }
    }

    /// One of the bar's widths for the pen or the highlighter in hand drawn
    /// solid, dashed or dotted, from the same popover and by the same rule.
    package func setLine(_ line: LineLook, on width: ToolWidth) {
        guard let run = tool.widthRun else {
            TNPrecondition.fail("a line was set on \(tool), which takes no width")
        }
        let wasHeld = heldWidth == width
        palette.setLine(line, on: width, in: run)
        if wasHeld { setWidth(width) }
    }

    package func setColor(_ color: ToolColor) {
        switch tool {
        case .ink(let kind, var preset):
            preset.color = color
            tool = .ink(kind, preset)
        case .bucket:
            tool = .bucket(color)
        case .tape:
            tool = .tape(color)
        case .erase, .lasso, .text:
            TNPrecondition.fail("a colour was set on \(tool), which has none")
        }
    }

    /// A color to go on with: the tool in hand takes it, text's style too. One
    /// that has none, an eraser or the lasso, gives way to the pen.
    package func hold(_ color: ToolColor) {
        if isLaserOn { setLaser(on: false) }
        if case .text(let style, _) = tool { return setTextStyle(style.with(color: color.rgba)) }
        if tool.color == nil { tool = penTool }
        setColor(color)
    }

    /// The pen gestures that apply to a stroke drawn with the tool in hand.
    /// A gesture is drawn with a pen, so an eraser or a lasso pass is never
    /// examined.
    private var strokeGestures: PenGestures {
        guard case .ink = tool else { return .off }
        return penGestures
    }

    /// An erase that took something goes back to the tool held before, when the
    /// eraser's option says so. A fill the paint bucket was still looking for
    /// as the eraser was taken adds ink, or colors it again, and is no erase.
    private func inkReported(_ before: Ink, _ after: Ink) {
        guard case .erase = tool, palette.eraserOptions.switchesBack else { return }
        let held = Dictionary(after.strokes.map { ($0.id, $0) }) { first, _ in first }, old = Set(before.strokes.map(\.id))
        let new = after.strokes.filter { !old.contains($0.id) }
        let isErase = before.strokes.contains { stroke in
            if let now = held[stroke.id] { return now != stroke }
            return !new.contains { $0.recolored(stroke.pen.color, as: stroke.id) == stroke }
        }
        guard isErase else { return }
        if goesBackToLaser { setLaser(on: true) } else if let previous = previousTool { take(previous) }
    }

    /// The eraser's options, from its menu: the eraser in hand goes down
    /// again under them.
    package func setEraserOptions(_ options: EraserOptions) {
        palette.setEraserOptions(options)
        binding.apply(environment)
    }

    /// A tool a binding or an option names. A kind of the pen is the same
    /// pen with another nib, as it is from the pen's menu.
    func take(_ target: PencilTool) {
        if case .ink(let kind) = target { select(.ink(kind)) } else { tool = palette.tool(for: target) }
    }

    // MARK: The Pencil

    private enum Squeeze: Equatable {
        case binding
        /// The next touch writes with another tool.
        case armed
        case finished
    }

    @ObservationIgnored private var squeeze: Squeeze?
    /// The wheel this squeeze opened.
    @ObservationIgnored private var squeezedWheel: UInt64?

    private var isHoldingPen: Bool {
        if case .ink(let kind, _) = tool { kind.isPen && !isLaserOn } else { false }
    }

    /// A squeeze began, with the tip at `tip` on the canvas if it is in reach.
    /// The runtime is armed with what a touch during it writes with, and a
    /// squeeze that opens the wheel opens it now, to be leaned into.
    package func pencilSqueezeBegan(
        writing: SqueezeTool, effect: PencilEffect, system: SystemPencilAction, at tip: CGPoint?, setup: WheelSetup
    ) {
        guard !isReading, squeeze != .binding, squeeze != .armed else { return }
        if let tool = canvasTool(of: writing), isHoldingPen {
            squeeze = .armed
            _ = binding.surface.setTemporaryTool(tool)
        } else {
            squeeze = .binding
        }
        squeezedWheel = nil
        guard effect.followed(system) == .wheel else { return }
        let opened = wheelsOpened
        openWheel(at: tip, setup)
        if wheelsOpened != opened { squeezedWheel = wheelsOpened }
    }

    package func pencilSqueezeEnded(
        writing: SqueezeTool, effect: PencilEffect, system: SystemPencilAction, at tip: CGPoint?, setup: WheelSetup
    ) {
        let opensWheel = effect.followed(system) == .wheel
        switch squeeze {
        case .armed:
            squeeze = .finished
            let claimed = binding.surface.setTemporaryTool(nil)
            // A live use may have started just as the release arrived.
            guard !claimed, !binding.surface.isStrokeInFlight else { return }
        case .binding:
            squeeze = .finished
        case .finished:
            return
        case nil:
            // UIKit may deliver a discrete ending without a begin. While a
            // pen reserves a squeeze to write with, an unmatched release
            // cannot switch the tool or open a panel over the canvas; the
            // wheel is where the tip is and takes nothing away.
            guard opensWheel || writing == .nothing || !isHoldingPen else { return }
        }
        guard opensWheel else {
            perform(effect, system: system, at: tip, setup: setup)
            return
        }
        guard let squeezed = squeezedWheel else {
            if squeeze == nil {
                openWheel(at: tip, setup)
                binding.surface.letGoOfWheel()
            }
            return
        }
        squeezedWheel = nil
        // Gone already if the tip or a finger touched beside it.
        guard wheel?.serial == squeezed else { return }
        binding.surface.letGoOfWheel()
    }

    package func pencilSqueezeCancelled() {
        squeeze = squeeze == nil ? nil : .finished
        _ = binding.surface.setTemporaryTool(nil)
        if let squeezed = squeezedWheel, wheel?.serial == squeezed { closeWheel() }
        squeezedWheel = nil
    }

    /// A gesture on the Pencil, with the effect its binding names and what
    /// the system's Settings say, read against the tool in hand. Every
    /// outcome goes through an intention the bar uses, so the runtime hears
    /// a tool change, an undo or nothing, and never a gesture. `setup` says how
    /// the wheel is set out, which opens round `tip`.
    package func perform(_ effect: PencilEffect, system: SystemPencilAction, at tip: CGPoint? = nil, setup: WheelSetup) {
        guard !performPresenting(effect.followed(system)) else { return }
        // Each of them is a tool's or an edit's.
        guard !isReading else { return }
        let context = PencilContext(
            inHand: tool,
            width: heldWidth,
            previous: previousTool,
            swatches: barColors,
            system: system
        )
        switch effect.resolve(in: context) {
        case .nothing: return
        case .select(let target): take(target)
        case .color(let color): setColor(color)
        case .width(let width): setWidth(width)
        case .undo: undo()
        case .redo: redo()
        case .panel(let panel):
            panelRequest = PanelRequest(panel: panel, serial: (panelRequest?.serial ?? 0) + 1)
        case .wheel:
            // Nothing holds it, so it stands at once.
            openWheel(at: tip, setup)
            binding.surface.letGoOfWheel()
        }
    }

    // MARK: History

    package func undo() { binding.undoRequested() }
    package func redo() { binding.redoRequested() }

    /// What a tap did that the page may not show, to be said beside it:
    /// two fingers' undo, or paint bucket finding nothing to fill. `serial`
    /// makes the same thing said twice two things to say.
    package struct TapNote: Equatable, Sendable {
        package enum Says: Equatable, Sendable {
            case undid(UndoneEdit)
            case nothingToUndo
            case nothingToFill
            /// What was selected is among the person's elements.
            case savedElement
            /// A flashcard was made, and where it is reviewed.
            case madeCard
            /// What a ruler does, the first time one is out: `place` is the
            /// middle of the canvas, where it lies.
            case linesFollowRuler
        }

        package let says: Says
        /// The box round the fingers or the Pencil, on the canvas's view.
        package let place: CGRect
        package let serial: UInt64
    }

    package private(set) var tapNote: TapNote?
    /// Said once, until there is something to undo again: a finger that finds
    /// nothing twice has been told.
    @ObservationIgnored private var hasSaidNothingToUndo = false

    private func undoTapped(_ edit: UndoneEdit?, by fingers: CGRect) {
        if edit == nil {
            guard !hasSaidNothingToUndo else { return }
            hasSaidNothingToUndo = true
        }
        say(edit.map(TapNote.Says.undid) ?? .nothingToUndo, at: fingers)
    }

    /// The ruler, out or away: the bar's button, the menu bar, its key and
    /// its own menu all come here.
    package func setRuler(out: Bool) {
        guard out != isRulerOut, !isReading || !out else { return }
        isRulerOut = out
        guard out, !Self.hasSaidWhatRulerDoes else { return }
        Self.hasSaidWhatRulerDoes = true
        let clear = canvasHost.view.bounds.inset(by: chromeInsets)
        say(.linesFollowRuler, at: CGRect(x: clear.midX, y: clear.midY, width: 0, height: 0))
    }

    /// Said once while the app is open, by whichever tab has a ruler first.
    private static var hasSaidWhatRulerDoes = false

    func say(_ says: TapNote.Says, at place: CGRect) {
        tapNote = TapNote(says: says, place: place, serial: (tapNote?.serial ?? 0) + 1)
    }

    /// The instrument held before this one, taken up again; nothing before one
    /// has been.
    package func takeLastTool() {
        if isLaserOn {
            putLaserDown()
        } else if goesBackToLaser {
            setLaser(on: true)
        } else if let previousTool {
            take(previousTool)
        }
    }

    package var hasLastTool: Bool { previousTool != nil || isLaserOn || goesBackToLaser }

    package func zoomToFit() { binding.surface.zoomToFit() }

    /// Where the page being read is, or the one being gone to.
    package var shownPageIndex: Int { turningPageIndex ?? currentPageIndex }

    /// The page `step` on from the one being read, or going to, if there is
    /// one.
    package func turn(by step: Int) {
        let next = shownPageIndex + step
        guard notebook.pageIDs.indices.contains(next) else { return }
        _ = scroll(to: notebook.pageIDs[next])
    }

    // MARK: The chrome over the page

    /// How far in from each edge the chrome covers the canvas, as the view
    /// laying it out measured it: the page is fitted inside, and scrolls
    /// under it.
    package func setChromeInsets(_ insets: UIEdgeInsets, toolbar: UIEdgeInsets = .zero) {
        toldInsets = (insets, toolbar)
        placeChrome()
    }

    /// The library's tags are these now.
    package func apply(tags: LibraryTags) {
        guard tags != binding.libraryTags else { return }
        binding.libraryTags = tags
        refreshTags()
    }

    private func refreshTags() {
        let library = binding.libraryTags, tags = notebook.index.tags
        let shown = library.tags(for: tags[notebook.currentPageID])
        if shown != pageTags { pageTags = shown }
        if let card = tagCard, let tag = card.tag, !shown.contains(where: { $0.ids.contains(tag) }) { tagCard = nil }
        // The same on every page, so none is another size as they go by.
        let edge = !isWhiteboard && (!sections.isEmpty || notebook.pageIDs.contains { !library.tags(for: tags[$0]).isEmpty })
        guard edge != hasEdge else { return }
        hasEdge = edge
        placeChrome()
    }

    /// The chrome's insets with the side tabs' column among them, beside a
    /// toolbar parked at that edge: room the page gives only at its fit, as it
    /// gives a toolbar's.
    private func placeChrome() {
        var (insets, toolbar) = toldInsets
        if hasEdge {
            insets.right += SideTabColumn.reserve
            toolbar.right += SideTabColumn.reserve
        }
        chromeInsets = insets
        binding.setChromeInsets(insets, toolbar: toolbar)
    }

    #if DEBUG
    /// The view held past the last page, for the `-TNPull` screenshot.
    package func holdPullForScreenshot(_ points: CGFloat) { binding.surface.holdPull(points) }
    /// The page zoomed to `ratio` times its fit, for the `-TNZoom` screenshot.
    package func zoomForScreenshot(_ ratio: Double) { binding.surface.zoomForScreenshot(ratio) }

    package func turnRulerForScreenshot(to degrees: Int) { binding.surface.turnRulerForScreenshot(to: degrees) }
    #endif

    // MARK: Pages

    /// Where the pages one request makes go, from the page being read. Read
    /// when the request is made: the reader may be elsewhere by the time a
    /// photo has been stored.
    package enum NewPagePlace: Sendable, Hashable, CaseIterable {
        case before, after, last
    }

    package func resolve(_ place: NewPagePlace) -> PagePlace {
        switch place {
        case .before: .before(notebook.currentPageID)
        case .after: .after(notebook.currentPageID)
        case .last: .last
        }
    }

    // A new page, and the reader is taken to it. The four say which paper;
    // `add` below is the one that talks to the notebook.

    /// The Add page panel's one tap: a template at the size of the page
    /// being read, or at `geometry`, the page a saved one's artwork was drawn
    /// for. `artwork` is the bytes of what it prints, when it prints
    /// something this notebook may not hold.
    package func addPage(_ place: NewPagePlace, template: PageTemplate, geometry: PageGeometry? = nil, artwork: Data? = nil) async {
        let place = resolve(place), geometry = geometry ?? newPageGeometry
        guard await hold(artwork, for: template) else { return }
        await add(geometry, .drawn(template), at: place)
    }

    package func addPage(_ place: NewPagePlace, size: PageSize, orientation: PageOrientation, template: PageTemplate, artwork: Data? = nil) async {
        let place = resolve(place)
        guard await hold(artwork, for: template) else { return }
        await add(size.geometry(orientation), .drawn(template), at: place)
    }

    /// Puts what a template prints beside the notebook's other assets. False
    /// when it was refused, and the refusal is in `lastContentError`.
    private func hold(_ artwork: Data?, for template: PageTemplate) async -> Bool {
        guard let artwork, let asset = template.artwork?.asset else { return true }
        return await contentChange { () async throws(FormatFault) in try await notebook.holdArtwork(artwork, as: asset) } != nil
    }

    /// The page being read as a template: its paper, the size it lies upright
    /// at, and what is on it, as the artwork's bytes. A page with nothing on
    /// it but its marks has no artwork. Nil when it was refused, and the
    /// refusal is in `lastContentError`.
    package func currentPageAsTemplate() async -> (paper: PageTemplate, geometry: PageGeometry, artwork: Data?)? {
        let page = notebook.currentPageID, paper = currentTemplate ?? .blank, geometry = newPageGeometry
        return await contentChange(edits: false) { () async throws(FormatFault) in
            (paper: paper, geometry: geometry, artwork: try await notebook.artwork(of: page))
        }
    }

    /// The notebook's own pictures and PDFs, which its pages' papers print.
    package var assets: any AssetReading { notebook.store }

    /// The new page takes another page's asset paper: the chosen width, the
    /// asset's aspect.
    package func addPage(_ place: NewPagePlace, size: PageSize, orientation: PageOrientation, paperFrom page: PageID) async {
        guard let paper = notebook.paper(of: page), paper.isAsset else {
            lastContentError = .invalidWrite("page \(page) has no asset paper to take")
            return
        }
        await add(size.geometry(orientation), .asset(paper), at: resolve(place))
    }

    /// A photo becomes the new page's paper, at the width of the page being
    /// read and the photo's own shape. The photo is stored first, so the
    /// insert that follows only has to measure it.
    /// Several are a page each, in the order they come, and the reader is
    /// taken to the first.
    package func addPages(_ place: NewPagePlace, photos: [Data]) async {
        var place = resolve(place), first: PageID?
        let geometry = newPageGeometry
        for data in photos {
            guard let stored = await contentChange({ () async throws(FormatFault) in try await notebook.storeImageAsset(data) }),
                  let made = await make(geometry, .asset(.image(stored)), at: place)
            else { break }
            first = first ?? made
            place = .after(made)
        }
        if let first { binding.surface.scroll(to: first) }
    }

    /// This page, flattened, becomes the new page's paper: the composite and
    /// the ink rendered to one asset at asset resolution. The source is
    /// untouched — flattening in place would lose it, and the contract says
    /// flatten does not change the source.
    ///
    /// Its own name rather than a fifth `addPage` overload: the others take
    /// the thing the paper comes from, and this one takes nothing, since the
    /// source is always the page the reader is on.
    package func addPageFlatteningCurrentPage(_ place: NewPagePlace, size: PageSize, orientation: PageOrientation) async {
        let place = resolve(place)
        guard let flattened = await contentChange({ () async throws(FormatFault) in try await notebook.flatten(notebook.currentPageID) }) else { return }
        await add(size.geometry(orientation), .asset(.image(flattened)), at: place)
    }

    /// A refused page creates nothing, so there is nothing to take the
    /// reader to. No geometry is a size out of bounds.
    func add(_ geometry: PageGeometry?, _ paper: NewPagePaper, at place: PagePlace) async {
        if let created = await make(geometry, paper, at: place) { binding.surface.scroll(to: created) }
    }

    private func make(_ geometry: PageGeometry?, _ paper: NewPagePaper, at place: PagePlace) async -> PageID? {
        await contentChange { () async throws(FormatFault) -> PageID in
            guard let geometry else { throw Self.sizeOutOfBounds }
            do throws(NewPageRefusal) {
                return try await notebook.addPage(at: place, geometry: geometry, paper: paper)
            } catch {
                throw Self.fault(error)
            }
        }
    }

    /// The sheet refuses a size `geometry(_:)` returns nil for before it
    /// offers to create anything; this is the same refusal, stated for a
    /// caller that got here anyway.
    private static let sizeOutOfBounds = FormatFault.invalidWrite(
        "page size is outside \(PageBounds.description) points")

    /// `lastContentError` is a `FormatFault`, the one channel a refused
    /// content change speaks through, so an append's refusal joins it.
    private static func fault(_ refusal: NewPageRefusal) -> FormatFault {
        switch refusal {
        case .geometryOutOfBounds(let width, let height):
            .invalidWrite("page \(width) x \(height) is outside \(PageBounds.description) points")
        case .assetUnreadable(let asset):
            .invalidWrite("paper asset \(asset.fileName) could not be read")
        case .pageGone(let page):
            .invalidWrite("page \(page), which the new page was to go beside, is gone")
        case .openToRead:
            .invalidWrite("the notebook is open to read only")
        }
    }

    /// A new page after `page`, copying its size and its drawn paper, and
    /// the reader is taken to it.
    package func addPage(after page: PageID) {
        commitTextEditing()
        var created: PageID?
        binding.edit { created = notebook.appendPage(after: page) }
        if let created { binding.surface.scroll(to: created) }
    }

    /// A copy of `page`, straight after it, and the reader is taken to it.
    /// The notebook reads an unloaded source from its files, so a cell in the
    /// navigator can be duplicated without being visited first.
    package func duplicatePage(_ page: PageID) async { await duplicatePages([page]) }

    /// Copies of `pages` together, after the last of them.
    package func duplicatePages(_ pages: Set<PageID>) async {
        guard let created = await contentChange({ () async throws(FormatFault) in try await notebook.duplicatePages(Array(pages)) }) else { return }
        binding.surface.scroll(to: created[0])
    }

    // MARK: Bookmarks

    /// Marks the page, or renames a mark it already has. An empty title is a
    /// mark nobody named; the outline shows that page's number instead.
    ///
    /// Two calls rather than one taking `String?`: an optional there would be
    /// a command argument shaped like a durable value, and removing a mark is
    /// not naming it nothing.
    package func bookmark(_ page: PageID, titled title: String) {
        binding.edit { notebook.bookmark(page, titled: title) }
    }

    package func removeBookmark(_ page: PageID) {
        binding.edit { notebook.removeBookmark(page) }
    }

    /// Pixels for a navigator cell, keyed by the page's content version.
    /// Cancelled with the cell's task; nil while the page is loading or when
    /// it is unreadable.
    package func thumbnail(of page: PageID) async -> CGImage? {
        await notebook.thumbnail(of: page)
    }

    /// `page` goes before `target`, or to the end when `target` is nil. Put
    /// where it already is, nothing changes and nothing is saved.
    package func movePage(_ page: PageID, before target: PageID?) {
        binding.edit { notebook.movePage(page, before: target) }
    }

    package func movePages(_ pages: [PageID], before target: PageID?) {
        binding.edit { notebook.movePages(pages, before: target) }
    }

    /// `page` one place earlier or later: what a drag does, for someone who
    /// can't drag. Whether it can is `canMovePage`.
    package func movePage(_ page: PageID, by step: PageMove) {
        let pages = notebook.pageIDs
        guard canMovePage(page, by: step), let place = pages.firstIndex(of: page) else { return }
        switch step {
        case .earlier: movePage(page, before: pages[place - 1])
        case .later: movePage(page, before: pages.indices.contains(place + 2) ? pages[place + 2] : nil)
        }
    }

    package func canMovePage(_ page: PageID, by step: PageMove) -> Bool {
        !isReading && page != (step == .earlier ? notebook.pageIDs.first : notebook.pageIDs.last)
    }

    package var currentPaper: Paper? { notebook.paper(of: notebook.currentPageID) }

    /// The template of the page being read, or nil for a photo or a PDF
    /// page, which has none to give another page.
    package var currentTemplate: PageTemplate? { currentPaper?.drawn }

    /// Whether the page being read has drawn paper and nothing on it, so it
    /// can take a photo or another size.
    package var isCurrentPageEmpty: Bool { notebook.isEmpty(notebook.currentPageID) }

    /// The pages a new page could take its asset paper from, each with its
    /// place in the notebook, which is what a row is labelled by. A page
    /// whose state is `.unreadable` is omitted: `paper(of:)` reads the index,
    /// so such a row would offer an asset that can only fail.
    package var pagesWithAssetPaper: [(page: PageID, number: Int)] {
        notebook.pageIDs.enumerated().compactMap { position, page -> (page: PageID, number: Int)? in
            guard notebook.paper(of: page)?.isAsset == true else { return nil }
            if let state = notebook.state(of: page), case .unreadable = state { return nil }
            return (page, position + 1)
        }
    }

    /// The page being read as it is shown, which is what another template
    /// is laid upright on.
    package var currentPageGeometry: PageGeometry { notebook.currentRecord.geometry.shown }

    /// The size a page added beside the one being read takes: that page's,
    /// as its paper lies upright.
    package var newPageGeometry: PageGeometry { notebook.currentRecord.geometry.upright }

    /// Whether the paper of the page being read was rotated with it, so its
    /// own template, chosen again, is laid upright and changes the page.
    package var isCurrentPaperRotated: Bool { notebook.currentRecord.rotation != nil }

    /// Another template on the page being read, and on no other; a photo is
    /// `setPaper(photo:)`. A page whose paper is a PDF page or a photo keeps
    /// it, and a page with anything on it keeps its size; the refusal is in
    /// `lastContentError`.
    package func setTemplate(_ template: PageTemplate, artwork: Data? = nil) async {
        guard await hold(artwork, for: template) else { return }
        await setTemplate(template, geometry: currentPageGeometry)
    }

    package func setTemplate(_ template: PageTemplate, size: PageSize, orientation: PageOrientation, artwork: Data? = nil) async {
        guard await hold(artwork, for: template) else { return }
        await setTemplate(template, geometry: size.geometry(orientation))
    }

    private func setTemplate(_ template: PageTemplate, geometry: PageGeometry?) async {
        await contentChange { () async throws(FormatFault) in
            guard let geometry else { throw Self.sizeOutOfBounds }
            do throws(PaperRefusal) {
                try await notebook.setPaper(.drawn(template), size: geometry, on: notebook.currentPageID)
            } catch {
                throw .invalidWrite("paper refused: \(error)")
            }
        }
    }

    /// False for a page this notebook does not hold, which the runtime
    /// would trap on; a link names pages from anywhere.
    @discardableResult
    package func scroll(to page: PageID) -> Bool {
        guard notebook.pageIDs.contains(page) else { return false }
        binding.surface.scroll(to: page)
        return true
    }

    /// Goes to `regions` of `page`, which a search found, and marks them for
    /// a moment. False for a page this notebook does not hold.
    @discardableResult
    package func show(_ regions: [PageRect], on page: PageID) -> Bool {
        guard notebook.pageIDs.contains(page) else { return false }
        let rects = regions.filter(\.isValid).map(\.rect)
        if rects.isEmpty { binding.surface.scroll(to: page) } else { binding.surface.mark(rects, on: page) }
        return true
    }

    // MARK: Content

    /// Every content change's shape: the last refusal clears, an open text
    /// box commits, the notebook acts, and the drain pushes what it did.
    /// Returns what the act made, or nil when it was refused, and the
    /// refusal is in `lastContentError`. A closure handed here spells out
    /// `throws(FormatFault)`, because a literal that does not loses it and
    /// the catch binds `any Error`. One that `edits` is not begun in a
    /// notebook open to read only.
    @discardableResult
    func contentChange<Made>(edits: Bool = true, _ act: () async throws(FormatFault) -> Made) async -> Made? {
        guard !edits || !isReading else { return nil }
        lastContentError = nil
        commitTextEditing()
        var made: Made?
        do { made = try await act() } catch { lastContentError = error }
        binding.drain()
        return made
    }

    /// The person has seen the refusal.
    package func clearContentError() { lastContentError = nil }

    package func importImage(_ data: Data) async { await importImages([data]) }

    /// Onto `page`, the page being read, or where they were dropped.
    package func importImages(_ images: [Data], on page: PageID? = nil, at place: PageSpot? = nil) async {
        await contentChange { () async throws(FormatFault) in
            try await notebook.importImages(images, on: place?.page ?? page ?? notebook.currentPageID, centredOn: place?.point)
        }
    }

    package func imageForBackgroundRemoval(_ request: ImageBackgroundRequest) async throws(FormatFault) -> (ImageLayer, Data) {
        try await notebook.imageForBackgroundRemoval(on: request.page, layer: request.layer)
    }

    package func applyImageBackgroundRemoval(_ heic: Data, original: ImageLayer, request: ImageBackgroundRequest) async throws(FormatFault) {
        guard imageBackgroundRequest?.id == request.id else { throw .invalidWrite("the image preview closed") }
        commitTextEditing()
        try await notebook.applyImageBackgroundRemoval(heic, to: request.layer, on: request.page, original: original)
        binding.drain()
    }

    package func dismissImageBackgroundRemoval() { imageBackgroundRequest = nil }

    /// A photo as the paper of `page`, or of the page being read. The notebook refuses a page that
    /// has ink or layers on it before it stores anything, because asset paper
    /// covers the whole page; the refusal reaches the bar through
    /// `lastContentError` like any other.
    package func setPaper(photo data: Data, on page: PageID? = nil) async {
        await contentChange { () async throws(FormatFault) in try await notebook.importImageAsPaper(data, on: page ?? notebook.currentPageID) }
    }

    /// One new page per PDF page, after the current one unless the request
    /// says where, and the reader is taken to the first of them.
    package func importPDF(_ data: Data, _ place: NewPagePlace = .after) async {
        await importPDF(data, at: resolve(place))
    }

    /// Whether its pages are in.
    @discardableResult
    package func importPDF(_ data: Data, at place: PagePlace) async -> Bool {
        await importPages { () async throws(FormatFault) in try await notebook.importPDF(data, at: place) }
    }

    package func addLink(to target: LinkTarget) async {
        let page = notebook.currentPageID
        let added = await contentChange { () throws(FormatFault) in try notebook.addLink(to: target, on: page, shown: binding.surface.shownPart(of: page)) }
        if let added { binding.surface.selectInserted(.layer(added), on: page) }
    }

    /// An open text box commits before anything is inserted, a page added,
    /// duplicated or deleted, or an export read, so the session's entry
    /// lands before the insert's and an export has what was typed. Called
    /// inside each method rather than by the row that asks, because the
    /// navigator reaches the same methods as the band.
    package func commitTextEditing() {
        finishHandwriting(keeping: true)
        binding.commitTextEditing()
    }

    // MARK: Capture

    /// A scan: one new page per scanned page, after the current one unless
    /// the request says where, and the reader is taken to the first of them.
    /// An empty array is a cancel and makes nothing.
    package func importScan(_ images: [Data], _ place: NewPagePlace = .after) async {
        let place = resolve(place)
        await importPages { () async throws(FormatFault) in try await notebook.importScan(images, at: place) }
    }

    /// An import lands the reader on the first page it made, so it reads
    /// from its beginning rather than from its end the way Add Page leaves
    /// it. A refused import makes nothing, and a scan that stops partway
    /// hands back nothing, so the reader stays where they were while the bar
    /// says what happened; the pages a stopped scan did make are already
    /// in the notebook and pushed by the drain.
    @discardableResult
    private func importPages(_ make: () async throws(FormatFault) -> [PageID]) async -> Bool {
        guard let first = await contentChange(make)?.first else { return false }
        binding.surface.scroll(to: first)
        return true
    }

    // MARK: Export

    // The walk is `EditorExport.swift`. Its state is stored here, because an
    // extension holds none, so the setters are the module's. None of it is
    // on the notebook, whose observed surface is five properties.

    /// What the export sheet is out for, or nil while it is away. Here and
    /// not in the Share panel that asks for it, because the panel has gone by
    /// the time the sheet comes up.
    package internal(set) var exportDraft: ExportDraft?
    /// Non-nil while a walk is under way.
    package internal(set) var exportProgress: ExportProgress?
    /// What the last walk made, until the next begins or `clearExport`.
    /// Pixels and PDF, not ink: nothing here is a second copy of a drawing.
    package internal(set) var exportedFiles: [ExportedFile] = []
    /// Why the last walk made nothing. Not `lastContentError`: it is said
    /// where the export was asked for, not in the banner under the top row.
    package internal(set) var exportRefusal: ExportRefusal?
    @ObservationIgnored var exportTask: Task<Void, Never>?

    // MARK: Durability

    package func flush() async { await notebook.flush() }

    /// The app left the foreground.
    package func endToolUses() {
        pencilSqueezeCancelled()
        binding.endToolUses()
    }

    /// Close: the runtime is torn down and lets go of every page first,
    /// then the notebook runs its final pass. A refused close leaves the
    /// runtime torn down until the close is retried or the notebook
    /// discarded.
    package func close() async -> CloseOutcome {
        dismissImageBackgroundRemoval()
        finishHandwriting(keeping: true)
        dismissCrop()
        let deferred = binding.retireAll()
        // However long the Pencil stays down: that stroke is not in custody
        // until its report arrives, and the torn-down runtime builds nothing
        // while this waits. A use nothing can touch was already ended by the
        // teardown, and a pen's commit is bounded, so only a stroke on screen
        // is waited for. A 10 ms poll, only during a close.
        while !binding.hasRetired(deferred) { try? await Task.sleep(for: .milliseconds(10)) }
        binding.drain()
        return await notebook.close()
    }
}

/// More fonts, asked for from the bar over the keyboard: what the words are
/// in now, and where the answer goes.
package struct FontsAsk {
    package let held: TextFont
    let choose: @MainActor (TextFont) -> Void
    let end: @MainActor () -> Void
}

/// Which way a page goes by one place.
package enum PageMove: Sendable { case earlier, later }
