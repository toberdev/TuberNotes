#if DEBUG
import CoreGraphics
import Foundation
import TNModel

/// Handwriting with known words: a printed alphabet, each letter the strokes
/// a hand makes in the order it makes them, leaned, joined, sized and shaken
/// by a `Hand`. Real-looking, not real: how a person's own writing reads is
/// for their iPad to show. The tests that read it and the
/// pictures of the search are made with it (`FindShots`).
enum HandwrittenSamples {
    /// How one person writes.
    struct Hand {
        var name: String
        /// Points from the baseline to the top of an `x`.
        var size = 9.0
        var slant = 0.12
        var width = 1.0
        /// How far a control point strays, as a part of `size`.
        var shake = 0.035
        /// How much a letter's size and height off the line vary.
        var drift = 0.05
        /// Whether a letter runs into the next without a lift.
        var joins = false
        var pointsPerSecond = 140.0

        static let neat = Hand(name: "neat", shake: 0.02, drift: 0.02)
        static let everyday = Hand(name: "everyday")
        static let joined = Hand(name: "joined", slant: 0.25, shake: 0.03, joins: true, pointsPerSecond: 200)
        static let hurried = Hand(name: "hurried", size: 7, slant: 0.3, width: 1.15, shake: 0.075, drift: 0.12, joins: true, pointsPerSecond: 320)
        static let small = Hand(name: "small", size: 4.5, slant: 0.05, width: 0.95, shake: 0.04, drift: 0.05)

        static let all = [neat, everyday, joined, hurried, small]
    }

    /// The same numbers every run.
    struct Dice: RandomNumberGenerator {
        var state: UInt64
        init(_ seed: UInt64) { state = seed }
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    typealias P = (Double, Double)
    struct Letter {
        let strokes: [[P]]
        let advance: Double
        /// Whether its last stroke may run on, and whether its first may be
        /// run into.
        var leaves = true
        var takes = true
    }

    /// A loop from its top, left first, and a little past where it began.
    static func ring(_ cx: Double, _ cy: Double, _ rx: Double, _ ry: Double) -> [P] {
        (0...12).map { i in
            let a = -Double.pi / 2 - Double(i) / 12 * 2.08 * .pi
            return (cx + rx * cos(a), cy + ry * sin(a))
        }
    }

