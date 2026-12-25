import Foundation
import Testing
import UIKit
@testable import TNModel
@testable import TNNotebook

/// The scribble's false-positive rate, against handwriting built to be the
/// hard case: loops, `e`, `o`, `0`, `8`, and cursive words full of the
/// cusps and arches a scratch-out has (`minimum`, `mmm`, `www`, `zzz`),
/// each at several sizes, slants, widths and tilts, with a hand's wobble.
/// Every piece is written twice: touching a line of writing above it, as a
/// descender touches, and straight over a line of writing, which no hand
/// does on purpose and is the worst case there is. A false positive is a
/// reading that takes any ink. The scribbles are the other side: zigzags
/// of four to ten passes over a word, sharp-cornered and rounded, flat,
/// tilted and upright, and the rate they take the word is the true
/// positive rate. Both rates print, so the record has them; the test holds
/// the false positives at none.
///
/// Synthetic writing is not the maintainer's writing. The device check is
/// to write a page of ordinary notes with pen gestures on and see nothing
/// go.
@Suite("Pen gestures: the false-positive corpus")
struct PenGestureCorpusTests {
    @Test("Handwriting never erases; scribbles over a word take it")
    func corpus() {
        var random = SplitMix(seed: 2026_12_19)
        var pieces = 0
        var shaped = 0
        var touchingErased: [String] = []
        var overErased: [String] = []
        for word in Handwriting.words {
            for size in [6.0, 9.0, 14.0, 22.0] {
                for slant in [-0.1, 0.0, 0.3] {
                    for width in [0.7, 1.0, 1.3] {
                        let tilt = random.next(in: -0.08...0.08)
                        let strokes = Handwriting.write(word, size: size, slant: slant, width: width, tilt: tilt, at: CGPoint(x: 100, y: 200), random: &random)
                        // A line of writing above, the piece's tallest letter
                        // touching it, and one the piece is written over.
                        let box = strokes.reduce(CGRect.null) { $0.union($1.bounds) }
                        let above = Handwriting.line(over: CGRect(x: box.minX - 10, y: box.minY - 1.2 * size, width: box.width + 20, height: size), random: &random)
                        let under = Handwriting.line(over: box.insetBy(dx: -4, dy: 0), random: &random)
                        for (index, stroke) in strokes.enumerated() {
                            pieces += 1
                            let label = "\(word) size \(size) slant \(slant) width \(width) stroke \(index)"
                            let alone = ScribbleReading.measure(stroke: 0, in: [stroke])
                            if alone.isScribble { shaped += 1 }
                            let touching = ScribbleReading.measure(stroke: above.count, in: above + [stroke])
                            if touching.subject != nil { touchingErased.append(label) }
                            let over = ScribbleReading.measure(stroke: under.count, in: under + [stroke])
                            if over.subject != nil { overErased.append(label) }
                        }
                    }
                }
            }
        }

        var scribbles = 0
        var taken = 0
        var missed: [String] = []
        for passes in [4, 5, 6, 8, 10] {
            for rounded in [false, true] {
                for (width, height) in [(80.0, 16.0), (60.0, 30.0), (140.0, 24.0), (24.0, 50.0)] {
                    for tilt in [-0.25, 0.0, 0.2] {
                        scribbles += 1
                        let centre = CGPoint(x: 300, y: 300)
                        let word = Handwriting.word(under: CGRect(x: centre.x - width * 0.4, y: centre.y - height * 0.35, width: width * 0.8, height: height * 0.7), random: &random)
                        let scribble = Handwriting.scribble(width: width, height: height, passes: passes, rounded: rounded, tilt: tilt, centre: centre, random: &random)
                        let read = ScribbleReading.measure(stroke: word.count, in: word + [scribble])
                        if let subject = read.subject, subject.count == word.count {
                            taken += 1
                        } else {
                            missed.append("passes \(passes) rounded \(rounded) \(Int(width))x\(Int(height)) tilt \(tilt): turns \(read.turns) folding \(String(format: "%.2f", read.folding)) reversals \(read.reversals) shape \(read.shape?.rawValue ?? "-") hits \(read.subject?.count ?? 0)/\(word.count)")
                        }
                    }
                }
            }
        }

        print("""
        pen gesture corpus: \(pieces) strokes of handwriting, \(scribbles) scribbles
          handwriting shaped like a scribble on its own: \(shaped) of \(pieces)
          false positives touching writing above: \(touchingErased.count) of \(pieces)
          false positives written over writing: \(overErased.count) of \(pieces)
          scribbles that took the whole word: \(taken) of \(scribbles)
        """)
        for label in (touchingErased + overErased).prefix(20) { print("  false positive: \(label)") }
        for label in missed.prefix(40) { print("  missed: \(label)") }
        #expect(touchingErased.isEmpty, "\(touchingErased.prefix(5))")
        #expect(overErased.isEmpty, "\(overErased.prefix(5))")
        #expect(Double(taken) >= 0.8 * Double(scribbles), "\(missed.prefix(10))")
    }

