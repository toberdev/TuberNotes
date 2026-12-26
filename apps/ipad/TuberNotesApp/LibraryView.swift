import PhotosUI
import SwiftUI
import TNCore
import TNEditor
import TNLibrary
import TNModel
import UIKit
import VisionKit

/// SwiftUI re-exports `DeveloperToolsSupport.LibraryItem`, so the name has to
/// be said once here or every use of it would be ambiguous.
typealias LibraryItem = TNLibrary.LibraryItem

/// Home, the library screen, in the arrangement the person chose in
/// Settings: the collections along the top, a sidebar beside the listing,
/// or an inspector over it.
///
/// One library, three presentations. Every listing, option, filter, search,
/// selection and inspected notebook is the `LibraryBrowser`'s; this view and
/// its three arrangements hold only what is on screen over it — which sheet
/// is up, whether New's menu is out — and the pieces every arrangement is
/// built from live here once: the listing, its cells, the item menu, the
/// toolbar, and the intentions they send.
///
/// The bars are the system's: each arrangement is a `NavigationStack` or a
/// `NavigationSplitView`, so the toolbar's glass, its grouping, the search
/// field and the sidebar's button are drawn and placed as iPadOS draws and
/// places them (`Docs/Design/Feel.md`, *Use the system's parts first*).
struct LibraryView: View {
    @Environment(Workspace.self) var workspace
    @Environment(\.macaron) var theme
    @Environment(NotebookHero.self) var hero: NotebookHero?
    @Environment(\.accessibilityReduceMotion) var reduceMotion

    @State var isNamingFolder = false
    @State var isMakingNotebook = false
    @State var renameTarget: LibraryItem?
    @State var renameText = ""
    @State var moveRequest: MoveRequest?
    @State var styleTarget: LibraryItem?
    @State var isDroppingOnBack = false
    /// Settings, which the window presents over whatever is in front, so
    /// the Ask pane can open it from inside a notebook.
    var isShowingSettings: Bool {
        get { workspace.isSettingsShown }
        nonmutating set { workspace.isSettingsShown = newValue }
    }
    /// New's menu, out from its button.
    @State var isNewMenuShown = false
    /// Whether New's menu shows a new notebook's setup, rather than what
    /// can be made: its Notebook tile turns it over, and so can New's double
    /// tap.
    @State var newMenuPage = NewMenu.Page.menu
    /// What New's menu was asked for, done once the menu has gone: two
    /// presentations in one frame do not both survive, and the menu is
    /// presented over the whole window, so a notebook that rose while it
    /// was up would rise under it.
    @State var pendingNew: PendingNew?
    @State var isPickingFile = false
    @State var isPickingImage = false
    @State var isTakingPhoto = false
    @State var isScanning = false
    @State var photoItem: PhotosPickerItem?
    /// The sidebar arrangement's sidebar, which its button puts away.
    @State var sidebarVisibility = NavigationSplitViewVisibility.all
    /// Where the folders' cards are, for the listings that open out of them.
    @State private var flight = FolderFlight()
    /// How wide the listing's content is, as its title row measures it: what
    /// says how many covers one row of the grid holds.
    @State var listingWidth: CGFloat = 0
    /// The narrowest a folder's card gets in the Sidebar arrangement's
    /// grid, growing with Larger Text so that the grid holds fewer, wider
    /// cards rather than cutting the names short.
    @ScaledMetric(relativeTo: .subheadline) var folderCardMinimum: CGFloat = 200
    /// Whether the bar leaves out View and Select, because the place holds
    /// nothing. Kept here rather than read from `isEmptyPlace` as the bar
    /// is built, so the change can be made with motion: the browser's
    /// listing changes with none, and the two would blink out.
    @State var isBarBare = false
    /// How wide the bar is, which says how the collections are shown in it.
    @State private var barWidth: CGFloat = .infinity

    /// The paths a move picker is open for. A sheet needs an identity, and a
    /// set of paths has none.
    var browser: LibraryBrowser { workspace.browser }

    /// A launch scene's layout is shown, not saved: a run that exists to be
    /// photographed leaves the preference as it found it.
    var layout: LibraryLayout { LaunchScene.current.layout ?? browser.options.layout }

    /// The arrangement on screen, the launch scene's first, for the same
    /// reason. `RootView` asks too: the window's tab bar is the inspector
    /// arrangement's alone.
    @MainActor static func presentation(of browser: LibraryBrowser) -> LibraryPresentation {
        LaunchScene.current.presentation ?? browser.options.presentation
    }

    var presentation: LibraryPresentation { Self.presentation(of: browser) }

