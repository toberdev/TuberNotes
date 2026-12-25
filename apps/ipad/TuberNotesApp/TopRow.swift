import SwiftUI
import TNEditor
import TNLibrary
import TNModel

/// Where the toolbar can be: along the top edge, in the row between the
/// tabs and the actions, which is where every editor opens; along the
/// bottom edge; or standing up on either side.
///
/// Where it was put is the window's, in memory, and not saved: the app opens
/// with it at the top.
enum ToolbarSlot: String, CaseIterable, Identifiable {
    case top, bottom, leading, trailing

    var id: Self { self }
    var isVertical: Bool { self == .leading || self == .trailing }

    /// The screen's edge the bar is on, which a panel off it opens away
    /// from.
    var edge: Edge {
        switch self {
        case .top: .top
        case .bottom: .bottom
        case .leading: .leading
        case .trailing: .trailing
        }
    }
}

/// What the document menu, and the Classic layout's view controls and its
/// more menu, ask the editor for.
enum ChromePageAction {
    /// The full Add page panel, from the popover's last row.
    case addPage
    /// The current page's template.
    case paper
    /// The current page, kept as a template.
    case saveTemplate
    /// The current page into the notebook's trash.
    case trashPage
}

/// The editor's floating chrome, over the canvas, in the layout the person
/// chose. The top row: three capsules along the top, with the tabs that do
/// not fit in a switcher or a strip under it, and the toolbar wherever it
/// is parked. Classic: two bars flush across the top, with the pens in the
/// tool row when it has room for them and otherwise in a capsule under the
/// bars, parked as the top row's toolbar is. Either way the tool settings;
/// the pages sidebar and the page count are the editor's. Laid out in
/// `ChromeSpace`, which for the top row begins below the system's strip and
/// for Classic at the top of the screen, since its bars run up under the
/// status bar.
///
/// Every control on it is drawn at the editor's glass sizes, a 44-point
/// cell each (`GlassMetrics.editor`).
struct EditorChrome: View {
    let editor: EditorViewModel
    /// Insert's menu, in its groups.
    let insert: InsertChoices
    let onPageAction: (ChromePageAction) -> Void
    /// A tap on the tool already in hand. `EditorView` decides what it opens.
    let requestSettings: (ToolSettingsRequest) -> Void
    /// The request being answered, if any, shown off the cap that asked.
    @Binding var presentedSettings: ToolSettingsRequest?
    /// Where whatever hangs under the chrome begins, in `ChromeSpace`: the
    /// editor hangs its banners from it.
    @Binding var hangLine: CGFloat
    /// The same line without the toolbar's own line, when it has one under
    /// the row or under Classic's bars: what the room takes from the page,
    /// which the toolbar's share does not.
    @Binding var roomLine: CGFloat
    /// How far in from the leading edge the pages sidebar reaches while it
    /// is out, or 0. It is flush with that edge, so a toolbar standing there
    /// stands beside it, and one along the foot is centred in the room
    /// beside it.
    let pagesPane: CGFloat
    /// Whether the pages sidebar is widened over the page. A toolbar parked
    /// at a side or the foot steps away while it is, since nothing on the
    /// grid takes ink.
    let isPagesWide: Bool
    /// How much higher a toolbar along the foot stands for the zoom window,
    /// or 0. While the bars are arranged it is at the foot itself, where the
    /// tray leaves it room.
    var footLift: CGFloat = 0