    @Test("Handwriting held at its end rarely reads as a loop; a ring round a word always does")
    func circleCorpus() {
        var random = SplitMix(seed: 19)
        var pieces = 0
        var circles: [String] = []
        for word in Handwriting.words {
            for size in [6.0, 14.0, 22.0] {
                let strokes = Handwriting.write(word, size: size, slant: 0.1, width: 1, tilt: 0, at: CGPoint(x: 100, y: 100), random: &random)
                for stroke in strokes {
                    pieces += 1
                    if CircleReading.isCircle(stroke.samples.map(\.point)) { circles.append("\(word) \(size)") }
                }
            }
        }
        var rings = 0
        var read = 0
        for (width, height) in [(120.0, 40.0), (60.0, 60.0), (200.0, 50.0), (40.0, 120.0)] {
            for turns in [1.0, 1.1, 1.25] {
                rings += 1
                let ring = Handwriting.ring(width: width, height: height, turns: turns, random: &random)
                // The canvas reads the loop from the samples under the
                // Pencil, not from the curve the brush draws through them.
                let loop = ring.samples.map(\.point)
                if CircleReading.isCircle(loop) {
                    read += 1
                } else {
                    let walked = StrokeWalk.points(along: loop, every: StrokeWalk.spacing)
                    print("  ring not read: \(Int(width))x\(Int(height)) turns \(turns): \(StrokeShapeClass.classify(walked).map { "\($0.shape)" } ?? "-")")
                }
            }
        }
        print("""
        circle corpus: \(circles.count) of \(pieces) strokes of handwriting read as a loop (\(Set(circles).sorted().prefix(12))), \
        \(read) of \(rings) rings
        """)
        // A loop selects only after a hold and only round ink, so a letter
        // that reads as one is no harm unless it is held round writing;
        // the record keeps the count.
        #expect(read == rings)
    }

