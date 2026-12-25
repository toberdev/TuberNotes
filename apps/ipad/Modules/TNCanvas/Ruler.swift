import CoreGraphics
import Foundation
import TNModel

/// The ruler as it lies on the glass: where its middle is, how far it is
/// turned, and how long it is, in the canvas's own points (`Docs/Contract.md`,
/// *The ruler lies on the page, and a line begun at its edge runs along it*).
///
/// All of it is arithmetic, so what a line does at an edge and what fingers do
/// to the ruler are tested with neither a Pencil nor a view.
struct Ruler: Equatable, Sendable {
    var middle: CGPoint
    /// Clockwise as the screen has it, in radians. The measured edge is the
    /// upper one at none.
    var turn: CGFloat
    var length: CGFloat

    static let thickness: CGFloat = 88
    static let radius: CGFloat = 14
    /// How far outside an edge a line may begin and still be the ruler's.
    static let reach: CGFloat = 18

    /// As long as fits across the window however it is turned, and no longer
    /// than reads as one ruler.
    static func length(in window: CGSize) -> CGFloat {
        min(max(min(window.width, window.height) * 0.92, 240), 880)
    }

    /// The way along it, from its first mark to its last.
    var along: CGVector { CGVector(dx: cos(turn), dy: sin(turn)) }
    /// The way across it, from the measured edge to the other.
    var across: CGVector { CGVector(dx: -sin(turn), dy: cos(turn)) }

    /// `point` by the ruler: how far along it from its middle, and how far
    /// across.
    func place(of point: CGPoint) -> CGPoint {
        let from = CGVector(dx: point.x - middle.x, dy: point.y - middle.y)
        return CGPoint(x: from.dx * along.dx + from.dy * along.dy, y: from.dx * across.dx + from.dy * across.dy)
    }

    /// Whether `point` is on it, or within `slack` of it.
    func covers(_ point: CGPoint, slack: CGFloat = 0) -> Bool {
        let place = place(of: point)
        return abs(place.x) <= length / 2 + slack && abs(place.y) <= Self.thickness / 2 + slack
    }

    /// The middle of the measured edge: what stays where it was on the page
    /// as the page is zoomed.
    var measuredMiddle: CGPoint {
        get { CGPoint(x: middle.x - across.dx * Self.thickness / 2, y: middle.y - across.dy * Self.thickness / 2) }
        set { middle = CGPoint(x: newValue.x + across.dx * Self.thickness / 2, y: newValue.y + across.dy * Self.thickness / 2) }
    }

    /// The long edge a line beginning at `point` runs along, if it begins on
    /// the ruler or near one: the nearer of the two.
    func edge(at point: CGPoint) -> Edge? {
        let place = place(of: point)
        guard abs(place.x) <= length / 2, abs(place.y) <= Self.thickness / 2 + Self.reach else { return nil }
        let side: CGFloat = place.y < 0 ? -1 : 1
        let out = CGVector(dx: across.dx * side, dy: across.dy * side)
        return Edge(
            point: CGPoint(x: middle.x + out.dx * Self.thickness / 2, y: middle.y + out.dy * Self.thickness / 2),
            along: along, out: out
        )
    }

    /// A long edge: a point on it, the way along it, and the way off the ruler.
    struct Edge: Equatable {
        let point: CGPoint
        let along: CGVector
        let out: CGVector
    }

    // MARK: Its angle

    /// The angle a person reads: from level, counterclockwise, from 0 up to
    /// 180.
    var degrees: Int {
        let read = (-turn * 180 / .pi).truncatingRemainder(dividingBy: 180)
        let whole = Int((read < 0 ? read + 180 : read).rounded())
        return whole == 180 ? 0 : whole
    }

    /// The stops a turning ruler is held at: every 15 degrees, and a little
    /// wider at the quarters and the eighths, which are asked for most.
    static func stop(near turn: CGFloat) -> CGFloat? {
        let step = CGFloat.pi / 12
        let count = (turn / step).rounded()
        let wide = Int(count).isMultiple(of: 3)
        let stop = count * step
        return abs(turn - stop) <= (wide ? 1.75 : 1.1) * .pi / 180 ? stop : nil
    }

    /// Turned to read `degrees`, the short way round, about its own middle.
    func turned(to degrees: Int) -> Ruler {
        let wanted = -CGFloat(degrees) * .pi / 180
        var by = (wanted - turn).truncatingRemainder(dividingBy: .pi)
        if by > .pi / 2 { by -= .pi }
        if by <= -.pi / 2 { by += .pi }
        var next = self
        next.turn += by
        return next
    }

