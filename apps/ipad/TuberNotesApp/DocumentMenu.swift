import SwiftUI
import TNCore
import TNEditor
import TNModel

/// The document menu, out of the open notebook's name: the page being read,
/// what is done to it, what is taken off it, how this notebook's pages look,
/// and how every notebook's pages behave (the maintainer, 2026-12-22: "I want
/// this to look much better").
///
/// One popover for all of it: a row that asks for more pushes its page in
/// from the side, and the popover takes that page's height as it comes.
struct DocumentMenu: View {
    let editor: EditorViewModel
    let name: String
    /// What the folder it is in is called.
    let folder: String
    /// Opened from the menu bar or a key, on one of its pages.
    let start: Start?
    /// Closes the menu, and opens this once it has gone.
    let leave: (Next) -> Void
    let close: () -> Void

    init(editor: EditorViewModel, name: String, folder: String, start: Start? = nil, leave: @escaping (Next) -> Void, close: @escaping () -> Void) {
        self.editor = editor
        self.name = name
        self.folder = folder
        self.start = start
        self.leave = leave
        self.close = close
        guard let start else { return }
        let first: Page = switch start {
        case .goTo: .goTo
        case .sideTabs: editor.sections.isEmpty ? .newSideTab : .sideTabs
        case .tags: .tags
        }
        _page = State(initialValue: first)
        _shown = State(initialValue: Self.scrolled(to: editor.navigatorPages[editor.currentPageIndex].id, at: editor.currentPageIndex))
    }

    enum Start {
        /// To type the page to go to.
        case goTo
        case sideTabs, tags
    }

    /// What the menu opens in its place: two presentations off one control
    /// at once put up one.
    enum Next {
        case share, template, saveTemplate, find, rename, move, whiteboard, cards, calendars, layers, lock, lockNow
    }

    private enum Page: Hashable {
        case main, rotate, items, goTo, trash, sideTabs, newSideTab
        case sideTab(SideTabID)
        case tags
        case tag(TagID)
    }

    @Environment(Workspace.self) private var workspace
    @Environment(\.macaron) private var theme
    @Environment(\.glassMetrics) private var metrics
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var page = Page.main
    /// Where Go to page is scrolled.
    @State private var shown = ScrollPosition(idType: PageID.self)
    @State private var height: CGFloat?
    @State private var room = PopoverRoom()
    /// The kinds of item ticked to delete.
    @State private var chosen: Set<PageItemKind> = []
    @State private var isCopied = false
    @State private var canPaste = false
    /// Something is written in My notes beside this page.
    @State private var hasNotes = false

    static let width: CGFloat = 320
    private static let padding = ToolSettingsMetrics.padding
    private static let gap = ToolSettingsMetrics.gap
    /// The tallest a page of pages gets before it scrolls.
    private static let tallest: CGFloat = 460

    private var current: NavigatorPage { editor.navigatorPages[editor.currentPageIndex] }

    var body: some View {
        ZStack(alignment: .top) {
            switch page {
            case .main: main.transition(.arrive(from: .leading, reduced: reduceMotion))
            case .rotate: rotate.transition(.arrive(from: .trailing, reduced: reduceMotion))
            case .items: items.transition(.arrive(from: .trailing, reduced: reduceMotion))
            case .goTo: goTo.transition(.arrive(from: .trailing, reduced: reduceMotion))
            case .trash: trash.transition(.arrive(from: .trailing, reduced: reduceMotion))
            case .sideTabs: sideTabs.transition(.arrive(from: .trailing, reduced: reduceMotion))
            case .newSideTab: newSideTab.transition(.arrive(from: .trailing, reduced: reduceMotion))
            case .sideTab(let tab): sideTab(tab).transition(.arrive(from: .trailing, reduced: reduceMotion))
            case .tags: tags.transition(.arrive(from: .trailing, reduced: reduceMotion))
            case .tag(let tag): self.tag(tag).transition(.arrive(from: .trailing, reduced: reduceMotion))
            }
        }
        .frame(width: Self.width)
        .modifier(RidingHeight(height: height ?? 0, isKnown: height != nil) {
            room.make(CGSize(width: Self.width, height: $0))
        })
        .clipped()
        .geometryGroup()
        .background { PopoverRoomProbe(room: room) }
        .onAppear { canPaste = editor.canPastePage }
        .task(id: current.id) { hasNotes = await editor.hasAside() }
    }

