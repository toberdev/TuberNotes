import Observation
import SwiftUI
import TNAssistant
import TNCore
import TNEditor
import TNFormat
import TNLibrary
import TNModel
import TNNotebook
import TNRender
import TNSync
import UIKit

/// What is the app's, however many windows it has (`Docs/Contract.md`, *Windows*):
/// the library, the settings, the tools, what is recorded, presented, locked and
/// synced, and the background-execution lease. What is a window's is
/// `Workspace`'s, which has this one behind it.
///
/// It holds no window: a window lives as long as its scene does (`WindowScene`),
/// and this knows the ones there are.
@MainActor @Observable
final class AppDesk {
    // MARK: Windows

    private struct Held { weak var window: Workspace? }
    private var held: [Held] = []

    /// Every window, in the order they came.
    var windows: [Workspace] { held.compactMap(\.window) }
    /// The one last come to.
    @ObservationIgnored weak var latest: Workspace?
    /// One no scene has: what the app launched with, for whatever asks before a
    /// window is up, as Siri does, and what the last window to go left. The next
    /// scene takes it.
    @ObservationIgnored private(set) var spare: Workspace?

    /// The app's own, which an intent works on and a scene takes its window from.
    /// A test puts its own here.
    static weak var ofTheApp: AppDesk?

    func add(_ window: Workspace) {
        held.removeAll { $0.window == nil }
        held.append(Held(window: window))
        if latest == nil { latest = window }
        library.locks.come(to: nil, in: window.id)
    }

    func remove(_ window: Workspace) {
        held.removeAll { $0.window == nil || $0.window === window }
        if latest === window { latest = windows.last }
        if sitter === window { sitter = nil }
        lockDesk.closed(window)
    }

    func keepSpare(_ window: Workspace) {
        window.stays()
        spare = window
    }

    /// What a scene that has just come up shows.
    func windowForScene() -> Workspace {
        defer { spare = nil }
        return spare ?? Workspace(app: self)
    }

    /// The window a key, a menu, Siri or a notice is for: the one that has the
    /// keyboard, or the one last come to.
    var front: Workspace? {
        if let scene = UIApplication.shared.sceneWithKeyboard, let window = windows.first(where: { $0.scene === scene }) { return window }
        return latest ?? windows.last
    }

    /// The open notebooks of every window. One is open in one window at a time.
    var tabs: [Workspace.Tab] { windows.flatMap(\.tabs) }
    func window(holding notebook: NotebookID) -> Workspace? { windows.first { $0.tabs.contains { $0.id == notebook } } }
    func editor(of notebook: NotebookID) -> EditorViewModel? { tabs.first { $0.id == notebook }?.editor }

    // MARK: Notebooks off the screen

    /// The open notebooks as they were last in front, the last one first.
    @ObservationIgnored private var recents: [NotebookID] = []
    @ObservationIgnored private var restingSoon: Task<Void, Never>?
    /// How many that are on no screen keep their pages, so that going back to
    /// one is at once: the ones left last.
    static let readyOffScreen = 2
    /// The memory that must be left for any to: a large whiteboard and all it
    /// is drawn with.
    static let roomForReady = 1_500_000_000
    /// Longer than a notebook takes to go home or to give way to another.
    static let restingDelay: Duration = .seconds(2)

    /// Another notebook is in front in some window, or none is.
    func frontsChanged() {
        let open = tabs, fronts = windows.compactMap(\.activeTabID)
        recents = fronts + recents.filter { id in !fronts.contains(id) && open.contains { $0.id == id } }
        for tab in open where fronts.contains(tab.id) { tab.editor.wake() }
        restingSoon?.cancel()
        restingSoon = Task { [weak self] in
            guard (try? await Task.sleep(for: Self.restingDelay)) != nil else { return }
            self?.restOffScreen()
        }
    }

    /// Lets the pages go of every open notebook that is on no screen, but for
    /// `ready` of them. One that is presented is on a screen, and one with
    /// something under way in it stays as it is.
    func restOffScreen(keeping ready: Int? = nil) {
        let ready = ready ?? (MemoryHeadroom.available() < Self.roomForReady ? 0 : Self.readyOffScreen)
        let seen = Set(windows.flatMap { [$0.activeTabID, $0.staged].compactMap(\.self) })
        let kept = Set(recents.lazy.filter { !seen.contains($0) }.prefix(ready))
        for tab in tabs where !seen.contains(tab.id) && !kept.contains(tab.id) && !present.isPresenting(tab.id) && !isAtWork(in: tab.id) {
            tab.editor.rest()
        }
    }

    /// Whether Home is in any window.
    var isHomeShown: Bool { windows.contains { $0.activeTabID == nil } }

    /// What could not be done, in the window it was most likely asked for in.
    /// What a window did itself, it says itself.
    func say(_ words: String) { front?.banner = words }

    /// The open notebook whose tab was picked up last, and the pages, in whichever
    /// window. Set at the lift and never cleared: a drag says so only when it comes
    /// over somewhere it can go.
    @ObservationIgnored var draggedTab: NotebookID?
    @ObservationIgnored var draggedPages: DraggedPages?

    /// How many windows are opening again what they had, which is kept for the
    /// next launch to know while there are any, and whether the last one ended in
    /// the middle of it.
    @ObservationIgnored var restoring = 0
    @ObservationIgnored let windowsStore = PreferenceDefaults<WindowsRecord>(key: "tn.windows", .standard)
    @ObservationIgnored private(set) lazy var mayRestore: Bool = {
        guard windowsStore.load()?.isRestoring == true else { return true }
        windowsStore.save(WindowsRecord())
        return false
    }()

