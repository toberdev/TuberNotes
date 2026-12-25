import SwiftUI
import TNEditor
import TNModel
import TNNotebook

/// Everything the Pencil and the fingers do besides write, one row each on
/// Settings' Pencil & gestures page.
enum SettingsGesture: String, CaseIterable, Hashable {
    case squeeze, squeezeAndWrite, doubleTap, holdStill
    case scribble, circle, drawAndHold
    case twoFingers, threeFingers, fingerDoubleTap

    enum Group: CaseIterable {
        case pencil, writing, fingers

        var title: String {
            switch self {
            case .pencil: "Pencil"
            case .writing: "While writing"
            case .fingers: "Fingers"
            }
        }
    }

    var group: Group {
        switch self {
        case .squeeze, .squeezeAndWrite, .doubleTap, .holdStill: .pencil
        case .scribble, .circle, .drawAndHold: .writing
        case .twoFingers, .threeFingers, .fingerDoubleTap: .fingers
        }
    }

    /// The one of the Pencil's own gestures it is, with the full list of
    /// things to do.
    var trigger: PencilTrigger? {
        switch self {
        case .squeeze: .squeeze
        case .doubleTap: .doubleTap
        case .holdStill: .holdStill
        default: nil
        }
    }

    /// The gestures a Pencil that makes `triggers` can make. The tip and the
    /// fingers work with any.
    static func offered(for triggers: [PencilTrigger]) -> [SettingsGesture] {
        allCases.filter { gesture in
            switch gesture {
            case .squeezeAndWrite: triggers.contains(.squeeze)
            default: gesture.trigger.map(triggers.contains) ?? true
            }
        }
    }

    /// Its row's name, under its group's.
    var name: String {
        switch self {
        case .squeeze: "Squeeze"
        case .squeezeAndWrite: "Squeeze and write"
        case .doubleTap, .fingerDoubleTap: "Double tap"
        case .holdStill: "Hold the tip still"
        case .scribble: "Scribble"
        case .circle: "Circle"
        case .drawAndHold: "Draw and hold"
        case .twoFingers: "Two-finger tap"
        case .threeFingers: "Three-finger tap"
        }
    }

    /// Its own page's name, with no group over it.
    var title: String { self == .fingerDoubleTap ? "Double tap with a finger" : name }

    var symbol: Icon {
        switch self {
        case .squeeze: .squeeze
        case .squeezeAndWrite: .write
        case .doubleTap: .doubleTap
        case .holdStill: .applePencil
        case .scribble: .scribble
        case .circle: .lasso
        case .drawAndHold: .drawAndHold
        case .twoFingers, .fingerDoubleTap: .tap
        case .threeFingers: .hand
        }
    }
}

/// Settings' Pencil & gestures page: which Pencil it is, and a row for each
/// gesture it can make saying what it does. With the room, the chosen one is
/// beside the list; without, a row opens it on a page of its own.
struct PencilSettingsPage: View {
    /// Whether the page has the room for both.
    let isWide: Bool
    @Binding var path: [SettingsRoute]
    /// The gesture last chosen, which stays chosen as the page changes shape.
    @Binding var chosen: SettingsGesture?

    @Environment(Workspace.self) private var workspace
    @Environment(\.macaron) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The least that holds the list and a gesture side by side.
    nonisolated static let wide: CGFloat = 780
    /// Beside each other the two take less of a margin than a page alone.
    private static let margin = Spacing.xl
    private static let gap = Spacing.l

    var body: some View {
        let offered = SettingsGesture.offered(for: workspace.pencil.triggers)
        let shown = chosen.flatMap { offered.contains($0) ? $0 : nil } ?? offered[0]
        ListAndDetail {
            SettingsPageBody(
                title: SettingsPage.pencil.title, leading: isWide ? Self.margin : SettingsMetrics.margin,
                trailing: isWide ? Self.gap / 2 : SettingsMetrics.margin
            ) {
                PencilKindGroup()
                GestureList(offered: offered, chosen: isWide ? shown : nil) { gesture in
                    chosen = gesture
                    if !isWide { path.append(.gesture(gesture)) }
                }
                ResetGesturesButton()
            }
            if isWide {
                ScrollView {
                    GestureDetail(gesture: shown)
                        .id(shown)
                        .transition(.giveWay)
                        .frame(maxWidth: GestureDetail.widest)
                        .frame(maxWidth: .infinity)
                        .padding(.leading, Self.gap / 2)
                        .padding(.trailing, Self.margin)
                        .padding(.top, SettingsMetrics.top)
                        .padding(.bottom, SettingsMetrics.margin)
                }
                .scrollBounceBehavior(.basedOnSize)
                .background(theme.ground.color)
                .animation(MacaronCurve.motion(MacaronCurve.control, reduced: reduceMotion), value: shown)
            }
        }
        // One bar over two scrolling halves: the system's fade under it would
        // be the list's alone, with an edge down the middle of the page.
        .scrollEdgeEffectHidden(isWide, for: .top)
        .overlay(alignment: .top) {
            if isWide {
                GeometryReader { space in
                    let bar = space.safeAreaInsets.top
                    LinearGradient(
                        stops: [.init(color: theme.ground.color, location: bar / (bar + Spacing.s)), .init(color: theme.ground.color.opacity(0), location: 1)],
                        startPoint: .top, endPoint: .bottom
                    )
                    .frame(height: bar + Spacing.s)
                    .offset(y: -bar)
                }
                .allowsHitTesting(false)
            }
        }
    }
}