    /// One of the menu's pages. It says how tall it is as it comes on, and
    /// whenever a row on it comes or goes.
    private func paged(_ page: Page, @ViewBuilder content: () -> some View) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Self.gap) { content() }
                .padding(Self.padding)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { grow(to: $0, for: page) }
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(width: Self.width)
    }

    /// A pushed page, under a title that stays while the rest scrolls: the
    /// way back is never out of reach.
    private func pushed(
        _ page: Page, tallest: CGFloat = .infinity,
        @ViewBuilder content: () -> some View, @ViewBuilder title: () -> some View
    ) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Self.gap) { content() }
                .padding([.horizontal, .bottom], Self.padding)
                .padding(.top, Self.gap)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: {
                    grow(to: min($0 + MenuHeader.height + Self.padding, tallest), for: page)
                }
        }
        .scrollBounceBehavior(.basedOnSize)
        .safeAreaBar(edge: .top, spacing: 0) {
            title()
                .frame(height: MenuHeader.height)
                .padding([.horizontal, .top], Self.padding)
        }
        // Its own height from the start, though the popover is still on its
        // way there, so what it scrolls to as it opens stays in view.
        .frame(maxHeight: tallest, alignment: .top)
        .frame(width: Self.width)
    }

    private func grow(to next: CGFloat, for page: Page) {
        guard page == self.page else { return }
        withAnimation(height == nil || reduceMotion ? nil : MacaronCurve.pane) { height = next }
    }

    private func push(_ next: Page) {
        // Past the first rows, which are in view as it opens.
        if next == .goTo { shown = Self.scrolled(to: current.id, at: editor.currentPageIndex) }
        withAnimation(MacaronCurve.motion(MacaronCurve.pane, reduced: reduceMotion)) { page = next }
    }

    private static func scrolled(to page: PageID, at index: Int) -> ScrollPosition {
        index >= 6 ? ScrollPosition(id: page) : ScrollPosition(idType: PageID.self)
    }

    // MARK: The first page

    @ViewBuilder private var main: some View {
        if editor.isWhiteboard { board } else { pages }
    }

    /// A whiteboard's: the board being looked at, what is taken off it, what
    /// it is drawn on, and how every board behaves.
    private var board: some View {
        paged(.main) {
            header
            MenuGroup {
                finding
                moving
                presenting
                tagging
            }
            MenuGroup {
                deleteItems
                MenuRow("Clear board", symbol: .landscape) { editor.clearCurrentPage() }
                    .disabled(editor.currentItemCounts.isEmpty)
            }
            .disabled(editor.isReading)
            MenuLabel("Background")
            GlassTrack {
                ForEach(BoardGround.Kind.allCases, id: \.self) { ground in
                    GlassSegment(title: PageNames.paper(ground.pattern), isChosen: editor.boardGround == ground) { editor.setBoardGround(ground) }
                }
            }
            .padding(.horizontal, -metrics.trackMargin)
            .disabled(editor.isReading)
            .opacity(editor.isReading ? 0.4 : 1)
            MenuLabel("Boards in this whiteboard")
            appearance
            reading
            MenuLabel("All notebooks")
            MenuGroup {
                MenuToggle("Line up items", symbol: .lineUp, isOn: lassoOption(\.linesUp, in: workspace))
            }
        }
    }

    private var pages: some View {
        paged(.main) {
            header
            tiles
            around
            taking
            MenuLabel("Pages in this notebook")
            appearance
            reading
            MenuLabel("All notebooks")
            settings
        }
    }

    /// The page being read, and sharing the notebook, the one thing here
    /// done to all of it.
    private var header: some View {
        HStack(spacing: Spacing.m) {
            MenuThumbnail(editor: editor, page: current, box: CGSize(width: 44, height: 56))
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(editor.isWhiteboard ? BoardCell(page: current, number: editor.currentPageIndex + 1).name : "Page \(editor.currentPageIndex + 1)")
                    .font(Macaron.title(.body))
                    .foregroundStyle(theme.text.color)
                Text(name)
                    .font(Macaron.body(.caption))
                    .foregroundStyle(theme.muted.color)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            MacaronButton(title: "Share", icon: .share, fill: theme.accent) { leave(.share) }
        }
        .padding(.bottom, Spacing.xs)
    }

    private var tiles: some View {
        HStack(spacing: Spacing.s) {
            MenuTile("Bookmark", symbol: current.bookmark == nil ? .bookmark : .bookmarkOn, isHeld: current.bookmark != nil) { editor.toggleBookmark() }
                .accessibilityLabel("Bookmark page")
                .disabled(editor.isReading)
            MenuTile(isCopied ? "Copied" : "Copy", symbol: isCopied ? .check : .copy, action: copy)
                .accessibilityLabel(isCopied ? "Copied page" : "Copy page")
            MenuTile("Rotate", symbol: .rotateRight) { push(.rotate) }
                .accessibilityLabel("Rotate page")
                .disabled(editor.isReading)
            MenuTile("Template", symbol: .template) { leave(.template) }
                .accessibilityLabel("Change template")
                .disabled(editor.isReading)
        }
    }

    /// Keeping this page to start others from, going to another, and pasting
    /// one: only what can be done now.
    private var around: some View {
        MenuGroup {
            // First, where there is one: it is this page's own.
            if editor.isOnPlanner {
                MenuRow("Calendars", symbol: .calendar) { leave(.calendars) }
            }
            // How many there are, once there is more than the page itself.
            MenuRow("Layers", symbol: .layers, value: editor.plies.flatMap { $0.all.count > 1 ? "\($0.all.count)" : nil }) { leave(.layers) }
                .disabled(editor.isReading)
            finding
            moving
            presenting
            MenuRow("Make whiteboard", symbol: .whiteboard) { leave(.whiteboard) }
            if workspace.canWriteCards {
                MenuRow("Make cards from this page", symbol: .quiz) { leave(.cards) }
            }
            MenuRow("Save as template", symbol: .template) { leave(.saveTemplate) }
            if editor.pageCount > 1 {
                MenuRow("Go to page", symbol: .findPage, value: "\(editor.currentPageIndex + 1) of \(editor.pageCount)", leadsOn: true) { push(.goTo) }
            }
            tagging
            if !editor.sections.isEmpty || !editor.isReading {
                MenuRow("Side tabs", symbol: .sideTabs, value: editor.currentSection?.tab.name, leadsOn: true) { push(editor.sections.isEmpty ? .newSideTab : .sideTabs) }
            }
            if canPaste {
                MenuRow("Paste page", symbol: .paste) {
                    close()
                    Task { await editor.pastePage() }
                }
                .disabled(editor.isReading)
            }
        }
    }

    private var finding: some View {
        MenuRow(editor.isWhiteboard ? "Find in whiteboard" : "Find in notebook", symbol: .search) { leave(.find) }
    }

    /// The notebook's name and its folder, and the way to others without
    /// closing it.
    @ViewBuilder private var moving: some View {
        MenuRow("Rename", symbol: .rename) { leave(.rename) }
        MenuRow(editor.isWhiteboard ? "Move whiteboard" : "Move notebook", symbol: .move, value: folder) { leave(.move) }
    }

    /// The page on another screen, or the end of that. It says when this page
    /// has My notes, which are seen nowhere else but there, and why one with a
    /// lock can't be shown to anybody.
    private var presenting: some View {
        let desk = workspace.present, isLocked = workspace.library.locks.isLocked(editor.notebookID)
        return MenuRow(PresentDesk.title(isOn: desk.isOn), symbol: .present, value: isLocked && !desk.isOn ? "Locked" : hasNotes ? "My notes" : nil) {
            close()
            desk.toggle(editor.notebookID)
        }
        .disabled(isLocked && !desk.isOn)
    }

    private var taking: some View {
        let isEmpty = editor.currentItemCounts.isEmpty
        return MenuGroup {
            deleteItems
            // Of a page in layers, the one written on.
            MenuRow(editor.layerWrittenOn == nil ? "Clear page" : "Clear layer", symbol: .page, value: editor.layerWrittenOn) { editor.clearCurrentPage() }
                .disabled(isEmpty)
            // Left up, the menu would stand for the next page, and a second tap
            // would take that one too.
            MenuRow("Move to Trash", symbol: .trash, role: .destructive) {
                close()
                editor.moveCurrentPageToTrash()
            }
                .disabled(!editor.canTrashPages)
            if !editor.trashedPages.isEmpty {
                MenuRow("Pages in Trash", symbol: .undo, value: "\(editor.trashedPages.count)", leadsOn: true) { push(.trash) }
            }
        }
        .disabled(editor.isReading)
    }

    /// Open to read only, kept for this notebook on this iPad, and its lock.
    /// The rows that would change it dim where they are, so the menu does not
    /// jump under the finger that is on the switch.
    private var reading: some View {
        let isLocked = workspace.library.locks.isLocked(editor.notebookID)
        return MenuGroup {
            MenuToggle("Read only", symbol: .read, isOn: Binding(get: { editor.isReading }, set: { editor.setReading($0) }))
            if isLocked { MenuRow("Lock now", symbol: .lock) { leave(.lockNow) } }
            MenuRow(isLocked ? "Remove lock" : "Lock", symbol: isLocked ? .unlock : .lock) { leave(.lock) }
        }
    }

    private var deleteItems: some View {
        MenuRow("Delete items", symbol: .eraser, leadsOn: true) {
            chosen = []
            push(.items)
        }
        .disabled(editor.currentItemCounts.isEmpty)
    }

    /// The notebook's own page appearance, which wins over Settings'. Saved
    /// with the notebook; not undoable, as a paper change is not.
    private var appearance: some View {
        GlassTrack {
            // Its words whole, and the other two share what is left.
            segment(nil).fixedSize(horizontal: true, vertical: false)
            segment(.light)
            segment(.dark)
        }
        // As wide as the groups, without the margin a track keeps in a bar.
        .padding(.horizontal, -metrics.trackMargin)
    }

    private func segment(_ own: PageAppearance?) -> some View {
        GlassSegment(title: PageAppearance.title(of: own), isChosen: editor.ownAppearance == own) { editor.setOwnAppearance(own) }
    }

    /// The preferences that are about the page in front, the same ones as in
    /// Settings' Editor page.
    private var settings: some View {
        MenuGroup {
            MenuPicker("Scroll direction", symbol: workspace.scrolling.direction == .horizontal ? .fitWidth : .fitHeight, value: workspace.scrolling.direction.title) {
                Picker("Scroll direction", selection: scrollingOption(\.direction, in: workspace)) {
                    ForEach(PageScrolling.Direction.allCases, id: \.self) { Text($0.title).tag($0) }
                }
            }
            MenuPicker("Page turning", symbol: .turnPages, value: workspace.scrolling.turning.title) {
                Picker("Page turning", selection: scrollingOption(\.turning, in: workspace)) {
                    ForEach(PageScrolling.Turning.allCases, id: \.self) { Text($0.title).tag($0) }
                }
            }
            MenuToggle("Pull to add page", symbol: .pullToAdd, isOn: scrollingOption(\.pullsToAddPage, in: workspace))
            MenuToggle("Show page number", symbol: .number, isOn: chromeOption(\.showsPageNumber, in: workspace))
            MenuToggle("Line up items", symbol: .lineUp, isOn: lassoOption(\.linesUp, in: workspace))
        }
    }

    private func copy() {
        Task {
            await editor.copyCurrentPage()
            withAnimation(MacaronCurve.motion(MacaronCurve.arrive, reduced: reduceMotion)) {
                canPaste = editor.canPastePage
                isCopied = canPaste
            }
            try? await Task.sleep(for: .seconds(1.5))
            withAnimation(MacaronCurve.motion(MacaronCurve.control, reduced: reduceMotion)) { isCopied = false }
        }
    }

    // MARK: The pages it pushes

    private var rotate: some View {
        pushed(.rotate) {
            MenuGroup {
                ForEach(PageRotation.shown, id: \.self) { turn in
                    MenuRow(turn.title, symbol: turn.symbol) { editor.rotateCurrentPage(by: turn) }
                }
            }
        } title: {
            MenuHeader("Rotate page") { push(.main) }
        }
    }

    /// The kinds of item on the page, each with how many, and a button that
    /// says what it will take.
    private var items: some View {
        let counts = editor.currentItemCounts
        let kinds = PageItemKind.allCases.filter { counts[$0] != nil }
        let taken = kinds.filter(chosen.contains)
        let count = taken.reduce(0) { $0 + (counts[$1] ?? 0) }
        return pushed(.items) {
            MenuGroup {
                ForEach(kinds, id: \.self) { kind in
                    MenuTick(kind.title, symbol: kind.symbol, count: counts[kind] ?? 0, isOn: chosen.contains(kind)) {
                        chosen.formSymmetricDifference([kind])
                    }
                }
            }
            if let layer = editor.layerWrittenOn {
                MenuLabel("Only what's on \(layer).")
            }
            if editor.hasLockedItems {
                MenuLabel("Locked items stay.")
            }
            Keycap(
                fill: theme.accent, size: CGSize(width: Self.width - 2 * Self.padding, height: 44),
                radius: ToolSettingsMetrics.groupRadius, isEnabled: count > 0
            ) {
                editor.deleteItems(chosen)
                push(.main)
            } label: {
                Text(count == 1 ? "Delete 1 item" : count == 0 ? "Delete items" : "Delete \(count) items")
                    .font(Macaron.title(.subheadline))
                    .monospacedDigit()
            }
        } title: {
            MenuHeader("Delete items", action: taken.count == kinds.count ? "Select none" : "Select all") {
                chosen = taken.count == kinds.count ? [] : Set(kinds)
            } back: {
                push(.main)
            }
        }
    }

    private var goTo: some View {
        pushed(.goTo, tallest: Self.tallest) {
            PageGoer(count: editor.pageCount, isTyping: start == .goTo) { go(to: $0) }
            LazyVGrid(
                columns: Array(repeating: GridItem(.flexible(), spacing: Spacing.m, alignment: .top), count: 3), spacing: Spacing.m
            ) {
                ForEach(Array(editor.navigatorPages.enumerated()), id: \.element.id) { position, page in
                    VStack(spacing: Spacing.xs) {
                        PageCard(editor: editor, page: page, number: position + 1, width: Self.card) { go(to: position) }
                        Text(verbatim: "\(position + 1)")
                            .font(Macaron.title(.caption).monospacedDigit())
                            .foregroundStyle((page.isCurrent ? theme.accent : theme.muted).color)
                            .accessibilityHidden(true)
                    }
                }
            }
            .scrollTargetLayout()
            .padding(.top, Spacing.xs)
        } title: {
            MenuHeader("Go to page") { push(.main) }
        }
        .scrollPosition($shown, anchor: .center)
    }

    private static let card = (width - 2 * padding - 2 * Spacing.m) / 3

    private func go(to position: Int) {
        guard editor.navigatorPages.indices.contains(position) else { return }
        close()
        editor.scroll(to: editor.navigatorPages[position].id)
    }

    /// The notebook's side tabs, where a page zoomed in covers them: a tap goes
    /// to one, and each can be changed.
    private var sideTabs: some View {
        pushed(.sideTabs, tallest: Self.tallest) {
            MenuGroup {
                ForEach(editor.sections) { section in
                    SideTabRow(section: section, isCurrent: section.id == editor.currentSection?.id, canEdit: !editor.isReading) {
                        close()
                        editor.goToSection(section)
                    } edit: {
                        push(.sideTab(section.id))
                    }
                }
            }
            if !editor.isReading {
                MenuGroup {
                    MenuRow("Add side tab", symbol: .plus, value: "Page \(editor.currentPageIndex + 1)", leadsOn: true) { push(.newSideTab) }
                        // A page has one.
                        .disabled(editor.sideTabHere != nil)
                }
            }
        } title: {
            MenuHeader("Side tabs") { push(.main) }
        }
    }

    /// Said of a page and of a board: which it has, and the way to put one on.
    @ViewBuilder private var tagging: some View {
        if !editor.isReading || !editor.pageTags.isEmpty {
            MenuRow("Tags", symbol: .tag, value: editor.pageTags.isEmpty ? nil : editor.pageTags.map(\.name).joined(separator: ", "), leadsOn: true) { push(.tags) }
        }
    }

    private var tags: some View {
        pushed(.tags, tallest: Self.tallest) {
            TagPicker(editor: editor) { push(.tag($0.id)) }
        } title: {
            MenuHeader("Tags") { push(.main) }
        }
    }

    private func tag(_ id: TagID) -> some View {
        pushed(.tag(id), tallest: Self.tallest) {
            if let tag = (editor.pageTags + workspace.tags.tags.all).first(where: { $0.ids.contains(id) }) {
                TagPage(editor: editor, tag: tag, go: close) { push(.tags) }
            }
        } title: {
            MenuHeader("Tag") { push(.tags) }
        }
    }

    private var newSideTab: some View {
        pushed(.newSideTab) {
            NewSideTab(editor: editor, done: close)
        } title: {
            MenuHeader("Add side tab") { push(editor.sections.isEmpty ? .main : .sideTabs) }
        }
    }

    private func sideTab(_ tab: SideTabID) -> some View {
        pushed(.sideTab(tab)) {
            if let section = editor.sections.first(where: { $0.id == tab }) {
                SideTabEditor(editor: editor, section: section) { push(editor.sections.isEmpty ? .main : .sideTabs) }
            }
        } title: {
            MenuHeader("Side tab") { push(.sideTabs) }
        }
    }

    /// The pages in the notebook's trash, the newest first, each with its
    /// way back.
    private var trash: some View {
        pushed(.trash, tallest: Self.tallest) {
            MenuGroup {
                ForEach(editor.trashedPages) { trashed in
                    HStack(spacing: Spacing.m) {
                        MenuThumbnail(editor: editor, page: trashed.page, box: CGSize(width: 36, height: 46))
                        VStack(alignment: .leading, spacing: Spacing.xxs) {
                            if let title = trashed.page.bookmark, !title.isEmpty {
                                Text(title)
                                    .font(Macaron.body(.subheadline))
                                    .foregroundStyle(theme.text.color)
                                    .lineLimit(1)
                            }
                            Text(trashed.trashed, format: .relative(presentation: .named))
                                .font(Macaron.body(.caption))
                                .foregroundStyle(theme.muted.color)
                        }
                        Spacer(minLength: 0)
                        MacaronButton(title: "Restore") {
                            let isLast = editor.trashedPages.count == 1
                            editor.restorePage(trashed.id)
                            if isLast { push(.main) }
                        }
                    }
                    .padding(.horizontal, Spacing.m)
                    .padding(.vertical, Spacing.s)
                }
            }
        } title: {
            MenuHeader("Pages in Trash", action: editor.trashedPages.count > 1 ? "Restore all" : nil) {
                editor.restoreAllPages()
                push(.main)
            } back: {
                push(.main)
            }
        }
    }
}

