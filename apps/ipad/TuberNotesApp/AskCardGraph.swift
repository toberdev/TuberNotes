import SwiftUI
import TNAssistant
import TNModel
import UIKit

/// Curves over a grid, in the pen inks: a touch reads a point off the
/// nearest, and a slider moves the one letter they share.
struct GraphCard: View {
    let graph: AskCard.Graph
    let use: AskCardUse

    @Environment(\.macaron) private var theme
    @Environment(\.isCardPrint) private var isPrint

    /// The curve being read, and where along it.
    @State private var reading: Reading?

    private struct Reading: Equatable {
        let curve: Int
        let x: Double
    }

    private static let height: CGFloat = 208

    private var xs: ClosedRange<Double> { graph.xFrom...graph.xTo }
    private var ys: ClosedRange<Double> { graph.yFrom...graph.yTo }

    var body: some View {
        // Read here, so the plot is drawn again as the slider moves.
        let letter = use.letter
        let formulas = graph.curves.map { try? Formula($0.formula, letter: graph.slider?.letter.first) }
        VStack(alignment: .leading, spacing: Spacing.s) {
            GeometryReader { proxy in
                let plot = GraphPlot(size: proxy.size, xs: xs, ys: ys)
                Canvas { context, _ in
                    draw(formulas, letter: letter, in: plot, on: &context)
                }
                .overlay { mark(formulas, letter: letter, in: plot) }
                .contentShape(.rect)
                .gesture(SpatialTapGesture().onEnded { tap(at: $0.location, formulas, letter: letter, in: plot) })
                .gesture(SidewaysDrag { point, isStart in
                    let curve = isStart ? nil : reading?.curve
                    read(at: point, on: curve, formulas, letter: letter, in: plot)
                })
            }
            .frame(height: Self.height)
            .accessibilityElement()
            .accessibilityLabel("Graph of \(graph.curves.map(\.label).joined(separator: ", "))")
            legend
            if let slider = graph.slider, !isPrint { self.slider(slider) }
        }
        .padding(Spacing.m)
    }

    // MARK: Drawing

    private func draw(_ formulas: [Formula?], letter: Double, in plot: GraphPlot, on context: inout GraphicsContext) {
        let area = plot.area
        for value in plot.xTicks.values {
            let x = plot.x(value)
            context.stroke(line(CGPoint(x: x, y: area.minY), CGPoint(x: x, y: area.maxY)), with: .color(value == 0 ? theme.edge : theme.hairline), lineWidth: Macaron.line)
            let label = context.resolve(Text(plot.xTicks.words(value)).font(Macaron.body(.caption2).monospacedDigit()).foregroundStyle(theme.muted.color))
            let half = label.measure(in: plot.size).width / 2
            context.draw(label, at: CGPoint(x: min(max(x, half), plot.size.width - half), y: plot.size.height), anchor: .bottom)
        }
        for value in plot.yTicks.values {
            let y = plot.y(value)
            context.stroke(line(CGPoint(x: area.minX, y: y), CGPoint(x: area.maxX, y: y)), with: .color(value == 0 ? theme.edge : theme.hairline), lineWidth: Macaron.line)
            let label = context.resolve(Text(plot.yTicks.words(value)).font(Macaron.body(.caption2).monospacedDigit()).foregroundStyle(theme.muted.color))
            let half = label.measure(in: plot.size).height / 2
            context.draw(label, at: CGPoint(x: area.minX - Spacing.xs, y: max(y, half)), anchor: .trailing)
        }
        context.clip(to: Path(area))
        let inks = theme.cardInks
        // The main curve is drawn last, over the others.
        for (index, formula) in formulas.enumerated().reversed() {
            guard let formula else { continue }
            var path = Path()
            for line in formula.lines(x: xs, y: ys, size: (area.width, area.height), letter: letter) {
                path.addLines(line.map { plot.point($0) })
            }
            context.stroke(path, with: .color(inks[index % inks.count].color), style: StrokeStyle(lineWidth: Self.stroke, lineCap: .round, lineJoin: .round))
        }
    }

    private static let stroke = Spacing.xxs

    private func line(_ from: CGPoint, _ to: CGPoint) -> Path {
        Path { $0.move(to: from); $0.addLine(to: to) }
    }

    // MARK: Reading a point