    /// The window that went through a locked notebook's cards last. No other
    /// shows them.
    @ObservationIgnored weak var sitter: Workspace?
    /// Where a notebook is on its way to being opened, by its path.
    @ObservationIgnored var opening: [String: Workspace] = [:]

    let library: Library
    /// How Home lists the library, in every window.
    let homeOptions: HomeOptions

    /// The tool presets, the colour recents, and the last kind, shared by
    /// every tab and kept between launches.
    let palette: ToolPalette
    /// The palettes, and the colors on the toolbar.
    let colors: ColorBook

    /// What a double tap and a squeeze on the Pencil do, shared by every tab
    /// and kept between launches.
    let pencil = PencilBindings(store: PreferenceDefaults<PencilBindingsRecord>(key: "tn.pencil", .standard))

    /// The model asked with and where the Ask pane sits, shared by every tab
    /// and kept between launches.
    let askPreferences = AskPreferences(store: PreferenceDefaults<AskPreferencesRecord>(key: "tn.assistant", .standard))

    /// What every tab's conversation shares: memory, the kept chats, and the
    /// way into the library.
    let ask: AskServices

    /// The library as a search and the assistant read it: one index of the
    /// words on its pages, read once for both.
    let reader: LibraryReader
    /// Reads the pages the search has not, while nobody is writing.
    let readingAhead: ReadAhead
    private let device: DeviceConditions

    /// How the pages are read, for the search. `chooseReading` is the only
    /// way in.
    private(set) var reading = ReadingOptions()
    private let readingStore = PreferenceDefaults<ReadingOptions>(key: "tn.reading", .standard)

    func chooseReading(_ options: ReadingOptions) {
        guard options != reading else { return }
        let languages = reading.readLanguages
        reading = options
        readingStore.save(options)
        readingAhead.options = options
        guard options.readLanguages != languages else { return }
        for tab in tabs { tab.editor.apply(zoomWindow: zoomWindowSetup) }
        Task {
            await reader.read(in: options.readLanguages)
            readingAhead.startOver()
        }
    }

    /// The zoom window goes along a line the way the person's own writing
    /// does: the first language their handwriting is read in says which.
    var zoomWindowSetup: ZoomWindowSetup {
        ZoomWindowSetup(isRightToLeft: reading.readLanguages.first?.characterDirection == .rightToLeft, hand: pencil.hand)
    }

    /// The recording being made, the ones there are, and the one playing.
    let recordings: RecordingDesk

    /// What is presented on another screen.
    let present = PresentDesk()

    /// The person's own cloud: what is connected, and every run to it.
    let cloud: CloudSync

    /// Each provider's API, and what questions go out on: each provider's
    /// key and the ChatGPT sign-in. A DEBUG launch with `-TNAsk` swaps in a
    /// script and a key in memory, and one with `-TNChatGPT` a sign-in in
    /// memory, so a screenshot asks and signs in to no one.
    let providers: [ProviderID: any AssistantProvider]
    let access: AssistantAccess

    /// Who is asked before a locked notebook opens, and when it locks again.
    let lockDesk: LockDesk
    private var shield: SwitcherShield?

    /// Which theme was asked for: the system's own light and dark, or one
    /// preset. `choose` is the only way in, so that writing the preference
    /// cannot be separated from making the choice.
    private(set) var choice: ThemeChoice = .system

    func choose(_ choice: ThemeChoice) {
        self.choice = choice
        themeStore.save(choice)
        resolveTheme()
    }

    /// Whether the system is drawing dark. A window reports it
    /// (`Workspace.sees`); nothing here asks, and only `.system` is affected
    /// by the answer.
    var colourScheme: ColorScheme = .light {
        didSet { resolveTheme() }
    }

    /// The theme every piece of chrome draws from, resolved from the choice
    /// and the hour. The SwiftUI half reads it through the environment; the
    /// canvas is told, through each tab's editor.
    private(set) var theme: Theme = .macaron

    private let themeStore = PreferenceDefaults<ThemeChoice>(key: "tn.theme", .standard)

    private func resolveTheme() {
        theme = choice.resolve(dark: colourScheme == .dark)
        for tab in tabs { tab.editor.apply(theme: theme) }
    }

    /// How the pages are drawn, for the whole app: matching the app, always
    /// light, or always dark. A notebook's own appearance wins over it.
    /// `choosePages` is the only way in, as `choose` is for the theme.
    private(set) var pages: PagesSetting = .matchApp

    func choosePages(_ pages: PagesSetting) {
        self.pages = pages
        pagesStore.save(PagesRecord(setting: pages))
        for tab in tabs { tab.editor.apply(pages: pages) }
    }

    /// A key of its own, not a field on the theme choice: a field joining
    /// the choice would read every saved choice as unreadable once.
    private let pagesStore = PreferenceDefaults<PagesRecord>(key: "tn.pages", .standard)

    private(set) var scrolling: PageScrolling = .builtIn
    private let scrollingStore = PreferenceDefaults<PageScrolling>(key: "tn.scrolling", .standard)

    func chooseScrolling(_ scrolling: PageScrolling) {
        guard self.scrolling != scrolling else { return }
        self.scrolling = scrolling
        scrollingStore.save(scrolling)
        for tab in tabs { tab.editor.apply(scrolling: scrolling) }
    }

    /// Draw and hold, for the whole app: whether a hold at a pen stroke's
    /// end makes it a shape, and how long the hold is, which the
    /// highlighter's hold uses too. `chooseDrawAndHold` is the only way in.
    private(set) var drawAndHold: DrawAndHold = .builtIn