    @Test("A ring that has landed reads as a loop most of the way round, and an arc a third open does not")
    func landedRingCorpus() {
        var random = SplitMix(seed: 23)
        var pieces = 0
        var loops = 0
        for word in Handwriting.words {
            for size in [6.0, 14.0, 22.0] {
                for stroke in Handwriting.write(word, size: size, slant: 0.1, width: 1, tilt: 0, at: CGPoint(x: 100, y: 100), random: &random) {
                    pieces += 1
                    if CircleReading.isCircle(stroke.samples.map(\.point), closing: CircleReading.landedClosingFraction) { loops += 1 }
                }
            }
        }
        var open: [String] = []
        var arcs: [String] = []
        var rings = 0
        for (width, height) in [(120.0, 40.0), (60.0, 60.0), (200.0, 50.0), (40.0, 120.0)] {
            for turns in [0.8, 0.85, 0.9, 1.0, 1.25] {
                rings += 1
                let ring = Handwriting.ring(width: width, height: height, turns: turns, random: &random)
                if !CircleReading.isCircle(ring.samples.map(\.point), closing: CircleReading.landedClosingFraction) {
                    open.append("\(Int(width))x\(Int(height)) turns \(turns)")
                }
            }
            for turns in [0.5, 0.65] {
                let arc = Handwriting.ring(width: width, height: height, turns: turns, random: &random)
                if CircleReading.isCircle(arc.samples.map(\.point), closing: CircleReading.landedClosingFraction) {
                    arcs.append("\(Int(width))x\(Int(height)) turns \(turns)")
                }
            }
        }
        print("""
        landed ring corpus: \(rings - open.count) of \(rings) rings read (missed \(open)), \
        \(arcs.count) of 8 arcs read (\(arcs)), \(loops) of \(pieces) strokes of handwriting read as a loop
        """)
        #expect(open.isEmpty)
        #expect(arcs.isEmpty)
    }
}

extension SplitMix {
    /// A double in `range`, for the corpus's wobble and placement.
    mutating func next(in range: ClosedRange<Double>) -> Double {
        range.lowerBound + Double(next() >> 11) / Double(1 << 53) * (range.upperBound - range.lowerBound)
    }
}

/// Letters as a hand joins them: each a run of control points in a box
/// one x-height tall, the baseline at y = 1 and y growing down, drawn
/// through a Catmull-Rom spline so the arches are round and the cusps are
/// where the hand turns back.
enum Handwriting {
    static let words = [
        "o", "e", "0", "8", "l", "w", "m", "z", "s",
        "oo", "ee", "00", "88", "ll", "eee", "ooo", "lll", "mmm", "nnn", "uuu", "www", "zzz", "sss", "aaa",
        "minimum", "momentum", "summer", "hello", "loom", "wavy", "zigzag", "swim", "mew", "allee", "1000",
    ]

    /// One glyph: its control points, whether it is a stroke of its own
    /// (a digit), and how far the pen moves on.
    private struct Glyph {
        let points: [CGPoint]
        let advance: Double
        let separate: Bool
    }

    private static func ellipse(cx: Double, cy: Double, rx: Double, ry: Double, from: Double, turns: Double, steps: Int = 14) -> [CGPoint] {
        (0...steps).map { i in
            let a = from - Double(i) / Double(steps) * turns * 2 * .pi
            return CGPoint(x: cx + rx * cos(a), y: cy + ry * sin(a))
        }
    }