// MARK: - The menu's parts

/// A page's picture, whole, in a box of one size, so what is beside it does
/// not move when the page is turned on its side.
private struct MenuThumbnail: View {
    let editor: EditorViewModel
    let page: NavigatorPage
    let box: CGSize

    @Environment(\.macaron) private var theme

    var body: some View {
        let picture = page.picture
        let scale = min(box.width / picture.width, box.height / picture.height)
        let shape = RoundedRectangle(cornerRadius: MacaronRadius.card, style: .continuous)
        PageThumbnail(editor: editor, page: page)
            .frame(width: picture.width * scale, height: picture.height * scale)
            .macaronSurface(editor.appearance.fill(page.paper.ground), radius: MacaronRadius.card, elevation: .card)
            // A white page on a white menu is told apart by its edge.
            .overlay { shape.strokeBorder(theme.edge, lineWidth: Macaron.line) }
            .frame(width: box.width, height: box.height)
            // A page turned on its side is another picture: the old one is
            // never drawn stretched to the new shape.
            .id(page.geometry.width > page.geometry.height)
            .accessibilityHidden(true)
    }
}

/// A pushed page's title, with the way back before it.
struct MenuHeader: View {
    /// What it takes at the top of a page. Its buttons are 44 tall, and
    /// reach into the margin above it.
    static let height: CGFloat = 36

