import SwiftUI
import TNEditor
import TNModel

/// The pages: a pane flush with the leading edge
/// with a thumbnail of every page, the one being read ringed in the
/// accent. A tap goes to a page, a drag puts it somewhere else, and a long
/// press opens the page's menu. The page moves over to make room for it:
/// the editor tells the canvas the sidebar is there, and the page is placed
/// beside it. So the pane is flat, on the chrome's surface with a hairline
/// along the page, and not glass, which would say it floats over the page
/// (`Docs/Design/Feel.md`, *Color and depth*).
///
/// Every page at once is this panel widened, never a second view: the
/// grid button in the header widens it in place over the page, as many
/// pages across as fit, and narrows it back. A tap on a page while it is
/// wide goes there and narrows it, so the page is seen at once
/// (`Docs/Design/Macaron.md`, *The pages sidebar*).
///
/// Over a whiteboard it is the boards, the same way: a board shows where it
/// was left, is called by its name or its number, and is renamed and deleted
/// from its menu.
///
/// The bookmarked pages, the outline of the notebook's PDFs (`OutlinePane`)
/// and its recordings (`RecordingsPane`) are in the same pane, behind the
/// tabs under its title (`SidebarTabs`).
///
/// Reads `editor.navigatorPages` and sends intentions; the pixels in each
/// thumbnail are the thumbnail's own state, fetched by the page's content
/// version.
struct PagesSidebar: View {
    let editor: EditorViewModel
    /// How wide the editor lays it out: `width`, or the room across the
    /// page while it is wide.
    let width: CGFloat
    /// Widened into every page at once. The editor's, which lays it out.
    @Binding var isWide: Bool
    /// What the pane's surface covers past its pages: the window's insets at
    /// the edges it is flush with, so nothing of the page shows past it and
    /// no thumbnail sits under the home indicator.
    let outset: EdgeInsets
    /// Whether its top meets the foot of Classic's bars, whose hairline is
    /// then its own.
    let meetsBars: Bool
    let onClose: () -> Void
    /// The one asked for. The window's: it stays from one tab to the next,
    /// and the pages stand in for it where there is nothing in it.
    @Binding var pane: SidebarPane

    @Environment(\.macaron) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(Workspace.self) private var workspace
    @State private var bookmarkTarget: NavigatorPage?
    @State private var bookmarkTitle = ""
    @State private var renaming: BoardCell?
    @State private var boardName = ""
    @State private var deleting: BoardCell?
    /// The pages picked to do something to, or nil while none are being picked.
    @State private var chosen: Set<PageID>?
    @State private var carry: PageCarry?
    /// Whether what was let go of is still coming in. Its slots stand until it has.
    @State private var isLanding = false
    @State private var frames = PageFrames()
    @State private var scrolling: Task<Void, Never>?
    @State private var position = ScrollPosition()

    /// Two thumbnails across.
    static let width: CGFloat = 264
    private static let padding = Spacing.m
    private static let columnGap = Spacing.m
    /// The narrowest a thumbnail is while the panel is wide: the grid of
    /// every page had cards this wide.
    private static let wideColumn: CGFloat = 132

    private var columns: Int { Self.columns(across: width, isWide: isWide) }
    private var column: CGFloat { Self.column(across: width, isWide: isWide) }

    /// Two across while it is a sidebar, and as many as fit while it is
    /// wide, never fewer than two.
    static func columns(across width: CGFloat, isWide: Bool) -> Int {
        guard isWide else { return 2 }
        let room = width - 2 * padding + columnGap
        return max(2, Int(room / (wideColumn + columnGap)))
    }

    /// Each column's width, so the cards fill the panel's width between its
    /// padding.
    static func column(across width: CGFloat, isWide: Bool) -> CGFloat {
        let count = CGFloat(columns(across: width, isWide: isWide))
        return (width - 2 * padding - (count - 1) * columnGap) / count
    }

    private var tabs: SidebarTabs { workspace.sidebarTabs(of: editor) }

