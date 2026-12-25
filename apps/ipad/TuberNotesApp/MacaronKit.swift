import SwiftUI
import TNCore
import TNModel
import UIKit

/// The measurements the chrome fixes and no theme may touch.
///
/// The look is a web control panel's, carried over to the iPad: a hairline
/// ring rather than a border, small soft shadows that only say what floats,
/// an 8pt radius on every control, and the system face at the weights a
/// dashboard sets its words in. Nothing stands on a wall, and nothing is
/// outlined in a colour of its own: a ring is the ink, faded.
extension Macaron {
    /// The ring round a control, a card or a field, and every divider.
    static let line: CGFloat = 1
    /// A page's margin, and what separates one block of a page from the next.
    static let inset = Spacing.l
    /// A control: a button, an icon button, a tab.
    static let chip: CGFloat = 34
    static let swatch: CGFloat = 22
    /// The frame a held swatch's second ring fits in, and the size of the
    /// small square badges that sit on a cover.
    static let heldSwatch: CGFloat = 26
    static let shell: CGFloat = 46
    /// Round a control on a floating surface such as a banner, so a 28 cap
    /// stands in a surface a whole touch tall.
    static let shellPadding = Spacing.s
    /// The names these corners had before `MacaronRadius`; each is one of
    /// its radii, and a new corner names the radius itself.
    static let shellRadius = MacaronRadius.tray
    static let chipRadius = MacaronRadius.control
    static let swatchRadius = MacaronRadius.tile
    static let seatRadius = MacaronRadius.tray
    static let bubbleRadius = MacaronRadius.tray
    static let divider = CGSize(width: 1, height: 20)
    static let rowGap = Spacing.s
    static let columnGap = Spacing.s
    /// One tile of the transparency grid behind an image.
    static let transparencyTile = Color.primary.opacity(0.12)
    static let cutoutShade = Color.black.opacity(0.58)
    static let cutoutScanShadow = Color.black.opacity(0.30)
    static let cutoutScanHighlight = Color.white.opacity(0.32)
    static let cutoutSecondaryText: HierarchicalShapeStyle = .secondary
    static let cutoutControlsWidth: CGFloat = 560
    static let cutoutInitialControlsHeight: CGFloat = 160
    static let cutoutModelPickerWidth: CGFloat = 288
    static let cutoutValueWidth: CGFloat = 64
    // Cropping a photo. What is cut away is shaded whatever the theme, since
    // it is the photo that is darkened.
    static let cropShade = Color(red: 20 / 255, green: 24 / 255, blue: 32 / 255).opacity(0.55)
    static let cropLine = Color.white.opacity(0.75)
    static let cropMark = Color.white
    static let cropEdge = Color.black.opacity(0.6)
    static let cropBracket: CGFloat = 5
    static let cropBarWidth: CGFloat = 680
    static let cropBarHeight: CGFloat = 44
    static let cropColumnWidth: CGFloat = 320
    static let cropColumnHeight: CGFloat = 3 * 44 + 2 * Spacing.m
    /// How far out a side or a corner is taken from, and how small the box may
    /// be pulled in one drag.
    static let cropReach: CGFloat = 32
    static let cropLeast: CGFloat = 44
    /// The most points one of a photo's pixels is shown at.
    static let cropLargestPixel: CGFloat = 8
    /// Nothing stands on a wall. Zero, so the room a caller leaves under a
    /// cap for one is no room at all.
    static let chipWall: CGFloat = 0
    static let swatchWall: CGFloat = 0
    /// The soft ring that stands outside a chosen card or a focused field,
    /// as wide as it stands off: a ring's width, not a space.
    static let focusRing: CGFloat = 3
    /// The ring round a held swatch on a surface.
    static let heldRing: CGFloat = 2
    /// A drop target or a size being asked for: dashed, in the accent.
    static let dash: [CGFloat] = [5, 4]
    static let dashLine: CGFloat = 1.5
    /// How long a cap with a hold is held before the hold fires.
    static let hold: TimeInterval = 0.45

    /// The largest text a dense surface grows to: the editor's bars, the
    /// menus off them and the Ask pane, and New's menu. They are laid out
    /// at fixed widths round a page that keeps the screen, as the system's
    /// own tool palettes are, so they follow Larger Text through the
    /// standard sizes and stop at the largest of them. Settings and Home's
    /// lists and titles have the room, and grow all the way.
    static let largestDenseText = DynamicTypeSize.xxxLarge
}

extension View {
    /// Holds this view's text at `Macaron.largestDenseText` at most.
    func macaronDenseText() -> some View {
        dynamicTypeSize(...Macaron.largestDenseText)
    }
}

/// A popover's content with its text held at `Macaron.largestDenseText`.
/// A popover is presented apart from the view it points at and reads the
/// window's text size, so its content says its own. A view of its own, so
/// the presentation's modifiers sit outside it: with the cap on the same
/// chain as them, SwiftUI crashes presenting the popover (iPadOS 26.2).
struct DensePopoverContent<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        content().macaronDenseText()
    }
}

/// How the app moves: `Docs/Design/Feel.md`'s timings (`Motion`, in
/// `TNCore`, where the canvas reads them too) as SwiftUI curves, and the
/// cross-fade Reduce Motion collapses every one of them to. Every animation
/// in the app is one of these, so it moves in one manner: things arrive and
/// leave quickly, on a spring with no bounce, and nothing performs.
///
/// Springs rather than timing curves wherever a person can change their
/// mind halfway: a spring that is retargeted keeps its velocity, so an
/// interrupted transition turns round from where it is instead of jumping
/// to an end and starting again.
enum MacaronCurve {
    /// A press going down.
    static let press = Animation.easeOut(duration: Motion.press)
    /// A control's state changing under the finger: a chosen segment, the
    /// held tool's wash moving, a swatch's ring.
    static let control = spring(Motion.control)
    /// Anything coming to rest: a press coming back, a chosen state
    /// arriving, a list scrolling to what was asked for, the edit mode's
    /// controls making room.
    static let settle = spring(Motion.settle)
    /// A panel, a row, a tab, a pill or a banner arriving.
    static let arrive = spring(Motion.arrive)
    /// The same leaving.
    static let leave = spring(Motion.leave)
    /// A pane or a sidebar coming or going, and everything making way for
    /// it: the Ask pane, the pages sidebar, the chrome beside them, the
    /// toolbar landing in a slot, and the page, which the canvas moves on
    /// the same `Motion.pane` when it is told new insets.
    static let pane = spring(Motion.pane)
    /// A notebook opening out of its cover and closing back into it, and a
    /// folder out of its card.
    static let flight = spring(Motion.flight)
    /// A folder's listing turning into its card, on the way back into it: once
    /// it is most of the way there, and done before it lands. Sooner, the
    /// card's glyph, left of its name, hung over the listing's edge.
    static let morph = fadeOut.delay(Motion.fadeOut)
    static let cutoutFlight = Animation.easeInOut(duration: Motion.cutoutFlight)
    /// The tabs' glass bubble: its edge going the way it moves, and the
    /// edge behind, which follows and swings a little (`Motion.thumbLead`,
    /// `Motion.thumb`).
    static let thumbLead = spring(Motion.thumbLead)
    static let thumb = spring(Motion.thumb)
    /// Something thrown landing in its place, the toolbar in its slot:
    /// `Motion.land`, carrying `velocity`, in points a second, along the way
    /// from `start` to `end`. SwiftUI takes a spring's speed as a share of
    /// the distance a second. Only the part toward the place is carried, and
    /// no more than a hard flick's, so a throw past it does not overshoot.
    static func land(from start: CGPoint, to end: CGPoint, carrying velocity: CGSize) -> Animation {
        let way = CGSize(width: end.x - start.x, height: end.y - start.y)
        let distance = way.width * way.width + way.height * way.height
        let along = distance > 1 ? (velocity.width * way.width + velocity.height * way.height) / distance : 0
        return .interpolatingSpring(
            duration: Motion.land.duration, bounce: Motion.land.bounce,
            initialVelocity: min(max(along, 0), mostCarried)
        )
    }
    /// The most of its own way a second a thrown thing carries into place.
    static let mostCarried: Double = 8
    /// Something that only appears, or changes colour, with nothing to
    /// travel.
    static let fadeIn = Animation.easeOut(duration: Motion.fadeIn)
    /// Something that only goes, and something stepping out of the way of
    /// a bigger move: gone before the move is under way.
    static let fadeOut = Animation.easeOut(duration: Motion.fadeOut)
    /// Into room that others are moving to make: once they are mostly out of
    /// the way, so words never show through words.
    static let fadeInto = fadeIn.delay(Motion.fadeOut)
    /// Something going away on its own, unasked, as the page count does
    /// once the pages stop: slower than anything a person asked for, over a
    /// pane's time, so it does not catch the eye on its way out.
    static let linger = Animation.easeOut(duration: Motion.pane.duration)
    /// The editor's chrome coming with the notebook, over the whole flight
    /// and slow to start, so it is mostly there as the page arrives and
    /// never a stamp-sized toolbar on a cover; and going the same way, gone
    /// by the time the page is half way back. The ease-in is Feel.md's one
    /// use for it: a fade that must stay unseen as a flight begins.
    static let withTheFlight = Animation.easeIn(duration: Motion.flight.duration)
    static let backWithTheFlight = Animation.easeOut(duration: Motion.flight.duration / 2)
    /// In-out-sine over the hold.
    static let charge = Animation.timingCurve(0.37, 0, 0.63, 1, duration: Macaron.hold)
    /// The keyboard's own curve, near enough: UIKit's curve 7 as a spring,
    /// so the Ask pane rides up with the keyboard rather than on a spring
    /// of its own. The system's motion, not the app's.
    static let keyboard = Animation.interpolatingSpring(mass: 3, stiffness: 1000, damping: 500)
    /// How far the edit mode's controls turn either way, in degrees.
    static let wiggle: Double = 1.5
    /// The edit mode's wiggle: in-out, about 0.14 seconds each way, over and
    /// over, each control on its own beat by `beat`, so the chrome reads as
    /// loose rather than as one piece shaking.
    static func wiggling(beat: Int) -> Animation {
        Animation.easeInOut(duration: 0.14 + 0.01 * Double(beat % 3))
            .repeatForever(autoreverses: true)
            .delay(0.03 * Double(beat % 5))
    }
    /// What every curve becomes under Reduce Motion: a short cross-fade.
    /// A view that moves under one of the curves above moves not at all
    /// under this one; it fades, or it is simply there.
    static let reduced = Animation.easeInOut(duration: Motion.reduced)