    func chooseDrawAndHold(_ drawAndHold: DrawAndHold) {
        self.drawAndHold = drawAndHold
        drawAndHoldStore.save(drawAndHold)
        for tab in tabs { tab.editor.apply(drawAndHold: drawAndHold) }
    }

    /// A key of its own: it is no tool's preset and no part of the palette,
    /// and a field joining one would read every saved one as unreadable once.
    private let drawAndHoldStore = PreferenceDefaults<DrawAndHold>(key: "tn.drawAndHold", .standard)

    /// Pen gestures, for the whole app: scribble to erase and circle to
    /// select, and the switch over both. `choosePenGestures` is the only way
    /// in.
    private(set) var penGestures: PenGestures = .builtIn

    func choosePenGestures(_ penGestures: PenGestures) {
        self.penGestures = penGestures
        penGesturesStore.save(penGestures)
        for tab in tabs { tab.editor.apply(penGestures: penGestures) }
    }

    /// A key of its own, for draw and hold's reason.
    private let penGesturesStore = PreferenceDefaults<PenGestures>(key: "tn.penGestures", .standard)

    private(set) var lassoOptions = LassoOptions()
    private let lassoStore = PreferenceDefaults<LassoOptions>(key: "tn.lasso", .standard)

    func chooseLassoOptions(_ options: LassoOptions) {
        lassoOptions = options
        lassoStore.save(options)
        for tab in tabs {
            tab.editor.apply(lassoSensitivity: options.sensitivity)
            tab.editor.apply(linesUp: options.linesUp)
            if options.squeezed == .nothing { tab.editor.pencilSqueezeCancelled() }
        }
    }

    /// What fingers do on the page besides moving it. `chooseFingerGestures`
    /// is the only way in.
    private(set) var fingerGestures = FingerGestures()
    private let fingerGesturesStore = PreferenceDefaults<FingerGestures>(key: "tn.fingerGestures", .standard)

    func chooseFingerGestures(_ gestures: FingerGestures) {
        fingerGestures = gestures
        fingerGesturesStore.save(gestures)
        for tab in tabs { tab.editor.apply(fingerTaps: gestures.taps) }
    }

    /// Every gesture as it comes. Which Pencil it is, the writing hand and
    /// what a lasso takes are not gestures.
    func resetGestures() {
        pencil.reset()
        var lasso = lassoOptions
        lasso.squeezed = LassoOptions().squeezed
        chooseLassoOptions(lasso)
        chooseFingerGestures(FingerGestures())
        choosePenGestures(.builtIn)
        chooseDrawAndHold(.builtIn)
    }

    /// How Insert last wrote the date, which is how a plain tap writes it.
    private(set) var dateStamp = DateStamp.dayAndTime
    private let dateStampStore = PreferenceDefaults<DateStampRecord>(key: "tn.dateStamp", .standard)

    func chooseDateStamp(_ stamp: DateStamp) {
        guard stamp != dateStamp else { return }
        dateStamp = stamp
        dateStampStore.save(DateStampRecord(stamp: stamp))
    }

    private let backgroundRemovalStore = PreferenceDefaults<BackgroundRemovalOptions>(key: "tn.backgroundRemoval", .standard)
    private(set) var backgroundRemovalOptions = BackgroundRemovalOptions()

    func chooseBackgroundRemoval(_ options: BackgroundRemovalOptions) {
        guard options.isValid, options != backgroundRemovalOptions else { return }
        backgroundRemovalOptions = options
        backgroundRemovalStore.save(options)
    }

    /// How a board goes out, which its export sheet opens on.
    private(set) var boardExport = BoardExportRecord()
    private let boardExportStore = PreferenceDefaults<BoardExportRecord>(key: "tn.export", .standard)

    func chooseBoardExport(_ style: BoardExportStyle) {
        boardExport.style = style
        boardExportStore.save(boardExport)
    }

    /// The templates last put on a page, which Add page offers.
    private(set) var recentTemplates = RecentTemplates()
    private let templatesStore = PreferenceDefaults<RecentTemplates>(key: "tn.templates", .standard)

    func adopt(_ templates: RecentTemplates) {
        recentTemplates = templates
        templatesStore.save(templates)
    }

    func used(_ template: PageTemplate) {
        recentTemplates.use(template)
        templatesStore.save(recentTemplates)
    }

    /// The library's tags. Every open notebook calls its own by them.
    @ObservationIgnored private(set) lazy var tags = {
        let shelf = TagShelf(store: library.store)
        shelf.onChange = { [weak self] tags in
            for tab in self?.tabs ?? [] { tab.editor.apply(tags: tags) }
        }
        return shelf
    }()

    /// The keys of the tags no page has that may be shown.
    var tagsBehindLocks: Set<String> = []

    /// The library's tasks, for Home.
    @ObservationIgnored private(set) lazy var tasks = homeTasks()

    private func homeTasks() -> HomeTasks {
        let space = library.store.space
        return HomeTasks(
            reader: reader, hadAny: { await space.hadTasks }, remember: { try? await space.setHadTasks($0) },
            perform: { [weak self] task, isDone in await self?.tick(task, isDone) ?? .notNow }
        )
    }

    /// The templates the person saved, for every picker.
    @ObservationIgnored private(set) lazy var templates = TemplateShelf(store: library.store)

    /// The person's flashcards, a deck for each notebook that has some.
    let cards: CardDesk
    /// Reminds them to review, once they ask it to.
    let reminder: StudyReminder

    @ObservationIgnored private lazy var cardWriter = CardWriter(providers: providers, access: access)

    /// The iPad's own calendars, for a planner's pages.
    let calendars: CalendarDesk

