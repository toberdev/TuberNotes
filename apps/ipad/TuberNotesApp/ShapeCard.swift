import SwiftUI
import TNCore
import TNEditor
import TNModel

/// What a selected shape or arrow looks like, at the foot of the page while it
/// is selected and for nothing else: a shape's fill, its border and how the
/// next arrow from it goes; an arrow's color, its line and how it goes. What
/// is chosen is seen on the page at once, and the next one looks the same.
struct ShapeCard: View {
    let editor: EditorViewModel
    let selection: StyledSelection
    /// The room there is for it.
    let width: CGFloat

    @Environment(\.macaron) private var theme
    /// The color menu is out, for one or the other.
    @State private var choosing: ColorUse?

    static let widest: CGFloat = 560
    private static let radius: CGFloat = 28
    private static let label: CGFloat = 64

    /// A window with no room for colors and lines side by side.
    private var isNarrow: Bool { width < 480 }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let shape = selection.layer.shape {
                row("Fill") {
                    let fills = ShapeLayer.fills.map { (name: $0.name, color: $0.color) }
                    let own = shape.fill.flatMap { fill in fills.contains { $0.color == fill } ? nil : fill }
                    HStack(spacing: 0) {
                        swatch(nil, "None", isChosen: shape.fill == nil) { editor.restyle(.fill(nil)) }
                        swatches(fills + (own.map { [(name: ToolColor(rgba: $0).spoken, color: $0)] } ?? []), chosen: shape.fill, for: .fill)
                    }
                }
                line("Border", shape.border, shape.line)
                row("Arrows") { ways(editor.palette.arrowLook) }
            } else if let arrow = selection.layer.arrow, let look = selection.layer.arrowLook {
                line("Color", arrow.color, arrow.line)
                row("Arrow") { ways(look) }
            }
        }
        .padding(.vertical, Spacing.s)
        .padding(.horizontal, isNarrow ? Spacing.m : Spacing.l)
        .frame(width: min(width, Self.widest))
        .environment(\.glassMetrics, .editor)
        .glassPanel(radius: Self.radius)
        .macaronDenseText()
        .accessibilityElement(children: .contain)
        .accessibilityLabel(selection.layer.shape == nil ? "Arrow" : "Shape")
    }

    /// The colors and the three lines, beside each other or one under the
    /// other.
    @ViewBuilder private func line(_ name: String, _ color: RGBA8, _ look: LineLook) -> some View {
        // The toolbar's, and its own when it is not one of them.
        let toolbar = editor.colors.toolbar.map(\.color), own = ToolColor(rgba: color)
        let picker = swatches((toolbar + (toolbar.contains(own) ? [] : [own])).map { (name: $0.spoken, color: $0.rgba) }, chosen: color, for: .line)
        let looks = GlassTrack {
            ForEach(LineLook.allCases, id: \.self) { way in
                GlassPictureSegment(name: way.name, isChosen: way == look) { editor.restyle(.line(way)) } picture: { LineSample(look: way) }
            }
        }
        if isNarrow {
            row(name) { picker }
            row("Line") { looks }
        } else {
            row(name) {
                picker
                looks.padding(.leading, Spacing.l)
            }
        }
    }

    private func ways(_ look: ArrowLook) -> some View {
        HStack(spacing: Spacing.s) {
            GlassTrack {
                ForEach(ArrowRoute.allCases, id: \.self) { route in
                    GlassPictureSegment(name: route.name, isChosen: route == look.route) { editor.restyle(.route(route)) } picture: {
                        ArrowSample(route: route, isTwoHeaded: false)
                    }
                }
            }
            GlassControl(name: "Heads at both ends", isHeld: look.isTwoHeaded, held: .choice) { editor.restyle(.twoHeaded(!look.isTwoHeaded)) } label: {
                ArrowSample(route: .straight, isTwoHeaded: true, length: 24)
            }
        }
    }

    private func row(_ name: String, @ViewBuilder _ content: () -> some View) -> some View {
        HStack(spacing: 0) {
            Text(name)
                .font(Macaron.body(.subheadline))
                .foregroundStyle(theme.muted.color)
                .frame(width: isNarrow ? 52 : Self.label, alignment: .leading)
                .accessibilityHidden(true)
            content()
            Spacer(minLength: 0)
        }
        .frame(minHeight: 48)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(name)
    }

    /// A color each as the page draws it, ringed when it is the one, and the way
    /// to the rest.
    private func swatches(_ colors: [(name: String, color: RGBA8)], chosen: RGBA8?, for use: ColorUse) -> some View {
        HStack(spacing: 0) {
            ForEach(colors, id: \.color) { name, color in
                let color = ToolColor(rgba: color)
                swatch(use.shows(color, with: editor), name, isChosen: color.rgba == chosen) { use.take(color, with: editor) }
            }
            GlassControl(name: "Colors", isHeld: choosing == use, held: .choice) { choosing = use } label: {
                IconView(.palette).font(GlassMetrics.editor.icon)
            }
            .frostedPopover(isPresented: Binding { choosing == use } set: { if !$0 { choosing = nil } }, arrowEdge: .bottom) {
                ColorPanel(editor: editor, use: use) { choosing = nil }
            }
        }
    }

    private func swatch(_ color: RGBA8?, _ name: String, isChosen: Bool, choose: @escaping () -> Void) -> some View {
        Button(action: choose) {
            ZStack {
                Circle().fill(color?.color ?? .clear)
                Circle().strokeBorder(theme.swatchRing, lineWidth: Macaron.line)
                if color == nil { Slash().stroke(theme.muted.color, lineWidth: Macaron.dashLine).padding(Spacing.xs) }
            }
            .frame(width: 24, height: 24)
            .padding(Spacing.xs)
            .overlay { if isChosen { Circle().strokeBorder(theme.accent.color, lineWidth: Macaron.heldRing) } }
            .frame(minWidth: 30, maxWidth: 44, minHeight: 44)
            .contentShape(.rect)
        }
        .buttonStyle(PressGive())
        .accessibilityLabel(name)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}