    var body: some View {
        arrangement
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onGeometryChange(for: CGFloat.self, of: \.size.width) { barWidth = $0 }
            .background(theme.ground.color)
            // The bars' glyphs in the theme's words, not the system's blue:
            // the focus blue is for the tool in hand and a selection.
            .tint(theme.text.color)
            // A tab opening or closing reloads the listing as a folder change
            // does: a notebook just closed has just saved, so its date and
            // its cover may have moved.
            // Whether a search is running, not the text: the tree is read
            // once when the search starts and once when it ends, and
            // `displayed` narrows it per keystroke without touching the disk.
            // The arrangement is in the key because only the sidebar reads
            // the overview.
            .task {
                // Late, once the seed has opened and put away its notebooks:
                // a popover asked for while the bar is still being rebuilt is
                // torn down mid-presentation, and UIKit traps on that.
                guard let shot = LaunchScene.current.newMenu else { return }
                try? await Task.sleep(for: .seconds(3))
                newMenuPage = shot.page
                isNewMenuShown = true
            }
            #if DEBUG
            .task { if let steps = LaunchScene.current.homeTour { await tour(steps) } }
            #endif
            .task(id: "\(browser.section)|\(browser.folder)|\(workspace.app.tabs.count)|\(browser.searchText.isEmpty)|\(presentation)") {
                await read()
                stageForLaunch()
            }
            // Every notebook is asked for its cards, so not when only the place
            // is another, and not before Home has its listing.
            .task(id: "\(workspace.app.tabs.count)|\(browser.changes)") {
                if browser.glance != nil { await workspace.cards.reload() }
            }
            // A notebook just put down may have a task it did not.
            .onChange(of: workspace.activeTabID == nil, initial: true) { _, isShown in
                if isShown { workspace.tasks.reload() } else { isNewMenuShown = false }
            }
            .onChange(of: workspace.menuAsk) { _, ask in answer(ask) }
            .onAppear {
                hero?.picture = { [weak workspace = workspace] path in
                    guard let workspace, let item = workspace.browser.glance?.item(at: path) else { return nil }
                    return workspace.library.coverAtOnce(of: item, setting: workspace.pages, themeIsDark: workspace.theme.invertsMix)
                }
            }
            // With the last card gone there is nowhere to be.
            .onChange(of: workspace.cards.hasCards) { _, hasCards in
                if !hasCards, browser.section == .review { browser.section = .documents }
            }
            // What is typed is looked for in the titles as it is typed, and
            // on the pages a moment after. The trash is looked in by name.
            .onChange(of: "\(browser.section)|\(browser.searchText)", initial: true) {
                workspace.search.look(for: browser.section == .trash ? "" : browser.searchText)
            }
            // ⌘F: the bar brings the field out by itself.
            .onChange(of: workspace.searchAsks) { browser.endSelecting() }
            .onChange(of: browser.refusal) { _, refusal in
                if let refusal { workspace.banner = refusal }
            }
            .onChange(of: isEmptyPlace, initial: true) { was, isEmpty in
                let curve = isEmpty ? MacaronCurve.fadeOut : MacaronCurve.fadeIn
                withAnimation(was == isEmpty ? nil : MacaronCurve.motion(curve, reduced: reduceMotion)) {
                    isBarBare = isEmpty
                }
            }
            .sheet(isPresented: $isNamingFolder) {
                FolderStyleSheet { name, decoration in
                    workspace.changeLibrary { await browser.createFolder(named: name, decoration: decoration) }
                }
            }
            .alert("Rename", isPresented: isRenaming, presenting: renameTarget) { item in
                TextField("Name", text: $renameText)
                Button("Cancel", role: .cancel) {}
                Button("Rename") { workspace.changeLibrary { await browser.rename(item, to: renameText) } }
                    .disabled(LibraryBrowser.name(renameText).isEmpty)
            }
            .choosesOldName(while: renameTarget != nil)
            .movePicker($moveRequest)
            .sheet(item: $styleTarget) { item in
                FolderStyleSheet(customizing: item.name, decoration: item.decoration) { decoration in
                    workspace.changeLibrary { await browser.setDecoration(decoration, on: item) }
                }
            }
            .modifier(NewSourcePickers(view: self))
            .modifier(SharesNotebooks())
    }

    /// How many covers Home comes up on, at most, and how long it waits for
    /// them.
    private static let mostReady = 24
    private static let longestReady: Duration = .milliseconds(100)

    /// Reads the library. Home opens on its covers and not on blanks they come
    /// up in: before the first reading is shown, the ones kept of what is at
    /// the top of it are had in memory.
    private func read() async {
        await browser.reload { glance in
            let recent = presentation == .sidebar ? Array(glance.overview.recent.prefix(Self.mostRecent)) : []
            let listed = browser.shown(glance.items(in: browser.folder) ?? []).filter { $0.kind == .notebook }.prefix(Self.mostReady)
            await workspace.library.readyCovers(of: recent + listed, setting: workspace.pages, themeIsDark: theme.invertsMix, within: Self.longestReady)
        }
    }

    @ViewBuilder private var arrangement: some View {
        switch presentation {
        case .tabs: tabsArrangement
        case .sidebar: sidebarArrangement
        case .inspector: inspectorArrangement
        }
    }

    /// `-TNFolder`, `-TNCustomize`, `-TNSelect` and `-TNInspect`: the place,
    /// the folder's look, the choosing or the inspector a screenshot wants,
    /// set once the listing that holds it has read. Shown, not saved, as
    /// every launch scene is.
    private func stageForLaunch() {
        let scene = LaunchScene.current
        if let name = scene.folder, browser.folder.isEmpty, !Self.hasStaged.contains("folder"),
           let folder = browser.displayed.first(where: { $0.kind == .folder && $0.name == name }) {
            Self.hasStaged.insert("folder")
            browser.enter(folder)
            return
        }
        if let name = scene.customize, !Self.hasStaged.contains("customize") {
            styleTarget = browser.displayed.first { $0.kind == .folder && $0.name == name }
            isNamingFolder = name == "new"
            if styleTarget != nil || isNamingFolder { Self.hasStaged.insert("customize") }
            return
        }
        if let name = scene.select, !browser.isSelecting, !Self.hasStaged.contains("select"),
           let item = browser.displayed.first(where: { $0.name == name }) {
            Self.hasStaged.insert("select")
            browser.beginSelecting()
            browser.toggleSelected(item)
            return
        }
        guard presentation == .inspector, browser.inspected == nil, !browser.isSelecting,
              let name = scene.inspect,
              let item = browser.displayed.first(where: { $0.kind == .notebook && $0.name == name })
        else { return }
        browser.inspect(item)
    }

    /// Which launch scenes have been set, so a reload after the person has
    /// moved on does not put them back.
    @MainActor private static var hasStaged: Set<String> = []

    // MARK: Words

