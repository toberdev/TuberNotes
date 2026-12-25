import TNModel
import UIKit

/// The frame on the page round the part the zoom window shows: a line in the
/// accent over the faintest wash of it, and a mark at the corner it is sized
/// by. It lies in the page's own points and keeps its line one weight on the
/// glass. It takes no touch of its own, so the Pencil writes through it;
/// `CanvasZoomWindow` gives it the fingers that land on it.
final class ZoomFrameView: UIView {
    private let grip = CAShapeLayer()
    private var zoom: CGFloat = 1
    private var isRightToLeft = false

    private static let line: CGFloat = 1.5
    private static let radius: CGFloat = 6
    /// The mark at the corner: an arc round it, a little way off.
    private static let gripGap: CGFloat = 4, gripReach: CGFloat = 9, gripLine: CGFloat = 3
    /// How far round the corner a finger takes hold of it, on the glass.
    static let gripTouch: CGFloat = 24

    init(theme: Theme) {
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        layer.cornerCurve = .continuous
        grip.fillColor = nil
        grip.lineCap = .round
        grip.actions = ["path": NSNull(), "lineWidth": NSNull(), "position": NSNull(), "bounds": NSNull()]
        layer.addSublayer(grip)
        apply(theme)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("ZoomFrameView is created in code only") }

    func apply(_ theme: Theme) {
        layer.borderColor = theme.accent.uiColor.cgColor
        backgroundColor = theme.accent.uiColor.withAlphaComponent(0.06)
        grip.strokeColor = theme.accent.uiColor.cgColor
    }

    func setDirection(isRightToLeft: Bool) {
        guard isRightToLeft != self.isRightToLeft else { return }
        self.isRightToLeft = isRightToLeft
        draw()
    }

    /// Screen points per page point round it.
    func setZoom(_ zoom: CGFloat) {
        guard zoom > 0, zoom != self.zoom else { return }
        self.zoom = zoom
        draw()
    }

    /// On every frame of a slide.
    func place(_ rect: CGRect) {
        guard rect != frame else { return }
        frame = rect
        draw()
    }

    private func draw() {
        layer.borderWidth = Self.line / zoom
        layer.cornerRadius = Self.radius / zoom
        let out = Self.gripGap / zoom, reach = Self.gripReach / zoom, round = (Self.radius + Self.gripGap) / zoom
        // Drawn for the bottom right corner, and turned over for the left.
        let path = CGMutablePath()
        path.move(to: CGPoint(x: out, y: -reach))
        path.addArc(tangent1End: CGPoint(x: out, y: out), tangent2End: CGPoint(x: -reach, y: out), radius: round)
        path.addLine(to: CGPoint(x: -reach, y: out))
        var over = CGAffineTransform(a: isRightToLeft ? -1 : 1, b: 0, c: 0, d: 1, tx: isRightToLeft ? 0 : bounds.width, ty: bounds.height)
        grip.path = path.copy(using: &over)
        grip.lineWidth = Self.gripLine / zoom
        grip.contentsScale = max(traitCollection.displayScale, 1) * max(zoom, 1)
    }

    enum Part { case middle, corner }

    /// What of the frame a finger at `point`, in page points, is on. A frame
    /// lower than a fingertip takes the finger past its edges.
    func part(at point: CGPoint) -> Part? {
        let corner = CGPoint(x: isRightToLeft ? frame.minX : frame.maxX, y: frame.maxY)
        if abs(point.x - corner.x) * zoom <= Self.gripTouch, abs(point.y - corner.y) * zoom <= Self.gripTouch { return .corner }
        let short = max(0, 44 / zoom - frame.height) / 2
        return frame.insetBy(dx: 0, dy: -short).contains(point) ? .middle : nil
    }
}
