import Foundation
import TNCore
import TNEditor
import TNLibrary
import TNModel

/// The process's launch arguments, which every `-TN…` hook reads: a
/// simulator run that opens on a theme, a sheet or a bar position needs no
/// taps to reach it, so a screenshot of it needs no hands.
///
/// Empty in Release. A hook is a developer's switch, written for one
/// screenshot and tested by none, and the build a person holds has no use
/// for one. `ContractStructureTests` keeps every read of the arguments here.
enum LaunchHooks {
    static var arguments: [String] {
        #if DEBUG
        ProcessInfo.processInfo.arguments
        #else
        []
        #endif
    }

    /// What follows `name` among them.
    static func value(after name: String) -> String? {
        let arguments = arguments
        guard let at = arguments.firstIndex(of: name), at + 1 < arguments.count else { return nil }
        return arguments[at + 1]
    }
}

/// The hooks that take a value, parsed once: what the theme screenshot
/// driver opens each shot on. `-TNTheme` is read by `AppDesk.launchChoice`,
/// beside the preference it overrides.
///
/// One sheet per launch, because two presented in one frame do not both
/// show. A value no case has is logged and ignored, as `-TNTheme`'s is.
struct LaunchScene: Equatable {
    enum Sheet: String {
        case settings, export, addPage, addPagePopover, paper, navigator, linkTarget
        case customize, editTemplate, saveTemplate

        /// The template picker, its editor, or a page being kept as one.
        var isOfTemplates: Bool { [.addPage, .paper, .customize, .editTemplate, .saveTemplate].contains(self) }
        /// Whether the seed saves some templates for it to show.
        var showsTemplates: Bool { isOfTemplates || self == .addPagePopover }
    }