    @Environment(Workspace.self) private var workspace
    @Environment(\.macaron) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.windowSafeTop) private var windowSafeTop

    /// Where the row left room for the bar, as the row last laid it out.
    @State private var topSlot: CGRect = .zero
    /// How tall the row is: a capsule, or two and the gap between them when
    /// the toolbar has no room beside the tabs and the actions and goes
    /// under them.
    @State private var rowHeight = GlassMetrics.editor.capsule
    @State private var drag: CGSize = .zero
    /// Explicit, rather than read off a non-zero translation: a drag's first
    /// report can be exactly zero.
    @State private var isDragging = false
    @State private var target: ToolbarSlot?
    /// Whether the open notebooks outgrew the tabs capsule, as it last laid
    /// them out.
    @State private var tabsOverflow = false
    /// Whether Classic's tool row held the whole toolbar at the width it
    /// last laid out at, so no capsule of pens floats under the bars.
    @State private var classicHoldsPens = false
    /// The edit mode, while it is open.
    @State private var arranging: ChromeArranging?

    private static let metrics = GlassMetrics.editor
    /// A window narrower than this may not hold the open notebook's name
    /// whole beside the actions.
    private static let narrow: CGFloat = 500
    private var capsule: CGFloat { Self.metrics.capsule }

    private var slot: ToolbarSlot { workspace.toolbarSlot }
    private var options: EditorChromeOptions { workspace.editorChrome }
    private var isClassic: Bool { options.layout == .classic }
    private var showsStrip: Bool { !isClassic && options.tabOverflow == .strip && tabsOverflow }
    private var classicTop: CGFloat { MacaronGlass.top(belowSafeArea: windowSafeTop) }

    /// The layout's controls, as the person placed them, or as the edit mode
    /// is showing them.
    private var placement: ChromePlacement { arranging?.draft ?? workspace.arrangement[options.layout].over(editor) }
    private func run(_ place: ChromePlace) -> [BarEntry] { BarEntry.run(placement.items(in: place)) }
    /// The place the parked bar is drawn from: the top row's toolbar, or in
    /// Classic the widths and the colours, when they float.
    private var barPlace: ChromePlace { isClassic ? .style : .toolbar }
    /// Whether there is a bar to park: it has controls, or the edit mode is
    /// open, where an empty one is a place to carry one to.
    private var hasBar: Bool { arranging != nil || !placement.items(in: barPlace).isEmpty }

    /// The foot of the top row, every line of it, the strip's among them
    /// when the toolbar is under it.
    private var rowFoot: CGFloat { MacaronGlass.rowTop + rowHeight }
    /// Whether the toolbar has a line of its own under the row.
    private var isWrapped: Bool { rowHeight > capsule + 1 }
    /// The strip's line, with the gap above it.
    private var stripDrop: CGFloat { MacaronGlass.rowGap + capsule }

    /// Where a banner, the pages sidebar and the page itself hang from:
    /// under the row, or the strip when it is out, or under Classic's bars
    /// and its capsule of pens while that is in its top slot.
    private var bannerLine: CGFloat {
        if isClassic {
            let pens = slot == .top && !classicHoldsPens && hasBar
            let under = arranging != nil || !placement.items(in: .under).isEmpty
            return ClassicChrome.bottom(below: classicTop, capsuleUnderBars: pens || under)
        }
        return rowFoot + (showsStrip && !isWrapped ? stripDrop : 0)
    }

    /// `bannerLine` without the toolbar's line: the row on one line, or
    /// Classic's bars without the capsule of pens. Carried, the bar keeps a
    /// place in the row, and the row may wrap for it; this does not, so the
    /// page does not move while the bar is in the hand.
    private var roomBannerLine: CGFloat {
        if isClassic {
            let under = arranging != nil || !placement.items(in: .under).isEmpty
            return ClassicChrome.bottom(below: classicTop, capsuleUnderBars: under)
        }
        return bannerLine - (isWrapped ? capsule + MacaronGlass.rowGap : 0)
    }

    var body: some View {
        GeometryReader { proxy in
            let bounds = proxy.size
            let merged = isClassic && classicToolRowHolds(in: bounds.width)
            ZStack(alignment: .topLeading) {
                if isClassic {
                    ClassicChrome(
                        editor: editor,
                        top: classicTop,
                        placement: placement,
                        holdsThePens: merged,
                        toolRoom: ClassicChrome.toolRoom(in: bounds.width, placement: placement),
                        insert: insert,
                        onPageAction: onPageAction,
                        requestSettings: requestSettings
                    )
                } else {
                    row(in: bounds)
                    if showsStrip {
                        TabStrip(onPageAction: onPageAction)
                            .padding(.horizontal, MacaronGlass.margin)
                            .padding(.top, MacaronGlass.rowTop + capsule + MacaronGlass.rowGap)
                            .transition(.opacity)
                    }
                }

                if !merged && hasBar { toolbar(in: bounds) }

                settingsAnchor
                if let arranging {
                    ChromeEditOverlay(
                        arranging: arranging,
                        editor: editor,
                        insert: insert,
                        onPageAction: onPageAction,
                        trayLift: slot == .bottom && !merged && hasBar ? capsule + MacaronGlass.rowGap : 0
                    )
                    .frame(width: bounds.width, height: bounds.height)
                }
            }
            .frame(width: bounds.width, height: bounds.height, alignment: .topLeading)
            .onChange(of: merged, initial: true) { _, holds in classicHoldsPens = holds }
            .task { await holdDragForScreenshot(in: bounds) }
        }
        .environment(\.glassMetrics, Self.metrics)
        .environment(\.chromeArranging, arranging)
        .coordinateSpace(ChromeSpace.space)
        .onChange(of: ArrangingKey(isOpen: workspace.isArrangingChrome, layout: options.layout), initial: true) { _, key in
            arrange(key)
        }
        .onDrawn(with: bannerLine) { hangLine = $0 }
        .onDrawn(with: roomBannerLine) { roomLine = $0 }
    }

    // MARK: The edit mode

    /// Whether the edit mode is open, and for which layout: a layout chosen
    /// while it is open opens it on that layout's controls.
    private struct ArrangingKey: Equatable {
        let isOpen: Bool
        let layout: EditorLayout
    }

    /// The edit mode opened or closed, in the animation that asked: what is
    /// open off the chrome closes first, since the edit mode moves what it
    /// hangs off.
    private func arrange(_ key: ArrangingKey) {
        guard key.isOpen else {
            withAnimation(MacaronCurve.motion(MacaronCurve.pane, reduced: reduceMotion)) { arranging = nil }
            return
        }
        guard arranging?.layout != key.layout else { return }
        presentedSettings = nil
        withAnimation(MacaronCurve.motion(MacaronCurve.pane, reduced: reduceMotion)) {
            arranging = ChromeArranging(layout: key.layout, draft: workspace.arrangement[key.layout])
        }
    }

    // MARK: The row

    /// Three capsules along the top: what is open, the tools, and the
    /// actions. While the toolbar is parked elsewhere and not being carried,
    /// the row is two, and the tabs take the width it left. Where the three
    /// do not fit across, the toolbar's place is a line of its own under the
    /// other two.
    private func row(in bounds: CGSize) -> some View {
        // The strip, when it is out, is under the tabs it belongs to, and a
        // toolbar on a line of its own is under the strip.
        TopRowLayout(drop: showsStrip ? stripDrop : 0) {
            TabsCapsule(
                overflow: options.tabOverflow, squeezes: bounds.width < Self.narrow, overflows: $tabsOverflow, onPageAction: onPageAction
            ) {
                if !placement.items(in: .leading).isEmpty {
                    bar(run(.leading), surface: .bare)
                }
            }
            .arrangePlace(.leading)
            .customizesChrome(preview: Capsule())
            if hasBar && (slot == .top || isDragging) {
                // The place kept for a color in hand that is not one of the
                // bar's gives way to the tabs, until there is one.
                Color.clear
                    .frame(minWidth: length(for: .top, in: bounds, hasLoose: editor.looseColor != nil), idealWidth: length(for: .top, in: bounds), maxWidth: length(for: .top, in: bounds))
                    .frame(height: capsule)
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: ChromeSpace.space) } action: { moved in
                        follow { topSlot = moved }
                    }
            }
            actions
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
            follow { rowHeight = height }
        }
        .padding(.horizontal, MacaronGlass.margin)
        .padding(.top, MacaronGlass.rowTop)
        .animation(reduceMotion ? MacaronCurve.reduced : MacaronCurve.pane, value: slot)
    }

    /// The row moved under the bar: its room changed, as when a docked Ask
    /// pane takes the trailing edge or a tab opens. The row's capsules move
    /// in that change's own animation, but the bar and the row's height are
    /// placed from what the row measured, which lands a pass later with no
    /// animation of its own, so the bar would leave its line in one frame
    /// and leave a hole where it was. They follow on the kit's `pane`, the
    /// spring the Ask pane, the sidebar and the canvas's page move on, so
    /// all of it arrives together (`ask-motion`, 18 December 2026). The
    /// first measure places them at once: the editor opens with the bar
    /// where it belongs.
    private func follow(_ change: () -> Void) {
        guard topSlot != .zero else { return change() }
        withAnimation(MacaronCurve.motion(MacaronCurve.pane, reduced: reduceMotion), change)
    }

    /// The trailing capsule: what is reached for all the time and not on
    /// the page, undo, redo and Ask as it comes. Empty, it takes no room,
    /// but in the edit mode, where it is a place to carry a control to.
    @ViewBuilder private var actions: some View {
        let trailing = run(.trailing)
        if !trailing.isEmpty {
            bar(trailing, surface: .capsule)
                .arrangePlace(.trailing)
                .customizesChrome(preview: Capsule())
        } else if arranging != nil {
            EmptyPlace().arrangePlace(.trailing)
        } else {
            Color.clear.frame(width: 0, height: capsule)
        }
    }

    /// A run of the row's, lying down.
    private func bar(_ row: [BarEntry], surface: WritingBar.Surface) -> some View {
        WritingBar(
            editor: editor,
            row: row,
            surface: surface,
            vertical: false,
            insert: insert,
            onPageAction: onPageAction,
            requestSettings: requestSettings
        )
        .fixedSize()
    }

    // MARK: The toolbar

    /// The row the parked bar is drawn from: the top row's toolbar, or in
    /// Classic the widths and the colours, whose tools are in the bars.
    private var barRow: [BarEntry] { run(barPlace) }

    /// The slots while it is carried, and the bar, parked or in the hand.
    @ViewBuilder private func toolbar(in bounds: CGSize) -> some View {
        let home = frame(of: slot, in: bounds)
        if isDragging {
            ForEach(ToolbarSlot.allCases) { candidate in
                ghost(candidate, in: bounds)
            }
        }

        Group {
            if barRow.isEmpty {
                EmptyPlace(standing: slot.isVertical)
            } else {
                WritingBar(
                    editor: editor,
                    row: barRow,
                    vertical: slot.isVertical,
                    isLifted: isDragging,
                    room: room(for: slot, in: bounds),
                    awayFromEdge: slot.edge,
                    insert: insert,
                    onPageAction: onPageAction,
                    requestSettings: requestSettings
                )
                .fixedSize()
            }
        }
        // Centred in the room its whole row takes, so the colours leaving
        // with a tool that has none shrink it in place.
        .frame(width: slot.isVertical ? nil : home.width, height: slot.isVertical ? home.height : nil)
        .arrangePlace(barPlace, standing: slot.isVertical)
        .gesture(carry(from: home, in: bounds))
        // Lifted a little while it is carried, never turned: glass
        // under a rotation is drawn over the whole turned layer, the
        // shadow's reach with it, and the capsule balloons to three
        // times its height. Placed by its centre, so a landing that turns
        // it travels from where the finger let go of its middle.
        .position(x: home.midX + drag.width, y: home.midY + drag.height - (isDragging ? MacaronGlass.lift : 0))
        .opacity(stepsAway ? 0 : 1)
        .allowsHitTesting(!stepsAway)
        .accessibilityHidden(stepsAway)
    }

    /// The bar's length along its run, from its whole row, and no longer than
    /// its room: past that it scrolls. Lying down it is
    /// that wide and a capsule tall; standing up, a capsule wide and that
    /// tall, because every entry is as long along the run either way. The
    /// colours keep their room while a tool with none is in hand, so the
    /// bar's slot, the row's lines and the page stay where they are as tools
    /// are taken.
    private func length(for candidate: ToolbarSlot, in bounds: CGSize, hasLoose: Bool = true) -> CGFloat {
        let row = barRow
        guard !row.isEmpty else { return Self.metrics.control + 2 * Self.metrics.inset }
        let colours = WritingBar.colours(editor)
        let room = room(for: candidate, in: bounds)
        return min(room, WritingBar.length(of: row, colours: colours, hasLoose: hasLoose, room: room, metrics: Self.metrics))
    }

    /// Out of the way of the pages widened over the page, unless it is
    /// above them, at the top.
    private var stepsAway: Bool { isPagesWide && slot != .top }

    /// Whether Classic's tool row has room for the top row's whole toolbar
    /// in its middle, beside the controls at either end of it: then the pens
    /// are in the bars, and no capsule floats under them.
    private func classicToolRowHolds(in width: CGFloat) -> Bool {
        ClassicChrome.holdsToolbar(in: width, placement: placement, editor: editor, workspace: workspace, theme: theme)
    }

    // MARK: The toolbar's slots

    /// Where the toolbar can stand up: below whatever runs along the top,
    /// clear of the bottom edge.
    private func uprightSpan(in bounds: CGSize) -> ClosedRange<CGFloat> {
        let top = bannerLine + MacaronGlass.rowGap
        return top...max(top, bounds.height - MacaronGlass.margin)
    }

    /// How long the bar may be in `candidate`, so a long run of colours
    /// scrolls rather than running off the screen or under the row.
    private func room(for candidate: ToolbarSlot, in bounds: CGSize) -> CGFloat {
        if candidate.isVertical {
            let span = uprightSpan(in: bounds)
            return span.upperBound - span.lowerBound
        }
        let pages = candidate == .bottom ? pagesPane : 0
        return bounds.width - pages - 2 * MacaronGlass.margin
    }

    /// Where the toolbar sits in `candidate`, in the shape it takes there.
    private func frame(of candidate: ToolbarSlot, in bounds: CGSize) -> CGRect {
        var length = length(for: candidate, in: bounds)
        // As long as the row gave it, between the tabs and the actions.
        if candidate == .top, !isClassic, topSlot != .zero { length = min(length, topSlot.width) }
        let size = candidate.isVertical
            ? CGSize(width: capsule, height: length)
            : CGSize(width: length, height: capsule)
        let margin = MacaronGlass.margin
        let upright = uprightSpan(in: bounds)
        let uprightY = upright.lowerBound + max(0, (upright.upperBound - upright.lowerBound - size.height) / 2)
        let origin: CGPoint = switch candidate {
        case .top:
            if isClassic {
                CGPoint(x: (bounds.width - size.width) / 2, y: ClassicChrome.barsBottom(below: classicTop) + ClassicChrome.gap)
            } else if topSlot == .zero {
                CGPoint(x: (bounds.width - size.width) / 2, y: MacaronGlass.rowTop)
            } else {
                CGPoint(x: topSlot.minX, y: topSlot.minY)
            }
        // Centred beside the pages sidebar; where it is longer than the room
        // there, it keeps the far margin and floats over the sidebar's edge.
        case .bottom:
            CGPoint(
                x: max(margin, min(pagesPane + (bounds.width - pagesPane - size.width) / 2, bounds.width - margin - size.width)),
                y: bounds.height - margin - size.height - (arranging == nil ? footLift : 0)
            )
        case .leading: CGPoint(x: pagesPane + margin, y: uprightY)
        // KNOWN DEFECT: the trailing slot does not know the seat. With the
        // seat open in landscape, a toolbar standing on the trailing edge
        // overlaps the seat's lower part, and the seat is drawn under it.
        // The seat's width is the seat's own state; moving the slot clear of
        // it means the seat telling the chrome its frame.
        case .trailing: CGPoint(x: bounds.width - margin - size.width, y: uprightY)
        }
        return CGRect(origin: origin, size: size)
    }

    /// Dashed, because a slot is transient and has no body: the exact shape
    /// the bar will take there. The one the bar would land in is filled with
    /// the accent's tint, so a change of orientation is seen before the
    /// finger lifts.
    private func ghost(_ candidate: ToolbarSlot, in bounds: CGSize) -> some View {
        let frame = frame(of: candidate, in: bounds)
        let isTarget = candidate == target
        let shape = RoundedRectangle(cornerRadius: MacaronRadius.capsule(capsule), style: .continuous)
        return shape
            .fill(isTarget ? theme.slotTarget : theme.slotFill)
            .overlay {
                shape.strokeBorder(
                    isTarget ? theme.accent.color : theme.slotLine,
                    style: StrokeStyle(lineWidth: isTarget ? 2 : Macaron.dashLine, dash: Macaron.dash)
                )
            }
            .frame(width: frame.width, height: frame.height)
            .offset(x: frame.minX, y: frame.minY)
            .allowsHitTesting(false)
            .transition(.opacity)
    }

    private func carry(from home: CGRect, in bounds: CGSize) -> ChromeDrag {
        ChromeDrag { translation, velocity in
            if !isDragging {
                withAnimation(reduceMotion ? MacaronCurve.reduced : MacaronCurve.settle) { isDragging = true }
            }
            drag = translation
            target = nearest(to: home, moved: translation, velocity: velocity, in: bounds)
        } ended: { translation, velocity in
            let landing = nearest(to: home, moved: translation, velocity: velocity, in: bounds)
            land(on: landing, from: home, moved: translation, velocity: velocity, in: bounds)
        } cancelled: {
            land(on: slot, from: home, moved: drag, velocity: .zero, in: bounds)
        }
    }

    /// The slot whose centre is nearest where the bar's centre is headed: a
    /// tenth of a second of its velocity ahead of where it is.
    private func nearest(to home: CGRect, moved translation: CGSize, velocity: CGSize, in bounds: CGSize) -> ToolbarSlot {
        let headed = CGPoint(
            x: home.midX + translation.width + velocity.width * 0.1,
            y: home.midY + translation.height + velocity.height * 0.1
        )
        func distance(_ candidate: ToolbarSlot) -> CGFloat {
            let centre = frame(of: candidate, in: bounds)
            return hypot(centre.midX - headed.x, centre.midY - headed.y)
        }
        return ToolbarSlot.allCases.min { distance($0) < distance($1) } ?? slot
    }

    /// The bar is let go: it carries the finger's speed into its slot and
    /// comes straight to rest there, on `Motion.land`, and the lift comes off
    /// in the same motion. Quick, so it never floats in, and never a snap
    /// (the maintainer, 2026-12-19).
    ///
    /// A landing that turns the bar, from lying down to standing up or
    /// back, lays its run out once, in the shape it lands in, at the place
    /// the finger let go of its middle, and travels from there: an
    /// animation of the turn itself would cross-fade the two runs and
    /// stretch the glass between them. The slot showed the turn before the
    /// finger lifted.
    private func land(on landing: ToolbarSlot, from home: CGRect, moved translation: CGSize, velocity: CGSize, in bounds: CGSize) {
        let there = frame(of: landing, in: bounds)
        let lift = isDragging ? MacaronGlass.lift : 0
        let released = CGPoint(x: home.midX + translation.width, y: home.midY + translation.height - lift)
        let flight = MacaronCurve.land(from: released, to: CGPoint(x: there.midX, y: there.midY), carrying: velocity)
        let settle = {
            drag = .zero
            isDragging = false
            target = nil
        }
        guard landing.isVertical != slot.isVertical else {
            withAnimation(reduceMotion ? MacaronCurve.reduced : flight) {
                workspace.toolbarSlot = landing
                settle()
            }
            return
        }
        // Turned where it was let go, with no animation, then flown in.
        withTransaction(Transaction(animation: nil)) {
            workspace.toolbarSlot = landing
            drag = CGSize(width: released.x - there.midX, height: released.y + lift - there.midY)
        }
        if reduceMotion {
            withTransaction(Transaction(animation: nil), settle)
            return
        }
        // A turn later, so the turned bar is drawn once where it was let go
        // before it moves: changed in the same pass, SwiftUI would fly it
        // from where the old shape's corner was.
        DispatchQueue.main.async { withAnimation(flight, settle) }
    }

    /// `-TNToolbarDrag <slot>`: the bar held most of the way to a
    /// slot, so a screenshot of a drag needs no hands.
    private func holdDragForScreenshot(in bounds: CGSize) async {
        guard let goal = LaunchScene.current.toolbarDrag, goal != slot else { return }
        // A throw waits for the notebook to have flown in, so it is seen.
        try? await Task.sleep(for: .seconds(LaunchScene.current.toolbarThrow ? 6 : 1))
        // The slot is the window's, so only the notebook in front carries it.
        guard goal != slot, workspace.activeTabID == editor.notebookID else { return }
        guard !(isClassic && classicToolRowHolds(in: bounds.width)) else { return }
        let home = frame(of: slot, in: bounds)
        let there = frame(of: goal, in: bounds)
        isDragging = true
        drag = CGSize(width: (there.midX - home.midX) * 0.6, height: (there.midY - home.midY) * 0.6)
        target = goal
        guard LaunchScene.current.toolbarThrow else { return }
        try? await Task.sleep(for: .seconds(1))
        // Let go at the speed of a flick: the rest of the way in a fifth of
        // a second.
        let flick = CGSize(width: (there.midX - home.midX) * 0.4 * 5, height: (there.midY - home.midY) * 0.4 * 5)
        land(on: goal, from: home, moved: drag, velocity: flick, in: bounds)
    }

    // MARK: Settings

    /// Where a tool's settings hang: a stand-in the size of the cap that
    /// asked, laid out where the cap is rather than offset there, so the
    /// popover's arrow finds it. A pen's or the eraser's menu is on the
    /// system's glass; what the text tool types with is in a bubble.
    private var settingsAnchor: some View {
        let anchor = presentedSettings?.anchor ?? .zero
        // Each popover hangs off a stand-in itself, before the padding that
        // places it: after it, the popover would point at everything from
        // the corner of the screen to the cap. One stand-in each, so two
        // popovers are never asked of one view.
        return ZStack {
            Color.clear
                .toolSettingsPopover(isPresented: presenting { $0 != .text }, editor: editor)
            Color.clear
                .macaronBubble(isPresented: presenting { $0 == .text }) { TextStylePopover(editor: editor) }
        }
        .frame(width: max(anchor.width, 1), height: max(anchor.height, 1))
        .allowsHitTesting(false)
        .padding(.leading, anchor.minX)
        .padding(.top, anchor.minY)
    }

    /// Whether the request being answered is one `shows` takes, by the kind
    /// of tool that asked; letting go closes it.
    private func presenting(_ shows: @escaping (ToolPalette.Kind?) -> Bool) -> Binding<Bool> {
        Binding {
            presentedSettings.map { shows($0.tool.kind) } ?? false
        } set: {
            if !$0 { presentedSettings = nil }
        }
    }

}

