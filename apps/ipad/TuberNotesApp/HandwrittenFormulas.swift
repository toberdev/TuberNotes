#if DEBUG
import CoreGraphics
import Foundation
import TNModel
import TNRender

/// Formulas in the made-up hands of `HandwrittenSamples`, set out as a
/// person sets them: a bar under a numerator, a power up and to the right
/// and smaller, a root drawn over what is in it.
extension HandwrittenSamples {
    /// `latex` in `hand`, from `origin`, the left end of its line.
    static func formula(_ latex: String, by hand: Hand = .everyday, seed: UInt64 = 1, at origin: CGPoint = CGPoint(x: 60, y: 120), pen: Pen? = nil) -> Ink {
        guard let math = try? MathMarkup(latex) else { preconditionFailure("no formula in \(latex)") }
        var writer = FormulaWriter(hand: hand, dice: Dice(seed))
        let piece = writer.write(math.root, size: hand.size)
        var pen = pen ?? InkEngine.defaults(.ball, color: RGBA8(red: 20, green: 24, blue: 40, alpha: 255))
        pen = pen.width(mm: min(0.5, hand.size * 0.05))
        let start = Date(timeIntervalSince1970: 1_790_000_000 + origin.y * 10)
        return Ink(strokes: piece.strokes.enumerated().map { n, points in
            InkStroke.drawn(
                pen, through: spline(points.map { CGPoint(x: $0.x + origin.x, y: $0.y + origin.y) }), pointsPerSecond: hand.pointsPerSecond,
                created: start.addingTimeInterval(Double(n) * 0.35)
            )
        })
    }

    /// Signs the alphabet has not, on its grid: 0 the top of an `x`, 1 the
    /// line.
    static let mathSigns: [Character: Letter] = {
        func letter(_ strokes: [[P]], _ advance: Double) -> Letter { Letter(strokes: strokes, advance: advance, leaves: false, takes: false) }
        return [
            "−": letter([[(0.03, 0.4), (0.55, 0.4)]], 0.75),
            "±": letter([[(0.29, -0.15), (0.29, 0.5)], [(0.03, 0.18), (0.55, 0.18)], [(0.03, 0.75), (0.55, 0.75)]], 0.75),
            "×": letter([[(0.05, 0.1), (0.5, 0.7)], [(0.5, 0.1), (0.05, 0.7)]], 0.7),
            "⋅": letter([[(0.1, 0.4), (0.13, 0.43)]], 0.35),
            "÷": letter([[(0.03, 0.4), (0.55, 0.4)], [(0.28, 0.1), (0.3, 0.13)], [(0.28, 0.68), (0.3, 0.71)]], 0.75),
            "<": letter([[(0.52, 0.02), (0.05, 0.4), (0.05, 0.4), (0.52, 0.8)]], 0.72),
            ">": letter([[(0.05, 0.02), (0.52, 0.4), (0.52, 0.4), (0.05, 0.8)]], 0.72),
            "≤": letter([[(0.52, -0.1), (0.05, 0.25), (0.05, 0.25), (0.52, 0.6)], [(0.05, 0.9), (0.52, 0.9)]], 0.72),
            "≥": letter([[(0.05, -0.1), (0.52, 0.25), (0.52, 0.25), (0.05, 0.6)], [(0.05, 0.9), (0.52, 0.9)]], 0.72),
            "≠": letter([[(0.03, 0.2), (0.5, 0.2)], [(0.03, 0.55), (0.5, 0.55)], [(0.42, -0.1), (0.1, 0.85)]], 0.72),
            "→": letter([[(0, 0.4), (0.9, 0.4)], [(0.65, 0.15), (0.92, 0.4), (0.92, 0.4), (0.65, 0.65)]], 1.1),
            "∞": letter([[(0.5, 0.45), (0.25, 0.15), (0.03, 0.45), (0.25, 0.75), (0.5, 0.45), (0.75, 0.15), (0.98, 0.45), (0.75, 0.75), (0.5, 0.45)]], 1.15),
            "π": letter([[(0, 0.12), (0.72, 0.05)], [(0.2, 0.1), (0.15, 1)], [(0.52, 0.08), (0.5, 0.8), (0.66, 0.98)]], 0.88),
            "θ": letter([ring(0.3, 0.05, 0.27, 0.95), [(0.05, 0.05), (0.55, 0.05)]], 0.75),
            "α": letter([[(0.7, 0.05), (0.42, 0.85), (0.2, 1), (0.03, 0.55), (0.2, 0.05), (0.42, 0.25), (0.72, 1)]], 0.9),
            "β": letter([[(0.02, 1.6), (0.08, -0.4), (0.3, -0.85), (0.5, -0.4), (0.15, 0.05), (0.15, 0.05), (0.55, 0.4), (0.4, 0.95), (0.1, 0.9)]], 0.75),
            "λ": letter([[(0.05, -0.8), (0.2, -0.7), (0.62, 1)], [(0.34, 0), (0.02, 1)]], 0.8),
            "σ": letter([[(0.72, 0.05), (0.3, 0.05), (0.04, 0.5), (0.28, 1), (0.55, 0.55), (0.35, 0.08)]], 0.88),
            "Δ": letter([[(0.38, -0.85), (0.02, 1), (0.02, 1), (0.78, 1), (0.78, 1), (0.38, -0.85)]], 0.95),
            "∂": letter([[(0.15, -0.6), (0.4, -0.8), (0.58, -0.2), (0.5, 0.7), (0.25, 1), (0.05, 0.65), (0.25, 0.2), (0.55, 0.4)]], 0.75),
            "∑": letter([[(0.95, -0.8), (0.95, -1), (0.95, -1), (0.05, -1), (0.05, -1), (0.6, 0.1), (0.6, 0.1), (0.05, 1.25), (0.05, 1.25), (1, 1.25), (1, 1.25), (1, 1)]], 1.2),
            "∫": letter([[(0.75, -1.05), (0.58, -1.3), (0.42, -0.9), (0.38, 1.1), (0.22, 1.6), (0.02, 1.35)]], 0.75),
            "[": letter([[(0.3, -0.95), (0.05, -0.95), (0.05, -0.95), (0.05, 1.1), (0.05, 1.1), (0.3, 1.1)]], 0.42),
            "]": letter([[(0.02, -0.95), (0.27, -0.95), (0.27, -0.95), (0.27, 1.1), (0.27, 1.1), (0.02, 1.1)]], 0.42),
            "|": letter([[(0.1, -0.95), (0.1, 1.1)]], 0.3),
            "/": letter([[(0.45, -0.9), (0.02, 1.1)]], 0.55),
            "!": letter([[(0.08, -0.85), (0.08, 0.6)], [(0.08, 0.95), (0.1, 1)]], 0.3),
            "′": letter([[(0.15, -0.9), (0.05, -0.45)]], 0.25),
        ]
    }()
}

