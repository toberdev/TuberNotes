import CoreGraphics
import Foundation

/// A stroke as the lines of a page's writing are looked for in: where its
/// ink is, and whether it writes.
package struct WritingMark: Sendable {
    package let points: [CGPoint]
    /// A pen's line. A highlight or a fill writes nothing and goes with the
    /// writing it is on.
    package let isPen: Bool

    package init(points: [CGPoint], isPen: Bool) {
        self.points = points
        self.isPen = isPen
    }
}

extension WritingMark {
    package init(_ stroke: InkStroke) {
        let area = stroke.drawn.area?.rings.joined().map { CGPoint(x: Double($0.x), y: Double($0.y)).applying(stroke.transform.affine) }
        self.init(points: area ?? stroke.pagePoints, isPen: stroke.writes)
    }
}

extension InkStroke {
    /// A pen's line, which may be writing.
    package var writes: Bool { !pen.kind.isHighlighter && !isFill && isVisible }
}

/// The lines of handwriting among some strokes, and the words in each, found
/// from where the ink is and the order it was written in. No model reads it,
/// so it is the same for every alphabet written along a line.
///
/// What it goes by is the *unit*, the height of a small letter: the middle
/// one of all the ups and downs the pen made, which a few tall letters or a
/// drawing among the writing don't move. A line is letters beside each other
/// whose feet stand on one straight line, level or up to 24° off it: feet,
/// because every letter has one there and a few hang lower, while tops stand
/// at two heights. Two lines that a hand let slant apart are told from one
/// another by that.
///
/// What is no line of writing is left out, in `alone`: strokes taller than
/// four letters, such as a box, a bracket or an arrow across lines; the few
/// letters inside such a drawing, which label it; and letters whose feet
/// stand on nothing in common. Writing that runs down the page, or is turned
/// more than 24°, gives no lines at all.
///
/// What is on a line goes with it. A dot, an accent and a cross join the
/// letter they are nearest; an underline, a crossing-out, a ring round a word,
/// a root and a highlight hold together all the words they touch; so does a
/// short bar with writing close over it and close under it, which is a
/// fraction.
package struct HandwrittenLines: Sendable {
    package struct Word: Sendable {
        /// Its strokes, as places among the marks.
        package fileprivate(set) var marks: [Int]
        package fileprivate(set) var box: CGRect
        /// How far below the line's own foot its letters stand, and how much
        /// more than the line they climb.
        fileprivate(set) var drop = 0.0
        fileprivate(set) var tilt = 0.0
        /// How its size compares with the line's, where its letters say.
        fileprivate(set) var size = 1.0
    }

    package struct Line: Sendable {
        /// From the left.
        package fileprivate(set) var words: [Word]
        /// The foot of its letters: `foot + slope * (x - left)`.
        package fileprivate(set) var foot: Double
        package fileprivate(set) var slope: Double
        package fileprivate(set) var left: Double
        package fileprivate(set) var right: Double
        /// How tall its small letters are.
        package fileprivate(set) var height: Double
        fileprivate(set) var letters: Int

        func foot(at x: Double) -> Double { foot + slope * (x - left) }

        /// Around all of it.
        package var box: CGRect { words.reduce(CGRect.null) { $0.union($1.box) } }
    }

    /// Down the page.
    package let lines: [Line]
    /// The marks that are no part of a line.
    package let alone: [Int]
    /// Where each mark is.
    let boxes: [CGRect]
    package let unit: Double
    /// Written from the right, as Hebrew and Arabic are.
    package let runsLeft: Bool

    /// Nil when there is no line of writing in `marks`, which come in the
    /// order they were written.
    package init?(_ marks: [WritingMark]) {
        let shapes = marks.map(Shape.init)
        guard let unit = Self.unit(of: shapes) else { return nil }
        var finder = Finder(shapes: shapes, unit: unit)
        guard !finder.runsDown, finder.findLines() else { return nil }
        lines = finder.finished()
        guard !lines.isEmpty else { return nil }
        self.unit = unit
        boxes = shapes.map(\.box)
        runsLeft = finder.runsLeft
        let held = Set(lines.flatMap { $0.words.flatMap(\.marks) })
        alone = marks.indices.filter { !held.contains($0) && !shapes[$0].box.isNull }
    }

    /// Whether there could be writing among `strokes`: letters are pens' lines
    /// that go up and down, and a few of those are enough to ask. The rest is
    /// looked at only when the person asks for something to be done with it.
    package static func mayBe(in strokes: some Sequence<InkStroke>) -> Bool {
        var turns = 0, letters = 0
        for stroke in strokes where stroke.writes {
            let swings = Shape(WritingMark(stroke)).swings.count
            turns += swings
            if swings > 0 { letters += 1 }
            // A ring is one stroke that goes up and down; so is a word, more
            // often.
            if turns >= (letters > 1 ? 3 : 6) { return true }
        }
        return false
    }

    // MARK: What one stroke is

    struct Shape {
        let box: CGRect
        let isPen: Bool
        /// Where the pen turned from down to up and from up to down, its ends
        /// included, with how far it had come.
        private(set) var feet: [(x: Double, y: Double, fall: Double)] = []
        private(set) var tops: [(x: Double, y: Double, rise: Double)] = []
        /// The ups and downs between those.
        private(set) var swings: [Double] = []
        /// Its height once the climb of a long word is taken out.
        let body: Double

        init(_ mark: WritingMark) {
            isPen = mark.isPen
            var box = CGRect.null
            for point in mark.points { box = box.union(CGRect(origin: point, size: .zero)) }
            self.box = box
            guard mark.isPen, mark.points.count > 1 else {
                body = box.isNull ? 0 : box.height
                return
            }
            // A turn is one that goes on for an eighth of the stroke's own
            // height: less is the hand's shake.
            let slack = max(0.3, min(box.height / 8, 4))
            var low = mark.points[0], high = mark.points[0]
            var goesDown: Bool?
            for point in mark.points.dropFirst() {
                if point.y > low.y { low = point }
                if point.y < high.y { high = point }
                switch goesDown {
                case nil:
                    if low.y - point.y > slack {
                        goesDown = false
                        high = point
                    } else if point.y - high.y > slack {
                        goesDown = true
                        tops.append((high.x, high.y, 0))
                        low = point
                    }
                case true?:
                    if low.y - point.y > slack {
                        let fall = low.y - (tops.last?.y ?? low.y)
                        feet.append((low.x, low.y, fall))
                        swings.append(fall)
                        goesDown = false
                        high = point
                    }
                case false?:
                    if point.y - high.y > slack {
                        if let foot = feet.last {
                            tops.append((high.x, high.y, foot.y - high.y))
                            swings.append(foot.y - high.y)
                        } else {
                            tops.append((high.x, high.y, 0))
                        }
                        goesDown = true
                        low = point
                    }
                }
            }
            let end = goesDown == true ? low : high
            if goesDown == true {
                let fall = end.y - (tops.last?.y ?? end.y)
                feet.append((end.x, end.y, fall))
                swings.append(fall)
            } else if goesDown == false {
                if let foot = feet.last { swings.append(foot.y - end.y) }
                tops.append((end.x, end.y, feet.last.map { $0.y - end.y } ?? 0))
            }
            // The climb of the feet, for a word written in one stroke.
            var climb = 0.0
            if feet.count >= 4, box.width > box.height {
                let line = Fit(feet.map { ($0.x, $0.y, 1) }, steepest: HandwrittenLines.steepest)
                climb = line.slope
            }
            body = climb == 0 ? box.height : {
                let level = mark.points.map { $0.y - climb * ($0.x - box.midX) }
                return (level.max() ?? 0) - (level.min() ?? 0)
            }()
        }
    }

    /// As far off level as a line may be.
    static let steepest = tan(24 * Double.pi / 180)

    /// The height of a small letter: the middle one of the pen's ups and
    /// downs, without those too small to be a letter's.
    static func unit(of shapes: [Shape]) -> Double? {
        let swings = shapes.filter(\.isPen).flatMap(\.swings).sorted()
        guard swings.count >= 3 else { return nil }
        let high = swings[swings.count * 4 / 5]
        let real = swings.filter { $0 >= high / 4 }
        let unit = real[real.count / 2]
        return unit > 0.5 ? unit : nil
    }

    /// A straight line through weighted places.
    struct Fit {
        var middle = 0.0, height = 0.0, slope = 0.0
        /// How far off it they are, on the whole.
        var spread = 0.0

        init(_ places: [(x: Double, y: Double, weight: Double)], steepest: Double, level: Double = 0) {
            var sums = Sums()
            for place in places { sums.add(place.x, place.y, place.weight) }
            self = sums.fit(steepest: steepest, level: level)
        }

        fileprivate init() {}

        func at(_ x: Double) -> Double { height + slope * (x - middle) }
    }

    /// What a fit is made from, which two clusters add up.
    struct Sums {
        var w = 0.0, x = 0.0, y = 0.0, xx = 0.0, xy = 0.0, yy = 0.0

        mutating func add(_ px: Double, _ py: Double, _ weight: Double) {
            w += weight; x += weight * px; y += weight * py
            xx += weight * px * px; xy += weight * px * py; yy += weight * py * py
        }

        static func + (a: Sums, b: Sums) -> Sums {
            Sums(w: a.w + b.w, x: a.x + b.x, y: a.y + b.y, xx: a.xx + b.xx, xy: a.xy + b.xy, yy: a.yy + b.yy)
        }

        /// `level`: how wide the places must reach before a slope is
        /// believed. Less and the line leans toward level.
        func fit(steepest: Double, level: Double) -> Fit {
            var fit = Fit()
            guard w > 0 else { return fit }
            fit.middle = x / w
            fit.height = y / w
            let sxx = xx / w - fit.middle * fit.middle, sxy = xy / w - fit.middle * fit.height, syy = yy / w - fit.height * fit.height
            let slope = sxx + level * level > 1e-9 ? sxy / (sxx + level * level) : 0
            fit.slope = min(max(slope, -steepest), steepest)
            fit.spread = max(0, syy - 2 * fit.slope * sxy + fit.slope * fit.slope * sxx).squareRoot()
            return fit
        }
    }
}