/// The top row: the tabs at the leading edge and the actions at the
/// trailing one, and between them the toolbar's room when it is there, with
/// the two gaps either side of it even. The tabs get what is left after the
/// others, and no more than they need. The toolbar's room is as long as it asks
/// to be, and gives way to the tabs as far as its least.
///
/// When the toolbar's room does not fit across with the tabs at their
/// least and the actions, the toolbar's room is a second line, centred
/// under the first, and the tabs take the width beside the actions.
struct TopRowLayout: Layout {
    /// How much further down the toolbar's own line is, past the first
    /// line's gap: the strip's line, when it is out.
    var drop: CGFloat = 0

    private static let capsule = GlassMetrics.editor.capsule

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let ideal = subviews.map { $0.sizeThatFits(.unspecified).width }.reduce(0, +)
            + MacaronGlass.rowGap * CGFloat(max(subviews.count - 1, 0))
        let width = proposal.width ?? ideal
        let height = wraps(in: width, subviews) ? 2 * Self.capsule + MacaronGlass.rowGap + drop : Self.capsule
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let tabs = subviews.first, let actions = subviews.last, subviews.count >= 2 else { return }
        let centre = subviews.count == 3 ? subviews[1] : nil
        let height = ProposedViewSize(width: nil, height: Self.capsule)
        let actionsWidth = actions.sizeThatFits(height).width
        var centreWidth = centre?.sizeThatFits(height).width ?? 0
        let wrapped = wraps(in: bounds.width, subviews)
        let gaps = MacaronGlass.rowGap * CGFloat(wrapped ? 1 : subviews.count - 1)
        let tabsIdeal = tabs.sizeThatFits(height).width
        if let centre, !wrapped {
            let least = centre.sizeThatFits(ProposedViewSize(width: 0, height: Self.capsule)).width
            centreWidth = min(centreWidth, max(least, bounds.width - actionsWidth - tabsIdeal - gaps))
        }
        let room = max(0, bounds.width - actionsWidth - (wrapped ? 0 : centreWidth) - gaps)
        let tabsWidth = min(tabsIdeal, room)

