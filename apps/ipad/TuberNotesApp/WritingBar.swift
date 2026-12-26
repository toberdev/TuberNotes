import SwiftUI
import TNEditor
import TNModel
import UIKit

/// What a run of the chrome is made of: its place's controls, in the order
/// the person put them, with a divider wherever two neighbours are of
/// different kinds. Every capsule of the chrome is drawn from one, so a
/// toolbar laid out another way is another row and not another view.
enum BarEntry: Equatable {
    case item(ChromeItem)
    case divider

    /// `items`, divided where their kinds change: one stands between two
    /// neighbours of different families, so the bar is divided wherever a
    /// person puts them (`Docs/Contract.md`, *The chrome is the person's to
    /// arrange*).
    static func run(_ items: [ChromeItem]) -> [BarEntry] {
        var entries: [BarEntry] = []
        for (index, item) in items.enumerated() {
            if index > 0, items[index - 1].family != item.family { entries.append(.divider) }
            entries.append(.item(item))
        }
        return entries
    }

    /// Each entry with a key of its own: a control's name, or for a
    /// divider the name of the control before it, which is never a divider.
    static func keyed(_ row: [BarEntry]) -> [Keyed] {
        var last = ""
        return row.map { entry in
            switch entry {
            case .item(let item):
                last = item.rawValue
                return Keyed(id: item.rawValue, entry: entry)
            case .divider:
                return Keyed(id: "after " + last, entry: entry)
            }
        }
    }

    struct Keyed: Identifiable {
        let id: String
        let entry: BarEntry
    }
}

extension ChromeItem {
    /// The tool it hands you, for one of the tools.
    var tool: BarTool? {
        switch self {
        case .pen: .pen
        case .bucket: .bucket
        case .tape: .tape
        case .highlighter: .kind(.ink(.highlighter))
        case .eraser: .kind(.eraser)
        case .lasso: .lasso
        case .text: .kind(.text)
        case .home, .pages, .undo, .redo, .ask, .addPage, .more, .laser, .ruler, .zoomWindow, .insert, .widths, .colours: nil
        }
    }
}

/// A tool the toolbar can hand you: one of the palette's kinds, the lasso,
/// which the palette keeps only its shape for, paint bucket by itself, tape,
/// or the pen, which is whichever of its kinds is in hand or was last, and paint
/// bucket too while that has no button of its own.
enum BarTool: Equatable {
    case kind(ToolPalette.Kind)
    case lasso
    case bucket
    case tape
    case pen

    func isHeld(by tool: EditorTool) -> Bool {
        switch self {
        case .kind(let kind): tool.kind == kind
        case .bucket: tool.isBucket
        case .tape: tool.isTape
        case .lasso: if case .lasso = tool { true } else { false }
        case .pen: tool.isPen
        }
    }

    /// Whether this cap is the one a tool of `kind` is taken up from: the pen
    /// for each of its kinds.
    func stands(for kind: ToolPalette.Kind) -> Bool {
        switch self {
        case .pen: if case .ink(let ink) = kind { ink.isPen } else { false }
        case .kind(let own): own == kind
        case .bucket, .tape, .lasso: false
        }
    }
}

extension EditorTool {
    /// One glyph for the eraser in every mode: the mode is chosen in its
    /// menu, and said by `value`. The text tool is a glyph like every other
    /// tool, never the letters it types.
    var symbol: Icon {
        switch self {
        case .ink(.fountain, _): .fountainPen
        case .ink(.ball, _): .ballPen
        case .ink(.brush, _): .brushPen
        case .ink(.highlighter, _): .highlighter
        case .bucket: .paintBucket
        case .tape: .tape
        case .erase: .eraser
        case .text: .text
        case .lasso: .lasso
        }
    }

    var label: String {
        switch self {
        case .ink(.fountain, _): "Fountain pen"
        case .ink(.ball, _): "Ball pen"
        case .ink(.brush, _): "Brush pen"
        case .ink(.highlighter, _): "Highlighter"
        case .bucket: "Paint bucket"
        case .tape: "Tape"
        case .erase: "Eraser"
        case .text: "Text"
        case .lasso: "Lasso"
        }
    }

    /// What VoiceOver says after the label. Only the eraser has a state of
    /// its own to say.
    var value: String {
        switch self {
        case .erase(let eraser): eraser.mode.name
        case .ink, .bucket, .text, .lasso, .tape: ""
        }
    }
}

