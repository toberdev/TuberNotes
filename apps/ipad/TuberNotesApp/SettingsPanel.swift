import SwiftUI
import TNEditor
import TNModel

/// The categories down Settings' sidebar, each its own page.
enum SettingsPage: String, CaseIterable, Identifiable, Hashable {
    case appearance, home, search, editor, pencil, fonts, assistant, cloud, about

    var id: Self { self }

    var title: String {
        switch self {
        case .appearance: "Appearance"
        case .home: "Home"
        case .search: "Search"
        case .editor: "Editor"
        case .pencil: "Pencil & gestures"
        case .fonts: "Fonts"
        case .assistant: "Assistant"
        case .cloud: "Backup & sync"
        case .about: "About"
        }
    }

    /// The glyph each wears in the sidebar: the same one the app uses for
    /// the thing where it has one, the Ask button's bubble for the
    /// assistant.
    var symbol: Icon {
        switch self {
        case .appearance: .appearance
        case .home: .home
        case .search: .search
        case .editor: .editorBar
        case .pencil: .applePencil
        case .fonts: .fonts
        case .assistant: .ask
        case .cloud: .cloud
        case .about: .info
        }
    }
}

/// A page pushed inside a category.
enum SettingsRoute: Hashable {
    case gesture(SettingsGesture)
    case memories
    case keptOut
    case readingLanguages
    case cloud(CloudKind)
    case importDifferences
    case fonts(FontRoute)
}

/// Settings, built as iPadOS builds its own: a sidebar of categories, and
/// each category a page of grouped rows, drawn in the theme's own trays.
///
/// It stays up after a tap: the app repaints under it, which is the only
/// way to compare two themes or two arrangements.
///
/// The sidebar has one toggle, in the card's top leading corner, and it
/// stays there whether the sidebar is out or not. The split view's own
/// toggles are two, one in the sidebar and one in the page, and the one in
/// the page showed through as the sidebar left (the maintainer, 9:23 of the
/// recording of 18 December 2026: "it should really be the same"); a
/// toggle in the page's bar alone fades out with the sidebar and fades back
/// in at the bar's new end, which is the same thing seen again.
struct SettingsPanel: View {
    @Environment(Workspace.self) private var workspace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var path: [SettingsRoute] = Self.launchPath
    @State private var columns = NavigationSplitViewVisibility.all
    /// Whether a gesture fits beside the list of them. Whichever page is in
    /// front says: nothing round them hears of a turn of the iPad.
    @State private var isWide = false
    /// The gesture being set, on the page of them.
    @State private var gesture: SettingsGesture? = LaunchScene.current.settingsShot?.gesture

    var body: some View {
        let theme = workspace.theme
        NavigationSplitView(columnVisibility: $columns) {
            SettingsSidebar()
                .navigationSplitViewColumnWidth(min: 220, ideal: 240, max: 280)
                .toolbar(removing: .sidebarToggle)
        } detail: {
            NavigationStack(path: $path) {
                page(workspace.settingsPage)
                    .navigationDestination(for: SettingsRoute.self) { route in
                        switch route {
                        case .gesture(let gesture): GesturePage(gesture: gesture, widened: widened)
                        case .memories: AskMemoriesPage()
                        case .keptOut: AskKeptOutPage()
                        case .readingLanguages: ReadingLanguagesPage()
                        case .cloud(.tuberNotes): AccountPage()
                        case .cloud(let kind): CloudServicePage(kind: kind)
                        case .importDifferences: ImportDifferencesPage()
                        case .fonts(let route): FontRoutePage(route: route)
                        }
                    }
            }
        }
        .navigationSplitViewStyle(.balanced)
        .overlay(alignment: .topLeading) {
            // While a page is pushed with the sidebar away, its back button
            // is where the toggle stands, so the toggle steps aside.
            if columns != .detailOnly || path.isEmpty {
                SidebarToggle(isShown: columns != .detailOnly) {
                    withAnimation(MacaronCurve.motion(MacaronCurve.pane, reduced: reduceMotion)) {
                        columns = columns == .detailOnly ? .all : .detailOnly
                    }
                }
                .padding(SidebarToggle.inset)
                .transition(.opacity)
            }
        }
        .animation(MacaronCurve.motion(MacaronCurve.fadeIn, reduced: reduceMotion), value: columns != .detailOnly || path.isEmpty)
        .tint(theme.accent.color)
        .environment(\.macaron, theme)
        .lockWindow(of: workspace, isHere: workspace.isSettingsShown)
        // A page chosen in the sidebar opens at its top, not inside a page
        // the last category had pushed.
        .onChange(of: workspace.settingsPage) { path = [] }
        .onAppear {
            guard let route = workspace.settingsRoute else { return }
            path = [route]
            workspace.settingsRoute = nil
        }
    }

    /// A gesture in front stays in front as the page finds room for the list
    /// beside it, and as it loses it, as a split view's detail does.
    private func widened(_ next: Bool) {
        let was = isWide
        isWide = next
        guard workspace.settingsPage == .pencil else { return }
        if isWide, case .gesture(let front)? = path.last {
            gesture = front
            path = []
        } else if !isWide, was, path.isEmpty, let gesture,
                  SettingsGesture.offered(for: workspace.pencil.triggers).contains(gesture) {
            path = [.gesture(gesture)]
        }
    }

