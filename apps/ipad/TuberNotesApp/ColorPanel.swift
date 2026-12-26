import PhotosUI
import SwiftUI
import TNEditor
import TNModel
import TNRender

/// A color in a grid or a run: a dot in a touch of its own.
struct ColorCell: View {
    nonisolated static let side: CGFloat = 44
    nonisolated static let dot: CGFloat = 28

    /// What a tap does while the toolbar's colors are chosen.
    enum Mark {
        /// It is on the toolbar.
        case check
        /// It comes off.
        case minus

        var icon: Icon {
            switch self {
            case .check: .check
            case .minus: .minus
            }
        }
    }

    let color: RGBA8
    let isHeld: Bool
    var mark: Mark?

    @Environment(\.macaron) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // Held, it draws in and leaves room for its ring, as on the toolbar.
        let dot = isHeld ? Self.dot - 6 : Self.dot
        Circle()
            .fill(color.color)
            .overlay { Circle().strokeBorder(theme.swatchRing, lineWidth: Macaron.line) }
            .frame(width: dot, height: dot)
            .overlay { if isHeld { Circle().strokeBorder(theme.ink.color, lineWidth: Macaron.heldRing).padding(-Spacing.xs) } }
            .overlay(alignment: .bottomTrailing) { if let mark { badge(mark).transition(.opacity) } }
            .frame(width: Self.side, height: Self.side)
            .contentShape(.rect)
            .animation(MacaronCurve.motion(MacaronCurve.control, reduced: reduceMotion), value: isHeld)
            .animation(MacaronCurve.motion(MacaronCurve.control, reduced: reduceMotion), value: mark)
    }

    private func badge(_ mark: Mark) -> some View {
        IconView(mark.icon)
            .font(MacaronGlass.smallGlyph)
            .foregroundStyle(theme.label(on: theme.ink).color)
            .frame(width: 16, height: 16)
            .background(theme.ink.color, in: .circle)
            .overlay { Circle().strokeBorder(theme.paper.color, lineWidth: Macaron.line).padding(-Macaron.line) }
            .offset(x: Spacing.xs, y: Spacing.xs)
    }
}

/// The place a color carried would take.
struct ColorSlot: View {
    var body: some View {
        CarrySlot(width: ColorCell.dot, height: ColorCell.dot, radius: ColorCell.dot / 2)
            .frame(width: ColorCell.side, height: ColorCell.side)
    }
}

/// Cells side by side, and row under row. A layout and not a grid of rows, so
/// that one going from a row to the next travels there.
struct ColorGrid: Layout {
    let columns: Int

    static func rows(_ count: Int, in columns: Int) -> Int { (count + columns - 1) / columns }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        CGSize(width: CGFloat(columns) * ColorCell.side, height: CGFloat(Self.rows(subviews.count, in: columns)) * ColorCell.side)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (n, view) in subviews.enumerated() {
            view.place(
                at: CGPoint(x: bounds.minX + CGFloat(n % columns) * ColorCell.side, y: bounds.minY + CGFloat(n / columns) * ColorCell.side),
                proposal: ProposedViewSize(width: ColorCell.side, height: ColorCell.side)
            )
        }
    }
}

/// The colors at one place, as buttons, with room made for one that is carried
/// over them.
struct ColorDots: View {
    let editor: EditorViewModel
    let use: ColorUse
    let menu: ColorMenu
    let site: ColorMenu.Site
    let colors: [ToolColor]
    let take: (ToolColor) -> Void
    let edit: (ToolColor, ColorMenu.Site) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// One of them, or the room made.
    private struct Shown: Identifiable {
        let color: ToolColor?
        var id: String { color?.rgba.hex ?? "room" }
    }

    var body: some View {
        ForEach(menu.shown(at: site, colors).map(Shown.init)) { shown in
            if let color = shown.color { dot(color) } else { ColorSlot().transition(.opacity) }
        }
    }