    /// The place's name, at the head of the listing: the collection's, or
    /// inside a folder the folder's. The bar above carries the way back.
    private func titleRow(of place: LibraryPlace) -> some View {
        Text(browser.title(of: place))
            .folderTitleStyle(theme)
            .folderTitle()
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    var isInFolder: Bool { browser.section == .documents && !browser.folder.isEmpty }

    /// Every task, unless something is being looked for, which is looked for
    /// everywhere.
    var showsTasks: Bool { browser.section == .tasks && browser.searchText.isEmpty }

    /// Whether the place has been read and holds nothing: not while it is
    /// being read, which most places take a frame or two to do.
    var isEmptyPlace: Bool {
        if case .loaded(let all) = browser.listing { all.isEmpty } else { false }
    }

    // MARK: Review

    /// The cards to review, in the place a listing has. It has the listing's
    /// bar without what a listing is shown, chosen and searched by.
    func review(hasSections: Bool) -> some View {
        ReviewView(desk: workspace.cards)
            .libraryGround()
            .navigationTitle(LibrarySection.review.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(removing: hasSections ? nil : .title)
            .toolbar { listingToolbar(sections: hasSections, settings: hasSections) }
    }

    // MARK: The toolbar

    /// The bar over every listing, in the order Apple's apps use: the least
    /// used furthest in, the most used at the trailing edge. How the listing is
    /// shown and Select share one piece of glass, search has its own, and New,
    /// the one ink-black action, ends the row.
    /// `sections` puts the collections in the middle, for the arrangements
    /// with no sidebar to list them; `settings` puts Settings at the leading
    /// edge, for the ones with no sidebar to hold it.
    ///
    /// While items are being chosen the bar says how many, Done ends it,
    /// and what can be done to them waits in the bottom bar.
    @ToolbarContentBuilder
    func listingToolbar(sections: Bool, settings: Bool) -> some ToolbarContent {
        if browser.isSelecting {
            ToolbarItem(placement: .topBarLeading) {
                Button("Select all") { browser.selectAll() }
                    .keyboardShortcut("a")
            }
            ToolbarItem(placement: .principal) {
                Text(verbatim: selection.count == 1 ? "1 selected" : "\(selection.count) selected")
                    .font(Macaron.title(.subheadline).monospacedDigit())
                    .foregroundStyle(theme.text.color)
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button("Done") { browser.endSelecting() }
                    .buttonStyle(.glassProminent)
                    .tint(theme.ink.color)
                    .foregroundStyle(theme.label(on: theme.ink).color)
                    .keyboardShortcut(.cancelAction)
            }
            // The trash has a bar of its own.
            if browser.section != .trash {
                ToolbarItemGroup(placement: .bottomBar) {
                    Button { askToMove(selection) } label: { IconLabel("Move", .move) }
                        .disabled(selection.isEmpty)
                    Button { workspace.duplicate(selection) } label: { IconLabel("Duplicate", .duplicate) }
                        .disabled(!areNotebooks(selection))
                    Button { workspace.share(selection) } label: { IconLabel("Share", .share) }
                        .disabled(!areNotebooks(selection))
                    Spacer()
                    LibraryBarDelete(name: "Move to Trash") { workspace.trash(selection) }
                        .disabled(selection.isEmpty)
                }
            }
        } else {
            if settings {
                ToolbarItem(placement: .topBarLeading) {
                    Button { isShowingSettings = true } label: { IconLabel("Settings", .settings) }
                }
            }
            if isInFolder {
                if settings { ToolbarSpacer(.fixed, placement: .topBarLeading) }
                ToolbarItem(placement: .topBarLeading) { backButton }
            }
            if sections {
                ToolbarItem(placement: .principal) {
                    LibrarySectionPicker(section: Bindable(browser).section, sections: LibrarySection.shown(in: workspace), width: barWidth)
                }
            }
            // View and Select act on what the place holds, so a place that
            // holds nothing shows neither.
            if showsTasks {
                ToolbarItem(placement: .topBarTrailing) { TasksFilterMenu(tasks: workspace.tasks) }
                ToolbarSpacer(.fixed, placement: .topBarTrailing)
            }
            if browser.section != .trash && browser.section != .review && !showsTasks && !isBarBare {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    viewMenu
                    Button { browser.beginSelecting() } label: { IconLabel("Select", .select) }
                }
                ToolbarSpacer(.fixed, placement: .topBarTrailing)
            }
            if browser.section != .review { DefaultToolbarItem(kind: .search, placement: .topBarTrailing) }
            if browser.section == .documents {
                ToolbarSpacer(.fixed, placement: .topBarTrailing)
                ToolbarItem(placement: .topBarTrailing) { newButton }
            }
        }
    }

    /// The way out of a folder, and the one way out by drag: there is no
    /// cell for the parent to drop onto, so it takes a drop too.
    private var backButton: some View {
        Button {
            browser.back()
        } label: {
            Label(backTitle, icon: .chevronLeft)
        }
        .libraryDrop(on: LibraryDropTarget(place: .folder(browser.parentFolder)) { browser.back() }, isTargeted: $isDroppingOnBack)
        // What is hovering over the way out takes the accent's wash.
        .background {
            Circle().fill(theme.heldWash).opacity(isDroppingOnBack ? 1 : 0)
        }
    }

    /// Where Back goes: the folder above, or the collection at the root.
    private var backTitle: String {
        let parent = browser.parentFolder
        return parent.isEmpty ? LibrarySection.documents.title : String(parent.split(separator: "/").last ?? "")
    }

    /// How the listing is shown: what it holds, grid or list, and its order.
    var viewMenu: some View {
        Menu {
            viewMenuContent
        } label: {
            Label("View", icon: .view)
        }
        .accessibilityLabel("View options")
    }

    @ViewBuilder var viewMenuContent: some View {
        Picker("Show", selection: Bindable(browser).filter) {
            Text("All").tag(LibraryFilter.all)
            Text("Notebooks").tag(LibraryFilter.notebooks)
            Text("Folders").tag(LibraryFilter.folders)
        }
        .pickerStyle(.inline)
        Picker("Layout", selection: layoutChoice) {
            Label(LibraryLayout.grid.title, icon: .grid).tag(LibraryLayout.grid)
            Label(LibraryLayout.list.title, icon: .list).tag(LibraryLayout.list)
        }
        .pickerStyle(.inline)
        Section("Sort by") {
            ForEach(LibrarySortKey.shown, id: \.self, content: sortButton)
        }
    }

    private var layoutChoice: Binding<LibraryLayout> {
        Binding(get: { layout }, set: { browser.options.layout = $0 })
    }

    /// The key in use carries the direction it runs; choosing it again turns
    /// the order round.
    private func sortButton(_ key: LibrarySortKey) -> some View {
        Button {
            browser.options = browser.options.tapping(key)
        } label: {
            if browser.options.sortKey == key {
                Label(key.title, icon: browser.options.ascending ? .chevronUp : .chevronDown)
            } else {
                Text(key.title)
            }
        }
    }

    var selection: Set<String> { browser.selection ?? [] }

    /// Whether there is a notebook among them and no folder, which has no
    /// Duplicate and no Share.
    func areNotebooks(_ chosen: Set<String>) -> Bool {
        !chosen.isEmpty && !browser.listing.items.contains { $0.kind == .folder && chosen.contains($0.relativePath) }
    }

    // MARK: New

    /// New, with its menu: a tap puts out what can be made here at once,
    /// and a double tap makes what Settings says it makes.
    var newButton: some View {
        LibraryNewButton(
            isMenuShown: $isNewMenuShown,
            isEnabled: !isMakingNotebook,
            doubleTapName: browser.options.newDoubleTap.title,
            doubleTap: doubleTapNew,
            menuGone: newMenuGone
        ) {
            NewMenu(
                opensOn: browser.options.newNotebook,
                page: $newMenuPage,
                choose: chooseFromNewMenu,
                createNotebook: createNotebook,
                createWhiteboard: createWhiteboard
            )
            .environment(workspace)
        }
    }

    /// New's double tap: the menu's tile of the same name, tapped for the
    /// person. A notebook or a whiteboard turns the menu over to its setup.
    /// A quick note starts at once, with the menu going as it comes: the
    /// second tap comes while the menu is still coming out, and waiting for
    /// it to land and leave held the note back by most of a second. The note
    /// opens in this window, not over it, so the menu need not be gone first.
    private func doubleTapNew() {
        NewTrace.log("double tap makes \(browser.options.newDoubleTap)")
        switch browser.options.newDoubleTap {
        case .quickNote:
            pendingNew = nil
            isNewMenuShown = false
            quickNote()
        case .notebook:
            newMenuPage = .notebook
            isNewMenuShown = true
        case .whiteboard:
            newMenuPage = .whiteboard
            isNewMenuShown = true
        }
    }

    /// New's menu has gone, however it went: it opens on what can be made
    /// next time, and what it was asked for starts.
    private func newMenuGone() {
        newMenuPage = .menu
        performPendingNew()
    }

    /// What the menu bar asks of New: what its tiles do.
    private func answer(_ ask: Workspace.MenuAsk?) {
        guard let ask, !isMakingNotebook else { return }
        switch ask.what {
        // The setup, not a notebook at once.
        case .newNotebook, .newWhiteboard:
            newMenuPage = ask.what == .newNotebook ? .notebook : .whiteboard
            isNewMenuShown = true
        case .newFolder: isNamingFolder = true
        case .importFile: isPickingFile = true
        case .goToPage, .sideTabs, .tags, .share, .print, .calendars, .layers, .insert, .page: break
        }
    }

    /// What one of New's rows asked for, waiting for the menu to go.
    enum PendingNew {
        case quickNote, recording
        case notebook(name: String, geometry: PageGeometry, paper: PageTemplate)
        case whiteboard(name: String, ground: BoardGround)
        case source(NewSource)
    }

    /// A row of New's menu: the menu goes, and then the row's work starts.
    private func chooseFromNewMenu(_ choice: NewMenu.Choice) {
        // A tile lifted under a double tap's second tap, after the menu was
        // put away for it, is not a choice.
        guard isNewMenuShown else { return }
        switch choice {
        case .quickNote: pendingNew = .quickNote
        case .recording: pendingNew = .recording
        case .folder: pendingNew = .source(.folder)
        case .source(let source): pendingNew = .source(source)
        }
        isNewMenuShown = false
    }

    /// The setup's Create.
    private func createNotebook(named name: String, geometry: PageGeometry, paper: PageTemplate) {
        pendingNew = .notebook(name: name, geometry: geometry, paper: paper)
        isNewMenuShown = false
    }

    /// A new whiteboard's Create.
    private func createWhiteboard(named name: String, ground: BoardGround) {
        pendingNew = .whiteboard(name: name, ground: ground)
        isNewMenuShown = false
    }

    /// The menu has gone: what it was asked for, a notebook made and opened
    /// as it lands, since a notebook is made to be written in, or the picker
    /// a notebook from a picture or a file starts with.
    private func performPendingNew() {
        guard let pending = pendingNew else { return }
        pendingNew = nil
        switch pending {
        case .quickNote: quickNote()
        case .recording: makeNotebook(named: "") { [recordings = workspace.recordings] editor in await recordings.record(in: editor.notebookID) }
        case .notebook(let name, let geometry, let paper):
            workspace.changeLibrary {
                guard let made = await browser.createNotebook(named: name, geometry: geometry, paper: paper) else { return }
                await workspace.open(path: made.relativePath, name: made.name)
            }
        case .whiteboard(let name, let ground):
            workspace.changeLibrary {
                guard let made = await browser.createWhiteboard(named: name, ground: ground) else { return }
                await workspace.open(path: made.relativePath, name: made.name)
            }
        case .source(.file): isPickingFile = true
        case .source(.image): isPickingImage = true
        case .source(.camera): isTakingPhoto = true
        case .source(.scan): isScanning = true
        case .source(.folder): isNamingFolder = true
        }
    }

    /// A notebook on the last setup, opened at once: what New's Quick note,
    /// its double tap by default and the listing's new cell make. One at a
    /// time, so a double tap is one notebook.
    func quickNote() {
        makeNotebook(named: "") { _ in }
    }

    /// A notebook on the last setup, opened, and then handed `fill` to put
    /// a picture or pages in. One at a time.
    func makeNotebook(named name: String, then fill: @escaping (EditorViewModel) async -> Void) {
        guard !isMakingNotebook else { return }
        isMakingNotebook = true
        workspace.changeLibrary {
            defer { isMakingNotebook = false }
            guard let made = await browser.createNotebookWithLastSetup(named: name),
                  let editor = await workspace.open(path: made.relativePath, name: made.name)
            else { return }
            await fill(editor)
        }
    }

    // MARK: The listing

    /// The listing of every arrangement: the place's name leads, Documents'
    /// too, then Jump back in at the top of Documents where the arrangement
    /// has it, the folders and the notebooks. A list has no sections: it is
    /// one card of rows, folders and notebooks together, as it always was.
    ///
    /// Jump back in is for a library bigger than what is in front of you.
    /// While every notebook in it sits at the top of Documents and one row
    /// of covers holds them all, the row would show the same notebooks
    /// twice, one above the other, so it is not drawn.
    func sections(newTile: Bool = false, hasRecent: Bool = false, tap: @escaping (LibraryItem) -> Void) -> some View {
        FolderStage(place: place, flight: flight, exists: { if case .loaded = browser.listing(of: $0) { true } else { false } }) { place in
            sections(of: place, newTile: newTile, hasRecent: hasRecent, tap: tap)
        }
        .modifier(LibraryGroundDrop(browser: browser))
        // What was found is under the keyboard as well as over it.
        .scrollDismissesKeyboard(.immediately)
    }

    /// The listing of one place, the one the reader is at or one on the way
    /// there or back.
    private func sections(of place: LibraryPlace, newTile: Bool, hasRecent: Bool, tap: @escaping (LibraryItem) -> Void) -> some View {
        let search = searchText(in: place)
        let displayed = browser.displayed(at: place, searching: search)
        let folders = displayed.filter { $0.kind == .folder }
        let notebooks = displayed.filter { $0.kind == .notebook }
        let isRoot = place.section == .documents && place.folder.isEmpty && search.isEmpty
        let isAllInOneRow = notebooks.count == browser.overview?.notebookCount
            && notebooks.count <= Self.coversPerRow(across: listingWidth)
        let recent = hasRecent && isRoot && !isAllInOneRow
            ? Array((browser.overview?.recent ?? []).prefix(Self.mostRecent)) : []
        let sectioned = layout == .grid
        return listing(sectioned ? notebooks : displayed, of: place, hasTitles: !displayed.isEmpty, newTile: newTile, tap: tap) {
            titleRow(of: place)
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { listingWidth = $0 }
            if !recent.isEmpty {
                sectionHeading("Jump back in")
                LibraryJumpBackIn(items: recent, browser: browser, menu: itemMenu) { item in
                    if browser.isSelecting { tap(item) } else { openNotebook(item, from: .recent) }
                }
            }
            if sectioned && !folders.isEmpty {
                sectionHeading("Folders")
                LazyVGrid(columns: [GridItem(.adaptive(minimum: folderCardMinimum), spacing: Self.coverGap)], spacing: Spacing.m) {
                    ForEach(folders) { folder in
                        LibraryFolderCard(
                            item: folder,
                            notebookCount: browser.overview?.notebookCount(under: folder.relativePath),
                            browser: browser,
                            drop: dropTarget(folder)
                        ) { itemMenu(for: folder) }
                        .onTapGesture { tap(folder) }
                    }
                }
            }
            if sectioned && (!notebooks.isEmpty || newTile && offersCreation(in: place)) && (!recent.isEmpty || !folders.isEmpty) {
                sectionHeading("Notebooks")
            }
        }
    }

    private static let mostRecent = 4

    private func sectionHeading(_ text: String) -> some View {
        Text(text)
            .font(Macaron.title(.caption))
            .foregroundStyle(theme.muted.color)
            // Toward the rows it names, taking back some of the room the
            // system leaves under a section's header.
            .padding(.bottom, -Spacing.s)
    }

    /// The listing in its own scroll view, with `header` scrolling above it:
    /// the cells of `items` as a grid or a list, or what stands in for them.
    /// `newTile` puts the New notebook cell first while creation is offered.
    ///
    /// A folder's listing opens out of its card and goes back into it
    /// (`FolderStage`). A place starts at the top, and one come back to is
    /// where it was left. Within a place the cells move to where a sort, a
    /// new notebook or a trashed one puts them.
    private func listing<Header: View>(
        _ items: [LibraryItem],
        of place: LibraryPlace,
        hasTitles: Bool,
        newTile: Bool,
        tap: @escaping (LibraryItem) -> Void,
        @ViewBuilder header: () -> Header
    ) -> some View {
        ListingScroll(place: place, isFront: place == self.place, flight: flight) {
            VStack(alignment: .leading, spacing: Macaron.inset) {
                header()
                contents(items, of: place, hasTitles: hasTitles, newTile: newTile, tap: tap)
            }
            .padding(.horizontal, ListingMetrics.title.x)
            .padding(.top, ListingMetrics.title.y)
            .padding(.bottom, Macaron.inset)
        }
    }

    /// Where the reader is standing: a change of it is a change of place.
    private var place: LibraryPlace { browser.place }

    /// What is looked for in the listing of `place`: in the one the reader is
    /// at what is typed, and in the one just left what was, for as long as it
    /// is in sight.
    private func searchText(in place: LibraryPlace) -> String {
        if place == self.place { return browser.searchText }
        return flight.searched?.place == place ? flight.searched?.text ?? "" : ""
    }

    @ViewBuilder private func contents(
        _ items: [LibraryItem], of place: LibraryPlace, hasTitles: Bool, newTile: Bool, tap: @escaping (LibraryItem) -> Void
    ) -> some View {
        let search = searchText(in: place)
        switch browser.listing(of: place, searching: !search.isEmpty) {
        case .loading:
            // Most places read in a frame or two; the spinner is for
            // the one that does not, and stays out of the rest.
            LibrarySlowSpinner()
                .frame(maxWidth: .infinity, minHeight: 240)
        case .refused(let message):
            // A refusal has a body: it is a thing that happened, and
            // it stays until the folder changes.
            placeholder(
                place.section == .favorites ? "Favorites couldn't be shown" : "This folder couldn't be shown",
                symbol: .warning,
                detail: message,
                isEmptySlot: false
            )
        case .loaded(let all) where all.isEmpty:
            placeholder(
                place.section == .favorites ? "No favorites" : (place.folder.isEmpty ? "No notebooks" : "This folder is empty"),
                symbol: place.section == .favorites ? .favorite : .folder,
                detail: place.section == .favorites ? "Tap the star on a notebook to add it." : nil,
                isEmptySlot: true,
                offersNew: offersCreation(in: place)
            )
        case .loaded where !search.isEmpty:
            searched(items, for: search, hasTitles: hasTitles, tap: tap)
        case .loaded:
            titles(items, newTile: newTile && offersCreation(in: place), tap: tap)
        }
    }

    /// A search's answer: the notebooks and folders with it in their names,
    /// then the pages with it on them. Nothing is said to be missing until
    /// every page read so far has been looked at.
    /// `hasTitles` counts the folders, which are in cards over this one.
    @ViewBuilder private func searched(_ items: [LibraryItem], for text: String, hasTitles: Bool, tap: @escaping (LibraryItem) -> Void) -> some View {
        let search = workspace.search
        let hasPages = !(search.rows.isEmpty && search.tags.isEmpty) && browser.filter != .folders
        VStack(alignment: .leading, spacing: Spacing.xl) {
            if !items.isEmpty { titles(items, newTile: false, tap: tap) }
            if hasPages {
                LibraryFound(search: search) { result in Task { await workspace.open(result) } }
                    .transition(.opacity)
            } else if !hasTitles, search.isDone || FindQuery(text) == nil {
                placeholder("No results for “\(text)”", symbol: .search, detail: LibraryFound.unread(search, workspace.readingAhead), isEmptySlot: false, isBare: true)
                    .transition(.opacity)
            } else if !hasTitles {
                LibrarySlowSpinner().frame(maxWidth: .infinity, minHeight: 240)
            } else if let unread = LibraryFound.unread(search, workspace.readingAhead) {
                Text(unread)
                    .font(Macaron.body(.footnote).monospacedDigit())
                    .foregroundStyle(theme.muted.color)
                    .transition(.opacity)
            }
        }
        .animation(MacaronCurve.motion(MacaronCurve.fadeIn, reduced: reduceMotion), value: hasPages)
        .animation(MacaronCurve.motion(MacaronCurve.fadeIn, reduced: reduceMotion), value: search.isDone)
    }

    private func titles(_ items: [LibraryItem], newTile: Bool, tap: @escaping (LibraryItem) -> Void) -> some View {
        ZStack(alignment: .top) {
            switch layout {
            case .grid: grid(items, newTile: newTile, tap: tap)
            case .list: list(items, newTile: newTile, tap: tap)
            }
        }
        .animation(MacaronCurve.motion(MacaronCurve.fadeIn, reduced: reduceMotion), value: layout)
    }

    /// An empty collection's words stand on the ground with no box round
    /// them: a dashed line means somewhere to drop. A refusal is a thing
    /// that happened, so it has a body and a solid line.
    private func placeholder(_ title: String, symbol: Icon, detail: String?, isEmptySlot: Bool, offersNew: Bool = false, isBare: Bool = false) -> some View {
        let shape = RoundedRectangle(cornerRadius: Macaron.shellRadius, style: .continuous)
        return VStack(spacing: Macaron.columnGap) {
            IconView(symbol)
                .font(Macaron.title(.title2))
                .foregroundStyle(theme.muted.color)
                .frame(width: 48, height: 48)
                .macaronSurface(radius: Macaron.shellRadius)
                .padding(.bottom, Spacing.xs)
            Text(title)
                .font(Macaron.title(.subheadline))
                .foregroundStyle(theme.text.color)
            if let detail {
                Text(detail)
                    .font(Macaron.body(.footnote))
                    .foregroundStyle(theme.muted.color)
                    .multilineTextAlignment(.center)
            }
            if isEmptySlot && offersNew {
                LibraryActionButton(title: "New notebook", icon: .plus, isPrimary: false, action: quickNote)
                    .padding(.top, Spacing.s)
            }
        }
        .padding(Macaron.shellRadius)
        .frame(maxWidth: .infinity, minHeight: 360)
        .background {
            if !isEmptySlot, !isBare {
                shape.fill(theme.chrome.color)
                    .overlay { shape.strokeBorder(theme.edge, lineWidth: Macaron.line) }
            }
        }
    }

    /// The grid's columns: a ceiling as well as a floor, so a folder holding
    /// one notebook does not draw that cover the width of the screen.
    static let columns = [GridItem(.adaptive(minimum: coverMinimum, maximum: 200), spacing: coverGap, alignment: .top)]
    private static let coverMinimum: CGFloat = 160
    static let coverGap = Spacing.xl

    /// How many covers one row of the grid holds across `width`: as many
    /// columns of the floor's width, with the gaps between them, as fit.
    static func coversPerRow(across width: CGFloat) -> Int {
        max(1, Int((width + coverGap) / (coverMinimum + coverGap)))
    }

    private func grid(_ items: [LibraryItem], newTile: Bool, tap: @escaping (LibraryItem) -> Void) -> some View {
        // Columns stop at their ceiling, so the row can be narrower than the
        // listing; it starts where the heading over it does.
        LazyVGrid(columns: Self.columns, alignment: .leading, spacing: Spacing.xl) {
            if newTile {
                NewNotebookTile(setup: browser.options.newNotebook, isEnabled: !isMakingNotebook)
                    .onTapGesture { quickNote() }
            }
            ForEach(items) { item in
                LibraryGridCell(item: item, browser: browser, drop: dropTarget(item)) { itemMenu(for: item) }
                    .onTapGesture { tap(item) }
                    .transition(.appear(reduced: reduceMotion))
            }
        }
        .transition(.opacity)
        .animation(MacaronCurve.motion(MacaronCurve.arrive, reduced: reduceMotion), value: items.map(\.id))
    }

    private func list(_ items: [LibraryItem], newTile: Bool, tap: @escaping (LibraryItem) -> Void) -> some View {
        // One white card, its rows divided by hairlines rather than gaps.
        LazyVStack(spacing: 0) {
            if newTile {
                NewNotebookRow(setup: browser.options.newNotebook, isEnabled: !isMakingNotebook)
                    .onTapGesture { quickNote() }
            }
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                LibraryListRow(item: item, browser: browser, hasLine: index > 0 || newTile, drop: dropTarget(item)) { itemMenu(for: item) }
                    .onTapGesture { tap(item) }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: Macaron.chipRadius, style: .continuous))
        .macaronSurface(radius: Macaron.chipRadius)
        .transition(.opacity)
        .animation(MacaronCurve.motion(MacaronCurve.arrive, reduced: reduceMotion), value: items.map(\.id))
    }