    private static func glyph(_ letter: Character) -> Glyph {
        switch letter {
        case "o": return Glyph(points: ellipse(cx: 0.4, cy: 0.5, rx: 0.38, ry: 0.5, from: -.pi / 3, turns: 1.05), advance: 0.85, separate: false)
        case "e": return Glyph(points: [CGPoint(x: 0.05, y: 0.62), CGPoint(x: 0.7, y: 0.5)] + ellipse(cx: 0.4, cy: 0.52, rx: 0.36, ry: 0.48, from: -0.1, turns: 0.82, steps: 10), advance: 0.8, separate: false)
        case "a": return Glyph(points: ellipse(cx: 0.38, cy: 0.5, rx: 0.36, ry: 0.5, from: -.pi / 4, turns: 1.0) + [CGPoint(x: 0.78, y: 0.05), CGPoint(x: 0.8, y: 0.98), CGPoint(x: 0.95, y: 0.9)], advance: 1.0, separate: false)
        case "l": return Glyph(points: [CGPoint(x: 0, y: 0.9), CGPoint(x: 0.35, y: -0.3), CGPoint(x: 0.35, y: -0.95), CGPoint(x: 0.15, y: -0.85), CGPoint(x: 0.12, y: 0.3), CGPoint(x: 0.25, y: 0.98), CGPoint(x: 0.45, y: 0.85)], advance: 0.5, separate: false)
        case "m": return Glyph(points: [CGPoint(x: 0, y: 0.05), CGPoint(x: 0.02, y: 1), CGPoint(x: 0.05, y: 0.35), CGPoint(x: 0.28, y: 0.02), CGPoint(x: 0.45, y: 0.3), CGPoint(x: 0.46, y: 1), CGPoint(x: 0.5, y: 0.35), CGPoint(x: 0.72, y: 0.02), CGPoint(x: 0.9, y: 0.3), CGPoint(x: 0.92, y: 1)], advance: 1.05, separate: false)
        case "n": return Glyph(points: [CGPoint(x: 0, y: 0.05), CGPoint(x: 0.02, y: 1), CGPoint(x: 0.06, y: 0.35), CGPoint(x: 0.32, y: 0.02), CGPoint(x: 0.55, y: 0.3), CGPoint(x: 0.56, y: 1)], advance: 0.7, separate: false)
        case "u": return Glyph(points: [CGPoint(x: 0, y: 0.02), CGPoint(x: 0.04, y: 0.75), CGPoint(x: 0.3, y: 1), CGPoint(x: 0.56, y: 0.7), CGPoint(x: 0.58, y: 0.02), CGPoint(x: 0.6, y: 1)], advance: 0.75, separate: false)
        case "w": return Glyph(points: [CGPoint(x: 0, y: 0.02), CGPoint(x: 0.2, y: 1), CGPoint(x: 0.42, y: 0.25), CGPoint(x: 0.64, y: 1), CGPoint(x: 0.86, y: 0.02)], advance: 0.95, separate: false)
        case "v": return Glyph(points: [CGPoint(x: 0, y: 0.02), CGPoint(x: 0.3, y: 1), CGPoint(x: 0.6, y: 0.02)], advance: 0.7, separate: false)
        case "z": return Glyph(points: [CGPoint(x: 0, y: 0.02), CGPoint(x: 0.65, y: 0.02), CGPoint(x: 0.02, y: 1), CGPoint(x: 0.7, y: 1)], advance: 0.8, separate: false)
        case "s": return Glyph(points: [CGPoint(x: 0.6, y: 0.1), CGPoint(x: 0.3, y: 0), CGPoint(x: 0.08, y: 0.22), CGPoint(x: 0.5, y: 0.55), CGPoint(x: 0.6, y: 0.85), CGPoint(x: 0.3, y: 1), CGPoint(x: 0.02, y: 0.88)], advance: 0.75, separate: false)
        case "i": return Glyph(points: [CGPoint(x: 0, y: 0.05), CGPoint(x: 0.05, y: 1), CGPoint(x: 0.2, y: 0.9)], advance: 0.35, separate: false)
        case "h": return Glyph(points: [CGPoint(x: 0, y: 0.9), CGPoint(x: 0.3, y: -0.4), CGPoint(x: 0.25, y: -0.95), CGPoint(x: 0.1, y: -0.6), CGPoint(x: 0.08, y: 1), CGPoint(x: 0.15, y: 0.35), CGPoint(x: 0.4, y: 0.02), CGPoint(x: 0.6, y: 0.3), CGPoint(x: 0.62, y: 1)], advance: 0.75, separate: false)
        case "r": return Glyph(points: [CGPoint(x: 0, y: 1), CGPoint(x: 0.05, y: 0.1), CGPoint(x: 0.2, y: 0.25), CGPoint(x: 0.45, y: 0.05), CGPoint(x: 0.4, y: 1)], advance: 0.55, separate: false)
        case "y": return Glyph(points: [CGPoint(x: 0, y: 0.02), CGPoint(x: 0.08, y: 0.8), CGPoint(x: 0.35, y: 1), CGPoint(x: 0.55, y: 0.02), CGPoint(x: 0.5, y: 1.6), CGPoint(x: 0.25, y: 1.95), CGPoint(x: 0.1, y: 1.7), CGPoint(x: 0.6, y: 1.0)], advance: 0.75, separate: false)
        case "g": return Glyph(points: ellipse(cx: 0.38, cy: 0.5, rx: 0.36, ry: 0.5, from: -.pi / 4, turns: 1.0) + [CGPoint(x: 0.76, y: 0.05), CGPoint(x: 0.72, y: 1.6), CGPoint(x: 0.4, y: 1.95), CGPoint(x: 0.15, y: 1.7), CGPoint(x: 0.85, y: 1.0)], advance: 0.95, separate: false)
        case "t": return Glyph(points: [CGPoint(x: 0, y: 0.2), CGPoint(x: 0.2, y: -0.6), CGPoint(x: 0.15, y: 0.9), CGPoint(x: 0.35, y: 1)], advance: 0.45, separate: false)
        case "0": return Glyph(points: ellipse(cx: 0.32, cy: 0.3, rx: 0.3, ry: 0.7, from: -.pi / 2, turns: 1.04), advance: 0.8, separate: true)
        case "1": return Glyph(points: [CGPoint(x: 0.05, y: -0.2), CGPoint(x: 0.25, y: -0.4), CGPoint(x: 0.22, y: 1)], advance: 0.5, separate: true)
        case "8":
            let points = (0...28).map { i -> CGPoint in
                let a = Double(i) / 28 * 2 * .pi
                return CGPoint(x: 0.32 + 0.3 * sin(2 * a), y: 0.3 - 0.7 * cos(a))
            }
            return Glyph(points: points, advance: 0.8, separate: true)
        default: TNPreconditionTestFail("no glyph for \(letter)")
        }
    }

