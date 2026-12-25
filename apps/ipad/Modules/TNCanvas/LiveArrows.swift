import TNModel
import UIKit

/// Arrows drawn over the page while a hand is changing them: the ones on a
/// shape being dragged, and one being drawn. The page's own picture leaves
/// those out meanwhile, and has them again when the edit's picture lands.
///
/// Each is lines the system draws, so a step of a drag draws no picture. They
/// lie above the ink until then, which a thin line does not show.
@MainActor
final class LiveArrows {
    private let host: UIView
    private var arrows: [LayerID: Drawn] = [:]
    /// The side of a shape an end is on.
    private let port = CAShapeLayer()
    private var portAt: CGPoint?

    init(on host: UIView) { self.host = host }

    /// `layers` and nothing else, and a dot at the side an end has come to.
    /// Whether that is another than it was.
    @discardableResult
    func show(_ layers: [Layer], port: CGPoint?, appearance: PageAppearance, zoom: CGFloat) -> Bool {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        // A new arrow has another name at each step of its drag.
        let names = Set(layers.map(\.id))
        var spare = arrows.filter { !names.contains($0.key) }.map(\.value)
        arrows = arrows.filter { names.contains($0.key) }
        for layer in layers {
            guard let arrow = layer.arrow else { continue }
            let drawn = arrows[layer.id] ?? spare.popLast() ?? Drawn(on: host.layer)
            arrows[layer.id] = drawn
            drawn.show(arrow, appearance: appearance, scale: zoom * host.traitCollection.displayScale)
        }
        for drawn in spare { drawn.remove() }
        show(port, zoom: zoom)
        defer { portAt = port }
        return port != portAt
    }

    private func show(_ point: CGPoint?, zoom: CGFloat) {
        guard let point else { return port.removeFromSuperlayer() }
        let half = 7 / max(zoom, 0.01)
        port.path = CGPath(ellipseIn: CGRect(x: point.x - half, y: point.y - half, width: 2 * half, height: 2 * half), transform: nil)
        port.fillColor = host.tintColor.withAlphaComponent(0.35).cgColor
        if port.superlayer == nil { host.layer.addSublayer(port) }
    }

    func clear() {
        for drawn in arrows.values { drawn.remove() }
        arrows = [:]
        port.removeFromSuperlayer()
        portAt = nil
    }

    @MainActor
    private final class Drawn {
        private let line = CAShapeLayer(), heads = CAShapeLayer(), gap = CAShapeLayer(), words = CALayer()
        private var written: (text: TextLayer, scale: Double, appearance: PageAppearance)?

        init(on layer: CALayer) {
            for part in [line, heads, words] { layer.addSublayer(part) }
            line.fillColor = nil
            line.lineJoin = .round
            gap.fillRule = .evenOdd
        }

        func show(_ arrow: ArrowLayer, appearance: PageAppearance, scale: CGFloat) {
            let course = arrow.course, weight = ShapeLayer.weight * arrow.scale, color = appearance.draws(arrow.color).uiColor.cgColor
            line.contentsScale = scale
            heads.contentsScale = scale
            line.path = course.line
            line.strokeColor = color
            line.lineWidth = weight
            line.lineCap = arrow.line == .solid ? .butt : .round
            line.lineDashPattern = arrow.line == .solid ? nil : arrow.line.dashes(for: weight).map { NSNumber(value: Double($0)) }
            heads.path = course.heads
            heads.fillColor = color
            guard let text = arrow.text else {
                line.mask = nil
                words.contents = nil
                return
            }
            let toPage = arrow.wordsToPage(course.middle), room = ShapeDrawing.gap(for: text).applying(toPage)
            let path = CGMutablePath()
            path.addRect(course.line.boundingBoxOfPath.union(room).insetBy(dx: -20 * arrow.scale, dy: -20 * arrow.scale))
            path.addRect(room)
            gap.path = path
            line.mask = gap
            if written.map({ $0.text != text || $0.scale != arrow.scale || $0.appearance != appearance }) ?? true {
                words.contents = ShapeDrawing.picture(of: text, appearance: appearance, scale: scale * arrow.scale)
                written = (text, arrow.scale, appearance)
            }
            words.frame = text.rect.rect.applying(toPage)
        }

        func remove() { for part in [line, heads, words] { part.removeFromSuperlayer() } }
    }
}
