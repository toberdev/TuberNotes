import SwiftUI
import TNEditor
import TNModel

/// A gesture played over and over on a small page: the Pencil or the
/// fingers making it, where they press, and what comes of it. Under Reduce
/// Motion it stands at the moment that says the most.
struct GesturePicture: View {
    let play: GesturePlay
    let hand: WritingHand
    let size: CGSize

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var began = Date.now

    var body: some View {
        TimelineView(.animation(paused: reduceMotion)) { context in
            GestureMoment(play: play, t: reduceMotion ? nil : share(at: context.date), hand: hand, size: size)
        }
        .onChange(of: play) { began = .now }
        .accessibilityHidden(true)
    }

    private func share(at date: Date) -> Double {
        max(0, date.timeIntervalSince(began)).truncatingRemainder(dividingBy: GestureScene.lasts) / GestureScene.lasts
    }
}

/// The picture at one moment.
struct GestureMoment: View {
    let play: GesturePlay
    let t: Double?
    let hand: WritingHand
    let size: CGSize

    @Environment(\.macaron) private var theme

    // macaron: one-off a person's handwriting, in a picture of it
    private static let handwriting = Font.custom("BradleyHandITCTT-Bold", fixedSize: 42)
    private static let words = "chain rule"
    /// Between the page's lines.
    private static let rule: CGFloat = 48

    /// The page the scene is worked out on, in the middle of the picture and
    /// no larger than it.
    private var scale: CGFloat { min(1, size.width / GestureScene.size.width) }
    private var corner: CGPoint {
        CGPoint(x: (size.width - GestureScene.size.width * scale) / 2, y: (size.height - GestureScene.size.height * scale) / 2)
    }

    var body: some View {
        // What is over the drawing has no use for where the words are, which
        // only the drawing can measure.
        let over = GestureScene(play, at: t, hand: hand, word: .zero)
        Canvas { context, _ in
            drawRules(in: context)
            context.translateBy(x: corner.x, y: corner.y)
            context.scaleBy(x: scale, y: scale)
            draw(in: context)
        }
        .overlay(alignment: .topLeading) {
            ZStack(alignment: .topLeading) {
                Color.clear
                if let note = over.note {
                    GestureNote(note: play.notes[note.number])
                        .opacity(note.opacity)
                        .position(x: GestureScene.size.width / 2, y: noteHeight + 10 * (1 - note.opacity))
                }
                if over.menu > 0 { GestureMenu().opacity(over.menu).position(x: GestureScene.size.width / 2, y: 84) }
                if over.caret > 0 { GestureTextBox().opacity(over.caret).position(x: GestureScene.size.width / 2, y: 154) }
            }
            .frame(width: GestureScene.size.width, height: GestureScene.size.height)
            .scaleEffect(scale, anchor: .topLeading)
            .offset(x: corner.x, y: corner.y)
        }
        // A picture: Larger Text grows the words round it.
        .dynamicTypeSize(.large)
        .frame(width: size.width, height: size.height)
    }

    /// Over the Pencil, and lower with only fingers there.
    private var noteHeight: CGFloat { play.gesture.group == .fingers ? 66 : 44 }

    private func drawRules(in context: GraphicsContext) {
        var rules = Path()
        for y in stride(from: Self.rule - Spacing.xs, to: size.height - Spacing.s, by: Self.rule) {
            rules.move(to: CGPoint(x: 0, y: y))
            rules.addLine(to: CGPoint(x: size.width, y: y))
        }
        context.stroke(rules, with: .color(theme.hairline), lineWidth: Macaron.line)
    }

    /// The moment, on its own page, with the handwriting `word` large.
    private func scene(word: CGSize) -> GestureScene {
        let scene = GestureScene(play, at: t, hand: hand, word: word)
        return play.opensWheel ? scene.with(pencil: besideTheWheel) : scene
    }

