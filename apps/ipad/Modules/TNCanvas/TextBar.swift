import TNCore
import TNModel
import UIKit

/// The bar over the keyboard while text is typed: what the paragraph is, its
/// font, size and color, and its marks. It rides the keyboard as its
/// accessory, so with a keyboard attached it sits at the foot of the screen.
///
/// Markdown's bar puts in the marks instead, and keeps font, size and color,
/// which the marks can't say.
final class TextBar: UIView {
    private static let height: CGFloat = 44
    private static let buttonSize: CGFloat = 44
    /// A menu that says its choice: the longest of our own, whole.
    private static let namedMenu: CGFloat = 90
    private static let sideInset: CGFloat = 6
    private static let gap: CGFloat = 8

    private let theme: Theme
    private let mode: TextMode
    private let onAction: @MainActor (TextAction) -> Void
    /// More fonts and more colors, which a picker offers.
    private let onPick: @MainActor (Picker) -> Void
    private let glass = UIVisualEffectView(effect: nil)
    private let edge = UIView()
    private let scroll = UIScrollView()
    private let row = UIStackView()
    private let size = UILabel()
    private var buttons: [Key: UIButton] = [:]
    private(set) var style: TextStyle = .body
    private(set) var kind: TextParagraph = .body
    private(set) var alignment: TextAlignment = .leading
    private var appearance: PageAppearance
    /// The fonts the person added, under the system's four.
    var fonts: [TextFont]
    /// The person's colors, under the toolbar's.
    var colors: TypingColors

    /// What a choice in the bar opens beside the words.
    enum Picker { case colors, fonts, link }

    #if DEBUG
    /// More fonts, which is in a menu no test can open.
    func pickFontsForTesting() { onPick(.fonts) }
    #endif

    /// What each button is, for the state it shows and for a test to press.
    enum Key: String, CaseIterable {
        case paragraph, font, smaller, larger, bold, italic, underline, highlight, link, code, heading, bullet, todo, quote, alignment, color
    }

    init(mode: TextMode, theme: Theme, appearance: PageAppearance, fonts: [TextFont] = [], colors: TypingColors = TypingColors(), onAction: @escaping @MainActor (TextAction) -> Void, onPick: @escaping @MainActor (Picker) -> Void) {
        self.mode = mode
        self.theme = theme
        self.appearance = appearance
        self.fonts = fonts
        self.colors = colors
        self.onAction = onAction
        self.onPick = onPick
        super.init(frame: CGRect(x: 0, y: 0, width: 0, height: Self.height + 2 * Self.gap))
        autoresizingMask = .flexibleWidth
        accessibilityIdentifier = "Text toolbar"
        tintColor = theme.ink.uiColor
        let material = UIGlassEffect(style: .regular)
        material.isInteractive = true
        material.tintColor = theme.chrome.uiColor.withAlphaComponent(0.35)
        glass.effect = material
        glass.cornerConfiguration = .capsule()
        addSubview(glass)
        scroll.showsHorizontalScrollIndicator = false
        scroll.layer.cornerCurve = .continuous
        scroll.clipsToBounds = true
        glass.contentView.addSubview(scroll)
        row.axis = .horizontal
        row.alignment = .center
        scroll.addSubview(row)
        edge.isUserInteractionEnabled = false
        edge.layer.cornerCurve = .continuous
        edge.layer.borderWidth = 1
        edge.layer.borderColor = theme.ink.uiColor.withAlphaComponent(theme.invertsMix ? 0.08 : 0.14).cgColor
        addSubview(edge)
        fill()
        show(style, kind: kind, alignment: alignment)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("TextBar is created in code only") }