// MARK: - Finding them

extension HandwrittenLines {
    private struct Finder {
        enum Kind { case letter, dot, flat, holder, big, wash, nothing }

        let shapes: [Shape]
        let unit: Double
        private(set) var kinds: [Kind]
        private let letters: [Int]
        /// The line each mark is in, by number, or nil.
        private var line: [Int?]
        private var fits: [Fit] = []
        private(set) var runsLeft = false

        init(shapes: [Shape], unit: Double) {
            self.shapes = shapes
            self.unit = unit
            var kinds = shapes.map { shape -> Kind in
                guard !shape.box.isNull else { return .nothing }
                guard shape.isPen else { return .wash }
                let (w, h) = (shape.box.width, shape.box.height)
                if max(w, h) <= 0.5 * unit { return .dot }
                if shape.body > 4 * unit { return .big }
                if h <= 0.6 * unit || shape.feet.isEmpty { return .flat }
                // A long stroke with next to no ups and downs.
                if w > 2.5 * unit, w > 2 * h, shape.swings.count(where: { $0 > 0.4 * unit }) <= 2 { return .flat }
                return .letter
            }
            // A ring round a word, a root over a sum: few turns, and letters
            // inside it.
            for n in shapes.indices where kinds[n] == .letter && shapes[n].box.width > 1.8 * unit && shapes[n].swings.count(where: { $0 > 0.4 * unit }) <= 4 {
                let inside = shapes[n].box.insetBy(dx: 0.1 * unit, dy: 0.1 * unit)
                let held = shapes.indices.count { $0 != n && kinds[$0] == .letter && inside.contains(CGPoint(x: shapes[$0].box.midX, y: shapes[$0].box.midY)) }
                if held >= 2 { kinds[n] = .holder }
            }
            self.kinds = kinds
            letters = shapes.indices.filter { kinds[$0] == .letter }
            line = Array(repeating: nil, count: shapes.count)
        }