    let title: String
    var actionTitle: String?
    var action: () -> Void = {}
    let back: () -> Void

    @Environment(\.macaron) private var theme

    init(_ title: String, back: @escaping () -> Void) {
        self.title = title
        self.back = back
    }

    init(_ title: String, action actionTitle: String?, perform: @escaping () -> Void, back: @escaping () -> Void) {
        self.title = title
        self.actionTitle = actionTitle
        self.action = perform
        self.back = back
    }

    var body: some View {
        ZStack {
            Text(title)
                .font(Macaron.title(.subheadline))
                .foregroundStyle(theme.text.color)
                .accessibilityAddTraits(.isHeader)
            HStack {
                Button(action: back) {
                    IconView(.chevronLeft)
                        .font(Macaron.title(.subheadline))
                        .foregroundStyle(theme.text.color)
                        .frame(width: 44, height: 44)
                        .contentShape(.rect)
                }
                .accessibilityLabel("Back")
                Spacer()
                if let actionTitle {
                    Button(action: action) {
                        Text(actionTitle)
                            .font(Macaron.body(.footnote))
                            .foregroundStyle(theme.muted.color)
                            .frame(minHeight: 44)
                            .padding(.horizontal, Spacing.s)
                            .contentShape(.rect)
                    }
                }
            }
            .buttonStyle(.plain)
        }
        // The glyph lines up with the rows' own, not with its touch.
        .padding(.horizontal, -Spacing.xs)
    }
}