    /// With several chosen, a hold on one of them is on all of them, as a drag
    /// of one is.
    @ViewBuilder func itemMenu(for item: LibraryItem) -> some View {
        if selection.count > 1, selection.contains(item.relativePath) { menu(forAll: selection) } else { menu(for: item) }
    }

    private func menu(forAll chosen: Set<String>) -> some View {
        Section("\(chosen.count) selected") {
            Button("Duplicate", icon: .duplicate) { workspace.duplicate(chosen) }
                .disabled(!areNotebooks(chosen))
            Button("Share", icon: .share) { workspace.share(chosen) }
                .disabled(!areNotebooks(chosen))
            Button("Move", icon: .move) { askToMove(chosen) }
            Button("Move to Trash", icon: .trash, role: .destructive) { workspace.trash(chosen) }
        }
    }

    @ViewBuilder private func menu(for item: LibraryItem) -> some View {
        // An open notebook closes from its own menu in every arrangement: the
        // sidebar, which lists no open notebooks, has its one way to there.
        if item.kind == .notebook, let tab = workspace.tabs.first(where: { $0.path == item.relativePath }) {
            Section {
                Button {
                    Task { await workspace.close(tabID: tab.id) }
                } label: {
                    Label("Close", icon: .close)
                }
            }
        }
        if let notebook = item.notebookID, item.fault == nil { OpenInNewWindowButton(notebook: notebook) }
        Button {
            askToRename(item)
        } label: {
            Label("Rename", icon: .rename)
        }
        if item.kind == .notebook {
            Button("Duplicate", icon: .duplicate) { workspace.duplicate([item.relativePath]) }
            Button("Share", icon: .share) { workspace.share([item.relativePath]) }
            if item.document == .notebook, let notebook = item.notebookID {
                Button {
                    Task { await workspace.askForWhiteboard(from: notebook, at: item.relativePath, named: item.name) }
                } label: {
                    Label("Make whiteboard", icon: .whiteboard)
                }
            }
            if let notebook = item.notebookID { lockItems(for: notebook, named: item.name) }
        }
        if item.kind == .folder {
            Button {
                styleTarget = item
            } label: {
                Label("Customize", icon: .palette)
            }
            // A folder's card has no star of its own.
            if item.identity != nil {
                let isStarred = browser.isFavorite(item)
                Button(isStarred ? "Remove from Favorites" : "Add to Favorites", icon: .favorite) {
                    workspace.changeLibrary { await browser.toggleFavorite(item) }
                }
            }
        }
        Button {
            askToMove([item.relativePath])
        } label: {
            Label("Move", icon: .move)
        }
        Button("Move to Trash", icon: .trash, role: .destructive) { workspace.trash([item.relativePath]) }
    }