/// A tap on the tool already in hand: that tool's settings, asked for off
/// its cap. `anchor` is the cap's frame in `ChromeSpace`, which is where
/// whatever answers it presents.
struct ToolSettingsRequest: Equatable {
    let tool: EditorTool
    let anchor: CGRect
}

/// The coordinate space the editor's floating chrome is laid out in: the
/// editor's safe area. A slot, a drag and a settings anchor are all
/// measured in it.
enum ChromeSpace {
    static let name = "editor-chrome"
    static var space: NamedCoordinateSpace { .named(name) }
}

/// The toolbar: one run of glass drawn from a row of entries. Lying down
/// along the top or the bottom edge, standing up on a side; the contents and
/// their order are the same either way, and only the container turns. Bare,
/// the run lies on whatever glass is under it, as the Classic tool row lies
/// in its bar.
///
/// It is moved by its body, with `ChromeDrag`, by whoever places it.
struct WritingBar: View {
    enum Surface { case capsule, bare }

    let editor: EditorViewModel
    let row: [BarEntry]
    var surface: Surface = .capsule
    let vertical: Bool
    var isLifted = false
    /// How long the bar may be along its run. A run of colours that would
    /// take it past this scrolls instead, and where that isn't enough, as in a
    /// narrow window, the whole of the bar does.
    var room: CGFloat = .infinity
    /// The screen's edge the bar is on: a panel off it points back at it,
    /// out over the page, and never sideways over the rest of the bar.
    var awayFromEdge: Edge = .top
    /// Insert's menu, in its groups.
    let insert: InsertChoices
    let onPageAction: (ChromePageAction) -> Void
    let requestSettings: (ToolSettingsRequest) -> Void

    @Environment(Workspace.self) private var workspace
    @Environment(\.macaron) private var theme
    @Environment(\.glassMetrics) private var metrics
    @Environment(\.chromeArranging) private var arranging
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Which of the three widths has its size out, off it.
    @State private var sizing: ToolWidth?
    /// The color menu is out, off its button.
    @State private var isChoosing = false
    /// Where the held tool's wash, the held width's and the held colour's
    /// ring travel from one control to the next.
    @Namespace private var held

    /// The fewest colors a run shows when the bar is short of room, before it
    /// scrolls. With room it shows all of them.
    static let fewestSwatches = 3

    /// How long a bar drawn from `row` is along its run with `shown` colours
    /// in view: every cell, the gaps between them, and the glass at its ends.
    /// Room is kept for a color in hand that is not one of them, so that the bar
    /// has its place whatever is in hand, unless there is known to be none.
    static func length(of row: [BarEntry], showing shown: Int, hasLoose: Bool = true, metrics: GlassMetrics) -> CGFloat {
        var cells = 0
        var total: CGFloat = 0
        for entry in row {
            switch entry {
            case .divider:
                cells += 1
                total += MacaronGlass.divider.width + 2 * MacaronGlass.dividerMargin
            case .item(.widths):
                cells += ToolWidth.allCases.count
                total += CGFloat(ToolWidth.allCases.count) * metrics.control
            case .item(.colours):
                // The run, as one cell, and the menu's button; between them a
                // divider and the color in hand.
                cells += 2
                total += CGFloat(shown) * metrics.swatchCap + metrics.control
                if hasLoose {
                    cells += 2
                    total += metrics.swatchCap + MacaronGlass.divider.width + 2 * MacaronGlass.dividerMargin
                }
            case .item:
                cells += 1
                total += metrics.control
            }
        }
        return total + MacaronGlass.gap * CGFloat(max(cells - 1, 0)) + 2 * metrics.inset
    }

    /// How long a run drawn bare, with no glass at its ends, is.
    static func bareLength(of row: [BarEntry], colours: Int = ColorBook.mostOnToolbar, metrics: GlassMetrics) -> CGFloat {
        row.isEmpty ? 0 : length(of: row, showing: colours, metrics: metrics) - 2 * metrics.inset
    }

    /// How many of `colours` the run shows: all of them, and fewer while the
    /// bar would run past `room`, down to three.
    static func shownSwatches(in row: [BarEntry], colours: Int, hasLoose: Bool = true, room: CGFloat, metrics: GlassMetrics) -> Int {
        var shown = colours
        while shown > min(colours, fewestSwatches), length(of: row, showing: shown, hasLoose: hasLoose, metrics: metrics) > room {
            shown -= 1
        }
        return shown
    }