/// What a group is about, over it, or what it leaves out, under it.
struct MenuLabel: View {
    let text: String
    init(_ text: String) { self.text = text }

    @Environment(\.macaron) private var theme

    var body: some View {
        Text(text)
            .font(Macaron.body(.caption))
            .foregroundStyle(theme.muted.color)
            .padding(.horizontal, Spacing.m)
            .padding(.top, Spacing.xs)
    }
}

/// Rows in one card, a hairline between them, as the tool menus group
/// theirs. A pressed row's wash stops at the card's corners.
struct MenuGroup<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        SettingsGroup {
            Group(subviews: content()) { rows in
                ForEach(rows) { row in
                    if row.id != rows.first?.id { GroupDivider() }
                    row
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: ToolSettingsMetrics.groupRadius, style: .continuous))
    }
}

/// One of the things done to the page most: a glyph over its name.
struct MenuTile: View {
    let title: String
    let symbol: Icon
    let isHeld: Bool
    let action: () -> Void

    @Environment(\.macaron) private var theme
    @Environment(\.isEnabled) private var isEnabled

    init(_ title: String, symbol: Icon, isHeld: Bool = false, action: @escaping () -> Void) {
        self.title = title
        self.symbol = symbol
        self.isHeld = isHeld
        self.action = action
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: ToolSettingsMetrics.groupRadius, style: .continuous)
        Button(action: action) {
            VStack(spacing: Spacing.xs) {
                IconView(symbol)
                    .font(Macaron.body(.body))
                    .contentTransition(.symbolEffect(.replace))
                    .frame(height: 24)
                Text(title)
                    .font(Macaron.body(.caption2))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .padding(.horizontal, Spacing.xs)
            }
            .foregroundStyle((isHeld ? theme.heldGlyph : theme.text).color)
            .frame(maxWidth: .infinity, minHeight: 60)
            .background(isHeld ? theme.heldWash : theme.track, in: shape)
            .contentShape(shape)
            .opacity(isEnabled ? 1 : 0.4)
        }
        .buttonStyle(PressGive())
        .accessibilityAddTraits(isHeld ? .isSelected : [])
    }
}