    private func dot(_ color: ToolColor) -> some View {
        // While the toolbar's are chosen, which are on it is what is shown, and
        // not which is in the hand.
        let isChoosing = menu.isChoosing && site.isInMenu
        let isOn = isChoosing ? menu.book.isOnToolbar(color) : use.holds(color, with: editor)
        let mark: ColorCell.Mark? = !isChoosing || !isOn ? nil : site == .strip ? .minus : .check
        return Button { if !menu.isPressing { take(color) } } label: {
            ColorCell(color: use.shows(color, with: editor), isHeld: isOn && !isChoosing, mark: mark)
        }
            .buttonStyle(PressGive())
            .opacity(menu.isLanding(color, at: site) ? 0 : 1)
            .transition(.asymmetric(insertion: .identity, removal: .opacity))
            .accessibilityLabel(Text(verbatim: color.spoken))
            .accessibilityAddTraits(isOn ? .isSelected : [])
            .accessibilityHint(!isChoosing ? "" : isOn ? "Takes it off the toolbar" : "Puts it on the toolbar")
            .modifier(ColorActions(color: color, site: site, menu: menu, isHighlighting: use.isHighlighting(editor), edit: edit))
    }
}

/// What a press and a drag on a color do, for VoiceOver and the keyboard.
struct ColorActions: ViewModifier {
    let color: ToolColor
    let site: ColorMenu.Site
    let menu: ColorMenu
    let isHighlighting: Bool
    let edit: (ToolColor, ColorMenu.Site) -> Void
    var isOffered = true

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.accessibilityActions {
            ForEach(isOffered ? ColorAction.spoken(for: color, at: site, in: menu, isHighlighting: isHighlighting) : [], id: \.title) { action in
                Button(action.title) {
                    withAnimation(MacaronCurve.motion(MacaronCurve.settle, reduced: reduceMotion)) { action.act(edit) }
                }
            }
        }
    }
}

extension EnvironmentValues {
    /// How many colors the color menu has side by side: nine, and fewer in a
    /// window too narrow for them.
    @Entry var colorColumns = ColorPanel.mostColumns
}

/// The color menu: a person's palettes, and in their place the maker of another
/// color (`Docs/Contract.md`, *The palettes are the person's, and every tool
/// draws from them*). One popover for both, which takes the height of the one
/// it shows.
struct ColorPanel: View {
    nonisolated static let mostColumns = 9
    private static let fewestColumns = 6

    /// As many as fit a window `width` wide, with the popover's margins.
    static func columns(in width: CGFloat) -> Int {
        guard width > 0 else { return mostColumns }
        return min(mostColumns, max(fewestColumns, Int((width - 2 * (padding + MacaronGlass.margin)) / ColorCell.side)))
    }

    let editor: EditorViewModel
    let use: ColorUse
    /// It stands in another menu's place, which this goes back to.
    var isInside = false
    let close: () -> Void

    @Environment(Workspace.self) private var workspace
    @Environment(\.colorColumns) private var columns
    @Environment(\.macaron) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var height: CGFloat?
    @State private var room = PopoverRoom()
    @State private var isPickingPhoto = false
    @State private var photo: PhotosPickerItem?
    @State private var shown = ScrollPosition(idType: ColorPalette.ID.self)

    static let padding = ToolSettingsMetrics.padding
    /// The tallest it gets before it scrolls.
    private static let tallest: CGFloat = 600
    /// What stands over the palettes, and over the maker, as they scroll.
    static let head = ColorCell.side + Spacing.s

    private var menu: ColorMenu { workspace.colorMenu }
    private var width: CGFloat { CGFloat(columns) * ColorCell.side + 2 * Self.padding }