        /// Whether each letter is mostly under the one before it.
        var runsDown: Bool {
            var down = 0, across = 0
            for (a, b) in zip(letters, letters.dropFirst()) {
                let dx = abs(shapes[b].box.midX - shapes[a].box.midX), dy = abs(shapes[b].box.midY - shapes[a].box.midY)
                guard max(dx, dy) > 0.7 * unit, max(dx, dy) < 4 * unit else { continue }
                if dy > 1.2 * dx { down += 1 } else { across += 1 }
            }
            return down + across >= 6 && down > across * 3 / 2
        }

        // MARK: Lines

        mutating func findLines() -> Bool {
            guard !letters.isEmpty else { return false }
            chain()
            settle()
            joinAcrossGaps()
            settle()
            dropWhatIsNoLine()
            return !fits.isEmpty
        }

        /// The feet a letter gives a fit, half a letter up so that they are
        /// in its middle, and no more of them than its width earns: a
        /// crossing-out has dozens.
        private func feet(of n: Int) -> [(x: Double, y: Double, weight: Double)] {
            let feet = shapes[n].feet.filter { $0.fall > 0.35 * unit }
            let most = max(1, shapes[n].box.width / (0.4 * unit))
            let weight = min(1, most / Double(max(feet.count, 1)))
            return feet.map { ($0.x, $0.y, weight) }
        }

