import CoreGraphics
import SwiftUI
import TNLibrary
import TNModel
import UniformTypeIdentifiers

/// Where an item lives, shown only while a search is running: a search
/// lists the whole library, and a bare name does not say which folder it
/// came from. Nil at the root, where there is nothing to say.
@MainActor private func parentWhileSearching(_ item: LibraryItem, _ browser: LibraryBrowser) -> String? {
    guard !browser.searchText.isEmpty, !item.parentPath.isEmpty else { return nil }
    return item.parentPath
}

/// The date a cell shows is the one the listing is ordered by, so a listing
/// sorted by creation date does not read as out of order.
@MainActor private func shownDate(_ item: LibraryItem, _ browser: LibraryBrowser) -> Date {
    browser.options.sortKey == .dateCreated ? item.createdAt : item.modifiedAt
}

/// The drag payload: relative paths, because a path is what a move takes and
/// what a selection already holds. Declared beside the cells that carry it
/// and not `private`, because `LibraryView` names the type too.
struct DraggedLibraryItems: Transferable, Codable {
    static let type = UTType(exportedAs: "com.tubernotes.items")
    let paths: [String]

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: type)
    }
}

/// What a drag off a cell carries: the whole selection when this cell is in
/// it, and this one item otherwise. So a chosen set moves in one gesture,
/// and dragging something that is not chosen does not quietly take the set
/// with it.
@MainActor private func dragged(_ item: LibraryItem, _ browser: LibraryBrowser) -> DraggedLibraryItems {
    let chosen = browser.selection ?? []
    let paths = chosen.contains(item.relativePath) ? chosen : [item.relativePath]
    browser.library.carried = paths
    return DraggedLibraryItems(paths: paths.sorted())
}

/// That, as `onDrag` takes it: what `draggable` lifts may only be copied, and
/// a drop that would move it is called off. And for the edge of the screen, a
/// notebook that is dragged by itself.
@MainActor func lifted(_ item: LibraryItem, _ browser: LibraryBrowser) -> NSItemProvider {
    let carried = dragged(item, browser)
    return .dragging(carried, opening: carried.paths.count == 1 && item.fault == nil ? item.notebookID : nil)
}

/// A cell takes the accent's ring when it is chosen for an action, or when
/// it is the notebook whose details the inspector is showing.
@MainActor private func isChosenOrInspected(_ item: LibraryItem, _ browser: LibraryBrowser) -> Bool {
    browser.selection?.contains(item.relativePath) == true || browser.inspected == item.relativePath
}

/// A cell's card, which takes the accent's ring when the cell is chosen. A
/// face and not a `Keycap`, because a cell's tap belongs to the listing,
/// the only place that knows whether a tap opens a notebook or chooses it.
struct LibraryCap<Content: View>: View {
    let fill: RGBA8
    var isSunk = false
    /// Whether what it holds covers it to the edge, as a notebook's cover
    /// does (`KeycapFace.isCovered`). The card's ring is then drawn over
    /// it, the one ring every card has, which under the cover showed only
    /// where the cover's edge let it through.
    var isCovered = false
    @ViewBuilder var content: () -> Content

    @Environment(\.macaron) private var theme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Macaron.chipRadius, style: .continuous)
        content()
            .clipShape(shape)
            .overlay { if isCovered { shape.strokeBorder(theme.edge, lineWidth: Macaron.line) } }
            .modifier(KeycapFace(fill: fill, style: .card, isHeld: isSunk, isCovered: isCovered))
            .padding(.bottom, Macaron.chipWall)
    }
}

private extension View {
    /// A card comes up a little under a pointer, as an app does on the Home
    /// Screen.
    func cardHover() -> some View {
        contentShape(.hoverEffect, RoundedRectangle(cornerRadius: Macaron.chipRadius, style: .continuous))
            .hoverEffect(.lift)
    }
}

/// A menu's button, as a cap's face: the menu needs the tap to open with.
struct MacaronMenuCap<Label: View, Content: View>: View {
    var fill: RGBA8?
    var padding: CGFloat = 12
    var height: CGFloat = Macaron.chip
    var style: CapStyle = .button
    @ViewBuilder var menu: () -> Content
    @ViewBuilder var label: () -> Label

    @Environment(\.macaron) private var theme

