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

/// What is one window's: its open notebooks and which is in front, where Home is,
/// what is out beside the page, and what it has to say. What is the app's,
/// whichever window it is asked for in, is `AppDesk`'s. Views render its
/// snapshots and send it intentions; nothing else in the app target holds a
/// `Notebook`.
///
/// A notebook is open in one window at a time (`Docs/Contract.md`, *Windows*).
@MainActor @Observable
final class Workspace: Identifiable {
    let id = UUID()
    /// What is the app's (`WorkspaceApp.swift` names it here).
    let app: AppDesk

    /// One open notebook. The tab is identified by the notebook's identity,
    /// which is what the checkout ledger and a link both speak in.
    struct Tab: Identifiable {
        let id: NotebookID
        let path: String
        let name: String
        let editor: EditorViewModel
        /// The tab's conversation, dropped with the tab.
        let ask: AskTab
        /// The window it is in, for what the notebook asks of one.
        let seat: TabSeat
    }

    /// The scene it is shown in, and nil before there is one and once it is gone.
    @ObservationIgnored weak var scene: UIWindowScene?
    /// Its scene's phase as last told: in the background, it is not on the
    /// screen, though another window may be.
    private(set) var phase: ScenePhase = .active
    /// Saving and closing what it has open, its scene gone for good.
    @ObservationIgnored var leaving: Task<Void, Never>?
    /// Its scene has gone, so nothing more is opened in it. One that is kept for
    /// the next scene is not gone (`AppDesk.keepSpare`).
    @ObservationIgnored var isGone = false
    /// Whether what it has open is kept with its scene, to be there again after
    /// a restart.
    @ObservationIgnored var isRemembering = false

    /// The browser's place, options and selection, built here because the
    /// library it reads is built here.
    let browser: LibraryBrowser

    /// Whether the Ask pane is out, for every tab in the window. In memory,
    /// as the seat's flag is.
    var isAskOpen = LaunchScene.current.ask != nil

    /// Where the pane sits: the preference, unless a `-TNAsk` shot placed it
    /// without saving, until the person places it themselves.
    var askPlacement: AskPlacement { askPlacementShot ?? askPreferences.placement }
    private var askPlacementShot: AskPlacement? = LaunchScene.current.ask.map { $0 == .docked ? .docked : .floating }

    func placeAsk(_ placement: AskPlacement) {
        askPlacementShot = nil
        askPreferences.placement = placement
    }

    /// Where the floating pane stands in the room it may stand in: (0, 0)
    /// is its top-leading corner, (1, 1) its bottom-trailing. In memory, as
    /// the toolbar's slot is, and the same for every tab.
    var askSpot = UnitPoint.bottomTrailing

    /// What the window's color menu is doing, for whichever tab it is up in.
    @ObservationIgnored private(set) lazy var colorMenu = ColorMenu(book: app.colors)
    /// The palette kept on the page, and where; nil, as it comes, is none.
    var colorBox: ColorBoxPlace?

    /// What Home's search field has found on the pages.
    let search: LibrarySearch
    /// Find, in the notebook in front.
    let find: NotebookFind
    /// Asks Home's search field for the keyboard, counted up: ⌘F there.
    private(set) var searchAsks = 0

    private(set) var tabs: [Tab] = [] {
        didSet { remember() }
    }
    /// `nil` means the library is showing.
    var activeTabID: NotebookID? {
        didSet {
            guard activeTabID != oldValue else { return }
            notice = nil
            isPickingTable = false
            app.frontsChanged()
            cameToFront()
            remember()
        }
    }

    private(set) var veil: LockVeil?
    /// The open notebook whose new name is being asked for.
    var renaming: NotebookID?
    @ObservationIgnored let tabFrames = TabFrames()
    /// The places in the window that a tab from another is held over.
    var tabOver: Set<UUID> = []
    /// The notebook on screen, as the stage has it: it comes after the one asked
    /// for, once its page is drawn.
    @ObservationIgnored var staged: NotebookID?
    /// The notebook being closed, while it goes back into its cover.
    private var goingHome: NotebookID?
    /// The open notebooks as Home lists them: not one that is on its way out.
    var tabsAtHome: [Tab] { tabs.filter { $0.id != goingHome } }

    /// Something the menu bar or a key asks of the view that has it: `serial`
    /// makes the same ask twice two.
    struct MenuAsk: Equatable {
        enum What: Equatable {
            case newNotebook, newWhiteboard, newFolder, importFile
            case goToPage, sideTabs, tags, share, print, calendars, layers
            case insert(InsertRow), page(ChromePageAction)
        }
        let what: What
        let serial: Int
    }

    private(set) var menuAsk: MenuAsk?

    /// How large a new table is to be is being picked, off Insert's button.
    var isPickingTable = false

    func ask(_ what: MenuAsk.What) { menuAsk = MenuAsk(what: what, serial: (menuAsk?.serial ?? 0) + 1) }

    /// The notebook cards are to be made from a page of, while the sheet that
    /// asks which is up.
    var cardsRequest: CardsRequest?
    /// Whether the chrome's edit mode is open, for every tab in the window.
    /// In memory: the app never opens in it but for `-TNArrange`.
    var isArrangingChrome = LaunchScene.current.arrange

    func arrangeChrome(_ isArranging: Bool, reduced: Bool) {
        withAnimation(MacaronCurve.motion(MacaronCurve.pane, reduced: reduced)) { isArrangingChrome = isArranging }
    }

    /// Whether the pages sidebar is out, for every tab in the window.
    var isPagesOpen = LaunchHooks.arguments.contains("-TNPagesOpen")

    /// What it holds, for every tab too.
    var sidebarPane = SidebarPane.pages

    /// What the sidebar has to show of `editor`'s notebook.
    func sidebarTabs(of editor: EditorViewModel) -> SidebarTabs {
        SidebarTabs(isWhiteboard: editor.isWhiteboard, outline: editor.guide.presence, recordings: recordings.presence(in: editor.notebookID))
    }

    func shows(_ pane: SidebarPane, of editor: EditorViewModel) -> Bool {
        isPagesOpen && sidebarTabs(of: editor).up(sidebarPane) == pane
    }

    /// The sidebar on `pane`, or away when that is what it is on.
    func toggle(_ pane: SidebarPane, of editor: EditorViewModel) {
        if shows(pane, of: editor) {
            isPagesOpen = false
        } else if pane == .recordings {
            showRecordings(of: editor.notebookID)
        } else {
            sidebarPane = pane
            isPagesOpen = true
        }
    }

    /// Whether the recordings of `document` are on screen.
    func showsRecordings(of document: NotebookID) -> Bool { activeTabID == document && isPagesOpen && sidebarPane == .recordings }

    /// Whether `document` is open here to read only.
    func isReading(_ document: NotebookID) -> Bool { app.editor(of: document)?.isReading ?? false }

    /// The recordings of `document`, beside its pages, the document opened
    /// first if it is not.
    func showRecordings(of document: NotebookID) {
        Task {
            if let other = app.window(holding: document), other !== self {
                app.bring(other)
                return other.showRecordings(of: document)
            }
            if tabs.contains(where: { $0.id == document }) {
                activeTabID = document
            } else {
                await refreshIdentities()
                guard case .live(let path) = library.identities.resolve(document) else { return }
                await open(path: path, name: LibraryStore.displayName(ofPath: path))
                guard tabs.contains(where: { $0.id == document }) else { return }
            }
            // Read first, so the sidebar opens on them rather than on what
            // stands in for them.
            if recordings.presence(in: document) == .unknown { await recordings.book.load(document) }
            sidebarPane = .recordings
            isPagesOpen = true
        }
    }

    /// Where the toolbar is parked, for every tab in the window. In memory
    /// and not saved: the app opens with it at the top.
    var toolbarSlot = LaunchScene.current.toolbar ?? .top

    /// The refusal surface Part 7 names: one line, dismissible.
    /// The offer to discard is about its own words, and goes with them.
    var banner: String? {
        didSet { if banner != oldValue { discardableTabID = nil } }
    }
    /// The banner that has the list of what came in differently behind it,
    /// for as long as that is the one up.
    private(set) var differencesBanner: String?
    /// What Home has just done, until the library changes again, a notebook is
    /// opened or it has been up for a few seconds.
    var notice: HomeNotice?
    /// Set alongside a save-refused banner so the banner can offer the one
    /// action that always works.
    private(set) var discardableTabID: NotebookID?

    /// A window onto `app`, at Home.
    init(app: AppDesk) {
        self.app = app
        browser = LibraryBrowser(library: app.library, options: app.homeOptions)
        let way = Way()
        search = LibrarySearch(reader: app.reader, ahead: app.readingAhead, tags: { [weak app] in app?.tags.tags ?? LibraryTags() }) { way.window?.activeTabID != nil }
        find = NotebookFind(reader: app.reader, ahead: app.readingAhead)
        way.window = self
        veil = LockVeil(workspace: self)
        app.add(self)
    }

    /// An app of its own with one window, which a test works in.
    convenience init() { self.init(app: AppDesk()) }

    /// The way from what is made first to the window, which is not whole yet.
    @MainActor
    private final class Way { weak var window: Workspace? }

    #if DEBUG
    /// What a launch's arguments ask for, done in the app's first window.
    func stageLaunch() {
        // `-TNSmokeNotebook`: create a notebook named Smoke if absent and open
        // it, so a simulator launch reaches the editor with no taps. Debug
        // only; a smoke launch is not a user path.
        if LaunchHooks.arguments.contains("-TNSmokeNotebook") || LaunchScene.current.whiteboard {
            Task { await self.openSmokeNotebook() }
        }
        if let section = LaunchScene.current.section { browser.section = section }
        if LaunchScene.current.seed {
            Task { await self.seed() }
        } else if LaunchScene.current.calendar != nil {
            // A planner needs nothing beside it.
            Task { await StudyShots.stage(in: self) }
        }
        for file in LaunchScene.current.importing { open(file: URL(fileURLWithPath: file)) }
        if LaunchScene.current.signInProbe {
            Task { await app.probeSignInPage() }
        }
    }
    #endif

