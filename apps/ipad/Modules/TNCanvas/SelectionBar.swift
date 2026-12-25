import TNCore
import TNModel
import UIKit

package enum SelectionAction {
    /// Writing: the card for the selection's handwriting comes up at the
    /// toolbar, or goes.
    case writing
    case ask, cut, copy, paste, duplicate, delete, deselect, front, back
    /// Color: the choices come up at its button, and each one chosen there
    /// comes back as `color`.
    case colors
    case color(SelectionColor)
    /// The color of the paper the one thing selected is made of.
    case paper(RGBA8)
    /// Lifts a strip of tape off what it hides, or puts it back.
    case lift(Bool)
    /// Types on a sticky note.
    case type
    /// Folds a sticky note up, or opens it.
    case fold(Bool)
    case resize
    case lock, removeBackground, crop, editLink, keepAsText, export
    /// The one stroke selected, drawn as a shape, becomes one.
    case toShape
    case saveElement
    case makeCard
    /// The writing, or each line of it, becomes a task.
    case makeTask(eachLine: Bool)
    case tick(Bool)
    case due(TaskDay?)
    /// A calendar comes up at the menu's button, and each day picked there
    /// comes back as `due`.
    case chooseDay
    case removeTask
    /// A table's rows, columns or header.
    case table(TableEdit)
    /// Onto another of the page's plies.
    case move(PlyID)
}

/// Up under a selection whenever one is at rest. Kept outside the page's zoom. The
/// controller positions it against the visible selection, and all buttons
/// keep a 44-point target.
final class SelectionBar: UIView {
    struct Offer {
        enum Subject {
            /// A lasso that took nothing: somewhere to paste, or a part of
            /// the page to ask about.
            case nothing
            /// What a lasso took, or one tapped object.
            case items
            /// The same with its corners up, where Copy has the room Color
            /// and Resize leave.
            case resizing
            /// One of the assistant's notes.
            case note
            /// A strip of tape.
            case tape(Paper, isLifted: Bool)
            /// A sticky note, which can be typed on but on a whiteboard.
            case sticky(Paper, types: Bool)
            /// One that is folded up.
            case foldedNote
            /// A shape or an arrow, which can be typed on but on a whiteboard.
            /// Its colors and its lines are on its card.
            case shape(types: Bool, hasWords: Bool)
            case table(Table)
            /// A row or a column of a table that is picked, its place among
            /// how many, and what it has.
            case row(TableRowID, at: Int, of: Int, Paper)
            case column(TableColumnID, at: Int, of: Int, Paper, TextAlignment, types: Bool)
        }

        struct Table {
            let rows: Int
            let columns: Int
            let hasHeader: Bool
            /// It goes past its page, and narrower columns would bring it back.
            let isWide: Bool
        }

        /// The colors a thing of paper comes in, as the page draws them, and
        /// the one it has.
        struct Paper {
            let colors: [NamedColor]
            let chosen: RGBA8?
        }

        /// What there is to do about tasks: some to make, or some made.
        struct Tasks {
            let makes: Bool
            /// How many lines of writing there are, for a task of each.
            let lines: @MainActor () -> Int
            let made: Int
            let areDone: Bool
            /// The one day they are all due, if they are.
            let due: TaskDay?
        }

        var subject: Subject
        var tasks: Tasks?
        var ask = false
        /// There is handwriting in it.
        var writing = false
        /// The colors the selection is drawn in, or none to change.
        var colors: [RGBA8] = []
        var resize = false
        var copy = false
        var cut = false
        var paste = false
        var lock = false
        var removeBackground = false
        var crop = false
        var editLink = false
        var export = false
        var toShape = false
        /// Where else on the page it can go, from the top.
        var plies: [Ply] = []
    }