    private var up: SidebarPane { tabs.up(pane) }
    private var showsPages: Bool { up == .pages || up == .bookmarks }
    /// Wide, the pages have no tabs over them: that is every page at once.
    /// One tab is no choice.
    private var showsTabs: Bool { (!isWide || !showsPages) && tabs.all.count > 1 }
    private var tabsFit: Bool { SidebarTrack.fits(tabs.all.count, in: width - 2 * Self.padding) }

    private struct Choice: Equatable {
        let tabs: SidebarTabs
        let pane: SidebarPane
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            if showsTabs, tabsFit {
                SidebarTrack(tabs: tabs, up: up) { pane = $0 }
                    .padding(.horizontal, Self.padding)
                    .transition(.opacity)
            }
            // No rule under the tabs: the pages' own padding is the 12
            // between them.
            ZStack(alignment: .top) {
                switch up {
                case .pages: pages(.all).transition(.opacity)
                case .bookmarks: pages(.bookmarks).transition(.opacity)
                case .outline: OutlinePane(editor: editor, bottom: outset.bottom).transition(.opacity)
                case .recordings:
                    // Nothing until it is known there are any: a list of
                    // none would be shown and taken away again.
                    if tabs.recordings == .present {
                        RecordingsPane(document: editor.notebookID, bottom: outset.bottom).transition(.opacity)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .overlay(alignment: .bottom) {
                if let chosen { choosingBar(chosen).transition(.arrive(from: .bottom, reduced: reduceMotion)) }
            }
        }
        .frame(width: width)
        .animation(MacaronCurve.motion(MacaronCurve.arrive, reduced: reduceMotion), value: chosen == nil)
        .animation(MacaronCurve.motion(MacaronCurve.arrive, reduced: reduceMotion), value: up)
        .animation(MacaronCurve.motion(MacaronCurve.arrive, reduced: reduceMotion), value: tabs)
        .padding(EdgeInsets(top: 0, leading: outset.leading, bottom: 0, trailing: outset.trailing))
        .background { ground }
        .bookmarkAlert(editor: editor, page: $bookmarkTarget, title: $bookmarkTitle)
        .modifier(BoardAlerts(editor: editor, renaming: $renaming, name: $boardName, deleting: $deleting))
        .task(id: editor.notebookID) { await workspace.recordings.book.load(editor.notebookID) }
        .onChange(of: up) { chosen = nil }
        .onChange(of: editor.isReading) { chosen = nil }
        .onChange(of: editor.navigatorPages.map(\.id)) { _, pages in chosen?.formIntersection(pages) }
        .onChange(of: Choice(tabs: tabs, pane: pane)) { was, now in
            // A choice made in the same moment is the person's, and stands.
            if was.pane == now.pane { pane = now.tabs.settled(now.pane, from: was.tabs) }
        }
    }

    /// The chrome's surface, a hairline along the page and one along the
    /// top where the page runs above it. Wide, the pane runs to the far
    /// edge or to a docked Ask pane, which has its own.
    private var ground: some View {
        Rectangle()
            .fill(theme.chrome.color)
            .overlay(alignment: .trailing) {
                Rectangle().fill(theme.hairline).frame(width: Macaron.line).opacity(isWide ? 0 : 1)
            }
            .overlay(alignment: .top) {
                if !meetsBars { Rectangle().fill(theme.hairline).frame(height: Macaron.line) }
            }
    }

    @ViewBuilder private var header: some View {
        if let chosen { choosingHeader(chosen).transition(.opacity) } else { restingHeader.transition(.opacity) }
    }

    /// While pages are being picked: how many, as on Home.
    private func choosingHeader(_ chosen: Set<PageID>) -> some View {
        HStack(spacing: Spacing.s) {
            headerButton("Select all") { self.chosen = Set(editor.navigatorPages.map(\.id)) }
            Text(verbatim: "\(chosen.count) selected")
                .font(Macaron.title(.subheadline).monospacedDigit())
                .foregroundStyle(theme.text.color)
                .contentTransition(reduceMotion ? .opacity : .numericText())
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity)
            headerButton("Done") { self.chosen = nil }
        }
        .padding(.horizontal, Self.padding)
        .frame(height: 48)
    }

