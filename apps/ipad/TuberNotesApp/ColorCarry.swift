import SwiftUI
import TNCore
import TNEditor
import TNModel
import UIKit

/// Where the window's colors lie, for one that is picked up and let go: the
/// toolbar's run, each palette's grid, and the menus and boxes round them. They
/// are in different presentations, so each is found by the view behind it and
/// not by a coordinate space they share.
@MainActor
final class ColorFloor {
    /// How they lie: along a run, or in rows of so many.
    enum Shape: Equatable {
        case row, column
        case grid(Int)

        /// How many are side by side before the next row.
        var columns: Int {
            switch self {
            case .row: 1000
            case .column: 1
            case .grid(let columns): columns
            }
        }
    }

    /// A run or a grid of them, a cell to a color.
    struct Ground {
        weak var view: UIView?
        var shape: Shape
        /// How far round it still counts as over it.
        var reach: UIEdgeInsets

        /// The cell at `point` of the window, however far off it is.
        @MainActor func index(at point: CGPoint) -> Int? {
            guard let view else { return nil }
            let point = view.convert(point, from: nil)
            let column = min(max(Int(point.x / ColorCell.side), 0), shape.columns - 1)
            let row = shape == .row ? 0 : max(Int(point.y / ColorCell.side), 0)
            return row * shape.columns + column
        }

        /// The middle of a cell, in the window.
        @MainActor func center(of index: Int) -> CGPoint? {
            guard let view, view.window != nil else { return nil }
            let cell = ColorCell.side, columns = shape.columns
            return view.convert(CGPoint(x: (CGFloat(index % columns) + 0.5) * cell, y: (CGFloat(index / columns) + 0.5) * cell), to: nil)
        }

        /// Whether `point` is over it, in the part of it that is seen.
        @MainActor func contains(_ point: CGPoint) -> Bool {
            guard let view, view.window != nil else { return false }
            let area = view.convert(view.bounds.inset(by: reach), to: nil)
            guard area.contains(point) else { return false }
            guard let scroll = view.scroller else { return true }
            let seen = scroll.convert(scroll.bounds, to: nil)
            // Round the toolbar's run there is more toolbar, and past a menu's
            // edge there is the page.
            if case .grid = shape { return seen.contains(point) }
            return seen.inset(by: reach).contains(point)
        }
    }

    /// By the view that says so, and not by the site: as one notebook goes and
    /// another comes, two toolbars are up, and the one that goes speaks last.
    private var known: [UUID: (site: ColorMenu.Site, ground: Ground, order: Int)] = [:]
    private var order = 0
    /// The menus and the boxes, over which a color let go stays where it was.
    var covers: [UUID: Cover] = [:]

    func put(_ ground: Ground, at site: ColorMenu.Site, by id: UUID) {
        order += 1
        known[id] = (site, ground, known[id]?.order ?? order)
    }

    func take(_ id: UUID) { known[id] = nil }

    /// The one that came up last at each site, of those in a window.
    var grounds: [ColorMenu.Site: Ground] {
        known.values.filter { $0.ground.view?.window != nil }.sorted { $0.order < $1.order }.reduce(into: [:]) { $0[$1.site] = $1.ground }
    }

    struct Cover {
        weak var view: UIView?
    }

    /// The color and its place under `point`, of those in `sites`.
    func color(at point: CGPoint, in sites: (ColorMenu.Site) -> Bool, of menu: ColorMenu, loose: ToolColor?) -> (site: ColorMenu.Site, index: Int, color: ToolColor)? {
        for (site, ground) in grounds where sites(site) {
            guard let view = ground.view, view.window != nil, view.convert(view.bounds, to: nil).contains(point), ground.contains(point), let index = ground.index(at: point)
            else { continue }
            let colors = site.place.map { menu.shown(at: site, menu.book.colors(in: $0).map(\.color)) } ?? [loose]
            if colors.indices.contains(index), let color = colors[index] { return (site, index, color) }
        }
        return nil
    }

    /// What letting `carried` go at `point` would do.
    func target(at point: CGPoint, for carried: ColorMenu.Carried, in book: ColorBook) -> ColorMenu.Target {
        // The menu is over the page and the box, and the box over the page.
        let order = grounds.filter { $0.key != .loose && $0.value.contains(point) }.sorted { rank($0.key) < rank($1.key) }
        if let (site, ground) = order.first, let place = site.place, let index = ground.index(at: point) {
            let there = book.colors(in: place).map(\.color)
            let isIn = there.contains(carried.color)
            if place == .toolbar {
                guard isIn || book.hasRoomOnToolbar else { return .full }
            } else if isIn, place != carried.from.place {
                return .back
            }
            return .slot(site, min(index, there.count - (isIn ? 1 : 0)))
        }
        let isCovered = covers.values.contains { cover in
            guard let view = cover.view, view.window != nil else { return false }
            return view.convert(view.bounds, to: nil).contains(point)
        }
        return isCovered || carried.from == .loose ? .back : .away
    }