        /// Letters as a hand writes them: each beside the one before it and at
        /// its height, until the pen goes back for the next line. Lines that
        /// touch, or run into each other, are told apart by that where nothing
        /// else can. The runs are then joined to those they go on from.
        private mutating func chain() {
            var runs: [[Int]] = []
            for (at, n) in letters.enumerated() {
                let before = at > 0 ? letters[at - 1] : nil
                // The one being written, or one of the few before it, which a
                // word crossed out or put in has come between.
                let on = runs.indices.suffix(4).filter { goesOn(n, after: before, runs[$0]) }.min {
                    (runs[$0].last == before ? -1 : gap(n, runs[$0].suffix(3))) < (runs[$1].last == before ? -1 : gap(n, runs[$1].suffix(3)))
                }
                if let on { runs[on].append(n) } else { runs.append([n]) }
            }
            for (at, run) in runs.enumerated() { for n in run { line[n] = at } }
            refit()
            joinRuns()
        }

        private func gap(_ n: Int, _ others: some Sequence<Int>) -> Double {
            let box = shapes[n].box
            return others.reduce(.infinity) { min($0, max(shapes[$1].box.minX - box.maxX, box.minX - shapes[$1].box.maxX, 0)) }
        }

        private func goesOn(_ n: Int, after before: Int?, _ run: [Int]) -> Bool {
            let last = run.suffix(3), box = shapes[n].box
            // The next one written may be farther off, or, up a steep line,
            // higher.
            let isNext = last.last == before
            let far = isNext ? gap(n, last.suffix(1)) : gap(n, last)
            guard far < (isNext ? 3.6 : 2.2) * unit else { return false }
            // Any two letters of a line are side by side for most of a small
            // letter's height.
            let shared = last.map { other in
                let its = shapes[other].box
                return (min(its.maxY, box.maxY) - max(its.minY, box.minY)) / min(its.height, box.height, unit)
            }.sorted()
            return shared[shared.count / 2] > (isNext && far < 2.6 * unit ? -0.25 : 0.4) && !run.contains { isOver(n, $0) }
        }

        /// Whether two letters stand over one another, as those of one line
        /// don't. One written on top of another is where the other is.
        private func isOver(_ a: Int, _ b: Int) -> Bool {
            let (a, b) = (shapes[a].box, shapes[b].box)
            guard min(a.maxX, b.maxX) - max(a.minX, b.minX) > 0.5 * min(a.width, b.width) else { return false }
            return min(a.maxY, b.maxY) - max(a.minY, b.minY) < 0.4 * min(a.height, b.height)
        }

        /// Runs that go on from each other, or fill a gap in one another, best
        /// matched first.
        private mutating func joinRuns() {
            struct Pair { let a: Int, b: Int, far: Double }
            var members = Array(repeating: [Int](), count: fits.count)
            for n in letters { if let at = line[n] { members[at].append(n) } }
            let spans = reach()
            /// How far apart two are along the line, and how badly their feet
            /// match where they meet; nil when they are no one line.
            func match(_ a: Int, _ b: Int) -> Double? {
                let (few, many) = members[a].count < members[b].count ? (a, b) : (b, a)
                var near = Double.infinity, at = 0.0
                for n in members[few] {
                    let box = shapes[n].box
                    for other in members[many] {
                        let its = shapes[other].box
                        let gap = max(its.minX - box.maxX, box.minX - its.maxX, 0)
                        if gap < near { (near, at) = (gap, its.minX > box.maxX ? (its.minX + box.maxX) / 2 : (its.maxX + box.minX) / 2) }
                    }
                }
                guard near < 2.2 * unit else { return nil }
                // One letter has no slope of its own.
                let off = members[few].count < 3
                    ? members[few].map { self.off($0, fits[many]) }.reduce(0, +) / Double(members[few].count)
                    : abs(fits[few].at(at) - fits[many].at(at)) / unit
                guard off < 0.6 else { return nil }
                let over = members[few].count { n in members[many].contains { isOver(n, $0) } }
                guard Double(over) <= 0.2 * Double(members[few].count) else { return nil }
                return off + 0.15 * near / unit
            }
            var pairs: [Pair] = []
            for a in fits.indices {
                guard let mine = spans[a] else { continue }
                for b in fits.indices where b > a {
                    guard let its = spans[b], its.lowerBound < mine.upperBound + 2.2 * unit, its.upperBound > mine.lowerBound - 2.2 * unit else { continue }
                    if let far = match(a, b) { pairs.append(Pair(a: a, b: b, far: far)) }
                }
            }
            var into = Array(fits.indices)
            func root(_ n: Int) -> Int { into[n] == n ? n : root(into[n]) }
            for pair in pairs.sorted(by: { ($0.far, $0.a, $0.b) < ($1.far, $1.a, $1.b) }) {
                let a = root(pair.a), b = root(pair.b)
                guard a != b, (a, b) == (pair.a, pair.b) || match(a, b) != nil else { continue }
                into[b] = a
                members[a] += members[b]
                members[b] = []
                fits[a] = fit(members[a])
            }
            for n in letters { line[n] = line[n].map(root) }
            tidy()
            refit()
        }