        let mid = bounds.minY + Self.capsule / 2
        tabs.place(at: CGPoint(x: bounds.minX, y: mid), anchor: .leading,
                   proposal: ProposedViewSize(width: tabsWidth, height: Self.capsule))
        actions.place(at: CGPoint(x: bounds.maxX, y: mid), anchor: .trailing,
                      proposal: ProposedViewSize(width: actionsWidth, height: Self.capsule))
        guard let centre else { return }
        if wrapped {
            centre.place(at: CGPoint(x: bounds.midX, y: mid + Self.capsule + MacaronGlass.rowGap + drop), anchor: .center,
                         proposal: ProposedViewSize(width: centreWidth, height: Self.capsule))
        } else {
            let gap = (bounds.width - tabsWidth - centreWidth - actionsWidth) / 2
            centre.place(at: CGPoint(x: bounds.minX + tabsWidth + gap, y: mid), anchor: .leading,
                         proposal: ProposedViewSize(width: centreWidth, height: Self.capsule))
        }
    }

    /// Whether the toolbar goes under the row: it does not fit across with
    /// the tabs at the least they take and the actions.
    private func wraps(in width: CGFloat, _ subviews: Subviews) -> Bool {
        guard subviews.count == 3, let tabs = subviews.first, let actions = subviews.last else { return false }
        let height = ProposedViewSize(width: nil, height: Self.capsule)
        let least = tabs.sizeThatFits(ProposedViewSize(width: 0, height: Self.capsule)).width
        let needed = least + subviews[1].sizeThatFits(height).width + actions.sizeThatFits(height).width
            + 2 * MacaronGlass.rowGap
        return needed > width
    }
}