    private func headerButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .font(Macaron.body(.subheadline))
            .foregroundStyle(theme.accent.color)
            .lineLimit(1)
            .frame(minHeight: 44)
            .contentShape(.rect)
            .buttonStyle(.plain)
    }

    /// What can be done to the pages picked, over the foot of them.
    private func choosingBar(_ chosen: Set<PageID>) -> some View {
        GlassCapsule {
            GlassButton(name: "Share", icon: .share, isEnabled: !chosen.isEmpty) {
                share(chosen)
                self.chosen = nil
            }
            GlassButton(name: "Duplicate", icon: .duplicate, isEnabled: !chosen.isEmpty) {
                Task { await editor.duplicatePages(chosen) }
                self.chosen = nil
            }
            // Not every page can go.
            GlassButton(name: "Move to Trash", icon: .trash, isEnabled: !chosen.isEmpty && chosen.count < editor.pageCount, isDestructive: true) {
                editor.movePagesToTrash(chosen)
                self.chosen = nil
            }
        }
        .environment(\.glassMetrics, .editor)
        .padding(.bottom, Spacing.m + outset.bottom)
    }

    private func share(_ pages: Set<PageID>) {
        editor.draftExport(of: pages, named: workspace.tabs.first { $0.id == editor.notebookID }?.name ?? "")
    }

    private var restingHeader: some View {
        HStack(spacing: MacaronGlass.gap) {
            if showsTabs, !tabsFit {
                tabMenu
            } else {
                Text(title)
                    .font(Macaron.title(.subheadline))
                    .foregroundStyle(theme.text.color)
                    .lineLimit(1)
                    .contentTransition(.opacity)
                    .padding(.leading, Self.padding)
            }
            Spacer(minLength: 0)
            if isWide, up == .pages, canChoose {
                GlassButton(name: "Select", icon: .select) { chosen = [] }.geometryGroup()
            }
            if showsPages {
                GlassButton(name: editor.isWhiteboard ? "All boards" : "All pages", icon: .grid, isHeld: isWide) { isWide.toggle() }
                    // Placed by the panel's motion as it widens: a control's
                    // own animation of its held wash would otherwise carry it
                    // ahead of the panel's edge, out over the page.
                    .geometryGroup()
            }
            GlassButton(name: "Close \(title.lowercased())", icon: .close, action: onClose)
        }
        .padding(.trailing, Spacing.xs)
        .frame(height: 48)
    }

    private var title: String { up.title(onWhiteboard: editor.isWhiteboard) }

    /// The tabs of a window too narrow for them side by side: the title
    /// opens them as a menu.
    private var tabMenu: some View {
        Menu {
            Picker("Show", selection: Binding(get: { up }, set: { pane = $0 })) {
                ForEach(tabs.all, id: \.self) { choice in
                    Label { Text(choice.title(onWhiteboard: editor.isWhiteboard)) } icon: { IconView(choice.icon(onWhiteboard: editor.isWhiteboard)) }
                }
            }
        } label: {
            HStack(spacing: Spacing.xs) {
                // Its icon where even the one word doesn't fit.
                ViewThatFits(in: .horizontal) {
                    Text(title).font(Macaron.title(.subheadline)).lineLimit(1)
                    IconView(up.icon(onWhiteboard: editor.isWhiteboard)).font(Macaron.title(.body))
                }
                IconView(.choose).font(Macaron.body(.caption2)).foregroundStyle(theme.muted.color)
            }
            .foregroundStyle(theme.text.color)
            .padding(.leading, Self.padding)
            .frame(minHeight: 44)
            .contentShape(.rect)
        }
        .accessibilityLabel("Show")
        .accessibilityValue(title)
    }

