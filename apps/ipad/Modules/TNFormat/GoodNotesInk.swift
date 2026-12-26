import CoreGraphics
import Foundation
import TNModel

/// A stroke's points, in GoodNotes' units and before it was moved. They are
/// in the layout of Troy Hanson's `tpl` library: a mark, a length, a text
/// that says what follows, and arrays that each say how long they are. The
/// text tells GoodNotes' kinds of stroke apart.
struct StrokePoints {
    struct Line {
        let start: CGPoint
        var curves: [(control: CGPoint, end: CGPoint)] = []
        /// Where the width changes, the nib at the start and at each curve's
        /// end; empty for a line of one width.
        var nibs: [Nib] = []

        init(start: CGPoint, curves: [(control: CGPoint, end: CGPoint)] = [], nibs: [Nib] = []) {
            self.start = start
            self.curves = curves
            self.nibs = nibs
        }

        /// Straight lines from each point to the next.
        init?(joining points: [CGPoint]) {
            guard let start = points.first, points.count > 1 else { return nil }
            self.init(start: start, curves: zip(points, points.dropFirst()).map { from, to in
                (CGPoint(x: (from.x + to.x) / 2, y: (from.y + to.y) / 2), to)
            })
        }

        /// How wide the line is at the start and at each curve's end: what its
        /// nib covers across the way it is going.
        var widths: [Double] {
            nibs.indices.map { index in
                let from = index == 0 ? start : curves[index - 1].control
                let to = index == 0 ? curves.first?.control ?? start : curves[index - 1].end
                return 2 * nibs[index].reach(along: CGVector(dx: to.x - from.x, dy: to.y - from.y))
            }
        }
    }

    /// An ellipse the line is swept by: `radius` along its length and
    /// `flatness` of that across, turned `angle` radians clockwise from
    /// upright. A round nib has a flatness of 1.
    struct Nib {
        let radius: Double
        var flatness = 1.0
        var angle = 0.0

        /// Half the width of a line drawn towards `way`.
        func reach(along way: CGVector) -> Double {
            guard flatness < 1, way.dx != 0 || way.dy != 0 else { return radius }
            let across = atan2(way.dx, -way.dy) - angle
            return radius * hypot(flatness * cos(across), sin(across))
        }
    }

    /// The width of a line of one width.
    private(set) var width = 0.0
    private(set) var isPencil = false
    /// Solid, or in the dashes or dots GoodNotes draws, which are the
    /// engine's (`crates/tubercore/src/dash.rs`).
    private(set) var line = LineLook.solid
    private(set) var lines: [Line] = []

    static let changing = Data("vA(v)A(u)A(u)A(v)A(v)A(u)A(u)A(u)A(u)A(v)\0".utf8)
    /// Lines that begin at one width and go on at others.
    private static let changingFrom = Data("vuA(v)A(u)A(u)A(v)A(v)A(u)A(u)A(u)A(u)A(v)\0".utf8)
    private static let pencil = Data("vuA(v)A(S(uuuuu))A(S(uuuuuuuuuuu))A(S(uu))A(v)A(S(uu))A(S(uuuu))A(u)\0".utf8)
    /// A line of one width, with its dashes and, in older files, without.
    static let even = [Data("vuA(v)A(S(uu))A(S(uuuu))vA(f)\0".utf8), Data("vuA(v)A(S(uu))A(S(uuuu))\0".utf8)]

