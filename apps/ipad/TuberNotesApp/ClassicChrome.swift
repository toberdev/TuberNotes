import SwiftUI
import TNEditor
import TNModel

/// The Classic layout, for a hand that knows other notebook apps, in the kit's glass:
/// two bars flush across the top of the screen, a row of tabs and a row of
/// tools, with undo and redo at the tool row's leading end, after the pages
/// (the maintainer's, 18 December 2026). Where the tool row has room for
/// the whole toolbar, the pens, the widths and the colours are in it; where
/// it has not, the widths and the colours float in a capsule under the
/// bars, which `EditorChrome` parks and carries as it does the top row's
/// toolbar. What is at each end of the tool row, in its middle and in a
/// capsule under the bars at the leading edge is the person's arrangement;
/// the tab row is fixed. As Classic comes nothing else hangs under the
/// bars, so the page sits under them as it sits under the top row.
///
/// The bars are the same frosted glass as every capsule, with the page
/// running under them. Their glass runs up under the status bar, and
/// nothing on them is in the system's strip. Every control is a 44-point
/// cell (`GlassMetrics.editor`).
struct ClassicChrome: View {
    let editor: EditorViewModel
    /// Where the system's strip ends.
    let top: CGFloat
    /// The layout's controls, as the person placed them, or as the edit mode
    /// is showing them.
    let placement: ChromePlacement
    /// Whether the tool row holds the whole toolbar, so no capsule floats
    /// under the bars.
    let holdsThePens: Bool
    /// How long the toolbar in the middle of the tool row may be.
    let toolRoom: CGFloat
    let insert: InsertChoices
    let onPageAction: (ChromePageAction) -> Void
    let requestSettings: (ToolSettingsRequest) -> Void

    @Environment(Workspace.self) private var workspace
    @Environment(\.macaron) private var theme
    @Environment(\.glassMetrics) private var metrics
    @Environment(\.chromeArranging) private var arranging

    /// The row of tabs, and the row of tools under it: a control's cell
    /// each, so every tab and button is a whole touch tall.
    static let tabRow = GlassMetrics.editor.control
    static let toolRow = GlassMetrics.editor.control
    /// Between the bars and a capsule under them.
    static let gap = Spacing.xs
    /// In from the screen's edges, along both bars.
    static let sidePadding = Spacing.s

    /// How long the controls at the longer of the tool row's two ends are:
    /// the toolbar is centred between them and clear of both.
    static func endsWidth(_ placement: ChromePlacement) -> CGFloat {
        [ChromePlace.leading, .trailing]
            .map { WritingBar.bareLength(of: BarEntry.run(placement.items(in: $0)), metrics: .editor) }
            .max() ?? 0
    }

    /// How long the toolbar in the middle of a tool row `width` long may be,
    /// clear of the ends either side by the row's gap.
    static func toolRoom(in width: CGFloat, placement: ChromePlacement) -> CGFloat {
        max(0, width - 2 * (sidePadding + endsWidth(placement) + MacaronGlass.rowGap))
    }

    /// The tool row's middle: the toolbar, and with it the widths and the
    /// colours when the row holds them.
    static func middle(_ placement: ChromePlacement, holdsThePens: Bool) -> [BarEntry] {
        BarEntry.run(placement.items(in: .toolbar) + (holdsThePens ? placement.items(in: .style) : []))
    }

    /// Whether a tool row `width` long holds the toolbar with the widths and
    /// the colours, the run of colours in hand: then nothing floats under the
    /// bars. Never in the edit mode, where every place is a capsule of its
    /// own to carry a control to. Asked by the chrome, which lays the
    /// toolbar out, and by the editor, which keeps the page clear of a
    /// toolbar parked on a side.
    @MainActor static func holdsToolbar(in width: CGFloat, placement: ChromePlacement, editor: EditorViewModel, workspace: Workspace, theme: Theme) -> Bool {
        guard !workspace.isArrangingChrome else { return false }
        let colours = WritingBar.colours(editor)
        let room = toolRoom(in: width, placement: placement)
        return WritingBar.length(of: middle(placement, holdsThePens: true), colours: colours, room: room, metrics: .editor) <= room
    }