    var body: some View {
        Menu {
            menu()
        } label: {
            label()
                .frame(height: height)
                .padding(.horizontal, padding)
                .modifier(KeycapFace(fill: fill ?? theme.chrome, style: style))
                .contentShape(.rect)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
    }
}

/// A folder is a destination and a notebook is not, so a notebook cell takes
/// no drop modifier at all rather than one that refuses every drop. The
/// highlight is drawn here, over whichever cell this wraps.
private struct LibraryFolderDrop: ViewModifier {
    let item: LibraryItem
    let drop: LibraryDropTarget

    @State private var isTargeted = false
    @Environment(\.macaron) private var theme

    func body(content: Content) -> some View {
        if item.kind == .folder {
            content
                .libraryDrop(on: drop, isTargeted: $isTargeted)
                // Dashed: what is being offered to this folder has no body
                // here until it is let go of.
                .overlay {
                    RoundedRectangle(cornerRadius: Macaron.chipRadius, style: .continuous)
                        .strokeBorder(
                            theme.accent.color,
                            style: StrokeStyle(lineWidth: Macaron.dashLine, dash: Macaron.dash)
                        )
                        .opacity(isTargeted ? 1 : 0)
                }
        } else {
            content
        }
    }
}

/// One notebook in the grid: the cover, the star on it, the name
/// with the chevron menu beside it, the date beneath, all from the cover's
/// leading edge, as a Jump back in card reads. The menu is passed in
/// because the actions it offers need the browser's sheets and alerts, which
/// live one level up.
struct LibraryGridCell<MenuContent: View>: View {
    let item: LibraryItem
    let browser: LibraryBrowser
    /// Where a drop on this cell goes.
    let drop: LibraryDropTarget
    @ViewBuilder let menu: () -> MenuContent

    @Environment(\.macaron) private var theme

    private var isChosen: Bool { isChosenOrInspected(item, browser) }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            LibraryCap(fill: theme.paper, isSunk: isChosen, isCovered: true) {
                LibraryCover(item: item, browser: browser)
                    .aspectRatio(3.0 / 4.0, contentMode: .fit)
            }
            .cardHover()
            .notebookHeroSource(item.relativePath, on: .listing, radius: Macaron.chipRadius)
            .overlay(alignment: .topTrailing) {
                LibraryFavoriteStar(item: item, browser: browser)
            }
            // A name sits 8 under the cover it names.
            .padding(.bottom, Spacing.xs)

            // The menu ends the name's first line, on its baseline, at the
            // cover's trailing edge.
            HStack(alignment: .firstTextBaseline, spacing: Spacing.xs) {
                Text(item.name)
                    .font(Macaron.title(.subheadline))
                    .foregroundStyle(theme.text.color)
                    // What opens it, to VoiceOver: a tap on the cell.
                    .accessibilityAddTraits(.isButton)
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .frame(maxWidth: .infinity, alignment: .leading)
                LibraryChevronMenu(name: item.name, menu: menu)
                    // The dots end at the cover's edge, and the target round
                    // them takes no room from the lines.
                    .padding(.vertical, -Spacing.m)
                    .padding(.trailing, -Spacing.m)
            }

            LibraryItemDate(item: item, date: shownDate(item, browser))

            if let fault = item.fault {
                Text(fault.description)
                    .font(Macaron.body(.caption))
                    .foregroundStyle(theme.muted.color)
            }

            if let parent = parentWhileSearching(item, browser) {
                Text(parent)
                    .font(Macaron.body(.caption2))
                    .foregroundStyle(theme.muted.color)
                    .lineLimit(1)
                    .truncationMode(.head)
            }
        }
        .contentShape(.rect)
        .contextMenu { menu() }
        .onDrag { lifted(item, browser) }
        .modifier(LibraryFolderDrop(item: item, drop: drop))
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}

/// What a row shows of its item: a notebook's cover, or a folder's symbol.
struct LibraryRowPicture: View {
    let item: LibraryItem
    let browser: LibraryBrowser

    @Environment(\.macaron) private var theme

    var body: some View {
        Group {
            switch item.kind {
            case .notebook:
                LibraryCover(item: item, browser: browser)
                    .clipShape(RoundedRectangle(cornerRadius: MacaronRadius.tile, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: MacaronRadius.tile, style: .continuous)
                            .strokeBorder(theme.edge, lineWidth: Macaron.line)
                    }
                    .macaronSurface(theme.paper, radius: MacaronRadius.tile, inset: Macaron.line)
                    .notebookHeroSource(item.relativePath, on: .listing, radius: MacaronRadius.tile)
            case .folder:
                // One box for every symbol, or a tall one towers.
                LibraryFolderGlyph(decoration: item.decoration)
                    .frame(width: 26, height: 26)
            }
        }
        .frame(width: 36, height: 48)
    }
}

