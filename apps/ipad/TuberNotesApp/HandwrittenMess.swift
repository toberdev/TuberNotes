#if DEBUG
import CoreGraphics
import Foundation
import TNModel

/// Made-up handwriting as a hurried person leaves it: lines that climb and
/// sink, letters that grow and shrink, uneven gaps, and what goes with
/// writing on a page. Each piece knows which line and word its strokes are
/// in, so what straightening finds can be told from what was written.
extension HandwrittenSamples {
    /// How far writing strays from straight.
    struct Mess {
        /// The most a line climbs or sinks, in degrees.
        var tilt = 5.0
        /// How much a line's letters and a word's vary in height.
        var lineSize = 0.18, wordSize = 0.1
        /// How far a word stands off its line and a line off its place, in
        /// heights of an `x`.
        var wordDrop = 0.12, lineDrop = 0.5, start = 0.7

        static let none = Mess(tilt: 0, lineSize: 0, wordSize: 0, wordDrop: 0, lineDrop: 0, start: 0)
        static let usual = Mess()
        static let bad = Mess(tilt: 9, lineSize: 0.28, wordSize: 0.16, wordDrop: 0.2, lineDrop: 0.7, start: 1)
    }

    struct Piece {
        var stroke: InkStroke
        /// Nil for what is no writing.
        var line: Int?
        var word: Int?
        /// The two ends of what its word stands on.
        var foot: (CGPoint, CGPoint)?
    }

    /// `lines` down from `origin`, a line every `gap` heights of an `x`. An
    /// empty one is a line left blank, and two spaces before a line set it in.
    static func messy(
        _ lines: [String], by hand: Hand = .everyday, mess: Mess = .usual, seed: UInt64 = 1, at origin: CGPoint = CGPoint(x: 60, y: 100),
        gap: Double = 3.4, firstLine: Int = 0
    ) -> [Piece] {
        var dice = Dice(seed)
        func stray(_ most: Double, _ dice: inout Dice) -> Double { most == 0 ? 0 : Double.random(in: -most...most, using: &dice) }
        var pieces: [Piece] = []
        for (n, text) in lines.enumerated() where !text.isEmpty {
            let indent = Double(text.prefix { $0 == " " }.count) * 1.6 * hand.size
            let slope = tan(stray(mess.tilt, &dice) * .pi / 180), grow = 1 + stray(mess.lineSize, &dice)
            let foot = origin.y + (Double(n) * gap + stray(mess.lineDrop, &dice)) * hand.size
            let left = origin.x + indent + stray(mess.start, &dice) * hand.size
            var x = 0.0
            for (w, word) in text.split(separator: " ").enumerated() {
                var own = hand
                own.size = hand.size * grow * (1 + stray(mess.wordSize, &dice))
                let drop = stray(mess.wordDrop, &dice) * hand.size
                let strokes = write(String(word), by: own, at: CGPoint(x: left + x, y: foot + x * slope + drop), dice: &dice)
                let turn = atan(slope), at = CGPoint(x: left + x, y: foot + x * slope + drop)
                let move = CGAffineTransform(translationX: at.x, y: at.y).rotated(by: turn).translatedBy(x: -at.x, y: -at.y)
                let long = word.reduce(0) { $0 + (letters[$1]?.advance ?? 0) + 0.04 } * own.size * hand.width
                let end = CGPoint(x: at.x + long, y: at.y).applying(move)
                pieces += strokes.map { Piece(stroke: $0.transformed(by: move) ?? $0, line: firstLine + n, word: w, foot: (at, end)) }
                x += long + Double.random(in: 0.7...1.1, using: &dice) * own.size * hand.width
            }
        }
        return pieces
    }

