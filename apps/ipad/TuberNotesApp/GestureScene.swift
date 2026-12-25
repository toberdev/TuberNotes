import CoreGraphics
import Foundation
import TNEditor
import TNModel
import TNNotebook

/// What a gesture's picture plays: the gesture, and what comes of it.
struct GesturePlay: Equatable {
    /// What is said over the page once the gesture is made, one after
    /// another where there are two.
    struct Note: Equatable {
        let title: String
        let symbol: Icon
    }

    let gesture: SettingsGesture
    var notes: [Note] = []
    /// False for a gesture that is off: it is made, and nothing comes of it.
    var isOn = true
    var opensWheel = false
    /// What the tip writes with while the barrel is squeezed.
    var squeezed = SqueezeTool.nothing
    var circleHold = CircleHold.either
    /// Words that go, for the fingers' undo.
    var takesBack = false
    var opensMenu = false
    var opensText = false
}

/// One moment of a gesture's picture, as plain values. It is worked out on a
/// page `size` large; a narrower picture draws it smaller.
struct GestureScene {
    static let size = CGSize(width: 460, height: 240)
    /// How long the gesture takes to play before it starts over.
    static let lasts: TimeInterval = 3

    /// How the Pencil lies: its tip, the way its barrel goes from there in
    /// degrees below the level, and how large it is.
    struct Pose: Equatable {
        var tip: CGPoint
        var slope: Double
        var scale: CGFloat
    }

    struct Line {
        enum Ink { case pen, highlighter, selection }
        var points: [CGPoint]
        var ink: Ink
        var opacity = 1.0
        var isClosed = false
    }

    private(set) var pencil: Pose?
    /// How far the marks either side of the grip are pressed in, or nil with
    /// no marks.
    private(set) var press: Double?
    /// The fingertip over the barrel: how near, and how plain.
    private(set) var tap: (near: Double, opacity: Double)?
    /// The handwriting: how plain, how far it is from the middle of the
    /// picture, and how much of it from the left an eraser has taken.
    private(set) var word: (opacity: Double, offset: CGSize, rubbed: CGFloat)?
    private(set) var lines: [Line] = []
    /// The ring that closes while the tip rests: how far it has.
    private(set) var wait: (at: CGPoint, share: Double)?
    private(set) var fingers: [(at: CGPoint, radius: CGFloat, opacity: Double)] = []
    private(set) var note: (number: Int, opacity: Double)?
    private(set) var menu = 0.0
    private(set) var caret = 0.0

    /// Where the handwriting is, `size` large, when nothing moves it.
    static func word(_ size: CGSize) -> CGRect {
        CGRect(x: (Self.size.width - size.width) / 2, y: 118 - size.height / 2, width: size.width, height: size.height)
    }

    /// The picture's moment at `t`, from 0 to 1, or nil for the one that says
    /// the most standing still.
    init(_ play: GesturePlay, at t: Double?, hand: WritingHand, word size: CGSize) {
        switch play.gesture {
        case .squeeze, .doubleTap, .holdStill: playBarrel(play, at: t, hand: hand)
        case .squeezeAndWrite: playSqueezeAndWrite(play, at: t, hand: hand, word: Self.word(size))
        case .scribble, .circle, .drawAndHold: playWriting(play, at: t, word: Self.word(size))
        case .twoFingers, .threeFingers, .fingerDoubleTap: playFingers(play, at: t)
        }
    }

    /// The Pencil somewhere else, which the wheel's picture has it.
    func with(pencil: Pose) -> GestureScene {
        var next = self
        next.pencil = pencil
        if let wait { next.wait = (pencil.tip, wait.share) }
        return next
    }

    // MARK: On the barrel