/// One list row: a small cover, the name over its date, then the same menu,
/// and the same star and menu, in the same two columns on every row.
struct LibraryListRow<MenuContent: View>: View {
    let item: LibraryItem
    let browser: LibraryBrowser
    /// Whether a line parts it from the row over it.
    let hasLine: Bool
    let drop: LibraryDropTarget
    @ViewBuilder let menu: () -> MenuContent

    @Environment(\.macaron) private var theme

    private var isChosen: Bool { isChosenOrInspected(item, browser) }

    var body: some View {
        LibraryRow(isChosen: isChosen) {
            HStack(spacing: Spacing.m) {
                LibraryRowPicture(item: item, browser: browser)

                VStack(alignment: .leading, spacing: Spacing.xs) {
                    Text(item.name)
                        .font(Macaron.title(.subheadline))
                        .foregroundStyle(theme.text.color)
                        // What opens it, to VoiceOver: a tap on the cell.
                        .accessibilityAddTraits(.isButton)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .folderName(item)
                    LibraryItemDate(item: item, date: shownDate(item, browser))

                    if let fault = item.fault {
                        Text(fault.description)
                            .font(Macaron.body(.caption))
                            .foregroundStyle(theme.muted.color)
                            .lineLimit(2)
                    }

                    if let parent = parentWhileSearching(item, browser) {
                        Text(parent)
                            .font(Macaron.body(.caption2))
                            .foregroundStyle(theme.muted.color)
                            .lineLimit(1)
                            .truncationMode(.head)
                    }
                }

                Spacer(minLength: 0)

                HStack(spacing: 0) {
                    LibraryFavoriteStar(item: item, browser: browser, isOnCover: false)
                    LibraryChevronMenu(name: item.name, menu: menu)
                }
            }
            .padding(.leading, Macaron.inset)
            // The menu's own target reaches past its dots.
            .padding(.trailing, Spacing.xs)
            .padding(.vertical, Spacing.s)
        }
        .overlay(alignment: .top) {
            if hasLine { Rectangle().fill(theme.hairline).frame(height: Macaron.line) }
        }
        .folderCard(item, radius: 0, fill: theme.chrome.color, hasEdge: false) { self }
        .contentShape(.rect)
        .contextMenu { menu() }
        .onDrag { lifted(item, browser) }
        .modifier(LibraryFolderDrop(item: item, drop: drop))
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}

/// A folder as a wide card, over the notebooks in every arrangement:
/// its glyph on the recessed grey, its name, and how many notebooks are
/// under it, with the same menu, star, drop and choosing a folder's cell has.
struct LibraryFolderCard<MenuContent: View>: View {
    let item: LibraryItem
    /// Nil while the overview that counts it is unread.
    let notebookCount: Int?
    let browser: LibraryBrowser
    let drop: LibraryDropTarget
    @ViewBuilder let menu: () -> MenuContent

    @Environment(\.macaron) private var theme

    private var isChosen: Bool { isChosenOrInspected(item, browser) }

    var body: some View {
        LibraryCap(fill: theme.chrome, isSunk: isChosen) { face }
            .cardHover()
        .folderCard(item, radius: Macaron.chipRadius, fill: theme.chrome.color, hasEdge: true) { face }
        .contentShape(.rect)
        .contextMenu { menu() }
        .onDrag { lifted(item, browser) }
        .modifier(LibraryFolderDrop(item: item, drop: drop))
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }

    private var face: some View {
        HStack(spacing: Spacing.m) {
            LibraryFolderGlyph(decoration: item.decoration)
                .frame(width: 22, height: 22)
                .frame(width: 34, height: 34)
                .background {
                    RoundedRectangle(cornerRadius: Macaron.swatchRadius, style: .continuous)
                        .fill(theme.hover.color)
                }
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(item.name)
                    .font(Macaron.title(.subheadline))
                    .foregroundStyle(theme.text.color)
                    // What opens it, to VoiceOver: a tap on the cell.
                    .accessibilityAddTraits(.isButton)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .folderName(item)
                if let fault = item.fault {
                    Text(fault.description)
                        .font(Macaron.body(.caption))
                        .foregroundStyle(theme.muted.color)
                        .lineLimit(1)
                } else if let notebookCount {
                    Text(verbatim: notebookCount == 1 ? "1 notebook" : "\(notebookCount) notebooks")
                        .font(Macaron.body(.caption).monospacedDigit())
                        .foregroundStyle(theme.muted.color)
                }
            }
            Spacer(minLength: 0)
            LibraryChevronMenu(name: item.name, menu: menu)
                // The name runs up to the dots, over the target's edge.
                .padding(.leading, -Spacing.xl)
        }
        .padding(.leading, Spacing.s)
        .padding(.vertical, Spacing.xs)
        // Taller with Larger Text, so a name and its count never overlap.
        .frame(minHeight: 52)
    }
}

/// The line under an item's name: when it was changed, or that it is locked,
/// after the mark that says a whiteboard from a notebook.
struct LibraryItemDate: View {
    let item: LibraryItem
    let date: Date

    @Environment(Workspace.self) private var workspace
    @Environment(\.macaron) private var theme

    private var isLocked: Bool { workspace.library.locks.hides(item) }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.xs) {
            if item.document == .whiteboard {
                IconView(WhiteboardMark.symbol)
                    .accessibilityLabel("Whiteboard")
            }
            // When it was written in is its own business too.
            Text(isLocked ? "Locked" : LibraryStyle.dates.listed(date))
        }
        .font(Macaron.body(.caption).monospacedDigit())
        .foregroundStyle(theme.muted.color)
        .lineLimit(1)
    }
}

/// A notebook changed lately, as a wide card: the top of its first page, its
/// name, and when it was changed. The page it was left on and its page
/// count are not drawn: the listing does not carry them, and only an open
/// notebook knows them.
struct LibraryRecentCard: View {
    let item: LibraryItem
    let browser: LibraryBrowser

    @Environment(Workspace.self) private var workspace
    @Environment(\.macaron) private var theme

    private var isChosen: Bool { isChosenOrInspected(item, browser) }

    var body: some View {
        LibraryCap(fill: theme.chrome, isSunk: isChosen) {
            VStack(alignment: .leading, spacing: Spacing.s) {
                // The top of the page, where the writing starts.
                Color.clear
                    .frame(maxWidth: .infinity)
                    .frame(height: 76)
                    .overlay(alignment: .top) {
                        if workspace.library.locks.hides(item) {
                            LockedCover()
                        } else {
                            LibraryCover(item: item, browser: browser)
                                .aspectRatio(3.0 / 4.0, contentMode: .fill)
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: Macaron.swatchRadius, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: Macaron.swatchRadius, style: .continuous)
                            .strokeBorder(theme.hairline, lineWidth: Macaron.line)
                    }
                    .notebookHeroSource(item.relativePath, on: .recent, radius: Macaron.swatchRadius, anchor: .top)
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text(item.name)
                        .font(Macaron.title(.subheadline))
                        .foregroundStyle(theme.text.color)
                        .lineLimit(1)
                    LibraryItemDate(item: item, date: item.modifiedAt)
                }
                .padding(.horizontal, Spacing.xxs)
            }
            .padding(Spacing.s)
        }
        .cardHover()
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isChosen ? [.isButton, .isSelected] : .isButton)
    }
}

/// The listing's first cell: an empty slot that creates on the setup named
/// beneath it, with no sheet in the way. A cell and not a `Keycap`, because
/// its height follows the grid's width, and its tap is the listing's.
struct NewNotebookTile: View {
    let setup: NotebookSetup?
    let isEnabled: Bool

    @Environment(\.macaron) private var theme

    var body: some View {
        VStack(spacing: Spacing.xs) {
            // A slot with nothing in it yet: dashed, with no card under it.
            NewNotebookSlot(symbol: .title2)
                .aspectRatio(3.0 / 4.0, contentMode: .fit)
                .padding(.bottom, Spacing.xs)
            Text("New notebook")
                .font(Macaron.title(.subheadline))
                .foregroundStyle(theme.text.color)
            Text(PageNames.setup(setup))
                .font(Macaron.body(.caption))
                .foregroundStyle(theme.muted.color)
        }
        .opacity(isEnabled ? 1 : 0.4)
        .contentShape(.rect)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("New notebook, \(PageNames.setup(setup))")
        .accessibilityAddTraits(.isButton)
    }
}

