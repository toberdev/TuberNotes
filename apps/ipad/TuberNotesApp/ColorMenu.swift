import SwiftUI
import TNEditor
import TNModel

/// What a window's color menu is doing: the color being made, the one being
/// carried, and what can be undone (`Docs/Contract.md`, *The palettes are the
/// person's, and every tool draws from them*). The colors themselves are
/// `ColorBook`'s, and nothing here is one until it is added.
@MainActor @Observable
final class ColorMenu {
    /// A color being mixed, and what becomes of it.
    struct Making: Equatable {
        enum Goal: Equatable {
            case add(ColorPalette.ID)
            /// One that is kept already, in its place.
            case edit(ToolColor, ColorBook.Place)
            /// How the highlighter lays one.
            case highlight(ToolColor)
        }

        let goal: Goal
        var mix: ColorMix
        /// The highlight worked out for the color, and not one a person set.
        var isAutomatic = false
    }

    /// Where a color is seen, and can be picked up and let go.
    enum Site: Hashable {
        case toolbar
        /// The color in hand, after the toolbar's.
        case loose
        /// The toolbar's again, over the menu's palettes.
        case strip
        case menu(ColorPalette.ID)
        case box(ColorPalette.ID)

        var isInMenu: Bool {
            switch self {
            case .strip, .menu: true
            case .toolbar, .loose, .box: false
            }
        }

        var place: ColorBook.Place? {
            switch self {
            case .toolbar, .strip: .toolbar
            case .loose: nil
            case .menu(let id), .box(let id): .palette(id)
            }
        }
    }

    /// What letting go would do.
    enum Target: Equatable {
        /// Put it there, before what is there now.
        case slot(Site, Int)
        /// The toolbar has no room for it.
        case full
        /// Take it out of where it came from.
        case away
        /// Nothing.
        case back
    }

    struct Carried: Equatable {
        let color: ToolColor
        let from: Site
        var target = Target.back
        /// Let go, and on its way to its place.
        var isLanding = false
    }

    struct Notice: Identifiable, Equatable {
        let id = UUID()
        let words: String
        /// What undoing puts back, and what it is undone from.
        var undo: (before: ColorRecord, after: ColorRecord)?

        static func == (a: Notice, b: Notice) -> Bool { a.id == b.id }
    }

    let book: ColorBook
    private(set) var making: Making?
    private(set) var carried: Carried?
    /// The toolbar's colors are being chosen: a tap in the menu puts one there
    /// or takes it off, and none is taken into the hand.
    private(set) var isChoosing = false
    /// Where the last one was taken off while choosing, for the next to go.
    private(set) var gap: Int?
    private(set) var notice: Notice?
    /// How many menus are up: a notice is said in one that is.
    private(set) var menusUp = 0
    /// The editor (`EditorViewModel.session`) whose toolbar is to open the menu:
    /// the eyedropper that was asked for from it is put away, or a color in the
    /// box is to be changed.
    var wanted: UUID?
    @ObservationIgnored let floor = ColorFloor()
    /// A finger is on a color to pick it up, and letting go of it is no tap: a
    /// button hears the end of a touch whatever a recognizer made of it.
    @ObservationIgnored var isPressing = false
    @ObservationIgnored private var isPicking = false

    init(book: ColorBook) { self.book = book }

    // MARK: The menu

    func cameUp() {
        menusUp += 1
        isPicking = false
    }

    /// Put away: what was being made goes with it, unless it waits for the
    /// eyedropper.
    func wentAway() {
        menusUp -= 1
        if !isPicking { making = nil }
        stopChoosing()
        // Said already, where the menu was.
        notice = nil
    }

    func make(_ goal: Making.Goal, from color: ToolColor) {
        switch goal {
        case .add, .edit: making = Making(goal: goal, mix: ColorMix(color))
        case .highlight(let color):
            making = Making(goal: goal, mix: ColorMix(book.highlight(of: color)), isAutomatic: book.ownHighlight(of: color) == nil)
        }
    }

    func stopMaking() { making = nil }

    func mix(_ change: (inout ColorMix) -> Void) {
        guard making != nil else { return }
        change(&making!.mix)
        making!.isAutomatic = false
    }

    /// The highlight back to the one worked out for the color.
    func mixAutomatic() {
        guard case .highlight(let color) = making?.goal else { return }
        making!.mix.pick(ToolColor(rgba: InkEngine.highlight(color.rgba)))
        making!.isAutomatic = true
    }