/// What is open: the way back to Home, the pages, which open the sidebar at
/// this edge, then the open notebooks in a segmented track, the active one
/// on the thumb. When they outgrow the room the row gives them, the person's
/// choice answers: the switcher keeps the one open and a count that opens a
/// menu of them all, and the strip leaves Home and the pages alone here and
/// lays every tab in a row under this one.
///
/// A tap on a tab opens it, and a tap on the tab already open asks for its
/// panel (`tabTapped`).
struct TabsCapsule<Leading: View>: View {
    let overflow: TabOverflow
    /// Whether the name may be cut short, in a window with no room for it.
    /// Elsewhere the toolbar takes a line of its own first (`TopRowLayout`).
    let squeezes: Bool
    /// Whether they outgrew it, for the chrome, which lays the strip out.
    @Binding var overflows: Bool
    let onPageAction: (ChromePageAction) -> Void
    /// The controls before the tabs: Home and the pages, as they come.
    @ViewBuilder let leading: () -> Leading

    @Environment(Workspace.self) private var workspace
    @Environment(\.glassMetrics) private var metrics
    /// The tab whose panel is out.
    @State private var panel: NotebookID?
    @State private var isShowingMenu = false

    var body: some View {
        GlassCapsule {
            // First, so the tabs are asked about all that is left. One tab bends
            // less than these do, was asked about half the capsule, and came
            // out as the menu of 1.
            leading().layoutPriority(1)
            // Whichever of the two is laid out says whether they fit, so the
            // flag cannot disagree with what is on the glass.
            ViewThatFits(in: .horizontal) {
                // Fixed, so each tab is as wide as its name and the track
                // never shares a shortfall out between them.
                GlassTrack { tabs }.fixedSize()
                    .onAppear { overflows = false }
                Group {
                    switch overflow {
                    case .switcher: switcher
                    case .strip: Color.clear.frame(width: 0, height: metrics.tab)
                    }
                }
                .onAppear { overflows = true }
            }
        }
        .tabRow()
    }