    var body: some View {
        ZStack(alignment: .top) {
            if menu.making == nil {
                palettes.transition(.arrive(from: .leading, reduced: reduceMotion))
            } else {
                ColorMaker(editor: editor, use: use, menu: menu, columns: columns, back: back, pickFromPage: pickFromPage) {
                    grow(to: $0, making: true)
                }
                .frame(width: width)
                .transition(.arrive(from: .trailing, reduced: reduceMotion))
            }
        }
        .frame(width: width)
        .modifier(RidingHeight(height: height ?? 0, isKnown: height != nil) { room.make(CGSize(width: width, height: $0)) })
        .clipped()
        .geometryGroup()
        .background { PopoverRoomProbe(room: room) }
        .background { ColorCover(floor: menu.floor) }
        .animation(MacaronCurve.motion(MacaronCurve.arrive, reduced: reduceMotion), value: menu.notice)
        .onAppear { menu.cameUp() }
        .onDisappear { menu.wentAway() }
        .photosPicker(isPresented: $isPickingPhoto, selection: $photo, matching: .images)
        .onChange(of: photo) { _, item in
            guard let item else { return }
            photo = nil
            Task { await add(from: item) }
        }
    }

    private func grow(to next: CGFloat, making: Bool) {
        guard making == (menu.making != nil) else { return }
        withAnimation(height == nil || reduceMotion ? nil : MacaronCurve.pane) { height = min(next, Self.tallest) }
    }

    private func go(_ change: () -> Void) {
        withAnimation(MacaronCurve.motion(MacaronCurve.pane, reduced: reduceMotion), change)
    }

    private func back() { go { menu.stopMaking() } }

    // MARK: The palettes

    private var palettes: some View {
        VStack(spacing: 0) {
            header
                .padding(.horizontal, Self.padding)
                .padding(.top, Spacing.s)
                .frame(height: Self.head)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if use == .hand {
                        ToolbarSection(editor: editor, use: use, menu: menu, columns: min(columns, ColorBook.mostOnToolbar), take: take, edit: edit)
                        GroupDivider().padding(.vertical, Spacing.s)
                    }
                    ForEach(menu.book.palettes) { palette in
                        PaletteSection(editor: editor, use: use, menu: menu, palette: palette, columns: columns, take: take, edit: edit) { add(to: palette.id) }
                            .id(palette.id)
                            .transition(.opacity)
                    }
                    GroupDivider().padding(.vertical, Spacing.s)
                    NewPaletteRow(
                        empty: { withAnimation(settle) { add(to: menu.book.addPalette(named: "My palette").id) } },
                        fromPage: editor.pageColors.isEmpty ? nil : { add(named: "This page", editor.pageColors) },
                        fromPhoto: { isPickingPhoto = true }
                    )
                }
                .padding(.horizontal, Self.padding)
                .padding(.bottom, Spacing.s)
                .gesture(ColorLift(
                    menu: menu, use: use, editor: editor, theme: theme, reducesMotion: reduceMotion,
                    isMine: \.isInMenu, take: take, edit: edit
                ))
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { grow(to: $0 + Self.head, making: false) }
            }
            .scrollPosition($shown)
            .scrollBounceBehavior(.basedOnSize)
        }
        .frame(width: width)
        .frame(maxHeight: Self.tallest, alignment: .top)
    }

    private var settle: Animation { MacaronCurve.motion(MacaronCurve.settle, reduced: reduceMotion) }

    private var header: some View {
        HStack(spacing: 0) {
            if isInside { PanelButton(name: "Back", icon: .chevronLeft, action: close).padding(.leading, -Spacing.s) }
            Group {
                if let notice = menu.notice {
                    ColorNotice(menu: menu, notice: notice, isInMenu: true).id(notice.id)
                } else {
                    Text("Colors")
                        .font(Macaron.title(.body))
                        .foregroundStyle(theme.text.color)
                        .accessibilityAddTraits(.isHeader)
                }
            }
            .transition(.opacity)
            .padding(.leading, isInside ? 0 : Spacing.s)
            Spacer(minLength: 0)
            PanelButton(name: "Eyedropper", hint: "Takes a color from the page", icon: .eyedropper, action: pickFromPage)
            PanelButton(name: "Keep on the page", icon: .floatPane, isHeld: workspace.colorBox != nil) {
                if workspace.colorBox == nil {
                    workspace.keepColors(holding: use.current(with: editor), reduced: reduceMotion)
                    close()
                } else {
                    workspace.putColorsAway(reduced: reduceMotion)
                }
            }
        }
    }

    /// A color to go on with, or, while they are chosen, one for the toolbar.
    private func take(_ color: ToolColor) {
        guard !menu.isChoosing else { return withAnimation(settle) { menu.choose(color) } }
        use.take(color, with: editor)
        if use.closesOnTake { close() }
    }

    private func edit(_ color: ToolColor, at site: ColorMenu.Site) {
        guard let place = site.place else { return }
        go { menu.make(use.isHighlighting(editor) ? .highlight(color) : .edit(color, place), from: color) }
    }

    private func add(to palette: ColorPalette.ID) {
        go { menu.make(.add(palette), from: use.current(with: editor) ?? .cobaltBlue) }
    }

    // MARK: Another palette

    private func add(named name: String, _ colors: [ToolColor]) {
        guard !colors.isEmpty else { return }
        withAnimation(settle) {
            let made = menu.book.addPalette(named: name, colors)
            shown.scrollTo(id: made.id, anchor: .bottom)
        }
    }

    /// The few colors of a photo, and nothing else of it.
    private func add(from item: PhotosPickerItem) async {
        guard let data = try? await item.loadTransferable(type: Data.self) else { return menu.say("Can't read that photo") }
        let colors = await Task.detached(priority: .userInitiated) { ImageImport.colors(in: data, most: 6) }.value
        guard !colors.isEmpty else { return menu.say("Can't read that photo") }
        add(named: "From a photo", colors.map(ToolColor.init(rgba:)))
    }

    // MARK: The eyedropper

    private func pickFromPage() {
        let isOut = withAnimation(MacaronCurve.motion(MacaronCurve.arrive, reduced: reduceMotion)) {
            switch use {
            case .hand: menu.making == nil ? editor.beginColorPick() : menu.pickFromPage(with: editor)
            case .selection: editor.beginSelectionColorPick()
            case .text, .fill, .line:
                editor.beginColorPick { [weak editor, use] color in
                    guard let editor, let color else { return }
                    use.take(color, with: editor)
                }
            }
        }
        if isOut { close() }
    }
}

