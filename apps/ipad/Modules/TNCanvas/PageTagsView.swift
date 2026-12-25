import TNCore
import TNModel
import UIKit

/// Where a page's tags stand beside it: at the foot of the side tabs' column,
/// as a value, so it is tested without a canvas (`Docs/Contract.md`, *Tags
/// stand at the foot of the page's edge*).
struct PageTagsLayout: Equatable {
    /// Off the page: a label stands beside it, and is not tucked under.
    static let gap: CGFloat = 8
    /// The room a label has past its words, the hole's end first.
    static let hole: CGFloat = 18
    static let end: CGFloat = 9
    static let mostWide: CGFloat = 132
    static let mostLong: CGFloat = 116
    /// How tall a label is drawn, at the least. It is touched at 44.
    static let tall: CGFloat = 28

    let style: SideTabLayout.Style
    /// Each label shown, top to bottom. The last is the way to the rest when
    /// `more` is not 0.
    let frames: [CGRect]
    /// How many there was no room for.
    let more: Int
    /// The top of the first one's touch, which the side tabs stop short of.
    let top: CGFloat

    /// `names`: how wide each name is on one line, and how tall a line is.
    /// Beside side tabs they take half the column at the most.
    init(names: [CGFloat], line: CGFloat, room: SideTabLayout.Room, besideTabs: Bool) {
        let across = room.limit - room.edge
        let isWide = !room.isOver && across >= SideTabLayout.leastWide + SideTabLayout.lead
        style = isWide ? .wide : .narrow
        let height = max(0, room.foot - room.top) * (besideTabs ? 0.5 : 1)
        let tall = max(Self.tall, (line + 10).rounded(.up))
        let thin = min(max(0, across - Self.gap - 4), tall)
        /// How long each is along the column, with the room to touch it.
        func pitch(_ name: CGFloat) -> CGFloat {
            isWide ? max(SideTabLayout.touch, tall + 8) : max(SideTabLayout.touch, min(name.rounded(.up) + Self.hole + Self.end, Self.mostLong) + 8)
        }
        var shown = names.count
        func length(_ count: Int) -> CGFloat {
            names.prefix(count).reduce(0) { $0 + pitch($1) } + (count < names.count ? pitch(0) : 0)
        }
        while shown > 0, length(shown) > height { shown -= 1 }
        more = names.count - shown
        let sizes: [CGFloat?] = names.prefix(shown).map(\.self) + (more > 0 && SideTabLayout.touch <= height ? [nil] : [])
        var y = room.foot - sizes.reduce(0) { $0 + pitch($1 ?? 0) }
        top = sizes.isEmpty ? room.foot : y
        frames = sizes.map { name in
            defer { y += pitch(name ?? 0) }
            let long = name.map { $0.rounded(.up) + Self.hole + Self.end } ?? SideTabLayout.touch - 8
            let size = isWide ? CGSize(width: min(long, Self.mostWide, across - Self.gap - 4), height: tall) : CGSize(width: thin, height: min(long, Self.mostLong))
            let x = room.isOver ? room.limit - 4 - size.width : room.edge + Self.gap
            return CGRect(x: x, y: y + (pitch(name ?? 0) - size.height) / 2, width: size.width, height: size.height)
        }
    }

    /// The label at `point`: a finger's reaches past what is drawn.
    func label(at point: CGPoint, byFinger: Bool) -> Int? {
        frames.indices.first { index in
            let frame = frames[index]
            guard byFinger else { return frame.contains(point) }
            let dx = max(4, (SideTabLayout.touch - frame.width) / 2), dy = max(4, (SideTabLayout.touch - frame.height) / 2)
            return frame.insetBy(dx: -dx, dy: -dy).contains(point)
        }
    }
}

/// The tags of the page being read, as small paper labels beside it. It
/// takes no touch of its own, as the side tabs take none.
final class PageTagsView: UIView {
    private(set) var tags: [NoteTag] = []
    private(set) var shown: PageTagsLayout?
    private var page: PageID?
    private var labels: [PageTagView] = []
    private var theme: Theme
    /// Told of a label VoiceOver acts on: nil is the way to the rest.
    var touched: ((TagID?) -> Void)?

    init(theme: Theme) {
        self.theme = theme
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        accessibilityIdentifier = "page-tags"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("PageTagsView is created in code only") }

    /// The tags of `page`, which fade in when it is another page than before.
    func show(_ tags: [NoteTag], of page: PageID?) {
        guard tags != self.tags || page != self.page else { return }
        let isNew = window != nil && tags != self.tags
        self.tags = tags
        self.page = page
        for label in labels { label.removeFromSuperview() }
        labels = []
        shown = nil
        guard isNew else { return }
        alpha = 0
        CanvasMotion.fade(over: Motion.leave.duration) { self.alpha = 1 }
    }

    func apply(_ theme: Theme) {
        self.theme = theme
        if let shown { put(shown) }
    }

    /// The labels in `room`, and what is left of it over them.
    func place(in room: SideTabLayout.Room, besideTabs: Bool) -> SideTabLayout.Room {
        guard !tags.isEmpty else { return room }
        func laid(_ style: SideTabLayout.Style) -> PageTagsLayout {
            let font = PageTagView.font(style, for: traitCollection)
            return PageTagsLayout(names: tags.map { SideTabView.width(of: $0.name, in: font) }, line: font.lineHeight, room: room, besideTabs: besideTabs)
        }
        let wide = laid(.wide), layout = wide.style == .wide ? wide : laid(.narrow)
        put(layout)
        return SideTabLayout.Room(edge: room.edge, limit: room.limit, top: room.top, foot: layout.top - SideTabLayout.gap, isOver: room.isOver)
    }

