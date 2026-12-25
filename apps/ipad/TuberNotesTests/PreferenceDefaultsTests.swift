import Foundation
import Testing
@testable import TNAssistant
@testable import TNEditor
@testable import TNLibrary
@testable import TNModel
@testable import TNNotebook
@testable import TNRender
@testable import TuberNotes

/// One preference the app keeps, with values it can hold: saved through
/// `PreferenceDefaults` under its key and read back, through the real
/// property list encoder and decoder.
struct KeptPreference: Sendable {
    let key: String
    /// The type the app builds the key's `PreferenceDefaults` with, as its
    /// source spells it.
    let type: String
    /// Every value that did not come back as itself, described.
    let roundTrip: @Sendable (UserDefaults) -> [String]

    init<Value: Codable & Equatable & Sendable>(_ key: String, _ values: [Value]) {
        self.key = key
        type = String(describing: Value.self)
        roundTrip = { defaults in
            let store = PreferenceDefaults<Value>(key: key, defaults)
            var failures: [String] = []
            for value in values {
                // Asked first, so a value the encoder refuses is a failed
                // test rather than the trap `save` would be.
                do {
                    _ = try PreferenceDefaults<Value>.encoded(value)
                } catch {
                    failures.append("\(key) refuses \(value): \(error)")
                    continue
                }
                store.save(value)
                if store.load() != value { failures.append("\(key) read \(String(describing: store.load())) back for \(value)") }
            }
            return failures
        }
    }
}

/// Every preference the app builds, with values each can hold.
/// `ContractStructureTests` holds this list to the app's, key by key and
/// type by type, so a preference joining the app joins it too.
enum PreferenceRoundTrip {
    static let kept: [KeptPreference] = [
        KeptPreference("tn.toolPalette", palettes),
        KeptPreference("tn.colors", colors),
        KeptPreference("tn.libraryView", libraryViews),
        KeptPreference("tn.theme", [ThemeChoice.system] + Theme.presets.map { ThemeChoice.preset($0.id) }),
        KeptPreference("tn.pages", PagesSetting.allCases.map(PagesRecord.init(setting:))),
        KeptPreference("tn.scrolling", PageScrolling.allCases + [
            PageScrolling(direction: .vertical, turning: .continuous, stopsAtEdge: false, hasRoomPastEnd: false),
            PageScrolling(direction: .horizontal, turning: .onePage, pullsToAddPage: false),
        ]),
        KeptPreference("tn.drawAndHold", [true, false].flatMap { isOn in
            HoldTime.allCases.map { DrawAndHold(isOn: isOn, hold: $0) }
        } + [DrawAndHold(isOn: true, hold: .standard, shapes: ShapeFamilies(snapsAngles: false, arcs: false, circles: false))]),
        KeptPreference("tn.penGestures", [true, false].flatMap { isOn in
            [true, false].flatMap { scribble in
                [true, false].flatMap { wide in
                    [true, false].map { circle in
                        PenGestures(isOn: isOn, scribbleToErase: scribble, scribbleTakesShapesAndHighlights: wide, circleToSelect: circle)
                    }
                }
            }
        }),
        KeptPreference("tn.pencil", pencils),
        KeptPreference("tn.lasso", LassoSensitivity.allCases.flatMap { sensitivity in
            SqueezeTool.allCases.map { LassoOptions(sensitivity: sensitivity, squeezed: $0) }
        } + [LassoOptions(), LassoOptions(linesUp: false)]),
        KeptPreference("tn.fingerGestures", FingerTapEffect.allCases.flatMap { two in
            FingerTapEffect.allCases.flatMap { three in
                FingerDoubleTapEffect.allCases.map { FingerGestures(FingerTaps(two: two, three: three, double: $0)) }
            }
        }),
        KeptPreference("tn.dateStamp", DateStamp.allCases.map(DateStampRecord.init(stamp:))),
        KeptPreference("tn.recording", [RecordingOptions(), RecordingOptions(language: "es-ES")]),
        KeptPreference("tn.reading", [ReadingOptions(), ReadingOptions(languages: ["es", "en"], oldOnlyWhileCharging: true)]),
        KeptPreference("tn.reminder", [ReminderRecord(), ReminderRecord(isOn: true, minutes: 0), ReminderRecord(isOn: true, minutes: 1_439)]),
        KeptPreference("tn.calendars", [CalendarChoice(on: []), CalendarChoice(on: ["b", "a"])]),
        KeptPreference("tn.lock", LockAgain.allCases.map(LockRecord.init(again:))),
        KeptPreference("tn.spotlight", [true, false].map(SpotlightRecord.init(isOn:))),
        KeptPreference("tn.windows", [true, false].map(WindowsRecord.init(isRestoring:))),
        KeptPreference("tn.present", PresentMode.allCases.flatMap { mode in [nil, true, false].map { PresentOptions(mode: mode, showsNotes: $0) } }),
        KeptPreference("tn.export", BoardExportStyle.allCases.map(BoardExportRecord.init(style:))),
        KeptPreference("tn.templates", [RecentTemplates()] + TemplateStyle.allCases.map { style in
            var recent = RecentTemplates()
            recent.use(style.template)
            recent.use(PageTemplate(.grid, spacing: 31, color: .dark))
            return recent
        }),
        KeptPreference("tn.assistant", AskModel.allCases.flatMap { model in
            AskPlacement.allCases.map { AskPreferencesRecord(model: model, placement: $0) }
        }),
        KeptPreference("tn.editorChrome", EditorLayout.allCases.flatMap { layout in
            TabOverflow.allCases.map { EditorChromeOptions(layout: layout, tabOverflow: $0) }
        } + [EditorChromeOptions(layout: .topRow, tabOverflow: .switcher, showsPageNumber: false)]),
        KeptPreference("tn.editorArrangement", arrangements),
        KeptPreference("tn.backgroundRemoval", BackgroundRemoval.Choice.allCases.map { model in
            var options = BackgroundRemovalOptions()
            options.model = model
            options.adjustments.tolerance = 63
            options.adjustments.feather = 4.25
            options.adjustments.protectInterior = true
            return options
        }),
        KeptPreference("tn.cloud", [CloudRecord()] + CloudKind.allCases.map { kind in
            CloudRecord(connections: [
                .init(kind: kind, syncs: true, copiesPDFs: true, bookmark: Data([1, 2]), finished: Date(timeIntervalSinceReferenceDate: 5)),
            ], usesCellular: true, deviceName: "Desk")
        }),
    ]