/// Writes one formula, piece by piece, each round the line it stands on.
private struct FormulaWriter {
    /// Strokes from the left end of the line at zero, and how far along,
    /// above and below it they reach.
    struct Piece {
        var strokes: [[CGPoint]] = []
        var width = 0.0
        var top = 0.0, bottom = 0.0

        mutating func add(_ piece: Piece, x: Double, y: Double) {
            strokes += piece.strokes.map { $0.map { CGPoint(x: $0.x + x, y: $0.y + y) } }
            width = max(width, x + piece.width)
            top = min(top, piece.top + y)
            bottom = max(bottom, piece.bottom + y)
        }
    }

    let hand: HandwrittenSamples.Hand
    var dice: HandwrittenSamples.Dice

    private mutating func shaken(_ amount: Double) -> Double { Double.random(in: -amount...amount, using: &dice) }

    mutating func write(_ node: MathMarkup.Node, size: Double) -> Piece {
        switch node {
        case .sign(let sign, _): return letter(sign, size: size)
        case .word(let word, _):
            var piece = Piece()
            for character in word {
                if character == " " { piece.width += 0.6 * size } else { piece.add(letter(character, size: size), x: piece.width, y: 0) }
            }
            piece.width += 0.25 * size
            return piece
        case .row(let nodes):
            var piece = Piece()
            for node in nodes { piece.add(write(node, size: size), x: piece.width, y: 0) }
            return piece
        case .fraction(let over, let under):
            let a = write(over, size: size * 0.85), b = write(under, size: size * 0.85)
            let width = max(a.width, b.width) + 0.5 * size, bar = -0.35 * size
            var piece = Piece()
            piece.add(a, x: (width - a.width) / 2, y: bar - 0.45 * size - a.bottom)
            piece.strokes.append(line(from: CGPoint(x: 0, y: bar), to: CGPoint(x: width, y: bar), size: size))
            piece.add(b, x: (width - b.width) / 2, y: bar + 0.4 * size - b.top)
            piece.width = width + 0.25 * size
            return piece
        case .root(let inside, let index):
            let held = write(inside, size: size)
            let top = held.top - 0.35 * size, lead = 0.75 * size
            var piece = Piece()
            if let index { piece.add(write(index, size: size * 0.5), x: 0, y: top + 0.75 * size) }
            piece.strokes.append([
                CGPoint(x: 0, y: -0.35 * size), CGPoint(x: 0.18 * size, y: -0.5 * size), CGPoint(x: 0.18 * size, y: -0.5 * size), CGPoint(x: 0.38 * size, y: held.bottom + 0.05 * size),
                CGPoint(x: 0.38 * size, y: held.bottom + 0.05 * size), CGPoint(x: lead - 0.05 * size, y: top), CGPoint(x: lead - 0.05 * size, y: top),
                CGPoint(x: lead + held.width + 0.1 * size, y: top + shaken(0.05) * size),
            ])
            piece.add(held, x: lead, y: 0)
            piece.top = min(piece.top, top)
            piece.width += 0.2 * size
            return piece
        case .scripts(let base, let above, let below):
            var piece = write(base, size: size)
            let isStacked = if case .sign(_, .large) = base { true } else if case .word(let name, true) = base { MathMarkup.stacked.contains(name) } else { false }
            let start = piece.width
            if isStacked, base != .sign("∫", .large) {
                let middle = start / 2 - 0.1 * size
                if let above { let script = write(above, size: size * 0.6); piece.add(script, x: middle - script.width / 2, y: piece.top - 0.3 * size - script.bottom) }
                if let below { let script = write(below, size: size * 0.6); piece.add(script, x: max(0, middle - script.width / 2), y: piece.bottom + 0.35 * size - script.top) }
            } else {
                let rise = max(0.75 * size, -piece.top - 0.55 * size)
                if let above { piece.add(write(above, size: size * 0.6), x: start - 0.05 * size, y: -rise) }
                if let below { piece.add(write(below, size: size * 0.6), x: start - 0.05 * size, y: max(0.45 * size, piece.bottom - 0.1 * size)) }
            }
            piece.width += 0.1 * size
            return piece
        case .fenced(let open, let inside, let close):
            let held = write(inside, size: size)
            var piece = Piece()
            func fence(_ sign: Character?, at x: Double) {
                guard let sign, let shape = (HandwrittenSamples.letters[sign] ?? HandwrittenSamples.mathSigns[sign]) else { return }
                let top = min(held.top - 0.1 * size, -1.9 * size), bottom = max(held.bottom + 0.1 * size, 0.1 * size)
                for points in shape.strokes {
                    piece.strokes.append(points.map { CGPoint(x: x + $0.0 * size, y: top + ($0.1 + 0.95) / 2.05 * (bottom - top)) })
                }
                piece.top = min(piece.top, top)
                piece.bottom = max(piece.bottom, bottom)
                piece.width = max(piece.width, x + shape.advance * size)
            }
            fence(open, at: 0)
            piece.add(held, x: piece.width, y: 0)
            fence(close, at: piece.width)
            return piece
        case .accent(_, let under):
            var piece = write(under, size: size)
            piece.strokes.append(line(from: CGPoint(x: 0.05 * size, y: piece.top - 0.2 * size), to: CGPoint(x: piece.width - 0.2 * size, y: piece.top - 0.2 * size), size: size))
            piece.top -= 0.25 * size
            return piece
        case .grid(let lines, _):
            let cells = lines.map { $0.map { write($0, size: size) } }
            let columns = cells.map(\.count).max() ?? 0
            let widths = (0..<columns).map { n in cells.map { $0.indices.contains(n) ? $0[n].width : 0 }.max() ?? 0 }
            var piece = Piece()
            var y = -Double(lines.count - 1) * 1.5 * size
            for line in cells {
                var x = 0.0
                for (n, cell) in line.enumerated() {
                    piece.add(cell, x: x + (widths[n] - cell.width) / 2, y: y)
                    x += widths[n] + 0.8 * size
                }
                y += 3 * size
            }
            return piece
        case .space(let ems): return Piece(width: ems * 1.5 * size)
        }
    }