    private func rank(_ site: ColorMenu.Site) -> Int {
        switch site {
        case .menu, .strip: 0
        case .box: 1
        case .toolbar, .loose: 2
        }
    }
}

extension UIView {
    /// The scroll view it is in, when that scrolls.
    fileprivate var scroller: UIScrollView? {
        sequence(first: superview, next: { $0?.superview }).lazy.compactMap { $0 as? UIScrollView }.first
    }
}

/// The view behind a run or a grid of colors, which says where they are.
struct ColorGround: UIViewRepresentable {
    let site: ColorMenu.Site
    let floor: ColorFloor
    var shape = ColorFloor.Shape.row
    var reach = UIEdgeInsets.zero

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        floor.put(ColorFloor.Ground(view: view, shape: shape, reach: reach), at: site, by: context.coordinator.id)
    }

    func makeCoordinator() -> ColorSpot { ColorSpot(floor) }
    static func dismantleUIView(_ view: UIView, coordinator: ColorSpot) { coordinator.floor.take(coordinator.id) }
}

/// The view behind a menu or a box, which covers the page.
struct ColorCover: UIViewRepresentable {
    let floor: ColorFloor

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        floor.covers[context.coordinator.id] = ColorFloor.Cover(view: view)
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {}
    func makeCoordinator() -> ColorSpot { ColorSpot(floor) }
    static func dismantleUIView(_ view: UIView, coordinator: ColorSpot) { coordinator.floor.covers[coordinator.id] = nil }
}

/// Which of the floor's views one is, for as long as it is up.
@MainActor final class ColorSpot {
    let id = UUID()
    let floor: ColorFloor
    init(_ floor: ColorFloor) { self.floor = floor }
}

// MARK: - Picking one up

/// Picks a color up: a finger or the Pencil held on one for a fifth of a second,
/// and then moved. Moved sooner it is a scroll, or the toolbar being carried, and
/// let go without moving it is the color's own menu.
///
/// UIKit's, because it goes on over the page and the toolbar, outside the menu
/// it began in, and because a color that leaves its place would take a gesture
/// of its own with it.
struct ColorLift: UIGestureRecognizerRepresentable {
    let menu: ColorMenu
    /// What they are for.
    let use: ColorUse
    let editor: EditorViewModel
    let theme: Theme
    let reducesMotion: Bool
    /// Which of the colors under it are this view's.
    let isMine: (ColorMenu.Site) -> Bool
    let take: (ToolColor) -> Void
    let edit: (ToolColor, ColorMenu.Site) -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Lifter { Lifter() }

    func makeUIGestureRecognizer(context: Context) -> UILongPressGestureRecognizer {
        let press = UILongPressGestureRecognizer()
        press.minimumPressDuration = 0.2
        press.delegate = context.coordinator
        context.coordinator.lift = self
        return press
    }

    func updateUIGestureRecognizer(_ press: UILongPressGestureRecognizer, context: Context) { context.coordinator.lift = self }

    func handleUIGestureRecognizerAction(_ press: UILongPressGestureRecognizer, context: Context) {
        let lifter = context.coordinator
        switch press.state {
        case .began: lifter.begin(press)
        case .changed: lifter.move(to: press.location(in: nil))
        case .ended: lifter.end(on: press)
        case .cancelled, .failed: lifter.cancel()
        default: break
        }
    }

    @MainActor
    final class Lifter: NSObject, UIGestureRecognizerDelegate, UIEditMenuInteractionDelegate {
        var lift: ColorLift?
        private var ghost: ColorGhost?
        private var held: (site: ColorMenu.Site, index: Int, color: ToolColor)?
        private var start = CGPoint.zero
        /// The finger, and when it came down. By its own times and not by when
        /// the app gets to them: a busy one hears late of a hold, and right
        /// after of its end.
        private weak var touch: UITouch?
        private var down: TimeInterval = 0
        private var hasMoved = false
        private var finger = CGPoint.zero
        private var link: CADisplayLink?
        private var editMenu: UIEditMenuInteraction?
        private var pressed: (site: ColorMenu.Site, color: ToolColor)?

        /// How far it goes before it is being carried.
        private static let slop: CGFloat = 6
        /// Let go sooner than this, a press that did not move was a slow tap.
        private static let tap: TimeInterval = 0.45