    /// The built-in; undo and redo at the leading end; and every control
    /// a layout can leave out in its tray, with its places empty.
    private static var arrangements: [EditorArrangement] {
        var emptied = EditorArrangement.builtIn
        for layout in EditorLayout.allCases {
            for item in EditorArrangement.items(of: layout) where EditorArrangement.canLeaveOut(item, in: layout) {
                emptied[layout].move(item, to: .tray, at: 0)
            }
        }
        return [.builtIn, .historyLeading, emptied]
    }

    /// The built-in, and one with every map holding something.
    private static var palettes: [ToolPaletteRecord] {
        var changed = ToolPaletteRecord.builtIn
        changed.lastKind = .text
        changed.eraserMode = .precision
        let red = ToolColor(rgba: RGBA8(red: 0xC0, green: 0x20, blue: 0x20, alpha: 0xFF))
        changed.recentColors = [red]
        changed.swatches[SwatchKey(.system, .pen)] = [red, red, red, red]
        changed.swatches[SwatchKey(.preset(Theme.presets[1].id), .highlighter)] = [red]
        changed.eraserOptions = EraserOptions(highlighterOnly: true, switchesBack: true)
        return [.builtIn, changed]
    }

    /// The seed, everything deleted, and one with a highlight set.
    private static var colors: [ColorRecord] {
        let green = PaletteColor(.green, highlight: .yellow)
        return [ColorRecord(), ColorRecord(palettes: [], toolbar: []), ColorRecord(palettes: [.everyday, ColorPalette(name: "Lecture", colors: [green])], toolbar: [green])]
    }