/// From the top right to the bottom left, for no color.
private struct Slash: Shape {
    func path(in rect: CGRect) -> Path {
        Path { path in
            path.move(to: CGPoint(x: rect.maxX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        }
    }
}

/// A border's line or a pen's, as the page draws a border.
struct LineSample: View {
    let look: LineLook

    var body: some View {
        Path { path in
            path.move(to: CGPoint(x: 1, y: 6))
            path.addLine(to: CGPoint(x: 35, y: 6))
        }
        .stroke(.foreground, style: StrokeStyle(lineWidth: ShapeLayer.weight, lineCap: look == .solid ? .butt : .round, dash: look.dashes(for: ShapeLayer.weight)))
        .frame(width: 36, height: 12)
    }
}

/// An arrow, by the page's own drawing of one.
struct ArrowSample: View {
    let route: ArrowRoute
    let isTwoHeaded: Bool
    var length: CGFloat = 38
    var line = LineLook.solid

    var body: some View {
        let course = arrow.course
        ZStack {
            Path(course.line).stroke(
                .foreground, style: StrokeStyle(lineWidth: ShapeLayer.weight * scale, lineCap: line == .solid ? .butt : .round, dash: line.dashes(for: ShapeLayer.weight * scale))
            )
            Path(course.heads).fill(.foreground)
        }
        .frame(width: length, height: 20)
    }

    /// Smaller than on a page, in so little room.
    private var scale: Double { length < 60 ? 0.8 : 1 }

    private var arrow: ArrowLayer {
        let rise: Double = switch route {
        case .straight: 0
        case .curved, .stepped: 5
        }
        // Out one side and in at the other, so a curve is an S and a step
        // turns twice.
        func end(_ x: Double, _ y: Double, way: Double) -> ArrowEnd {
            ArrowEnd(at: PagePoint(x: x, y: y), hold: route == .straight ? nil : .init(layer: LayerID(), side: .left, way: way))
        }
        return ArrowLayer(
            from: end(1, 10 + rise, way: 0), to: end(Double(length) - 1, 10 - rise, way: 180),
            ArrowLook(line: line, route: route, isTwoHeaded: isTwoHeaded), scale: scale
        )
    }
}
