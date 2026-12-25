import SwiftUI
import TNEditor
import TNModel

/// Another color, in the color menu's place: picked off a chart or the page,
/// and moved along a hue and a shade, with a line written in it to look at. It
/// is the same for a color being changed, and for how the highlighter lays one.
struct ColorMaker: View {
    let editor: EditorViewModel
    let use: ColorUse
    let menu: ColorMenu
    let columns: Int
    let back: () -> Void
    let pickFromPage: () -> Void
    /// How tall all of it is, to be given that much where there is room.
    let grow: (CGFloat) -> Void

    @Environment(\.macaron) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// What stands under what scrolls, so that the way to keep the color is in
    /// view in the shortest window.
    private static let footHeight = Spacing.s + ColorCell.side + ColorPanel.padding

    /// What was being made last, for the menu to slide away with once it is
    /// kept.
    @State private var last: ColorMenu.Making?

    private var making: ColorMenu.Making? { menu.making ?? last }

    var body: some View {
        if let making {
            VStack(spacing: 0) {
                header(making)
                    .padding(.horizontal, ColorPanel.padding)
                    .padding(.top, Spacing.s)
                    .frame(height: ColorPanel.head)
                ScrollView {
                    VStack(spacing: Spacing.s) {
                        chart(making)
                        VStack(spacing: 0) {
                            slider("Hue", making.mix.hue, along: ColorMix.hues, making) { $0.hue = $1 }
                            slider("Shade", making.mix.shade, along: making.mix.shadesOfIt, making) { $0.shade = $1 }
                        }
                        ColorSample(ink: ink(making), highlight: highlight(making), page: editor.pageAppearance, fill: editor.pageFill)
                        ColorSays(color: making.mix.color, advice: advice(making)) { better in
                            withAnimation(MacaronCurve.motion(MacaronCurve.control, reduced: reduceMotion)) { menu.mix { $0.pick(better) } }
                            tryOut()
                        }
                    }
                    .padding(.horizontal, ColorPanel.padding)
                    .padding(.top, Spacing.s)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { grow($0 + ColorPanel.head + Self.footHeight) }
                }
                .scrollBounceBehavior(.basedOnSize)
                foot(making)
                    .padding(.horizontal, ColorPanel.padding)
                    .padding(.bottom, ColorPanel.padding)
                    .frame(height: Self.footHeight, alignment: .bottom)
            }
            .onChange(of: menu.making, initial: true) { if let making = menu.making { last = making } }
        }
    }

    private var isHighlight: Bool { if case .highlight = making?.goal { true } else { false } }

    // MARK: The head

    private func header(_ making: ColorMenu.Making) -> some View {
        MenuHeader(title(making), back: back)
            .overlay(alignment: .trailing) {
                PanelButton(name: "Eyedropper", hint: "Takes a color from the page", icon: .eyedropper, action: pickFromPage)
                    .padding(.trailing, -Spacing.xs)
            }
            .frame(height: ColorCell.side)
    }

    private func title(_ making: ColorMenu.Making) -> String {
        switch making.goal {
        case .add(let id): "Add to \(menu.book.palette(id)?.name ?? "palette")"
        case .edit: "Edit color"
        case .highlight: "Edit highlight"
        }
    }

    // MARK: The chart

    /// Which of the chart's hues go in a window with no room for nine.
    private static let leftOut = [5, 2, 7]

    private func chart(_ making: ColorMenu.Making) -> some View {
        let gone = Self.leftOut.prefix(max(0, ColorChart.hues.count - columns))
        let hues = ColorChart.hues.indices.filter { !gone.contains($0) }
        let shape = RoundedRectangle(cornerRadius: ToolSettingsMetrics.groupRadius, style: .continuous)
        return Grid(horizontalSpacing: 0, verticalSpacing: 0) {
            ForEach(ColorChart.shadeNames.indices, id: \.self) { shade in
                GridRow {
                    ForEach(hues, id: \.self) { hue in
                        patch(ColorChart.hues[hue][shade], "\(ColorChart.hueNames[hue]), \(ColorChart.shadeNames[shade])", making)
                    }
                }
            }
        }
        .clipShape(shape)
        .overlay { shape.strokeBorder(theme.hairline, lineWidth: Macaron.line).allowsHitTesting(false) }
        .frame(maxWidth: .infinity)
    }