    private static let buttonSize: CGFloat = 44
    private static let sideInset: CGFloat = 6
    private static let verticalInset: CGFloat = 3
    private static let dividerRoom: CGFloat = 9
    private static let dividerHeight: CGFloat = 22
    static let gap: CGFloat = 8
    private let material: UIGlassEffect
    private let glass = UIVisualEffectView(effect: nil)
    private let edge = UIView()
    private let row = UIView()
    private let theme: Theme
    private let onAction: @MainActor (SelectionAction) -> Void
    private let availableWidth: CGFloat
    private var length = SelectionBar.sideInset
    private weak var colorButton: UIButton?
    private weak var writingButton: UIButton?
    private weak var moreButton: MenuButton?
    /// The names of the buttons there was room for.
    private var shown: [String] = []
    /// Its card is up: the button is lit, as a held tool's is.
    var isWritingUp = false {
        didSet {
            guard isWritingUp != oldValue, let writingButton else { return }
            if isWritingUp { writingButton.accessibilityTraits.insert(.selected) } else { writingButton.accessibilityTraits.remove(.selected) }
            CanvasMotion.fade(over: Motion.fadeIn) { [self] in
                light.alpha = isWritingUp ? 1 : 0
            }
        }
    }
    private let light = UIView()
    /// The button whose menu is out, or on its way back into it.
    private weak var openMenu: MenuButton?
    var hasMenuOut: Bool { openMenu != nil }
    /// Dismissed, and gone as soon as `openMenu` has closed.
    private(set) var isLeaving = false
    /// Fading out, with no menu left to wait for.
    private(set) var hasLeft = false

    /// Its buttons, from the left.
    var buttons: [UIButton] { row.subviews.compactMap { $0 as? UIButton } }
    /// What the color choices point at.
    var colorAnchor: UIView { colorButton ?? self }
    /// What something its menu brings up points at.
    var menuAnchor: UIView { moreButton ?? self }

    /// What it offers now.
    private(set) var offer: Offer

    init(offer: Offer, theme: Theme, availableWidth: CGFloat, onAction: @escaping @MainActor (SelectionAction) -> Void) {
        material = UIGlassEffect(style: .clear)
        material.isInteractive = true
        material.tintColor = theme.chrome.uiColor.withAlphaComponent(0.35)
        self.offer = offer
        self.theme = theme
        self.availableWidth = availableWidth
        self.onAction = onAction
        super.init(frame: .zero)
        accessibilityIdentifier = "Selection toolbar"
        tintColor = theme.ink.uiColor
        glass.cornerConfiguration = .capsule()
        addSubview(glass)
        glass.contentView.addSubview(row)
        edge.isUserInteractionEnabled = false
        edge.layer.cornerCurve = .continuous
        edge.layer.borderWidth = 1
        edge.layer.borderColor = theme.ink.uiColor.withAlphaComponent(theme.invertsMix ? 0.08 : 0.14).cgColor
        addSubview(edge)
        fill(with: offer)
    }

    /// Its buttons for `offer`, in place of any it has: a color taken or a
    /// strip lifted changes what they say, and the bar stays up.
    func fill(with offer: Offer) {
        self.offer = offer
        for view in row.subviews { view.removeFromSuperview() }
        length = Self.sideInset
        var groups = Self.groups(offer)
        let more = switch offer.subject {
        case .items, .resizing, .tape, .sticky, .foldedNote, .shape, .table, .row, .column: true
        case .nothing, .note: false
        }
        // A narrow window has room for fewer. The papers go into one button
        // first; then the last go, since More has every one of them.
        func needed() -> CGFloat {
            let buttons = groups.joined().count + (more ? 1 : 0)
            return CGFloat(buttons) * Self.buttonSize + CGFloat(groups.count - 1) * Self.dividerRoom + 2 * Self.sideInset
        }
        if needed() > availableWidth, let papers = groups.firstIndex(where: { $0.contains { $0.isPaper } }) {
            groups[papers] = [.papers(groups[papers])]
        }
        while needed() > availableWidth, groups.joined().count > 1 {
            groups[groups.count - 1].removeLast()
            groups.removeAll(where: \.isEmpty)
        }
        shown = groups.joined().map(\.name)
        for (index, group) in groups.enumerated() {
            if index > 0 { addDivider() }
            for item in group { addButton(item, colors: offer.colors) }
        }
        if more { addMenu(menu(offer, without: shown)) }
        length += Self.sideInset
        frame.size = CGSize(width: length, height: Self.buttonSize + 2 * Self.verticalInset)
    }

    /// The menu for `offer`, which may be out or closing: its button stays the
    /// one it was, for the glass to go back into.
    func refreshMenu(with offer: Offer) {
        self.offer = offer
        moreButton?.menu = menu(offer, without: shown)
    }

    private struct Swatch {
        let color: RGBA8
        var isChosen: Bool
        /// A sticky note, and not a bit of tape.
        let isNote: Bool
    }

    private struct Item {
        let name: String
        let icon: Icon
        let action: SelectionAction
        var destructive = false
        /// Drawn as the thing itself in the color, ringed when it is the one.
        var swatch: Swatch?
        /// Several in one button's menu, for a bar short of room.
        var choices: [Item] = []
        /// A switch, and which way it is; or the choice that is the one.
        var isOn: Bool?

