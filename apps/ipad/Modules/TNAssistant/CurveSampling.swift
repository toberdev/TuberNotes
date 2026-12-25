import Foundation

/// A point of a curve, in the curve's own units.
package struct CurvePoint: Sendable, Equatable {
    package let x: Double
    package let y: Double

    package init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }
}

extension Formula {
    /// The curve over `xs`, as the lines a pen would draw it in: one for
    /// each piece with no break in it. `size` is what it is drawn at, in
    /// points, which is how close the samples are.
    ///
    /// Sampled at every half point across, and closer where it climbs, until
    /// one sample is within a point's height of the next. A climb that is
    /// still not closed after ten halvings is a jump or a pole, and the pen
    /// lifts there. Above and below the view the pen lifts too, just past
    /// the edge, so a curve that runs off is cut by the edge and one that
    /// runs to infinity never draws a line back.
    package func lines(
        x xs: ClosedRange<Double>, y ys: ClosedRange<Double>, size: (width: Double, height: Double), letter: Double = 0
    ) -> [[CurvePoint]] {
        let columns = max(2, Int(size.width * 2))
        let step = (xs.upperBound - xs.lowerBound) / Double(columns)
        var pen = Pen(formula: self, letter: letter, ys: ys, close: (ys.upperBound - ys.lowerBound) / max(1, size.height), budget: columns * 16)
        var last = pen.sample(at: xs.lowerBound)
        for column in 1...columns {
            let next = pen.sample(at: column == columns ? xs.upperBound : xs.lowerBound + Double(column) * step)
            pen.join(last, next, halvings: 10)
            last = next
        }
        pen.lift()
        return pen.lines
    }

    private struct Sample {
        let x: Double
        let y: Double?
    }

    private struct Pen {
        let formula: Formula
        let letter: Double
        let ys: ClosedRange<Double>
        /// How far apart two samples may be and be joined as they are.
        let close: Double
        /// How many more samples it may take, so a curve that wiggles
        /// without end near a point still draws at once.
        var budget: Int
        var lines: [[CurvePoint]] = []
        private var line: [CurvePoint] = []

        init(formula: Formula, letter: Double, ys: ClosedRange<Double>, close: Double, budget: Int) {
            self.formula = formula
            self.letter = letter
            self.ys = ys
            self.close = close
            self.budget = budget
        }

        func sample(at x: Double) -> Sample { Sample(x: x, y: formula.value(at: x, letter: letter)) }

        /// Draws from `a` to `b`, or finds where between them it cannot.
        mutating func join(_ a: Sample, _ b: Sample, halvings: Int) {
            guard let ya = a.y, let yb = b.y else {
                guard a.y != nil || b.y != nil else { return lift() }
                guard halvings > 0, budget > 0 else { return lift() }
                return halve(a, b, halvings: halvings)
            }
            if (ya > ys.upperBound && yb > ys.upperBound) || (ya < ys.lowerBound && yb < ys.lowerBound) {
                return lift()
            }
            if abs(yb - ya) <= close {
                if line.isEmpty { line.append(CurvePoint(x: a.x, y: ya)) }
                line.append(CurvePoint(x: b.x, y: yb))
            } else if halvings > 0, budget > 0 {
                halve(a, b, halvings: halvings)
            } else {
                lift()
            }
        }

        private mutating func halve(_ a: Sample, _ b: Sample, halvings: Int) {
            budget -= 1
            let middle = sample(at: (a.x + b.x) / 2)
            join(a, middle, halvings: halvings - 1)
            join(middle, b, halvings: halvings - 1)
        }

        mutating func lift() {
            if line.count > 1 { lines.append(line) }
            line = []
        }
    }
}