    private func pages(_ filter: PageFilter) -> some View {
        let shown = filter.pages(of: carry.map { $0.arranged(editor.navigatorPages) } ?? editor.navigatorPages)
        return ScrollViewReader { reader in
            ScrollView {
                if shown.isEmpty {
                    VStack(spacing: Macaron.rowGap) {
                        MacaronHeading(text: "No bookmarks")
                        Text("Touch and hold a page to bookmark it.")
                            .font(Macaron.body(.footnote))
                            .foregroundStyle(theme.muted.color)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, Spacing.xxl)
                } else {
                    LazyVGrid(
                        columns: Array(repeating: GridItem(.fixed(column), spacing: Self.columnGap, alignment: .top), count: columns),
                        alignment: .leading,
                        spacing: Spacing.l
                    ) {
                        ForEach(shown, id: \.page.id) { number, page in
                            cell(page, number: number, filter: filter)
                                .id(page.id)
                        }
                        if filter == .all, !editor.isReading { addTile }
                    }
                    .coordinateSpace(.named(PageFrames.space))
                    .onGeometryChange(for: CGPoint.self) { $0.frame(in: .scrollView).origin } action: { frames.origin = $0 }
                    .padding(Self.padding)
                    .padding(.bottom, outset.bottom)
                }
            }
            .scrollIndicators(.hidden)
            .scrollPosition($position)
            .onScrollGeometryChange(for: PageFrames.Seen.self) { PageFrames.Seen($0) } action: { frames.seen = $1 }
            .onDrop(of: canCarry(filter) ? [DraggedPages.type] : [], delegate: PageDrop(over: carry(to:), isCopy: { carry?.guests.isEmpty == false }, letGo: letGo))
            .onAppear { if let current { reader.scrollTo(current, anchor: .center) } }
            .onChange(of: current) { _, current in
                guard let current else { return }
                withAnimation(MacaronCurve.settle) { reader.scrollTo(current, anchor: .center) }
            }
            // The page being read stays in view as the cards move.
            .onChange(of: isWide) { _, _ in
                guard let current else { return }
                withAnimation(MacaronCurve.settle) { reader.scrollTo(current, anchor: .center) }
            }
        }
    }

    @ViewBuilder private func cell(_ page: NavigatorPage, number: Int, filter: PageFilter) -> some View {
        if editor.isWhiteboard { boardCell(BoardCell(page: page, number: number)) } else { pageCell(page, number: number, filter: filter) }
    }

    private func boardCell(_ board: BoardCell) -> some View {
        VStack(spacing: Spacing.s) {
            PageCard(editor: editor, page: board.page, number: board.number, width: column) { go(to: board.page.id) }
                .accessibilityActions {
                    if !editor.isReading { boardMenu(board) }
                    moves(board.page.id)
                }
            Text(board.name)
                .font(Macaron.title(.footnote).monospacedDigit())
                .foregroundStyle((board.page.isCurrent ? theme.accent : theme.muted).color)
                .lineLimit(1)
                .frame(width: column, alignment: .leading)
                .accessibilityHidden(true)
        }
        .contextMenu { if !editor.isReading { boardMenu(board) } }
        .modifier(carried(board.page, filter: .all))
    }

    private func boardMenu(_ board: BoardCell) -> some View {
        BoardMenu(editor: editor, board: board) {
            boardName = board.page.bookmark ?? ""
            renaming = board
        } delete: {
            deleting = board
        }
    }