    /// What the app's widgets show, and what is ticked on them.
    let widgets: WidgetDesk
    let spotlight = SpotlightDesk()

    /// What the person saved to use again, for the panel.
    @ObservationIgnored private(set) lazy var elements = ElementShelf(store: library.store)

    /// What Add page offers first. One that prints something is offered only
    /// while the library still has what it prints, or the page being read does.
    func offeredTemplates(after current: PageTemplate?, count: Int) -> [PageTemplate] {
        var recents = recentTemplates
        for template in recentTemplates.templates where template.artwork != nil && !templates.holds(artworkOf: template) {
            recents.replace(template, with: nil)
        }
        return recents.offered(after: current, saved: templates.templates.map(\.paper), count: count)
    }

    /// Saves a draft, or changes the template it is of. Nil when it was
    /// refused, and the refusal is the shelf's.
    func keep(_ draft: TemplateDraft) async -> SavedTemplate? {
        guard let original = draft.original else {
            return await templates.save(draft.paper, named: draft.name, size: draft.size, asset: draft.asset)
        }
        if draft.name != original.name {
            await templates.rename(original, to: draft.name)
            if templates.refusal != nil { return nil }
        }
        if draft.paper != original.paper {
            await templates.change(original, to: draft.paper)
            if templates.refusal != nil { return nil }
            replaceRecent(original.paper, with: draft.paper)
        }
        return templates.templates.first { $0.id == original.id }
    }

    func deleteTemplate(_ template: SavedTemplate) async {
        await templates.delete(template)
        // Its twin prints the same and is still here to be offered.
        if templates.refusal == nil, templates.holding(template.paper) == nil { replaceRecent(template.paper, with: nil) }
    }

    private func replaceRecent(_ old: PageTemplate, with new: PageTemplate?) {
        recentTemplates.replace(old, with: new)
        templatesStore.save(recentTemplates)
    }

    /// `-TNPages matchApp|light|dark` opens on a setting, for a screenshot,
    /// and is not saved, as `-TNTheme` is not. A value that is none of the
    /// three is logged and ignored; a saved one that does not decode is the
    /// built-in, pages that match the app.
    static func launchPages(_ arguments: [String], _ store: PreferenceDefaults<PagesRecord>) -> PagesSetting {
        if let index = arguments.firstIndex(of: "-TNPages"), index + 1 < arguments.count {
            let value = arguments[index + 1]
            if let pages = PagesSetting(rawValue: value) { return pages }
            TNLog.event(.lifecycle, "-TNPages names no setting: \(value)")
        }
        return store.load()?.setting ?? .matchApp
    }

    /// `-TNTheme <id>` opens on a theme, so a screenshot of one needs no
    /// taps to reach it. It takes a preset's id or `system`, not the name the
    /// picker shows: the id is what the preference saves, and a name is free
    /// to change. It is not saved: a run that exists to be photographed must
    /// not leave the machine holding a theme nobody chose.
    ///
    /// An id no preset has, or a flag read as one, is logged, and the launch
    /// goes on as if the argument were absent. The argument is outside data,
    /// as the preference beside it is, and an app that traps on a typo in
    /// one shows nothing to photograph.
    ///
    /// A saved preset this build has no row for is a preference it cannot
    /// read, so it opens on the system's own light and dark, as unreadable
    /// bytes do: a build that ships fewer themes than the one that wrote the
    /// choice draws rather than traps.
    static func launchChoice(_ arguments: [String], _ store: PreferenceDefaults<ThemeChoice>) -> ThemeChoice {
        if let index = arguments.firstIndex(of: "-TNTheme"), index + 1 < arguments.count {
            let value = arguments[index + 1]
            if value == "system" { return .system }
            if let preset = Theme.preset(ThemeID(rawValue: value)) { return .preset(preset.id) }
            TNLog.event(.lifecycle, "-TNTheme names no theme: \(value)")
        }
        let saved = store.load()
        if case .preset(let id) = saved, Theme.preset(id) == nil { return .system }
        return saved ?? .system
    }

    /// How the editor's chrome is laid out and what its top row does with
    /// more notebooks than fit, as the person chose it. `arrangeEditor` is
    /// the only way in, so that writing the preference cannot be separated
    /// from making the choice.
    private(set) var savedEditorChrome: EditorChromeOptions = .builtIn

    private let editorChromeStore = PreferenceDefaults<EditorChromeOptions>(key: "tn.editorChrome", .standard)

    func arrangeEditor(_ options: EditorChromeOptions) {
        savedEditorChrome = options
        editorChromeStore.save(options)
    }

    /// What the editor draws: the choice, with `-TNEditorLayout` and
    /// `-TNTabOverflow` over it, which are shown and never saved.
    var editorChrome: EditorChromeOptions {
        var shown = savedEditorChrome
        if let layout = LaunchScene.current.editorLayout { shown.layout = layout }
        if let overflow = LaunchScene.current.tabOverflow { shown.tabOverflow = overflow }
        return shown
    }

    /// How the person arranged the editor's chrome, in each layout: which
    /// controls are in which place, in what order, and which are left out.
    /// `arrange` is the only way in, so a drop cannot be separated from its
    /// write. A record this build cannot read, or one placing a control
    /// twice, in a place its layout lacks, or the top row's Home in the
    /// tray, is the built-in; one short of a control puts it where the
    /// built-in does (`Docs/Contract.md`, *The chrome is the person's to
    /// arrange*).
    private(set) var savedArrangement: EditorArrangement = .builtIn

    /// A key of its own, not a field on the chrome's record: a field joining
    /// it would read every saved layout choice as unreadable once.
    private let arrangementStore = PreferenceDefaults<EditorArrangement>(key: "tn.editorArrangement", .standard)

