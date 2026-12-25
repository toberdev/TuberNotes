import CoreGraphics
import Foundation
import TNCore

extension InkStroke {
    /// The shape this stroke was drawn as, for one round a box, an oval, a
    /// diamond, a triangle or a hexagon: where it is, in its color, with
    /// nothing in it. Nil for any other. `scale` is how much larger than its
    /// own points the shape is to be.
    package func asShape(scale: Double) -> Layer? {
        guard !pen.kind.isHighlighter, !isFill, mask.isEmpty, samples.count > 2 else { return nil }
        let affine = transform.affine, points = samples.map { $0.point.applying(affine) }
        let upright = points.reduce(CGRect.null) { $0.union(CGRect(origin: $1, size: .zero)) }
        guard min(upright.width, upright.height) >= ShapeLayer.sides.lowerBound * scale else { return nil }
        // In the page's own box, or in one as turned as the hand held it: a
        // square stood on its corner is a diamond.
        let box = Self.box(round: points, turned: Self.leastTurn(of: points)), oval = Self.box(round: points, turned: Self.longWay(of: points))
        let found = [ShapeForm.diamond, .triangle, .hexagon].map { ($0, CGAffineTransform(translationX: upright.minX, y: upright.minY), upright.size) }
            + [(ShapeForm.rectangle, box.toPage, box.size), (.oval, oval.toPage, oval.size)]
        let border = RGBA8(red: pen.color.red, green: pen.color.green, blue: pen.color.blue, alpha: 0xFF)
        for (form, toPage, size) in found where form.isTraced(by: points, size, toPage) {
            let own = CGSize(width: size.width / scale, height: size.height / scale)
            guard ShapeLayer.sides.contains(own.width), ShapeLayer.sides.contains(own.height) else { return nil }
            return Layer(
                id: LayerID(), transform: PageSpaceTransform(CGAffineTransform(scaleX: size.width, y: size.height).concatenating(toPage)),
                payload: .shape(ShapeLayer(width: own.width, height: own.height, form: form, fill: nil, border: border))
            )
        }
        return nil
    }

    private static func box(round points: [CGPoint], turned angle: Double) -> (toPage: CGAffineTransform, size: CGSize) {
        // Within three degrees of upright it was meant to be, as a frame that
        // is turned there is (`LayerSelectionView.settled`).
        let quarter = Double.pi / 2, near = remainder(angle, quarter), turn = CGAffineTransform(rotationAngle: abs(near) < 3 * .pi / 180 ? 0 : near), back = turn.inverted()
        let box = points.reduce(CGRect.null) { $0.union(CGRect(origin: $1.applying(back), size: .zero)) }
        return (CGAffineTransform(translationX: box.minX, y: box.minY).concatenating(turn), box.size)
    }

    /// How far the smallest box round `points` is turned.
    private static func leastTurn(of points: [CGPoint]) -> Double {
        (-90..<90).map { Double($0) * .pi / 360 }.min { a, b in
            let one = area(round: points, turned: a), other = area(round: points, turned: b)
            return one < other
        } ?? 0
    }

    private static func area(round points: [CGPoint], turned angle: Double) -> Double {
        let back = CGAffineTransform(rotationAngle: -angle)
        let box = points.reduce(CGRect.null) { $0.union(CGRect(origin: $1.applying(back), size: .zero)) }
        return box.width * box.height
    }

    /// Which way a line through `points` is longest, which for an oval's is
    /// told better by all of them than by the box they touch. Upright for one
    /// that is as long every way.
    private static func longWay(of points: [CGPoint]) -> Double {
        var sums = (weight: 0.0, x: 0.0, y: 0.0, xx: 0.0, yy: 0.0, xy: 0.0)
        for (a, b) in zip(points, points.dropFirst()) {
            let length = hypot(b.x - a.x, b.y - a.y), x = (a.x + b.x) / 2, y = (a.y + b.y) / 2
            sums = (sums.weight + length, sums.x + length * x, sums.y + length * y, sums.xx + length * x * x, sums.yy + length * y * y, sums.xy + length * x * y)
        }
        guard sums.weight > 0 else { return 0 }
        let x = sums.x / sums.weight, y = sums.y / sums.weight
        let (xx, yy, xy) = (sums.xx / sums.weight - x * x, sums.yy / sums.weight - y * y, sums.xy / sums.weight - x * y)
        guard hypot(xx - yy, 2 * xy) > 0.06 * (xx + yy) else { return 0 }
        return atan2(2 * xy, xx - yy) / 2
    }
}

private extension ShapeForm {
    /// Whether `points` go all the way round the outline of one `size` large,
    /// and nowhere else.
    func isTraced(by points: [CGPoint], _ size: CGSize, _ toPage: CGAffineTransform) -> Bool {
        let reach = max(min(size.width, size.height) * 0.06, 1.5), outline = outline(size, by: toPage)
        let near = outline.copy(strokingWithWidth: 2 * reach, lineCap: .round, lineJoin: .round, miterLimit: 1)
        guard points.allSatisfy({ near.contains($0) }) else { return false }
        let line = CGMutablePath()
        line.addLines(between: points)
        let drawn = line.copy(strokingWithWidth: 3 * reach, lineCap: .round, lineJoin: .round, miterLimit: 1)
        var isRound = ShapeSide.allCases.allSatisfy { drawn.contains(port($0, size).applying(toPage)) }
        outline.applyWithBlock { element in
            let count = switch element.pointee.type {
            case .moveToPoint, .addLineToPoint: 1
            case .addQuadCurveToPoint: 2
            case .addCurveToPoint: 3
            default: 0
            }
            if count > 0, !drawn.contains(element.pointee.points[count - 1]) { isRound = false }
        }
        return isRound
    }
}