    /// `curve`, or the cross-fade when the person has asked for less motion.
    static func motion(_ curve: Animation, reduced reduceMotion: Bool) -> Animation {
        reduceMotion ? reduced : curve
    }

    /// One of `Motion`'s springs, as SwiftUI draws it.
    static func spring(_ spring: Motion.Spring) -> Animation {
        .spring(duration: spring.duration, bounce: spring.bounce)
    }

    /// `changes` in UIKit on one of `Motion`'s springs, from wherever a
    /// move already under way has got to: a popover's size following the
    /// SwiftUI content inside it on the same spring.
    @MainActor
    static func move(on spring: Motion.Spring, _ changes: @escaping () -> Void, then: (() -> Void)? = nil) {
        UIView.animate(
            springDuration: spring.duration, bounce: spring.bounce, initialSpringVelocity: 0, delay: 0,
            options: [.beginFromCurrentState, .allowUserInteraction], animations: changes, completion: then.map { then in { _ in then() } }
        )
    }

    /// A UIKit fade: `changes` over `duration`, on an ease-out, from
    /// wherever a fade already under way has got to. In the kit because
    /// the app's UIKit views fade on the same timings as its SwiftUI ones.
    @MainActor
    static func fade(
        over duration: TimeInterval,
        options: UIView.AnimationOptions = [],
        _ changes: @escaping () -> Void
    ) {
        UIView.animate(
            withDuration: duration, delay: 0,
            options: options.union([.beginFromCurrentState, .curveEaseOut]),
            animations: changes
        )
    }
}

extension AnyTransition {
    /// A thing arriving from an edge and leaving the same way, travelling a
    /// little and fading; under Reduce Motion it only fades.
    static func arrive(from edge: Edge, reduced: Bool) -> AnyTransition {
        reduced ? .opacity : .move(edge: edge).combined(with: .opacity)
    }

    /// A thing that appears in place: it grows out of a slightly smaller
    /// size as it fades in. Under Reduce Motion it only fades.
    static func appear(reduced: Bool) -> AnyTransition {
        reduced ? .opacity : .scale(scale: 0.96).combined(with: .opacity)
    }

    /// One thing in a listing in the place of another: the old one is gone
    /// before the new one shows, so words never show through words.
    static var giveWay: AnyTransition {
        .asymmetric(insertion: .opacity.animation(MacaronCurve.fadeInto), removal: .opacity.animation(MacaronCurve.fadeOut))
    }
}

// MARK: - The roles a theme's colours play

/// What the chrome derives from a theme for its words, its rings and its
/// surfaces. The five colours a theme sets stay the five there are; these
/// are what the views draw with.
/// How far a surface stands off what it sits on.
enum Elevation {
    /// A ring and nothing else: a field in a toolbar, a row's tile.
    case flat
    /// A ring and a one-point drop: a button, a card.
    case card
    /// A quiet ring and a wide soft shadow: the bar, a banner, the seat.
    case floating
}

/// A surface: a fill, the ring, and the shadow its elevation casts. The
/// shadow is cast by the shape alone, never by what is drawn on it.
struct Surface: ViewModifier {
    var fill: RGBA8?
    var radius: CGFloat = Macaron.chipRadius
    var elevation: Elevation = .card
    /// How far inside the content's edge the surface stops: a line, under
    /// content that covers it to the edge, such as a cover. The content's
    /// softened rounded edge then shows what is round the surface, as any
    /// edge does, rather than the surface's own colour: a white card
    /// under a dark cover drew a light rim round it (the maintainer,
    /// 2026-12-19: "theres also some white lines showing around the
    /// thumbnail in dark mode").
    var inset: CGFloat = 0

    @Environment(\.macaron) private var theme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous).inset(by: inset)
        content.background {
            shape.fill((fill ?? theme.chrome).color)
                .overlay {
                    shape.strokeBorder(elevation == .floating ? theme.hairline : theme.edge, lineWidth: Macaron.line)
                }
                .modifier(Shadow(elevation: elevation, isDark: theme.invertsMix))
        }
    }
}

/// The shadows, by elevation. The only place a shadow's colour is written.
private struct Shadow: ViewModifier {
    let elevation: Elevation
    let isDark: Bool

    func body(content: Content) -> some View {
        switch elevation {
        case .flat:
            content
        case .card:
            content.shadow(color: .black.opacity(isDark ? 0.4 : 0.06), radius: 1, x: 0, y: 1)
        case .floating:
            content
                .shadow(color: .black.opacity(isDark ? 0.3 : 0.05), radius: 3, x: 0, y: 2)
                .shadow(color: .black.opacity(isDark ? 0.5 : 0.12), radius: 16, x: 0, y: 12)
        }
    }
}

extension View {
    /// Draws this view on a surface of the chrome, or of `fill`.
    func macaronSurface(_ fill: RGBA8? = nil, radius: CGFloat = Macaron.chipRadius, elevation: Elevation = .card, inset: CGFloat = 0) -> some View {
        modifier(Surface(fill: fill, radius: radius, elevation: elevation, inset: inset))
    }

    /// The shadow a thing casts while it is lifted off where it sits.
    func macaronLift(_ isLifted: Bool, isDark: Bool) -> some View {
        shadow(color: .black.opacity(isLifted ? (isDark ? 0.55 : 0.18) : 0), radius: isLifted ? 24 : 0, x: 0, y: isLifted ? 16 : 0)
    }
}

// MARK: - Controls

/// How a cap draws itself.
enum CapStyle {
    /// A button on a surface. The chrome makes it the white button with the
    /// ring; the accent makes it the one primary action, drawn in the ink;
    /// any other fill is a tile of that colour. Held, a control is pressed
    /// into the hover grey, and a tile takes the accent's ring.
    case button
    /// A control with no surface until it is held: the sidebar's rows, a
    /// close button. Muted at rest, the ink on the hover grey when held.
    case ghost
    /// A ghost that sits in a `MacaronTrack`. Muted at rest; held, the white
    /// slab with the ring, standing on the track.
    case segment
    /// A piece of content that can be chosen, such as a cover or a theme:
    /// its own fill, the ring and a one-point drop; chosen, the accent's ring.
    case card
    /// A colour: round, with a hairline ring. Held, a second ring in the
    /// ink stands round it.
    case swatch
}

/// A cap's face without its tap: the fill, the ring and the shadow its role
/// calls for. `Keycap` draws with it, and so does a cap whose tap belongs to
/// something else: a menu, a share link, or a listing that decides what a
/// tap on a cell means.
struct KeycapFace: ViewModifier {
    let fill: RGBA8
    var radius = Macaron.chipRadius
    var style: CapStyle = .button
    var isHeld = false
    /// Whether the content covers the face to its edge, as a cover does:
    /// the face then stops a line inside it (`Surface.inset`).
    var isCovered = false

    @Environment(\.macaron) private var theme

    private enum Role {
        case primary, outline, pressed, tinted, chosen, ghost, ghostHeld, slab, swatch, swatchHeld
    }

