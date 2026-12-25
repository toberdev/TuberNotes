import CoreGraphics
import Foundation
import TNCore

/// The $Q point-cloud recogniser (Vatavu, Anthony and Wobbrock, "$Q: A
/// Super-Quick, Articulation-Invariant Stroke-Gesture Recognizer for
/// Low-Resource Devices", MobileHCI 2018), as the paper describes it: a
/// stroke is resampled to `size` points, scaled into a unit box, centred on
/// its centroid and laid on a `grid`-square lookup table; a candidate's
/// distance to a template is the weighted greedy matching of the two
/// clouds, both ways, from every `sqrt(size)`-th start, with the lookup
/// table's lower bound skipping a start that cannot win and early
/// abandoning ending a match that already lost.
///
/// A cloud forgets the order and the direction the stroke was drawn in, so
/// one template stands for a circle drawn either way from any start. It
/// keeps the stroke's proportions: a wide scribble and a tall one are
/// different clouds. Pure, and cheap enough to run once at every stroke's
/// end: a few thousand point distances against the handful of templates.
package struct PointCloud: Sendable {
    /// The paper's choices: 32 points and a 64-square table.
    package static let size = 32
    package static let grid = 64

    package let points: [SIMD2<Double>]
    /// For each cell of the table, the index of the cloud's nearest point.
    private let table: [Int]

    /// A cloud from a stroke's points, in any unit. Nil for a stroke with
    /// fewer than two distinct points, which has no shape to compare.
    package init?(_ stroke: [CGPoint]) {
        self.init(strokes: [stroke])
    }

    /// A cloud of several strokes, as $Q takes a gesture of more than one:
    /// resampled along each, never along the jump between them.
    package init?(strokes: [[CGPoint]]) {
        guard let resampled = Self.resample(strokes, to: Self.size) else { return nil }
        let points = Self.normalise(resampled)
        self.points = points
        self.table = Self.lookup(points)
    }

    /// The distance from this cloud to `template`, both ways: zero is the
    /// same cloud. The paper's unit, squared distances in the unit box
    /// weighted by how early each point was matched.
    package func distance(to template: PointCloud, below limit: Double = .infinity) -> Double {
        let forward = Self.match(points, table, against: template, below: limit)
        return Self.match(template.points, template.table, against: self, below: min(limit, forward))
    }

    // MARK: The paper's steps

    private static func squaredLength(_ v: SIMD2<Double>) -> Double { (v * v).sum() }
    private static func length(_ v: SIMD2<Double>) -> Double { squaredLength(v).squareRoot() }

    /// `count` points evenly along the strokes' length, never along the
    /// jump from one stroke to the next; the first point kept.
    static func resample(_ strokes: [[CGPoint]], to count: Int) -> [SIMD2<Double>]? {
        let paths = strokes.map { $0.map { SIMD2(Double($0.x), Double($0.y)) } }.filter { !$0.isEmpty }
        var total = 0.0
        for path in paths {
            for (a, b) in zip(path, path.dropFirst()) { total += Self.length(b - a) }
        }
        guard total > 0, let first = paths.first?.first else { return nil }
        let spacing = total / Double(count - 1)
        var out = [first]
        out.reserveCapacity(count)
        var carried = 0.0
        for path in paths {
            var previous = path[0]
            var index = 1
            while index < path.count {
                let next = path[index]
                let step = Self.length(next - previous)
                if step > 0, carried + step >= spacing {
                    let point = previous + (spacing - carried) / step * (next - previous)
                    out.append(point)
                    previous = point
                    carried = 0
                } else {
                    carried += step
                    previous = next
                    index += 1
                }
            }
        }
        // Rounding leaves the last point short, or one over.
        let last = paths[paths.count - 1]
        while out.count < count { out.append(last[last.count - 1]) }
        return Array(out.prefix(count))
    }

    /// Scaled so the larger side of its box is one, then moved so its
    /// centroid is the origin. Uniform scale: proportions are kept.
    static func normalise(_ points: [SIMD2<Double>]) -> [SIMD2<Double>] {
        var low = SIMD2(Double.infinity, .infinity)
        var high = -low
        for point in points {
            low = pointwiseMin(low, point)
            high = pointwiseMax(high, point)
        }
        let side = max(high.x - low.x, high.y - low.y)
        let scale = side > 0 ? 1 / side : 1
        let scaled = points.map { ($0 - low) * scale }
        let centroid = scaled.reduce(SIMD2<Double>.zero, +) / Double(scaled.count)
        return scaled.map { $0 - centroid }
    }

    /// The cell of the table a point falls in. The table spans -1 to 1 on
    /// each axis, and a normalised cloud lies inside it: its points are in a
    /// unit box and its centroid is in the same box.
    private static func cell(_ point: SIMD2<Double>) -> (Int, Int) {
        let g = Double(grid - 1)
        return (Int(((point.x + 1) / 2 * g).rounded()), Int(((point.y + 1) / 2 * g).rounded()))
    }

    private static func lookup(_ points: [SIMD2<Double>]) -> [Int] {
        var table = [Int](repeating: 0, count: grid * grid)
        let g = Double(grid - 1)
        for row in 0..<grid {
            for column in 0..<grid {
                let at = SIMD2(Double(column) / g * 2 - 1, Double(row) / g * 2 - 1)
                var best = 0
                var nearest = Double.infinity
                for (index, point) in points.enumerated() {
                    let d = Self.squaredLength(point - at)
                    if d < nearest {
                        nearest = d
                        best = index
                    }
                }
                table[row * grid + column] = best
            }
        }
        return table
    }

    /// The best of `points`' matchings against `template`, from every
    /// `sqrt(size)`-th start, skipping a start the table says cannot beat
    /// the best so far.
    private static func match(_ points: [SIMD2<Double>], _ table: [Int], against template: PointCloud, below limit: Double) -> Double {
        let n = points.count
        let step = max(1, Int(Double(n).squareRoot()))
        let bounds = lowerBounds(points, against: template, step: step)
        var best = limit
        var start = 0
        var boundIndex = 0
        while start < n {
            if bounds[boundIndex] < best {
                best = min(best, cloudDistance(points, template.points, start: start, below: best))
            }
            boundIndex += 1
            start += step
        }
        return best
    }

    /// The paper's lower bound for each start: every point matched to its
    /// nearest in the template, through the template's table, weighted as
    /// the matching would weigh it.
    private static func lowerBounds(_ points: [SIMD2<Double>], against template: PointCloud, step: Int) -> [Double] {
        let n = points.count
        var nearest = [Double](repeating: 0, count: n)
        for (index, point) in points.enumerated() {
            let (x, y) = cell(point)
            let other = template.points[template.table[y * grid + x]]
            nearest[index] = Self.squaredLength(point - other)
        }
        let total = nearest.reduce(0, +)
        var bounds: [Double] = []
        var first = 0.0
        for (index, d) in nearest.enumerated() { first += Double(n - index) * d }
        bounds.append(first)
        var running = first
        var start = step
        while start < n {
            // Moving the start by `step` lifts every weight by `step`, less
            // the points that wrapped round from the end to the bottom.
            var lifted = running + Double(step) * total
            for index in (start - step)..<start { lifted -= Double(n) * nearest[index] }
            running = lifted
            bounds.append(running)
            start += step
        }
        return bounds
    }

    /// Greedy matching from `start`: each point in turn takes the nearest
    /// template point still free, weighted by how early it was taken.
    private static func cloudDistance(_ points: [SIMD2<Double>], _ template: [SIMD2<Double>], start: Int, below limit: Double) -> Double {
        let n = points.count
        var free = Array(template.indices)
        var sum = 0.0
        var index = start
        var weight = n
        repeat {
            var bestSlot = 0
            var nearest = Double.infinity
            for (slot, candidate) in free.enumerated() {
                let d = Self.squaredLength(points[index] - template[candidate])
                if d < nearest {
                    nearest = d
                    bestSlot = slot
                }
            }
            free.remove(at: bestSlot)
            sum += Double(weight) * nearest
            if sum >= limit { return sum }
            weight -= 1
            index = (index + 1) % n
        } while index != start
        return sum
    }
}