    /// x to the right, y down: 0 is the top of an `x` and 1 the baseline.
    /// A point given twice is a corner.
    static let letters: [Character: Letter] = {
        let bowl: [P] = [(0.62, 0.14), (0.32, 0), (0.03, 0.35), (0.06, 0.82), (0.3, 1), (0.56, 0.72), (0.63, 0.08)]
        var all: [Character: Letter] = [
            "a": Letter(strokes: [bowl + [(0.63, 0.08), (0.63, 0.75), (0.78, 1)]], advance: 0.95),
            "b": Letter(strokes: [[(0.05, -0.85), (0.05, 0.1), (0.06, 1), (0.06, 1), (0.09, 0.4), (0.35, 0.02), (0.62, 0.35), (0.58, 0.85), (0.3, 1.02), (0.08, 0.86)]], advance: 0.85, leaves: false),
            "c": Letter(strokes: [[(0.6, 0.18), (0.35, 0), (0.05, 0.3), (0.05, 0.75), (0.32, 1), (0.64, 0.84)]], advance: 0.78),
            "d": Letter(strokes: [[(0.6, 0.15), (0.32, 0), (0.03, 0.35), (0.06, 0.82), (0.32, 1), (0.58, 0.7), (0.64, -0.85), (0.64, -0.85), (0.64, 0.7), (0.78, 1)]], advance: 0.95),
            "e": Letter(strokes: [[(0.06, 0.52), (0.35, 0.5), (0.6, 0.36), (0.5, 0.05), (0.25, 0.03), (0.04, 0.4), (0.1, 0.85), (0.35, 1), (0.66, 0.84)]], advance: 0.8),
            "f": Letter(strokes: [[(0.6, -0.7), (0.42, -0.87), (0.25, -0.6), (0.22, 0.2), (0.22, 1)], [(0, 0.05), (0.5, 0.02)]], advance: 0.62, leaves: false, takes: false),
            "g": Letter(strokes: [bowl + [(0.63, 0.08), (0.63, 1.3), (0.4, 1.72), (0.08, 1.5)]], advance: 0.88, leaves: false),
            "h": Letter(strokes: [[(0.05, -0.85), (0.05, 0.2), (0.06, 1), (0.06, 1), (0.09, 0.4), (0.32, 0.03), (0.56, 0.25), (0.58, 0.85), (0.7, 1)]], advance: 0.85),
            "i": Letter(strokes: [[(0.05, 0.05), (0.05, 0.6), (0.15, 1)], [(0.06, -0.36), (0.1, -0.32)]], advance: 0.4),
            "j": Letter(strokes: [[(0.22, 0.05), (0.22, 1.3), (0.05, 1.7), (-0.15, 1.55)], [(0.22, -0.36), (0.26, -0.32)]], advance: 0.45, leaves: false),
            "k": Letter(strokes: [[(0.05, -0.85), (0.05, 1)], [(0.5, 0.05), (0.08, 0.55), (0.08, 0.55), (0.55, 1)]], advance: 0.75, leaves: false, takes: false),
            "l": Letter(strokes: [[(0.05, -0.85), (0.05, 0.6), (0.18, 1)]], advance: 0.4),
            "m": Letter(strokes: [[(0.04, 0.05), (0.05, 1), (0.05, 1), (0.08, 0.35), (0.28, 0.02), (0.42, 0.25), (0.43, 1), (0.43, 1), (0.47, 0.35), (0.66, 0.02), (0.82, 0.25), (0.84, 0.85), (0.96, 1)]], advance: 1.12),
            "n": Letter(strokes: [[(0.04, 0.05), (0.05, 1), (0.05, 1), (0.08, 0.35), (0.3, 0.02), (0.52, 0.25), (0.54, 0.85), (0.66, 1)]], advance: 0.82),
            "o": Letter(strokes: [ring(0.34, 0.5, 0.31, 0.5)], advance: 0.84),
            "p": Letter(strokes: [[(0.05, 0.05), (0.05, 1.7), (0.05, 1.7), (0.07, 0.35), (0.33, 0), (0.62, 0.35), (0.56, 0.85), (0.3, 1), (0.08, 0.8)]], advance: 0.85, leaves: false),
            "q": Letter(strokes: [bowl + [(0.63, 0.08), (0.62, 1.7), (0.62, 1.7), (0.82, 1.45)]], advance: 0.95, leaves: false),
            "r": Letter(strokes: [[(0.04, 0.05), (0.05, 1), (0.05, 1), (0.07, 0.4), (0.25, 0.05), (0.45, 0.08)]], advance: 0.58, leaves: false),
            "s": Letter(strokes: [[(0.55, 0.12), (0.3, 0), (0.07, 0.22), (0.3, 0.48), (0.56, 0.75), (0.3, 1), (0.02, 0.88)]], advance: 0.72, leaves: false),
            "t": Letter(strokes: [[(0.22, -0.6), (0.22, 0.7), (0.35, 1), (0.52, 0.9)], [(0, 0.02), (0.46, 0)]], advance: 0.62, leaves: false, takes: false),
            "u": Letter(strokes: [[(0.03, 0.02), (0.05, 0.7), (0.25, 1), (0.5, 0.7), (0.55, 0.02), (0.55, 0.02), (0.55, 0.7), (0.68, 1)]], advance: 0.84),
            "v": Letter(strokes: [[(0.02, 0.02), (0.28, 1), (0.28, 1), (0.54, 0.02)]], advance: 0.68, leaves: false),
            "w": Letter(strokes: [[(0.02, 0.02), (0.2, 1), (0.2, 1), (0.42, 0.2), (0.42, 0.2), (0.62, 1), (0.62, 1), (0.82, 0.02)]], advance: 0.96, leaves: false),
            "x": Letter(strokes: [[(0.03, 0.02), (0.55, 1)], [(0.52, 0.02), (0.02, 1)]], advance: 0.7, leaves: false, takes: false),
            "y": Letter(strokes: [[(0.03, 0.02), (0.3, 0.95)], [(0.58, 0.02), (0.3, 1), (0.04, 1.7)]], advance: 0.72, leaves: false, takes: false),
            "z": Letter(strokes: [[(0.03, 0.03), (0.55, 0.03), (0.55, 0.03), (0.02, 1), (0.02, 1), (0.6, 0.98)]], advance: 0.75, leaves: false),
        ]
        let capitals: [Character: ([[P]], Double)] = [
            "A": ([[(0, 1), (0.38, -0.85), (0.38, -0.85), (0.76, 1)], [(0.13, 0.35), (0.63, 0.35)]], 0.95),
            "B": ([[(0.05, -0.85), (0.05, 1)], [(0.05, -0.85), (0.5, -0.75), (0.55, -0.2), (0.08, 0.02), (0.08, 0.02), (0.62, 0.2), (0.62, 0.8), (0.05, 1)]], 0.88),
            "C": ([[(0.75, -0.55), (0.45, -0.87), (0.06, -0.3), (0.06, 0.5), (0.42, 1), (0.78, 0.72)]], 0.95),
            "D": ([[(0.05, -0.85), (0.05, 1)], [(0.05, -0.85), (0.55, -0.65), (0.78, 0.05), (0.55, 0.8), (0.05, 1)]], 1.0),
            "E": ([[(0.05, -0.85), (0.05, 1)], [(0.05, -0.85), (0.6, -0.85)], [(0.05, 0.05), (0.5, 0.05)], [(0.05, 1), (0.62, 1)]], 0.8),
            "F": ([[(0.05, -0.85), (0.05, 1)], [(0.05, -0.85), (0.6, -0.85)], [(0.05, 0.05), (0.48, 0.05)]], 0.76),
            "G": ([[(0.75, -0.55), (0.45, -0.87), (0.06, -0.3), (0.06, 0.5), (0.42, 1), (0.78, 0.7), (0.78, 0.2), (0.78, 0.2), (0.48, 0.2)]], 1.0),
            "H": ([[(0.05, -0.85), (0.05, 1)], [(0.72, -0.85), (0.72, 1)], [(0.05, 0.05), (0.72, 0.05)]], 0.95),
            "I": ([[(0.25, -0.85), (0.25, 1)], [(0.02, -0.85), (0.5, -0.85)], [(0.02, 1), (0.5, 1)]], 0.68),
            "J": ([[(0.55, -0.85), (0.55, 0.6), (0.3, 1), (0.03, 0.7)]], 0.78),
            "K": ([[(0.05, -0.85), (0.05, 1)], [(0.65, -0.85), (0.08, 0.15), (0.08, 0.15), (0.7, 1)]], 0.86),
            "L": ([[(0.05, -0.85), (0.05, 1), (0.05, 1), (0.62, 1)]], 0.78),
            "M": ([[(0.05, 1), (0.08, -0.85), (0.08, -0.85), (0.48, 0.5), (0.48, 0.5), (0.88, -0.85), (0.88, -0.85), (0.92, 1)]], 1.12),
            "N": ([[(0.05, 1), (0.05, -0.85), (0.05, -0.85), (0.7, 1), (0.7, 1), (0.7, -0.85)]], 0.95),
            "O": ([ring(0.45, 0.07, 0.42, 0.93)], 1.05),
            "P": ([[(0.05, -0.85), (0.05, 1)], [(0.05, -0.85), (0.55, -0.7), (0.58, -0.1), (0.05, 0.12)]], 0.8),
            "R": ([[(0.05, -0.85), (0.05, 1)], [(0.05, -0.85), (0.55, -0.7), (0.55, -0.1), (0.08, 0.12), (0.08, 0.12), (0.66, 1)]], 0.86),
            "S": ([[(0.65, -0.6), (0.38, -0.87), (0.08, -0.5), (0.35, 0.02), (0.68, 0.5), (0.35, 1), (0.02, 0.75)]], 0.85),
            "T": ([[(0, -0.85), (0.75, -0.85)], [(0.38, -0.85), (0.38, 1)]], 0.88),
            "U": ([[(0.05, -0.85), (0.05, 0.5), (0.35, 1), (0.68, 0.5), (0.68, -0.85)]], 0.92),
            "V": ([[(0, -0.85), (0.36, 1), (0.36, 1), (0.72, -0.85)]], 0.88),
            "W": ([[(0, -0.85), (0.25, 1), (0.25, 1), (0.5, -0.4), (0.5, -0.4), (0.75, 1), (0.75, 1), (1, -0.85)]], 1.15),
            "Y": ([[(0, -0.85), (0.35, 0.05)], [(0.7, -0.85), (0.35, 0.05), (0.35, 1)]], 0.86),
            "Z": ([[(0.03, -0.85), (0.7, -0.85), (0.7, -0.85), (0.02, 1), (0.02, 1), (0.72, 1)]], 0.88),
            "0": ([ring(0.32, 0.07, 0.29, 0.93)], 0.8),
            "1": ([[(0.05, -0.5), (0.27, -0.85), (0.27, -0.85), (0.27, 1)]], 0.52),
            "2": ([[(0.05, -0.5), (0.3, -0.87), (0.58, -0.5), (0.35, 0.2), (0.02, 1), (0.02, 1), (0.62, 1)]], 0.8),
            "3": ([[(0.05, -0.65), (0.35, -0.87), (0.55, -0.45), (0.25, 0), (0.25, 0), (0.6, 0.4), (0.4, 0.98), (0.02, 0.8)]], 0.8),
            "4": ([[(0.42, -0.85), (0.02, 0.35), (0.02, 0.35), (0.65, 0.35)], [(0.48, -0.2), (0.48, 1)]], 0.82),
            "5": ([[(0.1, -0.85), (0.07, -0.05), (0.07, -0.05), (0.4, -0.15), (0.62, 0.4), (0.38, 0.98), (0.02, 0.85)], [(0.1, -0.85), (0.58, -0.85)]], 0.8),
            "6": ([[(0.5, -0.8), (0.15, -0.2), (0.05, 0.55), (0.32, 1), (0.6, 0.6), (0.35, 0.15), (0.07, 0.5)]], 0.8),
            "7": ([[(0.03, -0.85), (0.6, -0.85), (0.6, -0.85), (0.2, 1)]], 0.76),
            "8": ([[(0.5, -0.6), (0.3, -0.87), (0.08, -0.5), (0.35, 0.05), (0.58, 0.55), (0.32, 1), (0.05, 0.6), (0.3, 0.05), (0.54, -0.5), (0.45, -0.75)]], 0.8),
            "9": ([[(0.55, -0.4), (0.32, -0.87), (0.05, -0.4), (0.3, 0.05), (0.56, -0.4), (0.56, -0.4), (0.5, 1)]], 0.78),
            ".": ([[(0.05, 0.95), (0.08, 1)]], 0.3),
            ",": ([[(0.1, 0.92), (0.02, 1.25)]], 0.3),
            "'": ([[(0.1, -0.9), (0.04, -0.6)]], 0.28),
            "-": ([[(0.03, 0.4), (0.4, 0.4)]], 0.58),
            "=": ([[(0.03, 0.2), (0.5, 0.2)], [(0.03, 0.55), (0.5, 0.55)]], 0.72),
            "+": ([[(0.03, 0.35), (0.55, 0.35)], [(0.29, 0.05), (0.29, 0.68)]], 0.75),
            "(": ([[(0.28, -0.95), (0.05, 0), (0.28, 1.1)]], 0.42),
            ")": ([[(0.02, -0.95), (0.25, 0), (0.02, 1.1)]], 0.42),
            ":": ([[(0.05, 0.25), (0.08, 0.3)], [(0.05, 0.95), (0.08, 1)]], 0.3),
        ]
        for (letter, (strokes, advance)) in capitals { all[letter] = Letter(strokes: strokes, advance: advance, leaves: false, takes: false) }
        // An accent is one more stroke over the letter, after it.
        let marks: [(Character, Character, [P])] = [
            ("é", "e", [(0.25, -0.25), (0.5, -0.6)]), ("á", "a", [(0.25, -0.25), (0.5, -0.6)]), ("ó", "o", [(0.25, -0.25), (0.5, -0.6)]),
            ("í", "i", [(0.03, -0.25), (0.25, -0.6)]), ("ú", "u", [(0.2, -0.25), (0.45, -0.6)]), ("è", "e", [(0.15, -0.6), (0.4, -0.25)]),
            ("ñ", "n", [(0.05, -0.3), (0.2, -0.5), (0.38, -0.32), (0.55, -0.5)]),
            ("ê", "e", [(0.12, -0.25), (0.33, -0.55), (0.33, -0.55), (0.55, -0.25)]),
        ]
        for (letter, base, mark) in marks {
            let plain = all[base]!
            let body = base == "i" ? [plain.strokes[0]] : plain.strokes
            all[letter] = Letter(strokes: body + [mark], advance: plain.advance, leaves: false, takes: plain.takes)
        }
        for (letter, base) in [("ü", "u"), ("ö", "o"), ("ä", "a")] as [(Character, Character)] {
            let plain = all[base]!
            all[letter] = Letter(strokes: plain.strokes + [[(0.15, -0.36), (0.18, -0.32)], [(0.45, -0.36), (0.48, -0.32)]], advance: plain.advance, leaves: false, takes: plain.takes)
        }
        return all
    }()