    @ViewBuilder private func lockItems(for notebook: NotebookID, named name: String) -> some View {
        let locks = workspace.library.locks, isLocked = locks.isLocked(notebook)
        if isLocked, locks.isOpen(notebook) {
            Button("Lock now", icon: .lock) { workspace.lockNow(notebook) }
        }
        Button(isLocked ? "Remove lock" : "Lock", icon: isLocked ? .unlock : .lock) { workspace.toggleLock(of: notebook, named: name) }
    }

    // MARK: Intentions

    /// A drop on a folder goes into it, and a drag held over it opens it.
    func dropTarget(_ item: LibraryItem) -> LibraryDropTarget {
        LibraryDropTarget(place: .folder(item.relativePath)) { openFolder(item) }
    }

    /// Creation is out of the way while items are being picked, the other
    /// collections have nothing to create into, and a search's results span
    /// the whole library rather than the folder a notebook would land in.
    private func offersCreation(in place: LibraryPlace) -> Bool {
        place.section == .documents && !browser.isSelecting && searchText(in: place).isEmpty
    }

    func askToMove(_ paths: Set<String>) {
        Task { moveRequest = await workspace.moveRequest(for: paths) }
    }

    func askToRename(_ item: LibraryItem) {
        renameTarget = item
        renameText = item.name
    }

