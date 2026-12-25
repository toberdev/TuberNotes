import TNCore
import TNModel
import UIKit

/// A notebook's side tabs, drawn on the ground under the pages. It takes no
/// touch of its own: it is beneath the pages' own scroll views, so the runtime
/// watches for one on a tab and asks here which it is (`Docs/Contract.md`,
/// *Side tabs lie under the page's edge*).
final class SideTabsView: UIView {
    private(set) var sections: [NotebookSection] = []
    private(set) var current: Int?
    private(set) var shown: SideTabLayout?
    /// How far the column is scrolled.
    private(set) var offset: CGFloat = 0
    private var tabs: [SideTabView] = []
    private var theme: Theme
    /// The column's fade at an end there is more past.
    private let fade = CAGradientLayer()
    /// Told of a tab VoiceOver acts on.
    var touched: ((_ tab: SideTabID, _ isHeld: Bool) -> Void)?

    init(theme: Theme) {
        self.theme = theme
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        accessibilityIdentifier = "side-tabs"
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (view: SideTabsView, _: UITraitCollection) in view.onTextSize?() }
    }

    /// The names are another size.
    var onTextSize: (() -> Void)?

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("SideTabsView is created in code only") }

    /// What is on it. A tab that goes, goes at once; the rest move.
    func show(_ sections: [NotebookSection]) {
        self.sections = sections
        while tabs.count > sections.count { tabs.removeLast().removeFromSuperview() }
        while tabs.count < sections.count {
            let view = SideTabView()
            addSubview(view)
            tabs.append(view)
        }
        for (section, view) in zip(sections, tabs) {
            view.touched = { [weak self] isHeld in self?.touched?(section.tab.id, isHeld) }
        }
    }

    func apply(_ theme: Theme) {
        self.theme = theme
        paint()
    }

    /// The tabs in `room`, the one at `current` standing out, and brought in
    /// sight where the view `follows` it.
    func place(in room: SideTabLayout.Room, current: Int?, follows: Bool) {
        self.current = current
        func laid(_ style: SideTabLayout.Style) -> SideTabLayout {
            let font = SideTabView.font(style, for: traitCollection)
            return SideTabLayout(names: sections.map { SideTabView.width(of: $0.tab.name, in: font) }, line: font.lineHeight, current: current, room: room)
        }
        let wide = laid(.wide), layout = wide.style == .wide ? wide : laid(.narrow)
        shown = layout
        offset = follows ? layout.offset(showing: current ?? 0, from: offset) : min(max(offset, 0), layout.overflow)
        put()
        paint()
    }

    /// The column under a finger, in points.
    func scroll(to offset: CGFloat) {
        guard let shown else { return }
        self.offset = min(max(offset, 0), shown.overflow)
        put()
    }

    private func put() {
        guard let shown else { return }
        for (index, view) in tabs.enumerated() { view.place(shown.frame(at: index, scrolledTo: offset), style: shown.style, tuck: shown.tuck) }
        guard shown.overflow > 0 else {
            layer.mask = nil
            return
        }
        // Clear past either end there is more at, over a tab's height or so.
        let height = max(bounds.height, 1), edge: CGFloat = 20
        fade.frame = bounds
        fade.colors = [offset > 0 ? UIColor.clear.cgColor : UIColor.black.cgColor, UIColor.black.cgColor, UIColor.black.cgColor,
                       offset < shown.overflow ? UIColor.clear.cgColor : UIColor.black.cgColor]
        fade.locations = [(shown.room.top - 4) / height, (shown.room.top + edge) / height, (shown.room.foot - edge) / height, (shown.room.foot + 4) / height]
            .map { NSNumber(value: Double($0)) }
        layer.mask = fade
    }

    private func paint() {
        for (index, view) in tabs.enumerated() {
            view.show(sections[index], isCurrent: index == current, theme: theme)
        }
    }

    /// Where a tab is seen, on the canvas: what is not under the page.
    func seen(_ tab: SideTabID) -> CGRect? {
        guard let shown, let index = sections.firstIndex(where: { $0.id == tab }) else { return nil }
        let frame = shown.frame(at: index, scrolledTo: offset)
        return CGRect(x: frame.minX + shown.tuck, y: frame.minY, width: frame.width - shown.tuck, height: frame.height)
    }

    /// The tab a touch at `point` is for.
    func tab(at point: CGPoint, byFinger: Bool) -> SideTabID? {
        shown?.tab(at: point, scrolledTo: offset, byFinger: byFinger).map { sections[$0].id }
    }
}