/// `NewNotebookTile` on the list layout's row.
struct NewNotebookRow: View {
    let setup: NotebookSetup?
    let isEnabled: Bool

    @Environment(\.macaron) private var theme

    var body: some View {
        LibraryRow(isChosen: false) {
            HStack(spacing: Spacing.m) {
                NewNotebookSlot(symbol: .subheadline)
                    .frame(width: 36, height: 48)
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    Text("New notebook")
                        .font(Macaron.title(.subheadline))
                        .foregroundStyle(theme.text.color)
                    Text(PageNames.setup(setup))
                        .font(Macaron.body(.caption))
                        .foregroundStyle(theme.muted.color)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Macaron.inset)
            .padding(.vertical, Spacing.s)
        }
        .opacity(isEnabled ? 1 : 0.4)
        .contentShape(.rect)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("New notebook, \(PageNames.setup(setup))")
        .accessibilityAddTraits(.isButton)
    }
}

/// Dashed, because the notebook it stands for has no body yet.
private struct NewNotebookSlot: View {
    let symbol: TypeScale

    @Environment(\.macaron) private var theme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Macaron.chipRadius, style: .continuous)
        shape.fill(theme.chrome.color.opacity(0.6))
            .overlay { shape.strokeBorder(theme.edge, style: StrokeStyle(lineWidth: Macaron.dashLine, dash: Macaron.dash)) }
            .overlay {
                IconView(.plus)
                    .font(Macaron.title(symbol))
                    .foregroundStyle(theme.muted.color)
            }
    }
}

/// One row of the list's card: the row's own content, on the hover grey
/// while it is chosen. The hairline between rows is the listing's.
struct LibraryRow<Content: View>: View {
    let isChosen: Bool
    @ViewBuilder var content: () -> Content

    @Environment(\.macaron) private var theme

    var body: some View {
        content()
            .frame(minHeight: 64)
            .background(isChosen ? theme.hover.color : theme.chrome.color)
            .overlay(alignment: .leading) {
                if isChosen {
                    Rectangle().fill(theme.accent.color).frame(width: 2)
                }
            }
            .hoverEffect(.highlight)
    }
}

/// The first page of a notebook, small: a portrait card with a page-stack
/// edge behind it. The pixels are this view's own presentation state, not
/// ink, and they are re-asked for whenever the package changes underneath,
/// and whenever the pages' setting or the theme would turn the page: a
/// cover is the page as it would open now.
///
/// It comes up with the cover on it when there is one in memory, and shows one
/// kept on the iPad a frame or two later (`Covers`). Only one that had to be
/// drawn fades in. Off the screen it holds none.
struct LibraryCover: View {
    let item: LibraryItem
    let browser: LibraryBrowser

    @Environment(Workspace.self) private var workspace

    private struct Ask: Equatable {
        let mark: UInt64
        /// How often the fonts have changed: words on it may be in one.
        let fonts: Int
        let setting: PagesSetting
        let dark: Bool
        /// Whether its notebook is open in a tab behind Home: its cover is
        /// drawn again each time Home comes back, from the notebook itself,
        /// as the page is now. The notebook's date moves only once it
        /// saves, so a cover asked for by its date alone still showed the
        /// page as it was when the notebook opened, and the notebook,
        /// going back into it, lost what had just been written.
        let isBehindHome: Bool
        let isLocked: Bool
        /// Whether it is in a listing that waits out of sight.
        let isAway: Bool
    }