/// A list with what is chosen in it beside it, or the list alone. The split
/// comes from the room there is and never from what is in it, so nothing the
/// page shows can move it.
struct ListAndDetail: Layout {
    /// Room for a name and the longest thing a gesture does.
    static let least: CGFloat = 370
    static let most: CGFloat = 412

    static func list(in width: CGFloat) -> CGFloat {
        min(most, max(least, (width * 0.445).rounded()))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let list = subviews.first else { return }
        let width = subviews.count == 1 ? bounds.width : Self.list(in: bounds.width)
        list.place(at: bounds.origin, proposal: ProposedViewSize(width: width, height: bounds.height))
        for detail in subviews.dropFirst() {
            detail.place(at: CGPoint(x: bounds.minX + width, y: bounds.minY), proposal: ProposedViewSize(width: bounds.width - width, height: bounds.height))
        }
    }
}

/// One gesture on a page of its own, until there is room for it beside the
/// list.
struct GesturePage: View {
    let gesture: SettingsGesture
    /// Told whether there is room for the list beside it.
    let widened: (Bool) -> Void
    /// The first width is the column's with the sidebar still over it.
    @State private var isLaidOut = false

    var body: some View {
        SettingsPageBody(title: gesture.title) {
            GestureDetail(gesture: gesture, isTitled: false)
                .frame(maxWidth: GestureDetail.widest)
                .frame(maxWidth: .infinity)
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
            if isLaidOut { widened(width >= PencilSettingsPage.wide) }
            isLaidOut = true
        }
    }
}

// MARK: - The list

/// Which Pencil it is, which no app can be told, and the hand it is in.
private struct PencilKindGroup: View {
    @Environment(Workspace.self) private var workspace

    var body: some View {
        SettingsTrayGroup {
            SettingsSegmentRow(title: "Your Pencil", choices: PencilModel.allCases, selection: Binding {
                workspace.pencil.model
            } set: { model in
                if let model { workspace.pencil.choose(model) }
            }) { $0.name }
            SettingsSegmentRow(title: "Writing hand", choices: WritingHand.allCases, selection: Binding {
                workspace.pencil.hand
            } set: { workspace.pencil.hand = $0 }) { $0 == .right ? "Right" : "Left" }
        }
    }
}

private struct GestureList: View {
    let offered: [SettingsGesture]
    /// The one shown beside the list, or nil when a row opens a page.
    let chosen: SettingsGesture?
    let choose: (SettingsGesture) -> Void

    @Environment(Workspace.self) private var workspace
    @Environment(\.macaron) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ForEach(SettingsGesture.Group.allCases, id: \.self) { group in
            SettingsTrayGroup(title: group.title) {
                ForEach(offered.filter { $0.group == group }, id: \.self) { gesture in
                    let value = workspace.summary(of: gesture)
                    Button { choose(gesture) } label: {
                        // What it does goes under its name where the two are
                        // too long for a line.
                        ViewThatFits(in: .horizontal) {
                            SettingsRowFace(title: gesture.name, symbol: gesture.symbol) {
                                HStack(spacing: Spacing.s) {
                                    SettingsValue(text: value)
                                    if chosen == nil { SettingsChevron() }
                                }
                            }
                            SettingsRowFace(title: gesture.name, detail: value, symbol: gesture.symbol) {
                                if chosen == nil { SettingsChevron() }
                            }
                        }
                        .background(chosen == gesture ? theme.heldWash : .clear)
                    }
                    .buttonStyle(SettingsRowStyle())
                    .accessibilityLabel(gesture.title)
                    .accessibilityValue(value)
                    .accessibilityAddTraits(chosen == gesture ? .isSelected : [])
                }
            }
        }
        .animation(MacaronCurve.motion(MacaronCurve.control, reduced: reduceMotion), value: chosen)
        .animation(MacaronCurve.motion(MacaronCurve.arrive, reduced: reduceMotion), value: offered)
    }
}

private struct ResetGesturesButton: View {
    @Environment(Workspace.self) private var workspace
    @Environment(\.macaron) private var theme
    @State private var isAsking = false

    var body: some View {
        Button("Reset gestures") { isAsking = true }
            .font(Macaron.body(.body))
            .foregroundStyle(theme.accent.color)
            .frame(minHeight: 44)
            .contentShape(.rect)
            .buttonStyle(PressGive())
            .padding(.leading, MacaronRadius.trayInset + SettingsMetrics.rowInset)
            .confirmationDialog("Reset gestures?", isPresented: $isAsking, titleVisibility: .visible) {
                Button("Reset", role: .destructive) { workspace.app.resetGestures() }
            } message: {
                Text("Every gesture and the wheel go back to how they came.")
            }
    }
}