    /// The Pencil's own measures on the scene's page.
    private func along(_ pencil: GestureScene.Pose) -> CGAffineTransform {
        CGAffineTransform(translationX: pencil.tip.x, y: pencil.tip.y)
            .scaledBy(x: hand == .right ? pencil.scale : -pencil.scale, y: pencil.scale)
            .rotated(by: pencil.slope * .pi / 180)
    }

    /// Where the hand's marks on the barrel are in the picture, each of which
    /// has to be seen.
    func marks(word: CGSize) -> [CGRect] {
        let scene = scene(word: word)
        guard let pencil = scene.pencil else { return [] }
        let place = along(pencil).concatenating(CGAffineTransform(scaleX: scale, y: scale)).concatenating(CGAffineTransform(translationX: corner.x, y: corner.y))
        return PencilPicture.marks(isSqueezed: scene.press != nil, isTapped: scene.tap != nil).map { $0.applying(place) }
    }

    private func draw(in context: GraphicsContext) {
        let words = context.resolve(Text(Self.words).font(Self.handwriting).foregroundStyle(theme.text.color))
        let wordSize = words.measure(in: GestureScene.size)
        let scene = scene(word: wordSize)
        if let word = scene.word {
            let frame = GestureScene.word(wordSize).offsetBy(dx: word.offset.width, dy: word.offset.height)
            var text = context
            text.opacity = word.opacity
            if word.rubbed > 0 {
                text.clip(to: Path(frame.insetBy(dx: 0, dy: -Spacing.l).divided(atDistance: word.rubbed, from: .minXEdge).remainder))
            }
            text.draw(words, in: frame)
        }
        for line in scene.lines { draw(line, in: context) }
        if let wait = scene.wait, wait.share > 0 {
            let radius = 24 * (1.3 - 0.7 * wait.share)
            context.stroke(
                Path(ellipseIn: CGRect(x: wait.at.x - radius, y: wait.at.y - radius, width: 2 * radius, height: 2 * radius)),
                with: .color(theme.accent.color.opacity(1 - 0.2 * wait.share)), lineWidth: 3
            )
        }
        if let pencil = scene.pencil {
            var laid = context
            laid.concatenate(along(pencil))
            PencilPicture.draw(in: laid, press: scene.press, tap: scene.tap)
        }
        for finger in scene.fingers {
            let frame = CGRect(x: finger.at.x - finger.radius, y: finger.at.y - finger.radius, width: 2 * finger.radius, height: 2 * finger.radius)
            context.fill(Path(ellipseIn: frame), with: .color(PencilPicture.touch.opacity(finger.opacity)))
        }
    }

    /// The tip in the middle of the wheel, and the Pencil small enough that
    /// all of the grip is in the picture, however narrow that is.
    private var besideTheWheel: GestureScene.Pose {
        let tip = WheelPicture.tip(in: size, hand: hand)
        let room = (hand == .right ? size.width - tip.x : tip.x) - Spacing.s
        return GestureScene.Pose(
            tip: CGPoint(x: (tip.x - corner.x) / scale, y: (tip.y - corner.y) / scale), slope: 8,
            scale: min(0.72, room / PencilPicture.gripEnd) / scale
        )
    }

    private func draw(_ line: GestureScene.Line, in context: GraphicsContext) {
        var path = Path()
        path.addLines(line.points)
        var context = context
        context.opacity = line.opacity
        switch line.ink {
        case .pen:
            context.stroke(path, with: .color(theme.text.color), style: StrokeStyle(lineWidth: 3.5, lineCap: .round, lineJoin: .round))
        case .highlighter:
            context.stroke(path, with: .color(theme.marker.color.opacity(0.5)), style: StrokeStyle(lineWidth: 28, lineCap: .round))
        case .selection:
            if line.isClosed { context.fill(path, with: .color(theme.accent.color.opacity(0.1))) }
            context.stroke(path, with: .color(theme.accent.color), style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round, dash: [7, 6]))
        }
    }
}

/// What the gesture did, over the page.
private struct GestureNote: View {
    let note: GesturePlay.Note
    @Environment(\.macaron) private var theme