    private mutating func playBarrel(_ play: GesturePlay, at t: Double?, hand: WritingHand) {
        let tip = CGPoint(x: hand == .right ? 76 : Self.size.width - 76, y: 122)
        pencil = Pose(tip: tip, slope: 8, scale: 0.95)
        let after: Double
        switch play.gesture {
        case .squeeze:
            // Held for as long as the wheel it holds open is there.
            let lets = play.opensWheel ? (0.84, 0.92) : (0.34, 0.42)
            press = t.map { Self.ease($0, 0.12, 0.22) * (1 - Self.ease($0, lets.0, lets.1)) } ?? 1
            after = 0.36
        case .doubleTap:
            tap = t.map { (Self.twice($0, 0.1, 0.4), Self.ease($0, 0, 0.06) * (1 - Self.ease($0, 0.4, 0.46))) } ?? (1, 1)
            after = 0.42
        default:
            if play.isOn { wait = (tip, t.map { $0 < 0.32 ? Self.ease($0, 0.08, 0.3) : 0 } ?? 0.5) }
            after = 0.34
        }
        guard play.isOn, !play.notes.isEmpty else { return }
        let opacity = t.map { Self.ease($0, after, after + 0.08) * (1 - Self.ease($0, 0.9, 0.97)) } ?? 1
        note = (play.notes.count > 1 && (t ?? 0) >= 0.68 ? 1 : 0, opacity)
    }

    // MARK: With the barrel squeezed

    private mutating func playSqueezeAndWrite(_ play: GesturePlay, at t: Double?, hand: WritingHand, word: CGRect) {
        // Room for the hand on the side it is on.
        let offset = CGSize(width: hand == .right ? -76 : 76, height: -34)
        let word = word.offsetBy(dx: offset.width, dy: offset.height)
        press = t.map { Self.ease($0, 0.06, 0.14) * (1 - Self.ease($0, 0.5, 0.56)) } ?? 1
        let path: [CGPoint] = switch play.squeezed {
        case .nothing: Self.path { CGPoint(x: word.minX + word.width * $0, y: word.maxY + 20 + 7 * sin($0 * 14)) }
        case .highlighter, .eraser: Self.path { CGPoint(x: word.minX + word.width * $0, y: word.midY + 4) }
        case .boxLasso: Self.box(word.insetBy(dx: -14, dy: -4))
        case .lasso: Self.loop(round: word, by: CGSize(width: 20, height: 8))
        }
        let share = t.map { Self.ease($0, 0.18, 0.72) } ?? 1
        let drawn = Self.start(of: path, share), tip = drawn[drawn.count - 1]
        pencil = Pose(tip: tip, slope: 26, scale: 0.6)
        self.word = (1, offset, play.squeezed == .eraser ? tip.x - word.minX : 0)
        let opacity = t.map { 1 - Self.ease($0, 0.92, 0.98) } ?? 1
        switch play.squeezed {
        case .nothing: lines = [Line(points: drawn, ink: .pen, opacity: opacity)]
        case .highlighter: lines = [Line(points: drawn, ink: .highlighter, opacity: opacity)]
        case .eraser: break
        case .lasso, .boxLasso: lines = [Line(points: drawn, ink: .selection, opacity: opacity, isClosed: share == 1)]
        }
    }

    // MARK: With the tip

    private mutating func playWriting(_ play: GesturePlay, at t: Double?, word: CGRect) {
        let gone = t.map { 1 - Self.ease($0, 0.94, 0.99) } ?? 1
        var tip: CGPoint
        switch play.gesture {
        case .scribble:
            let drawn = Self.start(
                of: Self.path(90) { CGPoint(x: word.minX + word.width * $0, y: word.midY + 24 * sin($0 * 50)) },
                t.map { Self.ease($0, 0.12, 0.6) } ?? 0.8
            )
            tip = drawn[drawn.count - 1]
            let taken = play.isOn ? t.map { Self.ease($0, 0.64, 0.72) } ?? 0 : 0
            self.word = (1 - taken, .zero, 0)
            lines = [Line(points: drawn, ink: .pen, opacity: play.isOn ? 1 - taken : gone)]
        case .circle:
            let later = play.circleHold == .afterDrawing
            let drawn = Self.start(
                of: Self.loop(round: word, by: CGSize(width: 24, height: 12)), t.map { Self.ease($0, 0.1, later ? 0.42 : 0.55) } ?? 1
            )
            tip = drawn[drawn.count - 1]
            // Up off the page and down again on the ring.
            if later, let t { tip.y -= 28 * sin(.pi * min(1, max(0, (t - 0.42) / 0.12))) }
            let selects = play.isOn && (t ?? 1) >= 0.7
            self.word = (1, .zero, 0)
            lines = [Line(points: drawn, ink: selects ? .selection : .pen, opacity: gone, isClosed: selects)]
        default:
            let middle = CGPoint(x: 210, y: 118)
            let turned = play.isOn ? t.map { Self.ease($0, 0.7, 0.78) } ?? 1 : 0
            let drawn = Self.start(of: Self.path { u in
                let a = u * 2 * .pi + 0.5, wobble = 1 + 0.07 * sin(u * 17) + 0.05 * cos(u * 9)
                let rough = CGPoint(x: 86 * wobble * cos(a), y: 72 * wobble * sin(a))
                let round = CGPoint(x: 76 * cos(a), y: 76 * sin(a))
                return CGPoint(x: middle.x + rough.x + (round.x - rough.x) * turned, y: middle.y + rough.y + (round.y - rough.y) * turned)
            }, t.map { Self.ease($0, 0.1, 0.55) } ?? 1)
            tip = drawn[drawn.count - 1]
            lines = [Line(points: drawn, ink: .pen, opacity: gone)]
        }
        pencil = Pose(tip: tip, slope: 50, scale: 0.6)
        if play.isOn, play.gesture != .scribble { wait = (tip, t.map { $0 < 0.7 ? Self.ease($0, 0.56, 0.68) : 0 } ?? 0.5) }
    }