    /// How long a bar drawn from `row` is with the run of `colours` in `room`.
    static func length(of row: [BarEntry], colours: Int, hasLoose: Bool = true, room: CGFloat, metrics: GlassMetrics) -> CGFloat {
        let shown = shownSwatches(in: row, colours: colours, hasLoose: hasLoose, room: room, metrics: metrics)
        return length(of: row, showing: shown, hasLoose: hasLoose, metrics: metrics)
    }

    var body: some View {
        Group {
            switch surface {
            case .capsule:
                GlassCapsule(vertical: vertical, isLifted: isLifted) {
                    if isTooLong { scrollingRun } else { run }
                }
            case .bare:
                HStack(spacing: MacaronGlass.gap) { run }
            }
        }
        // The colours go as a tool with none is taken and come back with
        // one, at a control's pace: tools are taken all day.
        .animation(MacaronCurve.motion(MacaronCurve.control, reduced: reduceMotion), value: showsColours)
        .animation(MacaronCurve.motion(MacaronCurve.control, reduced: reduceMotion), value: editor.tool.isTape)
        .animation(MacaronCurve.motion(MacaronCurve.control, reduced: reduceMotion), value: editor.isLaserOn)
        .animation(MacaronCurve.motion(MacaronCurve.control, reduced: reduceMotion), value: editor.looseColor)
        // A Pencil gesture bound to the colors opens their menu, and a second
        // closes it. A tool's settings are its cap's to answer.
        .onChange(of: editor.panelRequest) { _, request in
            if request?.panel == .colors, holdsColors { toggleColors() }
        }
        // Asked for from a color on the bar, and not from the menu.
        .onChange(of: colorMenu.isChoosing) { _, isOn in
            if isOn, colorMenu.menusUp == 0, holdsColors, editor.tool.color != nil { isChoosing = true }
        }
        .onChange(of: colorMenu.wanted) { _, wanted in
            guard wanted == editor.session, holdsColors else { return }
            colorMenu.wanted = nil
            Task {
                // The bars are on their way back, and a popover hangs off one
                // that is there.
                try? await Task.sleep(for: .milliseconds(300))
                if editor.tool.color != nil { isChoosing = true }
            }
        }
        .task {
            // A screenshot of a bubble needs no hands to get to it. Late,
            // because a popover asked for before the bar is on screen is not
            // shown.
            if let shot = LaunchScene.current.widths {
                shot.take(editor)
                try? await Task.sleep(for: .seconds(1))
                sizing = editor.heldWidth ?? .medium
            }
            guard holdsColors, LaunchScene.current.tray || LaunchScene.current.addColour else { return }
            try? await Task.sleep(for: .seconds(1))
            if LaunchScene.current.addColour, let palette = colorMenu.book.palettes.first { colorMenu.make(.add(palette.id), from: .cobaltBlue) }
            isChoosing = true
        }
    }

    /// Longer than its room, whatever tool is in hand: the bar doesn't turn
    /// from one that scrolls into one that doesn't as a tool is taken.
    private var isTooLong: Bool {
        Self.length(of: row, colours: Self.colours(editor), room: room, metrics: metrics) > room
    }

    /// How many colors the bar has for what is in hand, or had for the tool
    /// before one with none.
    static func colours(_ editor: EditorViewModel) -> Int {
        editor.isLaserOn ? EditorViewModel.laserColors.count : editor.colors.toolbar.count
    }

    /// The control of the tool in hand.
    private var heldKey: String? {
        BarEntry.keyed(shown).first {
            guard case .item(let item) = $0.entry else { return false }
            return editor.isLaserOn ? item == .laser : item.tool?.isHeld(by: editor.tool) == true
        }?.id
    }

    /// The run in the room there is, which starts with the tool in hand in
    /// sight and goes to it when it is taken from somewhere else.
    private var scrollingRun: some View {
        let axis = vertical ? Axis.Set.vertical : .horizontal
        let length = room - 2 * metrics.inset
        return ScrollViewReader { reader in
            ScrollView(axis) {
                if vertical {
                    VStack(spacing: MacaronGlass.gap) { run }
                } else {
                    HStack(spacing: MacaronGlass.gap) { run }
                }
            }
            .scrollIndicators(.hidden)
            .frame(width: vertical ? metrics.control : length, height: vertical ? length : metrics.control)
            .onAppear { if let heldKey { reader.scrollTo(heldKey) } }
            .onChange(of: room) { if let heldKey { reader.scrollTo(heldKey) } }
            .onChange(of: heldKey) { _, key in
                guard let key else { return }
                withAnimation(MacaronCurve.motion(MacaronCurve.settle, reduced: reduceMotion)) { reader.scrollTo(key) }
            }
        }
    }

