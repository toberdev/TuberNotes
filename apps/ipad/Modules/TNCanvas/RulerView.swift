import TNCore
import TNModel
import UIKit

/// The ruler, drawn: a strip of the theme's own tint you can see the page
/// through, its marks along one edge, and its angle in a pill in the middle.
///
/// Not Liquid Glass: glass bends what is under it at its edge, which is where
/// a ruler is read. It takes no touch of its own, so the Pencil goes through
/// it to the page; `CanvasRuler` gives it the fingers that land on it.
final class RulerView: UIView {
    private let shadow = CAShapeLayer()
    private let strip = UIView()
    private let ticks = CAShapeLayer()
    private var numbers: [UILabel] = []
    private let pill = UIView()
    private let angle = UILabel()

    private var theme: Theme
    private var marks: RulerMarks?
    private var degrees: Int?
    private var isUpsideDown = false

    static let pillSize = CGSize(width: 74, height: 36)

    var turnTo: (Int) -> Void = { _ in }
    var putAway: () -> Void = {}

    init(theme: Theme) {
        self.theme = theme
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        layer.addSublayer(shadow)
        strip.layer.cornerRadius = Ruler.radius
        strip.layer.cornerCurve = .continuous
        strip.layer.borderWidth = 1
        strip.clipsToBounds = true
        addSubview(strip)
        ticks.fillColor = nil
        ticks.lineWidth = 1
        ticks.actions = ["path": NSNull()]
        strip.layer.addSublayer(ticks)
        pill.layer.cornerRadius = Self.pillSize.height / 2
        pill.layer.cornerCurve = .continuous
        pill.layer.borderWidth = 1
        pill.bounds.size = Self.pillSize
        angle.textAlignment = .center
        angle.frame = pill.bounds
        angle.font = .monospacedDigitSystemFont(ofSize: 17, weight: .medium)
        pill.addSubview(angle)
        addSubview(pill)
        isAccessibilityElement = true
        accessibilityLabel = "Ruler"
        accessibilityTraits = .adjustable
        accessibilityCustomActions = [
            UIAccessibilityCustomAction(name: "Put away ruler") { [weak self] _ in
                self?.putAway()
                return true
            },
        ]
        apply(theme)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("RulerView is created in code only") }

    override func accessibilityIncrement() { turnTo(((degrees ?? 0) + 1) % 180) }
    override func accessibilityDecrement() { turnTo(((degrees ?? 0) + 179) % 180) }

    /// Where it lies and how far it is turned. Whatever is animating when this
    /// is called, it goes with.
    func place(_ ruler: Ruler) {
        let size = CGSize(width: ruler.length, height: Ruler.thickness)
        if bounds.size != size {
            bounds.size = size
            strip.frame = bounds
            ticks.frame = bounds
            // Under the numbers, which are as deep as the longest mark.
            pill.center = CGPoint(x: bounds.midX, y: bounds.maxY - Self.pillSize.height / 2 - 6)
            castShadow()
            marks = nil
        }
        center = ruler.middle
        transform = CGAffineTransform(rotationAngle: ruler.turn)
        if ruler.degrees != degrees {
            degrees = ruler.degrees
            angle.text = "\(ruler.degrees)°"
            accessibilityValue = "\(ruler.degrees) degrees"
        }
        if ruler.readsUpsideDown != isUpsideDown {
            isUpsideDown = ruler.readsUpsideDown
            UIView.performWithoutAnimation { turnNumbers() }
        }
    }

    /// Its angle in the accent while it is held at a stop.
    func showStop(_ isAtStop: Bool) {
        angle.textColor = (isAtStop ? theme.accent : theme.ink).uiColor
    }

    /// The middle of the pill, in the view the ruler is in.
    var pillFrame: CGRect {
        let reach = max(0, 44 - Self.pillSize.height) / 2
        return pill.frame.insetBy(dx: -reach, dy: -reach)
    }

    func show(_ next: RulerMarks) {
        guard next != marks else { return }
        marks = next
        let path = CGMutablePath()
        var used = 0
        for mark in next.marks {
            path.move(to: CGPoint(x: mark.at, y: 0))
            path.addLine(to: CGPoint(x: mark.at, y: mark.length))
            guard let said = mark.number else { continue }
            let label = number(used)
            used += 1
            label.text = "\(said)"
            label.sizeToFit()
            label.bounds.size.width += 4
            label.center = CGPoint(x: mark.at, y: mark.length + 11)
        }
        ticks.path = path
        for (index, label) in numbers.enumerated() { label.isHidden = index >= used }
    }

    private func number(_ index: Int) -> UILabel {
        if index < numbers.count { return numbers[index] }
        let label = UILabel()
        label.font = .monospacedDigitSystemFont(ofSize: 13, weight: .regular)
        label.textAlignment = .center
        label.textColor = theme.ink.uiColor.withAlphaComponent(0.85)
        if isUpsideDown { label.transform = CGAffineTransform(rotationAngle: .pi) }
        strip.addSubview(label)
        numbers.append(label)
        return label
    }

    private func turnNumbers() {
        let turn = isUpsideDown ? CGAffineTransform(rotationAngle: .pi) : .identity
        for label in numbers { label.transform = turn }
        angle.transform = turn
    }

    func apply(_ theme: Theme) {
        self.theme = theme
        let dark = theme.invertsMix
        strip.backgroundColor = theme.seatBody.uiColor.withAlphaComponent(UIAccessibility.isReduceTransparencyEnabled ? 0.97 : 0.78)
        strip.layer.borderColor = theme.ink.uiColor.withAlphaComponent(dark ? 0.22 : 0.14).cgColor
        ticks.strokeColor = theme.ink.uiColor.withAlphaComponent(0.7).cgColor
        for label in numbers { label.textColor = theme.ink.uiColor.withAlphaComponent(0.85) }
        pill.backgroundColor = theme.seatRow.uiColor
        pill.layer.borderColor = theme.ink.uiColor.withAlphaComponent(dark ? 0.18 : 0.08).cgColor
        angle.textColor = theme.ink.uiColor
        castShadow()
    }

    /// Outside the strip alone, where it is not seen through it.
    private func castShadow() {
        guard !bounds.isEmpty else { return }
        let dark = theme.invertsMix
        let shape = UIBezierPath(roundedRect: bounds, cornerRadius: Ruler.radius)
        let around = UIBezierPath(rect: bounds.insetBy(dx: -40, dy: -40))
        around.append(shape)
        let outside = CAShapeLayer()
        outside.path = around.cgPath
        outside.fillRule = .evenOdd
        shadow.mask = outside
        shadow.shadowPath = shape.cgPath
        shadow.shadowOpacity = dark ? 0.40 : 0.14
        shadow.shadowRadius = 9
        shadow.shadowOffset = CGSize(width: 0, height: 4)
    }
}
