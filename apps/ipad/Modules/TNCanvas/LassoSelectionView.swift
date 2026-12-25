import TNCore
import TNModel
import UIKit

/// The retained region of a lasso: the loop or rectangle the lasso drew,
/// in the accent's dashes on the page. A tap opens its toolbar and a drag
/// reports where the selected content should move.
final class LassoSelectionView: UIView {
    /// The strokes the frame is around.
    private(set) var strokes: Set<StrokeID>
    private(set) var layers: [LayerID]
    let fromCircle: Bool
    var selection: CanvasSelection { .region(strokes, layers) }
    var isEmpty: Bool { strokes.isEmpty && layers.isEmpty }
    /// There is something in the region the lasso leaves where it is, a PDF
    /// page's print or a locked layer, which can be asked about.
    var isOverPicture = false
    /// Whether the toolbar comes up at the lift, with no tap.
    var comesUp: Bool { !isEmpty || isOverPicture }

    func adoptStrokes(_ strokes: Set<StrokeID>) {
        self.strokes = strokes
        panRecognizer.isEnabled = !isEmpty
    }

    func retain(strokes: Set<StrokeID>) {
        adoptStrokes(self.strokes.intersection(strokes))
    }

    func retain(layers: Set<LayerID>) {
        self.layers.removeAll { !layers.contains($0) }
        panRecognizer.isEnabled = !isEmpty
    }
    let panRecognizer = UIPanGestureRecognizer()
    let tapRecognizer = UITapGestureRecognizer()

    /// The drag moved the frame this far on the page; called on every step.
    var onDragged: (@MainActor (CGVector) -> Void)?
    /// The drag ended this far from where it began, in page points.
    var onDragEnded: (@MainActor (CGVector) -> Void)?
    /// How much of a drag this far the page lets it go.
    var limit: (@MainActor (CGVector) -> CGVector)?
    /// Move up, down, left or right, from VoiceOver.
    var onNudged: (@MainActor (CGVector) -> Void)?
    var onDeleteRequested: (@MainActor () -> Void)?
    /// Ask, chosen from the menu: a question about what the frame is around.
    var onAskRequested: (@MainActor () -> Void)?

    private(set) var theme: Theme
    private let box = CAShapeLayer()
    private var light: LassoLight?
    private var zoom: CGFloat = 1
    /// The loop the selection is drawn as, in the view's own points, or nil
    /// for the box.
    private let outline: CGPath?
    var onMenuRequested: (@MainActor () -> Void)?
    private var dragStart: CGPoint?
    private var dragged = CGVector.zero

    /// Around the strokes' ink, this far out, on the page.
    static let margin: CGFloat = 6
    private static let lineWidth: CGFloat = 1.5
    private static let dashPattern: [NSNumber] = [6, 4]
    private static let fillAlpha: CGFloat = 0.05