/// The shapes a pen stroke is compared against at its end: the spec's five,
/// each a few clouds in the proportions a hand draws them. A stroke is the
/// class of its nearest template; only a scribble and a circle mean
/// anything, and the other three are there so a line or a box is not read
/// as either.
package enum StrokeShapeClass: String, Sendable, CaseIterable {
    case scribble, circle, rectangle, line, equals

    /// The class of the nearest template, and its distance. The stroke is
    /// turned first so its main axis lies across, as every template's does:
    /// $Q keeps a stroke's angle, and a scribble over a line written
    /// uphill is still a scribble.
    /// `among` leaves classes out that a reading has already ruled out by
    /// cheaper figures: a stroke that turns sharply is no ring, so a
    /// scribble is not asked about the circles, whose flat ellipses sit
    /// near a flat scribble.
    package static func classify(_ points: [CGPoint], among classes: Set<StrokeShapeClass> = Set(allCases)) -> (shape: StrokeShapeClass, distance: Double)? {
        guard let cloud = PointCloud(levelled(points)) else { return nil }
        var best: (StrokeShapeClass, Double)?
        for (shape, template) in templates where classes.contains(shape) {
            let d = cloud.distance(to: template, below: best?.1 ?? .infinity)
            if d < (best?.1 ?? .infinity) { best = (shape, d) }
        }
        return best
    }

    /// `points` turned about their centroid so the axis they spread along
    /// most, by their second moments, lies across.
    static func levelled(_ points: [CGPoint]) -> [CGPoint] {
        guard !points.isEmpty else { return points }
        let n = Double(points.count)
        let cx = points.reduce(0) { $0 + Double($1.x) } / n
        let cy = points.reduce(0) { $0 + Double($1.y) } / n
        var xx = 0.0, yy = 0.0, xy = 0.0
        for p in points {
            let dx = Double(p.x) - cx, dy = Double(p.y) - cy
            xx += dx * dx
            yy += dy * dy
            xy += dx * dy
        }
        let angle = 0.5 * atan2(2 * xy, xx - yy)
        let (c, s) = (cos(-angle), sin(-angle))
        return points.map { p in
            let dx = Double(p.x) - cx, dy = Double(p.y) - cy
            return CGPoint(x: dx * c - dy * s, y: dx * s + dy * c)
        }
    }

    /// Built once: each template's own table is the costly part.
    private static let templates: [(StrokeShapeClass, PointCloud)] = {
        var out: [(StrokeShapeClass, PointCloud)] = []
        func add(_ shape: StrokeShapeClass, _ strokes: [CGPoint]...) {
            let all = levelled(strokes.flatMap { $0 })
            var split: [[CGPoint]] = []
            var at = 0
            for stroke in strokes {
                split.append(Array(all[at..<(at + stroke.count)]))
                at += stroke.count
            }
            guard let cloud = PointCloud(strokes: split) else {
                TNPrecondition.fail("a \(shape) template with no length")
            }
            out.append((shape, cloud))
        }
        // Scribbles: back and forth along the long side, four to twelve
        // passes, from a flat one over a long word to a square one over a
        // letter.
        for (width, height) in [(8.0, 1.0), (5.0, 1.0), (3.0, 1.0), (1.8, 1.0), (1.0, 1.0)] {
            for passes in [4, 6, 9, 12] {
                add(.scribble, Template.zigzag(width: width, height: height, passes: passes))
            }
        }
        // Circles: a ring, and ellipses round a word or a column.
        for (width, height) in [(1.0, 1.0), (2.0, 1.0), (3.5, 1.0), (5.5, 1.0), (8.0, 1.0)] {
            add(.circle, Template.ellipse(width: width, height: height))
        }
        for (width, height) in [(1.0, 1.0), (2.5, 1.0), (1.0, 2.0)] {
            add(.rectangle, Template.rectangle(width: width, height: height))
        }
        add(.line, [CGPoint(x: 0, y: 0), CGPoint(x: 1, y: 0)])
        add(.line, [CGPoint(x: 0, y: 0), CGPoint(x: 1, y: 0.15)])
        // An equals sign: two strokes in $Q's way, one cloud of both lines,
        // the order between them forgotten.
        add(.equals, Template.line(length: 1, steps: 16), Template.line(length: 1, steps: 16).map { CGPoint(x: $0.x, y: 0.35) })
        return out
    }()
}