    var body: some View {
        HStack(spacing: Spacing.s) {
            IconView(note.symbol)
            Text(note.title)
        }
        .font(Macaron.title(.body))
        .environment(\.iconMarker, .line)
        .foregroundStyle(theme.chrome.color)
        .padding(.horizontal, Spacing.l)
        .frame(height: 42)
        .background(theme.ink.color, in: Capsule())
        .fixedSize()
    }
}

/// The edit menu, as three fingers bring it up.
private struct GestureMenu: View {
    @Environment(\.macaron) private var theme

    var body: some View {
        HStack(spacing: Spacing.l) {
            ForEach(["Undo", "Redo", "Copy", "Paste"], id: \.self) { Text($0) }
        }
        .font(Macaron.body(.subheadline))
        .foregroundStyle(theme.text.color)
        .padding(.horizontal, Spacing.xl)
        .frame(height: 44)
        .modifier(Surface(radius: MacaronRadius.capsule(44), elevation: .floating))
        .fixedSize()
    }
}

/// A new text box with the caret in it.
private struct GestureTextBox: View {
    @Environment(\.macaron) private var theme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: MacaronRadius.control, style: .continuous)
        HStack(spacing: Spacing.xxs) {
            Text("Type").font(Macaron.body(.body)).foregroundStyle(theme.text.color)
            Capsule().fill(theme.accent.color).frame(width: 2, height: 22)
        }
        .padding(.horizontal, Spacing.m)
        .frame(height: 44)
        .background(theme.chrome.color, in: shape)
        .overlay { shape.strokeBorder(theme.accent.color, lineWidth: Macaron.dashLine) }
        .fixedSize()
    }
}

/// Apple Pencil lying along the page, its nib at nothing and its barrel going
/// right, with the hand's marks on it: a bar either side of the grip that
/// bows in as it is pressed, or a fingertip that comes down on it.
enum PencilPicture {
    private static let length: CGFloat = 895
    private static let barrel: CGFloat = 46
    /// The middle of the grip, and how far the hand's marks reach along it.
    private static let grip: CGFloat = 220
    private static let gripHalf: CGFloat = 62
    /// Past the marks, from the nib.
    static let gripEnd: CGFloat = grip + gripHalf + Spacing.m

    /// The marks' boxes, with the bars at rest, where they reach furthest.
    static func marks(isSqueezed: Bool, isTapped: Bool) -> [CGRect] {
        let half = barWeight / 2
        let bars = [-barOut, barOut].map { CGRect(x: grip - gripHalf - half, y: $0 - half, width: 2 * gripHalf + barWeight, height: barWeight) }
        return (isSqueezed ? bars : []) + (isTapped ? [CGRect(x: grip - 38, y: -98, width: 76, height: 98)] : [])
    }

    static func draw(in context: GraphicsContext, press: Double?, tap: (near: Double, opacity: Double)?) {
        let round = drawBarrel(in: context)
        let pressed = max(press ?? 0, tap.map { GestureScene.ease($0.near, 0.5, 1) * $0.opacity } ?? 0)
        if pressed > 0 {
            var tint = context
            tint.clip(to: round)
            tint.fill(
                Path(CGRect(x: grip - gripHalf, y: -barrel / 2, width: 2 * gripHalf, height: barrel)),
                with: .color(touch.opacity(0.42 * pressed))
            )
        }
        if let press { drawSqueeze(in: context, press: press) }
        if let tap, tap.opacity > 0 { drawFingertip(in: context, near: tap.near, opacity: tap.opacity) }
    }

