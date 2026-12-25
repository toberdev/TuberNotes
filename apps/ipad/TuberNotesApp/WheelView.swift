import SwiftUI
import TNEditor
import TNModel

/// The wheel round the Pencil's tip, over the page and the bars. It draws what
/// the editor holds and takes no touch: the canvas points into it
/// (`Docs/Contract.md`, *The wheel is the editor's, drawn by the app, and
/// aimed by the canvas*).
struct WheelOverlay: View {
    let editor: EditorViewModel
    /// What the chrome covers of the canvas, which the label keeps out of.
    let clear: UIEdgeInsets
    let size: CGSize

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let wheel = editor.wheel.flatMap { $0.sight.isShown ? $0 : nil }
        ZStack(alignment: .topLeading) {
            Color.clear
            if let wheel {
                WheelFace(
                    ring: wheel.ring, places: wheel.places, sight: wheel.sight,
                    widths: editor.palette.widths, colors: editor.colors, pages: editor.pageAppearance
                ) { editor.pickFromWheel($0) }
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel("Tool wheel")
                    .accessibilityAction(.escape) { editor.closeWheel() }
                    .transition(unfold(from: wheel.ring.center))
                    .id(wheel.serial)
            }
            WheelLabel(note: editor.wheelNote, isWheelShown: wheel != nil, clear: clear, size: size)
        }
        .allowsHitTesting(false)
        .animation(MacaronCurve.motion(wheel == nil ? MacaronCurve.leave : MacaronCurve.arrive, reduced: reduceMotion), value: wheel?.serial)
        .onChange(of: wheel?.serial) { _, up in
            if up != nil { AccessibilityNotification.ScreenChanged().post() }
        }
    }

    /// Out of the tip, and back a little toward it as it goes.
    private func unfold(from middle: CGPoint) -> AnyTransition {
        guard !reduceMotion, size.width > 0, size.height > 0 else { return .opacity }
        let anchor = UnitPoint(x: middle.x / size.width, y: middle.y / size.height)
        return .asymmetric(
            insertion: .scale(scale: 0.5, anchor: anchor).combined(with: .opacity),
            removal: .scale(scale: 0.9, anchor: anchor).combined(with: .opacity)
        )
    }
}

/// The wheel itself, where `ring` has it. Settings draws the same one to set
/// it out on.
struct WheelFace: View {
    let ring: WheelRing
    let places: [WheelPlace]
    let sight: WheelSight
    let widths: ToolWidths
    let colors: ColorBook
    let pages: PageAppearance
    var pick: ((WheelSpot) -> Void)?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// How wide the glass under each ring is.
    private static let ringBand: CGFloat = 52
    private static let fanBand: CGFloat = 48

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            if let lead = sight.lead, !places[lead].options.isEmpty {
                fan(of: lead)
                    .transition(.opacity)
                    .id(lead)
            }
            WheelBand(from: angles.min() ?? 0, to: angles.max() ?? 0, radius: WheelRing.placeRadius, width: Self.ringBand)
                .glass(at: ring.center)
            ForEach(places.indices, id: \.self) { index in
                let place = places[index]
                WheelMark(
                    kind: .place(place), isHeld: sight.lead == index, isPointed: sight.pointed == .place(index),
                    widths: widths, colors: colors, pages: pages
                )
                .position(ring.point(of: .place(index)) ?? .zero)
                .accessibilityElement()
                .accessibilityLabel(place.item.title)
                .accessibilityAddTraits(ring.held == index ? [.isButton, .isSelected] : .isButton)
                .accessibilityAction { pick?(.place(index)) }
                .accessibilitySortPriority(Double(places.count - index))
            }
        }
        .animation(MacaronCurve.motion(MacaronCurve.control, reduced: reduceMotion), value: sight)
    }

    /// The left hand's angles run the other way, and the glass runs one way.
    private var angles: [Double] { ring.places }

    private func fan(of lead: Int) -> some View {
        let place = places[lead], angles = ring.options[lead]
        return ZStack(alignment: .topLeading) {
            ForEach(runs(of: place), id: \.lowerBound) { run in
                WheelBand(from: angles[run.lowerBound], to: angles[run.upperBound - 1], radius: WheelRing.optionRadius, width: Self.fanBand)
                    .glass(at: ring.center)
            }
            ForEach(place.options.indices, id: \.self) { index in
                WheelMark(
                    kind: .option(place.options[index], of: place), isHeld: place.held.contains(index),
                    isPointed: sight.pointed == .option(of: lead, index), widths: widths, colors: colors, pages: pages
                )
                .position(ring.point(of: .option(of: lead, index)) ?? .zero)
                .accessibilityElement()
                .accessibilityLabel(place.options[index].title)
                .accessibilityAddTraits(place.held.contains(index) ? [.isButton, .isSelected] : .isButton)
                .accessibilityAction { pick?(.option(of: lead, index)) }
            }
        }
    }

    /// The colors on one pane of glass and the widths on another.
    private func runs(of place: WheelPlace) -> [Range<Int>] {
        let widths = place.options.firstIndex { if case .width = $0 { true } else { false } } ?? place.options.count
        return [0..<widths, widths..<place.options.count].filter { !$0.isEmpty }
    }
}