// MARK: - One gesture

/// One gesture, played on a small page, with what it does under it as tiles
/// and the few options that has.
struct GestureDetail: View {
    let gesture: SettingsGesture
    var isTitled = true

    @Environment(Workspace.self) private var workspace
    @Environment(\.macaron) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.preferredPencilDoubleTapAction) private var doubleTapAction
    @Environment(\.preferredPencilSqueezeAction) private var squeezeAction
    /// The place on the wheel being given a tool.
    @State private var place: Int?

    static let widest: CGFloat = 520

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.l) {
            picture
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                if isTitled {
                    Text(gesture.title)
                        .font(Macaron.title(.title2))
                        .foregroundStyle(theme.text.color)
                        .accessibilityAddTraits(.isHeader)
                }
                Text(how)
                    .font(Macaron.body(.subheadline))
                    .foregroundStyle(theme.muted.color)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, Spacing.xs)
            if let place, opensWheel {
                WheelPlaceChoice(place: place) { self.place = nil }
                    .transition(.giveWay)
            } else {
                VStack(alignment: .leading, spacing: Spacing.l) { choices }
                    .transition(.giveWay)
            }
        }
        .animation(MacaronCurve.motion(MacaronCurve.control, reduced: reduceMotion), value: place)
        .animation(MacaronCurve.motion(MacaronCurve.arrive, reduced: reduceMotion), value: opensWheel)
        .animation(MacaronCurve.motion(MacaronCurve.arrive, reduced: reduceMotion), value: effect.map(EffectKind.init))
        .onChange(of: opensWheel) { place = nil }
    }

    // MARK: The picture

    private var picture: some View {
        let shape = RoundedRectangle(cornerRadius: MacaronRadius.panel, style: .continuous)
        let hand = workspace.pencil.hand
        return GeometryReader { space in
            GesturePicture(play: workspace.play(gesture, system: system), hand: hand, size: space.size)
            if opensWheel {
                let wheel = workspace.palette.wheel(
                    workspace.pencil.wheel, hand: hand, round: WheelPicture.middle(in: space.size, hand: hand),
                    colors: workspace.colors
                )
                WheelPicture(ring: wheel.ring, places: wheel.places, widths: workspace.palette.widths, colors: workspace.colors, hand: hand, place: $place)
                    .transition(.appear(reduced: reduceMotion))
            }
        }
        .frame(height: GestureScene.size.height)
        .background(theme.chrome.color)
        .clipShape(shape)
        .overlay { shape.strokeBorder(theme.hairline, lineWidth: Macaron.line) }
    }

    // MARK: What it does

    /// What the iPad's own Settings have for it.
    private var system: SystemPencilAction {
        switch gesture {
        case .squeeze: SystemPencilAction(squeezeAction, for: .squeeze)
        case .doubleTap: SystemPencilAction(doubleTapAction, for: .doubleTap)
        default: .ignore
        }
    }

    private var effect: PencilEffect? { gesture.trigger.map(workspace.pencil.effect) }
    private var opensWheel: Bool { effect?.followed(system) == .wheel }

    /// How it is made, in a line.
    private var how: String {
        let wheel = workspace.pencil.wheel
        switch gesture {
        case .squeeze where opensWheel:
            return (wheel.showsAtOnce ? "Squeeze, lean to a tool and let go." : "Squeeze and lean, or pause to see it.") + " Tap the wheel to change it."
        case .doubleTap where opensWheel:
            return "Double-tap, then tap a tool. Tap the wheel to change it."
        case .holdStill where opensWheel:
            return (wheel.showsAtOnce ? "Rest the tip, then lean to a tool." : "Rest the tip, then lean, or pause to see it.") + " Tap the wheel to change it."
        case .squeeze: return "Press the barrel and let go."
        case .doubleTap: return "Tap the barrel twice."
        case .holdStill: return "Rest the tip on the page for a moment."
        case .squeezeAndWrite:
            let isUnderAWheel = workspace.lassoOptions.squeezed != .nothing && workspace.pencil.effect(for: .squeeze) == .wheel
            return "Keep squeezing while the tip touches the page." + (isUnderAWheel ? " With the wheel open, touch the page beside it." : "")
        case .scribble: return "Scribble over writing to erase it."
        case .circle:
            return switch workspace.penGestures.circleHold {
            case .whileDrawing: "Circle writing and hold to select it."
            case .afterDrawing: "Circle writing, then press and hold the circle to select it."
            case .either: "Circle writing and hold to select it, or press and hold the circle after."
            }
        case .drawAndHold: return "Pause at the end of a stroke to straighten it or make a shape."
        case .twoFingers: return "Tap once with two fingers."
        case .threeFingers: return "Tap once with three fingers."
        case .fingerDoubleTap: return "Tap the page twice with one finger."
        }
    }

    @ViewBuilder private var choices: some View {
        switch gesture {
        case .squeeze, .doubleTap, .holdStill:
            if let trigger = gesture.trigger, let effect { EffectChoices(trigger: trigger, effect: effect, system: system) }
        case .squeezeAndWrite:
            tiles(SqueezeTool.allCases, chosen: workspace.lassoOptions.squeezed) { lassoOption(\.squeezed, in: workspace).wrappedValue = $0 }
        case .scribble: ScribbleChoices()
        case .circle: CircleChoices()
        case .drawAndHold: DrawAndHoldChoices()
        case .twoFingers: tiles(FingerTapEffect.allCases, chosen: workspace.fingerGestures.taps.two) { choose(\.two, $0) }
        case .threeFingers: tiles(FingerTapEffect.allCases, chosen: workspace.fingerGestures.taps.three) { choose(\.three, $0) }
        case .fingerDoubleTap: tiles(FingerDoubleTapEffect.allCases, chosen: workspace.fingerGestures.taps.double) { choose(\.double, $0) }
        }
    }

    private func tiles<Choice: SettingsTile>(_ all: [Choice], chosen: Choice, choose: @escaping (Choice) -> Void) -> some View {
        TileChoice(title: "What it does", all: all, isChosen: { $0 == chosen }, across: all.count == 5 ? 5 : 4, choose: choose)
    }

    private func choose<Value>(_ finger: WritableKeyPath<FingerTaps, Value>, _ value: Value) {
        var taps = workspace.fingerGestures.taps
        taps[keyPath: finger] = value
        workspace.app.chooseFingerGestures(FingerGestures(taps))
    }
}