    private static var libraryViews: [LibraryViewOptions] {
        var views: [LibraryViewOptions] = []
        for presentation in LibraryPresentation.allCases {
            for layout in [LibraryLayout.grid, .list] {
                for sortKey in LibrarySortKey.allCases {
                    views.append(LibraryViewOptions(presentation: presentation, layout: layout, sortKey: sortKey, ascending: sortKey.defaultAscending))
                }
            }
        }
        views.append(LibraryViewOptions(newNotebook: NotebookSetup(geometry: PageGeometry(width: 595, height: 842), paper: .lined)))
        for choice in NewDoubleTap.allCases {
            views.append(LibraryViewOptions(newDoubleTap: choice))
        }
        return views
    }

    private static var pencils: [PencilBindingsRecord] {
        [
            .builtIn,
            PencilBindingsRecord(effects: [.doubleTap: .toggle(.ink(.fountain), .eraser), .squeeze: .select(.erase(.standard))]),
            PencilBindingsRecord(effects: [.doubleTap: .nothing, .squeeze: .undo, .holdStill: .wheel]),
        ]
    }
}

/// The crash this suite exists for: choosing a pages setting trapped,
/// because the setting saved as one string, which the encoder refuses at the
/// top of a property list.
@Suite("Every preference, kept")
struct PreferenceRoundTripTests {
    @Test("Every value of every preference saves and reads back as itself", arguments: PreferenceRoundTrip.kept.map(\.key))
    func roundTrip(key: String) throws {
        let kept = try #require(PreferenceRoundTrip.kept.first { $0.key == key })
        let name = "tn.roundTripTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        for failure in kept.roundTrip(defaults) {
            Issue.record(Comment(rawValue: failure))
        }
    }

    @Test("An older scrolling preference keeps its layout and enables both edge settings")
    func scrollingBeforeEdgeSettings() throws {
        let record = ["direction": "vertical", "turning": "continuous"]
        let bytes = try PropertyListEncoder().encode(record)
        let decoded = try PropertyListDecoder().decode(PageScrolling.self, from: bytes)
        #expect(decoded == PageScrolling(direction: .vertical, turning: .continuous))
        #expect(decoded.stopsAtEdge && decoded.hasRoomPastEnd)
    }

    @Test("A preference that is one bare string is refused by the encoder")
    func bareValueIsRefused() {
        // What `tn.pages` was. Kept so the reason for `PagesRecord` stays
        // true of the encoder this build links: if it ever writes a bare
        // value, the record can go.
        #expect(throws: (any Error).self) { try PreferenceDefaults<PagesSetting>.encoded(.light) }
    }
}

/// A domain of its own per use, torn down after it, so a run leaves the
/// machine holding nothing it did not start with.
private func withStore(_ body: (PreferenceDefaults<ThemeChoice>, UserDefaults) -> Void) {
    let name = "tn.themeTests.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: name)!
    body(PreferenceDefaults(key: "tn.theme", defaults), defaults)
    defaults.removePersistentDomain(forName: name)
}

/// One preference, the theme choice, written and read back whole.
@Suite("A preference")
struct PreferenceDefaultsTests {
    @Test("An unset preference is no choice at all")
    func absent() {
        withStore { themes, _ in
            #expect(themes.load() == nil)
        }
    }

    @Test("Every choice the app can make comes back as itself")
    func roundTrip() {
        let choices = [ThemeChoice.system] + Theme.presets.map { ThemeChoice.preset($0.id) }
        for choice in choices {
            withStore { themes, _ in
                themes.save(choice)
                #expect(themes.load() == choice)
            }
        }
    }

    @Test("Bytes that are not a choice are not repaired into one")
    func rubbish() {
        withStore { themes, defaults in
            defaults.set(Data([0x00, 0x01]), forKey: "tn.theme")
            #expect(themes.load() == nil)
        }
    }