    // MARK: Settings

    /// Whether Settings is up, over the library or a notebook alike. In
    /// memory, as the Ask pane's flag is.
    var isSettingsShown = LaunchScene.current.sheet == .settings

    /// The page Settings shows, and opens on next time.
    var settingsPage: SettingsPage = LaunchScene.current.settingsPage ?? .appearance

    func openSettings(_ page: SettingsPage) {
        settingsPage = page
        isSettingsShown = true
    }

    /// Settings, at the page where ChatGPT is signed in to and a key is
    /// added: the way in from anywhere that finds nothing connected.
    func openAssistantAccounts() {
        openSettings(.assistant)
    }

    /// Settings, at what the assistant remembers.
    func openMemories() {
        settingsRoute = .memories
        openSettings(.assistant)
    }

    #if DEBUG
    func sayDifferencesForShot(_ words: String) { (banner, differencesBanner) = (words, words) }
    #endif

    /// Settings, at what an import brought in differently.
    func showImportDifferences() {
        dismissBanner()
        settingsRoute = .importDifferences
        openSettings(.cloud)
    }

    /// The page inside a category Settings opens at, taken as it does.
    var settingsRoute: SettingsRoute?

    // MARK: Screenshots

    #if DEBUG
    /// `-TNAsk`: one question asked of the script, so the pane opens on an
    /// answer, or on one still arriving with `-TNAsk streaming`. With
    /// `-TNAskCards`, a finished answer of cards, asked of no one.
    private static func askForScreenshot(_ ask: AskTab, on editor: EditorViewModel) {
        if let shot = LaunchScene.current.askCards {
            let calls = CardSamples.all.filter { shot == .all || $0.name == "show_\(shot.rawValue)" }
            return ask.session.resume([CardSamples.turn(calls)])
        }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1))
            // The script answers for Claude alone, whatever was last chosen.
            ask.session.model = .claudeOpus
            if let script = LaunchScene.current.askScript, AskShots.script(script) != nil {
                ask.session.toolbox = AskShots.toolbox
                ask.draft = AskShots.question
                ask.send(on: editor)
                return
            }
            ask.askAboutPage(AppDesk.scriptedQuestion, on: editor)
            if LaunchScene.current.askScript == .streaming {
                try? await Task.sleep(for: .milliseconds(700))
                ask.draft = "Why does the comparison work?"
            }
        }
    }

    /// `-TNAskSelection`: the lasso round the page's ink and its Ask, once
    /// the page is drawn; `asked` puts the card's first question.
    private func askSelectionForScreenshot(_ shot: AskSelectionShot, _ ask: AskTab, on editor: EditorViewModel) {
        Task { @MainActor [weak self] in
            editor.selectLasso()
            try? await Task.sleep(for: .seconds(1.5))
            editor.poseSelectionAsk()
            guard shot == .asked, let selection = editor.selectionAsk else { return }
            try? await Task.sleep(for: .seconds(1))
            ask.session.model = .claudeOpus
            ask.ask(SelectionAskCard.quick[1].question, about: selection, on: editor, sending: true)
            editor.dismissSelectionAsk()
            self?.isAskOpen = true
        }
    }

    private func openSmokeNotebook() async {
        if LaunchScene.current.whiteboard { return await openSmokeWhiteboard() }
        let path = "Smoke.tubernotes"
        if (try? await library.store.list(folder: "").contains { $0.relativePath == path }) != true {
            _ = try? await library.store.createNotebook(named: "Smoke", in: "")
        }
        await open(path: path, name: "Smoke")
    }

    /// `-TNWhiteboard`: "Project map", a dotted board with writing round its
    /// middle and some far from it.
    private func openSmokeWhiteboard() async {
        let name = "Project map"
        let path = ItemKind.notebook.fileName(for: name)
        if (try? await library.store.list(folder: "").contains { $0.relativePath == path }) != true {
            _ = try? await library.store.createWhiteboard(named: name, in: "", ground: .dotted)
            try? await withSeedPage(path) { notebook, board in
                let pen = InkKind.fountain.pen(InkPreset(.fountain, color: .black, width: .medium))
                let marks = [CGPoint(x: -260, y: -180), CGPoint(x: 60, y: -40), CGPoint(x: -180, y: 160), CGPoint(x: 1500, y: 900)]
                notebook.inkChanged(on: board, Ink(strokes: marks.map { mark in
                    .drawn(pen, through: (0..<40).map { i in
                        CGPoint(x: mark.x + Double(i) * 5, y: mark.y + sin(Double(i) / 2.4) * 22)
                    })
                }))
                notebook.nameBoard(board, "Plan")
                let photo = UIGraphicsImageRenderer(size: CGSize(width: 600, height: 400)).pngData { context in
                    UIColor.systemTeal.setFill()
                    context.fill(CGRect(x: 0, y: 0, width: 600, height: 400))
                    UIColor.white.setFill()
                    context.cgContext.fillEllipse(in: CGRect(x: 220, y: 120, width: 160, height: 160))
                }
                try? await notebook.importImage(photo, on: board, centredOn: PagePoint(x: 180, y: 190))
                let next = notebook.addBoard(after: board)
                try? notebook.addLinkLayer(on: board, rect: PageRect(x: -260, y: 20, width: 160, height: 44), target: .internalPage(next))
                notebook.inkChanged(on: next, Ink(strokes: [
                    .drawn(pen, through: (0..<30).map { CGPoint(x: Double($0) * 8 - 120, y: cos(Double($0) / 3) * 90) }),
                ]))
            }
        }
        await open(path: path, name: name)
    }

    /// `-TNSeed` is done, down to the notebooks it opens and puts away.
    private(set) var isSeeded = false

    /// `-TNSeed`: a library with something on every surface the theme
    /// screenshots cover. Made through the store, never by copying packages,
    /// which would collide on identity. It makes only what is missing, by
    /// name, and sets what it sets to the same values, so a second run
    /// leaves the same library.
    private func seed() async {
        let store = library.store
        do {
            var top = try await store.list(folder: "")
            let names = Set(top.map(\.name))
            // `.neutral` with `.folder` is how a folder no one has decorated
            // looks, so the decorated ones skip that symbol.
            let symbols: [FolderSymbol] = [.star, .heart, .book, .briefcase, .school]
            for (index, color) in FolderColor.allCases.enumerated() where !names.contains(color.rawValue.capitalized) {
                let folder = try await store.createFolder(named: color.rawValue.capitalized, in: "")
                try await store.setDecoration(FolderDecoration(color: color, symbol: symbols[index % symbols.count]), at: folder.relativePath)
            }
            if !names.contains("Undecorated") { _ = try await store.createFolder(named: "Undecorated", in: "") }
            let extra = LaunchScene.current.manyTabs ? Self.manyTabs.filter { !["Homework", "Lecture", "Reading", "Journal"].contains($0) } : []
            for name in ["Homework", "Lecture", "Reading", "Journal"] + extra where !names.contains(name) {
                let made = try await store.createNotebook(named: name, in: "")
                if name == "Homework" { try await seedHomework(made.relativePath) }
                if name == "Lecture" { try await seedLecture(made.relativePath) }
            }
            if LaunchScene.current.palettePage {
                if !names.contains("Palette") {
                    let made = try await store.createNotebook(named: "Palette", in: "")
                    try await seedPalette(made.relativePath)
                }
                // Set on every run, so a shot without the hook finds the
                // notebook following the setting again.
                try await withSeedPage("Palette.tubernotes") { notebook, _ in
                    notebook.setOwnAppearance(LaunchScene.current.ownAppearance)
                }
            }
            if try await !store.listTrash().contains(where: { $0.name == "Old notes" }) {
                let old = try await store.createNotebook(named: "Old notes", in: "")
                _ = try await library.trash(at: old.relativePath)
            }
            top = try await store.list(folder: "")
            if let reading = top.first(where: { $0.name == "Reading" })?.identity {
                try await store.setFavorite(reading, true)
            }
            if LaunchScene.current.sheet?.showsTemplates == true { try await seedTemplates() }
            if LaunchScene.current.search != nil || LaunchScene.current.find != nil || LaunchScene.current.siri == .wrote {
                try await FindShots.seed(into: library) { path, work in try await withSeedPage(path, work) }
            }
            if LaunchScene.current.writing != nil || LaunchScene.current.toBoard != nil || LaunchScene.current.review != nil {
                try await WritingShots.seed(into: library) { path, work in try await withSeedPage(path, work) }
            }
            if LaunchScene.current.organize != nil {
                try await OrganizeShots.seed(into: library) { path, work in try await withSeedPage(path, work) }
            }
            if LaunchScene.current.present != nil {
                try await PresentShots.seed(into: library) { path, work in try await withSeedPage(path, work) }
            }
            if let many = LaunchScene.current.many {
                try await ManyShots.seed(many, into: library) { path, work in try await withSeedPage(path, work) }
            }
            if LaunchScene.current.lock != nil {
                try await LockShots.seed(into: library) { path, work in try await withSeedPage(path, work) }
            }
            if LaunchScene.current.settingsShot == .importDifferences { try await ImportShots.seed(into: library) }
        } catch {
            banner = "Couldn't seed the library: \(error)"
            return
        }
        await refreshIdentities()
        if LaunchScene.current.manyTabs {
            for name in Self.manyTabs { await open(path: "\(name).tubernotes", name: name) }
            activeTabID = tabs.first { $0.name == "Homework" }?.id
        } else {
            // The palette page opens alone and the lecture beside it, so both
            // tabs fit the track and the one in front is the palette's.
            await open(path: "Lecture.tubernotes", name: "Lecture")
            if LaunchScene.current.palettePage {
                await open(path: "Palette.tubernotes", name: "Palette")
            } else if LaunchScene.current.pdf == nil {
                await open(path: "Homework.tubernotes", name: "Homework")
            }
        }
        if !LaunchScene.current.opensEditor { showLibrary() }
        await FindShots.stage(in: self)
        await WritingShots.stage(in: self)
        await StudyShots.stage(in: self)
        await OrganizeShots.stage(in: self)
        await LockShots.stage(in: self)
        await PresentShots.stage(in: self)
        await WindowShots.stage(in: self)
        ImportShots.stage(in: self)
        isSeeded = true
    }

    /// A template of each sort a person can save, for the screenshots of the
    /// pickers: drawn alone, on a color of its own, and with a page printed
    /// on it.
    private func seedTemplates() async throws {
        guard try await library.store.templates().isEmpty else { return }
        let pink = PaperColor.custom(RGBA8(red: 0xF7, green: 0xD6, blue: 0xDC, alpha: 0xFF))
        let plum = PaperColor.custom(RGBA8(red: 0x3A, green: 0x1E, blue: 0x3F, alpha: 0xFF))
        try await library.store.saveTemplate(TemplateStyle.cornell.template.with(color: plum), named: "Evening Cornell", size: nil, asset: nil)
        try await library.store.saveTemplate(TemplateStyle.weekly.template.with(color: pink), named: "Pink week", size: nil, asset: nil)
        try await withSeedPage("Homework.tubernotes") { notebook, page in
            guard let printed = try await notebook.artwork(of: page) else { return }
            let ref = AssetRef(id: AssetID(), format: .pdf)
            let paper = PageTemplate(.grid, color: .blue, artwork: TemplateArtwork(asset: ref, sourcePageIndex: 0))
            try await library.store.saveTemplate(paper, named: "Problem set", size: .letter, asset: TemplateAsset(ref: ref, data: printed))
        }
    }

    /// `-TNManyTabs`: ten notebooks open, more than the top row has room
    /// for in either orientation, with Homework in front.
    private static let manyTabs = [
        "Lecture", "Homework", "Bio 220", "Organic chem", "Journal", "Lab reports", "Reading", "Physics", "History", "Spanish",
    ]

    private func seedHomework(_ path: String) async throws {
        try await withSeedPage(path) { notebook, page in
            let points = (0..<24).map { i in
                CGPoint(x: 72 + Double(i) * 12, y: 140 + sin(Double(i) / 2) * 18)
            }
            let pen = InkKind.fountain.pen(InkPreset(.fountain, color: .black, width: .medium))
            notebook.inkChanged(on: page, Ink(strokes: [.drawn(pen, through: points)]))
            let text = TextLayer(
                rect: PageRect(x: 72, y: 200, width: 320, height: 60),
                runs: [TextRun(string: "1. Show that the sum converges.", style: .body)], alignment: .leading
            )
            try notebook.insertLayer(Layer(id: LayerID(), transform: .identity, payload: .text(text)), on: page)
        }
    }

    /// Every color of Everyday: a word written in it, and another on its own
    /// highlight, beside printed words highlighted in it, on ruled paper. What
    /// the screenshots compare by day and by night.
    private func seedPalette(_ path: String) async throws {
        try await withSeedPage(path) { notebook, page in
            try await notebook.setPaper(.drawn(.lined), on: page)
            var strokes: [InkStroke] = []
            var layers: [Layer] = []
            func text(_ words: String, _ style: TextStyle, x: Double, y: Double, width: Double) -> Layer {
                Layer(id: LayerID(), transform: .identity, payload: .text(TextLayer(
                    rect: PageRect(x: x, y: y, width: width, height: 24), runs: [TextRun(string: words, style: style)], alignment: .leading
                )))
            }
            func wave(_ x0: Double, _ y: Double) -> [CGPoint] {
                (0..<20).map { i in CGPoint(x: x0 + Double(i) * 3.8, y: y + sin(Double(i) / 2.2) * 7) }
            }
            for (n, named) in ColorPalette.named.enumerated() {
                let x = 36 + Double(n / 10) * 288, y = 56 + Double(n % 10) * 68, color = ToolColor(rgba: named.color)
                layers.append(text(named.name, .body.with(size: 11), x: x, y: y - 26, width: 200))
                let pen = InkKind.ball.pen(InkPreset(.ball, color: color, width: .thick))
                let marker = InkKind.highlighter.pen(InkPreset(.highlighter, color: colors.highlight(of: color), width: .medium))
                strokes.append(.drawn(marker, through: [CGPoint(x: x + 90, y: y + 4), CGPoint(x: x + 178, y: y + 4)]))
                strokes.append(.drawn(marker, through: [CGPoint(x: x + 194, y: y + 4), CGPoint(x: x + 258, y: y + 4)]))
                strokes.append(.drawn(pen, through: wave(x, y + 4)))
                strokes.append(.drawn(pen, through: wave(x + 97, y + 4)))
                layers.append(text("printed", .body.with(size: 14, color: named.color), x: x + 200, y: y - 5, width: 64))
            }
            notebook.inkChanged(on: page, Ink(strokes: strokes))
            for layer in layers { try notebook.insertLayer(layer, on: page) }
        }
    }

    private func seedLecture(_ path: String) async throws {
        if let file = LaunchScene.current.pdf {
            let pdf = try ImportReader.read(url: URL(filePath: file))
            return try await withSeedPage(path) { notebook, _ in try await notebook.importPDF(pdf) }
        }
        let pdf = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 612, height: 792)).pdfData { context in
            context.beginPage()
            ("Lecture 1: Limits" as NSString).draw(at: CGPoint(x: 72, y: 72), withAttributes: [.font: UIFont.boldSystemFont(ofSize: 28)])
        }
        try await withSeedPage(path) { notebook, _ in
            try await notebook.importPDF(pdf)
        }
    }

    /// Checks the notebook out, waits for its first page, does `work`, and
    /// closes it, as a tab would.
    private func withSeedPage(_ path: String, _ work: (Notebook, PageID) async throws -> Void) async throws {
        guard case .opened(let notebook) = await library.checkout(path) else {
            TNPrecondition.fail("the seed could not open \(path), which it just made")
        }
        let page = notebook.pageIDs[0]
        notebook.windowChanged(to: [page])
        while notebook.state(of: page)?.content == nil { try await Task.sleep(for: .milliseconds(10)) }
        try await work(notebook, page)
        guard case .clean = await notebook.close() else {
            TNPrecondition.fail("the seed could not save \(path)")
        }
        library.release(path)
    }
    #endif

    // MARK: Identity

    /// Every change to the library goes through here. A change can move an
    /// identity within the tree or add one, so the index a link resolves
    /// through is rebuilt after it. The refusal is cleared first: twice
    /// refused with the same words is a value that never changes, and the
    /// banner watches for a change.
    func changeLibrary(_ work: @escaping () async -> Void) { Task { await changingLibrary(work) } }

    /// The same, for whoever waits until it is done.
    func changingLibrary(_ work: () async -> Void) async {
        browser.refusal = nil
        notice = nil
        // A tick on its way to its page has that notebook open.
        await tasks.settleTicks()
        await work()
        await refreshIdentities()
        await app.reloadLists(but: self)
    }

    // MARK: Importing

    /// What is coming in from a file, or going out to one, one at a time.
    private(set) var importing: Importing?
    private var importTask: Task<Void, Never>?

    struct Importing: Equatable {
        enum Kind { case notebook, backup, export, whiteboard, share }

        var name: String
        var kind = Kind.notebook
        /// How much is done, from 0 to 1.
        var fraction = 0.0
        /// The file that is coming in, and how many were given.
        var files: Run?
        /// The notebook a backup or an export is on, and how many it has.
        var notebooks: Run?

        /// How much of everything is done.
        var done: Double { files.map { (Double($0.current - 1) + fraction) / Double($0.count) } ?? fraction }
        /// Which one of several it is on.
        var place: String? {
            if let files, files.count > 1 { return "\(files.current) of \(files.count)" }
            return notebooks.map { "Notebook \($0.current) of \($0.count)" }
        }
        var title: String {
            switch kind {
            case .notebook, .backup: "Importing \(name)"
            case .export: "Exporting your library"
            case .whiteboard: "Making a whiteboard from \(name)"
            case .share: "Making a PDF of \(name)"
            }
        }
        var stop: String {
            switch kind {
            case .notebook, .backup: "Stop importing"
            case .export: "Stop exporting"
            case .whiteboard: "Stop making the whiteboard"
            case .share: "Stop sharing"
            }
        }
        /// It shows once it has gone on for a moment: most are done before it
        /// could be read.
        var isHeldBack = false
        /// Whether it is about one notebook, and shows over the one in front.
        var isOfOne: Bool { (kind == .notebook && (files?.count ?? 1) == 1) || kind == .whiteboard }

        struct Run: Equatable {
            var current: Int, count: Int
        }
    }

    /// A file opened from another app: a font is added, and anything else is
    /// a notebook or a backup of them.
    func open(file url: URL) {
        guard ImportReader.isFont(url) else { return importNotebook(url) }
        Task {
            switch await addFont(url) {
            case .success(let font): banner = "Added \(font.name) to Fonts."
            case .failure(let refusal): banner = refusal.words
            }
        }
    }

    /// A font file that was not taken, and why; nil when it could not be read.
    struct FontRefusal: Error {
        let name: String, fault: FontFault?

        var words: String { fault.map { FontShelf.words($0, name) } ?? "\(name) couldn't be read. Try again." }
    }

    private func addFont(_ url: URL) async -> Result<HeldFont, FontRefusal> {
        do { return .success(try await fonts.add(try ImportReader.read(font: url))) } catch {
            return .failure(FontRefusal(name: url.lastPathComponent, fault: error as? FontFault))
        }
    }

    /// The font files picked, and what to say of the ones that weren't
    /// taken, or nil when they all were.
    func addFonts(_ picked: Result<[URL], any Error>) async -> String? {
        guard case .success(let urls) = picked else { return "Those files couldn't be read. Try again." }
        var refusals: [FontRefusal] = []
        for url in urls.sorted(by: { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }) {
            if case .failure(let refusal) = await addFont(url) { refusals.append(refusal) }
        }
        return Self.words(for: refusals)
    }

    /// One line for each file refused, and one for all that are no fonts.
    static func words(for refusals: [FontRefusal]) -> String? {
        let others = refusals.filter { $0.fault != .notAFont }, notFonts = refusals.filter { $0.fault == .notAFont }
        var lines = others.map(\.words)
        if notFonts.count > 1 {
            lines.append("\(notFonts.map(\.name).formatted(.list(type: .and))) aren't fonts this iPad can use. Choose .ttf, .otf or .ttc files.")
        } else { lines += notFonts.map(\.words) }
        return lines.isEmpty ? nil : lines.joined(separator: "\n\n")
    }

    /// A file that is to be a notebook in `folder`.
    private struct FileToImport {
        let url: URL, folder: String

        var name: String { url.deletingPathExtension().lastPathComponent }
    }

    /// The files behind the one that is coming in.
    private var filesWaiting: [FileToImport] = []

    /// A file opened from another app, or GoodNotes' backup picked in Settings.
    func importNotebook(_ url: URL) {
        guard ImportReader.isBackup(url) else { return importNotebooks([url]) }
        guard isFree() else { return }
        // How far it has got shows in Home.
        isSettingsShown = false
        showLibrary()
        importBackup(url)
    }

    /// Each of `urls` made into a notebook, one after another, in `folder` or
    /// in the one the library is on. More of them given meanwhile wait behind
    /// these. One alone opens when it is in, unless a notebook has been opened
    /// since or it isn't to; of several, what came of them is said once, at the
    /// end (`Docs/Contract.md`, *Files come in one after another*).
    func importNotebooks(_ urls: [URL], into folder: String? = nil, opens: Bool = true) {
        let files = urls.map { FileToImport(url: $0, folder: folder ?? browser.folder) }
        guard let first = files.first else { return }
        if importing?.kind == .notebook, let run = importing?.files {
            filesWaiting += files
            importing?.files?.count = run.count + files.count
            return showLibrary()
        }
        guard isFree() else { return urls.forEach(ImportReader.letGo) }
        filesWaiting = files
        importing = Importing(name: first.name, files: .init(current: 1, count: files.count))
        if files.count > 1 { showLibrary() }
        let front = activeTabID
        importTask = Task {
            // The screen going dark would stop it.
            UIApplication.shared.isIdleTimerDisabled = true
            defer {
                present.stayAwake()
                importing = nil
            }
            var report = ImportReport()
            while !filesWaiting.isEmpty {
                await importNext(&report)
                guard filesWaiting.isEmpty else { continue }
                // More may be given while this one opens.
                await refreshIdentities()
                if opens, let item = report.made.first, importing?.files?.count == 1, activeTabID == front {
                    await open(path: item.relativePath, name: item.name)
                }
            }
            if !report.lines.isEmpty {
                banner = report.words
                if report.isListed { differencesBanner = banner }
            } else if !report.made.isEmpty { tell(report.words) }
        }
    }

    private func importNext(_ report: inout ImportReport) async {
        let file = filesWaiting.removeFirst()
        if Task.isCancelled { return ImportReader.letGo(of: file.url) }
        importing?.name = file.name
        importing?.fraction = 0
        importing?.files?.current = report.tried + 1
        do {
            guard let (item, note, isListed) = try await bringIn(file) else { return }
            report.made.append(item)
            if let note { report.lines.append(note) }
            if isListed { report.isListed = true }
            await library.importDifferences.cameIn(file.name, to: file.folder)
        } catch is CancellationError {
        } catch {
            TNLog.event(.lifecycle, "a file couldn't be imported. \(error)")
            report.refused += 1
            report.lines.append(Self.words(on: error, importing: file.name))
            var found = ImportFindings()
            found.refused = [.init(name: file.name, folder: file.folder, reason: Self.reason(for: error) ?? Self.words(on: error, importing: file.name))]
            await library.importDifferences.take(found)
            report.isListed = true
        }
    }

    /// What came of the files that were given.
    struct ImportReport {
        var made: [LibraryItem] = []
        var refused = 0
        /// A line for each that was refused, or came in without all of it.
        var lines: [String] = []
        /// Whether any of them is on the list of what came in differently.
        var isListed = false

        var tried: Int { made.count + refused }

        var words: String {
            guard !lines.isEmpty else { return HomeNotice.imported(made) }
            var said = lines
            // More than these would cover the listing.
            if said.count > 4 { said = said.prefix(3) + ["\(said.count - 3) more had a problem too."] }
            if tried > 1 { said.insert("Imported \(made.count) of \(tried) files.", at: 0) }
            return said.joined(separator: "\n")
        }
    }

    /// Why a file wasn't imported, in words.
    private struct ImportRefusal: Error {
        let words: String
    }

    /// The notebook made of `file`, what to say was left out of it, and
    /// whether that is on the list; nil when it was stopped.
    private func bringIn(_ file: FileToImport) async throws -> (item: LibraryItem, note: String?, isListed: Bool)? {
        let url = file.url, name = file.name
        let progress: @MainActor (Int, Int) -> Void = { made, count in
            self.importing?.fraction = Double(made) / Double(max(count, 1))
        }
        if let program = ImportReader.program(of: url) {
            let (pdf, note) = try await pdf(of: try read(url), from: program, named: name)
            return (try await browser.importPDF(pdf, named: name, in: file.folder), note, false)
        }
        let data = try read(url)
        if ImportReader.isSpud(url) {
            return try await browser.importSpud(data, named: name, in: file.folder, progress: progress).map { ($0, nil, false) }
        }
        guard ImportReader.isPDF(url) else {
            return try await browser.importGoodNotes(data, named: name, in: file.folder, progress: progress).map { ($0.item, Self.note(on: $0), !$0.differences.isEmpty) }
        }
        do { return (try await browser.importPDF(data, named: name, in: file.folder), nil, false) } catch LibraryError.format(.invalidWrite) {
            // A PDF is turned away when a page of it can't be read.
            throw ImportRefusal(words: "\(name) couldn't be imported. It's damaged, or it has a password.")
        }
    }

    private func read(_ url: URL) throws(ImportRefusal) -> Data {
        do { return try ImportReader.read(url: url) } catch {
            TNLog.event(.lifecycle, "a file couldn't be read. \(error)")
            throw ImportRefusal(words: "\(url.deletingPathExtension().lastPathComponent) couldn't be read.")
        }
    }

    /// A PowerPoint deck, each slide a page to write on, or a Word document,
    /// page by page, as more pages of `editor`'s notebook at `place`.
    func importOffice(_ url: URL, into editor: EditorViewModel, at place: PagePlace = .last) {
        guard isFree(), let program = ImportReader.program(of: url) else { return }
        let name = url.deletingPathExtension().lastPathComponent
        if let refusal = refusal(of: name, into: editor) {
            banner = refusal
            return
        }
        importing = Importing(name: name)
        importTask = Task {
            // The screen going dark would stop it.
            UIApplication.shared.isIdleTimerDisabled = true
            defer {
                present.stayAwake()
                importing = nil
            }
            do {
                let (pdf, note) = try await pdf(of: try read(url), from: program, named: name)
                // It could be closed or opened to read while the pages were
                // being drawn.
                if let refusal = refusal(of: name, into: editor) {
                    banner = refusal
                    return
                }
                guard await editor.importPDF(pdf, at: place) else { return }
                if let note { banner = note }
            } catch is CancellationError {
            } catch {
                TNLog.event(.lifecycle, "a \(program.rawValue) file couldn't be imported. \(error)")
                banner = Self.words(on: error, importing: name)
            }
        }
    }

    /// The system draws what `program` made into a PDF, and it is the PDF that
    /// is kept, so from then on its pages are a PDF's.
    private func pdf(of data: Data, from program: OfficeProgram, named name: String) async throws -> (data: Data, note: String?) {
        let source = try await Self.read(data, of: program), file = try ExportFile(named: "Pages.pdf")
        try await OfficePrinter.print(source, to: file.sink) { drawn, count in
            self.importing?.fraction = Double(drawn) / Double(max(count, 1))
        }
        guard file.byteCount <= AssetBounds.maxBytes else {
            let most = Int64(AssetBounds.maxBytes).formatted(.byteCount(style: .memory))
            let pages = program == .powerPoint ? "slides" : "pages"
            throw ImportRefusal(words: "\(name) couldn't be imported. Its \(pages) come to more than \(most). Split it in \(program.rawValue), then import each part.")
        }
        let pdf = try ImportReader.read(url: file.url)
        try Task.checkCancellation()
        guard case .deck(let deck) = source, deck.hiddenCount > 0 else { return (pdf, nil) }
        return (pdf, Self.note(hidden: deck.hiddenCount, in: name))
    }

    /// Files let go of on Home by another app. They stay unopened: whoever is
    /// dragging has Home and the other app side by side, and may have more.
    func importDropped(_ items: [NSItemProvider], into folder: String) {
        let copies = ImportReader.copies(of: items)
        Task {
            var urls: [URL] = []
            for copy in copies { for await url in copy { if let url { urls.append(url) } } }
            if urls.count < copies.count { banner = copies.count == 1 ? "That file couldn't be read." : "Some of those files couldn't be read." }
            importNotebooks(urls, into: folder, opens: false)
        }
    }

    /// Why pages can't go into `editor`'s notebook as it is now.
    private func refusal(of name: String, into editor: EditorViewModel) -> String? {
        if editor.isReading { return "\(name) wasn't added. The notebook is read only." }
        return tabs.contains { $0.editor === editor } ? nil : "\(name) wasn't added. The notebook was closed."
    }

    @concurrent
    private nonisolated static func read(_ data: Data, of program: OfficeProgram) async throws(OfficeFault) -> OfficeFile { try OfficeFile(data, of: program) }

    static func words(on error: any Error, importing name: String) -> String {
        switch error {
        case let refusal as ImportRefusal: refusal.words
        case LibraryError.format(.io(let fault)) where fault.code == ENOSPC: "There isn't enough space on this iPad for \(name)."
        case let error where ExportFile.isFull(error): "There isn't enough space on this iPad for \(name)."
        default: "\(name) couldn't be imported. \(reason(for: error) ?? error.localizedDescription)"
        }
    }

    /// Why, for the errors that have words of their own.
    private static func reason(for error: any Error) -> String? {
        switch error {
        case let fault as OfficeFault: "\(fault)"
        case let fault as OfficePrinter.Fault: "\(fault)"
        case let fault as LibraryError: "\(fault)"
        default: nil
        }
    }

    /// Hidden slides are left out, as they are when the deck is shown.
    static func note(hidden count: Int, in name: String) -> String {
        count == 1 ? "1 hidden slide in \(name) was left out." : "\(count) hidden slides in \(name) were left out."
    }

    /// Whether nothing is coming in or going out, and says so when something
    /// is.
    private func isFree() -> Bool {
        guard let importing = app.windows.lazy.compactMap(\.importing).first else { return true }
        banner = switch importing.kind {
        case .export: "Your library is still being exported. Try again when it's done."
        case .whiteboard: "A whiteboard is still being made. Try again when it's done."
        case .share: "A PDF is still being made. Try again when it's done."
        case .notebook, .backup: "Another import is still going. Try again when it's done."
        }
        return false
    }

    // MARK: A whiteboard from a notebook

    /// The notebook a whiteboard may be made from, while the dialog that asks
    /// how is up.
    var boardRequest: BoardRequest?

    /// Asks how `notebook`'s pages are to lie on a whiteboard. An open one is
    /// saved first, so what is made has the last stroke in it.
    func askForWhiteboard(from notebook: NotebookID, at path: String, named name: String) async {
        guard isFree(), await asksOwner(of: notebook, named: name) else { return }
        if let editor = app.editor(of: notebook) { await editor.flush() }
        guard let pages = await library.pagesToLayOut(of: notebook) else {
            banner = "\(name) couldn't be read."
            return
        }
        boardRequest = BoardRequest(id: notebook, name: name, folder: LibraryPath.parent(of: path), pages: pages)
    }

    /// The whiteboard, beside the notebook in its folder. It opens when it is
    /// made, unless something else has been opened since.
    func makeWhiteboard(from request: BoardRequest, laidOut layout: PagesLayout) {
        guard isFree() else { return }
        let front = activeTabID
        importing = Importing(name: request.name, kind: .whiteboard)
        importTask = Task {
            do {
                let made = try await library.makeWhiteboard(from: request.id, laidOut: layout, named: "\(request.name) whiteboard", in: request.folder) { done, count in
                    self.importing?.fraction = Double(done) / Double(max(count, 1))
                }
                importing = nil
                await browser.reload()
                guard let made else { return }
                await refreshIdentities()
                if activeTabID == front { await open(path: made.relativePath, name: made.name) }
            } catch {
                importing = nil
                banner = "A whiteboard couldn't be made from \(request.name). \(error)"
            }
        }
    }

    /// GoodNotes' backup, into a folder of its own named for the file. What
    /// is in stays in when it is stopped, and the same file again goes on
    /// from there.
    private func importBackup(_ url: URL) {
        let name = url.deletingPathExtension().lastPathComponent
        importing = Importing(name: name, kind: .backup)
        importTask = Task {
            // The screen going dark would stop it.
            UIApplication.shared.isIdleTimerDisabled = true
            defer {
                present.stayAwake()
                importing = nil
            }
            do {
                let backup = try await Self.open(backup: url)
                let size = await browser.bytesToImport(backup, named: name)
                guard ImportReader.hasRoom(for: size) else {
                    banner = "There isn't enough space on this iPad for \(name). It needs \(size.formatted(.byteCount(style: .file)))."
                    return
                }
                let made = try await browser.importGoodNotesBackup(backup, named: name) { now in
                    self.importing?.fraction = now.fraction
                    self.importing?.notebooks = .init(current: now.done + 1, count: now.count)
                }
                await refreshIdentities()
                banner = Self.note(on: made)
                if !made.findings.differing.isEmpty || !made.findings.refused.isEmpty { differencesBanner = banner }
            } catch let error as GoodNotesFault {
                banner = "\(name) couldn't be imported. \(error)"
            } catch {
                banner = "\(name) couldn't be imported. \((error as? LibraryError)?.description ?? error.localizedDescription)"
            }
        }
    }

    @concurrent
    private nonisolated static func open(backup url: URL) async throws -> GoodNotesBackup {
        try GoodNotesBackup(ImportReader.open(backup: url))
    }

    func stopImporting() {
        importTask?.cancel()
    }

    /// What to say of an import that is not all of the notebook, or nil when
    /// it is.
    static func note(on made: GoodNotesImport) -> String? {
        let differences = made.differences
        guard let first = differences.first else { return nil }
        guard differences.count == 1 else { return "\(made.item.name) came in with \(differences.count) differences from GoodNotes." }
        return "In \(made.item.name), \(first.words(onBoards: made.item.document == .whiteboard))."
    }

    /// What a backup's import did, always said: it opens nothing.
    static func note(on made: GoodNotesBackupImport) -> String {
        func notebooks(_ count: Int) -> String { count == 1 ? "1 notebook" : "\(count) notebooks" }
        let folder = made.folder.name
        var lines = [made.wasStopped
            ? "Stopped with \(notebooks(made.made)) in \(folder). Import the same file again to go on."
            : "\(notebooks(made.made)) imported into \(folder)."]
        if made.alreadyIn > 0, !made.wasStopped { lines.append("\(notebooks(made.alreadyIn)) \(made.alreadyIn == 1 ? "was" : "were") already there.") }
        if made.linedUp > 0 { lines.append("\(made.linedUp == 1 ? "1 board is" : "\(made.linedUp.formatted()) boards are") lined up as in GoodNotes now.") }
        if made.recordings > 0 {
            lines.append("\(made.recordings == 1 ? "1 recording was" : "\(made.recordings.formatted()) recordings were") added to notebooks already there.")
        }
        if !made.refused.isEmpty { lines.append("Couldn't import \(names(made.refused.map(\.name))).") }
        if !made.findings.differing.isEmpty { lines.append("\(notebooks(made.findings.differing.count)) came in differently.") }
        return lines.joined(separator: " ")
    }

    // MARK: Exporting

    /// The library as GoodNotes backs its own up, ready to be sent on, until
    /// the person is done with it.
    private(set) var exported: Exported?

    struct Exported {
        fileprivate let file: ExportFile
        let made: GoodNotesExport

        var url: URL { file.url }
        var byteCount: Int { file.byteCount }
    }

    /// Every notebook in the library into one file for GoodNotes. It is
    /// written while the app is used, and kept to be shared when it is done.
    /// Of the locked ones its owner is asked first, since a file opens without
    /// a lock, and may leave them out.
    func exportToGoodNotes() {
        guard isFree() else { return }
        guard library.locks.hasLocked else { return writeForGoodNotes(withLocked: false) }
        Task {
            let locked = Set(((try? await library.tree()) ?? []).filter(\.isLocked).compactMap(\.notebookID)).count
            var isWithLocked = false
            if locked > 0 {
                switch await lockDesk.ask(.export(locked), in: self) {
                case .yes: isWithLocked = true
                case .without: break
                case .no: return
                }
            }
            guard isFree() else { return }
            writeForGoodNotes(withLocked: isWithLocked)
        }
    }

    private func writeForGoodNotes(withLocked: Bool) {
        // How far it has got shows in Home.
        isSettingsShown = false
        showLibrary()
        closeExported()
        importing = Importing(name: "", kind: .export)
        importTask = Task {
            // The screen going dark would stop it.
            UIApplication.shared.isIdleTimerDisabled = true
            defer {
                present.stayAwake()
                importing = nil
            }
            // What is written is about as big as what is there.
            let size = await library.store.byteCount(), full = "There isn't enough space on this iPad to export your library."
            guard ImportReader.hasRoom(for: size) else {
                banner = "\(full) It needs about \(size.formatted(.byteCount(style: .file)))."
                return
            }
            do {
                let file = try ExportFile(named: "TuberNotes.goodnotes.zip")
                let made = try await library.exportGoodNotes(to: file.sink, withLocked: withLocked) { done, count in
                    self.importing?.fraction = Double(done) / Double(max(count, 1))
                    self.importing?.notebooks = .init(current: done + 1, count: count)
                }
                if made.wasStopped { return }
                if made.made > 0 { exported = Exported(file: file, made: made) } else { banner = Self.title(of: made) }
            } catch {
                if ExportFile.isFull(error) { say(full, because: error) } else { say("Your library couldn't be exported.", because: error) }
            }
        }
    }

    /// The file has gone where it was going, or nobody wants it: it is
    /// deleted.
    func closeExported() {
        exported?.file.discard()
        exported = nil
    }

    static func title(of made: GoodNotesExport) -> String {
        switch made.made {
        case 0: made.refused.isEmpty ? "There are no notebooks to export." : "None of your notebooks could be read, so nothing was exported."
        case 1: "1 notebook exported"
        default: "\(made.made) notebooks exported"
        }
    }

    /// What of the library is not in the file, or nil when all of it is.
    static func note(on made: GoodNotesExport) -> String? {
        var lines: [String] = []
        if !made.refused.isEmpty { lines.append("Couldn't export \(names(made.refused)).") }
        if made.locked > 0 { lines.append(made.locked == 1 ? "1 locked notebook was left out." : "\(made.locked) locked notebooks were left out.") }
        let lost = GoodNotesExport.Loss.allCases.filter(made.lost.contains).map { loss in
            switch loss {
            case .recordings: "recordings"
            case .myNotes: "My notes"
            case .notes: "assistant notes"
            case .pageLinks: "links to pages"
            case .sideTabs: "side tabs"
            case .tags: "tags"
            }
        }
        if !lost.isEmpty {
            let list = lost.formatted(.list(type: .and))
            lines.append("\(list.prefix(1).uppercased())\(list.dropFirst()) aren't in the file.")
        }
        return lines.isEmpty ? nil : lines.joined(separator: " ")
    }

    /// The first three of them, and how many more there are.
    private static func names(_ all: [String]) -> String {
        (all.prefix(3) + (all.count > 3 ? ["\(all.count - 3) more"] : [])).formatted(.list(type: .and))
    }

    // MARK: Sharing from Home

    /// The PDFs made for the share sheet, which is up while they are here.
    private(set) var shared: Shared?

    struct Shared: Identifiable {
        let id = UUID()
        fileprivate(set) var files: [ExportFile] = []

        var title: String { files.count == 1 ? files[0].url.lastPathComponent : "\(files.count) PDFs" }
    }

    /// The notebooks at `paths`, each as a PDF, to the system's share sheet. The
    /// owner of a locked one is asked first, since a file opens without a lock.
    /// What a PDF can't be, the export sheet of an open notebook makes.
    func share(_ paths: Set<String>) {
        guard isFree() else { return }
        Task {
            var items = ((try? await library.tree()) ?? []).filter { paths.contains($0.relativePath) && $0.kind == .notebook }
            let locked = items.count(where: \.isLocked)
            if locked > 0 {
                let answer = items.count == 1 ? await lockDesk.ask(.open, named: items[0].name, in: self) : await lockDesk.ask(.export(locked), in: self)
                if answer == .no { return }
                if answer == .without { items.removeAll(where: \.isLocked) }
            }
            guard !items.isEmpty, isFree() else { return }
            makePDFs(of: items)
        }
    }

    private func makePDFs(of items: [LibraryItem]) {
        importing = Importing(name: items[0].name, kind: .share, files: .init(current: 1, count: items.count), isHeldBack: true)
        importTask = Task {
            // The screen going dark would stop it.
            UIApplication.shared.isIdleTimerDisabled = true
            let shown = Task {
                try await Task.sleep(for: .milliseconds(400))
                importing?.isHeldBack = false
            }
            defer {
                shown.cancel()
                present.stayAwake()
                importing = nil
            }
            var made = Shared(), refused: [String] = []
            for (index, item) in items.enumerated() {
                importing?.name = item.name
                importing?.fraction = 0
                importing?.files?.current = index + 1
                // An open one is read from what is saved, so what is on its
                // page is saved first.
                if let tab = app.tabs.first(where: { $0.id == item.notebookID }) {
                    tab.editor.commitTextEditing()
                    await tab.editor.flush()
                }
                do {
                    guard let notebook = item.notebookID, let pdf = await library.pdf(of: notebook, progress: { done, count in
                        self.importing?.fraction = Double(done) / Double(max(count, 1))
                    }) else { throw CocoaError(.fileReadCorruptFile) }
                    let name = EditorViewModel.ExportRequest(format: .pdf, pages: [], name: item.name).fileName
                    let file = try ExportFile(named: "\(name).pdf")
                    try file.sink.append(pdf)
                    made.files.append(file)
                } catch {
                    if Task.isCancelled { return }
                    TNLog.event(.lifecycle, "a PDF of a notebook couldn't be made. \(error)")
                    refused.append(item.name)
                }
            }
            if !refused.isEmpty { banner = "Couldn't make a PDF of \(Self.names(refused))." }
            // The menu it was asked for in may still be on its way out.
            for _ in 0..<40 where isClearing { try? await Task.sleep(for: .milliseconds(25)) }
            if !made.files.isEmpty, !Task.isCancelled { shared = made }
        }
    }

    /// The share sheet has gone, and the files with it.
    func closeShared() {
        shared?.files.forEach { $0.discard() }
        shared = nil
    }

    // MARK: Tabs

    /// Something that didn't work, in words. The system's own for it, a
    /// domain and a number as often as not, goes to the log.
    func say(_ words: String, because error: any Error) {
        TNLog.event(.lifecycle, "\(words) \(error)")
        banner = words
    }

    func showLibrary() {
        activeTabID = nil
    }

    var activeTab: Tab? {
        guard let activeTabID else { return nil }
        return tabs.first { $0.id == activeTabID }
    }

    /// What was in front as the last notebook came up, for `update`, which puts
    /// it back.
    @ObservationIgnored private var frontBeforeOpening: NotebookID?

    /// The editor it opened or focused, or nil when the open failed or the
    /// tab that holds it is not built yet. A notebook open in another window is
    /// brought to the front there.
    @discardableResult
    func open(path: String, name: String) async -> EditorViewModel? {
        if let other = await app.otherWindow(with: path, than: self) {
            app.bring(other)
            return await other.open(path: path, name: name)
        }
        // Asked over what is on the screen, so a locked notebook comes to the
        // front open or not at all. One that can't be read has its own words
        // for it below.
        let asked = try? await library.readLock(at: path)
        if let asked, await !lockDesk.letIn(to: asked, named: name, in: self) { return nil }
        defer { if let asked { library.locks.gaveUp(asked) } }
        // One being saved for the last time is opened again after that.
        for _ in 0..<500 where tabs.contains(where: { $0.path == path && $0.seat.isClosing }) { try? await Task.sleep(for: .milliseconds(20)) }
        if let existing = tabs.first(where: { $0.path == path }) {
            activeTabID = existing.id
            return existing.editor
        }
        await tasks.settleTicks()
        // Asked again: another window may have begun to open it meanwhile. From
        // the answer to the line under it nothing else runs, so one of them has it.
        if let other = await app.otherWindow(with: path, than: self) {
            app.bring(other)
            return await other.open(path: path, name: name)
        }
        guard !isGone else { return nil }
        app.opening[path] = self
        defer { app.opening[path] = nil }
        switch await library.checkout(path) {
        case .alreadyOpen(let id):
            // The ledger holds it, so some tab does too; a double tap that
            // arrives mid-open lands here and focuses that tab.
            if let other = app.window(holding: id), other !== self {
                app.bring(other)
                return await other.open(path: path, name: name)
            }
            activeTabID = id
            return tabs.first { $0.id == id }?.editor
        case .opened(let notebook):
            let tab = tab(for: notebook, from: path, named: name)
            tabs.append(tab)
            #if DEBUG
            if LaunchScene.current.ask != nil, LaunchScene.current.askScript != .noKey { Self.askForScreenshot(tab.ask, on: tab.editor) }
            if let shot = LaunchScene.current.askSelection { askSelectionForScreenshot(shot, tab.ask, on: tab.editor) }
            if let shot = LaunchScene.current.inkTools { InkToolsShots.pose(shot, on: tab.editor, in: self) }
            #endif
            frontBeforeOpening = activeTabID
            activeTabID = tab.id
            return tab.editor
        case .failed(let error):
            banner = "Can't open \(name): \(error.description)"
            return nil
        }
    }

    /// `notebook`, just checked out, as a tab. What it asks for goes to the
    /// window it is in then, which may be another by that time.
    /// `isResting` for one that opens behind another.
    private func tab(for notebook: Notebook, from path: String, named name: String, isResting: Bool = false) -> Tab {
        let seat = TabSeat(self), id = notebook.notebookID
        weak var reporter: EditorViewModel?
        let editor = EditorViewModel(
            notebook: notebook, palette: palette, colors: colors, theme: theme, pages: pages,
            drawAndHold: drawAndHold, penGestures: penGestures, scrolling: scrolling,
            lassoSensitivity: lassoOptions.sensitivity, linesUp: lassoOptions.linesUp,
            fingerTaps: fingerGestures.taps, tipHolds: pencil.effect(for: .holdStill) != .nothing, fonts: fonts.families, isResting: isResting
        ) { target in
            seat.window?.activate(target, reportedBy: reporter)
        }
        reporter = editor
        editor.readCalendars = { [calendars] in await calendars.marks(on: $0) }
        editor.apply(zoomWindow: app.zoomWindowSetup)
        editor.apply(tags: tags.tags)
        editor.onAskPicked = { seat.window?.perform(.ask) }
        editor.onAddressActivated = { seat.window?.openOutside($0) }
        editor.readTable = { [weak app] in await app?.reader.words(of: $0, $1) }
        editor.onPDFPageLost = { loss in
            let words = switch loss {
            case .inTrash: "That page is in this notebook's trash. Restore it to go to it."
            case .gone: "That page isn't in this notebook."
            }
            seat.window?.banner = words
        }
        editor.readWords = { place, area, data in
            guard let bytes = await data() else { return nil }
            return await PDFWords.words(in: area, ofPage: place.page, of: bytes)
        }
        let toolbox = NotebookToolbox(
            editor: editor, notebook: id, name: { seat.window?.tabs.first { $0.id == id }?.name ?? name },
            reader: self.ask.reader, preferences: askPreferences, memory: self.ask.memory, history: self.ask.history, web: self.ask.web,
            open: { seat.window?.show($0) }
        )
        let ask = AskTab(
            session: AskSession(model: askPreferences.model, effort: askPreferences.effort, providers: app.providers, access: access),
            toolbox: toolbox, services: self.ask
        )
        ask.isLocked = library.locks.isLocked(id)
        ask.openMemory = { seat.window?.openMemories() }
        // Where it is now, should it have been moved as it opened.
        let place = library.path(of: id) ?? path
        return Tab(id: id, path: place, name: place == path ? name : LibraryStore.displayName(ofPath: place), editor: editor, ask: ask, seat: seat)
    }

    /// The ordinary close: the editor's final pass decides.
    func close(tabID: NotebookID) async {
        // One on its way into the notebook is made before it goes.
        await tasks.settleTicks()
        guard let tab = tabs.first(where: { $0.id == tabID }) else { return }
        // What takes its place is on screen before this one's canvas goes. With
        // another open that is the other: Home would be seen between them, and
        // the next rise out of its cover there. With none it is Home, once the
        // notebook is back in its cover, which it can't go to without a canvas.
        let isOnScreen = activeTabID == tabID && staged == tabID, next = isOnScreen ? neighbor(of: tabID) : nil
        defer { if goingHome == tabID { goingHome = nil } }
        if isOnScreen {
            if next == nil { goingHome = tabID }
            activeTabID = next
            for _ in 0..<(next == nil ? 75 : 25) where staged != next && activeTabID == next { try? await Task.sleep(for: .milliseconds(20)) }
            // Asked for again on its way, it stays, here or in another window.
            guard activeTabID != tabID, tabs.contains(where: { $0.id == tabID }) else { return }
        }
        // It goes to no other window from here on.
        tab.seat.isClosing = true
        defer { tab.seat.isClosing = false }
        switch await tab.editor.close() {
        case .clean:
            // Its place now: it may have been moved while it was saved.
            library.release(library.path(of: tabID) ?? tab.path)
            dropTab(tab)
            cloud.notebookClosed()
        case .dirty:
            // The tab stays open, because closing it would be the one way to
            // lose the pages that did not land.
            if isOnScreen, activeTabID == next { activeTabID = tabID }
            offerToDiscard(tab)
        }
    }

    func offerToDiscard(_ tab: Tab) {
        banner = "Couldn't save \(tab.name); retry, or discard the unsaved pages."
        discardableTabID = tab.id
    }

    /// The one after it, or before it when it is the last. Not one that is
    /// locked: closing a notebook is no reason to be asked for a passcode.
    private func neighbor(of id: NotebookID) -> NotebookID? {
        guard let at = tabs.firstIndex(where: { $0.id == id }) else { return nil }
        return (tabs[(at + 1)...] + tabs[..<at].reversed()).first { library.locks.isOpen($0.id) }?.id
    }

    /// The escape from a save that will not succeed: the checkout ends and
    /// the unsaved pages are abandoned on purpose.
    func discardAndClose(tabID: NotebookID) async {
        guard let tab = tabs.first(where: { $0.id == tabID }) else { return }
        await library.discard(tab.path)
        dropTab(tab)
        banner = nil
        discardableTabID = nil
    }

    private func dropTab(_ tab: Tab) {
        tab.ask.leave()
        present.closed(tab.id)
        if find.notebook == tab.id { find.close() }
        let next = neighbor(of: tab.id)
        tabs.removeAll { $0.id == tab.id }
        if activeTabID == tab.id { activeTabID = next }
        if discardableTabID == tab.id { discardableTabID = nil }
    }

    func dismissBanner() {
        banner = nil
        discardableTabID = nil
    }

    // MARK: Another iPad's changes

    /// The open tabs of notebooks that were renamed or moved, here or on
    /// another iPad, go by the new name.
    func follow(_ moved: [String: String]) {
        tabs = tabs.map { tab in
            guard let path = moved[tab.path] else { return tab }
            return Tab(id: tab.id, path: path, name: LibraryStore.displayName(ofPath: path), editor: tab.editor, ask: tab.ask, seat: tab.seat)
        }
    }

    /// An open notebook with changes waiting takes them: it is saved and
    /// closed, they go in, and it opens again where it was.
    func update(tabID: NotebookID) async {
        guard let index = tabs.firstIndex(where: { $0.id == tabID }) else { return }
        let ask = tabs[index].ask
        let front = activeTabID, left = front == tabID ? neighbor(of: tabID) : front
        // Closed and opened by the app, not left by its owner.
        let wasOpen = library.locks.isOpen(tabID)
        // The other screen is black while it is away.
        let presented = present.pause(tabID)
        defer { present.resume(presented) }
        await close(tabID: tabID)
        // One that could not be saved is still open, and has said so.
        guard !tabs.contains(where: { $0.id == tabID }) else { return }
        await cloud.syncNow()
        guard case .live(let path) = library.identities.resolve(tabID) else { return }
        if wasOpen { library.locks.open(tabID) }
        frontBeforeOpening = activeTabID
        await open(path: path, name: LibraryStore.displayName(ofPath: path))
        guard let at = tabs.firstIndex(where: { $0.id == tabID }) else { return }
        let tab = tabs.remove(at: at)
        tab.ask.takeUp(ask)
        tabs.insert(tab, at: min(index, tabs.count))
        // Where its owner went while it was away is where they stay.
        activeTabID = frontBeforeOpening == left ? front : frontBeforeOpening
    }

    // MARK: Links

    /// The one way a link leaves the app. What may is `WebAddress`'s to say:
    /// a web page or an email, and nothing else a file could hold.
    private func openOutside(_ address: WebAddress) {
        UIApplication.shared.open(address.url) { [weak self] opened in
            guard !opened else { return }
            self?.banner = address.isEmail
                ? "No app here can write to \(address.place). Touch and hold the link to copy the address."
                : "\(address.place) couldn't be opened. Touch and hold the link to copy it."
        }
    }

    private func activate(_ target: LinkTarget, reportedBy reporter: EditorViewModel?) {
        switch target {
        case .internalPage(let page):
            guard let reporter else { return }
            follow(page, in: reporter)
        case .externalPage(let notebookID, let page):
            guard identitiesReady else {
                banner = "Still loading your library."
                return
            }
            switch library.identities.resolve(notebookID) {
            case .live(let path):
                Task {
                    // A failed open has set its own banner.
                    guard let editor = await self.open(path: path, name: LibraryStore.displayName(ofPath: path)) else { return }
                    self.follow(page, in: editor)
                }
            case .trashed:
                banner = "That notebook is in the trash. Restore it to open the link."
            case .collided:
                banner = "That link points at two notebooks, so it can't open."
            case .missing:
                banner = "The linked page is no longer in your library."
            }
        }
    }

    /// Goes to a place an answer points to, in its own tab.
    func show(_ source: AskSource) { activate(.externalPage(notebook: source.notebook, page: source.page), reportedBy: nil) }

    /// Goes to a page a card is from.
    func show(_ page: PageID, of notebook: NotebookID) {
        Task {
            // Where the notebook is now: it may have been moved since the
            // library was last gone through.
            await refreshIdentities()
            activate(.externalPage(notebook: notebook, page: page), reportedBy: nil)
        }
    }

    // MARK: Flashcards

    #if DEBUG
    /// What a `-TNReview` shot does once Review is up, once.
    @ObservationIgnored private var hasStagedReview = false
    #endif

    func stageReview(_ pose: (ReviewShot) -> Void) {
        #if DEBUG
        guard let shot = LaunchScene.current.review, !hasStagedReview, cards.sitting != nil else { return }
        hasStagedReview = true
        pose(shot)
        #endif
    }

    /// Home, at Review, with the cards of `deck` or of the first due. A locked
    /// notebook open in another window is where its cards are, and that window
    /// comes to the front with it.
    func openReview(_ deck: NotebookID? = nil) {
        Task {
            if let deck {
                _ = try? await library.tree()
                if library.locks.isLocked(deck), let other = app.window(holding: deck), other !== self {
                    app.bring(other)
                    return other.openReview(deck)
                }
                let name = cards.locked.first { $0.id == deck }?.name ?? tabs.first { $0.id == deck }?.name ?? ""
                guard await lockDesk.letIn(to: deck, named: name, in: self) else { return }
            }
            await cards.reload()
            if cards.hasCards {
                isSettingsShown = false
                browser.section = .review
                // Sat down with before its notebook is left, so it stays open.
                if let deck { sit(with: deck) }
                activeTabID = nil
                cameToFront()
            }
            if let deck { library.locks.gaveUp(deck) }
        }
    }

    /// Asks which page of `notebook` to make cards from: the one being read
    /// where it is open.
    func askForCards(from notebook: NotebookID, named name: String) async {
        guard await asksOwner(of: notebook, named: name) else { return }
        let open = app.editor(of: notebook)
        let pages = if let open { open.navigatorPages.map(\.id) } else { await library.store.pages(of: notebook, .notebook) }
        guard !pages.isEmpty else {
            banner = "\(name) couldn't be read."
            return
        }
        cardsRequest = CardsRequest(id: notebook, name: name, pages: pages, page: open?.currentPageIndex ?? 0)
    }

    private func follow(_ page: PageID, in editor: EditorViewModel) {
        if !editor.scroll(to: page) {
            banner = "The linked page is no longer in your library."
        }
    }

    // MARK: Finding

    /// ⌘F: the search field in the library, and Find in an open notebook.
    func startFinding() {
        guard !isSettingsShown else { return }
        guard let tab = activeTab else {
            // Review has no field: Documents has it, once it is there.
            guard browser.section == .review else {
                searchAsks += 1
                return
            }
            browser.section = .documents
            Task { self.searchAsks += 1 }
            return
        }
        isArrangingChrome = false
        tab.editor.commitTextEditing()
        find.open(LibraryReader.Place(id: tab.id, name: tab.name, path: tab.path, isBoard: tab.editor.isWhiteboard, modified: .now, mark: 0, isAskers: true), in: tab.editor)
    }

    /// ⌘G and ⇧⌘G: another place, or Find itself where it is put away.
    func stepFinding(_ step: (NotebookFind) -> Void) {
        if find.notebook == nil { startFinding() } else { step(find) }
    }

    /// Opens the notebook a search found something in, at the place it
    /// found, which is marked for a moment.
    func open(_ result: LibrarySearch.Result) async {
        let match = result.match
        async let regions = reader.regions(of: match, in: result.place)
        // By its identity: it may have been renamed or moved since.
        guard case .live(let path) = library.identities.resolve(result.place.id) else {
            banner = "\(result.place.name) is no longer in your library."
            return
        }
        guard let editor = await open(path: path, name: LibraryStore.displayName(ofPath: path)) else { return }
        if !editor.show(await regions, on: match.page) { banner = "That page is no longer in \(result.place.name)." }
    }

    /// The page a tag is on, in whichever notebook that is.
    func open(_ place: TagPlace) async {
        guard case .live(let path) = library.identities.resolve(place.document.id) else {
            banner = "\(place.document.name) is no longer in your library."
            return
        }
        guard let editor = await open(path: path, name: LibraryStore.displayName(ofPath: path)) else { return }
        if !editor.scroll(to: place.page) { banner = "That page is no longer in \(place.document.name)." }
    }

    // MARK: Tasks

    /// The page a task is on, with the task marked for a moment.
    func open(_ task: HomeTask) async {
        async let region = reader.region(of: task)
        guard case .live(let path) = library.identities.resolve(task.place.id) else {
            banner = "\(task.place.name) is no longer in your library."
            return
        }
        guard let editor = await open(path: path, name: LibraryStore.displayName(ofPath: path)) else { return }
        if !editor.show([await region].compactMap(\.self), on: task.task.page) { banner = "That page is no longer in \(task.place.name)." }
    }

    // MARK: From window to window

    /// `notebook`, open already, in front, in whichever window has it.
    func goTo(_ notebook: NotebookID) {
        guard let holder = app.window(holding: notebook) else { return }
        // It is closing with its window. It opens here once it is saved.
        guard !holder.isGone else {
            Task { await self.open(notebook) }
            return
        }
        if holder !== self { app.bring(holder) }
        holder.activeTabID = notebook
    }

    /// `notebook` in a window of its own, from here or from the library. One that
    /// is open in another window has one: it comes to the front.
    func moveTab(_ id: NotebookID, to place: Int) {
        guard let at = tabs.firstIndex(where: { $0.id == id }), at != place, tabs.indices.contains(place) else { return }
        var order = tabs
        order.insert(order.remove(at: at), at: place)
        tabs = order
    }

    func closeOthers(than id: NotebookID?) async {
        for other in tabs.map(\.id) where other != id { await close(tabID: other) }
    }

    /// The open notebook under another name. Its tab follows, as it does when it
    /// is renamed on Home.
    func rename(_ id: NotebookID, to name: String) {
        guard let path = library.path(of: id) else { return }
        changeLibrary { [browser] in
            await browser.rename(at: path, to: name)
            // Home says it where it is; here there is the banner.
            if let refusal = browser.refusal, self.activeTabID != nil { (self.banner, browser.refusal) = (refusal, nil) }
        }
    }

    func openInNewWindow(_ notebook: NotebookID) {
        if let holder = app.window(holding: notebook), holder !== self { return goTo(notebook) }
        app.openWindow(with: notebook, from: self)
    }

    /// The notebook `id` out of this window and into `other`, in front there, as
    /// it is: what isn't saved yet, its undo, its place and its conversation go
    /// with it, since the one that holds its ink is the same.
    func move(_ id: NotebookID, to other: Workspace) {
        guard other !== self, let at = tabs.firstIndex(where: { $0.id == id }), !tabs[at].seat.isClosing else { return }
        let tab = tabs[at]
        tab.editor.endToolUses()
        tab.editor.commitTextEditing()
        if find.notebook == id { find.close() }
        if cardsRequest?.id == id { cardsRequest = nil }
        if boardRequest?.id == id { boardRequest = nil }
        let isStuck = discardableTabID == id, said = banner
        if isStuck { dismissBanner() }
        // In front there before it isn't here, so its owner, who is moving it,
        // is not asked again.
        tabs.remove(at: at)
        tab.seat.window = other
        other.tabs.append(tab)
        other.isSettingsShown = false
        other.activeTabID = id
        if isStuck { (other.banner, other.discardableTabID) = (said, id) }
        if activeTabID == id { activeTabID = tabs.last { library.locks.isOpen($0.id) }?.id }
    }

    /// Whether `notebook` is on its way out, by its tab or with the window.
    func isClosing(_ notebook: NotebookID) -> Bool { isGone || tabs.first { $0.id == notebook }?.seat.isClosing == true }

    /// `notebook` in this window, from whichever has it or from the library.
    func take(_ notebook: NotebookID) async {
        guard await app.whenReady(), !isGone else { return }
        guard let other = app.window(holding: notebook), other !== self, !other.isGone else {
            await self.open(notebook)
            return
        }
        // Not from under a pen that is down on it.
        for _ in 0..<100 where app.editor(of: notebook)?.isUnderHand == true { try? await Task.sleep(for: .milliseconds(20)) }
        // It may have been closed, or have gone to a third, meanwhile.
        guard !isGone, let holder = app.window(holding: notebook), !holder.isGone, !holder.isClosing(notebook) else {
            await self.open(notebook)
            return
        }
        holder.move(notebook, to: self)
    }

    /// It is shown in `scene` from here on. It opens with `notebook`, or with what
    /// the scene had open before, and that is remembered from then on.
    func connect(to scene: UIWindowScene, asking notebook: NotebookID?) {
        self.scene = scene
        // Until it is told that it is in front, which it is in a moment.
        phase = .inactive
        let kept = WindowRecord(scene.session.userInfo)
        // A launch that is asked for something has it as it asked.
        let isStaged = LaunchHooks.arguments.contains { $0.hasPrefix("-TN") } && LaunchScene.current.windows == nil
        Task {
            if let notebook { await take(notebook) } else if let kept, !isStaged { await app.restore(kept, in: self) }
            isRemembering = !isStaged
            remember()
        }
    }

    /// Opens again what the window had open, the one that was in front first.
    /// What has gone, is in the trash, can't be read or is open by now in
    /// another window is left out, and nothing is said of it. One that is locked
    /// is behind its cover, where its owner is asked.
    func restore(_ record: WindowRecord) async {
        guard await app.whenReady() else { return }
        let before = Set(tabs.map(\.id)), front = record.front.map { [$0] } ?? []
        for id in front + record.notebooks where app.window(holding: id) == nil {
            guard !isGone, case .live(let path) = library.identities.resolve(id), app.opening[path] == nil else { continue }
            app.opening[path] = self
            // Said whether it is locked before anything of it is shown.
            if (try? await library.readLock(at: path)) != nil, case .opened(let notebook) = await library.checkout(path) {
                let tab = tab(for: notebook, from: path, named: LibraryStore.displayName(ofPath: path), isResting: id != record.front || activeTabID != nil)
                let earlier = record.notebooks.prefix { $0 != id }
                tabs.insert(tab, at: tabs.lastIndex { earlier.contains($0.id) || before.contains($0.id) }.map { $0 + 1 } ?? 0)
                if id == record.front, activeTabID == nil { activeTabID = id }
            }
            app.opening[path] = nil
        }
    }

    /// Kept with the scene, by what each notebook is and not where it is.
    private func remember() {
        guard isRemembering, !isGone, let session = scene?.session else { return }
        session.userInfo = WindowRecord(notebooks: tabs.map(\.id), front: activeTabID).info
    }

    /// The window has gone. What was under way in it stops, and its notebooks are
    /// saved and closed, as they are when the app is left. One that can't be saved
    /// stays open.
    func leave() async {
        isRemembering = false
        isSettingsShown = false
        lockDesk.closed(self)
        (cardsRequest, boardRequest) = (nil, nil)
        importTask?.cancel()
        closeExported()
        for tab in tabs {
            tab.editor.endToolUses()
            tab.editor.commitTextEditing()
        }
        activeTabID = nil
        // One that is on its way in is let in, and closed like the rest.
        var isStuck: Set<NotebookID> = []
        while true {
            if let tab = tabs.first(where: { !isStuck.contains($0.id) }) {
                await close(tabID: tab.id)
                if tabs.contains(where: { $0.id == tab.id }) { isStuck.insert(tab.id) }
            } else if app.opening.values.contains(where: { $0 === self }) {
                try? await Task.sleep(for: .milliseconds(10))
            } else {
                return
            }
        }
    }

    /// Kept, at Home, for the next scene and for whatever asks before there is one.
    func stays() {
        isGone = false
        library.locks.come(to: nil, in: id)
    }

    // MARK: Coming and going

    /// Its scene came to the front, or left it.
    func scenePhaseChanged(_ phase: ScenePhase) {
        let before = app.phase
        self.phase = phase
        // Control Center and the system's own question only make it inactive.
        if phase != .inactive {
            lockDesk.windowCame(toFront: phase == .active, self)
            present.check()
        }
        if phase != .active {
            // Leaving the foreground cancels every touch. A tool use the canvas
            // did not end, ends, so the tab is not wedged when it comes back.
            for tab in tabs { tab.editor.endToolUses() }
        }
        // Before the save: `.inactive` has usually started one, and the pass it
        // runs again must see the typed words. Not on `.inactive`, which Control
        // Center sends and often takes back.
        if phase == .background {
            for tab in tabs { tab.editor.commitTextEditing() }
        }
        app.phaseChanged(in: self, from: before)
    }

    /// The window sees the system draw light or dark. One that has left the
    /// screen is drawn both ways for the app switcher, which is no change of the
    /// hour for a window that is still on it.
    func sees(_ scheme: ColorScheme) {
        guard phase != .background || app.phase == .background else { return }
        app.colourScheme = scheme
    }

    /// Active tab first: the notebook the user was just writing in is the one
    /// whose pass has to fit inside the lease.
    var orderedEditors: [EditorViewModel] {
        guard let active = activeTab else { return tabs.map(\.editor) }
        return [active.editor] + tabs.filter { $0.id != active.id }.map(\.editor)
    }
}

/// The window a tab is in, for what its notebook asks of one.
@MainActor
final class TabSeat {
    weak var window: Workspace?
    /// It is being saved for the last time, and stays where it is until then.
    var isClosing = false
    init(_ window: Workspace) { self.window = window }
}

/// What a window has open, as its scene keeps it.
struct WindowRecord: Equatable {
    var notebooks: [NotebookID] = []
    var front: NotebookID?

    private static let key = "notebooks", frontKey = "front"

    init(notebooks: [NotebookID] = [], front: NotebookID? = nil) { (self.notebooks, self.front) = (notebooks, front) }

    /// Nil when it says nothing, or nothing this build can read.
    init?(_ info: [AnyHashable: Any]?) {
        guard let kept = info?[Self.key] as? [String] else { return nil }
        notebooks = kept.compactMap(UUID.init(uuidString:)).map(NotebookID.init(raw:))
        front = (info?[Self.frontKey] as? String).flatMap(UUID.init(uuidString:)).map(NotebookID.init(raw:))
        if notebooks.isEmpty { return nil }
    }

    var info: [String: Any] {
        var info: [String: Any] = [Self.key: notebooks.map(\.raw.uuidString)]
        if let front { info[Self.frontKey] = front.raw.uuidString }
        return info
    }
}