    /// Characters written in a square, of several strokes each, as Chinese
    /// and Japanese are: 十 口 木 日 人 大 三 王 中 and 田, from the left.
    static func squares(_ count: Int, lines: Int, size: Double = 16, tilt: Double = 0, seed: UInt64 = 1, at origin: CGPoint = CGPoint(x: 60, y: 100)) -> [Piece] {
        let across: (Double, Double, Double) -> [P] = { [($0, $2), ($1, $2)] }, down: (Double, Double, Double) -> [P] = { [($0, $1), ($0, $2)] }
        let box: ([P]) = [(0.15, 0.12), (0.85, 0.1), (0.85, 0.1), (0.83, 0.95)]
        let shapes: [[[P]]] = [
            [across(0.05, 0.95, 0.4), down(0.5, 0.02, 1)], [down(0.15, 0.12, 0.95), box, across(0.15, 0.83, 0.92)],
            [across(0.05, 0.95, 0.33), down(0.5, 0, 1), [(0.48, 0.35), (0.08, 0.85)], [(0.52, 0.35), (0.95, 0.85)]],
            [down(0.2, 0.08, 1), [(0.2, 0.08), (0.8, 0.08), (0.8, 0.08), (0.8, 1)], across(0.2, 0.8, 0.5), across(0.2, 0.8, 0.95)],
            [[(0.5, 0.05), (0.42, 0.5), (0.05, 0.98)], [(0.48, 0.4), (0.95, 0.96)]], [across(0.08, 0.92, 0.35), [(0.5, 0.02), (0.45, 0.5), (0.05, 0.98)], [(0.5, 0.42), (0.95, 0.97)]],
            [across(0.15, 0.85, 0.1), across(0.2, 0.8, 0.5), across(0.03, 0.97, 0.95)], [across(0.12, 0.88, 0.08), down(0.5, 0.08, 0.95), across(0.18, 0.82, 0.48), across(0.03, 0.97, 0.95)],
            [down(0.12, 0.25, 0.7), [(0.12, 0.25), (0.88, 0.25), (0.88, 0.25), (0.86, 0.68)], across(0.12, 0.86, 0.68), down(0.5, 0, 1)],
            [down(0.1, 0.05, 1), [(0.1, 0.05), (0.9, 0.05), (0.9, 0.05), (0.9, 1)], down(0.5, 0.05, 0.95), across(0.1, 0.9, 0.5), across(0.1, 0.9, 0.96)],
        ]
        var dice = Dice(seed)
        return (0..<lines).flatMap { line -> [Piece] in
            let slope = tan(Double.random(in: -tilt...max(tilt, 0.001), using: &dice) * .pi / 180)
            return (0..<count).flatMap { n -> [Piece] in
                let grow = Double.random(in: 0.88...1.12, using: &dice), x = origin.x + Double(n) * size * 1.18, y = origin.y + Double(line) * size * 1.9 + Double(n) * size * 1.18 * slope
                return shapes[Int.random(in: 0..<shapes.count, using: &dice)].map { points in
                    let placed = points.map { CGPoint(x: x + $0.0 * size * grow + .random(in: -0.4...0.4, using: &dice), y: y + ($0.1 - 1) * size * grow + .random(in: -0.4...0.4, using: &dice)) }
                    return Piece(stroke: drawing(placed).stroke, line: line, word: n)
                }
            }
        }
    }

    /// Words from the right, joined along their foot, with teeth, loops and
    /// dots, as Arabic is written.
    static func fromTheRight(_ words: Int, lines: Int, size: Double = 9, tilt: Double = 0, seed: UInt64 = 1, at origin: CGPoint = CGPoint(x: 520, y: 100)) -> [Piece] {
        var dice = Dice(seed)
        var pieces: [Piece] = []
        for line in 0..<lines {
            let slope = tan(Double.random(in: -tilt...max(tilt, 0.001), using: &dice) * .pi / 180)
            var x = origin.x
            let y = origin.y + Double(line) * size * 3.6
            func put(_ points: [P], word: Int) {
                let placed = points.map { CGPoint(x: x - $0.0 * size, y: y + ($0.1 - 1) * size + (x - $0.0 * size - origin.x) * slope) }
                pieces.append(Piece(stroke: drawing(placed).stroke, line: line, word: word))
            }
            for word in 0..<words {
                put([(0.1, -0.9), (0.12, 1)], word: word)
                x -= 0.6 * size
                var body: [P] = [(0, 0.2)], at = 0.0
                for _ in 0..<Int.random(in: 2...4, using: &dice) {
                    body += [(at + 0.1, 0.95), (at + 0.55, 1), (at + 0.6, 0.25), (at + 0.7, 0.95)]
                    at += 0.8
                }
                body += Bool.random(using: &dice) ? [(at + 0.3, 1), (at + 0.8, 1.5), (at + 1.5, 1.2), (at + 1.6, 0.6)] : [(at + 0.4, 1), (at + 0.7, 0.3), (at + 0.4, 0.4), (at + 0.5, 1)]
                put(body, word: word)
                put([(at * 0.4, -0.4), (at * 0.4 + 0.05, -0.35)], word: word)
                put([(at * 0.7, 1.6), (at * 0.7 + 0.05, 1.65)], word: word)
                x -= (at + 2.6) * size
            }
        }
        return pieces
    }

    /// One line by the pen through `points`, which is no writing.
    static func drawing(_ points: [CGPoint], pen: Pen? = nil) -> Piece {
        let pen = pen ?? InkEngine.defaults(.ball, color: RGBA8(red: 20, green: 24, blue: 40, alpha: 255))
        return Piece(stroke: .drawn(pen, through: spline(points), pointsPerSecond: 200, created: Date(timeIntervalSince1970: 1_790_010_000)), line: nil, word: nil)
    }
}
#endif