    private func pageCell(_ page: NavigatorPage, number: Int, filter: PageFilter) -> some View {
        VStack(spacing: Spacing.s) {
            if carry?.guests.contains(where: { $0.id == page.id }) == true {
                // Its slot is drawn over this. There is no page yet to draw.
                Color.clear.frame(width: column, height: column * page.picture.height / page.picture.width)
            } else {
                PageCard(editor: editor, page: page, number: number, width: column, isRinged: chosen?.contains(page.id)) { tap(page.id) }
                    .overlay(alignment: .bottomTrailing) {
                        if let chosen {
                            IconCheck(isOn: chosen.contains(page.id))
                                .font(Macaron.title(.title2))
                                .padding(Spacing.s)
                                .allowsHitTesting(false)
                                .accessibilityHidden(true)
                                .transition(.appear(reduced: reduceMotion))
                        }
                    }
                    // The long press's menu, as actions VoiceOver can reach on
                    // the card itself.
                    .accessibilityActions {
                        if !editor.isReading, chosen == nil { pageMenu(page) }
                        if filter == .all { moves(page.id) }
                    }
            }
            // Its menu is the system's, on a long press, rather than a
            // chevron under every page saying the same thing.
            Text(verbatim: "\(number)")
                .font(Macaron.title(.footnote).monospacedDigit())
                .foregroundStyle((page.isCurrent ? theme.accent : theme.muted).color)
                .frame(width: column, alignment: .leading)
                .accessibilityHidden(true)
            if let title = page.bookmark, !title.isEmpty {
                Text(title)
                    .font(Macaron.body(.caption2))
                    .foregroundStyle(theme.muted.color)
                    .lineLimit(2)
                    .frame(width: column, alignment: .leading)
            }
        }
        .contextMenu {
            // What is done to several is done from the bar.
            if !editor.isReading, chosen == nil { pageMenu(page) }
        }
        .modifier(carried(page, filter: filter))
    }

    private func pageMenu(_ page: NavigatorPage) -> some View {
        PageMenu(editor: editor, page: page, bookmark: bookmark, share: { share([page.id]) }, select: { chosen = [page.id] })
    }

    /// Boards are deleted for good, one at a time and asked about.
    private var canChoose: Bool { !editor.isWhiteboard && !editor.isReading && editor.pageCount > 1 }

    private func tap(_ page: PageID) {
        guard chosen != nil else { return go(to: page) }
        if chosen?.remove(page) == nil { chosen?.insert(page) }
    }

