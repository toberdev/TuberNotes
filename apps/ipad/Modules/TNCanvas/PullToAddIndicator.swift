import TNModel
import UIKit

/// What a pull past either end says it will do, in the ground the pull
/// uncovers: a ring that fills with the pull, an arrow and "Pull to add
/// page", and once letting go would add a page, the ring filled in the
/// accent and "Release to add page".
///
/// It holds nothing but how it looks. The runtime tells it the pull on
/// every frame of a drag past an end, from the scroll position, and it
/// reports nothing: the release is the runtime's boundary report, as it
/// was before the indicator existed.
final class PullToAddIndicator: UIView {
    /// How far the pull has gone toward the release, from nothing to there.
    private(set) var progress: CGFloat = 0
    /// Whether letting go now adds a page.
    private(set) var isArmed = false
    private var way: (direction: PageScrolling.Direction, end: NotebookEnd)?

    private let badge = UIView()
    private let track = CAShapeLayer()
    private let ring = CAShapeLayer()
    private let glyph = UIImageView()
    private let arrow = UIImageView()
    private let label = UILabel()
    private var theme: Theme

    /// The badge's diameter, and the label's widest line.
    static let diameter: CGFloat = 44
    static let width: CGFloat = 104
    private static let ringWidth: CGFloat = 2.5
    private static let gap: CGFloat = 6

    static let pullText = "Pull to add page"
    static let releaseText = "Release to add page"

    init(theme: Theme) {
        self.theme = theme
        super.init(frame: CGRect(x: 0, y: 0, width: Self.width, height: Self.diameter + Self.gap + 34))
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        alpha = 0

        badge.frame = CGRect(x: (Self.width - Self.diameter) / 2, y: 0, width: Self.diameter, height: Self.diameter)
        badge.layer.cornerRadius = Self.diameter / 2
        addSubview(badge)

        let circle = UIBezierPath(
            arcCenter: CGPoint(x: Self.diameter / 2, y: Self.diameter / 2),
            radius: (Self.diameter - Self.ringWidth) / 2,
            startAngle: -.pi / 2,
            endAngle: 3 * .pi / 2,
            clockwise: true
        ).cgPath
        for shape in [track, ring] {
            shape.path = circle
            shape.fillColor = nil
            shape.lineWidth = Self.ringWidth
            shape.lineCap = .round
            shape.actions = ["strokeEnd": NSNull(), "strokeColor": NSNull()]
            badge.layer.addSublayer(shape)
        }
        ring.strokeEnd = 0

        // macaron: one-off the type scale is the app's, and TNCanvas cannot import the app.
        glyph.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 17, weight: .regular)
        glyph.image = UIImage(icon: .addPage)
        glyph.contentMode = .center
        glyph.frame = badge.bounds
        badge.addSubview(glyph)

        // macaron: one-off the type scale is the app's, and TNCanvas cannot import the app.
        arrow.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
        arrow.contentMode = .center
        arrow.frame = CGRect(x: 0, y: badge.frame.midY - 10, width: 20, height: 20)
        setWay(.horizontal, past: .end)
        addSubview(arrow)

        // macaron: one-off the type scale is the app's, and TNCanvas cannot import the app.
        label.font = .preferredFont(forTextStyle: .footnote)
        label.adjustsFontForContentSizeCategory = false
        label.textAlignment = .center
        label.numberOfLines = 2
        label.frame = CGRect(x: 0, y: Self.diameter + Self.gap, width: Self.width, height: 34)
        addSubview(label)

        apply(theme)
        show(progress: 0, armed: false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("PullToAddIndicator is created in code only")
    }

    func apply(_ theme: Theme) {
        self.theme = theme
        paint()
    }

    /// The arrow points the way the pull goes, on the side of the ring it
    /// goes to: past the end, back across the pages or up them; past the
    /// start, the other way.
    func setWay(_ direction: PageScrolling.Direction, past end: NotebookEnd) {
        guard way?.direction != direction || way?.end != end else { return }
        way = (direction, end)
        let symbol: Icon = switch (direction, end) {
        case (.vertical, .end): .arrowUp
        case (.vertical, .start): .arrowDown
        case (.horizontal, .end): .arrowLeft
        case (.horizontal, .start): .arrowRight
        }
        arrow.image = UIImage(icon: symbol)
        let isAfter = direction == .horizontal && end == .start
        arrow.frame.origin.x = isAfter ? badge.frame.maxX + 2 : badge.frame.minX - 22
    }

    /// The pull as it stands: grown and drawn in with it, and turned to its
    /// release once letting go would add a page. Per frame, during a drag
    /// past an end, and nothing else.
    func show(progress: CGFloat, armed: Bool) {
        let progress = min(max(progress, 0), 1)
        let changed = armed != isArmed
        self.progress = progress
        self.isArmed = armed
        ring.strokeEnd = armed ? 1 : progress
        alpha = min(1, progress * 1.6)
        let scale = 0.6 + 0.4 * progress
        transform = CGAffineTransform(scaleX: scale, y: scale)
        if changed || label.text == nil { paint() }
    }

    private func paint() {
        let accent = theme.accent.uiColor
        let words = theme.ink.uiColor.withAlphaComponent(theme.invertsMix ? 0.70 : 0.62)
        track.strokeColor = theme.ink.uiColor.withAlphaComponent(theme.invertsMix ? 0.18 : 0.12).cgColor
        ring.strokeColor = accent.cgColor
        badge.backgroundColor = isArmed ? accent : theme.chrome.uiColor
        glyph.tintColor = isArmed ? theme.label(onAccent: ()) : words
        arrow.tintColor = accent
        arrow.isHidden = isArmed
        label.textColor = isArmed ? accent : words
        label.text = isArmed ? Self.releaseText : Self.pullText
    }
}

private extension Theme {
    /// The glyph on the filled badge: whichever of the paper and the ink
    /// reads on the accent.
    func label(onAccent _: Void) -> UIColor {
        (Theme.contrast(accent, paper) >= Theme.contrast(accent, ink) ? paper : ink).uiColor
    }
}