/// What a squeeze, a double tap or the tip held still does: the tiles, and
/// the options the chosen one has.
private struct EffectChoices: View {
    let trigger: PencilTrigger
    let effect: PencilEffect
    let system: SystemPencilAction

    @Environment(Workspace.self) private var workspace

    var body: some View {
        TileChoice(title: "What it does", all: EffectKind.allCases, isChosen: { $0 == EffectKind(effect) }) { kind in
            workspace.pencil.bind(trigger, to: kind.effect(from: effect))
        }
        if hasOptions {
            SettingsTrayGroup {
                switch effect {
                case .toggle(let first, let second):
                    ToolRow(title: "First", selection: first) { pick(first: $0, keeping: second) }
                    ToolRow(title: "Second", selection: second) { pick(second: $0, keeping: first) }
                case .select(let tool):
                    ToolRow(title: "Tool", selection: tool) { workspace.pencil.bind(trigger, to: .select($0)) }
                default: EmptyView()
                }
                if effect.followed(system) == .wheel {
                    // A double tap has nothing held to lean with, so its
                    // wheel is there at once whatever this says.
                    if trigger != .doubleTap {
                        SettingsSegmentRow(title: "Show the wheel", choices: [true, false], selection: Binding {
                            workspace.pencil.wheel.showsAtOnce
                        } set: { workspace.pencil.wheel.showsAtOnce = $0 }) { $0 ? "Right away" : "After a pause" }
                    }
                    SettingsToggleRow(title: "Colors and widths", isOn: Bindable(workspace.pencil).wheel.showsOptions)
                }
                if trigger != .holdStill {
                    SettingsToggleRow(
                        title: "Use the iPad's own setting", detail: effect == .followSystem ? system.name : nil,
                        isOn: Binding {
                            effect == .followSystem
                        } set: { follows in
                            // Off, it goes on doing what it did.
                            workspace.pencil.bind(trigger, to: follows ? .followSystem : system.effect)
                        }
                    )
                }
            }
        }
    }

    /// Only the tip held still has choices with no options.
    private var hasOptions: Bool {
        switch effect {
        case .toggle, .select, .wheel: true
        default: trigger != .holdStill
        }
    }

    /// The pair is two tools, so a first that is the second's tool swaps
    /// them rather than making a pair of one.
    private func pick(first: PencilTool, keeping second: PencilTool) {
        guard case .toggle(let previous, _) = effect else { return }
        workspace.pencil.bind(trigger, to: .toggle(first, first == second ? previous : second))
    }

    private func pick(second: PencilTool, keeping first: PencilTool) {
        guard case .toggle(_, let previous) = effect else { return }
        workspace.pencil.bind(trigger, to: .toggle(second == first ? previous : first, second))
    }
}

/// A tool to choose, from a menu of every tool a gesture can name.
private struct ToolRow: View {
    let title: String
    let selection: PencilTool
    let choose: (PencilTool) -> Void

    var body: some View {
        SettingsMenuRow(title: title, value: selection.title) {
            Picker(title, selection: Binding { selection } set: { choose($0) }) {
                ForEach(PencilTool.all, id: \.self) { tool in
                    Label(tool.title, icon: tool.symbol).tag(tool)
                }
            }
            .pickerStyle(.inline)
        }
    }
}