        var isPaper: Bool { swatch != nil }

        static func papers(_ items: [Item]) -> Item {
            var swatch = (items.first { $0.swatch?.isChosen == true } ?? items[0]).swatch!
            swatch.isChosen = false
            return Item(name: "Color", icon: .palette, action: .paper(swatch.color), swatch: swatch, choices: items)
        }

        static func papers(_ paper: Offer.Paper, isNote: Bool) -> [Item] {
            paper.colors.map {
                Item(
                    name: $0.name, icon: .palette, action: .paper($0.color),
                    swatch: Swatch(color: $0.color, isChosen: $0.color == paper.chosen, isNote: isNote), isOn: $0.color == paper.chosen
                )
            }
        }

        static func color(_ part: TablePart, _ paper: Offer.Paper) -> Item {
            // The page may draw the color otherwise than it is kept.
            let colors = zip(TableLook.colors, paper.colors).map { kept, shown in
                Item(
                    name: kept.name, icon: .palette, action: .table(.color(part, kept.color)),
                    swatch: Swatch(color: shown.color, isChosen: shown.color == paper.chosen, isNote: false), isOn: shown.color == paper.chosen
                )
            }
            return Item(
                name: "Color", icon: .palette, action: .table(.color(part, nil)), swatch: paper.chosen.map { Swatch(color: $0, isChosen: false, isNote: false) },
                choices: [Item(name: "No color", icon: .remove, action: .table(.color(part, nil)), isOn: paper.chosen == nil)] + colors
            )
        }

        static func alignment(_ column: TableColumnID, _ now: TextAlignment) -> Item {
            let choices = [("Align left", Icon.alignLeft, TextAlignment.leading), ("Center", .alignCenter, .center), ("Align right", .alignRight, .trailing)].map {
                Item(name: $0.0, icon: $0.1, action: .table(.align(column, $0.2)), isOn: $0.2 == now)
            }
            return Item(name: "Alignment", icon: choices.first { $0.isOn == true }?.icon ?? .alignLeft, action: .table(.align(column, now)), choices: choices)
        }

        static let editLink = Item(name: "Edit link", icon: .link, action: .editLink)
        static let ask = Item(name: "Ask", icon: .ask, action: .ask)
        static let writing = Item(name: "Writing", icon: .writing, action: .writing)
        static let color = Item(name: "Color", icon: .palette, action: .colors)
        static let crop = Item(name: "Crop", icon: .crop, action: .crop)
        static let resize = Item(name: "Resize", icon: .resize, action: .resize)
        static let cut = Item(name: "Cut", icon: .cut, action: .cut)
        static let copy = Item(name: "Copy", icon: .copy, action: .copy)
        static let paste = Item(name: "Paste", icon: .paste, action: .paste)
        static let duplicate = Item(name: "Duplicate", icon: .duplicate, action: .duplicate)
        static let lock = Item(name: "Lock", icon: .lock, action: .lock)
        static let delete = Item(name: "Delete", icon: .trash, action: .delete, destructive: true)
    }