    /// The foot of the bars.
    static func barsBottom(below top: CGFloat) -> CGFloat { top + tabRow + Macaron.line + toolRow }
    /// Where the page, the sidebar and the banners hang from: the bars'
    /// foot, or the foot of the line under them while a capsule is on it,
    /// the pens floating in their top slot or whatever a person put under
    /// the bars, as the top row's hang from a toolbar on a line of its own.
    static func bottom(below top: CGFloat, capsuleUnderBars: Bool) -> CGFloat {
        barsBottom(below: top) + (capsuleUnderBars ? gap + GlassMetrics.editor.capsule : 0)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            bars
            under
                .padding(.horizontal, MacaronGlass.margin)
                .padding(.top, Self.gap)
        }
    }

    // MARK: The bars

    private var bars: some View {
        VStack(spacing: 0) {
            tabs
                .frame(height: Self.tabRow)
            Rectangle()
                .fill(theme.glassEdge)
                .frame(height: Macaron.line)
            tools
                .frame(height: Self.toolRow)
        }
        .padding(.top, top)
        .frame(maxWidth: .infinity)
        .glassBand()
        // The bars are a surface: a touch on them between the controls is
        // the bar's, never the page's under it.
        .contentShape(.rect)
        .customizesChrome(preview: Rectangle())
    }

    private var tabs: some View {
        HStack(spacing: MacaronGlass.gap) {
            GlassButton(name: "Home", icon: .home) { workspace.showLibrary() }
            ClassicTabs(onPageAction: onPageAction)
        }
        .padding(.horizontal, Self.sidePadding)
    }

    /// The pages at the leading end, the tools in the
    /// middle of the screen, and what is added or asked at the trailing
    /// end, as they come. Sharing is in the open tab's panel, as the top
    /// row's is. The middle is centred on the screen while it fits between
    /// the ends, and between them when it does not.
    private var tools: some View {
        let middle = Self.middle(placement, holdsThePens: holdsThePens)
        let centred = WritingBar.bareLength(of: middle, colours: WritingBar.colours(editor), metrics: metrics) <= toolRoom
        // Each end is a place up to the middle, so a control carried along
        // the bar lands at the nearer end; the middle, laid over them, is
        // the smaller place and wins where they overlap.
        return HStack(spacing: 0) {
            HStack(spacing: 0) {
                end(.leading)
                Spacer(minLength: MacaronGlass.rowGap)
            }
            .arrangePlace(.leading)
            if !centred { self.middle(middle) }
            HStack(spacing: 0) {
                Spacer(minLength: MacaronGlass.rowGap)
                end(.trailing)
            }
            .arrangePlace(.trailing)
        }
        .overlay {
            if centred { self.middle(middle) }
        }
        .padding(.horizontal, Self.sidePadding)
    }

    @ViewBuilder private func end(_ place: ChromePlace) -> some View {
        let row = BarEntry.run(placement.items(in: place))
        if !row.isEmpty {
            bare(row)
        } else if arranging != nil {
            EmptyPlace()
        }
    }

    @ViewBuilder private func middle(_ row: [BarEntry]) -> some View {
        if !row.isEmpty {
            bare(row).arrangePlace(.toolbar)
        } else if arranging != nil {
            EmptyPlace().arrangePlace(.toolbar)
        }
    }

    private func bare(_ row: [BarEntry]) -> some View {
        WritingBar(
            editor: editor,
            row: row,
            surface: .bare,
            vertical: false,
            room: toolRoom,
            insert: insert,
            onPageAction: onPageAction,
            requestSettings: requestSettings
        )
        .fixedSize()
    }

    // MARK: Under the bars

    /// Undo and redo, as they come, in a capsule of their own at the leading
    /// edge.
    @ViewBuilder private var under: some View {
        let row = BarEntry.run(placement.items(in: .under))
        if !row.isEmpty {
            WritingBar(
                editor: editor,
                row: row,
                vertical: false,
                insert: insert,
                onPageAction: onPageAction,
                requestSettings: requestSettings
            )
            .fixedSize()
            .arrangePlace(.under)
        } else if arranging != nil {
            EmptyPlace().arrangePlace(.under)
        }
    }
}

/// The open notebooks, each as wide as the row shared between them and no
/// narrower than a name can be read at; past that the row scrolls sideways,
/// keeping the one in front in view.
private struct ClassicTabs: View {
    let onPageAction: (ChromePageAction) -> Void

    @Environment(Workspace.self) private var workspace
    /// The tab whose panel is out.
    @State private var panel: NotebookID?

    private static let narrowest: CGFloat = 132
    private static let gap = Spacing.xs

    var body: some View {
        GeometryReader { proxy in
            let count = CGFloat(max(workspace.tabs.count, 1))
            let width = max(Self.narrowest, (proxy.size.width - (count - 1) * Self.gap) / count)
            ScrollViewReader { reader in
                ScrollView(.horizontal) {
                    HStack(spacing: Self.gap) {
                        ForEach(workspace.tabs) { tab in
                            GlassFileTab(
                                title: tab.name,
                                isChosen: tab.id == workspace.activeTabID,
                                onClose: { Task { await workspace.close(tabID: tab.id) } }
                            ) {
                                panel = tabTapped(tab, in: workspace, panel: panel)
                            }
                            .frame(width: width)
                            .tabHold(tab)
                            .notebookPanel(of: tab, shownFor: $panel, onPageAction: onPageAction)
                            .id(tab.id)
                        }
                    }
                    .frame(height: proxy.size.height)
                }
                .scrollIndicators(.hidden)
                .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
                .onAppear { reader.scrollTo(workspace.activeTabID) }
                .onChange(of: workspace.activeTabID) { _, id in
                    withAnimation(MacaronCurve.settle) { reader.scrollTo(id) }
                }
            }
        }
        .tabRow()
    }
}