/// One tab.
final class SideTabView: UIView {
    private let label = UILabel()
    private static let radius: CGFloat = 10
    var touched: ((_ isHeld: Bool) -> Void)?

    init() {
        super.init(frame: .zero)
        layer.cornerCurve = .continuous
        layer.cornerRadius = Self.radius
        layer.borderWidth = 1
        label.lineBreakMode = .byTruncatingTail
        addSubview(label)
        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityCustomActions = [UIAccessibilityCustomAction(name: "Edit side tab") { [weak self] _ in
            MainActor.assumeIsolated {
                self?.touched?(true)
                return true
            }
        }]
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("SideTabView is created in code only") }

    /// The names' own size, larger with the person's text as far as a tab has
    /// room for it. The menu and a tab's card say them at the full size.
    static func font(_ style: SideTabLayout.Style, for traits: UITraitCollection) -> UIFont {
        let base: CGFloat = style == .wide ? 14 : 12, most: CGFloat = style == .wide ? 20 : 15
        return UIFontMetrics(forTextStyle: .footnote).scaledFont(for: .systemFont(ofSize: base), maximumPointSize: most, compatibleWith: traits)
    }

    static func width(of name: String, in font: UIFont) -> CGFloat { (name as NSString).size(withAttributes: [.font: font]).width }

    func place(_ frame: CGRect, style: SideTabLayout.Style, tuck: CGFloat) {
        self.frame = frame
        label.font = Self.font(style, for: traitCollection)
        layer.maskedCorners = tuck > 0 ? [.layerMaxXMinYCorner, .layerMaxXMaxYCorner]
            : [.layerMinXMinYCorner, .layerMinXMaxYCorner, .layerMaxXMinYCorner, .layerMaxXMaxYCorner]
        let shown = CGRect(x: tuck, y: 0, width: frame.width - tuck, height: frame.height)
        label.transform = .identity
        switch style {
        case .wide:
            label.textAlignment = .natural
            label.frame = shown.insetBy(dx: SideTabLayout.padding - 2, dy: 0)
        case .narrow:
            // Down the tab, as a book's spine is read.
            label.textAlignment = .center
            label.bounds = CGRect(x: 0, y: 0, width: max(0, shown.height - SideTabLayout.padding), height: shown.width)
            label.center = CGPoint(x: shown.midX, y: shown.midY)
            label.transform = CGAffineTransform(rotationAngle: .pi / 2)
        }
    }

    func show(_ section: NotebookSection, isCurrent: Bool, theme: Theme) {
        label.text = section.tab.name
        label.textColor = section.tab.color.ink(in: theme, isPale: !isCurrent).uiColor
        backgroundColor = section.tab.color.paper(in: theme, isPale: !isCurrent).uiColor
        layer.borderColor = theme.ink.uiColor.withAlphaComponent(theme.invertsMix ? 0.16 : 0.14).cgColor
        accessibilityLabel = section.tab.name
        accessibilityValue = section.first >= section.last ? "Page \(section.first + 1)" : "Pages \(section.first + 1) to \(section.last + 1)"
        accessibilityTraits = isCurrent ? [.button, .selected] : .button
    }

    override func accessibilityActivate() -> Bool {
        touched?(false)
        return true
    }
}