    /// Whether the colours are on the bar: while the tool in hand has a
    /// colour, and always in the edit mode, where they are carried.
    private var showsColours: Bool { arranging != nil || editor.isLaserOn || editor.tool.color != nil }

    /// The row as drawn: without the colours while the tool in hand has
    /// none, as the eraser hasn't, and without the widths
    /// for tape and the laser, whose neighbors on the bar are their three
    /// colors; divided again (`Docs/Design/Feel.md`, *Color and depth*: hide what can't act).
    private var shown: [BarEntry] {
        let hidden: Set<ChromeItem> = arranging != nil ? [] : !showsColours ? [.colours] : editor.isLaserOn || editor.tool.isTape ? [.widths] : []
        guard row.contains(where: { if case .item(let item) = $0 { hidden.contains(item) } else { false } }) else { return row }
        return BarEntry.run(row.compactMap { entry in
            if case .item(let item) = entry, !hidden.contains(item) { item } else { nil }
        })
    }

    /// Each entry by what it is, so an entry leaving takes its own view
    /// with it: a control by its name, a divider by what it follows.
    private var run: some View {
        ForEach(BarEntry.keyed(shown)) { keyed in
            self.entry(keyed.entry)
        }
    }

    @ViewBuilder private func entry(_ entry: BarEntry) -> some View {
        switch entry {
        case .divider:
            GlassDivider(vertical: vertical)
        case .item(let item):
            control(item).arrangeable(item)
        }
    }

    /// One control, as one view: the widths and the colours are a run of
    /// their own, carried and measured whole.
    @ViewBuilder private func control(_ item: ChromeItem) -> some View {
        switch item {
        case .pen, .bucket, .highlighter, .tape, .eraser, .lasso, .text:
            if let tool = item.tool {
                ToolCap(editor: editor, tool: tool, requestSettings: requestSettings)
                    .glassHeldRun("tool", in: held)
            }
        case .laser:
            GlassButton(name: "Laser", icon: .laser, isHeld: editor.isLaserOn) { editor.setLaser(on: !editor.isLaserOn) }
                .glassHeldRun("tool", in: held)
        case .ruler:
            GlassButton(name: "Ruler", icon: .ruler, isHeld: editor.isRulerOut) { editor.setRuler(out: !editor.isRulerOut) }
        case .zoomWindow:
            GlassButton(name: "Zoom window", icon: .zoomWindow, isHeld: editor.showsZoomWindow, isEnabled: editor.canShowZoomWindow) {
                editor.setZoomWindow(out: !editor.isZoomWindowOut)
            }
        case .insert:
            InsertMenu(editor: editor, choices: insert)
        case .widths:
            along { widths }.glassHeldRun("width", in: held)
        case .colours:
            if editor.isLaserOn {
                along { LaserSwatches(editor: editor, vertical: vertical) }.glassHeldRun("colour", in: held)
            } else {
                along {
                    colors.glassHeldRun("colour", in: held)
                    colorsButton
                }
            }
        case .home:
            GlassButton(name: "Home", icon: .home) { workspace.showLibrary() }
        case .pages:
            GlassButton(name: editor.isWhiteboard ? "Boards" : "Pages", icon: .pages, isHeld: workspace.isPagesOpen) {
                workspace.isPagesOpen.toggle()
            }
        case .undo:
            GlassButton(name: "Undo", icon: .undo, isEnabled: editor.canUndo) { editor.undo() }
        case .redo:
            GlassButton(name: "Redo", icon: .redo, isEnabled: editor.canRedo) { editor.redo() }
        case .ask:
            GlassButton(name: "Ask", icon: .ask, isHeld: workspace.isAskOpen) {
                workspace.isAskOpen.toggle()
            }
        case .addPage:
            AddPageButton(editor: editor, onPageAction: onPageAction)
        case .more:
            MoreMenu(editor: editor, onPageAction: onPageAction)
        }
    }