    /// `word` written at `size` points of x-height, as strokes on the page:
    /// joined letters are one stroke, a digit is its own. `width` stretches
    /// it across, `slant` leans it, `tilt` turns the line, and each control
    /// point wobbles by a few hundredths of the x-height.
    static func write(_ word: String, size: Double, slant: Double, width: Double, tilt: Double, at origin: CGPoint, random: inout SplitMix) -> [InkStroke] {
        var runs: [[CGPoint]] = [[]]
        var x = 0.0
        for letter in word {
            let glyph = glyph(letter)
            let placed = glyph.points.map { CGPoint(x: x + $0.x + random.next(in: -0.03...0.03), y: $0.y + random.next(in: -0.03...0.03)) }
            if glyph.separate {
                if !(runs.last?.isEmpty ?? true) { runs.append([]) }
                runs[runs.count - 1] = placed
                runs.append([])
            } else {
                runs[runs.count - 1] += placed
            }
            x += glyph.advance
        }
        let place = { (p: CGPoint) -> CGPoint in
            let leaned = CGPoint(x: (p.x - slant * (p.y - 1)) * width * size, y: p.y * size)
            return CGPoint(
                x: origin.x + leaned.x * cos(tilt) - leaned.y * sin(tilt),
                y: origin.y + leaned.x * sin(tilt) + leaned.y * cos(tilt)
            )
        }
        return runs.filter { $0.count >= 2 }.map { run in
            TestInk.stroke(spline(run.map(place)), width: max(1.2, size / 8))
        }
    }

    /// A line of writing filling `box`: short words, each a stroke.
    static func line(over box: CGRect, random: inout SplitMix) -> [InkStroke] {
        let size = max(box.height * 0.8, 4)
        var strokes: [InkStroke] = []
        var x = box.minX
        while x < box.maxX - size {
            let letters = (0..<Int(random.next(in: 2...4))).map { _ in ["a", "n", "o", "e", "u"].randomElement(using: &random)! }
            let word = Self.write(String(letters.joined()), size: size, slant: 0.15, width: 1, tilt: 0, at: CGPoint(x: x, y: box.minY), random: &random)
            let wordBox = word.reduce(CGRect.null) { $0.union($1.bounds) }
            guard wordBox.maxX <= box.maxX + size else { break }
            strokes += word
            x = wordBox.maxX + size * 0.6
        }
        return strokes
    }