    /// `line` written from `origin`, the left end of its baseline.
    static func write(_ line: String, by hand: Hand = .everyday, at origin: CGPoint, dice: inout Dice, pen: Pen? = nil) -> [InkStroke] {
        var pen = pen ?? InkEngine.defaults(.ball, color: RGBA8(red: 20, green: 24, blue: 40, alpha: 255))
        pen = pen.width(mm: min(0.5, hand.size * 0.05))
        var strokes: [[CGPoint]] = []
        var marks: [[CGPoint]] = []
        var x = 0.0
        var canJoin = false
        for character in line {
            guard character != " " else {
                strokes += marks
                marks = []
                x += Double.random(in: 0.55...0.8, using: &dice)
                canJoin = false
                continue
            }
            guard let letter = letters[character] else { preconditionFailure("no letter for \(character)") }
            let grow = 1 + Double.random(in: -hand.drift...hand.drift, using: &dice)
            let rise = Double.random(in: -hand.drift...hand.drift, using: &dice)
            for (n, points) in letter.strokes.enumerated() {
                let placed = points.map { p -> CGPoint in
                    let px = p.0 * grow + Double.random(in: -hand.shake...hand.shake, using: &dice)
                    let py = 1 + (p.1 - 1) * grow + rise + Double.random(in: -hand.shake...hand.shake, using: &dice)
                    let across = (x + px - hand.slant * (py - 1)) * hand.width
                    return CGPoint(x: origin.x + across * hand.size, y: origin.y + (py - 1) * hand.size)
                }
                if n == 0, hand.joins, canJoin, letter.takes, !strokes.isEmpty {
                    strokes[strokes.count - 1] += placed
                } else if n > 0, hand.joins {
                    // A dot and a cross wait for the end of the word.
                    marks.append(placed)
                } else {
                    strokes.append(placed)
                }
            }
            canJoin = letter.leaves
            x += letter.advance + Double.random(in: 0...0.08, using: &dice)
        }
        strokes += marks
        let start = Date(timeIntervalSince1970: 1_790_000_000 + origin.y * 10)
        return strokes.enumerated().map { n, points in
            InkStroke.drawn(pen, through: spline(points), pointsPerSecond: hand.pointsPerSecond, created: start.addingTimeInterval(Double(n) * 0.35))
        }
    }