        private func found(at point: CGPoint) -> (site: ColorMenu.Site, index: Int, color: ToolColor)? {
            guard let lift else { return nil }
            return lift.menu.floor.color(at: point, in: lift.isMine, of: lift.menu, loose: lift.editor.looseColor)
        }

        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            guard lift?.menu.carried == nil, found(at: touch.location(in: nil)) != nil else { return false }
            (self.touch, down) = (touch, touch.timestamp)
            return true
        }

        /// A button under it has the touch from the start, and would keep it. What
        /// scrolls and what carries the toolbar are the other way about: whichever
        /// begins first has it alone.
        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            !(other is UIPanGestureRecognizer)
        }

        func begin(_ press: UILongPressGestureRecognizer) {
            let point = press.location(in: nil)
            guard let lift, let window = press.view?.window, let found = found(at: point),
                  let center = lift.menu.floor.grounds[found.site]?.center(of: found.index)
            else { return }
            (held, start, finger, hasMoved) = (found, point, point, false)
            lift.menu.isPressing = true
            let ghost = ColorGhost(color: lift.use.shows(found.color, with: lift.editor), theme: lift.theme, reducesMotion: lift.reducesMotion)
            ghost.center = center
            window.addSubview(ghost)
            ghost.rise()
            self.ghost = ghost
            lift.menu.lift(found.color, from: found.site)
        }

        func move(to point: CGPoint) {
            finger = point
            guard ghost != nil else { return }
            if !hasMoved {
                guard hypot(point.x - start.x, point.y - start.y) > Self.slop else { return }
                hasMoved = true
                let link = CADisplayLink(target: self, selector: #selector(tick))
                link.add(to: .main, forMode: .common)
                self.link = link
            }
            follow()
        }

        private func follow() {
            guard let lift, let ghost, let carried = lift.menu.carried else { return }
            // Over the finger, so it is seen.
            ghost.follow(CGPoint(x: finger.x, y: finger.y - ColorGhost.rise))
            let target = lift.menu.floor.target(at: finger, for: carried, in: lift.menu.book)
            guard target != carried.target else { return }
            ghost.isLeaving = target == .away
            withAnimation(MacaronCurve.motion(MacaronCurve.settle, reduced: lift.reducesMotion)) { lift.menu.carry(over: target) }
        }

        /// The menu goes by under a finger held at either end of it.
        @objc private func tick(_ link: CADisplayLink) {
            guard let lift else { return }
            let scroll = lift.menu.floor.grounds.lazy.compactMap { site, ground -> UIScrollView? in
                if case .menu = site { ground.view?.scroller } else { nil }
            }.first
            guard let scroll, scroll.window != nil else { return }
            let place = scroll.convert(finger, from: nil), seen = scroll.bounds
            guard place.x > seen.minX, place.x < seen.maxX, place.y > seen.minY - 24, place.y < seen.maxY + 24 else { return }
            let least = -scroll.adjustedContentInset.top, most = max(least, scroll.contentSize.height + scroll.adjustedContentInset.bottom - seen.height)
            let next = min(max(scroll.contentOffset.y + CarryFrames<Int>.speed(at: place.y - seen.minY, of: seen.height) * 0.6 * link.duration, least), most)
            guard next != scroll.contentOffset.y else { return }
            scroll.contentOffset.y = next
            follow()
        }

        func end(on press: UILongPressGestureRecognizer) {
            guard let lift, let ghost, let held else { return }
            stop()
            guard hasMoved else {
                let wasTap = (touch?.timestamp ?? ProcessInfo.processInfo.systemUptime) - down < Self.tap
                lift.menu.landed()
                ghost.goDown(reduced: lift.reducesMotion)
                clear()
                if wasTap { lift.take(held.color) } else { showMenu(for: held.color, at: held.site, on: press) }
                return
            }
            let landing = withAnimation(MacaronCurve.motion(MacaronCurve.settle, reduced: lift.reducesMotion)) { lift.menu.letGo() }
            clear()
            guard let landing else {
                ghost.vanish()
                return lift.menu.landed()
            }
            // Where it goes is laid out by the next turn: a grid may have a row
            // more by then, or one less.
            let menu = lift.menu
            Task {
                try? await Task.sleep(for: .milliseconds(20))
                ghost.land(at: menu.floor.grounds[landing.site]?.center(of: landing.index)) { menu.landed() }
            }
        }

        func cancel() {
            stop()
            ghost?.vanish()
            clear()
            if lift?.menu.carried?.isLanding == false { lift?.menu.landed() }
        }

        private func stop() {
            link?.invalidate()
            link = nil
            // The button under it hears of the same lift, this turn or the next.
            Task { [menu = lift?.menu] in
                try? await Task.sleep(for: .milliseconds(60))
                menu?.isPressing = false
            }
        }

        private func clear() { (ghost, held) = (nil, nil) }

        // MARK: The color's own menu

        private func showMenu(for color: ToolColor, at site: ColorMenu.Site, on press: UILongPressGestureRecognizer) {
            guard let view = press.view else { return }
            pressed = (site, color)
            let menu = editMenu ?? UIEditMenuInteraction(delegate: self)
            if editMenu == nil {
                view.addInteraction(menu)
                editMenu = menu
            }
            menu.presentEditMenu(with: UIEditMenuConfiguration(identifier: nil, sourcePoint: press.location(in: view)))
        }

        nonisolated func editMenuInteraction(
            _ interaction: UIEditMenuInteraction, menuFor configuration: UIEditMenuConfiguration, suggestedActions: [UIMenuElement]
        ) -> UIMenu? {
            MainActor.assumeIsolated {
                guard let lift, let pressed else { return nil }
                let actions = ColorAction.offered(for: pressed.color, at: pressed.site, in: lift.menu, isHighlighting: lift.use.isHighlighting(lift.editor))
                return UIMenu(children: actions.map { action in
                    UIAction(title: action.title, attributes: action.isDestructive ? .destructive : []) { _ in
                        MainActor.assumeIsolated { action.act(lift.edit) }
                    }
                })
            }
        }

        nonisolated func editMenuInteraction(_ interaction: UIEditMenuInteraction, targetRectFor configuration: UIEditMenuConfiguration) -> CGRect {
            MainActor.assumeIsolated { target(in: interaction.view) }
        }

        /// The pressed color's own place, for the menu to point at.
        private func target(in view: UIView?) -> CGRect {
            guard let lift, let pressed, let view, let ground = lift.menu.floor.grounds[pressed.site] else { return .null }
            let index = pressed.site.place.flatMap { place in
                lift.menu.shown(at: pressed.site, lift.menu.book.colors(in: place).map(\.color)).firstIndex(of: pressed.color)
            } ?? 0
            guard let center = ground.center(of: index) else { return .null }
            return CGRect(origin: view.convert(center, from: nil), size: .zero).insetBy(dx: -ColorCell.side / 2, dy: -ColorCell.side / 2)
        }
    }
}