    /// Along the run: a row lying down, a column standing up, the run's own
    /// gap between.
    @ViewBuilder private func along<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        if vertical {
            VStack(spacing: MacaronGlass.gap) { content() }
        } else {
            HStack(spacing: MacaronGlass.gap) { content() }
        }
    }

    // MARK: Widths

    /// The tool whose widths the run shows: the one in hand when it takes
    /// one, and otherwise the pen held last, dimmed, so the run keeps its
    /// shape whatever is in hand.
    private var widthsOf: EditorTool {
        editor.tool.takesWidth ? editor.tool : editor.penTool
    }

    /// The three widths in the run, each drawn at its size, the one in hand
    /// held on segment gray, since the accent's wash is the tool's: one tap
    /// to take one. A tap on the one in hand, so a double tap
    /// on any, opens that width's size off it, and the size set there is
    /// that width's from then on (the maintainer, 18 December 2026: "you
    /// should be able to customize it from here, like double tap it"). The
    /// tools' menus hold no size.
    private var widths: some View {
        let shown = widthsOf
        let held = editor.heldWidth
        return ForEach(ToolWidth.allCases, id: \.self) { width in
            GlassControl(
                name: width.name(editor.palette.widths, for: shown),
                isHeld: editor.tool.takesWidth && width == held,
                held: .choice,
                isEnabled: editor.tool.takesWidth,
                vertical: vertical
            ) {
                // Read again at the tap, as `take` is.
                guard editor.tool.takesWidth else { return }
                if width == editor.heldWidth {
                    sizing = width
                } else {
                    take(width)
                }
            } label: {
                WidthMark(tool: shown, width: width, widths: editor.palette.widths)
            }
            .accessibilityAction(named: "Change size") {
                guard editor.tool.takesWidth else { return }
                take(width)
                sizing = width
            }
            .macaronBubble(isPresented: Binding { sizing == width } set: { if !$0 { sizing = nil } }, arrowEdge: awayFromEdge) {
                WidthSizeSlider(editor: editor, width: width)
            }
        }
    }

    /// Read again at the tap, not trusted from the last body pass: two
    /// fingers can land a width and a tool in one turn, and the editor traps
    /// on a width the tool in hand cannot take.
    private func take(_ width: ToolWidth) {
        guard editor.tool.takesWidth else { return }
        editor.setWidth(width)
    }

    // MARK: Colors

    private var colorMenu: ColorMenu { workspace.colorMenu }

    /// Whether the colors are on this bar, and not on the other of two.
    private var holdsColors: Bool { row.contains(.item(.colours)) }

    /// The toolbar's colors, the same ones for every tool, each as the tool in
    /// hand shows it: a row when the bar lies down and a column when it stands
    /// up. More than the bar has room for scroll along it. A tap takes one, and
    /// on the one in hand opens the menu; held and moved, one is carried along
    /// the bar, or off it.
    ///
    /// A color in hand that is not among them has a place of its own after
    /// them, until another is taken.
    private var colors: some View {
        let run = editor.barColors
        return along {
            let shown = colorMenu.shown(at: .toolbar, run)
            SwatchScroller(
                vertical: vertical, count: shown.count,
                shown: Self.shownSwatches(in: row, colours: shown.count, hasLoose: editor.looseColor != nil, room: room, metrics: metrics), cell: metrics.swatchCap
            ) {
                ForEach(shown, id: \.self) { color in
                    if let color { swatch(color, at: .toolbar) } else { slot }
                }
            } ground: {
                if !editor.tool.isTape { ground(.toolbar) }
            }
            if let loose = editor.looseColor {
                along { looseSwatch(loose) }.transition(.opacity)
            }
        }
        .gesture(
            ColorLift(
                menu: colorMenu, use: .hand, editor: editor, theme: theme, reducesMotion: reduceMotion,
                isMine: { canLift && ($0 == .toolbar || $0 == .loose) }, take: take, edit: edit
            )
        )
        .background { ColorCover(floor: colorMenu.floor) }
    }

    /// Not while the bar is being arranged, whose controls are carried whole.
    private var canLift: Bool { arranging == nil && editor.tool.color != nil && !editor.tool.isTape }

    @ViewBuilder private func looseSwatch(_ color: ToolColor) -> some View {
        GlassDivider(vertical: vertical)
        Group {
            if colorMenu.carried?.from == .loose { slot } else { swatch(color, at: .loose) }
        }
        .background { ground(.loose) }
    }

    private var slot: some View {
        CarrySlot(width: metrics.swatch, height: metrics.swatch, radius: metrics.swatch / 2)
            .frame(width: vertical ? metrics.control : metrics.swatchCap, height: vertical ? metrics.swatchCap : metrics.control)
            .transition(.opacity)
    }

    /// A color let go a little above or below the bar is still let go on it.
    private func ground(_ site: ColorMenu.Site) -> some View {
        ColorGround(site: site, floor: colorMenu.floor, shape: vertical ? .column : .row, reach: UIEdgeInsets(top: -20, left: -20, bottom: -20, right: -20))
    }

    private func swatch(_ color: ToolColor, at site: ColorMenu.Site) -> some View {
        let isHeld = color == editor.tool.color
        return GlassControl(
            name: TapeLayer.papers.first { editor.tool.isTape && $0.color == color.rgba }?.name ?? color.spoken,
            isEnabled: editor.tool.color != nil,
            length: metrics.swatchCap,
            vertical: vertical
        ) {
            if !colorMenu.isPressing { take(color) }
        } label: {
            GlassSwatch(colour: editor.shows(color).rgba, isHeld: isHeld)
        }
        .opacity(colorMenu.isLanding(color, at: site) ? 0 : 1)
        .transition(.asymmetric(insertion: .identity, removal: .opacity))
        .accessibilityAddTraits(isHeld ? .isSelected : [])
        .modifier(ColorActions(color: color, site: site, menu: colorMenu, isHighlighting: editor.tool.isHighlighter, edit: edit, isOffered: !editor.tool.isTape))
    }

    /// Read again at the tap, as a width is.
    private func take(_ color: ToolColor) {
        guard let inHand = editor.tool.color else { return }
        if inHand == color { toggleColors() } else { editor.setColor(color) }
    }

    private func edit(_ color: ToolColor, at site: ColorMenu.Site) {
        guard let place = site.place else { return }
        colorMenu.make(editor.tool.isHighlighter ? .highlight(color) : .edit(color, place), from: color)
        isChoosing = true
    }

    /// The way to every other color.
    private var colorsButton: some View {
        GlassControl(name: "Colors", isHeld: isChoosing, held: .choice, isEnabled: editor.tool.color != nil, vertical: vertical) {
            toggleColors()
        } label: {
            IconView(.palette).font(metrics.icon)
        }
        .frostedPopover(isPresented: $isChoosing, arrowEdge: awayFromEdge) {
            ColorPanel(editor: editor, use: .hand) { isChoosing = false }
        }
    }

    /// Read again at the tap: a menu over a tool with no color would offer
    /// colors nothing takes.
    private func toggleColors() {
        guard !isChoosing else { return isChoosing = false }
        if editor.tool.color != nil { isChoosing = true }
    }
}

