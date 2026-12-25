import CoreGraphics
import Foundation

/// The lines of some handwriting as they are read: in paragraphs, in order,
/// and, for a reader of pictures, each made level and set well apart from the
/// next.
extension HandwrittenLines {
    /// Lines under each other, near enough to have been written as one piece,
    /// down the page.
    func paragraphs(rules: (first: Double, spacing: Double)? = nil) -> [[Line]] {
        let still = alone.map { boxes[$0] }
        /// Above the first rule there is none to stand on.
        func isRuled(_ line: Line) -> Bool { rules.map { start(line) > $0.first - 0.6 * $0.spacing } ?? false }
        var paragraphs: [[Line]] = []
        for line in lines.sorted(by: { start($0) < start($1) }) {
            let over = paragraphs.indices.filter { n in
                guard let last = paragraphs[n].last, isRuled(last) == isRuled(line) else { return false }
                let gap = start(line) - start(last)
                func isUnder(_ other: Line) -> Bool {
                    min(line.right, other.right) - max(line.left, other.left) > 0.3 * min(line.right - line.left, other.right - other.left)
                }
                // Under the last line, or back out from under one set in.
                let isBack = runsLeft ? line.right > last.right : line.left < last.left
                guard gap < 9 * unit, isUnder(last) || isBack && paragraphs[n].contains(where: isUnder) else { return false }
                // Nor with a drawing between them.
                let left = min(line.left, last.left), right = max(line.right, last.right)
                let between = CGRect(x: left, y: start(last), width: right - left, height: max(0, gap - unit))
                return !still.contains { $0.height > unit && $0.intersection(between).height > 0.5 * unit }
            }.min { start(paragraphs[$1].last!) < start(paragraphs[$0].last!) }
            if let over { paragraphs[over].append(line) } else { paragraphs.append([line]) }
        }
        return paragraphs
    }

    /// Where a line starts, which is where it was meant to be: from there it
    /// drifts.
    private func start(_ line: Line) -> Double { line.foot(at: runsLeft ? line.right : line.left) }

    /// Lines that run into each other are taken for no nearer than this.
    var closest: Double { 1.8 * unit }

    /// How many lines down each of `gaps` goes, down a paragraph: one, or as
    /// many as it is tall where it is clearly wider than the rest, for a line
    /// left blank. The rest are the narrowest, half of them at least, and
    /// clearly is by three fifths: made-up hands whose lines stray a fifth of
    /// their distance seldom leave that much by chance.
    static func steps(_ gaps: [Double], closest: Double) -> [Int] {
        guard gaps.count > 1 else { return gaps.map { _ in 1 } }
        let sorted = gaps.sorted()
        var rest = sorted.prefix((sorted.count + 1) / 2)
        func step() -> Double { max(rest.reduce(0, +) / Double(rest.count), closest) }
        while rest.count < sorted.count, sorted[rest.count] < 1.6 * step() { rest = sorted.prefix(rest.count + 1) }
        guard rest.count < sorted.count else { return gaps.map { _ in 1 } }
        return gaps.map { $0 < sorted[rest.count] ? 1 : max(2, Int(($0 / step()).rounded())) }
    }

    // MARK: In order

    /// A line and how many were left blank over it.
    package struct Read: Sendable {
        package let line: Line
        package let blanks: Int
    }

    /// Every line in the order it is read: a paragraph after another, columns
    /// one by one, with a blank line between any two.
    package var inReadingOrder: [Read] {
        let paragraphs = paragraphs()
        let boxes = paragraphs.map { $0.reduce(CGRect.null) { $0.union($1.box) } }
        return ordered(Array(paragraphs.indices), boxes).enumerated().flatMap { n, at -> [Read] in
            let lines = paragraphs[at], gaps = zip(lines, lines.dropFirst()).map { start($1) - start($0) }
            let blanks = [n == 0 ? 0 : 1] + Self.steps(gaps, closest: closest).map { $0 - 1 }
            return zip(lines, blanks).map(Read.init)
        }
    }

    /// Columns before rows: where nothing goes across from one side to the
    /// other and there is writing beside writing, one side is read whole
    /// before the other. Otherwise the top one is read, and the rest looked at
    /// again.
    private func ordered(_ some: [Int], _ boxes: [CGRect]) -> [Int] {
        guard some.count > 1 else { return some }
        func isBeside(_ a: Int, _ b: Int) -> Bool { min(boxes[a].maxY, boxes[b].maxY) > max(boxes[a].minY, boxes[b].minY) }
        let across = some.sorted { boxes[$0].minX < boxes[$1].minX }
        for n in 1..<across.count {
            let left = across[..<n], right = across[n...]
            guard left.map({ boxes[$0].maxX }).max()! < boxes[across[n]].minX + unit, left.contains(where: { a in right.contains { isBeside(a, $0) } }) else { continue }
            let (first, then) = runsLeft ? (right, left) : (left, right)
            return ordered(Array(first), boxes) + ordered(Array(then), boxes)
        }
        let down = some.sorted { boxes[$0].minY < boxes[$1].minY }
        return [down[0]] + ordered(Array(down.dropFirst()), boxes)
    }

    // MARK: To be looked at

    /// How far apart lines are put to be read off a picture, in small
    /// letters.
    private static let apart = 5.0

    /// The line each of `lines` is on once they are level, its foot at
    /// `foot(of:)`: how its strokes are moved there, by their places among
    /// the marks.
    package func levelled(_ lines: [Line]) -> [[(marks: [Int], move: CGAffineTransform)]] {
        lines.enumerated().map { n, line in
            let angle = atan(line.slope), size = unit / line.height
            var end = 0.0, was = line.left
            return line.words.map { word in
                let scale = size / word.size
                let left = end + (word.box.minX - was) / cos(angle) * size, width = word.box.width / cos(angle) * scale
                (end, was) = (left + width, word.box.maxX)
                let middle = word.box.midX
                let move = CGAffineTransform(translationX: left + width / 2, y: foot(of: n)).rotated(by: -(angle + atan(word.tilt))).scaledBy(x: scale, y: scale)
                    .translatedBy(x: -middle, y: -(line.foot(at: middle) + word.drop))
                return (word.marks, move)
            }
        }
    }

    package func foot(of n: Int) -> Double { Double(n) * Self.apart * unit }

    /// Which of `count` such lines something seen at `y` is on: the nearest.
    package func line(at y: Double, of count: Int) -> Int { min(max(Int(((y / unit + 0.6) / Self.apart).rounded()), 0), count - 1) }
}