    /// The buttons in their groups, a divider between each two.
    private static func groups(_ offer: Offer) -> [[Item]] {
        let groups: [[Item]] = switch offer.subject {
        case .nothing:
            [offer.ask ? [.ask] : [],
             (offer.paste ? [.paste] : []) + [Item(name: "Deselect", icon: .close, action: .deselect)]]
        case .note:
            [[Item(name: "Keep as text", icon: .text, action: .keepAsText),
              Item(name: "Dismiss", icon: .close, action: .delete, destructive: true)]]
        case .items:
            [offer.editLink ? [.editLink] : [],
             offer.ask ? [.ask] : [],
             (offer.writing ? [.writing] : []) + (offer.colors.isEmpty ? [] : [.color]) + (offer.resize ? [.resize] : []) + (offer.crop ? [.crop] : []),
             (offer.cut ? [.cut] : []) + [.duplicate, .delete]]
        case .tape(let paper, let isLifted):
            [Item.papers(paper, isNote: false),
             [isLifted ? Item(name: "Hide", icon: .eyeOff, action: .lift(false)) : Item(name: "Show", icon: .eye, action: .lift(true)),
              .duplicate, .delete]]
        case .sticky(let paper, let types):
            [Item.papers(paper, isNote: true),
             (types ? [Item(name: "Type", icon: .text, action: .type)] : []) + [Item(name: "Fold", icon: .chevronUp, action: .fold(true)), .lock, .delete]]
        case .shape(let types, let hasWords):
            [types ? [Item(name: hasWords ? "Edit text" : "Add text", icon: .text, action: .type)] : [], [.duplicate, .lock, .delete]]
        case .table(let table):
            [[Item(name: "Header row", icon: .heading, action: .table(.header(!table.hasHeader)), isOn: table.hasHeader),
              Item(name: "Add a column", icon: .columnAfter, action: .table(.addColumn(at: table.columns)))]
                + (table.isWide ? [Item(name: "Fit to the page", icon: .fitWidth, action: .table(.fitPage))] : []),
             [.duplicate, .lock, .delete]]
        case .row(let row, let at, _, let paper):
            [[Item(name: "Add a row above", icon: .rowAbove, action: .table(.addRow(at: at))),
              Item(name: "Add a row below", icon: .rowBelow, action: .table(.addRow(at: at + 1)))],
             [.color(.row(row), paper), Item(name: "Fit the height", icon: .fitHeight, action: .table(.fit(.row(row))))],
             [Item(name: "Delete row", icon: .trash, action: .table(.delete(.row(row))), destructive: true)]]
        case .column(let column, let at, _, let paper, let alignment, let types):
            [[Item(name: "Add a column before", icon: .columnBefore, action: .table(.addColumn(at: at))),
              Item(name: "Add a column after", icon: .columnAfter, action: .table(.addColumn(at: at + 1)))],
             (types ? [.alignment(column, alignment)] : [])
                + [.color(.column(column), paper), Item(name: "Fit the width", icon: .fitWidth, action: .table(.fit(.column(column))))],
             [Item(name: "Delete column", icon: .trash, action: .table(.delete(.column(column))), destructive: true)]]
        case .foldedNote:
            [[Item(name: "Open", icon: .chevronDown, action: .fold(false)), .duplicate, .delete]]
        case .resizing:
            [(offer.cut ? [.cut] : []) + (offer.copy ? [.copy] : []) + [.duplicate, .delete]]
        }
        return groups.filter { !$0.isEmpty }
    }

    /// More: the three a hand wants most in a row, then the rest in their
    /// sections, and whatever the bar had no room for that is not here.
    private func menu(_ offer: Offer, without shown: [String]) -> UIMenu {
        func section(_ items: [Item], in row: Bool = false) -> UIMenu {
            UIMenu(options: .displayInline, preferredElementSize: row ? .medium : .large, children: items.map(element))
        }
        /// What the bar had no room for, and what a drag does, without one.
        let left = Self.groups(offer).joined().filter { !shown.contains($0.name) }
        switch offer.subject {
        case .row(let row, let at, let count, _):
            let part = TablePart.row(row)
            return UIMenu(title: "", children: [
                section(left.filter { !$0.destructive }),
                section((at > 0 ? [Item(name: "Move up", icon: .arrowUp, action: .table(.move(part, to: at - 1)))] : [])
                    + (at + 1 < count ? [Item(name: "Move down", icon: .arrowDown, action: .table(.move(part, to: at + 1)))] : [])),
                section([Item(name: "Delete row", icon: .trash, action: .table(.delete(part)), destructive: true)]),
            ].filter { !$0.children.isEmpty })
        case .column(let column, let at, let count, _, _, _):
            let part = TablePart.column(column)
            return UIMenu(title: "", children: [
                section(left.filter { !$0.destructive }),
                section((at > 0 ? [Item(name: "Move left", icon: .arrowLeft, action: .table(.move(part, to: at - 1)))] : [])
                    + (at + 1 < count ? [Item(name: "Move right", icon: .arrowRight, action: .table(.move(part, to: at + 1)))] : [])),
                section([Item(name: "Delete column", icon: .trash, action: .table(.delete(part)), destructive: true)]),
            ].filter { !$0.children.isEmpty })
        default: break
        }
        let more = ([.editLink] as [Item]).filter { _ in offer.editLink } + ([.ask] as [Item]).filter { _ in offer.ask } + ([.writing] as [Item]).filter { _ in offer.writing } + ([.color] as [Item]).filter { _ in !offer.colors.isEmpty }
            + ([.resize] as [Item]).filter { _ in offer.resize }
        let sections = [
            section((offer.cut ? [.cut] : []) + (offer.copy ? [.copy] : []) + [.duplicate], in: true),
            section(more.filter { !shown.contains($0.name) }),
            section(tableItems(offer, without: shown)),
            section(offer.paste ? [.paste] : []),
            section([
                Item(name: "Bring to front", icon: .toFront, action: .front),
                Item(name: "Send to back", icon: .toBack, action: .back),
            ]),
            UIMenu(options: .displayInline, children: offer.plies.isEmpty ? [] : [moving(to: offer.plies)]),
            tasks(offer),
            makes(offer),
            section((offer.crop && !shown.contains("Crop") ? [.crop] : [])
                + (offer.removeBackground ? [Item(name: "Remove background", icon: .removeBackground, action: .removeBackground)] : [])
                + (offer.lock && !shown.contains("Lock") ? [.lock] : [])),
            section([.delete]),
        ]
        return UIMenu(title: "", children: sections.filter { !$0.children.isEmpty })
    }