    private func fill() {
        if mode != .markdown {
            addMenu(.paragraph, "Style") { [unowned self] in
                let kinds: [TextParagraph] = [.title, .heading, .body, .small, .bullet, .todo, .quote]
                return kinds.map { choice in
                    self.choice(choice.name, isHeld: choice == self.kind || (choice == .todo && self.kind == .done)) {
                        // Choosing what it is already leaves it: a menu says
                        // what to be, where a button turns on and off.
                        if choice != self.kind { self.onAction(.paragraph(choice)) }
                    }
                }
            }
        }
        addMenu(.font, "Font") { [unowned self] in
            let held = self.style.font
            let own = TextFont.builtIn.contains(held) || self.fonts.contains(held) ? self.fonts : self.fonts + [held]
            let menus = [TextFont.builtIn, own].filter { !$0.isEmpty }.map { fonts in
                UIMenu(options: .displayInline, children: fonts.map { font in
                    // One the iPad lacks opens the fonts, which offer it.
                    let isHere = font.isHere
                    let choice = self.choice(font.name, isHeld: font == held) { if isHere { self.onAction(.font(font)) } else { self.onPick(.fonts) } }
                    if !isHere { choice.subtitle = "Not on this iPad" }
                    return choice
                })
            }
            return menus + [
                UIAction(title: "More fonts\u{2026}") { [onPick] _ in MainActor.assumeIsolated { onPick(.fonts) } },
            ]
        }
        addDivider()
        addButton(.smaller, "Smaller", .minus, .step(-1))
        size.font = .monospacedDigitSystemFont(ofSize: 15, weight: .regular)
        size.textColor = theme.ink.uiColor
        size.textAlignment = .center
        size.widthAnchor.constraint(equalToConstant: 32).isActive = true
        row.addArrangedSubview(size)
        addButton(.larger, "Larger", .plus, .step(1))
        addDivider()
        if mode == .markdown { addButton(.heading, "Heading", .heading, .paragraph(.heading)) }
        addButton(.bold, "Bold", .bold, .bold)
        addButton(.italic, "Italic", .italic, .italic)
        if mode != .markdown { addButton(.underline, "Underline", .underline, .underline) }
        addButton(.highlight, "Highlight", .highlighter, .highlight)
        addButton(.link, "Link", .link) { [onPick] in onPick(.link) }
        if mode == .markdown { addButton(.code, "Code", .code, .code) }
        addDivider()
        addButton(.bullet, "Bulleted list", .list, .paragraph(.bullet))
        addButton(.todo, "Checklist", .checklist, .paragraph(.todo))
        if mode == .markdown {
            addButton(.quote, "Quote", .quote, .paragraph(.quote))
        } else {
            addMenu(.alignment, "Alignment", symbol: .alignLeft) { [unowned self] in
                TextAlignment.allCases.map { choice in
                    let action = self.choice(choice.name, isHeld: choice == self.alignment) { self.onAction(.align(choice)) }
                    action.image = UIImage(icon: choice.symbol)
                    return action
                }
            }
        }
        addMenu(.color, "Color", symbol: .dot) { [unowned self] in
            // Shown as the page draws them, kept as they are.
            let dots: @MainActor ([NamedColor]) -> [UIAction] = { [unowned self] colors in
                colors.map { named in
                    let action = self.choice(named.name, isHeld: named.color == self.style.color) { self.onAction(.color(named.color)) }
                    action.image = Self.dot(self.appearance.draws(named.color), ring: self.theme.ink)
                    return action
                }
            }
            let palettes = self.colors.palettes.filter { !$0.colors.isEmpty }.map { palette in
                UIMenu(title: palette.name, children: [UIMenu(options: [.displayInline, .displayAsPalette], children: dots(palette.colors))])
            }
            return [
                UIMenu(options: [.displayInline, .displayAsPalette], children: dots(self.colors.toolbar)),
                UIMenu(options: .displayInline, children: palettes),
                UIAction(title: "More colors\u{2026}") { [onPick] _ in MainActor.assumeIsolated { onPick(.colors) } },
            ]
        }
    }

    private func choice(_ title: String, isHeld: Bool, _ act: @escaping @MainActor () -> Void) -> UIAction {
        UIAction(title: title, state: isHeld ? .on : .off) { _ in MainActor.assumeIsolated(act) }
    }