/// A glyph in a touch of its own, at a panel's head.
struct PanelButton: View {
    let name: String
    var hint = ""
    let icon: Icon
    var isHeld = false
    let action: () -> Void

    @Environment(\.macaron) private var theme

    var body: some View {
        Button(action: action) {
            IconView(icon)
                .font(Macaron.body(.body))
                .foregroundStyle((isHeld ? theme.heldGlyph : theme.text).color)
                .frame(width: ColorCell.side, height: ColorCell.side)
                .contentShape(.rect)
        }
        .buttonStyle(PressGive())
        .accessibilityLabel(name)
        .accessibilityHint(hint)
        .accessibilityAddTraits(isHeld ? .isSelected : [])
    }
}

/// The toolbar's colors at the menu's head, and choosing them: then a tap on one
/// here takes it off, one in a palette goes where it was, and each place that is
/// left is a ring.
private struct ToolbarSection: View {
    let editor: EditorViewModel
    let use: ColorUse
    let menu: ColorMenu
    let columns: Int
    let take: (ToolColor) -> Void
    let edit: (ToolColor, ColorMenu.Site) -> Void

    @Environment(\.macaron) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let colors = menu.book.toolbar.map(\.color)
        let free = menu.isChoosing ? max(0, ColorBook.mostOnToolbar - menu.shown(at: .strip, colors).count) : 0
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Spacing.s) {
                Text(menu.isChoosing ? "Tap colors to add or remove them" : "On the toolbar")
                    .font(Macaron.body(.subheadline))
                    .foregroundStyle(theme.muted.color)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .contentTransition(.opacity)
                Spacer(minLength: 0)
                PanelWord(menu.isChoosing ? "Done" : "Choose colors") {
                    withAnimation(MacaronCurve.motion(MacaronCurve.settle, reduced: reduceMotion)) {
                        if menu.isChoosing { menu.stopChoosing() } else { menu.chooseForToolbar() }
                    }
                }
            }
            .padding(.horizontal, Spacing.s)
            ColorGrid(columns: columns) {
                ColorDots(editor: editor, use: use, menu: menu, site: .strip, colors: colors, take: take, edit: edit)
                ForEach(0..<free, id: \.self) { _ in
                    Circle()
                        .strokeBorder(theme.edge, lineWidth: Macaron.line)
                        .frame(width: ColorCell.dot, height: ColorCell.dot)
                        .frame(width: ColorCell.side, height: ColorCell.side)
                        .accessibilityHidden(true)
                        .transition(.opacity)
                }
            }
            .background { ColorGround(site: .strip, floor: menu.floor, shape: .grid(columns)) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("On the toolbar")
    }
}

