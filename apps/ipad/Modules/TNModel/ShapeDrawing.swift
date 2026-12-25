import CoreGraphics
import Foundation
import TNCore

/// A shape or an arrow on the page: the renderer's picture of one, and the
/// canvas's while a hand is pulling it.
package enum ShapeDrawing {
    package static func draw(_ layer: Layer, appearance: PageAppearance, in context: CGContext) {
        context.saveGState()
        defer { context.restoreGState() }
        if let shape = layer.shape { draw(shape, by: layer.shapeToPage, appearance, context) }
        if let arrow = layer.arrow { draw(arrow, appearance, context) }
    }

    /// The most a picture drawn at every step of a pull may be across.
    private static let mostPixels = 1800.0

    /// One by itself on nothing, at `scale` pixels a point, and where on the
    /// page that is.
    package static func picture(of layer: Layer, appearance: PageAppearance, scale: Double) -> (image: CGImage, rect: PageRect)? {
        let room = ShapeLayer.weight * (layer.arrow?.scale ?? layer.shapeScale)
        let reach = CGRect(x: 0, y: 0, width: 1, height: 1).applying(layer.placement.affine).insetBy(dx: -room, dy: -room)
        let scale = min(scale, mostPixels / max(reach.width, reach.height))
        let width = Int((reach.width * scale).rounded(.up)), height = Int((reach.height * scale).rounded(.up))
        guard width > 0, height > 0, let context = bitmap(width, height) else { return nil }
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: scale, y: -scale)
        context.translateBy(x: -reach.minX, y: -reach.minY)
        draw(layer, appearance: appearance, in: context)
        return context.makeImage().map { ($0, PageRect(x: reach.minX, y: reach.minY, width: Double(width) / scale, height: Double(height) / scale)) }
    }

    /// An arrow's words alone, in a picture of their rect.
    package static func picture(of text: TextLayer, appearance: PageAppearance, scale: Double) -> CGImage? {
        let rect = text.rect.rect, width = Int((rect.width * scale).rounded(.up)), height = Int((rect.height * scale).rounded(.up))
        guard width > 0, height > 0, let context = bitmap(width, height) else { return nil }
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: CGFloat(width) / rect.width, y: -CGFloat(height) / rect.height)
        context.translateBy(x: -rect.minX, y: -rect.minY)
        TextTypesetting.draw(text, appearance: appearance, in: context)
        return context.makeImage()
    }

    /// What the line of an arrow is broken by for its words, in its points.
    package static func gap(for text: TextLayer) -> CGRect { text.rect.rect.insetBy(dx: -4, dy: -1) }

    private static func bitmap(_ width: Int, _ height: Int) -> CGContext? {
        CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )
    }

    /// The border lies on the outline, half of it to each side.
    private static func draw(_ shape: ShapeLayer, by toPage: CGAffineTransform, _ appearance: PageAppearance, _ context: CGContext) {
        context.concatenate(toPage)
        let outline = shape.form.outline(CGSize(width: shape.width, height: shape.height))
        if let fill = shape.fill {
            context.addPath(outline)
            context.setFillColor(cgColor(appearance.draws(fill: fill)))
            context.fillPath()
        }
        context.addPath(outline)
        stroke(shape.border, shape.line, weight: ShapeLayer.weight, appearance, context)
        if let text = shape.text { TextTypesetting.draw(text, appearance: appearance, in: context) }
    }

    private static func draw(_ arrow: ArrowLayer, _ appearance: PageAppearance, _ context: CGContext) {
        let course = arrow.course, toPage = arrow.wordsToPage(course.middle)
        context.saveGState()
        if let text = arrow.text {
            // The line is broken round its words, so they are read on any
            // paper and over anything.
            let gap = gap(for: text).applying(toPage)
            context.addRect(course.line.boundingBoxOfPath.union(gap).insetBy(dx: -20 * arrow.scale, dy: -20 * arrow.scale))
            context.addRect(gap)
            context.clip(using: .evenOdd)
        }
        context.addPath(course.line)
        stroke(arrow.color, arrow.line, weight: ShapeLayer.weight * arrow.scale, appearance, context)
        context.addPath(course.heads)
        context.setFillColor(color(arrow.color, appearance))
        context.fillPath()
        context.restoreGState()
        guard let text = arrow.text else { return }
        context.concatenate(toPage)
        TextTypesetting.draw(text, appearance: appearance, in: context)
    }

    private static func stroke(_ line: RGBA8, _ look: LineLook, weight: Double, _ appearance: PageAppearance, _ context: CGContext) {
        context.setStrokeColor(color(line, appearance))
        context.setLineWidth(weight)
        context.setLineJoin(.round)
        context.setLineCap(look == .solid ? .butt : .round)
        let dashes = look.dashes(for: weight)
        context.setLineDash(phase: 0, lengths: dashes)
        context.strokePath()
        context.setLineDash(phase: 0, lengths: [])
    }

    private static func color(_ color: RGBA8, _ appearance: PageAppearance) -> CGColor { cgColor(appearance.draws(color)) }

    private static func cgColor(_ shown: RGBA8) -> CGColor {
        CGColor(srgbRed: CGFloat(shown.red) / 255, green: CGFloat(shown.green) / 255, blue: CGFloat(shown.blue) / 255, alpha: CGFloat(shown.alpha) / 255)
    }
}