    /// The eyedropper out, for the color being made. The menu closes for it and
    /// comes back with what was picked, or as it was.
    func pickFromPage(with editor: EditorViewModel) -> Bool {
        isPicking = editor.beginColorPick { [weak self] color in
            guard let self else { return }
            if let color { mix { $0.pick(color) } }
            wanted = editor.session
        }
        return isPicking
    }

    /// Keeps what was made. The hand takes it, or goes on with it when it had
    /// the color this was.
    func keep(with editor: EditorViewModel, for use: ColorUse) {
        guard let making else { return }
        let color = making.mix.color
        switch making.goal {
        case .add(let palette):
            book.add(color, to: palette)
            use.take(color, with: editor)
        case .edit(let old, let place):
            let wasHeld = use.holds(old, with: editor)
            book.replace(old, with: color, in: place)
            if wasHeld { use.take(color, with: editor) }
            self.making = nil
        case .highlight(let color):
            book.setHighlight(making.isAutomatic ? nil : making.mix.color, of: color)
            self.making = nil
        }
    }

    // MARK: Changes that can be undone

    /// Does `change`, and offers to undo it for as long as nothing else is
    /// changed.
    func doing(_ change: () -> String?) {
        let before = book.record
        guard let words = change(), book.record != before else { return }
        notice = Notice(words: words, undo: (before, book.record))
    }

    func say(_ words: String) { notice = Notice(words: words) }

    var canUndo: Bool { notice?.undo.map { $0.after == book.record } ?? false }

    func undo() {
        guard canUndo, let undo = notice?.undo else { return }
        book.adopt(undo.before)
        notice = nil
        gap = nil
    }

    func dismiss(_ notice: Notice) { if self.notice == notice { self.notice = nil } }

    func delete(_ palette: ColorPalette) {
        doing {
            book.removePalette(palette.id)
            return "Deleted \(palette.name)"
        }
    }

    func putOnToolbar(_ color: ToolColor, at index: Int? = nil) {
        if !book.putOnToolbar(color, at: index) { say("The toolbar has room for seven") }
    }

    func takeOffToolbar(_ color: ToolColor) {
        doing { book.takeOffToolbar(color).map { "Off the toolbar, and kept in \($0)" } ?? "Off the toolbar" }
    }

    func takeOut(_ color: ToolColor, of palette: ColorPalette.ID) {
        doing {
            book.remove(color, from: palette)
            return "Color removed"
        }
    }

    // MARK: Choosing the toolbar's

    func chooseForToolbar() { isChoosing = true }

    func stopChoosing() { (isChoosing, gap) = (false, nil) }

    /// Off the toolbar, or onto it: where the last one came off, and otherwise
    /// at its end. So one tap and another change a color for another in its
    /// place. Only what a tap back wouldn't put right is said.
    func choose(_ color: ToolColor) {
        if let at = book.toolbar.firstIndex(where: { $0.color == color }) {
            doing { book.takeOffToolbar(color).map { "Kept in \($0)" } }
            gap = at
        } else if book.putOnToolbar(color, at: gap) {
            gap = nil
        } else {
            say("The toolbar has room for seven")
        }
    }

    // MARK: Carrying one

    /// The colors at `site` as they stand, or would if the one in hand were let
    /// go, with nil for the place it would take.
    func shown(at site: Site, _ colors: [ToolColor]) -> [ToolColor?] {
        var shown: [ToolColor?] = colors
        guard let carried, !carried.isLanding else {
            if site == .strip, let gap { shown.insert(nil, at: min(gap, shown.count)) }
            return shown
        }
        let isHome = site.place != nil && site.place == carried.from.place
        switch carried.target {
        case .slot(let over, let index):
            // On the toolbar what is carried from a palette is there too, and
            // into a palette what is on the toolbar.
            let isCopied = (over.place == .toolbar) != (carried.from.place == .toolbar)
            if over.place == site.place || (isHome && !isCopied) { shown.removeAll { $0 == carried.color } }
            // Over either of the toolbar's, there is room made on both.
            if over == site || over.place == .toolbar && site.place == .toolbar { shown.insert(nil, at: min(index, shown.count)) }
        case .away:
            if isHome { shown.removeAll { $0 == carried.color } }
        case .back, .full:
            if site == carried.from, let at = colors.firstIndex(of: carried.color) { shown[at] = nil }
        }
        return shown
    }

    func lift(_ color: ToolColor, from site: Site) { carried = Carried(color: color, from: site) }

    func carry(over target: Target) {
        guard let carried, !carried.isLanding, carried.target != target else { return }
        gap = nil
        self.carried!.target = target
    }