    private func patch(_ color: ToolColor, _ name: String, _ making: ColorMenu.Making) -> some View {
        let shown = shows(color), isChosen = making.mix.color == color
        return Button {
            withAnimation(MacaronCurve.motion(MacaronCurve.control, reduced: reduceMotion)) { menu.mix { $0.pick(color) } }
            tryOut()
        } label: {
            Rectangle()
                .fill(shown.color)
                .overlay {
                    if isChosen {
                        Circle()
                            .strokeBorder(theme.label(on: shown).color, lineWidth: Macaron.heldRing)
                            .frame(width: 22, height: 22)
                            .transition(.opacity)
                    }
                }
                .frame(width: ColorCell.side, height: ColorCell.side)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }

    /// A color on offer: as ink on the page, or washed as the highlighter would
    /// lay it, when it is a highlight that is being made.
    private func shows(_ color: ToolColor) -> RGBA8 {
        isHighlight ? ColorBook.onWhite(color).rgba : editor.pageAppearance.draws(color.rgba)
    }

    // MARK: The sliders

    private func slider(
        _ name: String, _ value: Double, along colors: [ToolColor], _ making: ColorMenu.Making, _ move: @escaping (inout ColorMix, Double) -> Void
    ) -> some View {
        ColorSlider(name: name, value: value, track: colors.map(shows), thumb: shows(making.mix.color)) { next in
            menu.mix { move(&$0, next) }
        } release: {
            tryOut()
        }
    }

    // MARK: Seen in use

    /// The line written: in the color, or, while its highlight is made, in the
    /// color that is highlighted.
    private func ink(_ making: ColorMenu.Making) -> ToolColor {
        if case .highlight(let color) = making.goal { color } else { making.mix.color }
    }

    private func highlight(_ making: ColorMenu.Making) -> ToolColor {
        if case .highlight = making.goal { making.mix.color } else { menu.book.highlight(of: making.mix.color) }
    }

    private func advice(_ making: ColorMenu.Making) -> EditorViewModel.HardToRead? {
        !isHighlight && use.isRead(editor) ? editor.hardToRead(making.mix.color) : nil
    }

    /// A selection shows the color as it is tried, once the finger has let go:
    /// each is a step to undo.
    private func tryOut() {
        guard use == .selection, !isHighlight, let color = menu.making?.mix.color else { return }
        editor.colorSelection(color)
    }

    // MARK: The foot

    private func foot(_ making: ColorMenu.Making) -> some View {
        HStack(spacing: Spacing.m) {
            switch making.goal {
            case .add(let id):
                growing(menu.book.palette(id)?.colors.map(\.color) ?? [])
                let isIn = menu.book.palette(id)?.holds(making.mix.color) == true
                PanelCap(title: isIn ? "Added" : "Add", isEnabled: !isIn) { keep() }
            case .edit(let old, _):
                HStack(spacing: Spacing.xs) {
                    dot(old)
                    IconView(.arrowRight).font(Macaron.body(.caption)).foregroundStyle(theme.muted.color).accessibilityHidden(true)
                    dot(making.mix.color)
                }
                Spacer(minLength: 0)
                PanelCap(title: "Save", isEnabled: making.mix.color != old) { finish() }
            case .highlight:
                Button {
                    withAnimation(MacaronCurve.motion(MacaronCurve.control, reduced: reduceMotion)) { menu.mixAutomatic() }
                } label: {
                    Text("Automatic")
                        .font(Macaron.body(.subheadline))
                        .foregroundStyle(making.isAutomatic ? theme.faint.color : theme.heldGlyph.color)
                        .frame(minHeight: ColorCell.side)
                        .contentShape(.rect)
                }
                .buttonStyle(PressGive())
                .disabled(making.isAutomatic)
                Spacer(minLength: 0)
                PanelCap(title: "Save", isEnabled: true) { finish() }
            }
        }
        .padding(.leading, Spacing.s)
    }

    private func dot(_ color: ToolColor) -> some View {
        Circle()
            .fill(shows(color).color)
            .overlay { Circle().strokeBorder(theme.swatchRing, lineWidth: Macaron.line) }
            .frame(width: 22, height: 22)
            .accessibilityHidden(true)
    }

    /// The end of the palette it goes into, the last ones where there is no room
    /// for all.
    private func growing(_ colors: [ToolColor]) -> some View {
        HStack(spacing: Spacing.xs) {
            ForEach(colors.suffix(columns - 1), id: \.self) { color in
                dot(color).transition(.appear(reduced: reduceMotion))
            }
        }
        .frame(maxWidth: .infinity, minHeight: ColorCell.side, alignment: .leading)
        .clipped()
    }

    private func keep() {
        withAnimation(MacaronCurve.motion(MacaronCurve.settle, reduced: reduceMotion)) { menu.keep(with: editor, for: use) }
    }

    private func finish() {
        withAnimation(MacaronCurve.motion(MacaronCurve.pane, reduced: reduceMotion)) { menu.keep(with: editor, for: use) }
    }
}

/// The one thing a panel is up to do, at its foot.
private struct PanelCap: View {
    let title: String
    let isEnabled: Bool
    let action: () -> Void

    @Environment(\.macaron) private var theme