/// Add page, out of its button: the popover of papers, whose last row is
/// the full panel.
struct AddPageButton: View {
    let editor: EditorViewModel
    let onPageAction: (ChromePageAction) -> Void

    @Environment(Workspace.self) private var workspace
    @State private var isAddingPage = false

    var body: some View {
        GlassButton(name: "Add page", icon: .plus, isHeld: isAddingPage) { isAddingPage = true }
            .addPagePopover(isPresented: $isAddingPage, editor: editor) { onPageAction(.addPage) }
            .task {
                // `-TNSheet addPagePopover`, in Classic: out of this button.
                // The top row's opens out of Insert. Late, as the colour
                // tray's is: a popover asked for in the first pass is not
                // shown.
                guard LaunchScene.current.sheet == .addPagePopover, workspace.editorChrome.layout == .classic else { return }
                try? await Task.sleep(for: .seconds(1))
                isAddingPage = true
            }
    }
}

/// What else is done to the page, in a menu: its template, and moving it to
/// the trash; then arranging the chrome, which is the menu's way into the edit mode.
struct MoreMenu: View {
    let editor: EditorViewModel
    let onPageAction: (ChromePageAction) -> Void

    @Environment(Workspace.self) private var workspace
    @Environment(\.macaron) private var theme
    @Environment(\.glassMetrics) private var metrics

    var body: some View {
        Menu {
            if !editor.isWhiteboard { Section {
                Button("Change template", icon: .template) { onPageAction(.paper) }
                Button("Move to Trash", icon: .trash, role: .destructive) { onPageAction(.trashPage) }
                    .disabled(!editor.canTrashPages)
            } }
            Section {
                CustomizeChromeButton()
            }
        } label: {
            IconView(.more)
                .font(metrics.icon)
                .foregroundStyle(theme.text.color)
                .frame(width: metrics.control, height: metrics.control)
                .contentShape(.rect)
        }
        .menuOrder(.fixed)
        .accessibilityLabel("More")
    }
}

/// The run of swatches, `shown` of them long, so the bar stays the length it has
/// room for; past that it scrolls along the bar. It is one view either way: one
/// more color is not a run made anew.
private struct SwatchScroller<Content: View, Ground: View>: View {
    let vertical: Bool
    let count: Int
    let shown: Int
    let cell: CGFloat
    @ViewBuilder var content: () -> Content
    /// Behind them all, going by with them.
    @ViewBuilder var ground: () -> Ground