    /// The page past the last one: a tap adds it, after every page, and a
    /// page dropped here goes last. Dashed, with no body: the page it stands
    /// for does not exist yet. In the faint ink, not the accent, which
    /// marks the page being read.
    private var addTile: some View {
        let shape = editor.navigatorPages.last?.picture ?? CGSize(width: 3, height: 4)
        let height = column * shape.height / shape.width
        return Button {
            guard !editor.isWhiteboard else { return editor.addBoard() }
            if let last = editor.navigatorPages.last { editor.addPage(after: last.id) }
        } label: {
            IconView(.plus)
                .font(Macaron.title(.title2))
                .foregroundStyle(theme.muted.color)
                .frame(width: column, height: height)
                .overlay {
                    RoundedRectangle(cornerRadius: MacaronRadius.card, style: .continuous)
                        .strokeBorder(theme.faint.color, style: StrokeStyle(lineWidth: Macaron.dashLine, dash: Macaron.dash))
                }
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(editor.isWhiteboard ? "Add board" : "Add page")
    }

    // MARK: Carrying a page

    /// Among every page only: in a list of bookmarks the next one may be twenty
    /// pages on, so a place between two of them is no place in the notebook.
    private func canCarry(_ filter: PageFilter) -> Bool { filter == .all && !editor.isReading }

    private func carried(_ page: NavigatorPage, filter: PageFilter) -> CarriedPage {
        CarriedPage(
            notebook: editor.notebookID, page: page.id,
            lifted: { [chosen] in chosen?.contains(page.id) == true ? editor.navigatorPages.map(\.id).filter { chosen?.contains($0) == true } : [page.id] },
            card: LiftedCard(size: CGSize(width: column, height: column * page.picture.height / page.picture.width), hasRing: page.isCurrent),
            frames: frames, isCarried: carry?.pages.contains(page.id) == true, isEnabled: canCarry(filter)
        )
    }

    /// The finger is at `point` with a page, or has taken it off the pages,
    /// which then stand as they did.
    private func carry(to point: CGPoint?) {
        guard !isLanding else { return }
        frames.finger = point
        guard point != nil, workspace.pagesInHand(for: editor) != nil else {
            scrolling?.cancel()
            scrolling = nil
            if carry != nil { settle() }
            return
        }
        follow()
        // A finger that rests is told of no more, and the pages go by under it.
        guard scrolling == nil else { return }
        scrolling = Task {
            var last = ContinuousClock.now
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(8))
                guard !Task.isCancelled else { return }
                let now = ContinuousClock.now, seconds = (now - last) / .seconds(1)
                last = now
                scroll(by: frames.speed * seconds)
                follow()
            }
        }
    }

    /// Makes room for the page where the finger is.
    private func follow() {
        guard let held = workspace.pagesInHand(for: editor), frames.settled <= .now else { return }
        let pages = editor.navigatorPages
        guard let now = carry ?? lifted(held, among: pages) else { return }
        let next = now.over(frames.target(among: now.arranged(pages)))
        guard next != carry else { return }
        if next != now { frames.settled = .now + .milliseconds(250) }
        withAnimation(MacaronCurve.motion(MacaronCurve.settle, reduced: reduceMotion)) { carry = next }
    }

    private func lifted(_ held: DraggedPages, among pages: [NavigatorPage]) -> PageCarry? {
        if held.notebook == editor.notebookID {
            return pages.contains { $0.id == held.held } ? PageCarry(held.all, by: held.held, among: pages) : nil
        }
        let others = workspace.app.editor(of: held.notebook)?.navigatorPages.filter { held.all.contains($0.id) } ?? []
        return others.isEmpty ? nil : PageCarry(guests: others, after: pages)
    }

    /// The pages stand as the notebook has them.
    private func settle() {
        for guest in carry?.guests ?? [] { frames.cells[guest.id] = nil }
        withAnimation(MacaronCurve.motion(MacaronCurve.settle, reduced: reduceMotion)) { carry = nil }
    }

    private func scroll(by distance: CGFloat) {
        let to = max(0, min(frames.seen.most, frames.seen.offset + distance))
        if distance != 0, to != frames.seen.offset { position.scrollTo(y: to) }
    }

    private func letGo() -> Bool {
        scrolling?.cancel()
        scrolling = nil
        guard !isLanding, let landed = carry else { return false }
        guard let held = workspace.pagesInHand(for: editor) else {
            settle()
            return false
        }
        let next = landed.arranged(editor.navigatorPages).dropFirst(landed.place + landed.pages.count).first
        guard let coming = workspace.drop(held, in: editor, before: next?.id) else {
            settle()
            return true
        }
        isLanding = true
        Task {
            await coming.value
            isLanding = false
            settle()
        }
        return true
    }

    /// What a drag does, for someone who can't drag.
    @ViewBuilder private func moves(_ page: PageID) -> some View {
        if editor.canMovePage(page, by: .earlier) { Button("Move earlier") { editor.movePage(page, by: .earlier) } }
        if editor.canMovePage(page, by: .later) { Button("Move later") { editor.movePage(page, by: .later) } }
    }

    /// The page being read.
    private var current: PageID? { editor.navigatorPages.first(where: \.isCurrent)?.id }

    /// A tap on a page. Wide, the panel narrows first and the page turns
    /// as it lands: a turn under cards still flying to their columns left
    /// them stopped half way until the next change on the screen.
    private func go(to page: PageID) {
        guard isWide else {
            editor.scroll(to: page)
            return
        }
        withAnimation(MacaronCurve.motion(MacaronCurve.pane, reduced: reduceMotion)) {
            isWide = false
        } completion: {
            editor.scroll(to: page)
        }
    }

    private func bookmark(_ page: NavigatorPage) {
        bookmarkTitle = page.bookmark ?? ""
        bookmarkTarget = page
    }
}

/// Which pages a list of them shows: every one, or the bookmarked ones.
enum PageFilter: Hashable {
    case all, bookmarks