    /// The point being read: a dot on its curve, and its numbers above it,
    /// or below where there is no room above.
    @ViewBuilder private func mark(_ formulas: [Formula?], letter: Double, in plot: GraphPlot) -> some View {
        if let reading, !isPrint, let y = formulas[reading.curve]?.value(at: reading.x, letter: letter), ys.contains(y) {
            let at = plot.point(CurvePoint(x: reading.x, y: y))
            let ink = theme.cardInks[reading.curve % theme.cardInks.count]
            Circle()
                .fill(ink.color)
                .strokeBorder(theme.askCard.color, lineWidth: Macaron.heldRing)
                .frame(width: Spacing.m, height: Spacing.m)
                .position(at)
            Text("(\(plot.xTicks.reading(reading.x)), \(plot.yTicks.reading(y)))")
                .font(Macaron.title(.caption).monospacedDigit())
                .foregroundStyle(theme.text.color)
                .padding(.horizontal, Spacing.s)
                .frame(height: 24)
                .macaronSurface(theme.askCard, radius: MacaronRadius.tile)
                .fixedSize()
                .modifier(Beside(point: at, room: plot.size))
        }
    }

    /// A tap reads the point under it, and one on the point being read puts
    /// it away.
    private func tap(at point: CGPoint, _ formulas: [Formula?], letter: Double, in plot: GraphPlot) {
        if let reading, let y = formulas[reading.curve]?.value(at: reading.x, letter: letter) {
            let at = plot.point(CurvePoint(x: reading.x, y: y))
            if hypot(at.x - point.x, at.y - point.y) < 22 { return self.reading = nil }
        }
        read(at: point, on: nil, formulas, letter: letter, in: plot)
    }

    /// Reads `curve`, or the one nearest the finger, straight above or below
    /// it. A curve with no point there keeps the last one it had.
    private func read(at point: CGPoint, on curve: Int?, _ formulas: [Formula?], letter: Double, in plot: GraphPlot) {
        let x = plot.value(atX: point.x)
        let candidates: [(curve: Int, away: CGFloat)] = formulas.indices.compactMap { index in
            guard curve == nil || curve == index, let y = formulas[index]?.value(at: x, letter: letter), ys.contains(y) else { return nil }
            return (index, abs(plot.y(y) - point.y))
        }
        guard let nearest = candidates.min(by: { $0.away < $1.away }) else { return }
        reading = Reading(curve: nearest.curve, x: x)
    }

    // MARK: Under the plot

    /// Each curve's name by its ink, and in a print, which has no slider,
    /// where the letter was.
    private var legend: some View {
        MacaronRun {
            ForEach(graph.curves.indices, id: \.self) { index in
                HStack(spacing: Spacing.xs) {
                    Capsule()
                        .fill(theme.cardInks[index % theme.cardInks.count].color)
                        .frame(width: Spacing.m, height: Self.stroke)
                    Text(graph.curves[index].label)
                        .font(Macaron.body(.footnote))
                        .foregroundStyle(theme.text.color)
                }
                .padding(.trailing, Spacing.s)
            }
            if let slider = graph.slider, isPrint {
                Text(words(slider)).font(Macaron.body(.footnote)).foregroundStyle(theme.muted.color)
            }
        }
    }

    private func slider(_ slider: AskCard.Graph.Slider) -> some View {
        let step = GraphStep(across: slider.to - slider.from)
        return HStack(spacing: Spacing.m) {
            // As wide as it gets, so the track stays put as the digits change.
            ZStack(alignment: .leading) {
                ForEach([slider.from, slider.to], id: \.self) { Text("\(slider.letter) = \(step.words($0))").hidden() }
                Text(words(slider))
            }
            .font(Macaron.title(.footnote).monospacedDigit())
            .foregroundStyle(theme.text.color)
            .accessibilityHidden(true)
            Slider(
                value: Binding { use.letter } set: { use.letter = min(max(step.snap($0), slider.from), slider.to) },
                in: slider.from...slider.to
            ) { Text(slider.letter) }
                // The knob says where it is; the track is one gray, as the mock's.
                .tint(theme.segment.color)
                .controlSize(.small)
                .accessibilityValue(step.words(use.letter))
                .frame(minHeight: 44)
        }
        .padding(.vertical, -Spacing.s)
    }

    private func words(_ slider: AskCard.Graph.Slider) -> String {
        "\(slider.letter) = \(GraphStep(across: slider.to - slider.from).words(use.letter))"
    }
}

/// Puts a small label above a point, or below it where the top is too near,
/// and never past the sides.
private struct Beside: ViewModifier {
    let point: CGPoint
    let room: CGSize

    @State private var size = CGSize.zero

    func body(content: Content) -> some View {
        let half = size.width / 2, off = size.height / 2 + Spacing.m
        content
            .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
            .position(
                x: min(max(point.x, half), room.width - half),
                y: point.y - off - size.height / 2 < 0 ? point.y + off : point.y - off
            )
    }
}

// MARK: - The numbers of it

/// Where a graph's values fall in the space it is drawn in: the plot, and
/// room for the numbers to its left and under it.
struct GraphPlot {
    let size: CGSize
    let area: CGRect
    let xs: ClosedRange<Double>
    let ys: ClosedRange<Double>
    let xTicks: GraphTicks
    let yTicks: GraphTicks