    @Test("A saved palette whose text style names another face opens on the built-in")
    @MainActor
    func paletteNamingAnotherFace() throws {
        let name = "tn.paletteTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let palettes = PreferenceDefaults<ToolPaletteRecord>(key: "tn.toolPalette", defaults)
        var saved = ToolPaletteRecord.builtIn
        saved.lastKind = .text
        palettes.save(saved)
        #expect(ToolPalette(store: palettes).record == saved)

        let bytes = try #require(defaults.data(forKey: "tn.toolPalette"))
        var plist = try #require(try PropertyListSerialization.propertyList(from: bytes, format: nil) as? [String: Any])
        var text = try #require(plist["text"] as? [String: Any])
        var style = try #require(text["style"] as? [String: Any])
        #expect(style["font"] as? String == "system")
        style["font"] = "Georgia"
        text["style"] = style
        plist["text"] = text
        defaults.set(try PropertyListSerialization.data(fromPropertyList: plist, format: .binary, options: 0), forKey: "tn.toolPalette")
        #expect(palettes.load() == nil)
        #expect(ToolPalette(store: palettes).record == .builtIn)
    }
}

/// The Pencil's bindings, through the real property list and nothing else.
@Suite("The Pencil's bindings, kept")
@MainActor
struct PencilPreferenceTests {
    @Test("Every gesture's effect comes back whole, and bytes that are not a record are the built-in")
    func roundTrip() {
        let name = "tn.pencilTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let store = PreferenceDefaults<PencilBindingsRecord>(key: "tn.pencil", defaults)
        let bindings = PencilBindings(store: store)
        bindings.bind(.doubleTap, to: .toggle(.ink(.fountain), .eraser))
        bindings.bind(.squeeze, to: .select(.erase(.standard)))

        let reopened = PencilBindings(store: store)
        #expect(reopened.effect(for: .doubleTap) == .toggle(.ink(.fountain), .eraser))
        #expect(reopened.effect(for: .squeeze) == .select(.erase(.standard)))

        defaults.set(Data([0x00, 0x01]), forKey: "tn.pencil")
        #expect(store.load() == nil)
        #expect(PencilBindings(store: store).effect(for: .doubleTap) == .eraserAndBack)
    }

    private func read<Value: Codable & Sendable>(_ value: Value.Type, _ kept: [String: Any]) throws -> Value {
        try PropertyListDecoder().decode(Value.self, from: PropertyListSerialization.data(fromPropertyList: kept, format: .binary, options: 0))
    }

    @Test("What a build before the wheel kept of the squeeze's lasso and the fingers still says what it did")
    func fromBefore() throws {
        #expect(try read(LassoOptions.self, ["sensitivity": 6, "squeezeToLasso": true, "squeezeShape": "rectangle"]) == LassoOptions(sensitivity: .medium, squeezed: .boxLasso))
        #expect(try read(LassoOptions.self, ["sensitivity": 0, "squeezeToLasso": true, "squeezeShape": "freehand"]).squeezed == .lasso)
        let off = try read(LassoOptions.self, ["sensitivity": 0, "squeezeToLasso": false, "squeezeShape": "rectangle", "lineUp": false])
        #expect(off.squeezed == .nothing && !off.linesUp)
        #expect(LassoOptions().squeezed == .lasso, "as it comes to someone who kept nothing")

        #expect(try read(FingerGestures.self, ["undoesByTap": true]).taps == .builtIn)
        #expect(try read(FingerGestures.self, ["undoesByTap": false]).taps == FingerTaps(two: .nothing))
    }

    @Test("Each choice comes back out as it went in, over any before it")
    func setting() {
        var lasso = LassoOptions(), fingers = FingerGestures()
        for squeezed in SqueezeTool.allCases + SqueezeTool.allCases.reversed() {
            lasso.squeezed = squeezed
            #expect(lasso.squeezed == squeezed)
        }
        for two in FingerTapEffect.allCases + FingerTapEffect.allCases.reversed() {
            fingers.taps.two = two
            #expect(fingers.taps == FingerTaps(two: two))
        }
        #expect(fingers == FingerGestures(), "back as it came, it is the value that comes")
    }
}