    /// `-TNSheet <name>`. `navigator` is the pages sidebar widened into
    /// every page, which is no sheet but is reached the same way.
    var sheet: Sheet?
    /// `-TNLibrary documents|trash`.
    var section: LibrarySection?
    /// `-TNLayout grid|list`, shown without being saved.
    var layout: LibraryLayout?
    /// `-TNLibraryView tabs|sidebar|inspector`, shown without being saved.
    var presentation: LibraryPresentation?
    /// `-TNInspect <name>`: the inspector open on the notebook of that name.
    var inspect: String?
    /// `-TNTray`: the colors open off the toolbar.
    var tray = false
    /// `-TNAddColor`: the same, with a color being made for the first palette.
    var addColour = false
    /// `-TNToolSettings <pen or eraser mode>`: that tool in hand, its menu
    /// open off its cap.
    var toolSettings: ToolSettingsShot?
    /// `-TNWidths <pen>`: that pen in hand, the width control's bubble open
    /// with its thickness slider.
    var widths: ToolSettingsShot?
    /// `-TNSeed`: the library `Workspace.seed` builds.
    var seed = false
    /// `-TNEditor`: the seeded editor in front, with nothing open over it.
    var editor = false
    /// `-TNToolbar top|bottom|leading|trailing`: where the toolbar opens.
    var toolbar: ToolbarSlot?
    /// `-TNToolbarDrag top|bottom|leading|trailing`: the toolbar held
    /// mid-drag toward that slot, its slots showing.
    var toolbarDrag: ToolbarSlot?
    /// `-TNToolbarThrow`, with `-TNToolbarDrag`: a second after the bar is
    /// held, it is let go toward that slot at a flick's speed, and lands, so
    /// a recording of the landing needs no hands.
    var toolbarThrow = false
    /// `-TNPagePill`: the page count shown without a page being turned.
    var pagePill = false
    /// `-TNAsk docked|floating`: the Ask pane open, placed so without the
    /// placement being saved.
    var ask: AskPlacementShot?
    /// `-TNAskTour`, with `-TNAsk docked`: once the answer is in, the pane
    /// closed, opened, floated and docked by script, turned around twice in
    /// mid-flight, so a recording of its motion needs no hands.
    var askTour = false
    /// `-TNAskScript answered|streaming|noKey|working|thinking|asking|cited|markdown|markdownStreaming`:
    /// the assistant asks a script, with a key in memory, or with none. The
    /// ones from `working` on are `AskShots`': steps under way, a thought between them, a
    /// step that asks first, and an answer in, with the pages it names.
    var askScript: AskScriptShot?
    /// `-TNAskCards all|check|graph|flashcards|quiz|table|timeline|plan`: the
    /// docked pane open on a finished answer that holds that card, or one of
    /// each.
    var askCards: AskCardsShot?
    /// `-TNAskMenu model|context|steps`, with `-TNAsk`: the model's or the
    /// context's popover open, or a finished turn's steps opened out.
    var askMenu: AskMenuShot?
    /// `-TNAskSelection card|asked`, with `-TNSeed`: the ink on the page on
    /// screen lassoed and its Ask chosen, so the selection's card is up;
    /// `asked` presses its first quick question too, and the pane opens on
    /// the answer. The assistant is the script, as `-TNAskScript answered`.
    var askSelection: AskSelectionShot?
    /// `-TNWriting <page>[,card]`, with `-TNSeed`: a notebook of made-up
    /// handwriting open at that page with the lasso in hand, or with the ink
    /// on it lassoed and Writing pressed (`WritingShots`).
    var writing: WritingShot?
    /// `-TNToBoard ask|row|grid|column`, with `-TNSeed`: that notebook's
    /// dialog to turn it into a whiteboard, over Home or, with `-TNEditor`,
    /// over the notebook; or the whiteboard made of it, open.
    var toBoard: ToBoardShot?
    /// `-TNReview <shot>`, with `-TNSeed`: cards made from that notebook's
    /// writing, and Review open on them, or one being made (`StudyShots`).
    var review: ReviewShot?
    /// `-TNCalendar <shot>`, on a fresh install: a planner of made-up weeks,
    /// open, with a made-up calendar's events on it (`StudyShots`).
    var calendar: CalendarShot?
    /// `-TNOrganize <shot>[,<page>]`, with `-TNSeed`: a notebook of made-up
    /// lectures with side tabs, open at that page, and what the shot names over
    /// it, or Home's list of its tasks (`OrganizeShots`).
    var organize: OrganizeShot?
    /// `-TNLock home|ask|turnOn|delete|export|cover|tour`, with `-TNSeed`: two
    /// locked notebooks on Home, and what the shot names over it or over one
    /// of them, open (`LockShots`).
    var lock: LockShot?
    /// `-TNPresent <shot>`, with `-TNSeed`: made-up slides with My notes,
    /// presented, and what the shot names over them (`PresentShots`).
    var present: PresentShot?
    /// `-TNWindows <shot>` opens a second window over a seeded library
    /// (`WindowShots`).
    var windows: WindowsShot?
    /// `-TNOwner yes|canceled|canceledOnce|failed|off|none|touch|passcode`: who
    /// answers in place of Face ID; with `-TNLock` alone, someone who cancels.
    var owner: OwnerShot?
    /// `-TNWidgets home|night|tinted|lock|empty`, with `-TNSeed`: every widget
    /// on one screen, drawn of what the app leaves them of that library, with
    /// the cards of `-TNReview` and the tasks of `-TNOrganize` (`WidgetShots`).
    var widgets: WidgetShot?
    /// `-TNSiri made|wrote`, with `-TNSeed`: the card Siri shows for a new
    /// notebook, or its answer to what was written about limits, over a made-up
    /// wallpaper. `startClass`: that shortcut run on the seeded library, and
    /// what it left on the screen (`SiriShots`).
    var siri: SiriShot?
    /// `-TNSpotlight`: a test's library is in the simulator's Spotlight too.
    var spotlight = false
    /// A test's library leaves the simulator's widgets alone, but for the
    /// tests of the widgets.
    var leavesWidgets: Bool { testLibrary == nil || widgets != nil }
    /// `-TNInkTools <shot>`, with `-TNSmokeNotebook` on a fresh install: the
    /// ink tools drawn on the blank page by script, through the canvas's own
    /// Pencil entry points (`InkToolsShots.swift`).
    var inkTools: InkToolsShot?
    /// `-TNSettingsPage appearance|home|search|editor|pencil|assistant|cloud|about`,
    /// with `-TNSheet settings`: Settings opens on that page. A gesture's
    /// name, `squeeze` or another of `SettingsGesture`'s, opens Pencil &
    /// gestures with that gesture in front, `languages` the Search page with
    /// the languages pushed, and `claudeKey` and `openAIKey` the Assistant
    /// page with that key's sheet up. `cloudAccount`, `cloudService` and `cloudWebDAV` open Backup & sync
    /// with that service's page pushed, and `importDifferences` with the list
    /// of what came in differently, of a made-up import; `googleFonts`, `font` and
    /// `installFont` open Fonts with Google's list, or with the page of the
    /// font `-TNFont` names or its Install on iPad. `-TNFontSearch` and
    /// `-TNFontWords` type in the list's field and in the page's, and
    /// `-TNFontNetwork offline|half|<seconds>` has Google Fonts out of reach,
    /// stop halfway, or answer that much later. `-TNCloudFolder <path>` backs up to
    /// a folder on the Mac, and `-TNDeviceName <name>` names the iPad there.
    var settingsPage: SettingsPage?
    var settingsShot: SettingsShot?
    var font: String?
    var fontSearch: String?
    var fontWords: String?
    var fontNetwork: String?
    /// `-TNChatGPT signedIn|noPlan|signedOut|declined|ended`: the ChatGPT
    /// sign-in in that state, from records in memory with no account
    /// details, so a screenshot signs in to no one.
    var chatGPT: ChatGPTShot?
    /// `-TNSignInProbe`: the sign-in's page opened at the loopback
    /// listener's own redirect, as ChatGPT would send it back, to prove on
    /// a simulator that the page loads an http address on 127.0.0.1 and the
    /// listener hears it. Nothing is sent to OpenAI.
    var signInProbe = false
    /// `-TNPagesPanel`: the document menu, out of the open notebook's tab.
    var pagesPanel = false
    /// `-TNWhiteboard`: a whiteboard with ink on it, open.
    var whiteboard = false
    /// `-TNPalettePage`, with `-TNSeed`: one more notebook in the seed,
    /// "Palette", whose page carries the colors there are to begin with, as
    /// ink and as highlights, and typed text on ruled paper, opened in place of
    /// Homework's tab and last, so its tab is in front and both fit: the
    /// day and night screenshots of a page.
    var palettePage = false
    /// `-TNOwnAppearance light|dark`: the palette page's notebook keeps its
    /// own appearance, for the opt-out's screenshot. Saved with it, as the
    /// panel would save it.
    var ownAppearance: PageAppearance?
    /// `-TNEditorLayout topRow|classic`, shown without being saved.
    var editorLayout: EditorLayout?
    /// `-TNTabOverflow switcher|strip`, shown without being saved.
    var tabOverflow: TabOverflow?
    /// `-TNManyTabs`: with `-TNSeed`, ten notebooks open, so the tabs
    /// outgrow the top row.
    var manyTabs = false
    /// `-TNTabMenu`: the switcher's menu of open notebooks open.
    var tabMenu = false
    /// `-TNPull <points>`: the view held that far past the last page, or
    /// before the first for a negative number, so the pull's indicator shows without a finger. The runtime is held there by
    /// `EditorViewModel.holdPullForScreenshot`.
    var pull: Double?
    /// `-TNZoom <ratio>|max`: the page zoomed to that many times its fit, or
    /// as deep as it goes, around its first text box, so typed text can be
    /// read at a zoom without a pinch. The runtime is zoomed by
    /// `EditorViewModel.zoomForScreenshot`.
    var zoom: Double?
    /// `-TNRuler <degrees>`: the ruler out, turned that far, and its button on
    /// the bar after the lasso, shown without being saved.
    var ruler: Int?
    /// `-TNZoomWindow`: the zoom window out, and its button on the bar after
    /// the lasso, shown without being saved.
    var zoomWindow = false
    /// `-TNWheel <x>,<y>[,<place>]`: the wheel standing round that point of the
    /// canvas, each a share of its size, and pointed at that place, from 0. A
    /// simulator has no Pencil to squeeze.
    var wheel: WheelShot?
    /// `-TNPencil pro|second|usbC|first`: the Pencil the person says they have,
    /// kept as Settings keeps it. With one that cannot squeeze, a finger held
    /// still on the page opens the wheel, as its tip would.
    var pencil: PencilModel?
    /// `-TNNewMenu menu|notebook|whiteboard`: New's menu out from its button, on its
    /// list or turned over to a notebook's setup.
    var newMenu: NewMenuShot?
    /// `-TNMany <n>`, with `-TNSeed`: about that many more notebooks, in
    /// folders, each with something on its first page (`ManyShots`).
    var many: Int?
    /// `-TNHomeTour <steps>`, with `-TNSeed`: Home put through those moves by
    /// script (`LibraryView.tour`).
    var homeTour: String?
    /// `-TNReduceMotion`: as with Reduce Motion on, which is the simulator's to
    /// set and not a test's.
    var reducesMotion = false
    /// `-TNFolder <name>`: Home opens inside the folder of that name.
    var folder: String?
    /// `-TNCustomize <name>|new`: the look of Home's folder of that name
    /// being changed, or a new folder being made.
    var customize: String?
    /// `-TNSelect <name>`: Home choosing items, with the one of that name
    /// chosen.
    var select: String?
    /// `-TNArrange`: the chrome's edit mode open.
    var arrange = false
    /// `-TNArrangeDrag <control>`, with `-TNArrange`: that control carried
    /// to the end of the leading place and held there, the chrome making
    /// room for it.
    var arrangeDrag: ChromeItem?
    /// `-TNArranged`: the top row with undo and redo at the leading end, as
    /// the maintainer asked for, shown and never saved.
    var arranged = false
    /// `-TNPlaced <control>`: that control put back from the tray, shown and
    /// never saved.
    var placed: ChromeItem?