    /// Whether its numbers would be read upside down as they are, and so are
    /// drawn the other way up.
    var readsUpsideDown: Bool { cos(turn) < -0.001 || abs(cos(turn)) <= 0.001 && sin(turn) > 0 }
}

/// The line a stroke begun at the ruler's edge runs along, on the page: half
/// the pen's width off the edge, so the ink touches the ruler and none of it
/// is under it.
struct RulerLine: Equatable, Sendable {
    let point: CGPoint
    let along: CGVector
    /// A board's edge, which the ink stops at.
    let limit: CGRect?

    /// `edge`, as it lies on the glass over a page `zoom` times its size with
    /// its origin at `origin`.
    init(_ edge: Ruler.Edge, halfWidth: CGFloat, zoom: CGFloat, origin: CGPoint, limit: CGRect? = nil) {
        point = CGPoint(
            x: (edge.point.x - origin.x) / zoom + edge.out.dx * halfWidth,
            y: (edge.point.y - origin.y) / zoom + edge.out.dy * halfWidth
        )
        along = edge.along
        self.limit = limit
    }

    /// `from`, moved straight across onto the line.
    func nearest(to from: CGPoint) -> CGPoint {
        var far = (from.x - point.x) * along.dx + (from.y - point.y) * along.dy
        if let limit {
            // The part of the line that is on the board.
            var least = -CGFloat.infinity, most = CGFloat.infinity
            for (at, step, low, high) in [(point.x, along.dx, limit.minX, limit.maxX), (point.y, along.dy, limit.minY, limit.maxY)]
                where abs(step) > 1e-6 {
                let ends = [(low - at) / step, (high - at) / step].sorted()
                least = max(least, ends[0])
                most = min(most, ends[1])
            }
            if least <= most { far = min(max(far, least), most) }
        }
        return CGPoint(x: point.x + along.dx * far, y: point.y + along.dy * far)
    }

    /// A point of a stroke, on the line: its time, its force and its tilt are
    /// the hand's.
    func takes(_ sample: PenSample) -> PenSample {
        let at = nearest(to: CGPoint(x: Double(sample.x), y: Double(sample.y)))
        var moved = sample
        moved.x = Float(at.x)
        moved.y = Float(at.y)
        return moved
    }
}

/// The fingers on the ruler, and what they have done to it: one slides it,
/// two turn it, and it stays under both.
struct RulerGrip {
    /// How far a finger travels before the ruler goes with it, so a hand laid
    /// on it, or a tap on its angle, moves nothing.
    static let slop: CGFloat = 6
    /// And for a finger that was on it while the Pencil drew: it has been
    /// holding the ruler still.
    static let slopAfterPencil: CGFloat = 24

    private struct Finger {
        let id: Int
        var start: CGPoint
        var now: CGPoint
    }

    private var fingers: [Finger] = []
    /// The ruler as it lay when the fingers were last counted anew.
    private var start: Ruler
    private var slop = RulerGrip.slop
    /// Whether it goes with the fingers yet.
    private(set) var isMoving = false
    /// Whether anything has moved it since the first finger came down.
    private(set) var hasMoved = false

    init(_ ruler: Ruler) { start = ruler }

    var isEmpty: Bool { fingers.isEmpty }
    var count: Int { fingers.count }

    /// Another finger. A third holds nothing.
    mutating func land(_ id: Int, at point: CGPoint, on ruler: Ruler) {
        guard fingers.count < 2, !fingers.contains(where: { $0.id == id }) else { return }
        restart(from: ruler)
        fingers.append(Finger(id: id, start: point, now: point))
    }

    mutating func lift(_ id: Int, from ruler: Ruler) {
        guard fingers.contains(where: { $0.id == id }) else { return }
        fingers.removeAll { $0.id == id }
        restart(from: ruler)
    }

    /// The Pencil is on the page: whatever the fingers do now is not for the
    /// ruler, and they begin again from where they are.
    mutating func hold(_ ruler: Ruler) {
        restart(from: ruler)
        slop = Self.slopAfterPencil
        isMoving = false
    }

    private mutating func restart(from ruler: Ruler) {
        start = ruler
        for index in fingers.indices { fingers[index].start = fingers[index].now }
    }

    mutating func move(_ id: Int, to point: CGPoint) {
        guard let index = fingers.firstIndex(where: { $0.id == id }) else { return }
        fingers[index].now = point
    }