/// What one place on the wheel holds.
private struct WheelPlaceChoice: View {
    let place: Int
    let done: () -> Void

    @Environment(Workspace.self) private var workspace

    var body: some View {
        TileChoice(title: workspace.pencil.hand.lean(to: place), all: WheelItem.offered, isChosen: { $0 == workspace.pencil.wheel.places[place] }, done: done) {
            workspace.pencil.wheel.put($0, in: place)
        }
    }
}

private struct ScribbleChoices: View {
    @Environment(Workspace.self) private var workspace

    var body: some View {
        SettingsTrayGroup {
            SettingsToggleRow(title: "Scribble to erase", isOn: penGesture(\.erasesByScribble, in: workspace))
            if workspace.penGestures.erasesByScribble {
                SettingsToggleRow(title: "Erase shapes and highlights too", isOn: penGesture(\.scribbleTakesShapesAndHighlights, in: workspace))
            }
        }
        .settingsRowsMove(with: workspace.penGestures)
    }
}

private struct CircleChoices: View {
    @Environment(Workspace.self) private var workspace

    var body: some View {
        SettingsTrayGroup {
            SettingsToggleRow(title: "Circle to select", isOn: penGesture(\.selectsByCircle, in: workspace))
            if workspace.penGestures.selectsByCircle {
                SettingsSegmentRow(title: "Hold", choices: CircleHold.allCases, selection: penGesture(\.circleHold, in: workspace)) { $0.title }
            }
        }
        .settingsRowsMove(with: workspace.penGestures)
    }
}

@MainActor private func penGesture<Value>(_ field: WritableKeyPath<PenGestures, Value>, in workspace: Workspace) -> Binding<Value> {
    Binding {
        workspace.penGestures[keyPath: field]
    } set: { value in
        var next = workspace.penGestures
        next[keyPath: field] = value
        workspace.app.choosePenGestures(next)
    }
}

/// Draw and hold, for every pen: the shapes a hold makes, and how long it is.
/// The wait stays while the switch is off: the highlighter's Straighten lines
/// waits the same time under its own switch, so a person who only straightens
/// highlights still sets it here.
private struct DrawAndHoldChoices: View {
    @Environment(Workspace.self) private var workspace
    @Environment(\.macaron) private var theme

    var body: some View {
        let drawAndHold = workspace.drawAndHold
        if drawAndHold.isOn {
            TileChoice(
                title: "Shapes it makes", all: ShapeFamily.allCases, isChosen: { drawAndHold.shapes[keyPath: $0.field] }, across: 5
            ) { family in
                set(family.field, !drawAndHold.shapes[keyPath: family.field])
            }
            // What a stroke does then is nowhere on the page.
            if ShapeFamily.allCases.contains(where: { !drawAndHold.shapes[keyPath: $0.field] }) {
                Text("With a shape off, a held stroke becomes the next closest one.")
                    .font(Macaron.body(.caption))
                    .foregroundStyle(theme.muted.color)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, Spacing.xs)
                    .padding(.top, -Spacing.s)
            }
        }
        SettingsTrayGroup {
            SettingsToggleRow(title: "Draw and hold", isOn: binding(\.isOn))
            if drawAndHold.isOn {
                SettingsToggleRow(title: "Snap to even angles and sides", isOn: binding(\.shapes.snapsEven))
            }
            SettingsSegmentRow(title: "Hold for", choices: HoldTime.allCases, selection: binding(\.hold)) { $0.title }
        }
        .settingsRowsMove(with: drawAndHold)
    }

    private func set(_ family: WritableKeyPath<ShapeFamilies, Bool>, _ isOn: Bool) {
        var next = workspace.drawAndHold
        next.shapes[keyPath: family] = isOn
        workspace.app.chooseDrawAndHold(next)
    }

    private func set<Value>(_ field: WritableKeyPath<DrawAndHold, Value>, _ value: Value) {
        var next = workspace.drawAndHold
        next[keyPath: field] = value
        workspace.app.chooseDrawAndHold(next)
    }

    private func binding<Value>(_ field: WritableKeyPath<DrawAndHold, Value>) -> Binding<Value> {
        Binding { workspace.drawAndHold[keyPath: field] } set: { set(field, $0) }
    }
}

// MARK: - Tiles

/// Something a tile can stand for.
protocol SettingsTile: Hashable {
    var title: String { get }
    var symbol: Icon { get }
}

/// Things to pick from, as tiles: an icon over a name, the chosen one ringed.
private struct TileChoice<Choice: SettingsTile>: View {
    let title: String
    let all: [Choice]
    let isChosen: (Choice) -> Bool
    /// How many stand side by side in a column of the page's full width.
    var across: CGFloat = 4
    /// Puts the tiles away, where they came up over others.
    var done: (() -> Void)?
    let choose: (Choice) -> Void