    private var tabs: some View {
        ForEach(workspace.tabs) { tab in
            let isChosen = tab.id == workspace.activeTabID
            // The one in front can be closed from where it is. A cross on each
            // would leave less room for their names.
            GlassSegment(title: tab.name, isChosen: isChosen, onClose: isChosen ? { Task { await workspace.close(tabID: tab.id) } } : nil) {
                panel = tabTapped(tab, in: workspace, panel: panel)
            }
            .tabHold(tab)
            .notebookPanel(of: tab, shownFor: $panel, onPageAction: onPageAction)
        }
    }

    /// The notebook open, on its thumb, which asks for its panel as the
    /// open tab does, and how many are open, which opens the menu of them
    /// all.
    private var switcher: some View {
        GlassTrack {
            if let open = workspace.activeTab {
                GlassSegment(title: open.name, isChosen: true) {
                    panel = tabTapped(open, in: workspace, panel: panel)
                }
                .tabHold(open)
                .notebookPanel(of: open, shownFor: $panel, onPageAction: onPageAction)
            }
            GlassCount(count: workspace.tabs.count) { isShowingMenu = true }
        }
        // As wide as the name, as a tab in the track is, up to its limit.
        .fixedSize(horizontal: !squeezes, vertical: true)
        .frostedPopover(isPresented: $isShowingMenu) {
            OpenNotebooksMenu { isShowingMenu = false }
        }
        .task {
            // A screenshot of the menu needs no tap to reach it. Late, as
            // the tray's is: a popover asked for in the first pass is not
            // shown.
            guard LaunchScene.current.tabMenu else { return }
            try? await Task.sleep(for: .seconds(1))
            isShowingMenu = true
        }
    }
}