        /// The straight line each line's feet stand on, without the ones that
        /// hang below it or stop short of it.
        private mutating func refit() {
            let count = (line.compactMap(\.self).max() ?? -1) + 1
            var places = Array(repeating: [(x: Double, y: Double, weight: Double)](), count: count)
            for n in letters { if let at = line[n] { places[at] += feet(of: n) } }
            fits = places.map(fit)
        }

        private func fit(_ letters: [Int]) -> Fit { fit(letters.flatMap(feet(of:))) }

        private func fit(_ places: [(x: Double, y: Double, weight: Double)]) -> Fit {
            guard !places.isEmpty else { return Fit() }
            var fit = Fit(places, steepest: HandwrittenLines.steepest, level: 2 * unit)
            // Feet hang below a line more often than they stop above it.
            fit.height -= 0.12 * unit
            for reach in [0.9, 0.6, 0.45, 0.4] {
                let kept = places.map { place -> (x: Double, y: Double, weight: Double) in
                    let off = (place.y - fit.at(place.x)) / (reach * unit)
                    let trust = abs(off) >= 1 ? 0 : (1 - off * off) * (1 - off * off)
                    return (place.x, place.y, place.weight * trust)
                }
                guard kept.contains(where: { $0.weight > 0 }) else { break }
                fit = Fit(kept, steepest: HandwrittenLines.steepest, level: 1.5 * unit)
            }
            return fit
        }

        /// Each letter to the line its feet stand on best, among those that
        /// pass it, twice: the first joining took some from the line above.
        private mutating func settle() {
            for _ in 0..<2 {
                let reach = self.reach()
                for (i, n) in letters.enumerated() {
                    guard let own = line[n] else { continue }
                    let box = shapes[n].box
                    // It stays with the letters written before and after it
                    // unless it is much nearer another line.
                    let beside = [i - 1, i + 1].count { near in
                        guard letters.indices.contains(near), line[letters[near]] == own else { return false }
                        let other = shapes[letters[near]].box
                        return max(other.minX - box.maxX, box.minX - other.maxX) < 2.2 * unit
                    }
                    var best = own, least = off(n, fits[own]) - 0.15 - 0.25 * Double(beside)
                    for at in fits.indices where at != own {
                        guard let span = reach[at], span.upperBound > box.minX - 1.5 * unit, span.lowerBound < box.maxX + 1.5 * unit else { continue }
                        let far = off(n, fits[at])
                        guard far < least, !letters.contains(where: { line[$0] == at && isOver(n, $0) }) else { continue }
                        (best, least) = (at, far)
                    }
                    line[n] = best
                }
                tidy()
                refit()
            }
        }

        /// How far a letter's feet are from a line, in units, the nearest
        /// counting most, since one of a `g`'s two is on it.
        private func off(_ n: Int, _ fit: Fit) -> Double {
            let feet = feet(of: n).map { abs($0.y - fit.at($0.x)) / unit }
            guard let near = feet.min() else { return .infinity }
            return 0.6 * near + 0.4 * min(feet.reduce(0, +) / Double(feet.count), 3)
        }

        private func reach() -> [ClosedRange<Double>?] {
            var reach: [ClosedRange<Double>?] = Array(repeating: nil, count: fits.count)
            for n in letters {
                guard let at = line[n] else { continue }
                let box = shapes[n].box
                reach[at] = min(reach[at]?.lowerBound ?? box.minX, box.minX)...max(reach[at]?.upperBound ?? box.maxX, box.maxX)
            }
            return reach
        }

        /// Numbers without the lines that have come to nothing.
        private mutating func tidy() {
            let kept = Set(line.compactMap(\.self)).sorted()
            let numbers = Dictionary(uniqueKeysWithValues: kept.enumerated().map { ($1, $0) })
            line = line.map { $0.flatMap { numbers[$0] } }
            fits = kept.map { fits[$0] }
        }