    /// White, as the Pencil is in every theme: the gray cone of the tip and
    /// the dark ring where it meets the barrel, the barrel rising from it to
    /// its full round, its flat side down the middle, and its rounded end.
    private static func drawBarrel(in context: GraphicsContext) -> Path {
        let top = -barrel / 2, bottom = barrel / 2
        let junction: CGFloat = 47, neck: CGFloat = 13.5, corner: CGFloat = 14
        let shoulder = junction + 1.5

        var tip = Path()
        tip.move(to: CGPoint(x: junction, y: -neck))
        tip.addLine(to: CGPoint(x: 2, y: -2.5))
        tip.addQuadCurve(to: CGPoint(x: 2, y: 2.5), control: CGPoint(x: -2, y: 0))
        tip.addLine(to: CGPoint(x: junction, y: neck))
        tip.closeSubpath()

        var body = Path()
        body.move(to: CGPoint(x: shoulder, y: -neck))
        body.addCurve(to: CGPoint(x: shoulder + 42, y: top),
                      control1: CGPoint(x: shoulder + 18, y: -neck), control2: CGPoint(x: shoulder + 22, y: top))
        body.addLine(to: CGPoint(x: length - corner, y: top))
        body.addQuadCurve(to: CGPoint(x: length, y: top + corner), control: CGPoint(x: length, y: top))
        body.addLine(to: CGPoint(x: length, y: bottom - corner))
        body.addQuadCurve(to: CGPoint(x: length - corner, y: bottom), control: CGPoint(x: length, y: bottom))
        body.addLine(to: CGPoint(x: shoulder + 42, y: bottom))
        body.addCurve(to: CGPoint(x: shoulder, y: neck),
                      control1: CGPoint(x: shoulder + 22, y: bottom), control2: CGPoint(x: shoulder + 18, y: neck))
        body.closeSubpath()

        var lifted = context
        lifted.addFilter(.shadow(color: outline, radius: 6, x: 0, y: 5))
        lifted.fill(body, with: .color(flat))
        context.fill(tip, with: .linearGradient(
            Gradient(colors: [tipLight, tipShade]), startPoint: CGPoint(x: 0, y: -neck), endPoint: CGPoint(x: 0, y: neck)
        ))
        context.stroke(tip, with: .color(outline), lineWidth: 1)
        context.fill(Path(CGRect(x: junction, y: -neck, width: 1.5, height: neck * 2)), with: .color(ring))
        context.fill(body, with: .linearGradient(
            Gradient(stops: [
                .init(color: edge, location: 0), .init(color: light, location: 0.18),
                .init(color: flat, location: 0.5), .init(color: shade, location: 1),
            ]),
            startPoint: CGPoint(x: 0, y: top), endPoint: CGPoint(x: 0, y: bottom)
        ))
        // The flat side, seen edge on: a band down the barrel's middle.
        let band = Path(roundedRect: CGRect(x: shoulder + 56, y: -11, width: length - shoulder - 64, height: 22), cornerRadius: 11)
        context.fill(band, with: .color(flat))
        context.stroke(band, with: .color(light), lineWidth: 1)
        context.stroke(body, with: .color(outline), lineWidth: 1.4)
        return body
    }

    /// From the barrel's middle to a bar's, at rest, and how far the bar's
    /// middle comes in at the height of a squeeze.
    private static let barOut: CGFloat = 45
    private static let bow: CGFloat = 9
    private static let barWeight: CGFloat = 12

    private static func drawSqueeze(in context: GraphicsContext, press: Double) {
        for side in [CGFloat(-1), 1] {
            var bar = Path()
            bar.move(to: CGPoint(x: grip - gripHalf, y: side * barOut))
            // A quadratic's middle travels half its control's offset.
            bar.addQuadCurve(
                to: CGPoint(x: grip + gripHalf, y: side * barOut), control: CGPoint(x: grip, y: side * (barOut - 2 * bow * press))
            )
            context.stroke(bar, with: .color(touch.opacity(0.35 + 0.65 * press)), style: StrokeStyle(lineWidth: barWeight, lineCap: .round))
        }
    }

    private static func drawFingertip(in context: GraphicsContext, near: Double, opacity: Double) {
        let middle = -(74 - 34 * near)
        var finger = context
        finger.opacity = opacity
        finger.addFilter(.shadow(color: touch.opacity(0.45), radius: 7, x: 0, y: 5))
        finger.fill(Path(ellipseIn: CGRect(x: grip - 38, y: middle - 24, width: 76, height: 48)), with: .color(touch))
    }

    // The Pencil's own whites and grays, the same in every theme, because the
    // Pencil is, and one blue for the hand on it.