    /// `-TNRecording <file>`: a recording being made in the notebook in front,
    /// hearing the file; `-TNRecordingUnseen` leaves the sidebar shut, and
    /// `-TNRecorded` stops it once the file is over and plays it.
    var recording: String?
    /// `-TNPDF <file>`, with `-TNSeed` on a fresh install: the PDF the
    /// Lecture is read from, which opens in front, so one with an outline
    /// and links is a shot like any other.
    var pdf: String?
    /// `-TNImport <file>[:<file>...]`: the files opened as another app opens
    /// them here, once the library is there: a Word document, a deck, a PDF.
    var importing: [String] = []
    var recordsUnseen = false
    var recorded = false

    /// `-TNSearch <text>`, with `-TNSeed`: notebooks with handwriting, typed
    /// text, a PDF and a whiteboard to find it in (`FindShots`), and Home
    /// looking for it. `-TNOpenFound <n>` opens the nth page it found, from 1.
    var search: String?
    var openFound: Int?
    /// `-TNFind <text>`, with `-TNSeed`: those notebooks, the first of them
    /// open with Find looking for it.
    var find: String?

    /// A UI test gets a fresh library and palette, scoped to this identifier.
    var testLibrary: UUID?

    /// Empty in Release, where `LaunchHooks.arguments` is.
    static let current = LaunchScene(LaunchHooks.arguments)