    private var role: Role {
        switch style {
        case .ghost:
            return isHeld ? .ghostHeld : .ghost
        case .segment:
            return isHeld ? .slab : .ghost
        case .card:
            return isHeld ? .chosen : .tinted
        case .swatch:
            return isHeld ? .swatchHeld : .swatch
        case .button:
            let isControl = fill == theme.accent || fill == theme.chrome || fill == theme.secondary
            if isHeld { return isControl ? .pressed : .chosen }
            if fill == theme.accent { return .primary }
            return isControl ? .outline : .tinted
        }
    }

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        switch role {
        case .primary:
            content
                .foregroundStyle(theme.label(on: theme.ink).color)
                .environment(\.iconMarker, .line)
                .background {
                    shape.fill(theme.ink.color)
                        .shadow(color: .black.opacity(theme.invertsMix ? 0.4 : 0.3), radius: 1, x: 0, y: 1)
                }
        case .outline:
            content
                .foregroundStyle(theme.text.color)
                .macaronSurface(radius: radius)
        case .pressed:
            content
                .foregroundStyle(theme.text.color)
                .macaronSurface(theme.hover, radius: radius, elevation: .flat)
        case .tinted:
            content
                .foregroundStyle(theme.label(on: fill).color)
                .macaronSurface(fill, radius: radius, inset: isCovered ? Macaron.line : 0)
        case .chosen:
            content
                .foregroundStyle(theme.label(on: fill).color)
                .macaronSurface(fill, radius: radius, inset: isCovered ? Macaron.line : 0)
                .overlay { shape.strokeBorder(theme.accent.color, lineWidth: 2) }
                .overlay {
                    RoundedRectangle(cornerRadius: MacaronRadius.around(radius, by: Macaron.focusRing), style: .continuous)
                        .strokeBorder(theme.accent.color.opacity(0.18), lineWidth: Macaron.focusRing)
                        .padding(-Macaron.focusRing)
                }
        case .ghost:
            content.foregroundStyle(theme.muted.color)
        case .ghostHeld:
            content
                .foregroundStyle(theme.text.color)
                .background { shape.fill(theme.hover.color) }
        case .slab:
            content
                .foregroundStyle(theme.text.color)
                .macaronSurface(radius: radius)
        case .swatch, .swatchHeld:
            content
                .background {
                    Circle().fill(fill.color)
                        .overlay { Circle().strokeBorder(theme.edge, lineWidth: Macaron.line) }
                }
                .overlay {
                    if role == .swatchHeld {
                        // The ring stands its own width off the swatch, with
                        // the surface showing between.
                        Circle().strokeBorder(theme.ink.color, lineWidth: Macaron.heldRing)
                            .padding(-2 * Macaron.heldRing)
                    }
                }
        }
    }
}

extension KeycapFace {
    /// A cap at rest, held or not.
    init(fill: RGBA8, sunk: Bool) {
        self.init(fill: fill, isHeld: sunk)
    }
}

/// The atom. Everything you can press in this design is one of these.
///
/// What it looks like is its style's and its fill's; what it does is the
/// same for all of them: it acts on lift, and gives a little under the
/// finger after.
struct Keycap<Label: View>: View {
    let fill: RGBA8
    /// A width of zero means the label decides, which is how a cap with a
    /// word on it gets to be as wide as the word.
    var size = CGSize(width: Macaron.chip, height: Macaron.chip)
    var radius = Macaron.chipRadius
    /// Kept for the call sites that still name one. Nothing stands on a wall.
    var wall = Macaron.chipWall
    var style: CapStyle = .button
    var isHeld = false
    /// A cap the tool in hand has no use for. Dimmed and inert, never
    /// removed: the run's order is fixed and a gap in it would be read as a
    /// different bar.
    var isEnabled = true
    /// What VoiceOver calls a cap whose label is only a symbol. A cap with a
    /// word on it is called by the word.
    var name: String?
    /// A second thing the cap does when held for `Macaron.hold` rather than
    /// tapped. While the hold charges, the cap gives under the finger.
    var hold: (() -> Void)?
    var action: () -> Void
    @ViewBuilder var label: () -> Label

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isPressed = false
    @State private var isCharging = false

    var body: some View {
        label()
            .frame(width: size.width > 0 ? size.width : nil, height: size.height)
            .modifier(KeycapFace(fill: fill, radius: radius, style: style, isHeld: isHeld))
            .scaleEffect(isPressed ? 0.97 : 1)
            .scaleEffect(isCharging ? 0.92 : 1)
            .animation(isCharging ? MacaronCurve.charge : MacaronCurve.settle, value: isCharging)
            .opacity(isEnabled ? 1 : 0.4)
            .contentShape(.rect)
            .onTapGesture { if isEnabled { press() } }
            .modifier(HoldGesture(hold: hold, isEnabled: isEnabled, isCharging: $isCharging, squashes: !reduceMotion))
            .accessibilityElement(children: .combine)
            .accessibilityLabel(Text(name ?? ""), isEnabled: name != nil)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { if isEnabled { press() } }
            // Said as dimmed as well as looking it.
            .disabled(!isEnabled)
            .animation(MacaronCurve.motion(MacaronCurve.control, reduced: reduceMotion), value: isHeld)
    }

    /// The press acts on lift, and the give plays after it. An action held
    /// back for the animation lands on whatever the tool has become
    /// meanwhile, and the editor traps on a request the tool cannot take.
    private func press() {
        action()
        guard !reduceMotion else { return }
        withAnimation(MacaronCurve.press) { isPressed = true }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(100))
            withAnimation(MacaronCurve.settle) { isPressed = false }
        }
    }
}

/// A cap's hold, on the caps that have one. Every other cap takes no long
/// press, so a cap held a long time still taps on lift.
///
/// Whether the gesture is there is fixed by the call site, and `isEnabled`
/// only gates it. A branch that followed `isEnabled` would rebuild every
/// swatch each time the hand moved to or from a tool with no colour.
private struct HoldGesture: ViewModifier {
    let hold: (() -> Void)?
    let isEnabled: Bool
    @Binding var isCharging: Bool
    let squashes: Bool

    func body(content: Content) -> some View {
        if let hold {
            content.onLongPressGesture(minimumDuration: Macaron.hold) {
                isCharging = false
                if isEnabled { hold() }
            } onPressingChanged: { pressing in
                isCharging = pressing && squashes && isEnabled
            }
        } else {
            content
        }
    }
}

extension Keycap where Label == Color {
    init(
        fill: RGBA8,
        size: CGSize = CGSize(width: Macaron.chip, height: Macaron.chip),
        radius: CGFloat = Macaron.chipRadius,
        wall: CGFloat = Macaron.chipWall,
        style: CapStyle = .button,
        isHeld: Bool = false,
        isEnabled: Bool = true,
        hold: (() -> Void)? = nil,
        action: @escaping () -> Void
    ) {
        self.init(
            fill: fill, size: size, radius: radius, wall: wall, style: style, isHeld: isHeld,
            isEnabled: isEnabled, hold: hold, action: action, label: { Color.clear }
        )
    }
}

extension Keycap where Label == KeycapSymbol {
    /// A cap with only a symbol on it. The name is not optional: a symbol is
    /// not something VoiceOver can read out.
    init(
        _ name: String,
        icon: Icon,
        symbolSize: TypeScale = .subheadline,
        fill: RGBA8,
        style: CapStyle = .button,
        size: CGFloat = Macaron.chip,
        isHeld: Bool = false,
        isEnabled: Bool = true,
        action: @escaping () -> Void
    ) {
        self.init(
            fill: fill, size: CGSize(width: size, height: size), style: style, isHeld: isHeld,
            isEnabled: isEnabled, name: name, action: action,
            label: { KeycapSymbol(icon: icon, size: symbolSize) }
        )
    }
}

/// The one thing on a cap that has only a symbol on it.
struct KeycapSymbol: View {
    let icon: Icon
    let size: TypeScale

    var body: some View {
        IconView(icon).font(Macaron.title(size))
    }
}

/// The recessed track a run of ghost caps sits in, two points round them,
/// so the held one reads as a slab on it.
struct MacaronTrack<Content: View>: View {
    var vertical = false
    @ViewBuilder var content: () -> Content

    @Environment(\.macaron) private var theme

    var body: some View {
        Group {
            if vertical {
                VStack(spacing: Spacing.xxs) { content() }
            } else {
                HStack(spacing: Spacing.xxs) { content() }
            }
        }
        .padding(Spacing.xxs)
        .background {
            RoundedRectangle(cornerRadius: MacaronRadius.around(MacaronRadius.control, by: Spacing.xxs), style: .continuous)
                .fill(theme.segment.color)
        }
    }
}

/// A control with no surface of its own, for what is not a key: a handle, a
/// count, a way out of the notebook, an icon button in a bar.
///
/// No fill is a ghost: muted, on nothing. Held is the ink, on the segment
/// grey. Any other fill is a tile of that colour. The tap is the caller's,
/// because it may be a button, a menu or a drag, and a caller that
/// disables itself dims the chip.
struct FlatChip<Label: View>: View {
    var fill: RGBA8?
    var isHeld = false
    var isRound = false
    /// Nil means the label decides, which is how a chip with a word on it
    /// gets to be as wide as the word.
    var width: CGFloat? = Macaron.chip
    @ViewBuilder var label: () -> Label