    @Environment(\.macaron) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isListingAway) private var isAway
    @Environment(NotebookHero.self) private var hero: NotebookHero?
    @State private var image: CGImage?

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: Macaron.chipRadius, style: .continuous)
    }

    private var isLocked: Bool { workspace.library.locks.hides(item) }

    /// What it has, or what there is of it at once.
    private var shown: CGImage? {
        isAway ? nil : image ?? workspace.library.coverAtOnce(of: item, setting: workspace.pages, themeIsDark: theme.invertsMix)
    }

    var body: some View {
        // The card it sits on draws the ring and the shadow; the cover is
        // only the page.
        PageAppearance.resolve(notebook: nil, setting: workspace.pages, themeIsDark: theme.invertsMix).paper.color
            // Over it and not in its place: a page is not quite the cover's
            // shape, and a picture that fills one asks for the room it
            // spills into, which stood every cover wider than its column.
            .overlay {
                if isLocked {
                    LockedCover().transition(.opacity)
                } else if let shown {
                    Image(decorative: shown, scale: 1)
                        .resizable()
                        .scaledToFill()
                        .transition(.opacity)
                }
            }
            .clipShape(shape)
            .animation(MacaronCurve.motion(MacaronCurve.fadeIn, reduced: reduceMotion), value: isLocked)
            .task(id: Ask(
                mark: item.mark, fonts: workspace.fonts.changes, setting: workspace.pages, dark: theme.invertsMix,
                isBehindHome: workspace.activeTabID == nil && workspace.tabs.contains { $0.path == item.relativePath }, isLocked: isLocked,
                isAway: isAway
            )) { await look() }
            .onDisappear { image = nil }
    }

    private func look() async {
        // None is asked for, and the one there was is let go.
        guard !isLocked, !isAway else {
            image = nil
            if isLocked { hero?.forget(item.relativePath) }
            return
        }
        let library = workspace.library, setting = workspace.pages, isDark = theme.invertsMix
        if let kept = await library.keptCover(of: item, setting: setting, themeIsDark: isDark) {
            guard !Task.isCancelled else { return }
            show(kept, faded: false)
        }
        let cover = await library.cover(of: item, setting: setting, themeIsDark: isDark)
        guard !Task.isCancelled else { return }
        show(cover, faded: image == nil)
    }

    private func show(_ cover: CGImage?, faded: Bool) {
        if image !== cover {
            withAnimation(faded ? MacaronCurve.motion(MacaronCurve.fadeIn, reduced: reduceMotion) : nil) { image = cover }
        }
        // What the notebook shows as it goes into this cover.
        if let cover { hero?.remember(cover, of: item.relativePath) }
    }
}

/// A folder's symbol with the folder's colour for its highlighter, on the
/// recessed grey the cell gives it.
struct LibraryFolderGlyph: View {
    /// Nil when the sidecar holding it could not be read. Such a folder has
    /// lost its identity and its star and shows the fault; it draws as it
    /// drew before decoration existed rather than as nothing at all.
    let decoration: FolderDecoration?

    @Environment(\.macaron) private var theme

    private var shown: FolderDecoration { decoration ?? .plain }

    var body: some View {
        Image(icon: shown.symbol.icon)
            .resizable()
            .symbolRenderingMode(.palette)
            .foregroundStyle(theme.text.color, LibraryStyle.marker(shown.color, in: theme).color)
            .scaledToFit()
    }
}

/// The star sits on the cover, and favoriting
/// lives here and in no menu. It floats over the cover, so it is glass: a
/// small round pane, the star filled and in the amber once it is a
/// favorite. Drawn 28 across; the target is 44, its corner on the cover's.
/// In a list it is beside the name and over nothing, so it is the star
/// alone, quiet until it is a favorite.
struct LibraryFavoriteStar: View {
    let item: LibraryItem
    let browser: LibraryBrowser
    var isOnCover = true

    @Environment(Workspace.self) private var workspace
    @Environment(\.macaron) private var theme

    private var starred: Bool { browser.isFavorite(item) }

    var body: some View {
        // A star names an identity, so an item whose identity could not be
        // read has none to show.
        if item.identity != nil {
            Button {
                workspace.changeLibrary { await browser.toggleFavorite(item) }
            } label: {
                Group {
                    if isOnCover {
                        star(resting: theme.text)
                            .frame(width: 28, height: 28)
                            .glassEffect(.regular.tint(theme.glassTint).interactive(), in: Circle())
                            .overlay { Circle().strokeBorder(theme.glassEdge, lineWidth: Macaron.line) }
                    } else {
                        star(resting: theme.muted)
                    }
                }
                .frame(width: 44, height: 44)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(starred ? "Remove \(item.name) from Favorites" : "Add \(item.name) to Favorites")
        }
    }

    private func star(resting: RGBA8) -> some View {
        IconView(starred ? .favoriteOn : .favoriteOff)
            .font(Macaron.title(.footnote))
            .foregroundStyle((starred ? theme.secondary : resting).color)
    }
}

struct LibraryChevronMenu<MenuContent: View>: View {
    let name: String
    @ViewBuilder let menu: () -> MenuContent

