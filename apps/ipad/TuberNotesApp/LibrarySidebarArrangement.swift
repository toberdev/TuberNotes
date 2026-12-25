import SwiftUI
import TNLibrary
import TNModel

/// Arrangement B: the system's sidebar, holding the collections with their
/// counts and the folder tree, beside a listing that leads with the place's
/// name, then the notebooks you were last in and the folders before the
/// covers.
///
/// The sidebar lists places and nothing else. It once listed the open
/// notebooks too, as rows like the folders', and a tap on one left Home for
/// the notebook where every other row showed a place beside it: the
/// maintainer found it unexpected (2026-12-18). An open notebook is found
/// by its cover or in Jump back in, the editor's top row lists every one,
/// and its menu here closes it.
///
/// A `NavigationSplitView`, so the sidebar is iPadOS's own: its glass, its
/// button where iPadOS puts it, the button and the sidebar moving together,
/// and the sidebar folding into a stack in a narrow window.
extension LibraryView {
    var sidebarArrangement: some View {
        NavigationSplitView(columnVisibility: $sidebarVisibility) {
            LibrarySidebar(browser: browser, cards: workspace.cards, openSettings: { isShowingSettings = true }, openFolder: openFolder, drop: dropTarget, menu: itemMenu)
        } detail: {
            if browser.section == .review {
                review(hasSections: false)
            } else {
                Group {
                    if browser.section == .trash {
                        LibraryTrashView(browser: browser)
                    } else if showsTasks {
                        LibraryTasksView(tasks: workspace.tasks)
                    } else {
                        sections(hasRecent: true, tap: tap)
                    }
                }
                .libraryBar(title: browser.title, hasSections: false, search: Bindable(browser).searchText, searchAsks: workspace.searchAsks, isCovered: workspace.activeTabID != nil) {
                    listingToolbar(sections: false, settings: false)
                }
            }
        }
        .navigationSplitViewStyle(.balanced)
    }
}

/// Where the sidebar says you are: a collection, or a folder in Documents.
private enum SidebarPlace: Hashable {
    case section(LibrarySection)
    case folder(String)
}

/// The sidebar: the collections with their counts and the folder tree, with
/// Settings at the leading end of its bar and no title over it.
///
/// The tree's open folders are this view's own: which branches are showing
/// is presentation, and the place you are in is the browser's.
private struct LibrarySidebar<MenuContent: View>: View {
    let browser: LibraryBrowser
    let cards: CardDesk
    let openSettings: () -> Void
    let openFolder: (LibraryItem) -> Void
    let drop: (LibraryItem) -> LibraryDropTarget
    @ViewBuilder let menu: (LibraryItem) -> MenuContent

    @Environment(Workspace.self) private var workspace
    @Environment(\.macaron) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var expanded: Set<String> = []

    var body: some View {
        List(selection: place) {
            Section {
                ForEach(LibrarySection.shown(in: workspace), id: \.self) { section in
                    Label {
                        SidebarName(section.title)
                    } icon: {
                        IconView(section.symbol)
                    }
                    .sidebarRow()
                    .badge(count(of: section) ?? 0)
                    .sidebarInk()
                    .modifier(LibrarySidebarDrop(target: target(of: section)))
                    .tag(SidebarPlace.section(section))
                }
            }
            if let overview = browser.overview, !overview.folders.isEmpty {
                Section("Folders") {
                    ForEach(overview.visibleFolders(expanded: expanded)) { folder in
                        folderRow(folder)
                            .tag(SidebarPlace.folder(folder.item.relativePath))
                    }
                }
            }
        }
        .listStyle(.sidebar)
        // The system writes a chosen row in white and fills it with the tint,
        // which over the library is the text's own color: near white after
        // dark. There it is the accent, as in Settings.
        .tint(theme.invertsMix ? theme.accent.color : theme.text.color)
        .sidebarRows()
        .animation(MacaronCurve.motion(MacaronCurve.arrive, reduced: reduceMotion), value: expanded)
        .animation(MacaronCurve.motion(MacaronCurve.arrive, reduced: reduceMotion), value: LibrarySection.shown(in: workspace))
        // Named for VoiceOver and the app switcher, and not drawn: the
        // listing beside it already leads with the place's name, so a
        // "Home" over the sidebar said where you were twice (the
        // maintainer, 2026-12-19: "get rid of the "Home" title at the top").
        .navigationTitle("Home")
        .toolbar(removing: .title)
        .toolbar {
            // At the sidebar's leading edge, clear of the system's sidebar
            // button at its trailing one (the maintainer, 2026-12-19: "move
            // the cog left aligned").
            ToolbarItem(placement: .topBarLeading) {
                Button(action: openSettings) { IconLabel("Settings", .settings) }
            }
        }
        // The place you are in is never hidden in the tree.
        .onAppear { expanded.formUnion(LibraryOverview.ancestors(of: browser.folder)) }
        .onChange(of: browser.folder) { _, folder in
            expanded.formUnion(LibraryOverview.ancestors(of: folder))
        }
    }