    @Environment(\.macaron) private var theme
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        let surface: RGBA8? = isHeld ? theme.segment : fill
        label()
            .foregroundStyle((surface.map { theme.label(on: $0) } ?? theme.muted).color)
            .frame(width: width, height: Macaron.chip)
            .background {
                if let surface {
                    if isRound {
                        Circle().fill(surface.color)
                    } else {
                        RoundedRectangle(cornerRadius: Macaron.chipRadius, style: .continuous).fill(surface.color)
                    }
                }
            }
            .contentShape(.rect)
            .opacity(isEnabled ? 1 : 0.4)
    }
}

/// A popover pointing at the control that opened it. The system draws the
/// bubble, its arrow and its shadow; the bubble is painted in the chrome.
struct MacaronBubble<Content: View>: View {
    @ViewBuilder var content: () -> Content

    @Environment(\.macaron) private var theme

    var body: some View {
        content()
            // Clear of the popover's own corner: a group drawn at the edge
            // of this padding is concentric with it, and words are not laid
            // into the curve.
            .padding(MacaronRadius.groupInset)
            .presentationBackground(theme.chrome.color)
            .presentationCompactAdaptation(.popover)
    }
}

extension View {
    /// Shows a `MacaronBubble` off this view. The one way a bubble is shown,
    /// so no view draws a popover of its own.
    func macaronBubble<Content: View>(
        isPresented: Binding<Bool>,
        attachmentAnchor: PopoverAttachmentAnchor = .rect(.bounds),
        arrowEdge: Edge? = nil,
        @ViewBuilder content: @escaping () -> Content
    ) -> some View {
        popover(isPresented: isPresented, attachmentAnchor: attachmentAnchor, arrowEdge: arrowEdge) {
            MacaronBubble { DensePopoverContent(content: content) }
        }
    }
}

extension View {
    /// Shows a panel off this view, pointing at it, rather than as a
    /// sheet in the middle of the screen: for a panel a control opens, such
    /// as Share off the open tab.
    func macaronPanelPopover<Content: View>(
        isPresented: Binding<Bool>,
        @ViewBuilder content: @escaping () -> Content
    ) -> some View {
        popover(isPresented: isPresented) {
            DensePopoverContent(content: content)
                .presentationCompactAdaptation(.popover)
        }
    }
}

/// The hairline between runs on a bar.
struct MacaronDivider: View {
    var vertical = false
    @Environment(\.macaron) private var theme

    var body: some View {
        Rectangle()
            .fill(theme.hairline)
            .frame(
                width: vertical ? Macaron.divider.height : Macaron.divider.width,
                height: vertical ? Macaron.divider.width : Macaron.divider.height
            )
    }
}

/// A button with a word on it. The same atom the bar's tools are; only the
/// width and the label differ, so a panel's buttons press like the bar's.
///
/// The fill says what the button is. The accent for the one action the
/// panel exists to perform, drawn in the ink; the chrome or the secondary
/// for an ordinary one, the white button with the ring. Nothing here gets
/// a colour the theme's five colours do not already hold, so a destructive
/// action is an ordinary button whose word says what it does.
struct MacaronButton: View {
    let title: String
    var icon: Icon?
    var fill: RGBA8?
    var isHeld = false
    var isEnabled = true
    var action: () -> Void

    @Environment(\.macaron) private var theme

    var body: some View {
        Keycap(
            fill: fill ?? theme.chrome,
            size: CGSize(width: 0, height: Macaron.chip),
            isHeld: isHeld,
            isEnabled: isEnabled,
            action: action
        ) {
            HStack(spacing: Spacing.s) {
                if let icon {
                    IconView(icon).font(Macaron.title(.footnote))
                }
                Text(title).font(Macaron.title(.subheadline))
            }
            .padding(.leading, icon == nil ? Spacing.l : Spacing.m)
            .padding(.trailing, Spacing.l)
            .fixedSize(horizontal: true, vertical: false)
        }
    }
}

/// A section's name over the controls it covers.
struct MacaronHeading: View {
    let text: String
    @Environment(\.macaron) private var theme

    var body: some View {
        Text(text)
            .font(Macaron.title(.footnote))
            .foregroundStyle(theme.muted.color)
    }
}

/// A line of writing the person does rather than presses: the white field
/// with the ring, and the focus ring in the accent while it is being typed in.
struct MacaronField: View {
    let prompt: String
    /// What VoiceOver calls it, where the prompt doesn't say. Named here
    /// because a label put on the whole field is the clear button's too.
    var name: String?
    @Binding var text: String
    /// A symbol before the words, as a search field has.
    var symbol: Icon?
    var height = Macaron.chip
    /// A button that empties it, once there is something in it.
    var clears = false
    /// Whether the keyboard comes with it.
    var focusesAtOnce = false

    @Environment(\.macaron) private var theme
    @FocusState private var isFocused: Bool

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Macaron.chipRadius, style: .continuous)
        HStack(spacing: Spacing.s) {
            if let symbol {
                IconView(symbol)
                    .font(Macaron.body(.footnote))
                    .foregroundStyle(theme.faint.color)
                    .contentTransition(.opacity)
                    .accessibilityHidden(true)
            }
            TextField(prompt, text: $text, prompt: Text(prompt).foregroundStyle(theme.faint.color))
                .font(Macaron.body(.subheadline))
                .foregroundStyle(theme.ink.color)
                .tint(theme.accent.color)
                .focused($isFocused)
                .accessibilityLabel(name ?? prompt)
            if clears, !text.isEmpty {
                IconView(.close)
                    .font(Macaron.title(.caption))
                    .foregroundStyle(theme.muted.color)
                    .frame(width: 20)
                    .contentShape(Rectangle().inset(by: -Spacing.m))
                    .onTapGesture { text = "" }
                    .accessibilityLabel("Clear")
                    .accessibilityAddTraits(.isButton)
                    .transition(.opacity)
            }
        }
        .padding(.horizontal, Spacing.m)
        .frame(height: height)
        .macaronSurface(radius: Macaron.chipRadius)
        .overlay {
            if isFocused {
                shape.strokeBorder(theme.accent.color, lineWidth: Macaron.line)
                RoundedRectangle(cornerRadius: MacaronRadius.around(MacaronRadius.control, by: Macaron.focusRing), style: .continuous)
                    .strokeBorder(theme.accent.color.opacity(0.16), lineWidth: Macaron.focusRing)
                    .padding(-Macaron.focusRing)
            }
        }
        .animation(MacaronCurve.control, value: isFocused)
        .animation(MacaronCurve.control, value: text.isEmpty)
        .contentShape(.rect)
        .onTapGesture { isFocused = true }
        .onAppear { if focusesAtOnce { isFocused = true } }
    }
}

/// A sentence the sheet says about a choice.
struct MacaronNote: View {
    let text: String

    @Environment(\.macaron) private var theme