    private static func dot(_ color: RGBA8, ring: RGBA8) -> UIImage {
        let bounds = CGRect(x: 0, y: 0, width: 22, height: 22), circle = bounds.insetBy(dx: 1, dy: 1)
        return UIGraphicsImageRenderer(bounds: bounds).image { renderer in
            renderer.cgContext.setFillColor(color.uiColor.cgColor)
            renderer.cgContext.fillEllipse(in: circle)
            renderer.cgContext.setStrokeColor(ring.uiColor.withAlphaComponent(0.2).cgColor)
            renderer.cgContext.strokeEllipse(in: circle)
        }.withRenderingMode(.alwaysOriginal)
    }

    /// An icon with its line in `color` and its working part in highlighter.
    private func glyph(in color: UIColor) -> UIImage.SymbolConfiguration {
        UIImage.SymbolConfiguration(pointSize: 16, weight: .regular, scale: .medium)
            .applying(UIImage.SymbolConfiguration(paletteColors: [color, theme.marker.uiColor]))
    }

    private func configuration(_ symbol: Icon?) -> UIButton.Configuration {
        var configuration = UIButton.Configuration.plain()
        configuration.contentInsets = .zero
        configuration.baseForegroundColor = theme.ink.uiColor
        configuration.preferredSymbolConfigurationForImage = glyph(in: theme.ink.uiColor)
        configuration.image = symbol.map(UIImage.init(icon:))
        configuration.background.cornerRadius = 17
        configuration.background.backgroundInsets = NSDirectionalEdgeInsets(top: 5, leading: 3, bottom: 5, trailing: 3)
        return configuration
    }

    private func place(_ button: UIButton, _ key: Key, _ name: String, width: CGFloat = TextBar.buttonSize) {
        button.accessibilityLabel = name
        button.widthAnchor.constraint(equalToConstant: width).isActive = true
        button.heightAnchor.constraint(equalToConstant: Self.height).isActive = true
        buttons[key] = button
        row.addArrangedSubview(button)
    }

    private func addButton(_ key: Key, _ name: String, _ symbol: Icon, _ action: TextAction) {
        addButton(key, name, symbol) { [onAction] in onAction(action) }
    }

    private func addButton(_ key: Key, _ name: String, _ symbol: Icon, _ act: @escaping @MainActor () -> Void) {
        let button = UIButton(configuration: configuration(symbol))
        button.addAction(UIAction { _ in MainActor.assumeIsolated(act) }, for: .primaryActionTriggered)
        place(button, key, name)
    }

    /// A menu with a glyph is a button's size; one without says its choice.
    private func addMenu(_ key: Key, _ name: String, symbol: Icon? = nil, _ children: @escaping @MainActor () -> [UIMenuElement]) {
        var configuration = configuration(symbol ?? .choose)
        if symbol == nil {
            configuration.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(pointSize: 10, weight: .regular)
            configuration.imagePlacement = .trailing
            configuration.imagePadding = 6
            configuration.titleLineBreakMode = .byTruncatingTail
        }
        let button = UIButton(configuration: configuration)
        button.menu = UIMenu(children: [UIDeferredMenuElement.uncached { complete in MainActor.assumeIsolated { complete(children()) } }])
        button.showsMenuAsPrimaryAction = true
        button.preferredMenuElementOrder = .fixed
        place(button, key, name, width: symbol == nil ? Self.namedMenu : Self.buttonSize)
    }

    private func addDivider() {
        let line = UIView()
        line.backgroundColor = theme.ink.uiColor.withAlphaComponent(0.14)
        line.widthAnchor.constraint(equalToConstant: 1).isActive = true
        line.heightAnchor.constraint(equalToConstant: 22).isActive = true
        row.addArrangedSubview(line)
        row.setCustomSpacing(4, after: line)
        if let before = row.arrangedSubviews.dropLast().last { row.setCustomSpacing(4, after: before) }
    }

    func button(_ key: Key) -> UIButton? { buttons[key] }