    @Environment(\.macaron) private var theme
    /// Fewer stand side by side as their names grow with Larger Text.
    @ScaledMetric(relativeTo: .footnote) private var grown: CGFloat = 1

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            HStack {
                Text(title)
                    .font(Macaron.title(.footnote))
                    .foregroundStyle(theme.muted.color)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                if let done {
                    Button("Done", action: done)
                        .font(Macaron.title(.subheadline))
                        .foregroundStyle(theme.accent.color)
                        .padding(.horizontal, Spacing.s)
                        .frame(minHeight: 44)
                        .contentShape(.rect)
                        .buttonStyle(.plain)
                        // A finger's height without the heading moving.
                        .padding(.vertical, -Spacing.m)
                }
            }
            .padding(.horizontal, Spacing.xs)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: (400 / across - Spacing.s) * grown), spacing: Spacing.s)], spacing: Spacing.s) {
                ForEach(all, id: \.self) { choice in
                    Tile(title: choice.title, symbol: choice.symbol, isChosen: isChosen(choice)) { choose(choice) }
                }
            }
        }
    }
}

private struct Tile: View {
    let title: String
    let symbol: Icon
    let isChosen: Bool
    let action: () -> Void

    @Environment(\.macaron) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .title2) private var icon: CGFloat = 28

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: MacaronRadius.tray, style: .continuous)
        Button(action: action) {
            VStack(spacing: Spacing.xs) {
                IconView(symbol)
                    .font(Macaron.body(.title2))
                    // One height for every icon, so the names line up.
                    .frame(height: icon)
                    .accessibilityHidden(true)
                Text(title)
                    .font(Macaron.body(.caption))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .foregroundStyle(theme.text.color)
            .padding(.vertical, Spacing.s)
            .padding(.horizontal, Spacing.xxs)
            .frame(maxWidth: .infinity, minHeight: 60)
            .background(isChosen ? theme.heldWash : .clear, in: shape)
            .background(theme.chrome.color, in: shape)
            .overlay { shape.strokeBorder(isChosen ? theme.accent.color : theme.hairline, lineWidth: isChosen ? 2 : Macaron.line) }
            .contentShape(shape)
        }
        .buttonStyle(PressGive())
        .animation(MacaronCurve.motion(MacaronCurve.control, reduced: reduceMotion), value: isChosen)
        .accessibilityLabel(title)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}

private extension View {
    /// Rows that come and go with a switch over them.
    func settingsRowsMove(with value: some Equatable) -> some View { modifier(RowsMove(value: value)) }
}

private struct RowsMove<Value: Equatable>: ViewModifier {
    let value: Value
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.animation(MacaronCurve.motion(MacaronCurve.arrive, reduced: reduceMotion), value: value)
    }
}

/// A row with a few short choices side by side at its end, or under its name
/// where they don't fit.
struct SettingsSegmentRow<Choice: Hashable>: View {
    let title: String
    let choices: [Choice]
    /// Nil is none of them.
    @Binding var selection: Choice?
    let name: (Choice) -> String

    init(title: String, choices: [Choice], selection: Binding<Choice?>, name: @escaping (Choice) -> String) {
        self.title = title
        self.choices = choices
        self._selection = selection
        self.name = name
    }

    /// For a choice that is always one of them.
    init(title: String, choices: [Choice], selection: Binding<Choice>, name: @escaping (Choice) -> String) {
        self.init(title: title, choices: choices, selection: Binding<Choice?> {
            selection.wrappedValue
        } set: { choice in
            if let choice { selection.wrappedValue = choice }
        }, name: name)
    }

    @Environment(\.macaron) private var theme

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Spacing.m) {
                label
                Spacer(minLength: 0)
                picker.fixedSize()
            }
            VStack(alignment: .leading, spacing: Spacing.s) {
                label
                picker
            }
        }
        .padding(.horizontal, SettingsMetrics.rowInset)
        .padding(.vertical, Spacing.s)
        .frame(minHeight: SettingsMetrics.row)
    }

    private var label: some View {
        Text(title)
            .font(Macaron.body(.body))
            .foregroundStyle(theme.text.color)
            .lineLimit(1)
            .accessibilityHidden(true)
    }

    private var picker: some View {
        Picker(title, selection: $selection) {
            ForEach(choices, id: \.self) { Text(name($0)).tag(Choice?.some($0)) }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .controlSize(.large)
    }
}

// MARK: - What each does

/// The things a squeeze, a double tap or the tip held still can do, as the
/// tiles have them. A tool is a row's business, so the two effects that carry
/// tools are one kind each, and following the iPad's own setting is a switch.
enum EffectKind: SettingsTile, CaseIterable {
    case wheel, eraserAndBack, previousTool, toggle
    case select, nextColor, nextWidth, colorPalette
    case undo, redo, toolSettings, nothing