        /// Two pieces of one line with a wide gap between them, unless the
        /// same gap runs down between other lines, which makes it two columns.
        private mutating func joinAcrossGaps() {
            struct Gap { let left: Int, right: Int, from: Double, to: Double, y: Double }
            let reach = reach()
            var gaps: [Gap] = []
            for a in fits.indices {
                guard let mine = reach[a] else { continue }
                // Only the nearest piece to its right.
                let next = fits.indices.filter { b in
                    guard b != a, let other = reach[b], other.lowerBound > mine.upperBound - 0.5 * unit, other.lowerBound - mine.upperBound < 5 * unit else { return false }
                    let middle = (mine.upperBound + other.lowerBound) / 2
                    return abs(fits[a].at(middle) - fits[b].at(middle)) < 0.7 * unit
                }.min { (reach[$0]?.lowerBound ?? 0) < (reach[$1]?.lowerBound ?? 0) }
                if let next, let other = reach[next] {
                    gaps.append(Gap(left: a, right: next, from: mine.upperBound, to: other.lowerBound, y: fits[a].at(mine.upperBound)))
                }
            }
            let joins = gaps.filter { gap in
                guard gap.to - gap.from > 2.2 * unit else { return true }
                let beside = gaps.count { other in
                    other.left != gap.left && abs(other.y - gap.y) < 12 * unit && min(other.to, gap.to) - max(other.from, gap.from) > 1.5 * unit
                }
                return beside < 2
            }
            var parent = Array(fits.indices)
            func root(_ n: Int) -> Int { parent[n] == n ? n : root(parent[n]) }
            for gap in joins { parent[root(gap.right)] = root(gap.left) }
            for n in letters { line[n] = line[n].map(root) }
            tidy()
            refit()
        }

        /// What was chained and is no writing: too few letters, or feet that
        /// stand on nothing.
        private mutating func dropWhatIsNoLine() {
            var members: [Int: [Int]] = [:]
            for n in letters { if let at = line[n] { members[at, default: []].append(n) } }
            let big = shapes.indices.filter { kinds[$0] == .big }.map { shapes[$0].box }
            var isLine: Set<Int> = [], maybe: Set<Int> = []
            let reach = reach()
            for (at, members) in members {
                guard let span = reach[at] else { continue }
                let fit = fits[at]
                let feet = members.flatMap(feet(of:))
                let standing = feet.count { abs($0.y - fit.at($0.x)) < 0.32 * unit }
                let middle = CGPoint(x: (span.lowerBound + span.upperBound) / 2, y: fit.at((span.lowerBound + span.upperBound) / 2) - unit / 2)
                // A few letters in a drawing are its labels.
                if feet.count < 9, big.contains(where: { $0.contains(middle) }) { continue }
                guard Double(standing) >= 0.4 * Double(feet.count) else { continue }
                if feet.count >= 4, span.upperBound - span.lowerBound > 1.8 * unit { isLine.insert(at) } else { maybe.insert(at) }
            }
            // `ok` or `2.` is a line where it is over or under one.
            // So is one word by itself.
            if isLine.isEmpty, maybe.count == 1, letters.count >= 3 { isLine = maybe }
            for at in maybe where !isLine.contains(at) {
                guard let span = reach[at] else { continue }
                // A comma, or a last word of one letter, whose feet say little
                // of where it stands, is on the line it is in or goes on from.
                let middle = (span.lowerBound + span.upperBound) / 2
                let foot = letters.reduce(-Double.infinity) { line[$1] == at ? max($0, shapes[$1].box.maxY) : $0 }
                let own = isLine.filter { other in
                    guard let theirs = reach[other] else { return false }
                    return theirs.lowerBound < span.upperBound + 2.5 * unit && theirs.upperBound > span.lowerBound - 2.5 * unit
                }.min { abs(fits[$0].at(middle) - foot) < abs(fits[$1].at(middle) - foot) }
                if let own, abs(fits[own].at(middle) - foot) < 1.4 * unit {
                    for n in letters where line[n] == at { line[n] = own }
                    continue
                }
                let y = fits[at].at(span.lowerBound)
                let isBeside = isLine.contains { other in
                    guard let theirs = reach[other], theirs.lowerBound < span.upperBound + 2 * unit, theirs.upperBound > span.lowerBound - 2 * unit else { return false }
                    let gap = abs(fits[other].at(span.lowerBound) - y)
                    return gap > 1.4 * unit && gap < 7 * unit
                }
                if isBeside { isLine.insert(at) }
            }
            line = line.map { $0.flatMap { isLine.contains($0) ? $0 : nil } }
            tidy()
        }

        // MARK: What goes with them