    // MARK: With the fingers

    private mutating func playFingers(_ play: GesturePlay, at t: Double?) {
        let tips: [CGPoint] = switch play.gesture {
        case .twoFingers: [CGPoint(x: 192, y: 176), CGPoint(x: 262, y: 158)]
        case .threeFingers: [CGPoint(x: 156, y: 180), CGPoint(x: 226, y: 154), CGPoint(x: 298, y: 166)]
        default: [CGPoint(x: 230, y: 154)]
        }
        let down = t.map {
            play.gesture == .fingerDoubleTap ? Self.twice($0, 0.1, 0.42) : Self.ease($0, 0.14, 0.22) * (1 - Self.ease($0, 0.28, 0.38))
        } ?? 1
        let there = t.map { Self.ease($0, 0.04, 0.1) * (1 - Self.ease($0, 0.42, 0.52)) } ?? 1
        fingers = tips.map { ($0, 21 + 5 * down, there * (0.35 + 0.5 * down)) }
        let after = t.map { Self.ease($0, 0.42, 0.5) * (1 - Self.ease($0, 0.92, 0.98)) } ?? 1
        if play.takesBack { word = (t == nil ? 0.3 : 1 - after, CGSize(width: 0, height: 14), 0) }
        if play.opensMenu { menu = after }
        if play.opensText { caret = after }
        if !play.notes.isEmpty { note = (0, after) }
    }

    // MARK: Shapes

    /// From 0 to 1 as `t` goes from `start` to `end`, slow at both.
    static func ease(_ t: Double, _ start: Double, _ end: Double) -> Double {
        let share = min(1, max(0, (t - start) / (end - start)))
        return share * share * (3 - 2 * share)
    }

    /// To 1 and back, twice between `start` and `end`.
    private static func twice(_ t: Double, _ start: Double, _ end: Double) -> Double {
        let beat = sin(min(1, max(0, (t - start) / (end - start))) * 2 * .pi)
        return beat * beat
    }

    private static func path(_ steps: Int = 80, _ point: (Double) -> CGPoint) -> [CGPoint] {
        (0...steps).map { point(Double($0) / Double(steps)) }
    }

    private static func start(of path: [CGPoint], _ share: Double) -> [CGPoint] {
        Array(path.prefix(max(1, Int((Double(path.count - 1) * share).rounded())) + 1))
    }

    /// Round a word, as a hand goes round one.
    private static func loop(round word: CGRect, by margin: CGSize) -> [CGPoint] {
        path { u in
            let a = u * 2 * .pi + 0.6
            return CGPoint(
                x: word.midX + (word.width / 2 + margin.width) * cos(a),
                y: word.midY + (word.height / 2 + margin.height + 2 * sin(u * 9)) * sin(a)
            )
        }
    }

    private static func box(_ box: CGRect) -> [CGPoint] {
        let corners = [
            CGPoint(x: box.minX, y: box.minY), CGPoint(x: box.maxX, y: box.minY), CGPoint(x: box.maxX, y: box.maxY),
            CGPoint(x: box.minX, y: box.maxY), CGPoint(x: box.minX, y: box.minY),
        ]
        return path { u in
            let side = min(3, Int(u * 4)), share = u * 4 - Double(side)
            let (a, b) = (corners[side], corners[side + 1])
            return CGPoint(x: a.x + (b.x - a.x) * share, y: a.y + (b.y - a.y) * share)
        }
    }
}