    init?(_ effect: PencilEffect) {
        switch effect {
        case .followSystem: return nil
        case .nothing: self = .nothing
        case .toggle: self = .toggle
        case .select: self = .select
        case .eraserAndBack: self = .eraserAndBack
        case .previousTool: self = .previousTool
        case .undo: self = .undo
        case .redo: self = .redo
        case .nextColor: self = .nextColor
        case .nextWidth: self = .nextWidth
        case .toolSettings: self = .toolSettings
        case .colorPalette: self = .colorPalette
        case .wheel: self = .wheel
        }
    }

    var title: String {
        switch self {
        case .wheel: "Wheel"
        case .eraserAndBack: "Eraser and back"
        case .previousTool: "Last tool"
        case .toggle: "Two tools"
        case .select: "One tool"
        case .nextColor: "Next color"
        case .nextWidth: "Next width"
        case .colorPalette: "Colors"
        case .undo: "Undo"
        case .redo: "Redo"
        case .toolSettings: "Tool settings"
        case .nothing: "Nothing"
        }
    }

    var symbol: Icon {
        switch self {
        case .wheel: .palette
        case .eraserAndBack: .eraser
        case .previousTool: .history
        case .toggle: .gesture
        case .select: .ballPen
        case .nextColor: .colors
        case .nextWidth: .widths
        case .colorPalette: .dot
        case .undo: .undo
        case .redo: .redo
        case .toolSettings: .customize
        case .nothing: .close
        }
    }

    /// The effect this kind is, keeping the tools `current` names where it
    /// names any: a pen picked for one tool is the first of a pair made from
    /// it, and the other way round.
    func effect(from current: PencilEffect) -> PencilEffect {
        let held: PencilTool? = switch current {
        case .toggle(let first, _), .select(let first): first
        default: nil
        }
        switch self {
        case .nothing: return .nothing
        case .toggle:
            if case .toggle = current { return current }
            let first = held ?? .ink(.fountain)
            return .toggle(first, first.isSameInstrument(as: .eraser) ? .ink(.fountain) : .eraser)
        case .select:
            return .select(held ?? .ink(.fountain))
        case .eraserAndBack: return .eraserAndBack
        case .previousTool: return .previousTool
        case .undo: return .undo
        case .redo: return .redo
        case .nextColor: return .nextColor
        case .nextWidth: return .nextWidth
        case .toolSettings: return .toolSettings
        case .colorPalette: return .colorPalette
        case .wheel: return .wheel
        }
    }
}

extension Workspace {
    /// What a gesture does, as its row says it.
    func summary(of gesture: SettingsGesture) -> String {
        switch gesture {
        case .squeeze, .doubleTap, .holdStill:
            switch gesture.trigger.map(pencil.effect) {
            case .followSystem?: "iPad setting"
            case .nothing?, nil: "Off"
            case .select(let tool)?: tool.title
            case .toggle(let first, let second)?: "\(first.title), \(second.title.lowercased())"
            case let effect?: EffectKind(effect)?.title ?? "Off"
            }
        case .squeezeAndWrite: Self.saysOff(lassoOptions.squeezed)
        case .scribble: penGestures.erasesByScribble ? "Erase" : "Off"
        case .circle: penGestures.selectsByCircle ? "Select" : "Off"
        case .drawAndHold: drawAndHold.isOn ? "Perfect shape" : "Off"
        case .twoFingers: Self.saysOff(fingerGestures.taps.two)
        case .threeFingers: Self.saysOff(fingerGestures.taps.three)
        case .fingerDoubleTap: Self.saysOff(fingerGestures.taps.double)
        }
    }

    private static func saysOff(_ choice: some SettingsTile) -> String {
        // The tile is one of several things to do; the row says whether it
        // does any.
        choice.title == EffectKind.nothing.title ? "Off" : choice.title
    }

    /// What its picture plays.
    func play(_ gesture: SettingsGesture, system: SystemPencilAction) -> GesturePlay {
        var play = GesturePlay(gesture: gesture)
        func finger(_ tap: FingerTapEffect) {
            play.isOn = tap != .nothing
            play.takesBack = tap == .undo
            play.opensMenu = tap == .editMenu
            if tap == .undo || tap == .redo || tap == .fitPage { play.notes = [GesturePlay.Note(tap)] }
        }
        switch gesture {
        case .squeeze, .doubleTap, .holdStill:
            let effect = gesture.trigger.map(pencil.effect)?.followed(system) ?? .nothing
            play.isOn = effect != .nothing
            play.opensWheel = effect == .wheel
            switch effect {
            case .toggle(let first, let second): play.notes = [GesturePlay.Note(second), GesturePlay.Note(first)]
            case .select(let tool): play.notes = [GesturePlay.Note(tool)]
            case .wheel, .nothing, .followSystem: break
            default: play.notes = EffectKind(effect).map { [GesturePlay.Note($0)] } ?? []
            }
        case .squeezeAndWrite:
            play.squeezed = lassoOptions.squeezed
        case .scribble: play.isOn = penGestures.erasesByScribble
        case .circle:
            play.isOn = penGestures.selectsByCircle
            play.circleHold = penGestures.circleHold
        case .drawAndHold: play.isOn = drawAndHold.isOn
        case .twoFingers: finger(fingerGestures.taps.two)
        case .threeFingers: finger(fingerGestures.taps.three)
        case .fingerDoubleTap:
            play.isOn = fingerGestures.taps.double != .nothing
            play.opensText = fingerGestures.taps.double == .typeHere
            if fingerGestures.taps.double == .fitPage { play.notes = [GesturePlay.Note(FingerDoubleTapEffect.fitPage)] }
        }
        return play
    }
}