    private mutating func line(from: CGPoint, to: CGPoint, size: Double) -> [CGPoint] {
        [from, CGPoint(x: (from.x + to.x) / 2, y: (from.y + to.y) / 2 + shaken(hand.shake) * size), CGPoint(x: to.x, y: to.y + shaken(hand.shake) * size)]
    }

    private mutating func letter(_ sign: Character, size: Double) -> Piece {
        guard let letter = HandwrittenSamples.letters[sign] ?? HandwrittenSamples.mathSigns[sign] else { preconditionFailure("no sign for \(sign)") }
        let grow = 1 + shaken(hand.drift), rise = shaken(hand.drift)
        var piece = Piece(width: (letter.advance + 0.05) * hand.width * size)
        for points in letter.strokes {
            piece.strokes.append(points.map { p in
                let px = p.0 * grow + shaken(hand.shake), py = 1 + (p.1 - 1) * grow + rise + shaken(hand.shake)
                return CGPoint(x: (px - hand.slant * (py - 1)) * hand.width * size, y: (py - 1) * size)
            })
        }
        piece.top = piece.strokes.joined().map { Double($0.y) }.min() ?? 0
        piece.bottom = max(0, piece.strokes.joined().map { Double($0.y) }.max() ?? 0)
        return piece
    }
}
#endif