    func askToMove(_ item: LibraryItem) {
        askToMove([item.relativePath])
    }

    /// Opens `item` out of its cover on `surface`, the one that was tapped.
    func openNotebook(_ item: LibraryItem, from surface: CoverSurface = .listing) {
        hero?.opening(item.relativePath, from: surface)
        Task { await workspace.open(path: item.relativePath, name: item.name) }
    }

    /// Opens `item` out of its card, wherever it was chosen: a folder's row
    /// in the sidebar opens the card beside it, when that is in sight.
    func openFolder(_ item: LibraryItem) {
        if !browser.searchText.isEmpty { flight.searched = (place, browser.searchText) }
        browser.enter(item)
    }

    /// A tap on a cell: chooses it while choosing, enters a folder, and
    /// opens a notebook.
    func tap(_ item: LibraryItem) {
        if browser.isSelecting {
            browser.toggleSelected(item)
            return
        }
        switch item.kind {
        case .folder:
            openFolder(item)
        case .notebook: openNotebook(item)
        }
    }

    private var isRenaming: Binding<Bool> {
        Binding(get: { renameTarget != nil }, set: { if !$0 { renameTarget = nil } })
    }
}

/// The collections, as the system's segmented control: its thumb is glass
/// and slides from the collection left to the one chosen.
struct LibrarySectionPicker: View {
    @Binding var section: LibrarySection
    let sections: [LibrarySection]
    /// How wide the bar is.
    let width: CGFloat