    init?(_ bytes: Data) {
        var reader = GoodNotesBytes(bytes)
        guard reader.take(4) == Data("tpl\0".utf8), reader.integer(UInt32.self) == UInt32(exactly: bytes.count) else { return nil }
        let rest = bytes.dropFirst(8)
        guard let layout = ([Self.changing, Self.changingFrom, Self.pencil] + Self.even).first(where: rest.starts(with:)),
              reader.take(layout.count) != nil, reader.integer(UInt16.self) != nil
        else { return nil }
        if layout == Self.changing || layout == Self.changingFrom {
            if layout == Self.changingFrom {
                // -1 where no part of it is of one width.
                guard let width = reader.float(), width.isFinite else { return nil }
                self.width = max(Double(width), 0)
            }
            guard readChanging(&reader, isMixed: layout == Self.changingFrom) else { return nil }
            return
        }
        isPencil = layout == Self.pencil
        guard let width = reader.float(), width.isFinite, width >= 0, let steps = Self.array(&reader, { $0.integer(UInt16.self) }) else { return nil }
        self.width = Double(width)
        // A pencil's points each have the Pencil's lean and force beside
        // them, and a curve begins with a number that says nothing.
        let ends = isPencil ? 5 : 2, both = isPencil ? 11 : 4, first = isPencil ? 1 : 0
        guard let starts = Self.rows(&reader, of: ends), let curves = Self.rows(&reader, of: both) else { return nil }
        var start = starts.makeIterator(), curve = curves.makeIterator()
        for step in steps {
            switch step {
            case 0:
                guard let row = start.next(), let point = Self.point(row, 0) else { return nil }
                lines.append(Line(start: point))
            case 1:
                guard let row = curve.next(), let control = Self.point(row, first), let end = Self.point(row, first + ends), !lines.isEmpty else { return nil }
                lines[lines.count - 1].curves.append((control, end))
            default: return nil
            }
        }
        guard start.next() == nil, curve.next() == nil else { return nil }
        if layout == Self.even[0], reader.integer(UInt16.self) != nil, let count = reader.integer(UInt32.self), count > 0 {
            // A dash shorter than it is thick is a dot.
            line = (reader.float() ?? 0) < width / 2 ? .dotted : .dashed
        }
    }

    /// A line whose width changes: what each step is, the numbers that begin
    /// lines, and the numbers that go on with them. A round nib has a radius
    /// at every point, a flat one an angle as well. After them comes the same
    /// line as an outline, which nothing here needs.
    ///
    /// Where the kinds are mixed, 0 and 1 have no nib and are of the one
    /// width, 2 and 3 are a round nib's, and a curve's radii come after both
    /// its points.
    private mutating func readChanging(_ reader: inout GoodNotesBytes, isMixed: Bool) -> Bool {
        guard let steps = Self.array(&reader, { $0.integer(UInt16.self) }), let starts = Self.array(&reader, { $0.float() }),
              let curves = Self.array(&reader, { $0.float() })
        else { return false }
        var begun = 0, gone = 0
        func next(_ count: Int, of numbers: [Float], at: inout Int) -> [Float]? {
            guard numbers.count - at >= count else { return nil }
            defer { at += count }
            return Array(numbers[at..<at + count])
        }
        func nib(_ radius: Float, flatness: Float = 1, angle: Float = 0) -> Nib? {
            guard radius.isFinite, radius >= 0, flatness > 0, flatness <= 1, angle.isFinite else { return nil }
            return Nib(radius: Double(radius), flatness: Double(flatness), angle: Double(angle))
        }
        for step in steps {
            let isFlat = step >= 4, last = lines.count - 1
            if isMixed {
                switch step {
                case 0, 2:
                    guard let row = next(step == 0 ? 2 : 3, of: starts, at: &begun), let point = Self.point(row, 0) else { return false }
                    guard step == 2 else { lines.append(Line(start: point)); continue }
                    guard let nib = nib(row[2]) else { return false }
                    lines.append(Line(start: point, nibs: [nib]))
                case 1, 3:
                    guard let row = next(step == 1 ? 4 : 6, of: curves, at: &gone), last >= 0, lines[last].nibs.isEmpty == (step == 1),
                          let control = Self.point(row, 0), let end = Self.point(row, 2)
                    else { return false }
                    if step == 3 {
                        guard let nib = nib(row[5]) else { return false }
                        lines[last].nibs.append(nib)
                    }
                    lines[last].curves.append((control, end))
                default: return false
                }
                continue
            }
            switch step {
            case 0, 4:
                guard let row = next(isFlat ? 4 : 3, of: starts, at: &begun), let point = Self.point(row, 0),
                      let nib = nib(row[2], angle: isFlat ? row[3] : 0)
                else { return false }
                lines.append(Line(start: point, nibs: [nib]))
            case 1, 5:
                guard let row = next(isFlat ? 9 : 6, of: curves, at: &gone), last >= 0, let control = Self.point(row, 0), let end = Self.point(row, 3),
                      let nib = nib(row[5], flatness: isFlat ? row[8] : 1, angle: isFlat ? row[7] : 0)
                else { return false }
                // How flat the nib is comes with the curves.
                if lines[last].curves.isEmpty { lines[last].nibs[0].flatness = nib.flatness }
                lines[last].curves.append((control, end))
                lines[last].nibs.append(nib)
            default: return false
            }
        }
        return begun == starts.count && gone == curves.count && !lines.isEmpty
    }