    var body: some View {
        ScrollView(vertical ? .vertical : .horizontal) { stack.background { ground() } }
            .scrollIndicators(.hidden)
            .scrollDisabled(count <= shown)
            .frame(
                width: vertical ? nil : CGFloat(shown) * cell,
                height: vertical ? CGFloat(shown) * cell : nil
            )
    }

    @ViewBuilder private var stack: some View {
        if vertical {
            VStack(spacing: 0) { content() }
        } else {
            HStack(spacing: 0) { content() }
        }
    }
}

/// One of the three widths as the tool draws it: a pen's as a short line as
/// thick as the pen at the page's real size, and an eraser's as the
/// ring it rubs out with. Real sizes run from a hairline to a highlighter
/// many times a glyph's height, so past a few points a size is drawn
/// smaller in proportion, still in order.
struct WidthMark: View {
    let tool: EditorTool
    let width: ToolWidth
    /// The sizes the three stand for, which are the person's.
    let widths: ToolWidths

    @Environment(\.macaron) private var theme
    @Environment(\.glassMetrics) private var metrics

    var body: some View {
        switch tool {
        case .ink(let kind, _):
            let millimetres = Double(widths.micrometres(width, for: kind)) / 1000
            let line = Self.drawn(Self.screenPoints(millimetres: millimetres))
            WidthLine(look: widths.line(width, for: kind), thickness: line)
                .frame(width: metrics.wash * 0.55, height: line)
                .opacity(kind == .highlighter ? 0.55 : 1)
        case .erase:
            // Every eraser has a size, the stroke eraser's included: the
            // range's least is a small ring, its most fills the wash, and
            // the sizes between go by their square roots, in order.
            let range = WidthRun.eraser.range
            let along = (widths.diameter(width).squareRoot() - range.lowerBound.squareRoot())
                / (range.upperBound.squareRoot() - range.lowerBound.squareRoot())
            let across = 10 + CGFloat(along) * (metrics.wash - 18)
            Circle()
                .strokeBorder(lineWidth: 1.5)
                .frame(width: across, height: across)
        case .bucket, .lasso, .text, .tape:
            EmptyView()
        }
    }

    /// A pen's width on the screen at the page's real size: a millimetre is
    /// 72/25.4 page points, and a page point is `pageScale` screen points.
    private static func screenPoints(millimetres: Double) -> CGFloat {
        CGFloat(millimetres * 72 / 25.4) * ToolSettingsMetrics.pageScale
    }

    /// Up to four points as it is, then a third as fast, at least a point
    /// and at most a little less than the wash, so every one is seen and
    /// none fills its control.
    private static func drawn(_ points: CGFloat) -> CGFloat {
        let size = points <= 4 ? points : 4 + (points - 4) * 0.33
        return min(max(size, 1), 16)
    }
}

/// A width's line on its control, whole, in two dashes, or in as many dots as
/// there is room for: too short for the page's own dashes to be seen in it.
private struct WidthLine: Shape {
    let look: LineLook
    let thickness: CGFloat

    func path(in rect: CGRect) -> Path {
        let each: CGFloat, count: Int
        switch look {
        case .solid: (each, count) = (rect.width, 1)
        case .dashed: (each, count) = (rect.width * 0.4, 2)
        case .dotted:
            each = min(thickness, rect.width / 4)
            count = min(max(Int((rect.width + each) / (2 * each)), 3), 5)
        }
        let tall = look == .dotted ? each : rect.height, step = count > 1 ? (rect.width - each) / CGFloat(count - 1) : 0
        return Path { path in
            for part in 0..<count {
                let box = CGRect(x: rect.minX + CGFloat(part) * step, y: rect.midY - tall / 2, width: each, height: tall)
                path.addRoundedRect(in: box, cornerSize: CGSize(width: min(each, tall) / 2, height: min(each, tall) / 2))
            }
        }
    }
}

extension ToolWidth {
    /// What a width is called, on its control and to VoiceOver.
    var name: String {
        switch self {
        case .thin: "Thin"
        case .medium: "Medium"
        case .thick: "Thick"
        }
    }

    /// The same for the tool it is a width of, with its line where that is not
    /// a solid one.
    func name(_ widths: ToolWidths, for tool: EditorTool) -> String {
        guard case .ink(let kind, _) = tool, case let line = widths.line(self, for: kind), line != .solid else { return name }
        return "\(name), \(line.name.lowercased())"
    }
}