    init(_ arguments: [String]) {
        func value<T>(_ flag: String, _ parse: (String) -> T?) -> T? {
            guard let index = arguments.firstIndex(of: flag), index + 1 < arguments.count else { return nil }
            let raw = arguments[index + 1]
            guard let parsed = parse(raw) else {
                TNLog.event(.lifecycle, "\(flag) names nothing it opens: \(raw)")
                return nil
            }
            return parsed
        }
        sheet = value("-TNSheet", Sheet.init(rawValue:))
        section = value("-TNLibrary") { ["documents": .documents, "trash": .trash][$0] }
        layout = value("-TNLayout", LibraryLayout.init(rawValue:))
        presentation = value("-TNLibraryView", LibraryPresentation.init(rawValue:))
        inspect = value("-TNInspect") { $0 }
        tray = arguments.contains("-TNTray")
        addColour = arguments.contains("-TNAddColor")
        toolSettings = value("-TNToolSettings", ToolSettingsShot.init(rawValue:))
        widths = value("-TNWidths", ToolSettingsShot.init(rawValue:))
        seed = arguments.contains("-TNSeed")
        editor = arguments.contains("-TNEditor")
        toolbar = value("-TNToolbar", ToolbarSlot.init(rawValue:))
        toolbarDrag = value("-TNToolbarDrag", ToolbarSlot.init(rawValue:))
        toolbarThrow = arguments.contains("-TNToolbarThrow")
        pagePill = arguments.contains("-TNPagePill")
        askCards = value("-TNAskCards", AskCardsShot.init(rawValue:))
        ask = value("-TNAsk", AskPlacementShot.init(rawValue:)) ?? (askCards != nil ? .docked : nil)
        askTour = arguments.contains("-TNAskTour")
        askSelection = value("-TNAskSelection", AskSelectionShot.init(rawValue:))
        inkTools = value("-TNInkTools", InkToolsShot.init(rawValue:))
        writing = value("-TNWriting", WritingShot.init(_:))
        toBoard = value("-TNToBoard", ToBoardShot.init(rawValue:))
        review = value("-TNReview", ReviewShot.init(rawValue:))
        calendar = value("-TNCalendar", CalendarShot.init(rawValue:))
        organize = value("-TNOrganize", OrganizeShot.init(_:))
        siri = value("-TNSiri", SiriShot.init(rawValue:))
        spotlight = arguments.contains("-TNSpotlight")
        widgets = value("-TNWidgets", WidgetShot.init(rawValue:))
        if widgets != nil {
            review = review ?? .question
            organize = organize ?? OrganizeShot("homeTasks")
        }
        lock = value("-TNLock", LockShot.init(rawValue:))
        present = value("-TNPresent", PresentShot.init(rawValue:))
        windows = value("-TNWindows", WindowsShot.init(rawValue:))
        owner = value("-TNOwner", OwnerShot.init(rawValue:)) ?? (lock == nil ? nil : lock == .tour ? .yes : .canceled)
        testLibrary = value("-TNTestLibrary", UUID.init(uuidString:))
        settingsShot = value("-TNSettingsPage", SettingsShot.init(rawValue:))
        settingsPage = settingsShot?.page
        font = value("-TNFont") { $0 }
        fontSearch = value("-TNFontSearch") { $0 }
        fontWords = value("-TNFontWords") { $0 }
        fontNetwork = value("-TNFontNetwork") { $0 }
        chatGPT = value("-TNChatGPT", ChatGPTShot.init(rawValue:))
        signInProbe = arguments.contains("-TNSignInProbe")
        askScript = value("-TNAskScript", AskScriptShot.init(rawValue:)) ?? (ask != nil || askSelection != nil ? .answered : nil)
        askMenu = value("-TNAskMenu", AskMenuShot.init(rawValue:))
        pagesPanel = arguments.contains("-TNPagesPanel")
        whiteboard = arguments.contains("-TNWhiteboard")
        recording = value("-TNRecording") { $0 }
        pdf = value("-TNPDF") { $0 }
        importing = value("-TNImport") { $0.split(separator: ":").map(String.init) } ?? []
        recordsUnseen = arguments.contains("-TNRecordingUnseen")
        recorded = arguments.contains("-TNRecorded")
        search = value("-TNSearch") { $0 }
        openFound = value("-TNOpenFound") { Int($0) }
        find = value("-TNFind") { $0 }
        palettePage = arguments.contains("-TNPalettePage")
        ownAppearance = value("-TNOwnAppearance", PageAppearance.init(rawValue:))
        editorLayout = value("-TNEditorLayout", EditorLayout.init(rawValue:))
        tabOverflow = value("-TNTabOverflow", TabOverflow.init(rawValue:))
        manyTabs = arguments.contains("-TNManyTabs")
        tabMenu = arguments.contains("-TNTabMenu")
        pull = value("-TNPull") { Double($0) }
        zoom = value("-TNZoom") { $0 == "max" ? .infinity : Double($0) }
        ruler = value("-TNRuler") { Int($0) }
        zoomWindow = arguments.contains("-TNZoomWindow")
        wheel = value("-TNWheel", WheelShot.init(_:))
        pencil = value("-TNPencil", PencilModel.init(rawValue:))
        newMenu = value("-TNNewMenu", NewMenuShot.init(rawValue:))
        many = value("-TNMany") { Int($0) }
        reducesMotion = arguments.contains("-TNReduceMotion")
        homeTour = value("-TNHomeTour") { $0 }
        folder = value("-TNFolder") { $0 }
        customize = value("-TNCustomize") { $0 }
        select = value("-TNSelect") { $0 }
        arrangeDrag = value("-TNArrangeDrag", ChromeItem.init(rawValue:))
        arrange = arguments.contains("-TNArrange") || arrangeDrag != nil
        arranged = arguments.contains("-TNArranged")
        placed = value("-TNPlaced", ChromeItem.init(rawValue:))
    }