    /// One layout's controls as the person placed them, written whole.
    func arrange(_ placement: ChromePlacement, in layout: EditorLayout) {
        var next = savedArrangement
        next[layout] = placement
        TNPrecondition.require(next.isValid, "an arrangement this build cannot draw: \(placement)")
        guard next != savedArrangement else { return }
        savedArrangement = next
        arrangementStore.save(next)
    }

    /// Every layout's controls at once, as a backup kept them.
    func adopt(_ arrangement: EditorArrangement) {
        let next = Self.readable(arrangement)
        guard next != savedArrangement else { return }
        savedArrangement = next
        arrangementStore.save(next)
    }

    /// What the editor draws: the arrangement, or under `-TNArranged` the
    /// one with undo and redo at the leading end, and under `-TNRuler` and
    /// `-TNZoomWindow` the one with the ruler or the zoom window, which are
    /// shown and never saved.
    var arrangement: EditorArrangement {
        let scene = LaunchScene.current
        if scene.arranged { return .historyLeading }
        return (scene.ruler != nil ? .ruler : scene.zoomWindow ? .zoomWindow : scene.placed).map(EditorArrangement.placing) ?? savedArrangement
    }

    static func readable(_ saved: EditorArrangement?) -> EditorArrangement {
        guard let saved, saved.isValid else { return .builtIn }
        return saved.placingEveryItem
    }

    /// The fonts the app holds, and the way to more.
    let fonts: FontShelf

    /// A link resolved before the index is built refuses with "still loading"
    /// rather than guessing.
    private(set) var identitiesReady = false

    // MARK: Coming and going

    /// One pass over the notebooks of the windows that were left, and another
    /// when it ends, should one have been left meanwhile. `.inactive` starts it,
    /// and a cancelled touch's late commit can land after that pass captured its
    /// pages.
    @ObservationIgnored private var leaseFlush: Task<Void, Never>?
    /// The windows it is owed, the last one left first.
    @ObservationIgnored private var left: [Workspace] = []
    @ObservationIgnored private var memoryWarnings: (any NSObjectProtocol)?
    /// The system's memory pressure, warning, critical and back to normal,
    /// which the open notebooks' page caches follow.
    @ObservationIgnored private var memoryPressure: (any DispatchSourceMemoryPressure)?

    /// Where the library is, a test's its own.
    static var base: URL {
        let base = LibraryStore.defaultBase()
        guard let testLibrary = LaunchScene.current.testLibrary else { return base }
        return base.deletingLastPathComponent().appendingPathComponent("TuberNotes-Tests-\(testLibrary.uuidString)", isDirectory: true)
    }
    /// Nil for a library a newer build wrote, which is left as it is and said
    /// (`NewerLibraryView`).
    static func opened(at base: URL = base) -> AppDesk? {
        do {
            return AppDesk(store: try LibraryStore(base: base))
        } catch .format(.space(.version)) {
            return nil
        } catch {
            // Application Support is not optional. A library that cannot make
            // its own directories has no state to preserve and no surface to
            // refuse from, so this fails loud rather than running blind.
            TNPrecondition.fail("the library store could not be created: \(error)")
        }
    }

    convenience init() {
        guard let store = try? LibraryStore(base: Self.base) else { TNPrecondition.fail("the library store could not be created") }
        self.init(store: store)
    }

    /// The way from what is made first to the windows, which are not there yet.
    @MainActor
    private final class Way { weak var app: AppDesk? }