extension GesturePlay.Note {
    init(_ choice: some SettingsTile) { self.init(title: choice.title, symbol: choice.symbol) }
}

extension PencilModel {
    /// As Apple tells them apart.
    var name: String {
        switch self {
        case .pro: "Pro"
        case .second: "2nd gen"
        case .usbC: "USB-C"
        case .first: "1st gen"
        }
    }
}

extension CircleHold {
    /// When the circle's hold comes, as Settings names it.
    var title: String {
        switch self {
        case .whileDrawing: "While drawing"
        case .afterDrawing: "After"
        case .either: "Either"
        }
    }
}

extension HoldTime {
    /// The hold as Settings names it.
    var title: String {
        switch self {
        case .quick: "0.3 s"
        case .standard: "0.5 s"
        case .relaxed: "0.75 s"
        case .long: "1 s"
        case .longest: "1.5 s"
        }
    }
}

/// The kinds of shape draw and hold makes, each with its own tile.
enum ShapeFamily: SettingsTile, CaseIterable {
    case lines, curves, boxes, ovals, polygons

    var field: WritableKeyPath<ShapeFamilies, Bool> {
        switch self {
        case .lines: \.lines
        case .curves: \.arcs
        case .boxes: \.rectangles
        case .ovals: \.ellipses
        case .polygons: \.polygons
        }
    }

    var title: String {
        switch self {
        case .lines: "Lines"
        case .curves: "Curves"
        case .boxes: "Boxes"
        case .ovals: "Ovals"
        case .polygons: "Polygons"
        }
    }

    var symbol: Icon {
        switch self {
        case .lines: .line
        case .curves: .curve
        case .boxes: .square
        case .ovals: .ellipse
        case .polygons: .triangle
        }
    }
}

extension FingerTapEffect: SettingsTile {
    var title: String {
        switch self {
        case .undo: "Undo"
        case .redo: "Redo"
        case .editMenu: "Edit menu"
        case .fitPage: "Fit page"
        case .nothing: "Nothing"
        }
    }

    var symbol: Icon {
        switch self {
        case .undo: .undo
        case .redo: .redo
        case .editMenu: .more
        case .fitPage: .fitWidth
        case .nothing: .close
        }
    }
}

extension FingerDoubleTapEffect: SettingsTile {
    var title: String {
        switch self {
        case .typeHere: "Type here"
        case .fitPage: "Fit page"
        case .nothing: "Nothing"
        }
    }

    var symbol: Icon {
        switch self {
        case .typeHere: .typeText
        case .fitPage: .fitWidth
        case .nothing: .close
        }
    }
}

extension WheelItem: SettingsTile {}

extension PencilTool: SettingsTile {
    var title: String {
        switch self {
        case .ink(.fountain): "Fountain pen"
        case .ink(.ball): "Ball pen"
        case .ink(.brush): "Brush pen"
        case .ink(.highlighter): "Highlighter"
        case .bucket: "Paint bucket"
        case .eraser: "Eraser"
        case .erase(.stroke): "Stroke eraser"
        case .erase(.standard): "Standard eraser"
        case .erase(.precision): "Precision eraser"
        case .lasso: "Lasso"
        case .text: "Text"
        case .tape: "Tape"
        }
    }

    /// The bar's own glyph for the tool, so a binding and the bar agree.
    var symbol: Icon { shown.symbol }

    /// A tool of this kind, for its glyph and nothing else.
    private var shown: EditorTool {
        switch self {
        case .ink(let kind): .ink(kind, InkPreset(kind, color: .black, width: .medium))
        case .bucket: .bucket(.black)
        // The bar has one glyph for the eraser in every mode.
        case .eraser, .erase: .erase(.sized(.stroke, diameter: EraserMode.stroke.diameter(.medium)))
        case .lasso: .lasso(.freehand)
        case .text: .text(.body, .leading)
        case .tape: .tape(.black)
        }
    }
}

extension SqueezeTool: SettingsTile {
    var title: String {
        switch self {
        case .lasso: "Lasso"
        case .boxLasso: "Box lasso"
        case .highlighter: "Highlighter"
        case .eraser: "Eraser"
        case .nothing: "Nothing"
        }
    }

    var symbol: Icon {
        switch self {
        case .lasso: .lasso
        case .boxLasso: .lassoBox
        case .highlighter: .highlighter
        case .eraser: .eraser
        case .nothing: .close
        }
    }
}