    /// What the words under the caret are.
    func show(_ style: TextStyle, kind: TextParagraph, alignment: TextAlignment, appearance: PageAppearance? = nil) {
        self.style = style
        self.kind = kind
        self.alignment = alignment
        if let appearance { self.appearance = appearance }
        size.text = "\(Int(style.size.rounded()))"
        size.accessibilityLabel = "\(Int(style.size.rounded())) point"
        title(.paragraph, kind == .done ? TextParagraph.todo.name : kind.name)
        title(.font, style.font.name)
        hold(.bold, style.bold)
        hold(.italic, style.italic)
        hold(.underline, style.underline)
        if buttons[.underline] != nil { hold(.highlight, style.highlight != nil) }
        hold(.bullet, kind == .bullet)
        hold(.todo, TextTypesetting.isTick(kind))
        hold(.quote, kind == .quote)
        hold(.heading, kind == .title || kind == .heading)
        buttons[.alignment]?.configuration?.image = UIImage(icon: alignment.symbol)
        buttons[.color]?.configuration?.image = Self.dot(self.appearance.draws(style.color), ring: theme.ink)
    }

    /// Whether the words are a link, and whether there are words to make one
    /// of: with the caret in none, there is nothing to press for.
    func showLink(held: Bool, canChange: Bool) {
        hold(.link, held)
        buttons[.link]?.isEnabled = canChange
    }

    private func title(_ key: Key, _ name: String) {
        guard let button = buttons[key] else { return }
        var words = AttributedString(name)
        // macaron: one-off UIKit's bar reads the text style the kit's subheadline is.
        words.font = UIFont.preferredFont(forTextStyle: .subheadline)
        guard button.configuration?.attributedTitle != words else { return }
        button.configuration?.attributedTitle = words
        button.accessibilityValue = name
    }

    private func hold(_ key: Key, _ isHeld: Bool) {
        guard let button = buttons[key], button.isSelected != isHeld || button.configuration?.background.backgroundColor == nil else { return }
        button.isSelected = isHeld
        button.configuration?.background.backgroundColor = isHeld ? theme.accent.uiColor.withAlphaComponent(0.16) : .clear
        button.configuration?.baseForegroundColor = (isHeld ? theme.accent : theme.ink).uiColor
        button.configuration?.preferredSymbolConfigurationForImage = glyph(in: (isHeld ? theme.accent : theme.ink).uiColor)
    }

    override var intrinsicContentSize: CGSize { CGSize(width: UIView.noIntrinsicMetric, height: Self.height + 2 * Self.gap) }

    override func layoutSubviews() {
        super.layoutSubviews()
        let content = row.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize)
        let width = min(content.width + 2 * Self.sideInset, bounds.width - 2 * Self.gap)
        glass.frame = CGRect(x: (bounds.width - width) / 2, y: Self.gap, width: width, height: Self.height)
        edge.frame = glass.frame
        edge.layer.cornerRadius = Self.height / 2
        scroll.frame = glass.bounds
        scroll.layer.cornerRadius = Self.height / 2
        row.frame = CGRect(x: Self.sideInset, y: 0, width: content.width, height: Self.height)
        scroll.contentSize = CGSize(width: content.width + 2 * Self.sideInset, height: Self.height)
        scroll.isScrollEnabled = scroll.contentSize.width > width + 1
    }

    /// The empty room beside the capsule is the page's to touch.
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool { glass.frame.contains(point) }
}

extension TextParagraph {
    /// The name a person reads.
    var name: String {
        switch self {
        case .body: "Body"
        case .title: "Title"
        case .heading: "Heading"
        case .small: "Small"
        case .bullet: "Bullets"
        case .todo, .done: "Checklist"
        case .quote: "Quote"
        }
    }
}

extension TNModel.TextAlignment {
    var symbol: Icon {
        switch self {
        case .leading: .alignLeft
        case .center: .alignCenter
        case .trailing: .alignRight
        }
    }

    var name: String {
        switch self {
        case .leading: "Align left"
        case .center: "Center"
        case .trailing: "Align right"
        }
    }
}