    private init(store: LibraryStore) {
        let base = store.base, testLibrary = LaunchScene.current.testLibrary
        let palette = ToolPalette(store: PreferenceDefaults<ToolPaletteRecord>(key: "tn.toolPalette", testLibrary: testLibrary))
        self.palette = palette
        let colorStore = PreferenceDefaults<ColorRecord>(key: "tn.colors", testLibrary: testLibrary)
        colors = ColorBook(store: colorStore, carrying: palette.carried, choice: Self.launchChoice(LaunchHooks.arguments, themeStore))
        // Among the app's caches; a test's library keeps its own beside it.
        let covers = CoverStore(folder: testLibrary == nil ? URL.cachesDirectory.appending(path: "Covers", directoryHint: .isDirectory) : base.appending(path: "Covers", directoryHint: .isDirectory))
        library = Library(store: store, coverFiles: covers, richText: { RichText.read($0, scale: $1) }, richTextWriter: { RichText.write($0, appearance: $1, scale: $2) })
        ExportFile.clear()
        homeOptions = HomeOptions(store: PreferenceDefaults<LibraryViewOptions>(key: "tn.libraryView", .standard))
        (providers, access) = Self.assistant()
        let way = Way(), device = DeviceConditions()
        let options = readingStore.load() ?? ReadingOptions()
        reader = LibraryReader(library: library, languages: options.readLanguages) { way.app?.editor(of: $0) }
        readingAhead = ReadAhead(reader: reader, options: options, conditions: { device.now }, editors: { way.app?.windows.compactMap { $0.activeTab?.editor } ?? [] })
        self.device = device
        ask = AskServices(
            preferences: askPreferences, archive: SpaceArchive(store: library.store.space),
            reader: reader, providers: providers, access: access,
            transport: URLSessionTransport()
        )
        ask.history.mayShow = { [locks = library.locks] in locks.mayShow($0) }
        cloud = CloudSync(library: library, isTest: testLibrary != nil)
        fonts = .ofTheApp(testDirectory: testLibrary == nil ? nil : base.appending(path: "Fonts", directoryHint: .isDirectory))
        recordings = RecordingDesk(space: library.store.space)
        let cards = CardDesk(store: library.store, locks: library.locks)
        self.cards = cards
        lockDesk = LockDesk(locks: library.locks, owner: Self.owner)
        reminder = StudyReminder(sends: testLibrary == nil) { cards.forecast(days: ReminderNotice.days).map(\.count) } open: { way.app?.front?.openReview() }
        calendars = CalendarDesk(source: Self.calendarSource, kept: PreferenceDefaults<CalendarChoice>(key: "tn.calendars", .standard))
        widgets = WidgetDesk(store: LaunchScene.current.leavesWidgets ? .shared : nil)
        way.app = self
        widgets.app = self
        spotlight.app = self
        readingAhead.follow = { [weak self, spotlight, unowned readingAhead] places, read, resting in
            // Home first: it is what is on the screen.
            if places.count > 1 { try await self?.drawCoversAhead(resting: resting) }
            try await spotlight.follow(places, readPages: read, reads: readingAhead.reads, resting: resting)
        }
        library.covers.keepsWhatItDraws = false
        library.onMove = { [weak self] moved in self?.windows.forEach { $0.follow(moved) } }
        lockDesk.app = self
        present.app = self
        library.locks.onChange { [weak self] in self?.locksChanged($0) }
        library.locks.onOpening { [weak self] in self?.locksOpened($0) }
        cards.onSit = { [weak self] in self?.windows.forEach { $0.cameToFront() } }
        // Assigned here rather than in its declaration so the launch
        // argument and the preference are read through the one store this
        // object owns.
        choice = Self.launchChoice(LaunchHooks.arguments, themeStore)
        pages = Self.launchPages(LaunchHooks.arguments, pagesStore)
        scrolling = scrollingStore.load() ?? .builtIn
        drawAndHold = drawAndHoldStore.load() ?? .builtIn
        penGestures = penGesturesStore.load() ?? .builtIn
        lassoOptions = lassoStore.load() ?? LassoOptions()
        boardExport = boardExportStore.load() ?? BoardExportRecord()
        fingerGestures = fingerGesturesStore.load() ?? FingerGestures()
        dateStamp = dateStampStore.load()?.stamp ?? .dayAndTime
        recentTemplates = templatesStore.load() ?? RecentTemplates()
        reading = options
        resolveTheme()
        savedEditorChrome = editorChromeStore.load() ?? .builtIn
        if let options = backgroundRemovalStore.load(), options.isValid { backgroundRemovalOptions = options }
        savedArrangement = Self.readable(arrangementStore.load())
        Task { await self.refreshIdentities() }
        Task { [ask] in await ask.load() }
        cloud.app = self
        shield = SwitcherShield { [weak self] in self?.hidesInSwitcher($0) ?? false } isAsking: { [lockDesk] in lockDesk.isAsking } theme: { [weak self] in self?.theme ?? .macaron }
        cards.onChange = { [reminder] in reminder.plan() }
        if let model = LaunchScene.current.pencil { pencil.choose(model) }
        pencil.onChange = { [weak self] in
            guard let self else { return }
            for tab in tabs {
                tab.editor.apply(tipHolds: pencil.effect(for: .holdStill) != .nothing)
                tab.editor.apply(zoomWindow: zoomWindowSetup)
            }
        }
        colors.onChange = { [weak self] in
            guard let self else { return }
            for tab in tabs { tab.editor.colorsChanged() }
        }
        // Registered as the app opens; a page drawn before then is drawn
        // again.
        fonts.onChange = { [weak self] in self?.fontsChanged() }
        fonts.say = { [weak self] in self?.say($0) }
        Task { [fonts, library] in
            await fonts.load()
            library.covers.keepsWhatItDraws = true
        }
        readingAhead.start()
        Task { [weak self] in if await self?.whenReady() == true { self?.finishDeleting() } }
        recordings.say = { [weak self] in self?.say($0) }
        // The renderer caches declare "on memory pressure from the app" as an
        // evictor; this is the one place that keeps the promise.
        memoryWarnings = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.restOffScreen(keeping: 0)
                self?.purgeRenderers()
                self?.library.purge()
                self?.fonts.purge()
                self?.tasks.purge()
                if let reader = self?.reader { Task { await reader.purge() } }
            }
        }
        let pressure = DispatchSource.makeMemoryPressureSource(eventMask: [.normal, .warning, .critical], queue: .main)
        pressure.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                guard let self, let event = self.memoryPressure?.data else { return }
                let level: MemoryPressure = event.contains(.critical) ? .critical : event.contains(.warning) ? .warning : .normal
                if level != .normal { self.restOffScreen(keeping: 0) }
                for tab in self.tabs { tab.editor.memoryPressure(level) }
            }
        }
        pressure.activate()
        memoryPressure = pressure
    }

    isolated deinit {
        if let memoryWarnings { NotificationCenter.default.removeObserver(memoryWarnings) }
        memoryPressure?.cancel()
    }

    /// The app's own, and no other, a test's among them, has Spotlight, is the
    /// one Siri asks, and starts with a window before there is a scene for one.
    func reachOutside() {
        Self.ofTheApp = self
        if LaunchScene.current.testLibrary == nil || LaunchScene.current.spotlight { spotlight.start() }
        let first = Workspace(app: self)
        spare = first
        #if DEBUG
        first.stageLaunch()
        #endif
    }

    /// Waits until the library has been gone through once, as it is on launch.
    /// False when that doesn't come to pass.
    func whenReady() async -> Bool {
        for _ in 0..<400 where !identitiesReady { try? await Task.sleep(for: .milliseconds(50)) }
        return identitiesReady
    }

    /// The lists of Home in every window, or in every other than `window`, once
    /// the library changed.
    func reloadLists(but window: Workspace? = nil) async {
        for one in windows where one !== window { await one.browser.catchUp() }
    }

    // MARK: The library

    /// What was deleted for good leaves this iPad, after it left the trash: a
    /// big import takes seconds. What a closed app left of it goes as the next
    /// one opens.
    func finishDeleting() {
        Task(priority: .utility) { [library] in
            let lease = Lease("TuberNotes trash")
            do { try await library.store.finishDeleting() } catch { TNLog.event(.library, "what was deleted is still here: \(error)") }
            lease.end()
        }
    }

    /// Fonts came or went: every picture with words in it may be of another
    /// font now.
    private func fontsChanged() {
        // As the app opens they are only registered again, and what is kept was
        // drawn with them.
        if library.covers.keepsWhatItDraws { library.covers.forgetAll() } else { library.purge() }
        for tab in tabs { tab.editor.apply(fonts: fonts.families) }
    }

    /// The covers nobody has seen yet, the notebooks changed last first, while
    /// every window is on Home and nothing is asked of it.
    private func drawCoversAhead(resting: ReadAhead.Rest) async throws {
        func isHome() -> Bool { !windows.isEmpty && windows.allSatisfy { $0.activeTab == nil } }
        guard isHome(), let recent = windows.compactMap(\.browser.glance).first?.overview.recent else { return }
        try await library.covers.drawAhead(recent, setting: pages, themeIsDark: theme.invertsMix) {
            try await resting()
            guard isHome() else { throw CancellationError() }
        }
    }

    /// Every open notebook's renderer drops what it can rebuild: decoded
    /// assets and thumbnails. Ink and pages are untouched; the library's
    /// covers go the same way, next door.
    private func purgeRenderers() {
        for tab in tabs { tab.editor.purgeCaches() }
    }

    func refreshIdentities() async {
        do {
            try await library.refreshIdentities()
            identitiesReady = true
            spotlight.sweep()
            namesChanged()
        } catch {
            say("Couldn't read your library: \(error)")
        }
        await tags.reload()
        await findTagsBehindLocks()
        // The list is read again as Home comes up, and not under a pen.
        if isHomeShown, !tabs.contains(where: \.editor.isUnderHand) { tasks.reload() }
    }

    /// The library after changes came in: the lists, the paths a link
    /// resolves by, and the open tabs, which follow their notebooks to a new
    /// name or folder.
    func libraryMerged() async {
        await refreshIdentities()
        library.followMoves()
        await reloadLists()
        await templates.reload()
        await elements.reload()
        await cards.reload()
    }

    /// The iPad's calendars, or a script's for a screenshot of them.
    static var calendarSource: any CalendarSource {
        #if DEBUG
        if let shot = LaunchScene.current.calendar { return ScriptedCalendars(shot.access) }
        #endif
        return SystemCalendars()
    }

    /// Whether an assistant is connected, to make cards.
    var canWriteCards: Bool { cardWriter.model(preferring: askPreferences.model) != nil }

    /// Why no cards came, in words for the person.
    struct CardsRefusal: Error, Equatable {
        let words: String
    }

    /// What the assistant makes of one page, which is sent to it as a picture
    /// with the words read off it.
    func writeCards(fromPage number: Int, of notebook: NotebookID) async -> Result<[WrittenCard], CardsRefusal> {
        guard let model = cardWriter.model(preferring: askPreferences.model) else { return .failure(CardsRefusal(words: "No assistant is connected.")) }
        guard let picture = await reader.picture(of: notebook, page: number, region: nil, in: model.provider.imageLimits, for: notebook) else {
            return .failure(CardsRefusal(words: "Page \(number) couldn't be read."))
        }
        let words = (try? await reader.text(of: notebook, pages: number...number, for: notebook))?.first?.lines.map(\.text).joined(separator: "\n") ?? ""
        do {
            return .success(try await cardWriter.cards(
                from: AskImage(png: picture.png, width: picture.width, height: picture.height, title: "page \(number)"), reading: words, by: model
            ))
        } catch {
            return .failure(CardsRefusal(words: error.words(from: model.provider)))
        }
    }

    /// Page `number` of `notebook`, for the sheet that chooses one.
    func pagePicture(_ number: Int, of notebook: NotebookID) async -> Data? {
        await reader.picture(of: notebook, page: number, region: nil, in: ProviderID.claude.imageLimits, for: notebook)?.png
    }

    /// Ticks a task on its page, for the list of them all: in the notebook if
    /// it is open, and in one opened for it and closed again if it is not. What
    /// can't be ticked is said.
    private func tick(_ task: HomeTask, _ isDone: Bool) async -> TickOutcome {
        let document = task.place.id
        // It locked as the list was being ticked.
        guard library.locks.mayShow(document) else { return .notNow }
        func refuse(_ isReading: Bool) -> TickOutcome {
            say(isReading ? "\(task.place.name) is open to read only, so its tasks can't be ticked." : "That task is no longer in \(task.place.name).")
            return .refused
        }
        func tick(in editor: EditorViewModel) async -> TickOutcome {
            if await editor.tick(task.task, isDone) { return .made }
            // Under a pen that is down it waits.
            return editor.isUnderHand && !editor.isReading ? .notNow : refuse(editor.isReading)
        }
        if let editor = editor(of: document) { return await tick(in: editor) }
        guard case .live(let path) = library.identities.resolve(document) else { return refuse(false) }
        switch await library.checkout(path) {
        case .alreadyOpen:
            // Opened by hand meanwhile.
            guard let editor = editor(of: document) else { return refuse(false) }
            return await tick(in: editor)
        case .failed(let error):
            say("Can't open \(task.place.name): \(error.description)")
            return .notNow
        case .opened(let notebook):
            let isReading = notebook.isReading
            let ticked = await notebook.tick(task.task.id, isDone, on: task.task.page)
            guard case .clean = await notebook.close() else {
                await library.discard(library.path(of: document) ?? path)
                say("\(task.place.name) couldn't be saved, so the task isn't ticked.")
                return .notNow
            }
            library.release(library.path(of: document) ?? path)
            cloud.notebookClosed()
            return ticked ? .made : refuse(isReading)
        }
    }
    // MARK: The assistant

    func hasKey(for provider: ProviderID) -> Bool { access.hasKey(for: provider) }

    /// Whether `provider`'s models can be asked: on a key, or for OpenAI's
    /// on the ChatGPT plan.
    func canAsk(_ provider: ProviderID) -> Bool { access.canAsk(provider) }

    /// Keeps `key` in the keychain for `provider`, its ends trimmed. A key
    /// the keychain would not take says so in a banner.
    func saveKey(_ key: String, for provider: ProviderID) {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        do {
            try access.save(trimmed, for: provider)
        } catch {
            say("Couldn't keep the \(provider.name) key in the keychain.")
        }
    }

    func removeKey(for provider: ProviderID) {
        access.removeKey(for: provider)
    }

    /// Opens ChatGPT's sign-in page over the app; what comes of it shows in
    /// Settings' ChatGPT row.
    func continueWithChatGPT(_ choice: ChatGPTPlan.Choice) {
        guard let plan = access.chatGPT else { return }
        let page = WebSignInPage()
        Task { await plan.signIn(on: page, choice) }
    }

    func signOutOfChatGPT() {
        guard let plan = access.chatGPT else { return }
        Task { await plan.signOut() }
    }

    /// The model `session` asks with next, and the one every new tab opens on.
    func choose(_ model: AskModel, for session: AskSession) {
        session.model = model
        askPreferences.model = model
        session.effort = askPreferences.effort
    }

    /// How hard `session` thinks next, and every new tab.
    func choose(_ effort: AskEffort, for session: AskSession) {
        session.effort = session.model.effort(upTo: effort)
        askPreferences.effort = effort
    }

    /// Settings' choice of model: the one every open tab asks with next,
    /// and every new tab opens on.
    func chooseModel(_ model: AskModel) {
        askPreferences.model = model
        for tab in tabs {
            tab.ask.session.model = model
            tab.ask.session.effort = askPreferences.effort
        }
    }

    /// How hard to think, the same way.
    func chooseEffort(_ effort: AskEffort) {
        askPreferences.effort = effort
        for tab in tabs { tab.ask.session.effort = tab.ask.session.model.effort(upTo: effort) }
    }
    // MARK: The lease

    /// Whether any window is in front, or any is on the screen.
    var phase: ScenePhase {
        let phases = Set(windows.map(\.phase))
        return phases.contains(.active) ? .active : phases.contains(.inactive) ? .inactive : .background
    }

    /// A window came or went, told by it once it is as it says. `before` is what
    /// the app was with it as it was.
    func phaseChanged(in window: Workspace, from before: ScenePhase) {
        let phase = phase
        device.isActive = phase == .active
        if phase == .active, before != .active {
            cloud.cameForward()
            widgets.came()
        }
        guard window.phase != .active else {
            latest = window
            return
        }
        // Closed by the system from here on, it did not end by what it opened.
        if phase == .background, restoring > 0 { windowsStore.save(WindowsRecord()) }
        left.removeAll { $0 === window }
        left.insert(window, at: 0)
        guard leaseFlush == nil else { return }
        leaseFlush = Task {
            while !self.left.isEmpty {
                let windows = self.left
                self.left = []
                await self.flushUnderLease(windows)
                if !self.left.isEmpty { TNLog.event(.lifecycle, "lease flush ran again") }
            }
            self.leaseFlush = nil
            if self.phase == .background {
                self.widgets.left()
                self.cloud.wentBack()
            }
        }
    }

    /// The lease outlives the write. Every notebook open in a window that was
    /// left runs one forced pass, the one in front first, and the lease ends when
    /// no write is outstanding. An expired lease is only logged: a save is one
    /// transaction, so a pass cut short leaves the space at its last committed
    /// save.
    private func flushUnderLease(_ windows: [Workspace]) async {
        guard windows.contains(where: { !$0.tabs.isEmpty }) else { return }
        let lease = Lease("TuberNotes save")
        for window in windows {
            for editor in window.orderedEditors {
                // Background is every scene of the window's gone from the
                // screen. Then each notebook's page cache empties after its
                // pass, inside the lease, before the app is suspended.
                if window.phase == .background { await editor.enteredBackground() } else { await editor.flush() }
            }
        }
        if phase == .background { restOffScreen(keeping: 0) }
        lease.end()
    }
}

/// A background-execution lease that survives being ended twice: once by the
/// flush finishing, once by the system expiring it.
@MainActor final class Lease {
    private var identifier: UIBackgroundTaskIdentifier = .invalid

    init(_ name: String) {
        identifier = UIApplication.shared.beginBackgroundTask(withName: name) {
            MainActor.assumeIsolated {
                TNLog.event(.lifecycle, "background lease expired with writes outstanding")
                self.end()
            }
        }
    }

    func end() {
        guard identifier != .invalid else { return }
        UIApplication.shared.endBackgroundTask(identifier)
        identifier = .invalid
    }
}
