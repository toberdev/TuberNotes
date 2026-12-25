import TNCore
import TNModel
import UIKit

/// The zoom window itself: one panel of glass, its bar along the top and the
/// part of the page under it. What it shows and does is `CanvasZoomWindow`'s.
final class ZoomWindowView: UIView {
    enum Action { case left, right, down, follow, undo, widths, close }

    static let radius: CGFloat = 28
    private static let button = CGSize(width: 44, height: ZoomWindowPlace.bar)
    private static let side: CGFloat = 8, dividerRoom: CGFloat = 13, dividerHeight: CGFloat = 22

    private let shadow = CAShapeLayer()
    private let glass = UIVisualEffectView(effect: nil)
    private let bar = UIView()
    private let edge = UIView()
    private let hairline = UIView()
    private let divider = UIView()
    /// Where the page is shown, in the page's color until it has drawn.
    let content = UIView()
    let shade = ZoomShadeView()

    private(set) var buttons: [Action: BarButton] = [:]
    private let onAction: (Action) -> Void
    /// Whether a touch is a finger pressing, and not the hand that writes.
    var mayPress: (UITouch) -> Bool = { _ in true }

    private var theme: Theme
    private var hand = WritingHand.right
    private(set) var follows = true

    init(theme: Theme, onAction: @escaping (Action) -> Void) {
        self.theme = theme
        self.onAction = onAction
        super.init(frame: .zero)
        accessibilityIdentifier = "Zoom window"
        layer.addSublayer(shadow)
        glass.cornerConfiguration = .corners(radius: .fixed(Self.radius))
        addSubview(glass)
        for view in [hairline, bar] { glass.contentView.addSubview(view) }
        // Over the glass and not in it: nothing may tint the ink.
        content.clipsToBounds = true
        content.layer.cornerRadius = Self.radius
        content.layer.cornerCurve = .continuous
        content.layer.maskedCorners = [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        addSubview(content)
        bar.addSubview(divider)
        bar.maximumContentSizeCategory = .extraExtraExtraLarge
        edge.isUserInteractionEnabled = false
        edge.layer.cornerRadius = Self.radius
        edge.layer.cornerCurve = .continuous
        edge.layer.borderWidth = 1
        addSubview(edge)
        for (action, name, icon) in [
            (Action.left, "Move left", Icon.arrowLeft), (.right, "Move right", .arrowRight), (.down, "Next line", .arrowDown),
            (.undo, "Undo", .undo), (.widths, "Pen thickness", .widths), (.close, "Close zoom window", .close),
        ] { add(action, name: name, icon: icon) }
        add(.follow, name: "Moves along as you write", icon: nil)
        apply(theme)
        setFollows(true)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("ZoomWindowView is created in code only") }

    private func add(_ action: Action, name: String, icon: Icon?) {
        let button = BarButton(configuration: .plain())
        button.mayPress = { [weak self] in self?.mayPress($0) ?? true }
        button.accessibilityLabel = name
        button.icon = icon
        button.addAction(UIAction { [weak self] _ in MainActor.assumeIsolated { self?.onAction(action) } }, for: .primaryActionTriggered)
        buttons[action] = button
        bar.addSubview(button)
    }

    // MARK: What it says

    func setHand(_ hand: WritingHand) {
        guard hand != self.hand else { return }
        self.hand = hand
        setNeedsLayout()
    }

    func setEnabled(_ isEnabled: Bool, _ action: Action) {
        guard let button = buttons[action], button.isEnabled != isEnabled else { return }
        button.isEnabled = isEnabled
    }

    func setFollows(_ follows: Bool) {
        self.follows = follows
        guard let button = buttons[.follow] else { return }
        button.accessibilityTraits = follows ? [.button, .selected] : .button
        paintFollow(button)
        setNeedsLayout()
    }

    private func paintFollow(_ button: BarButton) {
        var configuration = UIButton.Configuration.plain()
        configuration.attributedTitle = AttributedString(follows ? "Moves along as you write" : "Stays in place", attributes: AttributeContainer([
            // macaron: one-off the canvas's bars are UIKit's, in the system's own sizes.
            .font: UIFont.preferredFont(forTextStyle: .subheadline, compatibleWith: bar.traitCollection),
            .foregroundColor: theme.ink.uiColor.withAlphaComponent(follows ? 0.75 : 0.6),
        ]))
        configuration.titleLineBreakMode = .byTruncatingTail
        configuration.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 8, bottom: 0, trailing: 8)
        button.configuration = configuration
    }

    func apply(_ theme: Theme) {
        self.theme = theme
        let dark = theme.invertsMix
        // The page may be light under a dark theme; the bar is the app's.
        bar.overrideUserInterfaceStyle = dark ? .dark : .light
        glass.overrideUserInterfaceStyle = dark ? .dark : .light
        let material = UIGlassEffect(style: .regular)
        material.tintColor = theme.chrome.uiColor.withAlphaComponent(0.80)
        glass.effect = material
        edge.layer.borderColor = theme.ink.uiColor.withAlphaComponent(dark ? 0.14 : 0.08).cgColor
        for line in [hairline, divider] { line.backgroundColor = theme.ink.uiColor.withAlphaComponent(line === divider ? 0.14 : 0.08) }
        for button in buttons.values { button.paint(theme) }
        if let follow = buttons[.follow] { paintFollow(follow) }
        shade.apply(theme)
        castShadow()
    }

    // MARK: Its layout