/// One thing on the wheel.
private struct WheelMark: View {
    enum Kind {
        case place(WheelPlace)
        case option(WheelOption, of: WheelPlace)
    }

    let kind: Kind
    let isHeld: Bool
    let isPointed: Bool
    let widths: ToolWidths
    let colors: ColorBook
    let pages: PageAppearance

    @Environment(\.macaron) private var theme

    private static let swatch: CGFloat = 26

    var body: some View {
        mark
            .foregroundStyle(isHeld ? theme.heldGlyph.color : theme.text.color)
            .frame(width: side, height: side)
            .background {
                if hasWash {
                    Circle().fill(isHeld ? theme.heldWash : theme.track).opacity(isHeld || isPointed ? 1 : 0)
                }
            }
            .scaleEffect(isPointed ? 1.12 : 1)
            .opacity(isOffered ? 1 : 0.35)
    }

    private var side: CGFloat {
        if case .place = kind { WheelRing.placeSize } else { WheelRing.optionSize }
    }

    /// A color's own ring says it is the one in hand.
    private var hasWash: Bool {
        if case .option(.color, _) = kind { false } else { true }
    }

    private var isOffered: Bool {
        if case .place(let place) = kind { place.isOffered } else { true }
    }

    @ViewBuilder private var mark: some View {
        switch kind {
        case .place(let place):
            IconView(place.symbol).font(MacaronGlass.wheelIcon)
        case .option(.color(let color), let place):
            Circle()
                .fill((place.tool.map { colors.shown(color, by: $0, on: pages) } ?? color).rgba.color)
                .overlay { Circle().strokeBorder(theme.swatchRing, lineWidth: Macaron.line) }
                .frame(width: Self.swatch, height: Self.swatch)
                .overlay {
                    if isHeld {
                        Circle().strokeBorder(theme.ink.color, lineWidth: 2).padding(-Spacing.xs)
                    }
                }
        case .option(.width(let width), let place):
            if let tool = place.tool { WidthMark(tool: tool, width: width, widths: widths) }
        case .option(.eraser(let mode), _):
            IconView(mode.symbol).font(MacaronGlass.wheelIcon)
        case .option(.lasso(let shape), _):
            IconView(shape.symbol).font(MacaronGlass.wheelIcon)
        }
    }
}

/// An arc as wide as a control, round at its ends: a capsule bent round the
/// tip.
private struct WheelBand: InsettableShape {
    let from: Double
    let to: Double
    let radius: CGFloat
    let width: CGFloat
    var inset: CGFloat = 0

    func path(in rect: CGRect) -> Path {
        Path { path in
            path.addArc(
                center: CGPoint(x: rect.midX, y: rect.midY), radius: radius,
                // One thing alone is a circle, and an arc has to go somewhere.
                startAngle: .degrees(from), endAngle: .degrees(max(to, from + 0.1)), clockwise: false
            )
        }
        .strokedPath(StrokeStyle(lineWidth: max(0, width - 2 * inset), lineCap: .round))
    }