/// A row's face: its glyph in a column of its own, its name, and what sits
/// at its end.
struct MenuRowFace<Accessory: View>: View {
    let title: String
    let symbol: Icon
    var role: ButtonRole?
    @ViewBuilder var accessory: () -> Accessory

    @Environment(\.macaron) private var theme
    @Environment(\.isEnabled) private var isEnabled
    @ScaledMetric(relativeTo: .subheadline) private var glyph: CGFloat = 24
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        HStack(spacing: Spacing.m) {
            IconView(symbol)
                .font(Macaron.body(.subheadline))
                .frame(width: glyph)
                .accessibilityHidden(true)
            // A popover's text stops growing at the last of these.
            if typeSize >= .xxLarge {
                // At the largest sizes a value that doesn't fit beside the
                // name goes under it.
                ViewThatFits(in: .horizontal) {
                    beside
                    VStack(alignment: .leading, spacing: 0) {
                        name
                        accessory()
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, Spacing.xs)
                }
            } else {
                beside
            }
        }
        // macaron: one-off the system's destructive red, as its own menus have it.
        .foregroundStyle(isEnabled && role == .destructive ? .red : (isEnabled ? theme.text : theme.faint).color)
        .environment(\.iconMarker, role == .destructive ? .line : .accent)
        .padding(.horizontal, Spacing.m)
        .frame(minHeight: 44)
        .contentShape(.rect)
    }

    private var name: some View { Text(title).font(Macaron.body(.subheadline)) }

    private var beside: some View {
        HStack(spacing: Spacing.m) {
            name
            Spacer(minLength: Spacing.s)
            accessory()
        }
    }
}