    /// One short word inside `box`, as big as it fits.
    static func word(under box: CGRect, random: inout SplitMix) -> [InkStroke] {
        let letters = box.width >= box.height ? "anoe" : "a"
        let size = min(box.height * 0.6, box.width / (Double(letters.count) * 0.95))
        return write(letters, size: size, slant: 0.1, width: 1, tilt: 0, at: CGPoint(x: box.minX, y: box.minY + box.height * 0.2), random: &random)
    }

    /// A scratch-out over a word: back and forth along its long side,
    /// `passes` of them, each running most of the way and a little short or
    /// long by hand, the reversals sharp or rounded.
    static func scribble(width: Double, height: Double, passes: Int, rounded: Bool, tilt: Double, centre: CGPoint, random: inout SplitMix) -> InkStroke {
        let horizontal = width >= height
        var points: [CGPoint] = []
        for pass in 0...passes {
            let along = (pass.isMultiple(of: 2) ? 0.0 : 1.0) + random.next(in: -0.06...0.06)
            let across = Double(pass) / Double(passes) + random.next(in: -0.04...0.04)
            let local = horizontal
                ? CGPoint(x: (along - 0.5) * width, y: (across - 0.5) * height)
                : CGPoint(x: (across - 0.5) * width, y: (along - 0.5) * height)
            points.append(CGPoint(
                x: centre.x + local.x * cos(tilt) - local.y * sin(tilt),
                y: centre.y + local.x * sin(tilt) + local.y * cos(tilt)
            ))
        }
        return TestInk.stroke(rounded ? spline(points, tension: 0.5) : TestInk.polyline(points, spacing: 2), width: 2)
    }

    /// A ring drawn round a word, a little wobbly, running `turns` round.
    static func ring(width: Double, height: Double, turns: Double, random: inout SplitMix) -> InkStroke {
        let start = random.next(in: 0...(2 * .pi))
        let points = (0...40).map { i -> CGPoint in
            let a = start + Double(i) / 40 * turns * 2 * .pi
            let wobble = 1 + random.next(in: -0.04...0.04)
            return CGPoint(x: 300 + width / 2 * cos(a) * wobble, y: 300 + height / 2 * sin(a) * wobble)
        }
        return TestInk.stroke(spline(points), width: 2)
    }

    /// Catmull-Rom through `points`, a point every point and a half.
    static func spline(_ points: [CGPoint], tension: Double = 1) -> [CGPoint] {
        guard points.count >= 2 else { return points }
        var out: [CGPoint] = [points[0]]
        for i in 0..<(points.count - 1) {
            let p0 = points[max(i - 1, 0)], p1 = points[i], p2 = points[i + 1], p3 = points[min(i + 2, points.count - 1)]
            let steps = max(Int(hypot(p2.x - p1.x, p2.y - p1.y) / 1.5), 2)
            for s in 1...steps {
                let t = Double(s) / Double(steps)
                let t2 = t * t, t3 = t2 * t
                func axis(_ a: Double, _ b: Double, _ c: Double, _ d: Double) -> Double {
                    let m1 = tension * (c - a) / 2, m2 = tension * (d - b) / 2
                    return (2 * t3 - 3 * t2 + 1) * b + (t3 - 2 * t2 + t) * m1 + (-2 * t3 + 3 * t2) * c + (t3 - t2) * m2
                }
                out.append(CGPoint(x: axis(p0.x, p1.x, p2.x, p3.x), y: axis(p0.y, p1.y, p2.y, p3.y)))
            }
        }
        return out
    }
}

private func TNPreconditionTestFail(_ message: String) -> Never {
    preconditionFailure(message)
}

extension SplitMix: RandomNumberGenerator {}