    var body: some View {
        Text(text)
            .font(Macaron.body(.footnote))
            .foregroundStyle(theme.muted.color)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// One line about something that went wrong, floating over what it
/// interrupted, with a button to dismiss it and room for what can be done
/// about it.
struct MacaronBanner<Actions: View>: View {
    let message: String
    let onDismiss: () -> Void
    @ViewBuilder var actions: () -> Actions

    @Environment(\.macaron) private var theme

    var body: some View {
        HStack(alignment: .center, spacing: Macaron.columnGap) {
            IconView(.alert)
                .font(Macaron.title(.subheadline))
                .foregroundStyle(theme.secondary.color)
            Text(message)
                .font(Macaron.body(.subheadline))
                .foregroundStyle(theme.text.color)
                .frame(maxWidth: .infinity, alignment: .leading)

            actions()

            Keycap("Dismiss", icon: .close, symbolSize: .footnote, fill: theme.chrome, style: .ghost, size: 44, action: onDismiss)
        }
        .padding(.leading, Spacing.l)
        .padding(.trailing, Macaron.shellPadding)
        .padding(.vertical, Macaron.shellPadding)
        // Concentric with the dismiss cap inside it, a control's corner and
        // the padding round it.
        .macaronSurface(radius: MacaronRadius.around(MacaronRadius.control, by: Macaron.shellPadding), elevation: .floating)
    }
}

extension MacaronBanner where Actions == EmptyView {
    init(message: String, onDismiss: @escaping () -> Void) {
        self.init(message: message, onDismiss: onDismiss, actions: { EmptyView() })
    }
}

// MARK: - Glass

/// The measurements of the editor's floating chrome: controls of 32 in
/// capsules of 40, four points of glass round them and one between them.
/// Dense on purpose, so the page keeps the screen.
enum MacaronGlass {
    /// The short side of every floating capsule.
    static let capsule: CGFloat = 40
    /// A control: an icon button, a width control, a tab's height plus its track.
    static let control: CGFloat = 32
    /// Glass round the controls, on every side.
    static let inset = Spacing.xs
    /// Between neighbouring controls: a hairline's seam, so they read as
    /// one run. Not a space on the scale; the cells all but touch.
    static let gap = Macaron.line
    /// A tab: the thumb on the track, two points in from the control.
    static let tab: CGFloat = 28
    /// From a tab's end to its name. The chrome is dense on purpose, so it
    /// takes the smaller of the two steps either side of the 10 it was.
    static let tabPadding = Spacing.s
    /// A swatch's cap, along the run. The colour inside is smaller.
    static let swatchCap: CGFloat = 28
    static let swatch: CGFloat = 20
    /// A held swatch shrinks inside its ring, so the run never shifts.
    static let heldSwatch: CGFloat = 16
    /// Between a run and the next, the divider and its margins.
    static let divider = CGSize(width: 1, height: 18)
    static let dividerMargin = Spacing.xs
    /// From the edge of the screen to a capsule, and between capsules at
    /// their closest.
    static let margin = Spacing.l
    static let rowGap = Spacing.s
    /// The system's strip along the top of the screen: the status bar, and
    /// the menu bar, which a swipe down from the top edge or the pointer at
    /// it reveals in the same vertical space (Human Interface Guidelines,
    /// *The menu bar*, iPadOS). The window's top safe area is 32 on iPadOS
    /// 26.2 with the status bar showing, portrait and landscape, measured on
    /// the 13-inch iPad Pro; with the status bar hidden it is 0, and the menu
    /// bar still comes down over the same strip, so the strip is the floor.
    static let systemBar: CGFloat = 32
    /// How far below the system's strip the row sits, the same as between
    /// two capsules: clear of it, so a tap meant for the row is not taken
    /// for the swipe that reveals the menu bar.
    static let rowTop = Spacing.s
    /// A carried capsule rises this far off its slot, and no further: it is
    /// in the hand, not thrown.
    static let lift: CGFloat = 2
    /// A panel of glass: a popover's or a sidebar's body. Concentric with a
    /// 32 control four points in from its edge, as a capsule's highlight is.
    static let panelRadius = MacaronRadius.panel
    /// Where the row ends, which is where whatever hangs under it begins.
    static let rowBottom: CGFloat = rowTop + GlassMetrics.editor.capsule

    /// Where the editor's chrome begins: below the window's own safe area,
    /// or below the system's strip when that is taller, which it is when
    /// the status bar is hidden.
    static func top(belowSafeArea safeTop: CGFloat) -> CGFloat { max(safeTop, systemBar) }

    /// The radius a highlight takes inside a capsule so the two curves run
    /// parallel: the capsule's own radius less the glass round it. For a
    /// 32 control in a 40 capsule that is 16, a circle.
    static let concentric: CGFloat = capsule / 2 - inset

    /// Every glyph on the glass, at one weight. The glass's glyphs and words
    /// keep their size at every text size, as the system's own bars do: each
    /// sits in a cell of a fixed size that is a whole touch.
    static let icon = Font.system(size: 17, weight: .regular)
    /// An icon on the wheel, whose places are larger than a bar's and are
    /// looked for, not read. Fixed, as the places are.
    static let wheelIcon = Font.system(size: 24, weight: .regular)
    /// A tab's name: medium when it is the one open, regular when not.
    static func tabLabel(active: Bool) -> Font { .system(size: 13, weight: active ? .medium : .regular) }
    /// A count on the glass, in figures that do not jump.
    static let count = Font.system(size: 13, weight: .medium).monospacedDigit()
    /// The close glyph on a tab, and the chevron beside a count.
    static let smallGlyph = Font.system(size: 10, weight: .semibold)
}

/// The sizes the glass's controls are drawn at, handed down through the
/// environment so a capsule and everything on it agree without being told.
///
/// Two sets. The library's glass is `regular`: controls of 32 in capsules of
/// 40, four of glass round them. The editor's is `editor`: every control is
/// a 44-point cell, the whole of the capsule's short side, because a finger
/// is bigger than a 32-point glyph (the maintainer, 19:18 of the recording
/// of 2026-12-18: "my finger is way bigger than the button"), and what is
/// drawn in the cell stays nearly the size it was, so the bar keeps its
/// density: the held wash is 36, 4 in from the capsule's edge, and so a
/// circle concentric with it. Either way a held control's wash is
/// concentric with its capsule.
struct GlassMetrics: Equatable, Sendable {
    /// The short side of a capsule.
    var capsule: CGFloat
    /// A control's cell, across the run and, for a square control, along
    /// it: the size of its touch.
    var control: CGFloat
    /// The held wash a control's cell holds, centred in it.
    var wash: CGFloat
    /// Glass round the run, at its ends.
    var inset: CGFloat
    /// The recessed track tabs sit in, and the thumb on it.
    var track: CGFloat
    var tab: CGFloat
    /// A swatch's cell along the run, and the colour inside.
    var swatchCap: CGFloat
    var swatch: CGFloat
    var heldSwatch: CGFloat
    var dividerLength: CGFloat
    var iconSize: CGFloat

    /// The radius of a held wash: a circle in a square cell, a capsule in a
    /// longer one, and concentric with the capsule either way.
    var concentric: CGFloat { wash / 2 }
    /// From a cell's edge to its wash.
    var washInset: CGFloat { (control - wash) / 2 }
    /// From the capsule's end to a track laid at it, so the track is as far
    /// in at its ends as at its top and bottom, and concentric with it.
    var trackMargin: CGFloat { max(0, (capsule - track) / 2 - inset) }
    /// How far a tab's touch reaches past the thumb, above and below, so it
    /// is as tall as a control's.
    var tabReach: CGFloat { max(0, (control - tab) / 2) }
    var icon: Font { .system(size: iconSize, weight: .regular) }

    static let regular = GlassMetrics(
        capsule: MacaronGlass.capsule, control: MacaronGlass.control, wash: MacaronGlass.control,
        inset: MacaronGlass.inset, track: MacaronGlass.control, tab: MacaronGlass.tab,
        swatchCap: MacaronGlass.swatchCap, swatch: MacaronGlass.swatch,
        heldSwatch: MacaronGlass.heldSwatch, dividerLength: MacaronGlass.divider.height, iconSize: 17
    )
    static let editor = GlassMetrics(
        capsule: 44, control: 44, wash: 36, inset: 0, track: 36, tab: 32,
        swatchCap: 44, swatch: 24, heldSwatch: 20, dividerLength: 20, iconSize: 18
    )
}

extension EnvironmentValues {
    /// The window's top safe area, measured by the root before it lets the
    /// library's bar run under the status bar. Below that, nothing a view
    /// reads of the safe area says where the status bar ends.
    @Entry var windowSafeTop: CGFloat = 0
    /// The sizes the glass under this view is drawn at.
    @Entry var glassMetrics: GlassMetrics = .regular
}

/// The roles the glass draws with, derived from the five colours a theme
/// sets. After dark each one is a step lighter or stronger, because the
/// glass is dark there and the same tint that reads on white is lost.
extension Theme {
    /// Laid over the library while a notebook flies out of it or back, so
    /// the notebook reads as a card over the library and not as the
    /// library's own ground with a page on it.
    var heroScrim: Color { Color.black.opacity(invertsMix ? 0.32 : 0.10) }
    /// Laid over the page while the chrome's edit mode is open, so the page
    /// goes quiet under the controls being arranged: a little deeper than
    /// the flight's, since it stays.
    var arrangeScrim: Color { Color.black.opacity(invertsMix ? 0.36 : 0.16) }
    /// The flying notebook's shadow, under its edge (`glassEdge`).
    var heroShadow: Color { Color.black.opacity(invertsMix ? 0.45 : 0.16) }

    /// The wash under the tool in hand.
    var heldWash: Color { accent.color.opacity(invertsMix ? 0.24 : 0.16) }
    /// The tool in hand's glyph: the accent, taken toward the words so it
    /// holds its contrast on its own wash.
    var heldGlyph: RGBA8 { Theme.mix(accent, toward: ink, invertsMix ? 0.25 : 0.20) }
    /// The recessed track tabs sit in.
    var track: Color { ink.color.opacity(invertsMix ? 0.10 : 0.07) }
    /// The active tab's thumb: the paper by day, and after dark a step up
    /// from the chrome, since a white thumb on dark glass is the one bright
    /// thing on the screen.
    var thumb: RGBA8 { invertsMix ? Theme.mix(chrome, toward: ink, 0.16) : paper }
    /// The edge that keeps glass apart from white paper by day and from the
    /// dark ground after dark.
    var glassEdge: Color { ink.color.opacity(invertsMix ? 0.14 : 0.08) }
    /// The tint laid in the glass, which is what makes it frosted: the
    /// chrome at 80%, white over the system's blur by day and the dark
    /// chrome after dark, so the glass reads as a pane and not a lens. The
    /// maintainer chose Frosted over Clear and Regular (17 December 2026).
    /// Lighter after dark would also fail on its own: the system's dark
    /// glass over the white paper comes out a light grey under light glyphs.
    var glassTint: Color { chrome.color.opacity(0.80) }
    /// The ring round every swatch, so the darkest colour still has an edge
    /// on dark glass.
    var swatchRing: Color { ink.color.opacity(invertsMix ? 0.30 : 0.14) }
    /// A slot the toolbar could land in: the accent, dashed, over a breath
    /// of it, so the outline holds on the white paper and on the ground in
    /// light and dark alike. The ink cannot: after dark it is near white.
    var slotLine: Color { accent.color.opacity(0.85) }
    var slotFill: Color { accent.color.opacity(0.06) }
    /// The slot it will land in, filled.
    var slotTarget: Color { accent.color.opacity(invertsMix ? 0.24 : 0.16) }
}

extension View {
    /// The kit's frosted glass in `shape`: the system's regular glass with
    /// the chrome laid in it, a hairline edge, and a shadow outside it. Every
    /// floating surface is made of it: a capsule of controls is
    /// `GlassCapsule`, and a popover's or a sidebar's body is `glassPanel`.
    func frostedGlass<S: InsettableShape>(in shape: S, isLifted: Bool = false) -> some View {
        modifier(FrostedGlass(shape: shape, isLifted: isLifted))
    }

    /// A panel of frosted glass, for a popover's or a sidebar's body: this
    /// view, on the glass, in a rounded rectangle.
    func glassPanel(radius: CGFloat = MacaronGlass.panelRadius) -> some View {
        frostedGlass(in: RoundedRectangle(cornerRadius: radius, style: .continuous))
    }

    /// A band of frosted glass across the screen, flush with its edges, as
    /// the Classic layout's bars are: the glass behind this view, a hairline
    /// along its foot and the shadow below it.
    func glassBand() -> some View {
        modifier(GlassBand())
    }

    /// A menu off this view on the kit's frosted glass, in a system popover
    /// so it keeps its arrow and dismisses itself: the system's regular glass
    /// with the chrome laid in it, as every pane of glass has.
    func frostedPopover<Content: View>(
        isPresented: Binding<Bool>,
        attachmentAnchor: PopoverAttachmentAnchor = .rect(.bounds),
        arrowEdge: Edge? = nil,
        @ViewBuilder content: @escaping () -> Content
    ) -> some View {
        popover(isPresented: isPresented, attachmentAnchor: attachmentAnchor, arrowEdge: arrowEdge) {
            DensePopoverContent(content: content)
                .presentationCompactAdaptation(.popover)
                .presentationBackground { FrostedGround() }
        }
    }
}

private struct GlassBand: ViewModifier {
    @Environment(\.macaron) private var theme

    func body(content: Content) -> some View {
        content
            .background {
                Rectangle()
                    .fill(.clear)
                    .glassEffect(.regular.tint(theme.glassTint), in: .rect)
            }
            .overlay(alignment: .bottom) {
                Rectangle().fill(theme.glassEdge).frame(height: Macaron.line)
            }
            .background { GlassShadow(shape: Rectangle(), isLifted: false) }
    }
}

/// A popover's whole body on the frosted glass.
private struct FrostedGround: View {
    @Environment(\.macaron) private var theme

    var body: some View {
        Rectangle()
            .fill(.clear)
            .glassEffect(.regular.tint(theme.glassTint), in: .rect)
    }
}

private struct FrostedGlass<S: InsettableShape>: ViewModifier {
    let shape: S
    let isLifted: Bool

    @Environment(\.macaron) private var theme

    func body(content: Content) -> some View {
        content
            // Behind what is on it and not round it: a menu opens out of the
            // glass its button is in, and took every other control on the
            // bar with it for as long as it was open.
            .background { Color.clear.glassEffect(.regular.tint(theme.glassTint), in: shape) }
            .overlay { shape.strokeBorder(theme.glassEdge, lineWidth: Macaron.line) }
            .background { GlassShadow(shape: shape, isLifted: isLifted) }
    }
}

/// The system's glass, in a capsule: what every floating piece of the
/// editor's chrome is made of. Lying down it is 40 tall and as wide as its
/// run; standing up, 40 wide and as tall.
struct GlassCapsule<Content: View>: View {
    var vertical = false
    /// Lifted while it is carried: the shadow deepens a little.
    var isLifted = false
    @ViewBuilder var content: () -> Content

    @Environment(\.glassMetrics) private var metrics

    var body: some View {
        Group {
            if vertical {
                VStack(spacing: MacaronGlass.gap) { content() }
                    .padding(.vertical, metrics.inset)
                    .frame(width: metrics.capsule)
            } else {
                HStack(spacing: MacaronGlass.gap) { content() }
                    .padding(.horizontal, metrics.inset)
                    .frame(height: metrics.capsule)
            }
        }
        .frostedGlass(in: Capsule(), isLifted: isLifted)
    }
}

/// The shadow a pane of glass casts, drawn only outside it: a shadow under
/// the glass would be seen through it, and a shadow of the glass's own
/// contents would put one under every glyph.
struct GlassShadow<S: Shape>: View {
    let shape: S
    let isLifted: Bool
    @Environment(\.macaron) private var theme

    var body: some View {
        let dark = theme.invertsMix
        shape
            .fill(.black)
            .shadow(
                color: .black.opacity(isLifted ? (dark ? 0.50 : 0.18) : (dark ? 0.40 : 0.12)),
                radius: isLifted ? 13 : 9,
                x: 0,
                y: isLifted ? 8 : 5
            )
            .mask { Outside(shape: shape).fill(style: FillStyle(eoFill: true)) }
            .allowsHitTesting(false)
    }

    /// Everything round the pane but the pane.
    private struct Outside: Shape {
        let shape: S

        func path(in rect: CGRect) -> Path {
            var path = Path(rect.insetBy(dx: -80, dy: -80))
            path.addPath(shape.path(in: rect))
            return path
        }
    }
}

/// A 32-point control on the glass with one glyph on it. It acts on lift
/// and gives a little after. Held, it sits on the accent's wash in a
/// circle concentric with its capsule, and its glyph takes the accent.
struct GlassButton: View {
    let name: String
    let icon: Icon
    var isHeld = false
    var isEnabled = true
    /// Drawn in one red, as the system's own destructive rows are.
    var isDestructive = false
    var action: () -> Void

    @Environment(\.glassMetrics) private var metrics

    var body: some View {
        GlassControl(name: name, isHeld: isHeld, isEnabled: isEnabled, action: action) {
            if isDestructive {
                // macaron: one-off the system's destructive red, as in its menus.
                IconView(icon).font(metrics.icon).environment(\.iconMarker, .line).foregroundStyle(.red)
            } else {
                IconView(icon).font(metrics.icon)
            }
        }
    }
}

/// The atom of the glass: a 32 square that acts on lift, with whatever is
/// on it. `GlassButton` puts a glyph on it; the width control a dot.
struct GlassControl<Label: View>: View {
    /// What a held control sits on: the accent's wash, which a bar gives
    /// only the tool in hand, or the segment gray every other choice on it
    /// takes (`Docs/Design/Feel.md`, *Color and depth*).
    enum Held {
        case tool, choice
    }

    let name: String
    var isHeld = false
    var held: Held = .tool
    var isEnabled = true
    /// Along the run; the other side is always the control's own, and so
    /// is this when it is nil.
    var length: CGFloat?
    var vertical = false
    /// A second thing the control does when held for `Macaron.hold`.
    var hold: (() -> Void)?
    var action: () -> Void
    @ViewBuilder var label: () -> Label

    @Environment(\.macaron) private var theme
    @Environment(\.glassMetrics) private var metrics
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.glassHeldRun) private var heldRun
    @State private var isPressed = false
    @State private var isCharging = false

    var body: some View {
        let along = length ?? metrics.control
        label()
            // Dimmed whole below, so not by its parts too.
            .environment(\.isEnabled, true)
            .foregroundStyle(glyph.color)
            .frame(
                width: vertical ? metrics.control : along,
                height: vertical ? along : metrics.control
            )
            .background {
                if isHeld {
                    // A circle in a square cell, a capsule in a longer one:
                    // concentric with the capsule the cell is in.
                    let wash = Capsule()
                        .fill(held == .tool ? theme.heldWash : theme.track)
                        .padding(metrics.washInset)
                    if let heldRun, !reduceMotion {
                        wash.matchedGeometryEffect(id: heldRun.id, in: heldRun.space)
                    } else {
                        wash
                    }
                }
            }
            .contentShape(.rect)
            .scaleEffect(isPressed ? 0.9 : isCharging ? 0.88 : 1)
            .animation(isCharging ? MacaronCurve.charge : MacaronCurve.settle, value: isCharging)
            // One dimming for every control, glyph or colour: the ink at 40
            // percent reads as the faint grey on either glass.
            .opacity(isEnabled ? 1 : 0.4)
            .onTapGesture { if isEnabled { press() } }
            .modifier(HoldGesture(hold: hold, isEnabled: isEnabled, isCharging: $isCharging, squashes: !reduceMotion))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(name))
            .accessibilityAddTraits(isHeld ? [.isButton, .isSelected] : .isButton)
            .disabled(!isEnabled)
            .accessibilityAction { if isEnabled { press() } }
            // Said as dimmed as well as looking it.
            .disabled(!isEnabled)
            .animation(MacaronCurve.motion(MacaronCurve.control, reduced: reduceMotion), value: isHeld)
    }