/// One tool on the bar. The one in hand sits on the accent's wash; a tap on
/// it asks for its settings, and a tap on any other takes it.
struct ToolCap: View {
    let editor: EditorViewModel
    let tool: BarTool
    let requestSettings: (ToolSettingsRequest) -> Void

    @Environment(Workspace.self) private var workspace
    @Environment(\.chromeArranging) private var arranging
    @State private var frame: CGRect = .zero

    /// Whether the pen's cap stands for paint bucket too, which it does until
    /// that is on the bars by itself.
    private var takesBucket: Bool {
        let layout = workspace.editorChrome.layout
        return tool == .pen && (arranging?.draft ?? workspace.arrangement[layout]).place(of: .bucket) == .tray
    }

    private var isHeld: Bool { !editor.isLaserOn && (tool.isHeld(by: editor.tool) || takesBucket && editor.tool.isBucket) }

    var body: some View {
        let shown = self.shown
        GlassButton(name: shown.label, icon: shown.symbol, isHeld: isHeld, action: tap)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: ChromeSpace.space) } action: { frame = $0 }
            .accessibilityValue(Text(shown.value))
            // A Pencil gesture bound to the tool's settings asks what a tap
            // on the cap in hand asks.
            .onChange(of: editor.panelRequest) { _, request in
                guard request?.panel == .toolSettings, isHeld else { return }
                askForSettings()
            }
            .task {
                // A screenshot of a tool's menu needs no taps to get to it.
                // Late, as the tray's is, so the popover has a cap to hang off.
                guard let shot = LaunchScene.current.toolSettings, tool.stands(for: shot.kind) else { return }
                shot.take(editor)
                try? await Task.sleep(for: .seconds(1))
                askForSettings()
            }
    }

    /// The tool the cap stands for: the one in hand when it is this one,
    /// otherwise the one a tap restores.
    private var shown: EditorTool {
        switch tool {
        case .kind(let kind): editor.tool(for: kind)
        case .lasso: editor.lassoTool
        case .bucket: editor.bucketTool
        case .tape: editor.tapeTool
        case .pen: takesBucket && editor.penIsBucket ? editor.bucketTool : editor.penTool
        }
    }

    /// The tool is read at the tap, not trusted from the last body pass.
    private func tap() {
        if isHeld {
            askForSettings()
            return
        }
        switch tool {
        case .kind(let kind): editor.select(kind)
        case .lasso: editor.selectLasso()
        case .bucket: editor.selectBucket()
        case .tape: editor.selectTape()
        case .pen: if takesBucket, editor.penIsBucket { editor.selectBucket() } else { editor.select(.ink(editor.lastPen)) }
        }
    }

    /// The one place a tool's settings are asked for, by a tap on the cap in
    /// hand or by the Pencil.
    private func askForSettings() {
        requestSettings(ToolSettingsRequest(tool: editor.tool, anchor: frame))
    }
}

/// A drag of floating chrome by its body, with a finger or a pointer and
/// never the Pencil, which only taps chrome. UIKit's pan, because SwiftUI's
/// drag cannot refuse a touch type.
///
/// The pan's own hysteresis is the few points a finger moves before a drag
/// begins, so a tap on a control under it still lands on lift; once the
/// drag begins, the pan cancels the touches the controls were tracking.
struct ChromeDrag: UIGestureRecognizerRepresentable {
    var changed: (_ translation: CGSize, _ velocity: CGSize) -> Void
    var ended: (_ translation: CGSize, _ velocity: CGSize) -> Void
    var cancelled: () -> Void

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.allowedTouchTypes = [UITouch.TouchType.direct, .indirectPointer].map { NSNumber(value: $0.rawValue) }
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        return pan
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    /// A drag that begins on a run that scrolls, such as a long run of
    /// colours, is the run's: it scrolls, and the bar stays where it is.
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            var view = touch.view
            while let current = view, current !== recognizer.view {
                if let scroll = current as? UIScrollView,
                   scroll.contentSize.width > scroll.bounds.width + 1 || scroll.contentSize.height > scroll.bounds.height + 1 {
                    return false
                }
                view = current.superview
            }
            return true
        }
    }

    func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
        let translation = context.converter.translation(in: ChromeSpace.space) ?? .zero
        let velocity = context.converter.velocity(in: ChromeSpace.space) ?? .zero
        let t = CGSize(width: translation.x, height: translation.y)
        let v = CGSize(width: velocity.x, height: velocity.y)
        switch pan.state {
        case .began, .changed: changed(t, v)
        case .ended: ended(t, v)
        case .cancelled, .failed: cancelled()
        default: break
        }
    }
}