    var body: some View {
        // Only the dots are drawn; the target round them is a finger's.
        MacaronMenuCap(padding: 0, height: 44, style: .ghost) {
            menu()
        } label: {
            IconView(.more)
                .font(Macaron.title(.footnote))
                .frame(width: 44)
        }
        .accessibilityLabel("Actions for \(name)")
    }
}

@MainActor
enum LibraryStyle {
    /// A folder's colour is durable per-folder data: it is chosen once and
    /// kept, so it cannot come off the theme's colours, which change under
    /// it when the theme does. The hexes are written out rather than taken
    /// from the system palette so that nothing in the library reaches for a
    /// colour the app did not pick. `.neutral` is what a folder draws in
    /// when it has never been decorated.
    static func rgba(of color: FolderColor) -> RGBA8 {
        switch color {
        case .neutral: RGBA8(red: 0xC7, green: 0xB8, blue: 0x9C, alpha: 0xFF)
        case .red: RGBA8(red: 0xFF, green: 0x6B, blue: 0x6B, alpha: 0xFF)
        case .orange: RGBA8(red: 0xFF, green: 0x9E, blue: 0x45, alpha: 0xFF)
        case .yellow: RGBA8(red: 0xFF, green: 0xD1, blue: 0x4A, alpha: 0xFF)
        case .green: RGBA8(red: 0x8F, green: 0xD4, blue: 0x6E, alpha: 0xFF)
        case .blue: RGBA8(red: 0x5C, green: 0xA8, blue: 0xE8, alpha: 0xFF)
        case .purple: RGBA8(red: 0xA8, green: 0x8C, blue: 0xE8, alpha: 0xFF)
        case .pink: RGBA8(red: 0xFF, green: 0x6B, blue: 0x8C, alpha: 0xFF)
        }
    }

    /// A folder's color as the highlighter in its icon and as its swatch.
    /// After dark the line over it is nearly white, and what it draws there,
    /// a die's dots or an op amp's signs, could not be read on the yellow or
    /// the beige as they are, so the color goes part of the way to the
    /// surface it is on.
    static func marker(_ color: FolderColor, in theme: Theme) -> RGBA8 {
        theme.invertsMix ? Theme.mix(rgba(of: color), toward: theme.chrome, 0.3) : rgba(of: color)
    }

    /// The library's dates, in the reader's language and calendar.
    static let dates = LibraryDates(locale: .autoupdatingCurrent, calendar: .autoupdatingCurrent)
}

/// When something in the library was made, changed or deleted, in words
/// set by the locale rather than written out, so a reader in another
/// language reads their own.
@MainActor
struct LibraryDates {
    private let calendar: Calendar
    private let named: DateFormatter
    private let day: DateFormatter
    private let dayAndYear: DateFormatter
    private let toTheMinute: DateFormatter

    init(locale: Locale, calendar: Calendar) {
        self.calendar = calendar
        func formatter(_ setUp: (DateFormatter) -> Void) -> DateFormatter {
            let formatter = DateFormatter()
            formatter.locale = locale
            formatter.calendar = calendar
            formatter.timeZone = calendar.timeZone
            setUp(formatter)
            return formatter
        }
        named = formatter {
            $0.dateStyle = .medium
            $0.timeStyle = .short
            $0.doesRelativeDateFormatting = true
        }
        day = formatter { $0.setLocalizedDateFormatFromTemplate("MMMd") }
        dayAndYear = formatter {
            $0.dateStyle = .medium
            $0.timeStyle = .none
        }
        toTheMinute = formatter {
            $0.dateStyle = .medium
            $0.timeStyle = .short
        }
    }

    /// At a glance, for a cover, a row or a card: today and yesterday by
    /// name and to the minute, the rest of this year by its day, earlier
    /// years with the year. "Today at 3:01 PM", "Dec 2", "Dec 18, 2025".
    func listed(_ date: Date) -> String {
        if calendar.isDateInToday(date) || calendar.isDateInYesterday(date) {
            return named.string(from: date)
        }
        if calendar.isDate(date, equalTo: .now, toGranularity: .year) {
            return day.string(from: date)
        }
        return dayAndYear.string(from: date)
    }

    /// The day and the minute, where the details are the point: an
    /// inspector's facts, the trash's line. "Dec 18, 2026 at 3:01 PM".
    func exact(_ date: Date) -> String {
        toTheMinute.string(from: date)
    }
}