    /// Whether the shot is of the editor rather than the library.
    var opensEditor: Bool {
        editor || whiteboard || tray || toolSettings != nil || widths != nil || (sheet != nil && sheet != .settings)
            || toolbar != nil || toolbarDrag != nil || pagePill || ask != nil || pagesPanel || recording != nil || tabMenu || pull != nil || zoom != nil
            || arrange || arranged || wheel != nil || ruler != nil || zoomWindow || writing != nil || organize?.opensEditor == true
            || lock == .cover || lock == .tour || present != nil || (windows != nil && windows != .kept)
    }
}

extension EditorArrangement {
    /// `-TNArranged`'s: undo and redo moved to the leading end, after the
    /// pages, in the top row, where Classic already has them.
    static var historyLeading: EditorArrangement {
        var shown = builtIn
        for layout in EditorLayout.allCases {
            for item in [ChromeItem.undo, .redo] {
                shown[layout].move(item, to: .leading, at: .max)
            }
        }
        return shown
    }

    /// `-TNPlaced`'s: the built-in with `item` where a tap in the tray puts it.
    static func placing(_ item: ChromeItem) -> EditorArrangement {
        var shown = builtIn
        for layout in EditorLayout.allCases {
            let (place, index) = putBack(item, in: shown[layout], layout: layout)
            shown[layout].move(item, to: place, at: index)
        }
        return shown
    }
}