    @Environment(\.macaron) private var theme

    /// Every bar has room for three names. For more there has to be room beside
    /// the bar's buttons, or they are a menu.
    static func fits(_ count: Int, in width: CGFloat) -> Bool { count <= 3 || width >= 100 * CGFloat(count) + 320 }

    var body: some View {
        if Self.fits(sections.count, in: width) {
            Picker("Collection", selection: $section) {
                ForEach(sections, id: \.self) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .fixedSize()
        } else {
            Menu {
                Picker("Collection", selection: $section) {
                    ForEach(sections, id: \.self) { Label($0.title, icon: $0.symbol).tag($0) }
                }
                .pickerStyle(.inline)
            } label: {
                HStack(spacing: Spacing.xs) {
                    Text(section.title).font(Macaron.title(.subheadline)).lineLimit(1)
                    IconView(.chevronDown).font(Macaron.title(.caption2))
                }
                .foregroundStyle(theme.text.color)
                .frame(minHeight: 44)
                .contentShape(.rect)
            }
            .accessibilityLabel("Collection")
            .accessibilityValue(section.title)
        }
    }
}

extension LibraryLayout {
    var title: String {
        switch self {
        case .grid: "Grid"
        case .list: "List"
        }
    }
}

extension LibrarySortKey {
    /// In the order they are offered.
    static let shown: [LibrarySortKey] = [.name, .lastModified, .dateCreated, .type]