    /// The ruler as the fingers have it now, and the stop it is held at. Nil
    /// while they have not gone far enough to mean it.
    mutating func take() -> (ruler: Ruler, stop: CGFloat?)? {
        if !isMoving {
            guard fingers.contains(where: { hypot($0.now.x - $0.start.x, $0.now.y - $0.start.y) > slop }) else { return nil }
            isMoving = true
            hasMoved = true
            slop = Self.slop
            // From here, not from where the finger landed: it would jump.
            restart(from: start)
            return nil
        }
        var ruler = start
        guard let first = fingers.first else { return nil }
        guard let second = fingers.dropFirst().first else {
            ruler.middle.x += first.now.x - first.start.x
            ruler.middle.y += first.now.y - first.start.y
            return (ruler, nil)
        }
        let before = CGVector(dx: second.start.x - first.start.x, dy: second.start.y - first.start.y)
        let after = CGVector(dx: second.now.x - first.now.x, dy: second.now.y - first.now.y)
        // Two fingers on one spot say nothing about a turn.
        guard hypot(before.dx, before.dy) > 1, hypot(after.dx, after.dy) > 1 else { return nil }
        var by = atan2(after.dy, after.dx) - atan2(before.dy, before.dx)
        if by > .pi { by -= 2 * .pi }
        if by < -.pi { by += 2 * .pi }
        let stop = Ruler.stop(near: start.turn + by)
        if let stop { by = stop - start.turn }
        ruler.turn = start.turn + by
        // Round the middle of the two, which goes where they go.
        let from = CGPoint(x: (first.start.x + second.start.x) / 2, y: (first.start.y + second.start.y) / 2)
        let to = CGPoint(x: (first.now.x + second.now.x) / 2, y: (first.now.y + second.now.y) / 2)
        let arm = CGVector(dx: start.middle.x - from.x, dy: start.middle.y - from.y)
        ruler.middle = CGPoint(x: to.x + arm.dx * cos(by) - arm.dy * sin(by), y: to.y + arm.dx * sin(by) + arm.dy * cos(by))
        return (ruler, stop)
    }
}

/// The ruler's marks: the page's own inches or centimeters, as far apart as
/// they are on the glass at a zoom.
struct RulerMarks: Equatable {
    enum Unit { case inches, centimeters }

    /// One mark: how far along from the first, how long, and its number.
    struct Mark: Equatable {
        let at: CGFloat
        let length: CGFloat
        let number: Int?
    }

    let marks: [Mark]

    /// From the ruler's end to its first mark.
    static let margin: CGFloat = 20
    static let longest: CGFloat = 24
    /// The closest two marks, and two numbers, are drawn.
    private static let gap: CGFloat = 7
    private static let numberGap: CGFloat = 34

    init(_ unit: Unit, zoom: CGFloat, length: CGFloat) {
        let points: CGFloat = unit == .inches ? 72 : 72 / 2.54
        let size = max(points * zoom, 0.0001)
        let room = length - 2 * Self.margin
        // What a number is put on: each, or every second, fifth, tenth.
        var each = 1
        for step in Self.steps {
            each = step
            if CGFloat(step) * size >= Self.numberGap { break }
        }
        // How finely each of those is divided: a half, a quarter, an eighth of
        // an inch, a tenth of a centimeter.
        let divisions = each > 1 ? (each.isMultiple(of: 5) ? [1, 5, 10] : [1, 2]) : unit == .inches ? [1, 2, 4, 8, 16] : [1, 2, 10]
        let fine = divisions.last { CGFloat(each) * size / CGFloat($0) >= Self.gap } ?? 1
        let step = CGFloat(each) * size / CGFloat(fine)
        let half = fine.isMultiple(of: 2) ? fine / 2 : nil
        marks = (0...max(Int((room / step).rounded(.down)), 0)).map { index in
            let isNumbered = index.isMultiple(of: fine)
            let long: CGFloat = isNumbered ? Self.longest : half.map { index.isMultiple(of: $0) } == true ? 16 : 10
            return Mark(at: Self.margin + CGFloat(index) * step, length: long, number: isNumbered ? index / fine * each : nil)
        }
    }

    private static let steps = [1, 2, 5, 10, 20, 50, 100, 200, 500, 1000]

    /// What the person measures in.
    static var unit: Unit { Locale.current.measurementSystem == .us ? .inches : .centimeters }
}