    /// What can be made of what is selected: a task, a card, an element, a
    /// shape, a file.
    private func makes(_ offer: Offer) -> UIMenu {
        var items: [UIMenuElement] = []
        if let tasks = offer.tasks, tasks.makes {
            items.append(action(Item(name: "Make task", icon: .checklist, action: .makeTask(eachLine: false))))
            items.append(UIDeferredMenuElement.uncached { [weak self] provide in
                MainActor.assumeIsolated {
                    let lines = tasks.lines()
                    guard let self, lines > 1 else { return provide([]) }
                    provide([self.action(Item(name: "Make \(lines) tasks, one for each line", icon: .checklist, action: .makeTask(eachLine: true)))])
                }
            })
        }
        if offer.copy {
            items.append(action(Item(name: "Make a card", icon: .cards, action: .makeCard)))
            items.append(action(Item(name: "Save as element", icon: .stamp, action: .saveElement)))
        }
        if offer.toShape { items.append(action(Item(name: "Turn into a shape", icon: .shapes, action: .toShape))) }
        if offer.export { items.append(action(Item(name: "Export", icon: .share, action: .export))) }
        return UIMenu(options: .displayInline, children: items)
    }

    /// What can be done to the tasks in what is selected.
    private func tasks(_ offer: Offer) -> UIMenu {
        var items: [UIMenuElement] = []
        if let tasks = offer.tasks, tasks.made > 0 {
            items.append(action(
                tasks.areDone ? Item(name: "Mark as not done", icon: .circle, action: .tick(false)) : Item(name: "Mark as done", icon: .check, action: .tick(true))
            ))
            items.append(days(tasks))
            items.append(action(Item(name: tasks.made == 1 ? "Remove task" : "Remove \(tasks.made) tasks", icon: .close, action: .removeTask)))
        }
        return UIMenu(options: .displayInline, children: items)
    }

    /// The days a task is given most, the calendar for any other, and none.
    private func days(_ tasks: Offer.Tasks) -> UIMenu {
        let today = TaskDay(Date())
        func day(_ name: String, _ day: TaskDay) -> UIAction {
            UIAction(title: name, subtitle: day.date.formatted(.dateTime.weekday(.wide).month(.abbreviated).day()), state: tasks.due == day ? .on : .off) { [onAction] _ in
                MainActor.assumeIsolated { onAction(.due(day)) }
            }
        }
        let quick = [("Today", today), ("Tomorrow", today.adding(days: 1)), ("Next week", today.nextWeek)]
        let isOther = tasks.due.map { due in !quick.contains { $0.1 == due } } ?? false
        let choose = UIAction(title: "Choose a day…", subtitle: isOther ? tasks.due?.words(from: today) : nil, state: isOther ? .on : .off) { [onAction] _ in
            MainActor.assumeIsolated { onAction(.chooseDay) }
        }
        let none = UIAction(title: "No day", state: .off) { [onAction] _ in MainActor.assumeIsolated { onAction(.due(nil)) } }
        return UIMenu(title: "Due day", subtitle: tasks.due?.words(from: today), image: UIImage(icon: .calendar), children: [
            UIMenu(options: .displayInline, children: quick.map(day)),
            UIMenu(options: .displayInline, children: tasks.due == nil ? [choose] : [choose, none]),
        ])
    }

    /// The page's layers but the one it is on, as they lie. One that takes
    /// nothing says why where it is.
    private func moving(to plies: [Ply]) -> UIMenu {
        UIMenu(title: "Move to layer", image: UIImage(icon: .layers), children: plies.map { [onAction] ply in
            UIAction(
                title: ply.name, subtitle: ply.isHidden ? "Hidden" : ply.isLocked ? "Locked" : nil, attributes: ply.takesWriting ? [] : .disabled
            ) { _ in MainActor.assumeIsolated { onAction(.move(ply.id)) } }
        })
    }