    /// Each page with its own number, so a bookmarked page shown alone is
    /// still called what it is in the notebook.
    func pages(of pages: [NavigatorPage]) -> [(number: Int, page: NavigatorPage)] {
        let numbered = pages.enumerated().map { (number: $0.offset + 1, page: $0.element) }
        return self == .all ? numbered : numbered.filter { $0.page.bookmark != nil }
    }
}

/// One page as its card: the page's own ground, with the
/// kit's crisp one-point ring and tight shadow, the page's thumbnail on it,
/// and for the page being read, the accent's ring round it. A bookmark
/// shows in its top corner.
struct PageCard: View {
    let editor: EditorViewModel
    let page: NavigatorPage
    let number: Int
    let width: CGFloat
    /// Whether it wears the ring. The page being read does, unless a list
    /// says otherwise.
    var isRinged: Bool?
    let action: () -> Void

    @Environment(\.macaron) private var theme

    private var hasRing: Bool { isRinged ?? page.isCurrent }
    private var tab: SideTab? { editor.sections.last { $0.first == number - 1 }?.tab }

    /// Between the card's edge and the current page's ring.
    nonisolated static let markGap: CGFloat = 3

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: MacaronRadius.card, style: .continuous)
        let height = width * page.picture.height / page.picture.width
        Button(action: action) {
            PageThumbnail(editor: editor, page: page)
                .frame(width: width, height: height)
                .macaronSurface(editor.appearance.fill(page.paper.ground), radius: MacaronRadius.card, elevation: .card)
                .overlay {
                    // The surface draws its ring beneath, where the
                    // thumbnail's own paper would cover it: drawn again on
                    // top, so the card keeps its crisp edge.
                    shape.strokeBorder(theme.edge, lineWidth: Macaron.line)
                }
                .overlay {
                    if hasRing {
                        // Outside the card's own ring, so the paper keeps
                        // its edge and the mark is plainly round it, and
                        // concentric with the card.
                        RoundedRectangle(cornerRadius: MacaronRadius.around(MacaronRadius.card, by: Self.markGap), style: .continuous)
                            .strokeBorder(theme.accent.color, lineWidth: 2)
                            .padding(-Self.markGap)
                    }
                }
                .overlay(alignment: .topTrailing) {
                    if page.bookmark != nil, !page.geometry.isBoard {
                        IconView(.bookmarkOn)
                            .font(Macaron.body(.footnote))
                            .foregroundStyle(theme.outlineOnPaper(of: theme.accent, on: editor.appearance.page(page.paper)).color)
                            .padding(.trailing, Spacing.s)
                            .offset(y: -1)
                            .accessibilityHidden(true)
                    }
                }
                .background(alignment: .topTrailing) {
                    // Where a section begins, its side tab, out from under the
                    // page as it is on the notebook's own edge.
                    if let tab {
                        UnevenRoundedRectangle(bottomTrailingRadius: 4, topTrailingRadius: 4, style: .continuous)
                            .fill(tab.color.paper(in: theme).color)
                            .frame(width: 18, height: 14)
                            .offset(x: 7, y: Spacing.s)
                    }
                }
                .contentShape(shape)
        }
        .buttonStyle(PressedCard())
        .accessibilityLabel(tab.map { "\(label), side tab \($0.name)" } ?? label)
        .accessibilityAddTraits(hasRing ? [.isSelected] : [])
    }
}

extension PageCard {
    private var label: String {
        if page.geometry.isBoard { return BoardCell(page: page, number: number).name }
        return page.bookmark.map { $0.isEmpty ? "Page \(number), bookmarked" : "Page \(number), \($0)" } ?? "Page \(number)"
    }
}

/// A board as a list of them has it: its name, or the number it goes by.
struct BoardCell: Identifiable {
    let page: NavigatorPage
    let number: Int

    var id: PageID { page.id }
    var name: String { page.bookmark ?? "Board \(number)" }
}