/// The library's view options under their own key: a record from before
/// the arrangement joined it opens on the built-in, whole.
@Suite("The library view preference")
@MainActor
struct LibraryViewPreferenceTests {
    @Test("A saved record with no arrangement is a record this build cannot read")
    func olderRecordOpensOnTheBuiltIn() throws {
        let name = "tn.libraryViewTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let views = PreferenceDefaults<LibraryViewOptions>(key: "tn.libraryView", defaults)

        let saved = LibraryViewOptions(presentation: .tabs, layout: .list, sortKey: .name, ascending: true)
        views.save(saved)
        #expect(views.load() == saved)

        let bytes = try #require(defaults.data(forKey: "tn.libraryView"))
        var plist = try #require(try PropertyListSerialization.propertyList(from: bytes, format: nil) as? [String: Any])
        plist["presentation"] = nil
        defaults.set(try PropertyListSerialization.data(fromPropertyList: plist, format: .binary, options: 0), forKey: "tn.libraryView")
        // Nil is what `LibraryBrowser.init` replaces with the built-in, whole.
        #expect(views.load() == nil)
    }
}

/// The editor's layout and its tab overflow, one record under one key.
@Suite("The editor chrome preference")
@MainActor
struct EditorChromePreferenceTests {
    @Test("The layout and the overflow are read whole, or the record is the built-in")
    func readWholeOrNotAtAll() throws {
        let name = "tn.editorChromeTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let store = PreferenceDefaults<EditorChromeOptions>(key: "tn.editorChrome", defaults)
        #expect(store.load() == nil, "nothing saved opens on the built-in")
        #expect(EditorChromeOptions.builtIn == EditorChromeOptions(layout: .topRow, tabOverflow: .switcher))

        let saved = EditorChromeOptions(layout: .classic, tabOverflow: .strip)
        store.save(saved)
        #expect(store.load() == saved)

        let bytes = try #require(defaults.data(forKey: "tn.editorChrome"))
        let plist = try #require(try PropertyListSerialization.propertyList(from: bytes, format: nil) as? [String: Any])
        func write(_ record: [String: Any]) throws {
            defaults.set(try PropertyListSerialization.data(fromPropertyList: record, format: .binary, options: 0), forKey: "tn.editorChrome")
        }
        var missing = plist
        missing["tabOverflow"] = nil
        try write(missing)
        #expect(store.load() == nil, "a record short of a field is one this build cannot read")
        var unknown = plist
        unknown["layout"] = "sideways"
        try write(unknown)
        #expect(store.load() == nil, "a layout this build has no case for is unreadable, not a guess")
    }
}

/// Pull to add page, Show page number and Line up items, each a field that
/// joined a record people already have saved.
@Suite("Preferences that joined a saved record")
struct JoinedPreferenceTests {
    @Test("A record saved before the field was there reads with it on, and off is kept")
    func anOlderRecordReadsOn() throws {
        func reread<Value: Codable & Equatable>(_ value: Value, without field: String) throws -> Value {
            let object = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(value)) as? [String: Any])
            #expect(object[field] != nil, "off is written")
            #expect(try JSONDecoder().decode(Value.self, from: JSONEncoder().encode(value)) == value)
            return try JSONDecoder().decode(Value.self, from: JSONSerialization.data(withJSONObject: object.filter { $0.key != field }))
        }
        let scrolling = PageScrolling(direction: .vertical, turning: .continuous, pullsToAddPage: false)
        #expect(try reread(scrolling, without: "pullToAdd") == PageScrolling(direction: .vertical, turning: .continuous))
        let chrome = EditorChromeOptions(layout: .classic, tabOverflow: .strip, showsPageNumber: false)
        #expect(try reread(chrome, without: "pageNumber") == EditorChromeOptions(layout: .classic, tabOverflow: .strip))
        #expect(try reread(LassoOptions(sensitivity: .high, linesUp: false), without: "lineUp") == LassoOptions(sensitivity: .high))
    }
}