/// A palette: its name, which is typed over where it is, and its colors.
private struct PaletteSection: View {
    let editor: EditorViewModel
    let use: ColorUse
    let menu: ColorMenu
    let palette: ColorPalette
    let columns: Int
    let take: (ToolColor) -> Void
    let edit: (ToolColor, ColorMenu.Site) -> Void
    let add: () -> Void

    @Environment(\.macaron) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var name = ""
    @FocusState private var isNaming: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            title
            ColorGrid(columns: columns) {
                ColorDots(editor: editor, use: use, menu: menu, site: .menu(palette.id), colors: palette.colors.map(\.color), take: take, edit: edit)
                AddDot(name: "Add a color to \(palette.name)", action: add)
            }
            .background { ColorGround(site: .menu(palette.id), floor: menu.floor, shape: .grid(columns), reach: Self.reach) }
        }
        .padding(.bottom, Spacing.xs)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(palette.name)
    }

    /// The name's row is the palette's too, to let a color go on.
    private static let reach = UIEdgeInsets(top: -ColorCell.side, left: -ColorPanel.padding, bottom: 0, right: -ColorPanel.padding)

    private var title: some View {
        HStack(spacing: Spacing.s) {
            TextField("Name", text: $name)
                .font(Macaron.body(.subheadline))
                .foregroundStyle((isNaming ? theme.text : theme.muted).color)
                .tint(theme.accent.color)
                .focused($isNaming)
                .submitLabel(.done)
                .accessibilityLabel("Palette name")
                .frame(minHeight: ColorCell.side)
                .contentShape(.rect)
            // While its name is being typed, what is done to the whole of it.
            if isNaming {
                PanelWord("Delete palette", color: .destructive) {
                    // The keyboard goes with it.
                    isNaming = false
                    withAnimation(MacaronCurve.motion(MacaronCurve.settle, reduced: reduceMotion)) { menu.delete(palette) }
                }
                .transition(.opacity)
            }
        }
        .padding(.horizontal, Spacing.s)
        .animation(MacaronCurve.motion(MacaronCurve.control, reduced: reduceMotion), value: isNaming)
        .onAppear { name = palette.name }
        .onChange(of: palette.name) { _, next in if !isNaming { name = next } }
        .onChange(of: isNaming) { _, isNaming in if !isNaming { rename() } }
        .onDisappear { if isNaming { rename() } }
        .accessibilityAction(named: "Delete palette") { menu.delete(palette) }
    }

    private func rename() {
        menu.book.rename(palette.id, to: name)
        name = menu.book.palette(palette.id)?.name ?? name
    }
}

/// A word that does something, at the end of a row.
private struct PanelWord: View {
    enum Tone { case accent, destructive }

    let title: String
    let tone: Tone
    let action: () -> Void

    init(_ title: String, color tone: Tone = .accent, action: @escaping () -> Void) {
        self.title = title
        self.tone = tone
        self.action = action
    }

    @Environment(\.macaron) private var theme
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(Macaron.body(.subheadline))
                .lineLimit(1)
                .fixedSize()
                // macaron: one-off the system's destructive red, as its own menus have it.
                .foregroundStyle(tone == .destructive ? .red : theme.heldGlyph.color)
                .opacity(isEnabled ? 1 : 0.4)
                .frame(minHeight: ColorCell.side)
                .contentShape(.rect)
        }
        .buttonStyle(PressGive())
    }
}