/// What is done to one board, from a long press.
private struct BoardMenu: View {
    let editor: EditorViewModel
    let board: BoardCell
    let rename: () -> Void
    let delete: () -> Void

    var body: some View {
        Button(action: rename) { Label("Rename", icon: .rename) }
        Button {
            editor.addBoard(after: board.page.id)
        } label: {
            Label("Add board after", icon: .addBoard)
        }
        Button {
            Task { await editor.duplicateBoard(board.page.id) }
        } label: {
            Label("Duplicate", icon: .duplicate)
        }
        Divider()
        Button("Delete", icon: .trash, role: .destructive, action: delete)
            .disabled(!board.page.isDeletable)
    }
}

/// A board's new name, and the question before one is deleted: there is no
/// trash for boards, and its undo goes with the whiteboard.
private struct BoardAlerts: ViewModifier {
    let editor: EditorViewModel
    @Binding var renaming: BoardCell?
    @Binding var name: String
    @Binding var deleting: BoardCell?

    func body(content: Content) -> some View {
        content
            .alert("Rename board", isPresented: isUp($renaming), presenting: renaming) { board in
                TextField("Name", text: $name, prompt: Text(verbatim: "Board \(board.number)"))
                Button("Cancel", role: .cancel) {}
                Button("Save") { editor.nameBoard(board.id, name.trimmingCharacters(in: .whitespacesAndNewlines)) }
            }
            .alert(deleting.map { "Delete \($0.name)?" } ?? "", isPresented: isUp($deleting), presenting: deleting) { board in
                Button("Cancel", role: .cancel) {}
                Button("Delete", role: .destructive) { editor.deleteBoard(board.id) }
            } message: { _ in
                Text("You can undo it until you close the whiteboard.")
            }
    }

    private func isUp(_ board: Binding<BoardCell?>) -> Binding<Bool> {
        Binding(get: { board.wrappedValue != nil }, set: { if !$0 { board.wrappedValue = nil } })
    }
}

/// A card gives a little under the finger, as a keycap does.
private struct PressedCard: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.96 : 1)
            .animation(MacaronCurve.settle, value: configuration.isPressed)
    }
}

/// What is done to one page, from a long press: its bookmark, a page after
/// it, a copy of it, another copied one after it, turning it, sending it, picking more to go with it, and moving it to
/// the trash.
struct PageMenu: View {
    let editor: EditorViewModel
    let page: NavigatorPage
    let bookmark: (NavigatorPage) -> Void
    let share: () -> Void
    let select: () -> Void

    var body: some View {
        Button {
            bookmark(page)
        } label: {
            Label(page.bookmark == nil ? "Bookmark" : "Edit bookmark", icon: page.bookmark == nil ? .bookmark : .bookmarkOn)
        }
        if page.bookmark != nil {
            Button { editor.removeBookmark(page.id) } label: { Label("Remove bookmark", icon: .bookmark) }
        }
        Button {
            editor.addPage(after: page.id)
        } label: {
            Label("Add page after", icon: .addPage)
        }
        Button {
            Task { await editor.duplicatePage(page.id) }
        } label: {
            Label("Duplicate", icon: .duplicate)
        }
        Button { Task { await editor.copyPage(page.id) } } label: { Label("Copy", icon: .copy) }
        if editor.canPastePage {
            Button { Task { await editor.pastePage(after: page.id) } } label: { Label("Paste page after", icon: .paste) }
        }
        Menu {
            ForEach(PageRotation.shown, id: \.self) { turn in
                Button { Task { await editor.rotatePage(page.id, by: turn) } } label: { Label(turn.title, icon: turn.symbol) }
            }
        } label: {
            Label("Rotate", icon: .rotateRight)
        }
        Button(action: share) { Label("Share", icon: .share) }
        if page.isDeletable { Button(action: select) { Label("Select", icon: .select) } }
        Divider()
        Button("Move to Trash", icon: .trash, role: .destructive) { editor.movePageToTrash(page.id) }
        .disabled(!page.isDeletable)
    }
}