    /// Documents is the place at its root only; inside a folder the
    /// folder's own row is, so one row says where you are.
    private var place: Binding<SidebarPlace?> {
        Binding(
            get: {
                browser.section == .documents && !browser.folder.isEmpty
                    ? .folder(browser.folder) : .section(browser.section)
            },
            set: { place in
                switch place {
                case .section(.documents): browser.showDocuments()
                case .section(let section): browser.section = section
                case .folder(let path):
                    guard let folder = browser.overview?.folders.first(where: { $0.item.relativePath == path }) else { return }
                    openFolder(folder.item)
                case nil: break
                }
            }
        )
    }

    /// Documents is the library's top, and Trash the trash. The others hold
    /// nothing of their own.
    private func target(of section: LibrarySection) -> LibraryDropTarget? {
        switch section {
        case .documents: LibraryDropTarget(place: .folder("")) { browser.showDocuments() }
        case .trash: LibraryDropTarget(place: .trash)
        case .favorites, .tasks, .review: nil
        }
    }

    private func count(of section: LibrarySection) -> Int? {
        if section == .review { return cards.dueToday }
        guard let overview = browser.overview else { return nil }
        switch section {
        case .documents: return overview.notebookCount
        case .favorites: return overview.favoriteCount
        case .review: return nil
        case .trash: return overview.trashCount
        case .tasks: return workspace.tasks.toDoCount
        }
    }

    /// Folders at the same depth align at the leading edge. The disclosure
    /// sits at the trailing end when there is a branch to expand.
    private func folderRow(_ folder: LibraryOverview.Folder) -> some View {
        let path = folder.item.relativePath
        let isOpen = expanded.contains(path)
        let decoration = folder.item.decoration ?? .plain
        return HStack(spacing: Spacing.s) {
            Label {
                SidebarName(folder.item.name)
            } icon: {
                IconView(decoration.symbol.icon)
                    .environment(\.iconMarker, .folder(decoration.color))
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if folder.hasSubfolders {
                Button {
                    if isOpen { expanded.remove(path) } else { expanded.insert(path) }
                } label: {
                    IconView(.chevronRight)
                        .font(Macaron.title(.caption2))
                        .foregroundStyle(theme.muted.color)
                        .rotationEffect(.degrees(isOpen ? 90 : 0))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isOpen ? "Collapse \(folder.item.name)" : "Expand \(folder.item.name)")
            }
        }
        .padding(.leading, CGFloat(folder.depth) * Spacing.m)
        .sidebarRow()
        .badge(folder.notebookCount)
        .sidebarInk()
        // Its icons in the text's color, as the listing's menus have them, and
        // not in the list's tint.
        .contextMenu { menu(folder.item).tint(theme.text.color) }
        .onDrag { lifted(folder.item, browser) }
        .modifier(LibrarySidebarDrop(target: drop(folder.item)))
    }
}

/// A row that stands for a place takes a drop, as a folder's cell does.
private struct LibrarySidebarDrop: ViewModifier {
    let target: LibraryDropTarget?

    @State private var isTargeted = false
    @Environment(\.macaron) private var theme

    func body(content: Content) -> some View {
        content
            .contentShape(.rect)
            .libraryDrop(on: target, isInList: true, isTargeted: $isTargeted)
            .background {
                if isTargeted {
                    RoundedRectangle(cornerRadius: LibraryTrayMetrics.radius, style: .continuous)
                        .fill(theme.heldWash)
                }
            }
    }
}

/// The notebooks changed last, as cards with the top of the first page on
/// each, at one width: as many as fit on one line, four at most. One card
/// is the width of four's, not the width of the screen; a card arriving or
/// leaving moves the others along.
///
/// How many is worked out from the width the row is given, not left to a
/// `ViewThatFits`: that one builds its candidates while it lays out, and
/// SwiftUI lays out off the main thread while anything in the listing
/// animates, where building a card, which is the main actor's, traps.
struct LibraryJumpBackIn<MenuContent: View>: View {
    let items: [LibraryItem]
    let browser: LibraryBrowser
    @ViewBuilder let menu: (LibraryItem) -> MenuContent
    let tap: (LibraryItem) -> Void

    private var cardWidth: CGFloat { 200 }
    private var gap: CGFloat { Spacing.m }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var width: CGFloat = 0

    var body: some View {
        let shown = Array(items.prefix(fitting))
        HStack(spacing: gap) {
            ForEach(shown) { item in
                LibraryRecentCard(item: item, browser: browser)
                    .frame(width: cardWidth)
                    .contextMenu { menu(item) }
                    .onDrag { lifted(item, browser) }
                    .onTapGesture { tap(item) }
                    .transition(.appear(reduced: reduceMotion))
            }
        }
        // The width it is given, though the cards are wider: a row as wide as
        // its cards measured itself, kept them all in a narrower window, and
        // held the whole listing out at that width.
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        .animation(MacaronCurve.motion(MacaronCurve.arrive, reduced: reduceMotion), value: shown.map(\.id))
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { measured in
            // The first width is the row arriving, whole, with its listing;
            // only a later one makes room for a card or takes it.
            var transaction = Transaction()
            transaction.disablesAnimations = width == 0
            withTransaction(transaction) { width = measured }
        }
    }

    /// As many cards as the row holds, and one at least.
    private var fitting: Int {
        let fits = Int((width + gap) / (cardWidth + gap))
        return max(1, min(items.count, fits))
    }
}