        mutating func finished() -> [HandwrittenLines.Line] {
            var reach = reach().map { $0 ?? 0...0 }
            /// Where a box is on a line: its middle's height over the foot,
            /// in units, or nil where the line does not pass it.
            func place(_ box: CGRect, on at: Int, slack: Double) -> Double? {
                guard box.maxX > reach[at].lowerBound - slack * unit, box.minX < reach[at].upperBound + slack * unit else { return nil }
                return (fits[at].at(box.midX) - box.midY) / unit
            }
            /// The line of the letter a short mark is nearest, sooner of one
            /// written next to it: a cross and a dot are of a letter, however
            /// near the line above they are.
            func letter(near n: Int) -> Int? {
                let box = shapes[n].box
                guard box.width < 2 * unit else { return nil }
                // A dot can hang farther from its letter than a cross does.
                var best: Int?, least = kinds[n] == .dot ? 1.2 : 0.75
                for other in letters {
                    guard let at = line[other] else { continue }
                    let its = shapes[other].box
                    let far = hypot(max(its.minX - box.maxX, box.minX - its.maxX, 0), max(its.minY - box.maxY, box.minY - its.maxY, 0)) / unit
                    let score = far + (abs(other - n) <= (kinds[n] == .dot ? 3 : 1) ? 0 : 0.35)
                    if score < least { (best, least) = (at, score) }
                }
                return best
            }
            // Bars, rings, roots and highlights first, since a dot may be
            // beside one. Those over more than one line are over none.
            for n in shapes.indices where kinds[n] == .flat || kinds[n] == .holder || kinds[n] == .wash {
                let box = shapes[n].box
                guard box.height <= 4.2 * unit else { continue }
                if kinds[n] == .flat, let own = letter(near: n) {
                    line[n] = own
                    continue
                }
                let on = fits.indices.compactMap { at in place(box, on: at, slack: kinds[n] == .flat ? 3 : 1.5).map { (at, $0) } }.filter { (-1.1...2.4).contains($0.1) }
                guard let nearest = on.min(by: { abs($0.1 - 0.5) < abs($1.1 - 0.5) }) else { continue }
                // Nothing that reaches into the letters of another line too.
                let crossed = fits.indices.count { at in
                    guard place(box, on: at, slack: 0) != nil else { return false }
                    let foot = fits[at].at(box.midX)
                    return min(box.maxY, foot) - max(box.minY, foot - unit) > 0.5 * unit
                }
                guard crossed <= 1 else { continue }
                line[n] = nearest.0
                if kinds[n] == .flat {
                    reach[nearest.0] = min(reach[nearest.0].lowerBound, box.minX)...max(reach[nearest.0].upperBound, box.maxX)
                }
            }
            for n in shapes.indices where kinds[n] == .dot {
                if let own = letter(near: n) {
                    line[n] = own
                    continue
                }
                let on = fits.indices.compactMap { at in place(shapes[n].box, on: at, slack: 2.5).map { (at, $0) } }.filter { (-0.9...2.6).contains($0.1) }
                // Over a letter it is a dot or an accent, and beside its foot
                // a point: nearer than that to the line below, it is not.
                line[n] = on.min { max($0.1 - 1, -$0.1, 0) < max($1.1 - 1, -$1.1, 0) }?.0
            }
            runsLeft = Self.runsLeft(shapes, line, letters, unit)
            return fits.indices.map { made($0) }.sorted { ($0.foot, $0.left) < ($1.foot, $1.left) }
        }

        private static func runsLeft(_ shapes: [Shape], _ line: [Int?], _ letters: [Int], _ unit: Double) -> Bool {
            var left = 0, right = 0
            for (a, b) in zip(letters, letters.dropFirst()) where line[a] != nil && line[a] == line[b] {
                let step = shapes[b].box.midX - shapes[a].box.midX
                if step > 0.4 * unit { right += 1 } else if step < -0.4 * unit { left += 1 }
            }
            return left > right * 2 && left >= 4
        }