/// What can be done to one color where it is, in its menu and to VoiceOver.
struct ColorAction {
    let title: String
    var isDestructive = false
    let act: @MainActor (_ edit: (ToolColor, ColorMenu.Site) -> Void) -> Void

    /// What a press on it offers.
    @MainActor static func offered(for color: ToolColor, at site: ColorMenu.Site, in menu: ColorMenu, isHighlighting: Bool) -> [ColorAction] {
        let edit = ColorAction(title: isHighlighting ? "Edit highlight" : "Edit") { $0(color, site) }
        switch site {
        case .loose:
            return [ColorAction(title: "Put on toolbar") { _ in menu.putOnToolbar(color) }]
        case .toolbar:
            return [
                edit, ColorAction(title: "Take off toolbar") { _ in menu.takeOffToolbar(color) },
                ColorAction(title: "Choose colors") { _ in menu.chooseForToolbar() },
            ]
        case .strip:
            return [edit, ColorAction(title: "Take off toolbar") { _ in menu.takeOffToolbar(color) }]
        case .menu(let id), .box(let id):
            let up = menu.book.isOnToolbar(color)
                ? ColorAction(title: "Take off toolbar") { _ in menu.takeOffToolbar(color) }
                : ColorAction(title: "Put on toolbar") { _ in menu.putOnToolbar(color) }
            return [edit, up, ColorAction(title: "Remove", isDestructive: true) { _ in menu.takeOut(color, of: id) }]
        }
    }

    /// The same, and what a drag does, for hands that don't drag.
    @MainActor static func spoken(for color: ToolColor, at site: ColorMenu.Site, in menu: ColorMenu, isHighlighting: Bool) -> [ColorAction] {
        var actions = offered(for: color, at: site, in: menu, isHighlighting: isHighlighting)
        if let place = site.place {
            let colors = menu.book.colors(in: place).map(\.color), at = colors.firstIndex(of: color) ?? 0
            func go(to index: Int) {
                switch place {
                case .toolbar: menu.book.putOnToolbar(color, at: index)
                case .palette(let id): menu.book.add(color, to: id, at: index)
                }
            }
            if at > 0 { actions.append(ColorAction(title: "Move earlier") { _ in go(to: at - 1) }) }
            if at < colors.count - 1 { actions.append(ColorAction(title: "Move later") { _ in go(to: at + 1) }) }
        }
        for palette in menu.book.palettes where site.place != .palette(palette.id) && !palette.holds(color) {
            if case .palette(let from) = site.place {
                actions.append(ColorAction(title: "Move to \(palette.name)") { _ in menu.book.move(color, from: from, to: palette.id, at: nil) })
            } else {
                actions.append(ColorAction(title: "Add to \(palette.name)") { _ in menu.book.add(color, to: palette.id) })
            }
        }
        return actions
    }
}