    private func tableItems(_ offer: Offer, without shown: [String]) -> [Item] {
        guard case .table(let table) = offer.subject else { return [] }
        return [Item(name: "Add a row", icon: .rowBelow, action: .table(.addRow(at: table.rows)))]
            + Self.groups(offer)[0].filter { !shown.contains($0.name) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("SelectionBar is created in code only") }

    override func layoutSubviews() {
        super.layoutSubviews()
        glass.frame = bounds
        edge.frame = bounds
        edge.layer.cornerRadius = bounds.height / 2
        row.frame = bounds
    }

    /// An item in a menu: what it does, or its own choices.
    private func element(_ item: Item) -> UIMenuElement {
        guard !item.choices.isEmpty else { return action(item) }
        return UIMenu(title: item.name, image: item.swatch.map(paper) ?? UIImage(icon: item.icon), children: item.choices.map(action))
    }

    private func action(_ item: Item) -> UIAction {
        var plain = item.swatch
        plain?.isChosen = false
        let image = item.destructive ? UIImage.deleting(item.icon) : plain.map(paper) ?? UIImage(icon: item.icon)
        return UIAction(title: item.name, image: image, attributes: item.destructive ? .destructive : [], state: item.isOn == true ? .on : .off) { [onAction] _ in
            MainActor.assumeIsolated { onAction(item.action) }
        }
    }

    private func configuration(_ icon: Icon, _ color: UIColor, marker: UIColor) -> UIButton.Configuration {
        var configuration = UIButton.Configuration.plain()
        configuration.image = UIImage(icon: icon)
        configuration.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(pointSize: 17, weight: .regular, scale: .medium)
            .applying(UIImage.SymbolConfiguration(paletteColors: [color, marker]))
        configuration.contentInsets = .zero
        configuration.baseForegroundColor = color
        return configuration
    }

    private func addButton(_ item: Item, colors: [RGBA8]) {
        if let swatch = item.swatch {
            addSwatch(item, swatch)
            return
        }
        if !item.choices.isEmpty {
            addMenu(UIMenu(title: "", children: item.choices.map(action)), item.icon, item.name, value: item.choices.first { $0.isOn == true }?.name)
            return
        }
        // macaron: one-off UIKit’s destructive color marks the icon-only Delete action.
        let color = item.destructive ? .systemRed : theme.ink.uiColor
        let marker = item.destructive ? color.withAlphaComponent(0.28) : theme.marker.uiColor
        let button = UIButton(configuration: configuration(item.icon, color, marker: marker))
        button.addAction(action(item), for: .primaryActionTriggered)
        button.accessibilityLabel = item.name
        if item.isOn == true {
            button.configuration?.background.backgroundColor = theme.accent.uiColor.withAlphaComponent(theme.invertsMix ? 0.24 : 0.16)
            button.configuration?.background.backgroundInsets = NSDirectionalEdgeInsets(top: 3, leading: 3, bottom: 3, trailing: 3)
            button.configuration?.cornerStyle = .capsule
            button.accessibilityTraits.insert(.selected)
        }
        place(button)
        if case .writing = item.action {
            writingButton = button
            light.alpha = 0
            light.isUserInteractionEnabled = false
            light.backgroundColor = theme.accent.uiColor.withAlphaComponent(theme.invertsMix ? 0.24 : 0.16)
            light.frame = button.frame.insetBy(dx: 1, dy: 1)
            light.layer.cornerRadius = light.bounds.height / 2
            row.insertSubview(light, belowSubview: button)
        }
        if case .colors = item.action {
            colorButton = button
            show(colors)
        }
    }

    /// A thing's own paper, in one of its colors.
    private func addSwatch(_ item: Item, _ swatch: Swatch) {
        var configuration = UIButton.Configuration.plain()
        configuration.contentInsets = .zero
        configuration.image = paper(swatch)
        guard !item.choices.isEmpty else {
            let button = UIButton(configuration: configuration)
            button.addAction(action(item), for: .primaryActionTriggered)
            button.accessibilityLabel = item.name
            if swatch.isChosen { button.accessibilityTraits.insert(.selected) }
            place(button)
            return
        }
        let button = MenuButton(configuration: configuration)
        button.onMenu = { [weak self, weak button] isOut in self?.menu(of: button, isOut: isOut) }
        button.willAsk = { [weak self] in self?.thicken() }
        button.menu = UIMenu(title: "", children: item.choices.map(action))
        button.showsMenuAsPrimaryAction = true
        button.accessibilityLabel = item.name
        button.accessibilityValue = item.choices.first { $0.swatch?.isChosen == true }?.name
        place(button)
    }

    /// A bit of tape, or a sticky note, with a ring round the one the thing
    /// has.
    private func paper(_ swatch: Swatch) -> UIImage {
        let bounds = CGRect(x: 0, y: 0, width: 36, height: swatch.isNote ? 36 : 28)
        let paper = swatch.isNote ? bounds.insetBy(dx: 5, dy: 5) : bounds.insetBy(dx: 5, dy: 6)
        /// The paper's edge, `out` past it all round.
        func edge(_ out: CGFloat) -> UIBezierPath {
            let rect = paper.insetBy(dx: -out, dy: -out)
            guard swatch.isNote else { return UIBezierPath(roundedRect: rect, cornerRadius: TapeLook.radius + out) }
            return UIBezierPath(cgPath: StickyLook.outline(
                width: rect.width, height: rect.height, radius: 4 + out, curl: 8 + out, by: CGAffineTransform(translationX: rect.minX, y: rect.minY)
            ))
        }
        return UIGraphicsImageRenderer(bounds: bounds).image { renderer in
            swatch.color.uiColor.setFill()
            edge(0).fill()
            renderer.cgContext.setLineWidth(1)
            theme.ink.uiColor.withAlphaComponent(0.2).setStroke()
            edge(-0.5).stroke()
            guard swatch.isChosen else { return }
            let ring = edge(3.25)
            ring.lineWidth = 1.5
            theme.ink.uiColor.setStroke()
            ring.stroke()
        }.withRenderingMode(.alwaysOriginal)
    }

    private func addMenu(_ menu: UIMenu, _ icon: Icon = .more, _ name: String = "More", value: String? = nil) {
        let button = MenuButton(configuration: configuration(icon, theme.ink.uiColor, marker: theme.marker.uiColor))
        button.onMenu = { [weak self, weak button] isOut in self?.menu(of: button, isOut: isOut) }
        button.willAsk = { [weak self] in self?.thicken() }
        button.menu = menu
        button.showsMenuAsPrimaryAction = true
        button.accessibilityLabel = name
        button.accessibilityValue = value
        if name == "More" { moreButton = button }
        place(button)
    }

    private func place(_ button: UIButton) {
        button.frame = CGRect(x: length, y: Self.verticalInset, width: Self.buttonSize, height: Self.buttonSize)
        length += Self.buttonSize
        row.addSubview(button)
    }

    private func addDivider() {
        let divider = UIView(frame: CGRect(
            x: length + (Self.dividerRoom - 1) / 2, y: Self.verticalInset + (Self.buttonSize - Self.dividerHeight) / 2,
            width: 1, height: Self.dividerHeight
        ))
        divider.backgroundColor = theme.ink.uiColor.withAlphaComponent(0.14)
        length += Self.dividerRoom
        row.addSubview(divider)
    }

    /// Color's button wears the selection's own color, as the page draws
    /// it, and a wheel of them for a selection in more than one.
    func show(_ colors: [RGBA8]) {
        guard let colorButton, let first = colors.first else { return }
        colorButton.configuration?.image = colors.count == 1 ? dot(first) : wheel()
    }

    private static let dotSize: CGFloat = 24

    private func dot(_ color: RGBA8) -> UIImage {
        picture(chevron: (Theme.contrast(color, theme.paper) >= Theme.contrast(color, theme.ink) ? theme.paper : theme.ink).uiColor) { context, circle in
            context.setFillColor(color.uiColor.cgColor)
            context.fill(circle)
        }
    }

    private func wheel() -> UIImage {
        // macaron: one-off The wheel stands for every color, so it is none of the theme's.
        let hues = (0...12).map { UIColor(hue: CGFloat($0) / 12, saturation: 0.75, brightness: 0.95, alpha: 1).cgColor }
        return picture(chevron: theme.ink.uiColor) { context, circle in
            let gradient = CAGradientLayer()
            gradient.type = .conic
            gradient.startPoint = CGPoint(x: 0.5, y: 0.5)
            gradient.endPoint = CGPoint(x: 0.5, y: 0)
            gradient.colors = hues
            gradient.frame = circle
            gradient.render(in: context)
        }
    }

    private func picture(chevron: UIColor, fill: (CGContext, CGRect) -> Void) -> UIImage {
        let bounds = CGRect(x: 0, y: 0, width: Self.dotSize, height: Self.dotSize)
        let circle = bounds.insetBy(dx: 0.5, dy: 0.5)
        return UIGraphicsImageRenderer(bounds: bounds).image { renderer in
            let context = renderer.cgContext
            context.saveGState()
            context.addEllipse(in: circle)
            context.clip()
            fill(context, bounds)
            context.restoreGState()
            context.setStrokeColor(theme.ink.uiColor.withAlphaComponent(0.2).cgColor)
            context.setLineWidth(1)
            context.strokeEllipse(in: circle)
            context.setStrokeColor(chevron.withAlphaComponent(0.8).cgColor)
            context.setLineWidth(1.5)
            context.setLineCap(.round)
            context.setLineJoin(.round)
            context.addLines(between: [
                CGPoint(x: bounds.midX - 3, y: bounds.midY - 1.25), CGPoint(x: bounds.midX, y: bounds.midY + 1.75),
                CGPoint(x: bounds.midX + 3, y: bounds.midY - 1.25),
            ])
            context.strokePath()
        }.withRenderingMode(.alwaysOriginal)
    }

    func appear() {
        row.alpha = 0
        edge.alpha = 0
        CanvasMotion.animate(on: Motion.arrive) {
            self.glass.effect = self.material
            self.row.alpha = 1
            self.edge.alpha = 1
        }
    }

    /// A menu's glass closes back into the button it came out of, so the bar
    /// stays until it has. A choice in a menu dismisses the bar while the
    /// menu is still closing, and the bar used to go at once, taking the
    /// button out of the window under it. That is the likely source of the
    /// clear glass circle left in the top left corner on iPadOS 27 (the
    /// maintainer, 2026-12-22); iPadOS 26.2 clears it away, so only the
    /// iPad can confirm it.
    func dismiss() {
        guard !isLeaving else { return }
        isLeaving = true
        isUserInteractionEnabled = false
        if let openMenu {
            openMenu.contextMenuInteraction?.dismissMenu()
        } else {
            leave()
        }
    }

    func menu(of button: MenuButton?, isOut: Bool) {
        if isOut {
            openMenu = button
            // The glass goes into the menu, and its edge would be left round nothing.
            if button != nil { CanvasMotion.fade(over: Motion.fadeOut) { self.edge.alpha = 0 } }
        } else if openMenu === button {
            openMenu = nil
            if isLeaving { return leave() }
            glass.effect = material
            CanvasMotion.fade(over: Motion.fadeOut) { self.edge.alpha = 1 }
        }
    }

    /// A menu is made of the glass it comes out of, and one of clear glass is
    /// dark whatever the page is.
    private func thicken() {
        let regular = UIGlassEffect(style: .regular)
        regular.isInteractive = true
        glass.effect = regular
    }

    private func leave() {
        hasLeft = true
        CanvasMotion.fade(over: Motion.fadeOut) {
            self.glass.effect = nil
            self.row.alpha = 0
            self.edge.alpha = 0
        } completion: { _ in
            self.removeFromSuperview()
        }
    }
}

/// A button that says when its menu comes out, and when it has closed all
/// the way back.
final class MenuButton: UIButton {
    var onMenu: (@MainActor (_ isOut: Bool) -> Void)?
    /// Its menu is asked for, and nothing of it is there yet.
    var willAsk: (@MainActor () -> Void)?

    override func contextMenuInteraction(
        _ interaction: UIContextMenuInteraction, configurationForMenuAtLocation location: CGPoint
    ) -> UIContextMenuConfiguration? {
        willAsk?()
        return super.contextMenuInteraction(interaction, configurationForMenuAtLocation: location)
    }

    override func contextMenuInteraction(
        _ interaction: UIContextMenuInteraction,
        willDisplayMenuFor configuration: UIContextMenuConfiguration,
        animator: (any UIContextMenuInteractionAnimating)?
    ) {
        super.contextMenuInteraction(interaction, willDisplayMenuFor: configuration, animator: animator)
        onMenu?(true)
    }

    override func contextMenuInteraction(
        _ interaction: UIContextMenuInteraction,
        willEndFor configuration: UIContextMenuConfiguration,
        animator: (any UIContextMenuInteractionAnimating)?
    ) {
        super.contextMenuInteraction(interaction, willEndFor: configuration, animator: animator)
        guard let animator else {
            onMenu?(false)
            return
        }
        animator.addCompletion { [weak self] in self?.onMenu?(false) }
    }
}
