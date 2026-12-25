import SwiftUI
import TNModel

/// The light that travels round the composer while an answer is worked on: a
/// short run of the pen's inks along its edge, bright near the front and
/// gone at the back. The lasso a question is about has the same light
/// (`LassoLight`). There is nothing at rest. With less motion it is a
/// still, even line.
///
/// One canvas draws it, three strokes to a frame, and it is only on screen
/// while there is an answer to wait for.
struct AskBeam: View {
    let radius: CGFloat

    @Environment(\.macaron) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// How long once round takes, in seconds.
    static let lap: TimeInterval = 3
    /// How much of the way round is lit.
    static let length = 0.42
    /// How far past the edge the light falls.
    private static let reach: CGFloat = 3
    /// The strokes, widest first: the falloff, and the line itself.
    private static let strokes: [(width: CGFloat, opacity: Double)] = [(6, 0.10), (3.5, 0.20), (1.5, 1)]

    var body: some View {
        if reduceMotion {
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .strokeBorder(theme.accent.color.opacity(0.7), lineWidth: Macaron.line)
                .allowsHitTesting(false)
        } else {
            let inks = theme.lights
            TimelineView(.animation(minimumInterval: 1.0 / 60)) { context in
                let turn = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: Self.lap) / Self.lap
                Canvas { canvas, size in
                    let edge = CGRect(origin: .zero, size: size).insetBy(dx: Self.reach + Macaron.line / 2, dy: Self.reach + Macaron.line / 2)
                    let light = Self.light(front: turn, round: edge, radius: radius, inks: inks)
                    let path = RoundedRectangle(cornerRadius: radius, style: .continuous).path(in: edge)
                    for stroke in Self.strokes {
                        canvas.opacity = stroke.opacity
                        canvas.stroke(
                            path,
                            with: .conicGradient(light.gradient, center: CGPoint(x: edge.midX, y: edge.midY), angle: light.start),
                            lineWidth: stroke.width
                        )
                    }
                }
            }
            .padding(-Self.reach)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    /// The light with its front `front` of the way round `rect`, as a
    /// gradient about its middle. Each stop is placed by how far along the
    /// edge it is and then turned into an angle, so the light goes at one
    /// speed: turned at one speed instead, it would race along the long
    /// sides and crawl down the short ones.
    static func light(front: Double, round rect: CGRect, radius: CGFloat, inks: [RGBA8]) -> (gradient: Gradient, start: Angle) {
        let steps = 24
        func angle(_ turn: Double) -> Double {
            let point = point(turn, round: rect, radius: radius)
            return atan2(point.y - rect.midY, point.x - rect.midX) / (2 * .pi)
        }
        let start = angle(front - length)
        var stops: [Gradient.Stop] = []
        var last = 0.0
        for step in 0...steps {
            let along = Double(step) / Double(steps)
            var place = angle(front - length * (1 - along)) - start
            place -= place.rounded(.down)
            // The first is at the start, whichever side of it it rounds to.
            place = step == 0 ? 0 : max(last, place)
            last = place
            let inkAt = along * Double(inks.count - 1)
            let index = min(Int(inkAt), max(inks.count - 2, 0))
            let ink = inks.count > 1 ? Theme.mix(inks[index], toward: inks[index + 1], inkAt - Double(index)) : inks[0]
            let glow = min(1, along / 0.7) * min(1, (1 - along) / 0.12)
            stops.append(Gradient.Stop(color: ink.color.opacity(glow), location: place))
        }
        return (Gradient(stops: stops), .radians(start * 2 * .pi))
    }

    /// The point `turn` of the way round a rounded rectangle, clockwise from
    /// the start of its top edge.
    static func point(_ turn: Double, round rect: CGRect, radius: CGFloat) -> CGPoint {
        let r = min(radius, rect.width / 2, rect.height / 2)
        let across = rect.width - 2 * r, down = rect.height - 2 * r, corner = .pi * r / 2
        var left = (turn - turn.rounded(.down)) * (2 * across + 2 * down + 4 * corner)
        func arc(_ x: CGFloat, _ y: CGFloat, from start: Double) -> CGPoint {
            let angle = start + left / max(r, 0.001)
            return CGPoint(x: x + r * cos(angle), y: y + r * sin(angle))
        }
        if left <= across { return CGPoint(x: rect.minX + r + left, y: rect.minY) }
        left -= across
        if left <= corner { return arc(rect.maxX - r, rect.minY + r, from: -.pi / 2) }
        left -= corner
        if left <= down { return CGPoint(x: rect.maxX, y: rect.minY + r + left) }
        left -= down
        if left <= corner { return arc(rect.maxX - r, rect.maxY - r, from: 0) }
        left -= corner
        if left <= across { return CGPoint(x: rect.maxX - r - left, y: rect.maxY) }
        left -= across
        if left <= corner { return arc(rect.minX + r, rect.maxY - r, from: .pi / 2) }
        left -= corner
        if left <= down { return CGPoint(x: rect.minX, y: rect.maxY - r - left) }
        left -= down
        return arc(rect.minX + r, rect.minY + r, from: .pi)
    }
}