/// A value at a row's end, and the mark after it.
struct MenuValue: View {
    var text: String?
    let symbol: Icon?

    @Environment(\.macaron) private var theme

    var body: some View {
        HStack(spacing: Spacing.xs) {
            if let text {
                Text(text)
                    .font(Macaron.body(.subheadline).monospacedDigit())
                    .foregroundStyle(theme.muted.color)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            if let symbol {
                IconView(symbol)
                    .font(Macaron.title(.caption2))
                    .foregroundStyle(theme.faint.color)
                    .accessibilityHidden(true)
            }
        }
    }
}

struct MenuRow: View {
    let title: String
    let symbol: Icon
    var value: String?
    /// Whether it pushes a page.
    var leadsOn = false
    var role: ButtonRole?
    let action: () -> Void

    init(_ title: String, symbol: Icon, value: String? = nil, leadsOn: Bool = false, role: ButtonRole? = nil, action: @escaping () -> Void) {
        self.title = title
        self.symbol = symbol
        self.value = value
        self.leadsOn = leadsOn
        self.role = role
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            MenuRowFace(title: title, symbol: symbol, role: role) {
                MenuValue(text: value, symbol: leadsOn ? .chevronRight : nil)
            }
        }
        .buttonStyle(SettingsRowStyle())
        .accessibilityLabel(title)
        .accessibilityValue(value ?? "")
    }
}

/// A row whose value is chosen from the system's menu at its end.
private struct MenuPicker<Choices: View>: View {
    let title: String
    let symbol: Icon
    let value: String
    @ViewBuilder var choices: () -> Choices

    init(_ title: String, symbol: Icon, value: String, @ViewBuilder choices: @escaping () -> Choices) {
        self.title = title
        self.symbol = symbol
        self.value = value
        self.choices = choices
    }

    var body: some View {
        Menu(content: choices) {
            MenuRowFace(title: title, symbol: symbol) {
                MenuValue(text: value, symbol: .choose)
            }
        }
        .menuOrder(.fixed)
        .buttonStyle(SettingsRowStyle())
        .accessibilityLabel(title)
        .accessibilityValue(value)
    }
}