    private var glyph: RGBA8 {
        isHeld && held == .tool ? theme.heldGlyph : theme.text
    }

    /// The action runs at lift and the give plays after it, as a keycap's
    /// does: an action held back for the animation would land on whatever
    /// the tool has become meanwhile.
    ///
    /// A tap that takes a control in a held run has its answer already: the
    /// mark travelling to it. A give on top would pull the mark's landing
    /// about while it travels, so there is none.
    private func press() {
        let takesTheMark = heldRun != nil && !isHeld
        action()
        guard !reduceMotion, !takesTheMark else { return }
        withAnimation(MacaronCurve.press) { isPressed = true }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(100))
            withAnimation(MacaronCurve.settle) { isPressed = false }
        }
    }
}

/// The recessed track the open notebooks sit in, two points round them.
/// Its segments share one thumb, the system tab bar's selection: a bubble
/// of Liquid Glass behind the chosen segment's word, which slides to the
/// one chosen and stretches on the way (`GlassBubble`). Under Reduce Motion
/// each segment draws its own flat thumb, which fades across.
struct GlassTrack<Content: View>: View {
    @ViewBuilder var content: () -> Content
    @Environment(\.macaron) private var theme
    @Environment(\.glassMetrics) private var metrics
    @Environment(\.glassBubbleTrail) private var trail
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: MacaronGlass.gap) { content() }
            .backgroundPreferenceValue(ChosenSegment.self) { chosen in
                if let chosen, !reduceMotion {
                    GeometryReader { proxy in GlassBubble(target: proxy[chosen], trail: trail) }
                }
            }
            .padding((metrics.track - metrics.tab) / 2)
            .background { Capsule().fill(theme.track) }
            .padding(.horizontal, metrics.trackMargin)
            .environment(\.isInGlassTrack, true)
    }
}