/// A dashed ring with a plus, after the colors of a palette.
struct AddDot: View {
    let name: String
    let action: () -> Void

    @Environment(\.macaron) private var theme

    var body: some View {
        Button(action: action) {
            Circle()
                .strokeBorder(theme.muted.color, style: StrokeStyle(lineWidth: Macaron.line, dash: Macaron.dash))
                .frame(width: ColorCell.dot, height: ColorCell.dot)
                .overlay { IconView(.plus).font(MacaronGlass.smallGlyph).foregroundStyle(theme.text.color) }
                .frame(width: ColorCell.side, height: ColorCell.side)
                .contentShape(.rect)
        }
        .buttonStyle(PressGive())
        .accessibilityLabel(name)
    }
}

/// The three ways to begin a palette: side by side, or under their name where
/// there is no room for that.
private struct NewPaletteRow: View {
    let empty: () -> Void
    let fromPage: (() -> Void)?
    let fromPhoto: () -> Void

    @Environment(\.macaron) private var theme

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Spacing.l) {
                title
                Spacer(minLength: 0)
                ways
            }
            VStack(alignment: .leading, spacing: 0) {
                title.frame(minHeight: 32, alignment: .bottom)
                HStack(spacing: Spacing.l) { ways }
            }
            VStack(alignment: .leading, spacing: 0) {
                title.frame(minHeight: 32, alignment: .bottom)
                ways
            }
        }
        .padding(.horizontal, Spacing.s)
    }

    private var title: some View {
        Text("New palette").font(Macaron.body(.subheadline)).foregroundStyle(theme.text.color).fixedSize()
    }

    @ViewBuilder private var ways: some View {
        PanelWord("Empty", action: empty)
        PanelWord("From this page") { fromPage?() }.disabled(fromPage == nil)
        PanelWord("From a photo", action: fromPhoto)
    }
}

// MARK: - What was done, and undoing it

/// What a change to the colors did, and its Undo while it can be undone: where
/// the menu says its name while one is up, so it covers nothing, and in a
/// capsule at the page's foot otherwise.
struct ColorNotice: View {
    let menu: ColorMenu
    let notice: ColorMenu.Notice
    var isInMenu = false

    @Environment(\.macaron) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// As long as Home's.
    private static var stays: Duration { UIAccessibility.isVoiceOverRunning ? .seconds(20) : .seconds(6) }

    var body: some View {
        Group {
            if isInMenu {
                HStack(spacing: Spacing.m) {
                    words
                    if menu.canUndo { undo(color: theme.heldGlyph.color) }
                }
            } else {
                GlassCapsule {
                    words
                        .padding(.leading, Spacing.l)
                        .padding(.trailing, menu.canUndo ? Spacing.s : Spacing.l)
                    if menu.canUndo {
                        GlassDivider()
                        undo(color: theme.text.color).padding(.leading, Spacing.s).padding(.trailing, Spacing.l)
                    }
                }
                .environment(\.glassMetrics, .editor)
                .macaronDenseText()
            }
        }
        .task(id: notice.id) {
            AccessibilityNotification.Announcement(notice.words).post()
            try? await Task.sleep(for: Self.stays)
            guard !Task.isCancelled else { return }
            withAnimation(MacaronCurve.motion(MacaronCurve.leave, reduced: reduceMotion)) { menu.dismiss(notice) }
        }
    }

    private var words: some View {
        Text(notice.words)
            .font(Macaron.body(.subheadline))
            .foregroundStyle(theme.text.color)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .frame(minHeight: GlassMetrics.editor.control)
    }

    private func undo(color: Color) -> some View {
        Button {
            withAnimation(MacaronCurve.motion(MacaronCurve.settle, reduced: reduceMotion)) { menu.undo() }
        } label: {
            Text("Undo")
                .font(isInMenu ? Macaron.body(.subheadline) : Macaron.title(.subheadline))
                .foregroundStyle(color)
                .fixedSize()
                .frame(minHeight: GlassMetrics.editor.control)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}