/// Every open notebook, in the switcher's menu: each one a row that opens
/// it, with where it is open and a close, the one in front on the thumb;
/// then closing all the others, and the way to open another.
private struct OpenNotebooksMenu: View {
    let dismiss: () -> Void

    @Environment(Workspace.self) private var workspace
    @Environment(\.macaron) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xxs) {
            Text("Open notebooks · \(workspace.tabs.count)")
                .font(Macaron.body(.caption2))
                .foregroundStyle(theme.muted.color)
                .padding(.horizontal, Spacing.m)
                .padding(.vertical, Spacing.s)
            // As many as fit on any screen, and the rest scroll.
            ScrollViewReader { reader in
                ScrollView {
                    VStack(spacing: Spacing.xxs) { ForEach(workspace.tabs) { tab in row(tab).id(tab.id) } }
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(height: CGFloat(min(workspace.tabs.count, Self.most)) * (44 + Spacing.xxs) - Spacing.xxs)
                .onAppear { reader.scrollTo(workspace.activeTabID) }
            }
            Rectangle()
                .fill(theme.hairline)
                .frame(height: Macaron.line)
                .padding(.horizontal, Spacing.m)
                .padding(.vertical, Spacing.s)
            if workspace.tabs.count > 1 {
                action(closeOthersTitle, icon: nil, perform: closeOthers)
            }
            action("Open from Home", icon: .plus) {
                dismiss()
                workspace.showLibrary()
            }
        }
        .padding(Self.inset)
        .frame(width: 300)
    }

    /// The rows sit this far in from the popover's edge, and the one open
    /// is rounded concentric with it.
    private static let inset = Spacing.s
    private static let most = 9
    private static let rowRadius = MacaronRadius.inside(MacaronRadius.popover, by: inset)

    private func row(_ tab: Workspace.Tab) -> some View {
        let isOpen = tab.id == workspace.activeTabID, isShut = !workspace.library.locks.isOpen(tab.id)
        return HStack(spacing: Spacing.s) {
            Text(tab.name)
                .font(Macaron.body(.footnote))
                .foregroundStyle(theme.text.color)
                .lineLimit(1)
            Spacer(minLength: Spacing.s)
            // Shut, how long it is and where it was left are not said.
            if isShut {
                IconView(.lock).font(MacaronGlass.smallGlyph).foregroundStyle(theme.muted.color)
            } else {
                Text(verbatim: "\(tab.editor.currentPageIndex + 1) / \(tab.editor.pageCount)")
                    .font(MacaronGlass.count)
                    .foregroundStyle(theme.muted.color)
            }
            IconView(.close)
                .font(MacaronGlass.smallGlyph)
                .foregroundStyle(theme.muted.color)
                .frame(width: 44, height: 44)
                .contentShape(.rect)
                .onTapGesture { Task { await workspace.close(tabID: tab.id) } }
        }
        .padding(.leading, Spacing.m)
        .frame(height: 44)
        .background {
            if isOpen {
                RoundedRectangle(cornerRadius: Self.rowRadius, style: .continuous)
                    .fill(theme.thumb.color)
                    .overlay {
                        RoundedRectangle(cornerRadius: Self.rowRadius, style: .continuous)
                            .strokeBorder(theme.hairline, lineWidth: Macaron.line)
                    }
            }
        }
        .contentShape(.rect)
        .onTapGesture {
            workspace.activeTabID = tab.id
            dismiss()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(tab.name))
        .accessibilityValue(Text(isShut ? "Locked" : "\(tab.editor.isWhiteboard ? "Board" : "Page") \(tab.editor.currentPageIndex + 1) of \(tab.editor.pageCount)"))
        .accessibilityAddTraits(isOpen ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction {
            workspace.activeTabID = tab.id
            dismiss()
        }
        .accessibilityActions {
            Button("Close \(tab.name)") { Task { await workspace.close(tabID: tab.id) } }
        }
    }

    private func action(_ title: String, icon: Icon?, perform: @escaping () -> Void) -> some View {
        HStack(spacing: Spacing.s) {
            if let icon {
                IconView(icon).font(Macaron.body(.footnote))
            }
            Text(title).font(Macaron.body(.footnote))
            Spacer(minLength: 0)
        }
        .foregroundStyle(theme.muted.color)
        .padding(.horizontal, Spacing.m)
        .frame(height: 44)
        .contentShape(.rect)
        .onTapGesture(perform: perform)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(title))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { perform() }
    }

    /// "Close the other six": the count spelled, as a person says it.
    private var closeOthersTitle: String {
        let others = workspace.tabs.count - 1
        let spelled = NumberFormatter.localizedString(from: NSNumber(value: others), number: .spellOut)
        return others == 1 ? "Close the other one" : "Close the other \(spelled)"
    }

    /// Each in turn, as the tab bar's close does: one that will not save
    /// stays open, with its banner.
    private func closeOthers() {
        dismiss()
        Task { await workspace.closeOthers(than: workspace.activeTabID) }
    }
}

/// A tap on a tab opens it, and a tap on the tab already open asks for the
/// document menu (`DocumentMenu`), as a tap on the tool in hand asks for its
/// settings. One rule for every row of tabs, in either layout. It answers
/// which panel is out after the tap.
@MainActor func tabTapped(_ tab: Workspace.Tab, in workspace: Workspace, panel: NotebookID?) -> NotebookID? {
    guard tab.id == workspace.activeTabID else {
        workspace.activeTabID = tab.id
        return nil
    }
    return panel == tab.id ? nil : tab.id
}

extension View {
    /// The document menu, off this tab, while `panel` names it, and the
    /// share panel off the same tab once Share is chosen in it.
    func notebookPanel(
        of tab: Workspace.Tab, shownFor panel: Binding<NotebookID?>, onPageAction: @escaping (ChromePageAction) -> Void
    ) -> some View {
        modifier(NotebookPanel(tab: tab, panel: panel, onPageAction: onPageAction))
    }
}