/// What the app opens on, which is the launch argument first and the
/// preference second.
@Suite("The launch theme")
@MainActor
struct LaunchThemeTests {
    @Test("-TNTheme names a theme by its id, or the system by `system`")
    func namedTheme() {
        withStore { themes, _ in
            themes.save(.preset(Theme.presets[1].id))
            for preset in Theme.presets {
                let choice = AppDesk.launchChoice(["TuberNotes", "-TNTheme", preset.id.rawValue], themes)
                #expect(choice == .preset(preset.id))
            }
            #expect(AppDesk.launchChoice(["TuberNotes", "-TNTheme", "system"], themes) == .system)
        }
    }

    @Test("Without the argument the preference decides, and without one the system does")
    func fallsBackToThePreference() {
        withStore { themes, _ in
            #expect(AppDesk.launchChoice(["TuberNotes"], themes) == .system)
            themes.save(.preset(Theme.presets[1].id))
            #expect(AppDesk.launchChoice(["TuberNotes"], themes) == .preset(Theme.presets[1].id))
        }
    }

    @Test("A saved choice naming a theme this build has no row for opens on the system")
    func unknownSavedIdentity() {
        withStore { themes, _ in
            themes.save(.preset(ThemeID(rawValue: "noSuchTheme")))
            #expect(AppDesk.launchChoice(["TuberNotes"], themes) == .system)
            #expect(AppDesk.launchChoice(["TuberNotes", "-TNTheme", "noSuchTheme"], themes) == .system)
        }
    }

    @Test("A theme argument with nothing after it is not an argument")
    func danglingArgument() {
        withStore { themes, _ in
            #expect(AppDesk.launchChoice(["TuberNotes", "-TNTheme"], themes) == .system)
        }
    }

    /// A typo, the next flag read as the id, and the name the picker shows.
    @Test("A theme argument that is no preset's id is dropped, and the preference decides")
    func unknownThemeNameFallsBack() {
        let remembered = ThemeChoice.preset(Theme.presets[1].id)
        let unknown = ["noSuchTheme", "-TNSeed", Theme.presets[1].name]
        withStore { themes, _ in
            for value in unknown {
                #expect(AppDesk.launchChoice(["TuberNotes", "-TNTheme", value], themes) == .system)
            }
            themes.save(remembered)
            for value in unknown {
                #expect(AppDesk.launchChoice(["TuberNotes", "-TNTheme", value], themes) == remembered)
            }
        }
    }
}

#if DEBUG
/// What a screenshot launch opens on, read from its arguments.
@Suite("The launch scene")
struct LaunchSceneTests {
    @Test("No arguments open nothing")
    func empty() {
        let scene = LaunchScene(["TuberNotes"])
        #expect(scene == LaunchScene([]))
        #expect(scene.sheet == nil && scene.section == nil && scene.layout == nil)
        #expect(!scene.tray && !scene.seed && !scene.editor && !scene.opensEditor)
    }

    @Test("Each hook takes its value, and the flags stand alone")
    func everyHook() {
        let scene = LaunchScene([
            "TuberNotes", "-TNSeed", "-TNSheet", "export", "-TNLibrary", "trash",
            "-TNLayout", "list", "-TNTray", "-TNEditor",
        ])
        #expect(scene.sheet == .export)
        #expect(scene.section == .trash)
        #expect(scene.layout == .list)
        #expect(scene.tray && scene.seed && scene.editor)
        #expect(LaunchScene(["-TNLibrary", "documents"]).section == .documents)
        #expect(LaunchScene(["-TNLayout", "grid"]).layout == .grid)
    }

    @Test("A value no case has, or a missing one, opens nothing")
    func unknownValues() {
        let scene = LaunchScene(["-TNSheet", "stickers", "-TNLibrary", "favorites", "-TNLayout", "-TNSeed"])
        #expect(scene.sheet == nil && scene.section == nil && scene.layout == nil)
        #expect(scene.seed)
    }