/// The templates' own geometry. Plain shapes, drawn as a hand would trace
/// them.
package enum Template {
    package static func zigzag(width: Double, height: Double, passes: Int) -> [CGPoint] {
        let horizontal = width >= height
        var points: [CGPoint] = []
        for pass in 0...passes {
            let along = pass.isMultiple(of: 2) ? 0.0 : 1.0
            let across = Double(pass) / Double(passes)
            points.append(horizontal
                ? CGPoint(x: along * width, y: across * height)
                : CGPoint(x: across * width, y: along * height))
        }
        return points
    }

    package static func ellipse(width: Double, height: Double, turns: Double = 1.05) -> [CGPoint] {
        let steps = 64
        return (0...steps).map { step in
            let a = Double(step) / Double(steps) * turns * 2 * .pi
            return CGPoint(x: width / 2 * cos(a), y: height / 2 * sin(a))
        }
    }

    /// Points along a line across, for a template of more than one stroke:
    /// a cloud joined end to end would add the jump between them.
    package static func line(length: Double, steps: Int) -> [CGPoint] {
        (0...steps).map { CGPoint(x: Double($0) / Double(steps) * length, y: 0) }
    }

    package static func rectangle(width: Double, height: Double) -> [CGPoint] {
        [CGPoint(x: 0, y: 0), CGPoint(x: width, y: 0), CGPoint(x: width, y: height), CGPoint(x: 0, y: height), CGPoint(x: 0, y: 0)]
    }
}