    private func put(_ layout: PageTagsLayout) {
        shown = layout
        while labels.count > layout.frames.count { labels.removeLast().removeFromSuperview() }
        while labels.count < layout.frames.count {
            let label = PageTagView()
            addSubview(label)
            labels.append(label)
        }
        for (index, label) in labels.enumerated() {
            let tag = layout.more > 0 && index == labels.count - 1 ? nil : tags[index]
            label.show(tag, more: layout.more, style: layout.style, theme: theme, frame: layout.frames[index])
            label.touched = { [weak self] in self?.touched?(tag?.id) }
        }
    }

    /// The label a touch at `point` is for: one of a tag's, or the last, which
    /// is of the rest.
    func label(at point: CGPoint, byFinger: Bool) -> (tag: TagID?, frame: CGRect)? {
        guard let shown, let index = shown.label(at: point, byFinger: byFinger) else { return nil }
        return (tag(at: index), shown.frames[index])
    }

    func frame(of tag: TagID?) -> CGRect? {
        shown.flatMap { shown in shown.frames.indices.first { self.tag(at: $0) == tag }.map { shown.frames[$0] } }
    }

    private func tag(at index: Int) -> TagID? {
        guard let shown, !(shown.more > 0 && index == shown.frames.count - 1) else { return nil }
        return tags[index].id
    }
}

/// One label: a slip of paper with two corners cut and a hole for a string.
private final class PageTagView: UIView {
    private let label = UILabel()
    private let paper = CAShapeLayer()
    var touched: (() -> Void)?

    init() {
        super.init(frame: .zero)
        paper.fillRule = .evenOdd
        paper.lineWidth = 1
        paper.lineJoin = .round
        layer.addSublayer(paper)
        label.lineBreakMode = .byTruncatingTail
        addSubview(label)
        isAccessibilityElement = true
        accessibilityTraits = .button
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("PageTagView is created in code only") }

    static func font(_ style: SideTabLayout.Style, for traits: UITraitCollection) -> UIFont {
        let base: CGFloat = style == .wide ? 13 : 12, most: CGFloat = style == .wide ? 18 : 14
        return UIFontMetrics(forTextStyle: .footnote).scaledFont(for: .systemFont(ofSize: base), maximumPointSize: most, compatibleWith: traits)
    }

    func show(_ tag: NoteTag?, more: Int, style: SideTabLayout.Style, theme: Theme, frame: CGRect) {
        self.frame = frame
        label.text = tag?.name ?? "+\(more)"
        label.font = Self.font(style, for: traitCollection)
        label.textColor = (tag?.color.ink(in: theme, isPale: true) ?? theme.ink).uiColor
        accessibilityLabel = tag.map { "Tag, \($0.name)" } ?? (more == 1 ? "1 more tag" : "\(more) more tags")
        // Without the motion a new shape of the layer's own would have.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let isDown = style == .narrow
        paper.path = Self.outline(bounds.size, isDown: isDown, hasHole: tag != nil)
        paper.fillColor = (tag?.color.paper(in: theme, isPale: true) ?? theme.chrome).uiColor.cgColor
        paper.strokeColor = theme.ink.uiColor.withAlphaComponent(theme.invertsMix ? 0.18 : 0.16).cgColor
        CATransaction.commit()
        let hole = tag == nil ? 0 : PageTagsLayout.hole, end = tag == nil ? 0 : PageTagsLayout.end
        label.transform = .identity
        label.textAlignment = tag == nil ? .center : .natural
        if isDown, tag != nil {
            label.bounds = CGRect(x: 0, y: 0, width: max(0, bounds.height - hole - end), height: bounds.width)
            label.center = CGPoint(x: bounds.midX, y: hole + label.bounds.width / 2)
            label.transform = CGAffineTransform(rotationAngle: .pi / 2)
        } else {
            label.frame = CGRect(x: hole, y: 0, width: max(0, bounds.width - hole - end), height: bounds.height)
        }
    }

    /// The slip, its cut end at the left, or at the top of one that hangs.
    static func outline(_ size: CGSize, isDown: Bool, hasHole: Bool) -> CGPath {
        let long = isDown ? size.height : size.width, across = isDown ? size.width : size.height
        let cut = hasHole ? min(8, across / 3) : 4, round: CGFloat = 4
        let path = CGMutablePath()
        path.move(to: CGPoint(x: cut, y: 0))
        path.addArc(tangent1End: CGPoint(x: long, y: 0), tangent2End: CGPoint(x: long, y: across), radius: round)
        path.addArc(tangent1End: CGPoint(x: long, y: across), tangent2End: CGPoint(x: 0, y: across), radius: round)
        path.addLine(to: CGPoint(x: cut, y: across))
        path.addLine(to: CGPoint(x: 0, y: across - cut))
        path.addLine(to: CGPoint(x: 0, y: cut))
        path.closeSubpath()
        if hasHole { path.addEllipse(in: CGRect(x: 8, y: across / 2 - 2.5, width: 5, height: 5)) }
        guard isDown else { return path }
        // On its side, a quarter turn clockwise.
        var turn = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: across, ty: 0)
        return path.copy(using: &turn) ?? path
    }

    override func accessibilityActivate() -> Bool {
        touched?()
        return true
    }
}