extension EnvironmentValues {
    /// Inside a `GlassTrack`, whose bubble is the chosen segment's thumb.
    @Entry var isInGlassTrack = false
    @Entry var glassBubbleTrail: GlassBubbleTrail? = nil
}

/// The last resting frame of the window's tab bubble. Every open notebook
/// draws a row, so a new row starts with the last row's resting frame.
@MainActor
final class GlassBubbleTrail {
    var restingFrame: CGRect?
    var destination: CGRect?
}

/// Where the chosen segment of a track is, for its bubble.
private struct ChosenSegment: PreferenceKey {
    static let defaultValue: Anchor<CGRect>? = nil
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        value = value ?? nextValue()
    }
}

/// A track's thumb, as the system's tab bar draws its selection: a capsule
/// of Liquid Glass, tinted to the thumb, behind the chosen segment's word.
/// Going to another segment, its edge on the side it goes leads, on a quick
/// spring, and the edge behind follows on a slower one that swings a
/// little, so the bubble stretches toward the segment and draws itself in
/// as it lands. Glass brings its own light: no hairline, no drop.
private struct GlassBubble: View {
    let target: CGRect
    let trail: GlassBubbleTrail?

    @Environment(\.macaron) private var theme
    @State private var leading: CGFloat = 0
    @State private var trailing: CGFloat = 0
    @State private var isPlaced = false

    var body: some View {
        Color.clear
            .glassEffect(.regular.tint(theme.thumb.color).interactive(), in: Capsule())
            .frame(width: max(target.height, trailing - leading), height: target.height)
            .offset(x: leading, y: target.minY)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .allowsHitTesting(false)
            .onChange(of: target, initial: true) { old, new in move(from: old, to: new) }
    }

    private func move(from old: CGRect, to new: CGRect) {
        if !isPlaced {
            isPlaced = true
            // A copy just come on starts where the last one stood.
            guard let stood = trail?.restingFrame, stood != new else {
                leading = new.minX
                trailing = new.maxX
                trail?.destination = new
                trail?.restingFrame = new
                return
            }
            leading = stood.minX
            trailing = stood.maxX
            // Drawn there first, then sent on its way: set and moved in one
            // pass, it would be drawn where it lands.
            DispatchQueue.main.async { slide(from: stood, to: target) }
            return
        }
        slide(from: old, to: new)
    }

    private func slide(from old: CGRect, to new: CGRect) {
        guard old != new else { return }
        trail?.destination = new
        let forward = new.midX >= old.midX
        withAnimation(MacaronCurve.thumbLead) {
            if forward { trailing = new.maxX } else { leading = new.minX }
        }
        withAnimation(MacaronCurve.thumb) {
            if forward { leading = new.minX } else { trailing = new.maxX }
        } completion: {
            if trail?.destination == new { trail?.restingFrame = new }
        }
    }
}

/// One segment of a `GlassTrack`: a word, muted at rest; chosen, the word
/// in the ink on the thumb, which stands on the track with a hairline and
/// a one-point drop. Given a close, an open notebook's tab carries its
/// close glyph after its name, at the end a tap closes it from (`TabTap`). The thumb
/// slides from the segment chosen before, or under Reduce Motion fades
/// across.
struct GlassSegment: View {
    private static let closeWidth: CGFloat = 30

    let title: String
    let isChosen: Bool
    var onClose: (() -> Void)?
    var action: () -> Void

    @Environment(\.macaron) private var theme
    @Environment(\.glassMetrics) private var metrics
    @Environment(\.isInGlassTrack) private var isInTrack
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: Spacing.xxs) {
            Text(title)
                .font(MacaronGlass.tabLabel(active: isChosen))
                .lineLimit(1)
                .foregroundStyle((isChosen ? theme.text : theme.muted).color)
            if onClose != nil {
                // A control that acts, so never the faint of one that can't.
                IconView(.close)
                    .font(MacaronGlass.smallGlyph)
                    .foregroundStyle(theme.muted.color)
                    .frame(width: Self.closeWidth, height: metrics.tab)
            }
        }
            .padding(.leading, MacaronGlass.tabPadding)
            .padding(.trailing, onClose == nil ? MacaronGlass.tabPadding : Spacing.xs)
            .frame(maxWidth: 180)
            .frame(height: metrics.tab)
            // In a track, the track's bubble is the thumb, told where the
            // chosen segment is; on its own, or under Reduce Motion, the
            // segment draws a flat one, which fades.
            .anchorPreference(key: ChosenSegment.self, value: .bounds) { isChosen && isInTrack ? $0 : nil }
            .background {
                if isChosen, !isInTrack || reduceMotion { GlassThumb() }
            }
            // As tall to the touch as a control is, reaching past the thumb
            // into the glass above and below it.
            .contentShape(Rectangle().inset(by: -metrics.tabReach))
            // As far as the gap before the glyph, and past the tab's end by its
            // reach: any nearer the name, a tap in the middle of a short one
            // closed it.
            .modifier(TabTap(closing: Self.closeWidth + Spacing.xs + Spacing.xxs, close: onClose, action: action))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(title))
            .accessibilityAddTraits(isChosen ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { action() }
            // The segment folds into one element, glyph and all, and a
            // gesture brings no action with it: without this VoiceOver could
            // not close a tab.
            .accessibilityActions {
                if let onClose { Button("Close \(title)", action: onClose) }
            }
            .animation(MacaronCurve.motion(isInTrack ? MacaronCurve.thumb : MacaronCurve.control, reduced: reduceMotion), value: isChosen)
    }
}

/// A tap on a tab: at its end, `closing` wide, it closes the notebook, and
/// anywhere else it is the tab's own. One gesture that asks where it was: with
/// one on the cross and one on the tab, a tap in the middle of the name closed it.
struct TabTap: ViewModifier {
    let closing: CGFloat
    let close: (() -> Void)?
    let action: () -> Void

    @Environment(\.layoutDirection) private var direction
    @State private var width: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            .onTapGesture(coordinateSpace: .local) { point in
                let fromEnd = direction == .leftToRight ? width - point.x : point.x
                if let close, fromEnd < closing { close() } else { action() }
            }
    }
}

/// A segment that is an icon, for a track with no room for a word each. The
/// segments share the track's width between them, and the thumb goes from
/// one to another as it does under words.
struct GlassIconSegment: View {
    /// What VoiceOver calls it.
    let name: String
    let icon: Icon
    let isChosen: Bool
    var action: () -> Void

    @Environment(\.glassMetrics) private var metrics

    var body: some View {
        GlassPictureSegment(name: name, isChosen: isChosen, action: action) { IconView(icon).font(metrics.icon) }
            .accessibilityShowsLargeContentViewer { Label { Text(name) } icon: { IconView(icon) } }
    }
}

/// The same with a picture of what it chooses.
struct GlassPictureSegment<Picture: View>: View {
    let name: String
    let isChosen: Bool
    var action: () -> Void
    @ViewBuilder var picture: () -> Picture