/// A path walked at an even spacing, as the gesture readings take it.
package enum StrokeWalk {
    /// In points. Small enough that a cusp lands in one segment, large
    /// enough that a hand tremor does not read as a turn.
    package static let spacing: CGFloat = 2

    package static func points(along curve: [CGPoint], every distance: CGFloat) -> [CGPoint] {
        guard var last = curve.first else { return [] }
        var points = [last]
        for point in curve.dropFirst() where hypot(point.x - last.x, point.y - last.y) >= distance {
            points.append(point)
            last = point
        }
        if let end = curve.last, end != last { points.append(end) }
        return points
    }

    package static func length(along points: [CGPoint]) -> CGFloat {
        zip(points, points.dropFirst()).reduce(0) { $0 + hypot($1.1.x - $1.0.x, $1.1.y - $1.0.y) }
    }

    package static func bounds(of points: [CGPoint]) -> CGRect {
        guard let first = points.first else { return .null }
        var rect = CGRect(origin: first, size: .zero)
        for point in points.dropFirst() { rect = rect.union(CGRect(origin: point, size: .zero)) }
        return rect
    }
}

/// A loop around ink, for circle to select: whether a stroke reads as a
/// circle drawn round something. The canvas asks it at the hold, and takes
/// what the lasso would take inside it; this reads only the shape. Here,
/// beside the recogniser, because the canvas cannot name the notebook.
package enum CircleReading {
    /// How near the end must come back to the start, over the loop's
    /// diagonal, plus a few points for a small loop drawn tightly. A loop
    /// that runs on past its start closes too.
    package static let closingFraction: CGFloat = 0.25
    package static let closingSlack: CGFloat = 6
    /// The same for a loop that has landed and is pressed on to select:
    /// it need not close, only come most of the way round.
    package static let landedClosingFraction: CGFloat = 0.35

    /// Whether `points`, a stroke's points on the page, make a loop that
    /// the recogniser reads as a circle, its end within `closing` of the
    /// diagonal, and the slack, of its start.
    package static func isCircle(_ points: [CGPoint], closing: CGFloat = closingFraction) -> Bool {
        let walked = StrokeWalk.points(along: points, every: StrokeWalk.spacing)
        guard walked.count >= 8 else { return false }
        // How far the path turns round the middle of its box: a loop goes
        // most of the way round, an arc or a hook does not, however near
        // its ends come.
        let box = StrokeWalk.bounds(of: walked)
        let middle = CGPoint(x: box.midX, y: box.midY)
        var turned: CGFloat = 0
        var once: Int?
        var heading = atan2(walked[0].y - middle.y, walked[0].x - middle.x)
        for (index, point) in walked.enumerated().dropFirst() {
            let next = atan2(point.y - middle.y, point.x - middle.x)
            var step = next - heading
            if step > .pi { step -= 2 * .pi } else if step < -.pi { step += 2 * .pi }
            turned += step
            heading = next
            if once == nil, abs(turned) >= 2 * .pi { once = index }
        }
        guard abs(turned) >= minimumTurn * 2 * .pi else { return false }
        // A loop run on past its start is read once round: the extra arc
        // weighs one side of the cloud and reads as a square's corner.
        let loop = once.map { Array(walked[...$0]) } ?? walked
        guard let first = loop.first, let last = loop.last else { return false }
        let round = StrokeWalk.bounds(of: loop)
        let reach = closing * hypot(round.width, round.height) + closingSlack
        guard hypot(last.x - first.x, last.y - first.y) <= reach else { return false }
        return StrokeShapeClass.classify(loop)?.shape == .circle
    }

    /// The least a loop turns round its middle, in turns.
    package static let minimumTurn: CGFloat = 0.75
}