// MARK: - The one in the hand

/// The color being carried, over everything in the window.
private final class ColorGhost: UIView {
    static let side: CGFloat = 40
    /// How far over the finger it is.
    static let rise: CGFloat = 18

    private let dot = UIView()
    private let mark = UIImageView()
    private let reducesMotion: Bool

    init(color: RGBA8, theme: Theme, reducesMotion: Bool) {
        self.reducesMotion = reducesMotion
        super.init(frame: CGRect(x: 0, y: 0, width: Self.side, height: Self.side))
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOffset = CGSize(width: 0, height: 5)
        layer.shadowRadius = 9
        layer.shadowPath = UIBezierPath(ovalIn: bounds).cgPath
        dot.frame = bounds
        dot.backgroundColor = UIColor(color.color)
        dot.layer.cornerRadius = Self.side / 2
        dot.layer.borderWidth = 2
        dot.layer.borderColor = UIColor(theme.paper.color).cgColor
        addSubview(dot)
        // Black or white, whichever is seen on it.
        let glyph = Theme.contrast(color, .white) > Theme.contrast(color, .black) ? RGBA8.white : .black
        mark.image = UIImage(named: Icon.minus.rawValue, in: Icon.bundle, compatibleWith: nil)
        mark.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 18, weight: .regular)
            .applying(UIImage.SymbolConfiguration(paletteColors: [UIColor(glyph.color), .clear]))
        mark.contentMode = .center
        mark.frame = bounds
        mark.alpha = 0
        addSubview(mark)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { nil }

    /// Off the grid, from the size it is there.
    func rise() {
        transform = CGAffineTransform(scaleX: ColorCell.dot / Self.side, y: ColorCell.dot / Self.side)
        animate {
            self.transform = .identity
            self.layer.shadowOpacity = 0.28
        }
    }

    /// The first move takes it from its place to the finger, and every other
    /// is the finger's own.
    private var isFollowing = false
    private var isCatchingUp = false

    func follow(_ point: CGPoint) {
        guard isFollowing, !isCatchingUp else {
            guard !isFollowing else { return animate { self.center = point } }
            isFollowing = true
            isCatchingUp = true
            return animate { self.center = point } then: { self.isCatchingUp = false }
        }
        center = point
    }

    /// Over the page, where it would be gone.
    var isLeaving = false {
        didSet {
            guard isLeaving != oldValue else { return }
            animate {
                self.mark.alpha = self.isLeaving ? 1 : 0
                self.dot.alpha = self.isLeaving ? 0.7 : 1
                self.dot.transform = self.isLeaving ? CGAffineTransform(scaleX: 0.86, y: 0.86) : .identity
            }
        }
    }

    /// Down in its place, and gone as the color there is seen.
    func land(at point: CGPoint?, then down: @escaping () -> Void) {
        guard let point else {
            vanish()
            return down()
        }
        animate {
            self.center = point
            self.mark.alpha = 0
            self.dot.alpha = 1
            self.dot.transform = .identity
            self.transform = CGAffineTransform(scaleX: ColorCell.dot / Self.side, y: ColorCell.dot / Self.side)
            self.layer.shadowOpacity = 0
        } then: {
            down()
            // A frame later, so that there is never neither of them.
            Task { self.removeFromSuperview() }
        }
    }

    /// Back into the place it never left.
    func goDown(reduced: Bool) {
        animate {
            self.transform = CGAffineTransform(scaleX: ColorCell.dot / Self.side, y: ColorCell.dot / Self.side)
            self.layer.shadowOpacity = 0
        } then: { self.removeFromSuperview() }
    }

    func vanish() {
        animate {
            self.alpha = 0
            self.transform = CGAffineTransform(scaleX: 0.5, y: 0.5)
        } then: { self.removeFromSuperview() }
    }

    private func animate(_ change: @escaping () -> Void, then: (() -> Void)? = nil) {
        if reducesMotion {
            change()
            then?()
        } else {
            MacaronCurve.move(on: Motion.settle, change, then: then)
        }
    }
}