    /// `outline` is the lasso boundary in page points. The editor's Ask
    /// preview can also supply a region from the bounds of its ink.
    init(strokes: Set<StrokeID>, layers: [LayerID], around bounds: CGRect, outline: CGPath?, theme: Theme, fromCircle: Bool) {
        TNPrecondition.require(!bounds.isNull, "a lasso with no bounds")
        self.strokes = strokes
        self.layers = layers
        self.fromCircle = fromCircle
        self.theme = theme
        let frame = bounds.insetBy(dx: -Self.margin, dy: -Self.margin)
        var toView = CGAffineTransform(translationX: -frame.minX, y: -frame.minY)
        self.outline = outline.flatMap { $0.copy(using: &toView) }
        super.init(frame: frame)
        isOpaque = false
        backgroundColor = .clear
        box.lineCap = .round
        box.lineJoin = .round
        box.lineWidth = Self.lineWidth
        box.lineDashPattern = Self.dashPattern
        box.actions = ["path": NSNull(), "bounds": NSNull(), "position": NSNull(), "lineWidth": NSNull()]
        layer.addSublayer(box)
        applyTheme()
        panRecognizer.addTarget(self, action: #selector(handlePan(_:)))
        addGestureRecognizer(panRecognizer)
        tapRecognizer.addTarget(self, action: #selector(handleTap(_:)))
        addGestureRecognizer(tapRecognizer)
        panRecognizer.isEnabled = !isEmpty
        isAccessibilityElement = true
        accessibilityLabel = "Lasso selection"
        accessibilityTraits = .button
        accessibilityCustomActions = Nudge.actions { [weak self] in self?.onNudged?($0) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("LassoSelectionView is created in code only")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        drawBox()
    }

    /// The line keeps its width on the glass at every zoom: the view is in
    /// page points under the page's zoom.
    func setZoom(_ zoom: CGFloat) {
        self.zoom = max(zoom, 0.01)
        box.lineWidth = Self.lineWidth / self.zoom
        dashBox()
        drawBox()
    }

    private func dashBox() {
        // With less motion, a whole line says it is being worked on.
        box.lineDashPattern = isWorking && UIAccessibility.isReduceMotionEnabled ? nil : Self.dashPattern.map { NSNumber(value: $0.doubleValue / Double(zoom)) }
    }

    /// A question about what the lasso is round is being worked on: a light
    /// travels round it, over its own line gone faint.
    var isWorking = false {
        didSet {
            guard isWorking != oldValue else { return }
            accessibilityValue = isWorking ? "Ask is working on it" : nil
            dashBox()
            let old = light
            light = nil
            if isWorking, !UIAccessibility.isReduceMotionEnabled {
                let next = LassoLight(theme: theme)
                layer.addSublayer(next)
                light = next
                drawBox()
                let fade = CABasicAnimation(keyPath: "opacity")
                fade.fromValue = 0
                fade.duration = Motion.fadeIn
                next.add(fade, forKey: "comes")
            }
            // Layers of no view's: a view's animation does nothing for them.
            CATransaction.begin()
            CATransaction.setAnimationDuration(isWorking ? Motion.fadeIn : Motion.fadeOut)
            CATransaction.setCompletionBlock { old?.removeFromSuperlayer() }
            old?.opacity = 0
            box.opacity = light == nil ? 1 : 0.35
            CATransaction.commit()
        }
    }

    private func drawBox() {
        box.frame = bounds
        if let outline {
            box.path = outline
        } else {
            box.path = UIBezierPath(roundedRect: bounds.insetBy(dx: box.lineWidth / 2, dy: box.lineWidth / 2), cornerRadius: 4).cgPath
        }
        if let light, let path = box.path {
            light.frame = bounds
            light.contentsScale = layer.contentsScale
            light.lay(along: path, zoom: zoom)
        }
    }

    /// The loop on the page, where the frame is now, or nil for a box.
    var outlineOnPage: CGPath? {
        var toPage = CGAffineTransform(translationX: frame.minX, y: frame.minY)
        return outline.flatMap { $0.copy(using: &toPage) }
    }

    var regionOnPage: CGRect { outlineOnPage?.boundingBoxOfPath ?? frame }

    /// What the frame was put around, without the margin a box adds: the
    /// bounds another frame like this one is made from.
    var boundsOnPage: CGRect {
        outlineOnPage?.boundingBoxOfPath ?? frame.insetBy(dx: Self.margin, dy: Self.margin)
    }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        guard bounds.contains(point), let outline else { return super.point(inside: point, with: event) }
        return outline.contains(point, using: .winding) ||
            outline.copy(strokingWithWidth: 2 * Self.margin, lineCap: .round, lineJoin: .round, miterLimit: 1).contains(point)
    }

    func shift(by amount: CGVector) {
        center = CGPoint(x: center.x + amount.dx, y: center.y + amount.dy)
    }

    /// Fade in the fill at the lift.
    func appear() {
        alpha = 0
        CanvasMotion.fade(over: Motion.fadeIn) { self.alpha = 1 }
    }

    func apply(_ theme: Theme) {
        self.theme = theme
        applyTheme()
    }

    private func applyTheme() {
        let accent = theme.accent.uiColor
        box.fillColor = accent.withAlphaComponent(Self.fillAlpha).cgColor
        box.strokeColor = accent.cgColor
        light?.apply(theme)
    }

    // MARK: - Drag

    @objc private func handlePan(_ recognizer: UIPanGestureRecognizer) {
        guard let page = superview else { return }
        switch recognizer.state {
        case .began:
            dragStart = center
            dragged = .zero
        case .changed:
            guard let start = dragStart else { return }
            let t = recognizer.translation(in: page)
            drag(by: CGVector(dx: t.x, dy: t.y), from: start)
        case .ended:
            guard dragStart != nil else { return }
            dragStart = nil
            onDragEnded?(dragged)
        case .cancelled, .failed:
            // The system took the touch, which is nobody letting go.
            guard let start = dragStart else { return }
            drag(by: .zero, from: start)
            dragStart = nil
            onDragEnded?(dragged)
        default:
            break
        }
    }

    private func drag(by shift: CGVector, from start: CGPoint) {
        dragged = limit?(shift) ?? shift
        center = CGPoint(x: start.x + dragged.dx, y: start.y + dragged.dy)
        onDragged?(dragged)
    }

    /// Whether a drag is in flight.
    var isDragging: Bool { dragStart != nil }

    // MARK: - Menu

    @objc private func handleTap(_ recognizer: UITapGestureRecognizer) {
        guard recognizer.state == .ended else { return }
        onMenuRequested?()
    }

    override func accessibilityActivate() -> Bool {
        guard let onMenuRequested else { return false }
        onMenuRequested()
        return true
    }

    /// The menu's actions, and what a test drives.
    func deleteRequested() {
        onDeleteRequested?()
    }

    func askRequested() {
        onAskRequested?()
    }

}