    /// `lines` down a page, a line every `gap` letters.
    static func page(_ lines: [String], by hand: Hand = .everyday, seed: UInt64 = 1, at origin: CGPoint = CGPoint(x: 48, y: 72), linesEvery gap: Double = 3.6) -> Ink {
        var dice = Dice(seed)
        return Ink(strokes: lines.enumerated().flatMap { n, line in
            write(line, by: hand, at: CGPoint(x: origin.x, y: origin.y + Double(n) * max(hand.size * gap, 14)), dice: &dice)
        })
    }

    /// Catmull-Rom through `points`, a sample about every point.
    static func spline(_ points: [CGPoint]) -> [CGPoint] {
        guard points.count >= 2 else { return points }
        var out = [points[0]]
        for i in 0..<(points.count - 1) {
            let p0 = points[max(i - 1, 0)], p1 = points[i], p2 = points[i + 1], p3 = points[min(i + 2, points.count - 1)]
            let length = hypot(p2.x - p1.x, p2.y - p1.y)
            guard length > 0.05 else { continue }
            let steps = max(Int(length / 0.9), 2)
            for s in 1...steps {
                let t = Double(s) / Double(steps), t2 = t * t, t3 = t2 * t
                func axis(_ a: Double, _ b: Double, _ c: Double, _ d: Double) -> Double {
                    let m1 = (c - a) / 2, m2 = (d - b) / 2
                    return (2 * t3 - 3 * t2 + 1) * b + (t3 - 2 * t2 + t) * m1 + (-2 * t3 + 3 * t2) * c + (t3 - t2) * m2
                }
                out.append(CGPoint(x: axis(p0.x, p1.x, p2.x, p3.x), y: axis(p0.y, p1.y, p2.y, p3.y)))
            }
        }
        return out
    }
}
#endif