    @Test("Settings is the library's sheet; every other sheet, the tray and the bare editor are the editor's")
    func whichSurface() {
        #expect(!LaunchScene(["-TNSheet", "settings"]).opensEditor)
        #expect(LaunchScene(["-TNSheet", "addPage"]).opensEditor)
        #expect(LaunchScene(["-TNTray"]).opensEditor)
        #expect(LaunchScene(["-TNSeed", "-TNEditor"]).opensEditor)
        #expect(!LaunchScene(["-TNSeed", "-TNLayout", "list"]).opensEditor)
    }

    @Test("A Settings shot opens its page; a gesture's opens Apple Pencil, and a key's opens Assistant")
    func settingsPages() {
        #expect(LaunchScene(["-TNSheet", "settings", "-TNSettingsPage", "home"]).settingsPage == .home)
        #expect(LaunchScene(["-TNSettingsPage", "squeeze"]).settingsPage == .pencil)
        #expect(LaunchScene(["-TNSettingsPage", "doubleTap"]).settingsShot == .doubleTap)
        #expect(LaunchScene(["-TNSettingsPage", "claudeKey"]).settingsPage == .assistant)
        #expect(LaunchScene(["-TNSettingsPage", "general"]).settingsPage == nil)
        #expect(!LaunchScene(["-TNSheet", "settings", "-TNSettingsPage", "about"]).opensEditor)
        // Every page can be photographed by its own name.
        for page in SettingsPage.allCases {
            #expect(SettingsShot(rawValue: page.rawValue)?.page == page)
        }
    }
}
#endif

@Suite("Recent templates")
struct RecentTemplatesTests {
    @Test("Add page offers this page's template, then the last used, and none of them twice")
    func offeredOnce() {
        var recent = RecentTemplates()
        let dots = TemplateStyle.dotted.template
        #expect(recent.offered(after: .dotted, count: 3) == [.dotted, .grid, .lined], "the ones to start with, less this page's")
        #expect(recent.offered(after: nil, count: 3) == [dots, .grid, .lined])

        let legal = TemplateStyle.legal.template
        recent.use(legal)
        recent.use(.dotted)
        #expect(recent.offered(after: .grid, count: 3) == [.grid, .dotted, legal])
        // The same paper a point apart goes by the same name: it is the
        // newest that is offered. In another color it is another.
        let closer = PageTemplate.dotted.with(spacing: 17), yellow = PageTemplate.dotted.with(color: .yellow)
        recent.use(closer)
        #expect(recent.offered(after: .grid, count: 3) == [.grid, closer, legal])
        recent.use(yellow)
        #expect(recent.offered(after: closer, count: 3) == [closer, yellow, legal])
    }

    @Test("The person's own come after what was used and before the ones to start with; one that is changed is offered as it is now, and one deleted is not")
    func savedAreOffered() {
        let mine = PageTemplate(.grid, color: .custom(RGBA8(red: 0xF4, green: 0xC2, blue: 0xC2, alpha: 0xFF)))
        var recent = RecentTemplates()
        #expect(recent.offered(after: nil, saved: [mine], count: 3) == [mine, TemplateStyle.dotted.template, .grid])
        recent.use(mine)
        recent.use(.lined)
        let changed = mine.with(weight: 1)
        recent.replace(mine, with: changed)
        #expect(recent.templates == [.lined, changed])
        recent.replace(changed, with: nil)
        recent.replace(changed, with: .grid)
        #expect(recent.templates == [.lined])
    }

    @Test("Every style's own template goes by that style's name")
    func stylesNameTheirTemplates() {
        for style in TemplateStyle.allCases { #expect(TemplateStyle(style.template) == style) }
        #expect(Set(TemplateStyle.essentials + TemplateStyle.writing + TemplateStyle.planning + TemplateStyle.musical + TemplateStyle.dated) == Set(TemplateStyle.allCases))
        #expect(TemplateStyle(PageTemplate(.lined, spacing: 20)) == .ruledNarrow)
        #expect(TemplateStyle(PageTemplate(.lined, spacing: 21)) == .ruledWide)
    }
}