    /// Lets go. Where it lands, or nil when it is gone.
    func letGo() -> (site: Site, index: Int)? {
        guard let carried else { return nil }
        self.carried!.isLanding = true
        let color = carried.color
        switch carried.target {
        case .slot(let site, let index):
            switch (carried.from.place, site.place) {
            case (_, .toolbar): book.putOnToolbar(color, at: index)
            case (.palette(let from), .palette(let to)): book.move(color, from: from, to: to, at: index)
            case (_, .palette(let to)): book.add(color, to: to, at: index)
            case (_, nil): break
            }
            return (site, index)
        case .away:
            switch carried.from.place {
            case .toolbar: takeOffToolbar(color)
            case .palette(let id): takeOut(color, of: id)
            case nil: break
            }
            return nil
        case .full:
            say("The toolbar has room for seven")
            return home(of: carried)
        case .back:
            return home(of: carried)
        }
    }

    private func home(of carried: Carried) -> (site: Site, index: Int)? {
        guard let place = carried.from.place else { return (carried.from, 0) }
        return book.colors(in: place).firstIndex { $0.color == carried.color }.map { (carried.from, $0) }
    }

    /// It is down, and is seen where it lies.
    func landed() { carried = nil }

    /// Whether the one at `site` is still on its way there.
    func isLanding(_ color: ToolColor, at site: Site) -> Bool {
        guard let carried, carried.isLanding, carried.color == color else { return false }
        return if case .slot(let over, _) = carried.target { over == site } else { carried.from == site }
    }
}

/// What the colors are for: which tool or thing takes one, how it shows them,
/// and which it is in already.
enum ColorUse: Equatable {
    /// The tool in hand.
    case hand
    /// What a lasso took, or a tapped object.
    case selection
    /// The text tool, from its own popover.
    case text
    /// A selected shape's fill, and its border or an arrow.
    case fill, line

    @MainActor func holds(_ color: ToolColor, with editor: EditorViewModel) -> Bool {
        switch self {
        case .hand, .text: editor.tool.held == color
        case .selection: editor.isSelection(in: color)
        case .fill: editor.styled?.layer.shape?.fill == color.rgba
        case .line: (editor.styled?.layer.shape?.border ?? editor.styled?.layer.arrow?.color) == color.rgba
        }
    }

    /// The color to start making another from.
    @MainActor func current(with editor: EditorViewModel) -> ToolColor? {
        switch self {
        case .hand, .text: editor.tool.held
        case .selection: editor.selectionColoring?.current
        case .fill: (editor.styled?.layer.shape?.fill).map(ToolColor.init(rgba:))
        case .line: (editor.styled?.layer.shape?.border ?? editor.styled?.layer.arrow?.color).map(ToolColor.init(rgba:))
        }
    }

    /// Read again at the tap: another tool can be taken in the same turn, and
    /// then there is nothing to take a color.
    @MainActor func take(_ color: ToolColor, with editor: EditorViewModel) {
        switch self {
        case .hand: if editor.tool.color != nil { editor.setColor(color) }
        case .text: if case .text = editor.tool { editor.hold(color) }
        case .selection: editor.colorSelection(color)
        case .fill: editor.restyle(.fill(color.rgba))
        case .line: editor.restyle(.color(color.rgba))
        }
    }

    @MainActor func shows(_ color: ToolColor, with editor: EditorViewModel) -> RGBA8 {
        switch self {
        case .hand, .text: editor.shows(color).rgba
        case .selection: editor.showsOnSelection(color).rgba
        case .fill: editor.shows(fill: color.rgba)
        case .line: editor.pageAppearance.draws(color.rgba)
        }
    }

    /// Whether it is the highlighter that lays them.
    @MainActor func isHighlighting(_ editor: EditorViewModel) -> Bool {
        switch self {
        case .hand: editor.tool.isHighlighter
        case .selection: editor.selectionColoring?.areHighlights == true
        case .text, .fill, .line: false
        }
    }

    /// Whether what it colors is read: writing and words, and not a fill, a
    /// highlight or a strip of tape.
    @MainActor func isRead(_ editor: EditorViewModel) -> Bool {
        switch self {
        case .hand: editor.tool.isPen
        case .selection: !isHighlighting(editor)
        case .text: true
        case .fill, .line: false
        }
    }

    /// Whether the menu goes once a color is taken. It stays for a selection or
    /// a shape, to try another against it.
    var closesOnTake: Bool { self == .hand || self == .text }
}

extension RGBA8 {
    /// What the system calls the color, for VoiceOver.
    var spoken: String { UIColor(color).accessibilityName }
}

extension ToolColor {
    /// Its name, for VoiceOver: its own, or what the system calls it.
    var spoken: String { name ?? rgba.spoken }
}
