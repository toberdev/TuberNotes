import TNModel
import UIKit

/// How far a board is zoomed, in the bottom-left corner of the canvas: the
/// percentage, live through a pinch, which a tap takes back to 100%, and Fit,
/// which shows all the ink. The canvas's own and not the editor's, because a
/// zoom is the canvas's and moves every frame (`Docs/Contract.md`, *A board
/// is panned and zoomed freely, one at a time*).
final class ZoomPill: UIView {
    enum Action {
        case actualSize, fit
    }

    /// The editor's capsules' own measures, which it lines up with.
    private static let height: CGFloat = 40
    private static let inset: CGFloat = 4
    private static let dividerHeight: CGFloat = 18
    /// Wide enough for 1,000%, so the pill keeps its width through a pinch.
    private static let percentWidth: CGFloat = 60
    private static let fitWidth: CGFloat = 44
    /// From the edge of the screen, as every capsule is.
    static let margin: CGFloat = 16
    static let size = CGSize(width: percentWidth + 1 + fitWidth + 2 * inset, height: height)

    private let shadow = CAShapeLayer()
    private let glass = UIVisualEffectView(effect: nil)
    private let edge = UIView()
    private let divider = UIView()
    let percent = UIButton(configuration: .plain())
    let fit = UIButton(configuration: .plain())
    private var theme: Theme
    private var shown: Int?

    init(theme: Theme, onAction: @escaping @MainActor (Action) -> Void) {
        self.theme = theme
        super.init(frame: CGRect(origin: .zero, size: Self.size))
        layer.addSublayer(shadow)
        glass.cornerConfiguration = .capsule()
        glass.frame = bounds
        addSubview(glass)
        divider.frame = CGRect(
            x: Self.inset + Self.percentWidth, y: (Self.height - Self.dividerHeight) / 2, width: 1, height: Self.dividerHeight
        )
        percent.frame = CGRect(x: Self.inset, y: 0, width: Self.percentWidth, height: Self.height)
        fit.frame = CGRect(x: divider.frame.maxX, y: 0, width: Self.fitWidth, height: Self.height)
        for view in [divider, percent, fit] { glass.contentView.addSubview(view) }
        edge.isUserInteractionEnabled = false
        edge.frame = bounds
        edge.layer.cornerCurve = .continuous
        edge.layer.cornerRadius = Self.height / 2
        edge.layer.borderWidth = 1
        addSubview(edge)
        percent.addAction(UIAction { _ in MainActor.assumeIsolated { onAction(.actualSize) } }, for: .primaryActionTriggered)
        fit.addAction(UIAction { _ in MainActor.assumeIsolated { onAction(.fit) } }, for: .primaryActionTriggered)
        percent.accessibilityLabel = "Zoom to 100%"
        fit.accessibilityLabel = "Fit"
        apply(theme)
        show(zoom: 1)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("ZoomPill is created in code only") }

    /// On every step of a pinch, so nothing happens until the percentage is
    /// another one.
    func show(zoom: CGFloat) {
        let next = Int((zoom * 100).rounded())
        guard next != shown else { return }
        shown = next
        percent.configuration?.attributedTitle = title("\(next)%")
        percent.accessibilityValue = "\(next)%"
    }

    func apply(_ theme: Theme) {
        self.theme = theme
        let dark = theme.invertsMix
        let material = UIGlassEffect(style: .regular)
        material.tintColor = theme.chrome.uiColor.withAlphaComponent(0.80)
        glass.effect = material
        edge.layer.borderColor = theme.ink.uiColor.withAlphaComponent(dark ? 0.14 : 0.08).cgColor
        divider.backgroundColor = theme.ink.uiColor.withAlphaComponent(0.14)
        for button in [percent, fit] { button.configuration?.contentInsets = .zero }
        percent.configuration?.attributedTitle = shown.map { title("\($0)%") }
        fit.configuration?.attributedTitle = title("Fit")
        castShadow(dark: dark)
    }

    /// Outside the capsule alone, where it is not seen through the glass.
    private func castShadow(dark: Bool) {
        let capsule = UIBezierPath(roundedRect: bounds, cornerRadius: Self.height / 2)
        let outside = CAShapeLayer(), around = UIBezierPath(rect: bounds.insetBy(dx: -40, dy: -40))
        around.append(capsule)
        outside.path = around.cgPath
        outside.fillRule = .evenOdd
        shadow.mask = outside
        shadow.shadowPath = capsule.cgPath
        shadow.shadowOpacity = dark ? 0.40 : 0.12
        shadow.shadowRadius = 9
        shadow.shadowOffset = CGSize(width: 0, height: 5)
    }

    private func title(_ text: String) -> AttributedString {
        AttributedString(text, attributes: AttributeContainer([
            .font: UIFont.monospacedDigitSystemFont(ofSize: 13, weight: .medium), .foregroundColor: theme.ink.uiColor,
        ]))
    }

    /// A finger's 44 points, past the 40 the capsule is.
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        bounds.insetBy(dx: 0, dy: -2).contains(point)
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard self.point(inside: point, with: event), isUserInteractionEnabled, alpha > 0.01 else { return nil }
        return point.x < divider.frame.midX ? percent : fit
    }
}