        private func made(_ at: Int) -> HandwrittenLines.Line {
            let fit = fits[at]
            let mine = shapes.indices.filter { self.line[$0] == at }
            // Words, by the gaps between letters.
            var words: [[Int]] = []
            var end = -Double.infinity
            for n in mine.filter({ kinds[$0] == .letter }).sorted(by: { shapes[$0].box.minX < shapes[$1].box.minX }) {
                if shapes[n].box.minX - end > 0.6 * unit { words.append([n]) } else { words[words.count - 1].append(n) }
                end = max(end, shapes[n].box.maxX)
            }
            func box(_ marks: [Int]) -> CGRect { marks.reduce(CGRect.null) { $0.union(shapes[$1].box) } }
            func across(_ a: CGRect, _ b: CGRect) -> Double { min(a.maxX, b.maxX) - max(a.minX, b.minX) }
            /// `n` and every word it is over, as one.
            func hold(_ n: Int, _ held: [Int]) {
                guard let first = held.first else { words.append([n]); return }
                words[first] += held.dropFirst().flatMap { words[$0] } + [n]
                for other in held.dropFirst().reversed() { words.remove(at: other) }
            }
            for n in mine where kinds[n] == .flat || kinds[n] == .holder || kinds[n] == .wash {
                hold(n, words.indices.filter { across(box(words[$0]), shapes[n].box) > (kinds[n] == .wash ? 0.3 * unit : 0) })
            }
            for n in mine where kinds[n] == .dot {
                let near = words.indices.min { -across(box(words[$0]), shapes[n].box) < -across(box(words[$1]), shapes[n].box) }
                if let near, across(box(words[near]), shapes[n].box) > -0.9 * unit { words[near].append(n) } else { words.append([n]) }
            }
            var built = words.map { HandwrittenLines.Word(marks: $0.sorted(), box: box($0)) }.sorted { $0.box.minX < $1.box.minX }
            // Two that have come to lie over each other move as one.
            var n = 1
            while n < built.count {
                if across(built[n - 1].box, built[n].box) > 0.35 * unit {
                    built[n - 1].marks = (built[n - 1].marks + built[n].marks).sorted()
                    built[n - 1].box = built[n - 1].box.union(built[n].box)
                    built.remove(at: n)
                } else { n += 1 }
            }
            let left = built.first?.box.minX ?? 0, right = built.map(\.box.maxX).max() ?? 0
            var line = HandwrittenLines.Line(words: built, foot: fit.at(left), slope: fit.slope, left: left, right: right, height: unit, letters: 0)
            for w in line.words.indices { stand(&line.words[w], on: fit) }
            let tops = mine.flatMap(tops(of:)).map { (fit.at($0.x) - $0.y) / unit }
            line.letters = tops.count
            line.height = Self.height(of: tops, near: 1) * unit
            for w in line.words.indices {
                let mine = line.words[w].marks.flatMap(self.tops(of:)).map { (fit.at($0.x) + line.words[w].drop - $0.y) / unit }
                guard mine.count >= 3 else { continue }
                // A word says its size by a few letters, so it is believed by
                // how many, and never far from the line it is in.
                let own = Self.height(of: mine, near: line.height / unit) * unit / line.height
                let trust = Double(mine.count) / Double(mine.count + 4)
                line.words[w].size = min(max(1 + (own - 1) * trust, 0.75), 1.33)
            }
            return line
        }

        private func tops(of n: Int) -> [(x: Double, y: Double)] {
            guard kinds[n] == .letter else { return [] }
            return shapes[n].tops.map { ($0.x, $0.y) }
        }

        /// How a word stands off its line: its own feet's middle one, as far
        /// as a few feet can be believed, and its own climb when it is long
        /// enough to have one.
        private func stand(_ word: inout HandwrittenLines.Word, on fit: Fit) {
            let feet = word.marks.filter { kinds[$0] == .letter }.flatMap(feet(of:)).map { (x: $0.x, y: $0.y - fit.at($0.x), weight: $0.weight) }.filter { abs($0.y) < 0.6 * unit }
            guard feet.count >= 2 else { return }
            let sorted = feet.map(\.y).sorted()
            word.drop = sorted[sorted.count / 2] * Double(feet.count) / Double(feet.count + 2)
            guard feet.count >= 4, word.box.width > 3 * unit else { return }
            let own = Fit(feet.filter { abs($0.y - word.drop) < 0.35 * unit }, steepest: tan(8 * Double.pi / 180), level: 3 * unit)
            // Feet that stand on no line of their own say nothing of one.
            if own.spread < 0.12 * unit { word.tilt = own.slope }
        }

        /// How tall small letters are, in units, from how high the pen turned:
        /// the height that most turns stand at, once or, for the tall letters
        /// and the capitals, one and three quarter times. A word all in
        /// capitals stands at one height, which fits either, and then the one
        /// nearer `near` is meant.
        static func height(of tops: [Double], near: Double) -> Double {
            guard !tops.isEmpty else { return near }
            var best = near, most = 0.0
            for step in 0...80 {
                let height = 0.4 * pow(1.025, Double(step))
                var found = 0.0
                for top in tops {
                    let small = abs(top - height) / (0.2 * height), tall = abs(top - 1.75 * height) / (0.3 * height)
                    found += max(0, 1 - small, 0.85 * (1 - tall))
                }
                found *= 1 - 0.35 * min(abs(log(height / near)) / log(2), 1)
                if found > most { (best, most) = (height, found) }
            }
            return best
        }
    }
}
