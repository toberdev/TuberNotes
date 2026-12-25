import SwiftUI
import TNModel
import UIKit

/// The eyedropper over the page: a loupe that goes where a finger or the
/// Pencil does, and a card that says what is under it and uses it
/// (`Docs/Contract.md`, *The eyedropper takes the color that is seen*). The
/// bars are away while it is up, so the page is all there is to point at.
struct EyedropperOverlay: View {
    let picture: CanvasPicture
    /// What stands over the canvas while it is up: the window's own insets,
    /// and a docked Ask pane.
    let clear: EdgeInsets
    /// The color to use, or nil to leave it.
    let done: (RGBA8?) -> Void

    @Environment(\.macaron) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Where on the canvas is read.
    @State private var point: CGPoint
    @State private var isCardUp = false
    @State private var isCopied = false
    @State private var cardHeight: CGFloat = 0

    init(picture: CanvasPicture, clear: EdgeInsets, done: @escaping (RGBA8?) -> Void) {
        self.picture = picture
        self.clear = clear
        self.done = done
        let size = picture.size
        _point = State(initialValue: CGPoint(
            x: (clear.leading + size.width - clear.trailing) / 2, y: size.height * 0.4
        ))
    }

    private var color: RGBA8 { picture.color(at: point) }

    var body: some View {
        ZStack {
            LoupeTouches(loupe: point, reach: Loupe.diameter / 2, height: picture.size.height) { move(to: $0) }
                .accessibilityHidden(true)
            Loupe(picture: picture, point: point)
                .position(point)
                .allowsHitTesting(false)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Loupe")
                .accessibilityValue(Text(verbatim: "\(color.spoken), \(name), \(source)"))
                .accessibilityActions {
                    Button("Move left") { step(-1, 0, by: Self.stride) }
                    Button("Move right") { step(1, 0, by: Self.stride) }
                    Button("Move up") { step(0, -1, by: Self.stride) }
                    Button("Move down") { step(0, 1, by: Self.stride) }
                }
            card
                .frame(maxWidth: Self.widest)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { cardHeight = $0 }
                .padding(.horizontal, MacaronGlass.margin)
                .padding(.vertical, MacaronGlass.margin)
                .padding(clear)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: isCardUp ? .top : .bottom)
            keys
        }
        .transition(.appear(reduced: reduceMotion))
        .task(id: isCopied) {
            guard isCopied else { return }
            try? await Task.sleep(for: .seconds(1.5))
            withAnimation(MacaronCurve.motion(MacaronCurve.control, reduced: reduceMotion)) { isCopied = false }
        }
    }

    // MARK: The card

    private static let widest: CGFloat = 340

    private var card: some View {
        VStack(spacing: Spacing.m) {
            HStack(spacing: Spacing.m) {
                let shape = RoundedRectangle(cornerRadius: MacaronRadius.tray, style: .continuous)
                shape.fill(color.color)
                    .overlay { shape.strokeBorder(theme.swatchRing, lineWidth: Macaron.line) }
                    .frame(width: 44, height: 44)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text(verbatim: name)
                        .font(Macaron.title(.body).monospacedDigit())
                        .foregroundStyle(theme.text.color)
                    Text(source)
                        .font(Macaron.body(.footnote))
                        .foregroundStyle(theme.muted.color)
                }
                .accessibilityElement(children: .combine)
                Spacer(minLength: 0)
                Keycap(isCopied ? "Copied" : "Copy color", icon: isCopied ? .check : .copy, fill: theme.chrome, style: .ghost, size: 44, action: copy)
            }
            HStack(spacing: Spacing.s) {
                button("Cancel", fill: theme.chrome) { end(with: nil) }
                button("Use this color", fill: theme.accent) { end(with: color) }
            }
        }
        .padding(MacaronRadius.groupInset)
        .glassPanel(radius: MacaronRadius.popover)
        .dynamicTypeSize(...Macaron.largestDenseText)
    }

    private func button(_ title: String, fill: RGBA8, action: @escaping () -> Void) -> some View {
        Keycap(fill: fill, size: CGSize(width: 0, height: 44), radius: MacaronRadius.group, action: action) {
            Text(title)
                .font(Macaron.title(.subheadline))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .padding(.horizontal, Spacing.m)
                .frame(maxWidth: .infinity)
        }
    }

    /// Six digits, as the field in every color picker has them.
    private var name: String { String(color.hex.dropFirst().prefix(6)) }

    /// Where the point is, which holds for ink over a photo too.
    private var source: String {
        switch picture.source(at: point) {
        case .photo: "On a photo"
        case .pdf: "On a PDF"
        case .page: "On the page"
        }
    }

    private func copy() {
        UIPasteboard.general.string = "#" + name
        withAnimation(MacaronCurve.motion(MacaronCurve.arrive, reduced: reduceMotion)) { isCopied = true }
    }

    private func end(with color: RGBA8?) {
        withAnimation(MacaronCurve.motion(MacaronCurve.leave, reduced: reduceMotion)) { done(color) }
    }

    // MARK: Moving

    /// Onto the canvas and clear of a docked pane; the card goes to the other
    /// end of the screen as the loupe comes near it.
    private func move(to next: CGPoint) {
        let size = picture.size
        point = CGPoint(
            x: min(max(next.x, clear.leading), size.width - clear.trailing - 1),
            y: min(max(next.y, 0), size.height - 1)
        )
        let near = cardHeight + 2 * MacaronGlass.margin + Loupe.diameter / 2
        let isUp = isCardUp ? point.y > clear.top + near : point.y > size.height - clear.bottom - near
        guard isUp != isCardUp else { return }
        withAnimation(MacaronCurve.motion(MacaronCurve.settle, reduced: reduceMotion)) { isCardUp = isUp }
    }

    /// Far enough that a page is crossed in a few moves.
    private static let stride: CGFloat = 24

    private func step(_ x: CGFloat, _ y: CGFloat, by distance: CGFloat) {
        move(to: CGPoint(x: point.x + x * distance, y: point.y + y * distance))
    }

    /// Return uses the color and Escape leaves it, as in any dialog, and the
    /// arrows go a pixel at a time.
    private var keys: some View {
        let pixel = 1 / picture.scale
        return ZStack {
            Button("Use this color") { end(with: color) }.keyboardShortcut(.defaultAction)
            Button("Cancel") { end(with: nil) }.keyboardShortcut(.cancelAction)
            Button("Left") { step(-1, 0, by: pixel) }.keyboardShortcut(.leftArrow, modifiers: [])
            Button("Right") { step(1, 0, by: pixel) }.keyboardShortcut(.rightArrow, modifiers: [])
            Button("Up") { step(0, -1, by: pixel) }.keyboardShortcut(.upArrow, modifiers: [])
            Button("Down") { step(0, 1, by: pixel) }.keyboardShortcut(.downArrow, modifiers: [])
        }
        .opacity(0)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The pixels round one point, large enough to tell apart, in a white rim.
/// The one in the middle, ringed, is the one that is read.
struct Loupe: View {
    let picture: CanvasPicture
    let point: CGPoint

    @Environment(\.macaron) private var theme

    /// Odd, so one is in the middle.
    static let across = 9
    static let cell: CGFloat = 18
    static let rim: CGFloat = 6
    static let diameter = CGFloat(across) * cell + 2 * rim

    var body: some View {
        let middle = picture.pixel(at: point)
        let half = Self.across / 2
        Canvas { context, _ in
            for row in 0..<Self.across {
                for column in 0..<Self.across {
                    // Past the edge there is nothing to pick.
                    let color = picture.color(x: middle.x + column - half, y: middle.y + row - half) ?? theme.ground
                    let cell = CGRect(x: CGFloat(column) * Self.cell, y: CGFloat(row) * Self.cell, width: Self.cell, height: Self.cell)
                    context.fill(Path(cell), with: .color(color.color))
                    context.stroke(Path(cell), with: .color(theme.paper.color.opacity(0.28)), lineWidth: 0.5)
                }
            }
            let ringed = CGRect(x: CGFloat(half) * Self.cell, y: CGFloat(half) * Self.cell, width: Self.cell, height: Self.cell)
            context.stroke(Path(ringed.insetBy(dx: -2, dy: -2)), with: .color(RGBA8.black.color.opacity(0.35)), lineWidth: 1)
            context.stroke(Path(ringed.insetBy(dx: -0.5, dy: -0.5)), with: .color(theme.paper.color), lineWidth: 2.5)
        }
        .frame(width: CGFloat(Self.across) * Self.cell, height: CGFloat(Self.across) * Self.cell)
        .clipShape(Circle())
        .padding(Self.rim)
        .background { Circle().fill(theme.paper.color) }
        .overlay { Circle().strokeBorder(theme.glassEdge, lineWidth: Macaron.line) }
        .background { GlassShadow(shape: Circle(), isLifted: true) }
    }
}

/// The touches the loupe goes with. One that lands on the loupe takes it from
/// where it is, so a finger beside the point can move it by a hair; anywhere
/// else brings it there, over a finger, which would hide it, and right at the
/// Pencil's tip.
struct LoupeTouches: UIViewRepresentable {
    let loupe: CGPoint
    let reach: CGFloat
    let height: CGFloat
    let moved: (CGPoint) -> Void

    /// How far over a finger the point is.
    static let lift: CGFloat = 96

    /// The point for a finger at `finger`. It comes down to the finger near
    /// the foot of the screen, which would be out of reach otherwise.
    static func point(over finger: CGPoint, height: CGFloat) -> CGPoint {
        let share = min(1, max(0, (height - finger.y) / (2 * lift)))
        return CGPoint(x: finger.x, y: finger.y - lift * share)
    }

    func makeUIView(context: Context) -> Catcher { Catcher() }

    func updateUIView(_ view: Catcher, context: Context) {
        view.loupe = loupe
        view.reach = reach
        view.height = height
        view.moved = moved
    }

    final class Catcher: UIView {
        var loupe = CGPoint.zero
        var reach: CGFloat = 0
        var height: CGFloat = 0
        var moved: (CGPoint) -> Void = { _ in }
        /// From the touch to the loupe, for one that took hold of it.
        private var hold: CGVector?

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
            guard let touch = touches.first else { return }
            let at = touch.preciseLocation(in: self)
            let from = CGVector(dx: loupe.x - at.x, dy: loupe.y - at.y)
            hold = touch.type != .pencil && hypot(from.dx, from.dy) <= reach ? from : nil
            follow(touch)
        }

        override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
            if let touch = touches.first { follow(touch) }
        }

        private func follow(_ touch: UITouch) {
            let at = touch.preciseLocation(in: self)
            if let hold {
                moved(CGPoint(x: at.x + hold.dx, y: at.y + hold.dy))
            } else {
                moved(touch.type == .direct ? LoupeTouches.point(over: at, height: height) : at)
            }
        }
    }
}