    /// A count, then that many of `read`: a count the bytes left cannot hold
    /// runs out of them, and nothing is made ready for it.
    private static func array<T>(_ reader: inout GoodNotesBytes, _ read: (inout GoodNotesBytes) -> T?) -> [T]? {
        guard let count = reader.integer(UInt32.self), Int(count) <= reader.left else { return nil }
        var items: [T] = []
        for _ in 0..<count {
            guard let item = read(&reader) else { return nil }
            items.append(item)
        }
        return items
    }

    /// An array of `size` floats each.
    private static func rows(_ reader: inout GoodNotesBytes, of size: Int) -> [[Float]]? {
        array(&reader) { reader in
            var row: [Float] = []
            for _ in 0..<size {
                guard let number = reader.float() else { return nil }
                row.append(number)
            }
            return row
        }
    }

    private static func point(_ row: [Float], _ at: Int) -> CGPoint? {
        row[at].isFinite && row[at + 1].isFinite ? CGPoint(x: Double(row[at]), y: Double(row[at + 1])) : nil
    }
}

// MARK: - Arrows

/// A connector: a line from one place to another, either of which may be on a
/// shape, with an arrowhead at its end. What it becomes is the lines it is
/// drawn with: the route, and the head.
extension GoodNotesFile {
    static func connector(_ body: ProtoMessage, between shapes: [String: Shape]) -> [Stroke]? {
        guard let style = body.message(32), let units = style.float(1), units > 0, units.isFinite, let color = style.message(3)?.message(1).flatMap(color) else { return nil }
        let width = points(units)
        let route: [CGPoint], way: CGVector
        if let curve = body.message(20) {
            guard let start = place(curve.message(1), on: shapes), let end = place(curve.message(3), on: shapes),
                  let between = curve.messages(2)?.map(point), !between.contains(nil)
            else { return nil }
            (route, way) = smooth(through: [start] + between.compactMap(\.self) + [end])
        } else if let bent = body.message(21) {
            guard let start = place(bent.message(1), on: shapes), let end = place(bent.message(3), on: shapes),
                  let bends = bent.messages(2)?.map(point), !bends.contains(nil)
            else { return nil }
            (route, way) = elbow(from: start, by: bends.compactMap(\.self), to: end, isAcross: bent.integer(4) != 1)
        } else {
            return nil
        }
        guard let end = route.last else { return nil }
        var lines = [route]
        let length = hypot(way.dx, way.dy)
        if body.integer(31) == 1, length > 0 {
            // Three widths back from the end and three to either side.
            let back = CGVector(dx: -way.dx / length * 3 * width, dy: -way.dy / length * 3 * width)
            lines.append([
                CGPoint(x: end.x + back.dx - back.dy, y: end.y + back.dy + back.dx), end,
                CGPoint(x: end.x + back.dx + back.dy, y: end.y + back.dy - back.dx),
            ])
        }
        return lines.compactMap { StrokePoints.Line(joining: $0) }.map { line in
            Stroke(
                start: line.start, curves: line.curves.map { .init(control: $0.control, end: $0.end) }, width: width, widths: nil,
                color: color, tool: .pen, isRuled: true, line: .solid
            )
        }
    }

    /// An end of a connector: a point, or a direction from the middle of a
    /// shape, in radians counterclockwise from the right, to its border.
    private static func place(_ message: ProtoMessage?, on shapes: [String: Shape]) -> CGPoint? {
        if let free = message?.message(1) { return point(free) }
        guard let held = message?.message(2), let shape = held.message(1)?.string(1).flatMap({ shapes[$0] }) else { return nil }
        let angle = held.float(2) ?? 0
        guard angle.isFinite else { return nil }
        let border = (shape.border?.width ?? 0) / 2
        let across = cos(angle) / (shape.frame.width / 2 + border), down = -sin(angle) / (shape.frame.height / 2 + border)
        let reach: Double = if case .ellipse = shape.outline { hypot(across, down) } else { max(abs(across), abs(down)) }
        return CGPoint(x: shape.frame.midX + cos(angle) / reach, y: shape.frame.midY - sin(angle) / reach)
    }