    var title: String {
        switch self {
        case .name: "Name"
        case .lastModified: "Date modified"
        case .dateCreated: "Date created"
        case .type: "Kind"
        }
    }
}

/// The red one at the end of the bar under what is being chosen.
struct LibraryBarDelete: View {
    let name: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            IconLabel(name, .trash)
                .environment(\.iconMarker, .line)
        }
        // macaron: one-off the system's destructive red, as its own bars have it.
        .tint(.red)
        .keyboardShortcut(.delete)
    }
}

/// What New's menu makes that needs something picked first.
enum NewSource: Equatable {
    case file, image, camera, scan, folder
}

/// The pickers New's menu opens, each one turning what it brings into a new
/// notebook that opens with it in: a PDF's pages, a scan's pages, or a
/// picture on the first page. Attached once, to the library.
private struct NewSourcePickers: ViewModifier {
    let view: LibraryView

    func body(content: Content) -> some View {
        content
            .fileImporter(isPresented: view.$isPickingFile, allowedContentTypes: ImportReader.notebooks, allowsMultipleSelection: true) { result in
                importFiles(result)
            }
            .photosPicker(isPresented: view.$isPickingImage, selection: view.$photoItem, matching: .images)
            .onChange(of: view.photoItem) { _, item in
                guard let item else { return }
                view.photoItem = nil
                importPhoto(item)
            }
            // A cover, not a sheet, for the camera and the scanner, as the
            // editor's Insert opens them: each expects to own the screen.
            .fullScreenCover(isPresented: view.$isTakingPhoto) {
                CameraCapture(onFinish: captured).ignoresSafeArea()
            }
            .fullScreenCover(isPresented: view.$isScanning) {
                DocumentScanner(onFinish: scanned, onFailure: scanFailed).ignoresSafeArea()
            }
    }

    /// A PDF becomes a notebook of its pages, named for the file, and so do a
    /// Word document and a PowerPoint deck of its slides; a GoodNotes notebook
    /// a notebook of ours, and a `.spud` the notebook it was.
    private func importFiles(_ result: Result<[URL], any Error>) {
        switch result {
        case .success(let urls): view.workspace.importNotebooks(urls)
        case .failure(let error):
            view.workspace.say("That file couldn't be read.", because: error)
        }
    }

    private func importPhoto(_ item: PhotosPickerItem) {
        Task {
            do {
                guard let data = try await item.loadTransferable(type: Data.self) else {
                    view.workspace.banner = "That photo couldn't be read."
                    return
                }
                view.makeNotebook(named: "") { editor in await editor.importImage(data) }
            } catch {
                view.workspace.say("That photo couldn't be read.", because: error)
            }
        }
    }

    /// The JPEG at quality 1, as the editor's camera hands it over.
    private func captured(_ image: UIImage?) {
        view.isTakingPhoto = false
        guard let image else { return }
        guard let data = image.jpegData(compressionQuality: 1) else {
            view.workspace.banner = "That photo couldn't be read."
            return
        }
        view.makeNotebook(named: "") { editor in await editor.importImage(data) }
    }

    /// An empty scan is a cancel and makes nothing.
    private func scanned(_ pages: [Data]) {
        view.isScanning = false
        guard !pages.isEmpty else { return }
        view.makeNotebook(named: "") { editor in
            await Self.replaceFirstPage(of: editor) { await editor.importScan(pages) }
        }
    }

    private func scanFailed(_ error: any Error) {
        view.isScanning = false
        view.workspace.say("That scan couldn't be read.", because: error)
    }

    /// A notebook is made with one blank page and the import lands after
    /// it, so once the imported pages are in, the blank one goes and the
    /// notebook is the file's pages alone. An
    /// import that made nothing leaves the blank page, the notebook's only.
    @MainActor
    private static func replaceFirstPage(of editor: EditorViewModel, with importing: () async -> Void) async {
        let blank = editor.navigatorPages.first?.id
        let before = editor.pageCount
        await importing()
        guard let blank, editor.pageCount > before else { return }
        editor.discardPage(blank)
    }
}

/// The listing's spinner, shown only once a place has taken longer to read
/// than a glance: a spinner for a read that lands a frame later is a flash.
struct LibrarySlowSpinner: View {
    @Environment(\.macaron) private var theme
    @State private var isSlow = false

    var body: some View {
        ProgressView()
            .tint(theme.muted.color)
            .opacity(isSlow ? 1 : 0)
            .animation(MacaronCurve.fadeIn, value: isSlow)
            .task {
                try? await Task.sleep(for: .milliseconds(300))
                isSlow = true
            }
    }
}