    init(size: CGSize, xs: ClosedRange<Double>, ys: ClosedRange<Double>) {
        self.size = size
        self.xs = xs
        self.ys = ys
        xTicks = GraphTicks(over: xs, about: 6)
        let yTicks = GraphTicks(over: ys, about: 5)
        self.yTicks = yTicks
        let digits = yTicks.values.map { yTicks.words($0).count }.max() ?? 1
        // Caption 2's figures are about 7 points wide.
        let gutter = CGFloat(digits) * 7 + Spacing.xs
        area = CGRect(x: gutter, y: Spacing.xs, width: max(1, size.width - gutter), height: max(1, size.height - Spacing.xs - Spacing.l))
    }

    func x(_ value: Double) -> CGFloat {
        area.minX + area.width * CGFloat((value - xs.lowerBound) / (xs.upperBound - xs.lowerBound))
    }

    func y(_ value: Double) -> CGFloat {
        area.maxY - area.height * CGFloat((value - ys.lowerBound) / (ys.upperBound - ys.lowerBound))
    }

    func point(_ point: CurvePoint) -> CGPoint { CGPoint(x: x(point.x), y: y(point.y)) }

    /// The value under a finger, on a grid line when it is nearly on one, so
    /// a whole number can be read.
    func value(atX x: CGFloat) -> Double {
        let share = Double(min(max(x, area.minX), area.maxX) - area.minX) / Double(area.width)
        let free = xs.lowerBound + share * (xs.upperBound - xs.lowerBound)
        guard let near = xTicks.values.min(by: { abs($0 - free) < abs($1 - free) }), abs(self.x(near) - x) < 4 else { return free }
        return near
    }
}

/// The round numbers along an axis.
struct GraphTicks {
    let values: [Double]
    private let step: Double

    /// About `count` of them, 1, 2 or 5 times a power of ten apart.
    init(over range: ClosedRange<Double>, about count: Int) {
        let rough = (range.upperBound - range.lowerBound) / Double(count)
        let power = pow(10, log10(rough).rounded(.down))
        let step = [1, 2, 5, 10].map { $0 * power }.first { $0 >= rough * 0.999 } ?? 10 * power
        self.step = step
        let first = (range.lowerBound / step - 1e-6).rounded(.up), last = (range.upperBound / step + 1e-6).rounded(.down)
        values = first > last ? [] : stride(from: first, through: last, by: 1).map { $0 * step }
    }

    func words(_ value: Double) -> String { value == 0 ? "0" : GraphStep.words(value, places: GraphStep.places(of: step)) }
    /// A value read off the curve: two figures finer than the grid.
    func reading(_ value: Double) -> String { GraphStep.words(value, places: GraphStep.places(of: step) + 2, trimmed: true) }
}

/// The step a slider moves by: a power of ten, fine enough to slide and
/// coarse enough to read.
struct GraphStep {
    let step: Double

    init(across width: Double) {
        step = pow(10, (log10(width / 25) + 1e-9).rounded(.down))
    }

    func snap(_ value: Double) -> Double { (value / step).rounded() * step }
    func words(_ value: Double) -> String { Self.words(value, places: Self.places(of: step)) }

    /// How many decimal places tell two multiples of `step` apart.
    static func places(of step: Double) -> Int { min(12, max(0, Int((-log10(step) - 1e-9).rounded(.up)))) }

    static func words(_ value: Double, places: Int, trimmed: Bool = false) -> String {
        // Past a million, or a millionth, as a power of ten.
        let size = abs(value)
        if size >= 1e6 || places > 6 { return value.formatted(.number.notation(.scientific).precision(.significantDigits(1...3))) }
        let zero = value.rounded(toPlaces: places) == 0
        return (zero ? 0 : value).formatted(.number.grouping(.never).precision(.fractionLength(trimmed ? 0...places : places...places)))
    }
}

private extension Double {
    func rounded(toPlaces places: Int) -> Double {
        let scale = pow(10, Double(places))
        return (self * scale).rounded() / scale
    }
}

// MARK: - Dragging along

/// A finger drawn sideways along something, which reads it as it goes. A
/// drag up or down is the conversation's, and scrolls it: SwiftUI's drag
/// takes both.
struct SidewaysDrag: UIGestureRecognizerRepresentable {
    /// Where the finger is, and whether it has only now begun.
    let moved: (_ point: CGPoint, _ isStart: Bool) -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        return pan
    }

    func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
        switch pan.state {
        case .began: moved(context.converter.localLocation, true)
        case .changed: moved(context.converter.localLocation, false)
        default: break
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer else { return true }
            let velocity = pan.velocity(in: pan.view)
            return abs(velocity.x) > abs(velocity.y)
        }
    }
}