    /// Lines across and down by turns, each but the first and the last through
    /// one of `bends`, with round corners; and the way the last one goes.
    private static func elbow(from start: CGPoint, by bends: [CGPoint], to end: CGPoint, isAcross: Bool) -> (route: [CGPoint], way: CGVector) {
        var corners = [start], isAcross = isAcross
        func turn(towards point: CGPoint) {
            let last = corners[corners.count - 1]
            let corner = isAcross ? CGPoint(x: point.x, y: last.y) : CGPoint(x: last.x, y: point.y)
            if corner != last { corners.append(corner) }
            isAcross.toggle()
        }
        for bend in bends { turn(towards: bend) }
        turn(towards: end)
        if corners.last != end { corners.append(end) }
        guard corners.count > 1 else { return ([start], .zero) }

        var route = [start]
        for index in corners.indices.dropFirst().dropLast() {
            let corner = corners[index], before = corners[index - 1], after = corners[index + 1]
            let comes = hypot(corner.x - before.x, corner.y - before.y), goes = hypot(after.x - corner.x, after.y - corner.y)
            let radius = min(points(16), comes / 2, goes / 2)
            let from = CGPoint(x: corner.x + (before.x - corner.x) * radius / comes, y: corner.y + (before.y - corner.y) * radius / comes)
            let to = CGPoint(x: corner.x + (after.x - corner.x) * radius / goes, y: corner.y + (after.y - corner.y) * radius / goes)
            for step in 0...8 {
                let u = Double(step) / 8, v = 1 - u
                route.append(CGPoint(
                    x: v * v * from.x + 2 * u * v * corner.x + u * u * to.x, y: v * v * from.y + 2 * u * v * corner.y + u * u * to.y
                ))
            }
        }
        route.append(end)
        let last = corners[corners.count - 2]
        return (route, CGVector(dx: end.x - last.x, dy: end.y - last.y))
    }

    /// A smooth line through `through`, and the way it goes at its end.
    private static func smooth(through: [CGPoint]) -> (route: [CGPoint], way: CGVector) {
        let points = through.enumerated().filter { $0.offset == 0 || $0.element != through[$0.offset - 1] }.map(\.element)
        guard points.count > 1 else { return (points, .zero) }
        let spans = zip(points, points.dropFirst()).map { hypot($1.x - $0.x, $1.y - $0.y) }
        // For each unit of its length, how far it goes.
        let chords = zip(zip(points, points.dropFirst()), spans).map { CGVector(dx: ($0.1.x - $0.0.x) / $1, dy: ($0.1.y - $0.0.y) / $1) }
        var ways = [chords[0]]
        for index in 1..<points.count - 1 {
            let (a, b) = (spans[index - 1], spans[index])
            ways.append(CGVector(
                dx: (chords[index - 1].dx * b + chords[index].dx * a) / (a + b), dy: (chords[index - 1].dy * b + chords[index].dy * a) / (a + b)
            ))
        }
        ways.append(chords[chords.count - 1])
        if points.count > 2 {
            ways[0] = CGVector(dx: 2 * chords[0].dx - ways[1].dx, dy: 2 * chords[0].dy - ways[1].dy)
            let last = points.count - 1
            ways[last] = CGVector(dx: 2 * chords[last - 1].dx - ways[last - 1].dx, dy: 2 * chords[last - 1].dy - ways[last - 1].dy)
        }
        var route = [points[0]]
        for index in spans.indices {
            let (from, to) = (points[index], points[index + 1]), third = spans[index] / 3
            let first = CGPoint(x: from.x + ways[index].dx * third, y: from.y + ways[index].dy * third)
            let second = CGPoint(x: to.x - ways[index + 1].dx * third, y: to.y - ways[index + 1].dy * third)
            for step in 1...12 {
                let u = Double(step) / 12, v = 1 - u
                route.append(CGPoint(
                    x: v * v * v * from.x + 3 * v * v * u * first.x + 3 * v * u * u * second.x + u * u * u * to.x,
                    y: v * v * v * from.y + 3 * v * v * u * first.y + 3 * v * u * u * second.y + u * u * u * to.y
                ))
            }
        }
        return (route, ways[ways.count - 1])
    }
}