    func inset(by amount: CGFloat) -> WheelBand {
        WheelBand(from: from, to: to, radius: radius, width: width, inset: inset + amount)
    }

    @MainActor func glass(at middle: CGPoint) -> some View {
        let side = 2 * radius + width
        return Color.clear
            .frame(width: side, height: side)
            .frostedGlass(in: self)
            .position(middle)
    }
}

/// The tool taken by a lean, beside the tip and away from the hand, gone again
/// on its own. With nothing to see, it is what says the lean was read.
private struct WheelLabel: View {
    let note: WheelNote?
    let isWheelShown: Bool
    let clear: UIEdgeInsets
    let size: CGSize

    @Environment(\.macaron) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown: WheelNote?
    @State private var labelSize = CGSize.zero

    /// Long enough to read a name.
    private static let stays: Duration = .seconds(1.1)

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            if let shown, !isWheelShown {
                label(shown)
                    .onGeometryChange(for: CGSize.self) { $0.size } action: { labelSize = $0 }
                    .offset(Self.place(labelSize, by: shown.tip, hand: shown.hand, in: size, clear: clear))
                    .transition(.appear(reduced: reduceMotion))
                    .id(shown.serial)
            }
        }
        .task(id: note?.serial) {
            guard let note else { return }
            withAnimation(MacaronCurve.motion(MacaronCurve.arrive, reduced: reduceMotion)) { shown = note }
            AccessibilityNotification.Announcement(note.title).post()
            try? await Task.sleep(for: Self.stays)
            guard !Task.isCancelled else { return }
            withAnimation(MacaronCurve.motion(MacaronCurve.leave, reduced: reduceMotion)) { shown = nil }
        }
    }

    private func label(_ note: WheelNote) -> some View {
        GlassCapsule {
            HStack(spacing: Spacing.s) {
                IconView(note.symbol).font(MacaronGlass.count)
                Text(note.title).font(MacaronGlass.count)
            }
            .foregroundStyle(theme.text.color)
            .padding(.horizontal, Spacing.s)
        }
        .environment(\.glassMetrics, .editor)
        .fixedSize()
        .accessibilityHidden(true)
    }

    /// Up and away from the hand, inside what the chrome leaves clear.
    static func place(_ label: CGSize, by tip: CGPoint, hand: WritingHand, in size: CGSize, clear: UIEdgeInsets) -> CGSize {
        let margin = Spacing.s
        let x = hand == .right ? tip.x - Spacing.xl - label.width : tip.x + Spacing.xl
        let y = tip.y - Spacing.xxxl - label.height
        let most = CGPoint(x: size.width - clear.right - margin - label.width, y: size.height - clear.bottom - margin - label.height)
        return CGSize(width: max(clear.left + margin, min(x, most.x)), height: max(clear.top + margin, min(y, most.y)))
    }
}

private extension WheelNote {
    var title: String { isLaser ? ChromeItem.laser.title : PencilTool(holding: tool).title }
    var symbol: Icon { isLaser ? .laser : PencilTool(holding: tool).symbol }
}

extension WheelItem {
    var title: String {
        switch self {
        case .pen: "Pen"
        case .tool(let tool): tool.title
        case .undo: "Undo"
        case .redo: "Redo"
        case .lastTool: "Last tool"
        case .ask: "Ask"
        case .laser: ChromeItem.laser.title
        }
    }

    /// Its icon where there is no pen in hand to be like.
    var symbol: Icon {
        switch self {
        case .pen: PencilTool.ink(.ball).symbol
        case .tool(let tool): tool.symbol
        case .undo: .undo
        case .redo: .redo
        case .lastTool: .history
        case .ask: .ask
        case .laser: .laser
        }
    }
}

private extension WheelPlace {
    /// The pen shows its kind, as the bar's does.
    var symbol: Icon {
        if case .pen = item, let tool { PencilTool(holding: tool).symbol } else { item.symbol }
    }
}

private extension WheelOption {
    var title: String {
        switch self {
        case .color(let color): color.spoken
        case .width(let width): width.name
        case .eraser(let mode): mode.name
        case .lasso(let shape): shape.name
        }
    }
}