/// Where a `-TNWheel` shot opens the wheel, and what it points at.
struct WheelShot: Equatable {
    let x: Double
    let y: Double
    let place: Int?

    init?(_ words: String) {
        let numbers = words.split(separator: ",").compactMap { Double($0) }
        guard numbers.count == 2 || numbers.count == 3 else { return nil }
        x = numbers[0]
        y = numbers[1]
        place = numbers.count == 3 ? Int(numbers[2]) : nil
    }
}

/// Which page of New's menu a `-TNNewMenu` shot opens on.
enum NewMenuShot: String {
    case menu, notebook, whiteboard

    var page: NewMenu.Page {
        switch self {
        case .menu: .menu
        case .notebook: .notebook
        case .whiteboard: .whiteboard
        }
    }
}

/// Where a `-TNAsk` shot places the pane.
enum AskPlacementShot: String {
    case docked, floating
}

/// What a `-TNAsk` shot's conversation shows.
enum AskScriptShot: String {
    case answered, streaming, noKey
    case working, thinking, asking, cited
    /// An answer with everything Markdown has, whole and as it comes.
    case markdown, markdownStreaming
}

/// What a `-TNAskMenu` shot opens in the pane.
enum AskMenuShot: String {
    case model, context, steps

    /// How long after the pane a popover is asked for, in seconds: once the
    /// script's answer is in.
    static let wait = 5.0
}

/// What a `-TNSettingsPage` shot opens: a page, a gesture's page pushed on
/// the page of them, or a key's sheet over the Assistant page.
enum SettingsShot: String {
    case appearance, home, search, languages, editor, pencil, assistant, about
    case squeeze, squeezeAndWrite, doubleTap, holdStill
    case scribble, circle, drawAndHold
    case twoFingers, threeFingers, fingerDoubleTap
    case claudeKey, openAIKey
    case cloud, cloudAccount, cloudService, cloudWebDAV, importDifferences
    case fonts, googleFonts, font, installFont

    var page: SettingsPage {
        switch self {
        case .appearance: .appearance
        case .home: .home
        case .search, .languages: .search
        case .editor: .editor
        case .pencil, .squeeze, .squeezeAndWrite, .doubleTap, .holdStill, .scribble, .circle, .drawAndHold,
             .twoFingers, .threeFingers, .fingerDoubleTap: .pencil
        case .assistant, .claudeKey, .openAIKey: .assistant
        case .cloud, .cloudAccount, .cloudService, .cloudWebDAV, .importDifferences: .cloud
        case .fonts, .googleFonts, .font, .installFont: .fonts
        case .about: .about
        }
    }

    /// The gesture it has in front, on the page of them.
    var gesture: SettingsGesture? { SettingsGesture(rawValue: rawValue) }
}

/// Which cards a `-TNAskCards` shot's answer holds.
enum AskCardsShot: String {
    case all, check, graph, flashcards, quiz, table, timeline, plan
}

/// Which state a `-TNChatGPT` shot shows the sign-in in.
enum ChatGPTShot: String {
    case signedIn, noPlan, signedOut, declined, ended
}

/// How far a `-TNAskSelection` shot goes.
enum AskSelectionShot: String {
    case card, asked
}

/// A tool whose menu a `-TNToolSettings` shot opens on: a pen, paint bucket,
/// or one of the eraser's modes.
enum ToolSettingsShot: String {
    case fountain, ball, brush, bucket, highlighter, stroke, standard, precision

    /// What the menu's cap is taken up from: the pen's for paint bucket.
    var kind: ToolPalette.Kind {
        switch self {
        case .fountain, .bucket: .ink(.fountain)
        case .ball: .ink(.ball)
        case .brush: .ink(.brush)
        case .highlighter: .ink(.highlighter)
        case .stroke, .standard, .precision: .eraser
        }
    }

    @MainActor func take(_ editor: EditorViewModel) {
        switch self {
        case .stroke: editor.selectEraser(.stroke)
        case .standard: editor.selectEraser(.standard)
        case .precision: editor.selectEraser(.precision)
        case .bucket: editor.selectBucket()
        case .fountain, .ball, .brush, .highlighter: editor.select(kind)
        }
    }
}