    override func layoutSubviews() {
        super.layoutSubviews()
        glass.frame = bounds
        edge.frame = bounds
        bar.frame = CGRect(x: 0, y: 0, width: bounds.width, height: ZoomWindowPlace.bar)
        hairline.frame = CGRect(x: 0, y: ZoomWindowPlace.bar - 1, width: bounds.width, height: 1)
        content.frame = CGRect(x: 0, y: ZoomWindowPlace.bar, width: bounds.width, height: max(0, bounds.height - ZoomWindowPlace.bar))
        layoutBar()
        castShadow()
    }

    /// The arrows on the side away from the hand that writes, where the
    /// other hand and the hand's way back from the line's end find them.
    private func layoutBar() {
        var x = Self.side
        func place(_ actions: [Action]) {
            for action in actions {
                buttons[action]?.frame = CGRect(origin: CGPoint(x: x, y: 0), size: Self.button)
                x += Self.button.width
            }
        }
        place([.left, .right, .down])
        divider.frame = CGRect(x: x + Self.dividerRoom / 2, y: (ZoomWindowPlace.bar - Self.dividerHeight) / 2, width: 1, height: Self.dividerHeight)
        let start = x + Self.dividerRoom
        let end = bounds.width - Self.side - 3 * Self.button.width
        x = end
        place([.undo, .widths, .close])
        if let follow = buttons[.follow] {
            let wanted = follow.sizeThatFits(CGSize(width: CGFloat.greatestFiniteMagnitude, height: ZoomWindowPlace.bar)).width.rounded(.up)
            follow.frame = CGRect(x: start, y: 0, width: min(wanted, max(0, end - start)), height: ZoomWindowPlace.bar)
            // A few letters of it say nothing.
            follow.isHidden = end - start < wanted
            divider.isHidden = follow.isHidden
        }
        guard hand == .left else { return }
        for view in bar.subviews { view.frame.origin.x = bounds.width - view.frame.maxX }
        // Turned over with the rest, the arrows would point the wrong ways
        // round.
        if let left = buttons[.left], let right = buttons[.right] { (left.frame, right.frame) = (right.frame, left.frame) }
    }

    /// Outside the panel alone, where it is not seen through the glass.
    private func castShadow() {
        guard !bounds.isEmpty else { return }
        let panel = UIBezierPath(roundedRect: bounds, cornerRadius: Self.radius)
        let around = UIBezierPath(rect: bounds.insetBy(dx: -60, dy: -60)), outside = CAShapeLayer()
        around.append(panel)
        outside.path = around.cgPath
        outside.fillRule = .evenOdd
        shadow.mask = outside
        shadow.shadowPath = panel.cgPath
        shadow.shadowOpacity = theme.invertsMix ? 0.45 : 0.14
        shadow.shadowRadius = 18
        shadow.shadowOffset = CGSize(width: 0, height: 8)
    }

    /// A button of the bar, its whole height to press.
    final class BarButton: UIButton {
        fileprivate var icon: Icon?
        fileprivate var mayPress: (UITouch) -> Bool = { _ in true }

        fileprivate func paint(_ theme: Theme) {
            guard let icon else { return }
            var configuration = UIButton.Configuration.plain()
            configuration.image = UIImage(icon: icon)
            configuration.contentInsets = .zero
            self.configuration = configuration
            configurationUpdateHandler = { button in
                let strength: CGFloat = button.isEnabled ? (button.isHighlighted ? 0.5 : 1) : 0.3
                button.configuration?.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(pointSize: 18, weight: .regular, scale: .medium)
                    .applying(UIImage.SymbolConfiguration(paletteColors: [
                        theme.ink.uiColor.withAlphaComponent(strength), theme.marker.uiColor.withAlphaComponent(strength * theme.marker.uiColor.cgColor.alpha),
                    ]))
            }
        }

        /// The side of the hand that writes on the page over the window
        /// rests here.
        override func beginTracking(_ touch: UITouch, with event: UIEvent?) -> Bool {
            mayPress(touch) && super.beginTracking(touch, with: event)
        }
    }
}

/// The end of the window, where writing makes it go on: a wash of the accent
/// with a dashed edge, and what it does, in words, at the foot.
final class ZoomShadeView: UIView {
    private let line = CAShapeLayer()
    private let label = UILabel()
    private var isRightToLeft = false

    init() {
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        line.fillColor = nil
        line.lineWidth = 1.5
        line.lineDashPattern = [6, 5]
        layer.addSublayer(line)
        label.text = "Jumps ahead when you write here"
        label.numberOfLines = 2
        label.adjustsFontForContentSizeCategory = true
        label.maximumContentSizeCategory = .extraExtraExtraLarge
        // macaron: one-off the canvas's words are UIKit's, in the system's own sizes.
        label.font = .preferredFont(forTextStyle: .footnote)
        addSubview(label)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("ZoomShadeView is created in code only") }

    func apply(_ theme: Theme) {
        backgroundColor = theme.accent.uiColor.withAlphaComponent(0.09)
        line.strokeColor = theme.accent.uiColor.withAlphaComponent(0.7).cgColor
        label.textColor = theme.accent.uiColor
    }

    func setDirection(isRightToLeft: Bool) {
        self.isRightToLeft = isRightToLeft
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let path = CGMutablePath(), x = isRightToLeft ? bounds.width - 0.75 : 0.75
        path.move(to: CGPoint(x: x, y: 0))
        path.addLine(to: CGPoint(x: x, y: bounds.height))
        line.path = path
        let room = max(0, bounds.width - 2 * 20), size = label.sizeThatFits(CGSize(width: room, height: bounds.height))
        label.frame = CGRect(x: 20, y: bounds.height - 18 - size.height, width: min(size.width, room), height: size.height)
        // Where there is no room to say it, the wash says it alone.
        label.isHidden = room < 100 || size.height > bounds.height * 0.35
    }
}