struct MenuToggle: View {
    let title: String
    let symbol: Icon
    @Binding var isOn: Bool

    @Environment(\.macaron) private var theme
    @ScaledMetric(relativeTo: .subheadline) private var glyph: CGFloat = 24

    init(_ title: String, symbol: Icon, isOn: Binding<Bool>) {
        self.title = title
        self.symbol = symbol
        self._isOn = isOn
    }

    var body: some View {
        Toggle(isOn: $isOn) {
            HStack(spacing: Spacing.m) {
                IconView(symbol)
                    .font(Macaron.body(.subheadline))
                    .frame(width: glyph)
                    .accessibilityHidden(true)
                Text(title).font(Macaron.body(.subheadline))
            }
            .foregroundStyle(theme.text.color)
        }
        .tint(theme.accent.color)
        .padding(.horizontal, Spacing.m)
        .frame(minHeight: 44)
    }
}

/// A kind of item to tick, with how many there are.
private struct MenuTick: View {
    let title: String
    let symbol: Icon
    let count: Int
    let isOn: Bool
    let action: () -> Void

    @Environment(\.macaron) private var theme

    init(_ title: String, symbol: Icon, count: Int, isOn: Bool, action: @escaping () -> Void) {
        self.title = title
        self.symbol = symbol
        self.count = count
        self.isOn = isOn
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            MenuRowFace(title: title, symbol: symbol) {
                HStack(spacing: Spacing.m) {
                    MenuValue(text: "\(count)", symbol: nil)
                    IconCheck(isOn: isOn)
                        .font(Macaron.body(.body))
                        .foregroundStyle(theme.faint.color)
                        .accessibilityHidden(true)
                }
            }
        }
        .buttonStyle(SettingsRowStyle())
        .accessibilityLabel(title)
        .accessibilityValue("\(count)")
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// A page's number typed, for a notebook too long to find a page in by
/// looking. Shown once the grid is more than a glance.
private struct PageGoer: View {
    let count: Int
    /// Asked for from the keyboard, so the number goes straight in.
    let isTyping: Bool
    let go: (Int) -> Void

    @Environment(\.macaron) private var theme
    @State private var text = ""
    @FocusState private var isFocused: Bool

    static let worthTyping = 12

    var body: some View {
        if isTyping || count > Self.worthTyping {
            HStack(spacing: Spacing.s) {
                MacaronField(prompt: "1 to \(count)", name: "Page number", text: $text, symbol: .number)
                    .keyboardType(.numberPad)
                    .focused($isFocused)
                    .onSubmit(submit)
                    .onAppear { isFocused = isTyping }
                // The number pad has no key that goes.
                MacaronButton(title: "Go", fill: theme.accent, isEnabled: number != nil, action: submit)
            }
        }
    }

    /// The page typed, or nil when the notebook has no such page.
    private var number: Int? { Int(text).flatMap { (1...count).contains($0) ? $0 : nil } }

    private func submit() {
        if let number { go(number - 1) }
    }
}

extension PageAppearance {
    /// A notebook's own, or nil where it follows Settings.
    static func title(of own: PageAppearance?) -> String {
        switch own {
        case nil: "Match Settings"
        case .light: "Light"
        case .dark: "Dark"
        }
    }
}

extension PageRotation {
    /// In the order they are offered.
    static let shown: [PageRotation] = [.clockwise, .counterclockwise, .half]

    var title: String {
        switch self {
        case .clockwise: "90° clockwise"
        case .counterclockwise: "90° counterclockwise"
        case .half: "180°"
        }
    }

    var symbol: Icon {
        switch self {
        case .clockwise: .rotateRight
        case .counterclockwise: .rotateLeft
        case .half: .turnOver
        }
    }
}

private extension PageItemKind {
    var title: String {
        switch self {
        case .pen: "Pen"
        case .highlighter: "Highlighter"
        case .fill: "Fills"
        case .text: "Text"
        case .image: "Images"
        case .link: "Links"
        case .note: "Notes"
        case .tape: "Tape"
        case .sticky: "Sticky notes"
        case .shape: "Shapes"
        case .leaf: "Paper"
        case .table: "Tables"
        }
    }

    var symbol: Icon {
        switch self {
        case .pen: .fountainPen
        case .highlighter: .highlighter
        case .fill: .paintBucket
        case .text: .text
        case .image: .photo
        case .link: .link
        case .note: .note
        case .tape: .tape
        case .sticky: .stickyNote
        case .shape: .shapes
        case .leaf: .page
        case .table: .table
        }
    }
}
