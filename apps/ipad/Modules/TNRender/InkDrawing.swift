import CoreGraphics
import Foundation
import TNModel

/// Ink drawn by Core Graphics, from the engine's shapes: what a thumbnail,
/// a flatten and an export show. The live canvas draws the same shapes with
/// Metal; both are the union of a disc at every curve point the engine
/// gives and the quad between neighbours, so they cannot disagree.
enum InkDrawing {
    /// The ink into a context already in page space, y down. Fills first,
    /// under the lines round them, then highlights, together, at the
    /// highlighter's opacity, and the other pens over them: so highlights do not darken where they cross, and never
    /// dim the writing they mark. Each in the colour the appearance draws
    /// its pen in. `lean` is for a file, which keeps every part of a path
    /// it is given (`InkStroke.leanOutlineParts`).
    static func draw(_ ink: Ink, appearance: PageAppearance, lean: Bool = false, in context: CGContext) {
        for stroke in ink.strokes where stroke.isFill && stroke.isVisible {
            fill(stroke, appearance: appearance, lean: lean, in: context)
        }
        let highlights = ink.strokes.filter { $0.pen.kind.isHighlighter && $0.isVisible }
        if !highlights.isEmpty {
            context.saveGState()
            context.setAlpha(PenKind.highlighterOpacity)
            context.beginTransparencyLayer(auxiliaryInfo: nil)
            for stroke in highlights { fill(stroke, appearance: appearance, lean: lean, in: context) }
            context.endTransparencyLayer()
            context.restoreGState()
        }
        for stroke in ink.strokes where !stroke.pen.kind.isHighlighter && !stroke.isFill && stroke.isVisible {
            fill(stroke, appearance: appearance, lean: lean, in: context)
        }
    }

    /// The ink alone, transparent elsewhere, `scale` pixels per page point:
    /// the raster a page's paper and layers are composed under.
    static func rasterize(_ ink: Ink, in rect: CGRect, scale: CGFloat, appearance: PageAppearance) -> CGImage? {
        let width = max(1, Int((rect.width * scale).rounded(.up)))
        let height = max(1, Int((rect.height * scale).rounded(.up)))
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                  data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                  space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              )
        else { return nil }
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: scale, y: -scale)
        context.translateBy(x: -rect.minX, y: -rect.minY)
        draw(ink, appearance: appearance, in: context)
        return context.makeImage()
    }

    private static func fill(_ stroke: InkStroke, appearance: PageAppearance, lean: Bool, in context: CGContext) {
        let color = appearance.draws(stroke.pen)
        context.setFillColor(Renderer.cgColor(color))
        for part in color.alpha < 255 ? [stroke.outline] : lean ? stroke.leanOutlineParts : stroke.outlineParts {
            context.addPath(part)
            // Winding, not even-odd: every disc and quad is wound the same
            // way, so where they overlap they add up and the union fills.
            context.fillPath(using: .winding)
        }
    }

}