    @Environment(\.macaron) private var theme
    @Environment(\.glassMetrics) private var metrics
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        picture()
            .foregroundStyle((isChosen ? theme.text : theme.muted).color)
            .frame(maxWidth: .infinity)
            .frame(height: metrics.tab)
            .anchorPreference(key: ChosenSegment.self, value: .bounds) { isChosen ? $0 : nil }
            .background {
                if isChosen, reduceMotion { GlassThumb() }
            }
            .contentShape(Rectangle().inset(by: -metrics.tabReach))
            .onTapGesture(perform: action)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(name))
            .accessibilityAddTraits(isChosen ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { action() }
            .animation(MacaronCurve.motion(MacaronCurve.thumb, reduced: reduceMotion), value: isChosen)
    }
}

/// A segment's thumb where there is no bubble: flat, and it fades.
private struct GlassThumb: View {
    @Environment(\.macaron) private var theme

    var body: some View {
        Capsule()
            .fill(theme.thumb.color)
            .overlay { Capsule().strokeBorder(theme.hairline, lineWidth: Macaron.line) }
            .shadow(color: .black.opacity(theme.invertsMix ? 0.35 : 0.12), radius: 1, x: 0, y: 1)
    }
}

/// How many there are, on the accent's wash, with a chevron saying a tap
/// opens them: the switcher's count of open notebooks.
struct GlassCount: View {
    let count: Int
    var action: () -> Void

    @Environment(\.macaron) private var theme
    @Environment(\.glassMetrics) private var metrics

    var body: some View {
        HStack(spacing: Spacing.xxs) {
            Text(verbatim: "\(count)").font(MacaronGlass.count)
            IconView(.chevronDown).font(MacaronGlass.smallGlyph)
        }
        .foregroundStyle(theme.heldGlyph.color)
        .padding(.horizontal, Spacing.s)
        .frame(minWidth: metrics.control - 2 * metrics.tabReach, minHeight: metrics.tab, maxHeight: metrics.tab)
        .background { Capsule().fill(theme.heldWash) }
        .contentShape(Rectangle().inset(by: -metrics.tabReach))
        .onTapGesture(perform: action)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("\(count) open notebooks"))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { action() }
    }
}

/// A tab as a file has one, for the Classic layout's tab row: as wide as it
/// is given, its name at the leading end and its close at the trailing one,
/// flat at rest and, in front, on a raised rounded thumb. The close has a
/// tap of its own, and the innermost gesture wins.
struct GlassFileTab: View {
    let title: String
    let isChosen: Bool
    let onClose: () -> Void
    var action: () -> Void

    @Environment(\.macaron) private var theme
    @Environment(\.glassMetrics) private var metrics
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The close's touch along the tab: as wide as a finger needs, with the
    /// glyph at its middle.
    private static let closeWidth: CGFloat = 36

    var body: some View {
        HStack(spacing: Spacing.xs) {
            Text(title)
                .font(MacaronGlass.tabLabel(active: isChosen))
                .foregroundStyle((isChosen ? theme.text : theme.muted).color)
                .lineLimit(1)
            Spacer(minLength: Spacing.xs)
            IconView(.close)
                .font(MacaronGlass.smallGlyph)
                .foregroundStyle(theme.muted.color)
                .frame(width: Self.closeWidth, height: metrics.tab)
        }
        .padding(.leading, MacaronGlass.tabPadding)
        .padding(.trailing, Spacing.xxs)
        .frame(height: metrics.tab)
        .background {
            if isChosen {
                RoundedRectangle(cornerRadius: MacaronRadius.control, style: .continuous)
                    .fill(theme.thumb.color)
                    .overlay {
                        RoundedRectangle(cornerRadius: MacaronRadius.control, style: .continuous)
                            .strokeBorder(theme.hairline, lineWidth: Macaron.line)
                    }
                    .shadow(color: .black.opacity(theme.invertsMix ? 0.35 : 0.10), radius: 1, x: 0, y: 1)
            }
        }
        .contentShape(Rectangle().inset(by: -metrics.tabReach))
        .modifier(TabTap(closing: Self.closeWidth + Spacing.xxs + metrics.tabReach, close: onClose, action: action))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(title))
        .accessibilityAddTraits(isChosen ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { action() }
        .accessibilityActions { Button("Close \(title)", action: onClose) }
        .animation(MacaronCurve.motion(MacaronCurve.control, reduced: reduceMotion), value: isChosen)
    }
}

/// A colour on the glass: round, inside a hairline ring so the darkest one
/// still has an edge after dark. Held, it shrinks inside a second ring in
/// the ink, with the glass showing between the two.
struct GlassSwatch: View {
    let colour: RGBA8
    let isHeld: Bool

    @Environment(\.macaron) private var theme
    @Environment(\.glassMetrics) private var metrics
    @Environment(\.glassHeldRun) private var heldRun
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Circle()
                .fill(colour.color)
                .overlay { Circle().strokeBorder(theme.swatchRing, lineWidth: Macaron.line) }
                .frame(
                    width: isHeld ? metrics.heldSwatch : metrics.swatch,
                    height: isHeld ? metrics.heldSwatch : metrics.swatch
                )
            if isHeld {
                let ring = Circle()
                    .strokeBorder(theme.ink.color, lineWidth: 1.5)
                    .frame(width: metrics.heldSwatch + 7, height: metrics.heldSwatch + 7)
                if let heldRun, !reduceMotion {
                    ring.matchedGeometryEffect(id: heldRun.id, in: heldRun.space)
                } else {
                    ring
                }
            }
        }
        .animation(MacaronCurve.motion(MacaronCurve.control, reduced: reduceMotion), value: isHeld)
    }
}

/// The hairline between runs on the glass, with its margins.
struct GlassDivider: View {
    var vertical = false
    @Environment(\.macaron) private var theme
    @Environment(\.glassMetrics) private var metrics

    var body: some View {
        Rectangle()
            .fill(theme.ink.color.opacity(theme.invertsMix ? 0.22 : 0.16))
            .frame(
                width: vertical ? metrics.dividerLength : MacaronGlass.divider.width,
                height: vertical ? MacaronGlass.divider.width : metrics.dividerLength
            )
            .padding(vertical ? .vertical : .horizontal, MacaronGlass.dividerMargin)
    }
}

/// A short readout on its own capsule of glass, such as the page count.
struct GlassPill: View {
    let text: String
    @Environment(\.macaron) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GlassCapsule {
            Text(verbatim: text)
                .font(MacaronGlass.count)
                .foregroundStyle(theme.text.color)
                // A number that changes rolls to the next one rather than
                // being swapped; the capsule round it eases to its width.
                .contentTransition(reduceMotion ? .opacity : .numericText())
                .padding(.horizontal, Spacing.m - MacaronGlass.inset)
        }
        .animation(MacaronCurve.motion(MacaronCurve.control, reduced: reduceMotion), value: text)
    }
}

/// The run a held control's wash, or a held swatch's ring, belongs to: one
/// thing held in it at a time, so the mark travels from the control let go
/// to the one taken, rather than going out in one place and coming up in
/// another. A bar names each of its runs in a namespace of its own.
struct GlassHeldRun {
    let id: String
    let space: Namespace.ID
}

extension EnvironmentValues {
    @Entry var glassHeldRun: GlassHeldRun?
}

extension View {
    /// What `GlassHeldRun` says: the held marks below share one, `id`.
    func glassHeldRun(_ id: String, in space: Namespace.ID) -> some View {
        environment(\.glassHeldRun, GlassHeldRun(id: id, space: space))
    }
}

/// A run of caps. Each cap is as wide as its word, neighbours sit one column
/// gap apart, and a line that will not fit the width wraps to the next one a
/// row gap down. A fixed column grid would centre every word in a column of
/// the widest word's width, which reads as caps floating at unrelated
/// distances rather than as one run.
struct MacaronRun: Layout {
    private struct Line {
        var indices: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func lines(of sizes: [CGSize], within limit: CGFloat) -> [Line] {
        var lines: [Line] = []
        var line = Line()
        for (index, size) in sizes.enumerated() {
            if !line.indices.isEmpty, line.width + Macaron.columnGap + size.width > limit {
                lines.append(line)
                line = Line()
            }
            line.width = line.indices.isEmpty ? size.width : line.width + Macaron.columnGap + size.width
            line.height = max(line.height, size.height)
            line.indices.append(index)
        }
        if !line.indices.isEmpty { lines.append(line) }
        return lines
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        let laid = lines(of: sizes, within: proposal.width ?? .infinity)
        let gaps = Macaron.rowGap * CGFloat(max(laid.count - 1, 0))
        return CGSize(
            width: laid.map(\.width).max() ?? 0,
            height: laid.map(\.height).reduce(0, +) + gaps
        )
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        var y = bounds.minY
        for line in lines(of: sizes, within: bounds.width) {
            var x = bounds.minX
            for index in line.indices {
                subviews[index].place(
                    at: CGPoint(x: x, y: y),
                    anchor: .topLeading,
                    proposal: ProposedViewSize(sizes[index])
                )
                x += sizes[index].width + Macaron.columnGap
            }
            y += line.height + Macaron.rowGap
        }
    }
}