    var body: some View {
        Keycap(fill: theme.accent, size: CGSize(width: 0, height: ColorCell.side), radius: MacaronRadius.group, isEnabled: isEnabled, action: action) {
            Text(title)
                .font(Macaron.title(.subheadline))
                .contentTransition(.opacity)
                .padding(.horizontal, Spacing.xl)
        }
    }
}

// MARK: - A slider over the colors it goes along

/// A track of colors and a thumb of the one it is at.
struct ColorSlider: View {
    let name: String
    let value: Double
    let track: [RGBA8]
    let thumb: RGBA8
    let move: (Double) -> Void
    let release: () -> Void

    @Environment(\.macaron) private var theme
    @Environment(\.layoutDirection) private var direction

    private static let knob: CGFloat = 32
    private static let bar: CGFloat = 26

    var body: some View {
        GeometryReader { proxy in
            let run = max(1, proxy.size.width - Self.knob)
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(LinearGradient(colors: track.map(\.color), startPoint: .leading, endPoint: .trailing))
                    .overlay { Capsule().strokeBorder(theme.hairline, lineWidth: Macaron.line) }
                    .frame(height: Self.bar)
                Circle()
                    .fill(thumb.color)
                    .overlay { Circle().strokeBorder(theme.paper.color, lineWidth: 3) }
                    .overlay { Circle().strokeBorder(theme.swatchRing, lineWidth: Macaron.line) }
                    .frame(width: Self.knob, height: Self.knob)
                    .background { GlassShadow(shape: Circle(), isLifted: false) }
                    .offset(x: value * run)
            }
            .frame(height: ColorCell.side)
            .contentShape(.rect)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { move(min(max((along($0.location.x, proxy.size.width) - Self.knob / 2) / run, 0), 1)) }
                    .onEnded { _ in release() }
            )
        }
        .frame(height: ColorCell.side)
        .accessibilityRepresentation {
            Slider(value: Binding { value } set: { move($0); release() }, in: 0...1, step: 0.05) { Text(name) }
                .accessibilityValue(thumb.spoken)
        }
    }

    private func along(_ x: CGFloat, _ width: CGFloat) -> CGFloat { direction == .rightToLeft ? width - x : x }
}

// MARK: - A line in it

/// A line written in a color, half of it on its own highlight, on the paper of
/// the page in hand.
private struct ColorSample: View {
    let ink: ToolColor
    let highlight: ToolColor
    let page: PageAppearance
    let fill: RGBA8

    @Environment(\.macaron) private var theme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: ToolSettingsMetrics.groupRadius, style: .continuous)
        Canvas { context, size in
            let zoom = ToolSettingsMetrics.pageScale * 1.6
            var pen = InkKind.ball.pen(InkPreset(.ball, color: ink, width: .thick))
            pen.color = page.draws(pen)
            var band = Path()
            band.move(to: CGPoint(x: size.width * 0.52, y: size.height / 2))
            band.addLine(to: CGPoint(x: size.width - 32, y: size.height / 2))
            context.stroke(
                band, with: .color(highlight.rgba.color.opacity(PenKind.highlighterOpacity)),
                style: StrokeStyle(lineWidth: size.height * 0.62, lineCap: .round)
            )
            context.fill(StrokePreview.path(StrokePreview.triangles(pen, in: size, zoom: zoom)), with: .color(pen.color.color))
        }
        .frame(height: 56)
        .background(fill.color, in: shape)
        .overlay { shape.strokeBorder(theme.hairline, lineWidth: Macaron.line) }
        .clipShape(shape)
        .accessibilityHidden(true)
    }
}

/// What the color is called, or, where it would be hard to read, that and the
/// way out of it. One line either way, so nothing moves as it changes.
private struct ColorSays: View {
    let color: ToolColor
    let advice: EditorViewModel.HardToRead?
    let use: (ToolColor) -> Void

    @Environment(\.macaron) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: Spacing.s) {
            Text(advice == nil ? color.spoken.prefix(1).uppercased() + color.spoken.dropFirst() : "Hard to read on this paper")
                .font(Macaron.body(.footnote))
                .foregroundStyle(theme.muted.color)
                .lineLimit(1)
                .contentTransition(.opacity)
            Spacer(minLength: 0)
            if let advice {
                Button { use(advice.better) } label: {
                    Text(advice.isDarker ? "Use darker" : "Use lighter")
                        .font(Macaron.body(.footnote))
                        .foregroundStyle(theme.heldGlyph.color)
                        .fixedSize()
                        .frame(minHeight: ColorCell.side)
                        .contentShape(.rect)
                }
                .buttonStyle(PressGive())
                .transition(.opacity)
            }
        }
        .padding(.horizontal, Spacing.s)
        .frame(height: 32)
        .animation(MacaronCurve.motion(MacaronCurve.control, reduced: reduceMotion), value: advice == nil)
    }
}