    // macaron: one-off Apple Pencil is white whatever the theme
    private static let light = Color(white: 0.96)
    // macaron: one-off the barrel's top edge, turning away from the light
    private static let edge = Color(white: 0.92)
    // macaron: one-off the flat side down the barrel
    private static let flat = Color(white: 0.9)
    // macaron: one-off the shading that makes a white barrel read as round
    private static let shade = Color(white: 0.8)
    // macaron: one-off a line and a shadow round the barrel, so it holds on a white card
    private static let outline = Color(white: 0, opacity: 0.2)
    // macaron: one-off the gray cone of Apple Pencil's tip
    private static let tipLight = Color(white: 0.85)
    // macaron: one-off the cone's underside
    private static let tipShade = Color(white: 0.74)
    // macaron: one-off the dark ring where the tip meets the barrel
    private static let ring = Color(white: 0.47)
    // macaron: one-off the blue iPadOS plays a gesture in, deep enough to be seen on white
    static let touch = Color(red: 30 / 255, green: 136 / 255, blue: 240 / 255)
}

/// The wheel in a gesture's picture, as it opens round the tip, and set out by
/// tapping its places.
struct WheelPicture: View {
    let ring: WheelRing
    let places: [WheelPlace]
    let widths: ToolWidths
    let colors: ColorBook
    let hand: WritingHand
    /// The place being given a tool.
    @Binding var place: Int?

    @Environment(\.macaron) private var theme

    /// Small enough for all of it, and as large as that lets neighboring
    /// places each be a finger across.
    static let scale: CGFloat = 0.82
    private static let touch: CGFloat = 44

    /// Where the tip is in a picture of `size`: as far in as what is past the
    /// ring reaches.
    static func tip(in size: CGSize, hand: WritingHand) -> CGPoint {
        CGPoint(x: hand == .right ? 156 : size.width - 156, y: 154)
    }

    /// The same, in the wheel's own measures.
    static func middle(in size: CGSize, hand: WritingHand) -> CGPoint {
        let tip = tip(in: size, hand: hand)
        return CGPoint(x: tip.x / scale, y: tip.y / scale)
    }

    var body: some View {
        GeometryReader { space in
            ZStack(alignment: .topLeading) {
                WheelFace(
                    ring: ring, places: places, sight: WheelSight(isShown: true, pointed: nil, lead: place ?? pen),
                    widths: widths, colors: colors, pages: theme.invertsMix ? .dark : .light
                )
                .frame(width: space.size.width / Self.scale, height: space.size.height / Self.scale)
                .scaleEffect(Self.scale, anchor: .topLeading)
                .frame(width: space.size.width, height: space.size.height, alignment: .topLeading)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                ForEach(places.indices, id: \.self) { index in
                    let at = ring.point(of: .place(index)) ?? .zero
                    Button {
                        place = place == index ? nil : index
                    } label: {
                        Circle()
                            .strokeBorder(theme.accent.color, lineWidth: 2)
                            .padding(Spacing.xxs)
                            .opacity(place == index ? 1 : 0)
                            .frame(width: Self.touch, height: Self.touch)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(hand.lean(to: index)): \(places[index].item.title)")
                    .accessibilityAddTraits(place == index ? .isSelected : [])
                    .position(x: at.x * Self.scale, y: at.y * Self.scale)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Tool wheel")
    }

    /// The place whose colors and widths it shows with none chosen.
    private var pen: Int? {
        places.firstIndex { $0.item == .pen } ?? places.firstIndex { !$0.options.isEmpty }
    }
}

extension WritingHand {
    /// The way to a place on the wheel, in words.
    func lean(to place: Int) -> String {
        let (near, far) = self == .right ? ("left", "right") : ("right", "left")
        return switch place {
        case 0: "Lean down"
        case 1: "Lean \(near)"
        case 2: "Lean up and \(near)"
        case 3: "Lean up"
        case 4: "Lean up and \(far)"
        default: "Lean \(far)"
        }
    }
}
