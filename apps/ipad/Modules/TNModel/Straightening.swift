import CoreGraphics
import Foundation

/// How far some handwriting is straightened, by the card's three sliders.
package struct StraightenSettings: Sendable, Equatable {
    /// 0 is as it was written; 1 has every line level, on the page's rules or
    /// evenly down the page, and its words standing on it.
    package var straight: Double
    /// 0 is as it was written; 1 has every line's small letters, and every
    /// word's, at one height.
    package var even: Double
    /// How far apart the lines are, beside how far apart they were written.
    package var spacing: Double

    package init(straight: Double = 1, even: Double = 0.65, spacing: Double = 1) {
        self.straight = straight
        self.even = even
        self.spacing = spacing
    }
}

/// Where the words of some handwriting go when it is straightened: a person's
/// own strokes, moved. A word goes as one piece, turned and scaled the same
/// both ways, so no letter's shape changes and nothing written over a word
/// leaves it.
///
/// Each paragraph is evened out by itself, so two columns stay two. A blank
/// line left between lines stays as many lines tall. Lines that start within
/// a letter or two of each other start together; one farther in was indented
/// and keeps it. A line half again as tall as the rest is a heading, and one
/// much smaller a note, and both keep their size.
package struct Straightening: Sendable {
    /// A turn and a scale about `from`, which goes to `to`.
    package struct Move: Sendable, Equatable {
        package var from: CGPoint
        package var to: CGPoint
        package var angle: Double
        package var scale: Double

        package var transform: CGAffineTransform {
            let c = cos(angle) * scale, s = sin(angle) * scale
            return CGAffineTransform(a: c, b: s, c: -s, d: c, tx: to.x - c * from.x + s * from.y, ty: to.y - s * from.x - c * from.y)
        }
    }

    /// The marks that move as one, a word each.
    package private(set) var groups: [[Int]]
    /// The marks that stay where they are.
    package private(set) var alone: [Int]
    package let lineCount: Int
    /// What `StraightenSettings.spacing` may be; one value where no paragraph
    /// has two lines.
    package let spacings: ClosedRange<Double>
    /// How far apart its values are, on paper with rules, where a line is on
    /// one or another; nil where any will do.
    package let spacingStep: Double?

    private let paragraphs: [Paragraph]
    private let bounds: CGRect
    private let runsLeft: Bool
    /// Each place's own, for writing that is in several.
    private let parts: [Straightening]

    private struct Row {
        let line: HandwrittenLines.Line
        /// The foot at its middle, and where it begins: a line starts in its
        /// place and drifts from there.
        let foot: Double
        let begins: Double
        /// Where it starts once lined up with the others, or ends when it
        /// was written from the right.
        var edge: Double
        /// How much its letters have to grow to be the common height.
        let grow: Double
    }

    private struct Paragraph {
        var rows: [Row]
        /// How many lines down each is, blank ones counted.
        let steps: [Int]
        /// Between lines as they were written.
        let pitch: Double
        /// The foot of the first line, once even.
        let first: Double
        /// The paper's rules, with how many apart the lines are written.
        let rules: (first: Double, spacing: Double, apart: Int)?

        func foot(_ n: Int, spacing: Double) -> Double {
            guard let rules else { return first + pitch * spacing * Double(steps[n]) }
            let apart = max(1, (Double(rules.apart) * spacing).rounded())
            return first + rules.spacing * apart * Double(steps[n])
        }
    }

    /// Nil when there is no line of writing among the marks. `rules` are the
    /// page's own lines to write on, and `bounds` is as far as writing goes.
    package init?(_ marks: [WritingMark], rules: (first: Double, spacing: Double)?, bounds: CGRect) {
        guard let found = HandwrittenLines(marks) else { return nil }
        self.init(found, rules: rules, bounds: bounds)
    }

    /// Writing in several places, the cells of a table, each made level by
    /// itself so that none of it leaves its own. `marks` are a place's among
    /// all of them. Nil for no place at all.
    package init?(_ places: [(found: Straightening, marks: [Int])]) {
        guard let first = places.first else { return nil }
        guard places.count > 1 else {
            self = first.found
            groups = first.found.groups.map { $0.map { first.marks[$0] } }
            alone = first.found.alone.map { first.marks[$0] }
            return
        }
        groups = places.flatMap { place in place.found.groups.map { $0.map { place.marks[$0] } } }
        alone = places.flatMap { place in place.found.alone.map { place.marks[$0] } }
        lineCount = places.reduce(0) { $0 + $1.found.lineCount }
        // Every place has one line distance where it is as it was written.
        spacings = places.reduce(0...Double.infinity) { $0.clamped(to: $1.found.spacings) }
        spacingStep = places.compactMap(\.found.spacingStep).max()
        paragraphs = []
        bounds = .null
        runsLeft = false
        parts = places.map(\.found)
    }

    init(_ found: HandwrittenLines, rules: (first: Double, spacing: Double)?, bounds: CGRect) {
        self.bounds = bounds
        parts = []
        runsLeft = found.runsLeft
        alone = found.alone
        lineCount = found.lines.count
        let common = Self.commonHeight(found.lines)
        let still = found.alone.map { found.boxes[$0] }
        var paragraphs: [Paragraph] = []
        for rows in found.paragraphs(rules: rules) {
            let rows = rows.map { line in
                Row(
                    line: line, foot: line.foot(at: (line.left + line.right) / 2), begins: line.foot(at: found.runsLeft ? line.right : line.left),
                    edge: found.runsLeft ? line.right : line.left,
                    grow: Self.grow(line, to: common)
                )
            }
            paragraphs.append(Self.paragraph(rows, unit: found.unit, closest: found.closest, rules: rules))
        }
        self.paragraphs = paragraphs
        groups = paragraphs.flatMap { $0.rows.flatMap { $0.line.words.map(\.marks) } }

        // How far the lines may be spread: twice as far, to the end of the
        // page or to what is under them in the selection.
        var least = 0.0, most = 2.0
        var step: Double?
        let boxes = paragraphs.map { $0.rows.reduce(CGRect.null) { $0.union($1.line.words.reduce(CGRect.null) { $0.union($1.box) }) } }
        for (n, paragraph) in paragraphs.enumerated() {
            guard let last = paragraph.steps.last, last > 0 else { continue }
            let foot = paragraph.foot(paragraph.rows.count - 1, spacing: 1)
            var floor = bounds.maxY
            for box in still + boxes.enumerated().filter({ $0.offset != n }).map(\.element)
            where box.minY > foot && box.minX < boxes[n].maxX && box.maxX > boxes[n].minX {
                floor = min(floor, box.minY)
            }
            let room = floor - found.unit - paragraph.first
            if let rules = paragraph.rules {
                let one = 1 / Double(rules.apart)
                step = min(step ?? 1, one)
                let fits = (room / (rules.spacing * Double(last))).rounded(.down)
                most = min(most == 2 ? .infinity : most, max(1, min(fits, Double(rules.apart + 2)) * one))
                least = max(least, one * max(1, (1.7 * found.unit / rules.spacing).rounded(.up)))
            } else {
                most = min(most, max(1, room / (paragraph.pitch * Double(last))))
                least = max(least, 1.7 * found.unit / paragraph.pitch, 0.6)
            }
        }
        if !paragraphs.contains(where: { $0.rows.count > 1 }) { (least, most) = (1, 1) }
        least = min(least, 1)
        spacings = least...max(most, 1)
        spacingStep = step
    }

    // MARK: Paragraphs

    private static func paragraph(_ rows: [Row], unit: Double, closest: Double, rules: (first: Double, spacing: Double)?) -> Paragraph {
        var rows = rows
        lineUp(&rows, unit: unit)
        let gaps = zip(rows, rows.dropFirst()).map { $1.begins - $0.begins }
        var pitch = closest
        let steps = HandwrittenLines.steps(gaps, closest: closest).reduce(into: [0]) { $0.append($0[$0.count - 1] + $1) }
        if let last = steps.last, last > 0 { pitch = max((rows[rows.count - 1].begins - rows[0].begins) / Double(last), closest) }

        func median(_ values: [Double]) -> Double { values.sorted()[(values.count - 1) / 2] }
        if let rules, rows[0].begins > rules.first - 0.6 * rules.spacing {
            var apart = max(1, Int((pitch / rules.spacing).rounded()))
            if rows.count > 1 { while Double(apart) * rules.spacing < 1.7 * unit { apart += 1 } }
            let at = max(0, median(rows.indices.map { (rows[$0].begins - rules.first) / rules.spacing - Double(apart * steps[$0]) }).rounded())
            return Paragraph(rows: rows, steps: steps, pitch: pitch, first: rules.first + at * rules.spacing, rules: (rules.first, rules.spacing, apart))
        }
        let first = rows.indices.reduce(0.0) { $0 + rows[$1].foot - pitch * Double(steps[$1]) } / Double(rows.count)
        return Paragraph(rows: rows, steps: steps, pitch: pitch, first: first, rules: nil)
    }

    /// Lines that start near each other start together, at the middle one's
    /// place. Where they all climb, each starts farther along than the one
    /// above, which goes when they are level.
    private static func lineUp(_ rows: inout [Row], unit: Double) {
        let lean = rows.map(\.line.slope).sorted()[(rows.count - 1) / 2], top = rows[0].foot
        for n in rows.indices { rows[n].edge += lean * (rows[n].foot - top) }
        let order = rows.indices.sorted { rows[$0].edge < rows[$1].edge }
        var start = 0
        while start < order.count {
            var end = start + 1
            while end < order.count, rows[order[end]].edge - rows[order[end - 1]].edge < unit, rows[order[end]].edge - rows[order[start]].edge < 3.6 * unit { end += 1 }
            let edge = rows[order[(start + end - 1) / 2]].edge
            for n in order[start..<end] { rows[n].edge = edge }
            start = end
        }
    }

    // MARK: Size

    /// The height most of the letters are written at.
    private static func commonHeight(_ lines: [HandwrittenLines.Line]) -> Double {
        let sorted = lines.sorted { $0.height < $1.height }
        let all = sorted.reduce(0) { $0 + $1.letters }
        var passed = 0
        for line in sorted {
            passed += line.letters
            if passed * 2 >= all { return line.height }
        }
        return sorted.last?.height ?? 1
    }

    private static func grow(_ line: HandwrittenLines.Line, to common: Double) -> Double {
        let ratio = common / line.height
        guard ratio > 1 / 1.5, ratio < 1 / 0.62 else { return 1 }
        // A few letters say little of how tall a line is written.
        return pow(ratio, Double(line.letters) / Double(line.letters + 4))
    }

    // MARK: Where they go

    /// One for each of `groups`, in order.
    package func moves(_ settings: StraightenSettings) -> [Move] {
        guard parts.isEmpty else { return parts.flatMap { $0.moves(settings) } }
        let keep = 1 - settings.straight
        var moves: [Move] = []
        moves.reserveCapacity(groups.count)
        for paragraph in paragraphs {
            for (n, row) in paragraph.rows.enumerated() {
                let line = row.line
                let foot = paragraph.foot(n, spacing: settings.spacing) + (row.foot - paragraph.foot(n, spacing: 1)) * keep
                let angle = atan(line.slope), left = angle * keep
                /// Along the line, whichever way it leans.
                func along(_ x: Double) -> Double { (x - line.left) / cos(angle) }
                var scales = line.words.map { pow(row.grow / $0.size, settings.even) }
                var apart = pow(row.grow, settings.even)

                var places: [Double] = []
                var width = 0.0
                func place() {
                    places = []
                    var end = 0.0, was = 0.0
                    for (word, scale) in zip(line.words, scales) {
                        end += (along(word.box.minX) - was) * apart
                        places.append(end)
                        end += (along(word.box.maxX) - along(word.box.minX)) * scale
                        was = along(word.box.maxX)
                    }
                    width = end
                }
                place()
                // Grown past the edge of the page, it grows less.
                let start = line.left + (runsLeft ? 0 : (row.edge - line.left) * settings.straight)
                let room = (runsLeft ? line.right - bounds.minX : bounds.maxX - start) - 2
                if width > room, width > along(line.right) {
                    let less = max(room, along(line.right)) / width
                    scales = scales.map { $0 * less }
                    apart *= less
                    place()
                }
                let origin = runsLeft ? line.right + (row.edge - line.right) * settings.straight - width * cos(left) : start
                for (w, word) in line.words.enumerated() {
                    let middle = word.box.midX
                    let at = places[w] + (along(middle) - along(word.box.minX)) * scales[w]
                    moves.append(Move(
                        from: CGPoint(x: middle, y: line.foot(at: middle) + word.drop),
                        to: CGPoint(x: origin + at * cos(left), y: foot + (at - width / 2) * sin(left) + word.drop * keep * scales[w]),
                        angle: -(angle + atan(word.tilt)) * settings.straight, scale: scales[w]
                    ))
                }
            }
        }
        return moves
    }
}
