import CoreGraphics

/// What a dragged object can line up with: the page's middle, and the edges
/// and middles of everything on the page that is staying where it is. Built
/// once as a drag starts, and asked on every step of it.
struct AlignmentGuides {
    /// A line to draw while two things sit on it, in page points.
    struct Line: Equatable {
        let from: CGPoint
        let to: CGPoint
    }

    private let still: [CGRect]
    private let page: CGSize?

    /// `items` are the still objects' bounds. Handwriting comes as its
    /// strokes: the ones that sit together count as one thing, a word or a
    /// drawing, since a hand lines words up and not the strokes in them.
    init(page: CGSize?, items: [CGRect], strokes: [CGRect]) {
        self.page = page
        still = items + Self.words(of: strokes)
    }

    /// Where `rect` goes to line up, if anything is within `reach` of it,
    /// each way on its own, with the lines it then sits on.
    func align(_ rect: CGRect, within reach: CGFloat) -> (shift: CGVector, lines: [Line]) {
        let x = Self.nearest(
            (rect.minX, rect.midX, rect.maxX), middle: page.map { $0.width / 2 }, still.map { ($0.minX, $0.midX, $0.maxX) }, reach
        )
        let y = Self.nearest(
            (rect.minY, rect.midY, rect.maxY), middle: page.map { $0.height / 2 }, still.map { ($0.minY, $0.midY, $0.maxY) }, reach
        )
        let shift = CGVector(dx: x?.shift ?? 0, dy: y?.shift ?? 0)
        let placed = rect.offsetBy(dx: shift.dx, dy: shift.dy)
        var lines: [Line] = []
        if let x {
            let other = x.item.map { still[$0] } ?? CGRect(origin: .zero, size: page ?? .zero)
            lines.append(Line(from: CGPoint(x: x.at, y: min(placed.minY, other.minY)), to: CGPoint(x: x.at, y: max(placed.maxY, other.maxY))))
        }
        if let y {
            let other = y.item.map { still[$0] } ?? CGRect(origin: .zero, size: page ?? .zero)
            lines.append(Line(from: CGPoint(x: min(placed.minX, other.minX), y: y.at), to: CGPoint(x: max(placed.maxX, other.maxX), y: y.at)))
        }
        return (shift, lines)
    }

    private typealias Span = (low: CGFloat, middle: CGFloat, high: CGFloat)

    /// Edges line up with edges and middles with middles. The page offers
    /// its middle alone.
    private static func nearest(_ span: Span, middle: CGFloat?, _ items: [Span], _ reach: CGFloat) -> (shift: CGFloat, at: CGFloat, item: Int?)? {
        var best: (shift: CGFloat, at: CGFloat, item: Int?)?
        func consider(_ mine: CGFloat, _ at: CGFloat, _ item: Int?) {
            let shift = at - mine
            guard abs(shift) <= reach, abs(shift) < abs(best?.shift ?? .infinity) else { return }
            best = (shift, at, item)
        }
        if let middle { consider(span.middle, middle, nil) }
        for (index, item) in items.enumerated() {
            consider(span.middle, item.middle, index)
            for at in [item.low, item.high] {
                consider(span.low, at, index)
                consider(span.high, at, index)
            }
        }
        return best
    }

    /// How far apart two strokes may be and still be one word, in points.
    private static let wordGap: CGFloat = 10
    /// A dot or a slip of the nib is nothing to line up with.
    private static let smallestWord: CGFloat = 6

    /// The bounds of the strokes that touch or nearly do, joined up. Swept
    /// from left to right, so a page of writing costs what is near each
    /// stroke and not every pair.
    static func words(of strokes: [CGRect]) -> [CGRect] {
        let sorted = strokes.filter { !$0.isNull }.sorted { $0.minX < $1.minX }
        var parent = Array(sorted.indices)
        func root(_ i: Int) -> Int {
            var i = i
            while parent[i] != i {
                parent[i] = parent[parent[i]]
                i = parent[i]
            }
            return i
        }
        for i in sorted.indices {
            let near = sorted[i].insetBy(dx: -wordGap, dy: -wordGap)
            for j in (i + 1)..<sorted.count {
                guard sorted[j].minX <= near.maxX else { break }
                if near.intersects(sorted[j]) { parent[root(j)] = root(i) }
            }
        }
        var words: [Int: CGRect] = [:]
        for i in sorted.indices { words[root(i), default: .null] = words[root(i), default: .null].union(sorted[i]) }
        return words.sorted { $0.key < $1.key }.map(\.value).filter { max($0.width, $0.height) >= smallestWord }
    }
}