    @ViewBuilder private func page(_ page: SettingsPage) -> some View {
        switch page {
        case .appearance: AppearanceSettingsPage()
        case .home: HomeSettingsPage()
        case .search: SearchSettingsPage()
        case .editor: EditorSettingsPage()
        case .pencil:
            PencilSettingsPage(isWide: isWide, path: $path, chosen: $gesture)
                .onGeometryChange(for: Bool.self) { $0.size.width >= PencilSettingsPage.wide } action: { widened($0) }
        case .fonts: FontsPage()
        case .assistant: AssistantSettingsPage()
        case .cloud: CloudSettingsPage()
        case .about: AboutSettingsPage()
        }
    }

    private static var launchPath: [SettingsRoute] {
        if let gesture = LaunchScene.current.settingsShot?.gesture { return [.gesture(gesture)] }
        return switch LaunchScene.current.settingsShot {
        case .languages?: [.readingLanguages]
        case .cloudAccount?: [.cloud(.tuberNotes)]
        case .cloudService?: [.cloud(.iCloud)]
        case .cloudWebDAV?: [.cloud(.webDAV)]
        case .importDifferences?: [.importDifferences]
        case .googleFonts?: [.fonts(.google)]
        case .font?: [.fonts(.google), .fonts(.font(LaunchScene.current.font ?? "Lobster"))]
        case .installFont?: [.fonts(.font(LaunchScene.current.font ?? "Lobster")), .fonts(.install(LaunchScene.current.font ?? "Lobster"))]
        default: []
        }
    }
}

/// The sidebar's one toggle: a round button of the system's glass, where
/// the bars' own buttons stand, at the height of the page's title and Done.
private struct SidebarToggle: View {
    let isShown: Bool
    let toggle: () -> Void

    @Environment(\.macaron) private var theme

    /// From the card's top and leading edges, as the bars inset their own.
    static let inset: CGFloat = 10
    private static let size: CGFloat = 44

    var body: some View {
        Button(action: toggle) {
            IconView(.pages)
                .font(GlassMetrics.regular.icon)
                .foregroundStyle(theme.text.color)
                .frame(width: Self.size, height: Self.size)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: Circle())
        .accessibilityLabel(isShown ? "Hide sidebar" : "Show sidebar")
    }
}

/// The categories, in the system's own sidebar.
private struct SettingsSidebar: View {
    @Environment(Workspace.self) private var workspace
    @Environment(\.macaron) private var theme

    var body: some View {
        List(selection: selection) {
            ForEach(SettingsPage.allCases) { page in
                Label {
                    SidebarName(page.title)
                } icon: {
                    IconView(page.symbol)
                }
                .sidebarRow()
                .sidebarInk()
                .tag(page)
            }
        }
        .listStyle(.sidebar)
        .sidebarRows()
        .scrollContentBackground(.hidden)
        .background(theme.ground.color)
        .navigationTitle("Settings")
    }

    /// The sidebar always has a page chosen: a tap on the chosen row keeps
    /// it rather than leaving the detail empty.
    private var selection: Binding<SettingsPage?> {
        Binding {
            workspace.settingsPage
        } set: { page in
            if let page { workspace.settingsPage = page }
        }
    }
}

/// One page of Settings: its groups down one scrolling column on the
/// theme's ground, its title in the bar, and Done, which puts Settings
/// away.
struct SettingsPageBody<Content: View>: View {
    let title: String
    /// Less than a page's margin beside something else on the page.
    var leading = SettingsMetrics.margin
    var trailing = SettingsMetrics.margin
    @ViewBuilder var content: () -> Content

    @Environment(Workspace.self) private var workspace
    @Environment(\.macaron) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Whether the page's name has scrolled up under the bar, where the
    /// bar's own title takes over from it, as a large title hands over to
    /// the bar in iPadOS's Settings.
    @State private var isNameUnderBar = false
    /// The name's line, grown with Larger Text as the name is.
    @ScaledMetric(relativeTo: .title) private var nameHeight = SettingsMetrics.nameHeight

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: SettingsMetrics.groupGap) {
                // The place's name is the largest text on it.
                Text(title)
                    .font(Macaron.title(.title))
                    .foregroundStyle(theme.text.color)
                    .padding(.leading, MacaronRadius.trayInset + SettingsMetrics.rowInset)
                    .accessibilityAddTraits(.isHeader)
                content()
            }
            .frame(maxWidth: SettingsMetrics.column, alignment: .leading)
            .frame(maxWidth: .infinity)
            .padding(.leading, leading)
            .padding(.trailing, trailing)
            .padding(.top, SettingsMetrics.top)
            .padding(.bottom, SettingsMetrics.margin)
        }
        .onScrollGeometryChange(for: Bool.self) { scroll in
            scroll.contentOffset.y + scroll.contentInsets.top > SettingsMetrics.top + nameHeight
        } action: { _, isUnder in
            withAnimation(MacaronCurve.motion(MacaronCurve.fadeIn, reduced: reduceMotion)) { isNameUnderBar = isUnder }
        }
        .background(theme.ground.color)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Text(title)
                    .font(Macaron.title(.body))
                    .foregroundStyle(theme.text.color)
                    .opacity(isNameUnderBar ? 1 : 0)
                    .accessibilityHidden(!isNameUnderBar)
            }
            SettingsDone()
        }
    }
}

/// Done, which puts Settings away, or the Fonts sheet, which shows the same
/// pages.
struct SettingsDone: ToolbarContent {
    @Environment(Workspace.self) private var workspace
    @Environment(FontPick.self) private var pick: FontPick?

    var body: some ToolbarContent {
        ToolbarItem(placement: .confirmationAction) {
            Button("Done") {
                if let pick { pick.close() } else { workspace.isSettingsShown = false }
            }
        }
    }
}