/// What a tap on the open tab brings out of it: the document menu. Share and
/// Change template close it and open once it has gone, because a
/// presentation asked for while a popover is leaving is not shown.
private struct NotebookPanel: ViewModifier {
    let tab: Workspace.Tab
    @Binding var panel: NotebookID?
    let onPageAction: (ChromePageAction) -> Void

    @Environment(Workspace.self) private var workspace
    @State private var isSharing = false
    @State private var moveRequest: MoveRequest?
    /// What was chosen that opens when the menu has gone.
    @State private var next: DocumentMenu.Next?
    /// The menu was asked for by the menu bar, and opens on what it named.
    @State private var start: DocumentMenu.Start?

    func body(content: Content) -> some View {
        content
            .frostedPopover(isPresented: Binding { panel == tab.id } set: { if !$0 { panel = nil } }) {
                DocumentMenu(editor: tab.editor, name: tab.name, folder: LibraryMovePicker.name(of: LibraryPath.parent(of: tab.path)), start: start) { chosen in
                    next = chosen
                    panel = nil
                } close: {
                    panel = nil
                }
                .onDisappear {
                    defer {
                        next = nil
                        start = nil
                    }
                    switch next {
                    case .share: isSharing = true
                    case .template: onPageAction(.paper)
                    case .saveTemplate: onPageAction(.saveTemplate)
                    case .find: workspace.startFinding()
                    case .rename: workspace.renaming = tab.id
                    case .move: Task { moveRequest = await workspace.moveRequest(for: [tab.path]) }
                    case .whiteboard: Task { await workspace.askForWhiteboard(from: tab.id, at: tab.path, named: tab.name) }
                    case .cards: Task { await workspace.askForCards(from: tab.id, named: tab.name) }
                    case .calendars: workspace.ask(.calendars)
                    case .layers: workspace.ask(.layers)
                    case .lock: workspace.toggleLock(of: tab.id, named: tab.name)
                    case .lockNow: workspace.lockNow(tab.id)
                    case nil: break
                    }
                }
            }
            // A stand-in of its own, so the share panel is not a second
            // popover asked of the tab.
            .background {
                Color.clear.macaronPanelPopover(isPresented: $isSharing) {
                    ExportSheet(editor: tab.editor, name: tab.name, anchor: canvas)
                }
            }
            .movePicker($moveRequest)
            .modifier(PrintsPage(editor: tab.editor, name: tab.name, anchor: canvas))
            .onChange(of: workspace.menuAsk) { _, ask in
                guard tab.id == workspace.activeTabID, panel == nil else { return }
                switch ask?.what {
                case .goToPage, .sideTabs, .tags:
                    start = switch ask?.what {
                    case .goToPage: .goTo
                    case .tags: .tags
                    default: .sideTabs
                    }
                    panel = tab.id
                case .share: isSharing = true
                default: break
                }
            }
            .task {
                // `-TNPagesPanel` and `-TNSheet export`: the open tab's panel
                // or its share panel out, for a screenshot. Late, as the
                // tray's is, so the popover has a tab to hang off.
                guard tab.id == workspace.activeTabID else { return }
                let scene = LaunchScene.current
                guard scene.pagesPanel || scene.sheet == .export || scene.organize?.menu != nil else { return }
                try? await Task.sleep(for: .seconds(scene.organize == nil ? 1 : 3))
                start = scene.organize?.menu
                if scene.sheet == .export { isSharing = true } else { panel = tab.id }
            }
    }

    /// iPad print has no unanchored presentation; the canvas is what is under
    /// the panel.
    private func canvas() -> (rect: CGRect, view: UIView)? { tab.editor.canvasHost.viewIfLoaded.map { ($0.bounds, $0) } }
}

/// The strip: every open notebook as a tab in a thin capsule under the top
/// row, each with its close, scrolling sideways when they outrun it, and the
/// way to open another at its end.
struct TabStrip: View {
    let onPageAction: (ChromePageAction) -> Void

    @Environment(Workspace.self) private var workspace
    /// The tab whose panel is out.
    @State private var panel: NotebookID?

    @Environment(\.glassMetrics) private var metrics

    var body: some View {
        GlassCapsule {
            ScrollViewReader { reader in
                ScrollView(.horizontal) {
                    HStack(spacing: MacaronGlass.gap) {
                        ForEach(workspace.tabs) { tab in
                            GlassSegment(
                                title: tab.name,
                                isChosen: tab.id == workspace.activeTabID,
                                onClose: { Task { await workspace.close(tabID: tab.id) } }
                            ) {
                                panel = tabTapped(tab, in: workspace, panel: panel)
                            }
                            .tabHold(tab)
                            .notebookPanel(of: tab, shownFor: $panel, onPageAction: onPageAction)
                            .id(tab.id)
                        }
                    }
                    // Room for the thumb's ring and shadow inside the clip,
                    // which is the control's capsule, concentric with the
                    // strip's: clipped at the tab's own height, the thumb's
                    // edge was cut off top and bottom.
                    .padding((metrics.control - metrics.tab) / 2)
                }
                .scrollIndicators(.hidden)
                .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
                .frame(height: metrics.control)
                .frame(maxWidth: .infinity, alignment: .leading)
                .clipShape(Capsule())
                .onAppear { reader.scrollTo(workspace.activeTabID) }
                .onChange(of: workspace.activeTabID) { _, id in
                    withAnimation(MacaronCurve.settle) { reader.scrollTo(id) }
                }
            }
            GlassButton(name: "Open from Home", icon: .plus) { workspace.showLibrary() }
        }
        .tabRow()
    }
}
