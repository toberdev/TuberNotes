import TNCore
import TNModel
import UIKit

/// The ruler over the runtime's pages: where it lies, the fingers on it, and
/// the edge a line gets (`Docs/Contract.md`, *The ruler lies on the page, and
/// a line begun at its edge runs along it*). `Ruler` is the arithmetic and
/// `RulerView` the drawing.
///
/// Its fingers come through a recognizer on the runtime's own view, because a
/// view that took them would take the Pencil too, and the Pencil's first point
/// is the page's.
@MainActor
final class CanvasRuler: NSObject {
    private unowned let bench: PagedCanvasController
    let view: RulerView
    private(set) var ruler: Ruler
    private(set) var isOut = false
    /// The page point the middle of the measured edge lies on.
    private var anchor: (page: PageID, point: CGPoint)?

    private let fingers = RulerRecognizer()
    private var grip: RulerGrip?
    private var stop: CGFloat?
    /// What was said of a touch the first time one of the page's recognizers
    /// asked, so all of them are told the same.
    private var said: [Int: (at: TimeInterval, takes: Bool)] = [:]
    /// The last finger that came down beside the ruler: one landing on it
    /// with that one is the other half of a pinch.
    private var beside: TimeInterval = -.infinity
    private static let together: TimeInterval = 0.15

    /// What the Pencil Pro feels at a stop. A test puts its own in.
    lazy var feel: any CanvasFeel = PencilFeel(touches: bench.view, page: bench.view)
    private lazy var menu = UIEditMenuInteraction(delegate: self)

    init(over bench: PagedCanvasController, theme: Theme) {
        self.bench = bench
        view = RulerView(theme: theme)
        let window = bench.rulerWindow
        ruler = Ruler(
            middle: CGPoint(x: window.midX, y: window.midY), turn: 0, length: Ruler.length(in: bench.view.bounds.size)
        )
        super.init()
        fingers.landed = { [weak self] in self?.landed($0) }
        fingers.moved = { [weak self] in self?.moved($0) }
        fingers.lifted = { [weak self] in self?.lifted($0, cancelled: $1) }
        fingers.delegate = self
        fingers.isEnabled = false
        bench.view.addGestureRecognizer(fingers)
        bench.view.addInteraction(menu)
        view.turnTo = { [weak self] in self?.turn(to: $0) }
        view.putAway = { [weak self] in self?.bench.rulerPutAway() }
    }

    /// Whether a finger has it.
    var isHeld: Bool { grip?.isEmpty == false }

    // MARK: Out and away

    /// It comes back where it was left, moved only as far as the window has
    /// since made it.
    func bringOut() {
        guard !isOut else { return }
        isOut = true
        fingers.isEnabled = true
        if view.superview == nil {
            view.alpha = 0
            bench.placeRulerView(view)
        }
        layIn(bench.rulerWindow)
        reanchor()
        draw()
        let reduced = UIAccessibility.isReduceMotionEnabled
        if !reduced, view.alpha < 0.01 {
            UIView.performWithoutAnimation { view.transform = view.transform.scaledBy(x: 0.96, y: 0.96) }
        }
        CanvasMotion.animate(on: reduced ? Motion.Spring(duration: Motion.reduced) : Motion.arrive) { [self] in
            view.alpha = 1
            draw()
        }
        UIAccessibility.post(notification: .layoutChanged, argument: view)
    }

    func putAway() {
        guard isOut else { return }
        isOut = false
        fingers.isEnabled = false
        grip = nil
        menu.dismissMenu()
        CanvasMotion.fade(over: Motion.fadeOut) { [view] in
            view.alpha = 0
        } completion: { [weak self] _ in
            guard let self, !isOut else { return }
            view.removeFromSuperview()
        }
    }

    // MARK: The edge a line gets

    /// The line a stroke that begins at `point` of the page at `place` on the
    /// glass runs along, or nil for one that begins away from the ruler.
    /// Asked once a stroke. The zoom window has the page at a place of its own.
    func line(at point: CGPoint, on place: PageCanvasController.PagePlace, halfWidth: CGFloat, limit: CGRect?) -> RulerLine? {
        guard isOut else { return nil }
        let glass = CGPoint(x: place.origin.x + point.x * place.zoom, y: place.origin.y + point.y * place.zoom)
        return ruler.edge(at: glass).map {
            RulerLine($0, halfWidth: halfWidth, zoom: place.zoom, origin: place.origin, limit: limit)
        }
    }

    // MARK: On the page

    /// The page went somewhere, by a pan, a zoom or a spring: the ruler lies
    /// on it, and goes along until the window's edge.
    func pageMoved(_ page: PageID) {
        guard isOut, !isHeld, let anchor, anchor.page == page, let place = bench.placeOnGlass(of: page) else { return }
        ruler.measuredMiddle = CGPoint(
            x: place.origin.x + anchor.point.x * place.zoom, y: place.origin.y + anchor.point.y * place.zoom
        )
        if layIn(bench.rulerWindow) { reanchor() }
        draw()
    }

    /// Another page is in front, under the ruler where it lies.
    func pagesSettled() {
        guard isOut, !isHeld else { return }
        reanchor()
        draw()
    }

    /// The window or the chrome changed.
    func windowChanged(animated: Bool) {
        ruler.length = Ruler.length(in: bench.view.bounds.size)
        guard isOut else { return }
        let moved = layIn(bench.rulerWindow)
        reanchor()
        if animated, moved { CanvasMotion.animate(on: Motion.land) { self.draw() } } else { draw() }
    }

    /// Its middle kept in the part of the window it can be reached in. True
    /// when that moved it.
    @discardableResult private func layIn(_ window: CGRect) -> Bool {
        let next = CGPoint(
            x: min(max(ruler.middle.x, window.minX), max(window.minX, window.maxX)),
            y: min(max(ruler.middle.y, window.minY), max(window.minY, window.maxY))
        )
        guard next != ruler.middle else { return false }
        ruler.middle = next
        return true
    }

    private func reanchor() {
        guard let page = bench.pageUnderRuler(at: ruler.measuredMiddle), let place = bench.placeOnGlass(of: page) else {
            anchor = nil
            return
        }
        let middle = ruler.measuredMiddle
        anchor = (page, CGPoint(x: (middle.x - place.origin.x) / place.zoom, y: (middle.y - place.origin.y) / place.zoom))
    }

    private func draw() {
        view.place(ruler)
        let page = anchor?.page ?? bench.currentPageID
        let zoom = page.flatMap { bench.placeOnGlass(of: $0)?.zoom } ?? 1
        view.show(RulerMarks(RulerMarks.unit, zoom: zoom, length: ruler.length))
    }

    func apply(_ theme: Theme) { view.apply(theme) }

    // MARK: The fingers on it

    /// Whether `touch` is the ruler's and not the page's: a finger or a
    /// pointer on it, or beside a finger that already has it. A palm on it is
    /// the ruler's too, and does nothing.
    func takes(_ touch: UITouch) -> Bool {
        guard isOut, touch.type != .pencil else { return false }
        if let told = said[touch.hash], told.at == touch.timestamp { return told.takes }
        let takes = takes(touch.location(in: bench.view), at: touch.timestamp, on: touch.view)
        said = said.filter { touch.timestamp - $0.value.at < 1 }
        said[touch.hash] = (touch.timestamp, takes)
        if !takes, touch.majorRadius <= TwoFingerTap.fingertip { beside = touch.timestamp }
        return takes
    }

    func takes(_ point: CGPoint, at time: TimeInterval, on hit: UIView? = nil) -> Bool {
        guard ruler.covers(point, slack: isHeld ? 44 : 0) else { return false }
        if isHeld { return true }
        guard time - beside > Self.together, !bench.isMovingPages else { return false }
        return !sequence(first: hit, next: { $0?.superview }).contains { $0 is ZoomPill || $0 is ZoomWindowView.BarButton }
    }

    private func landed(_ touch: UITouch) {
        guard touch.majorRadius <= TwoFingerTap.fingertip else { return }
        land(touch.hash, at: touch.location(in: bench.view))
    }

    private func moved(_ touches: Set<UITouch>) {
        for touch in touches {
            // A hand settling widens after it lands.
            if touch.majorRadius > TwoFingerTap.fingertip { lift(touch.hash) }
            move(touch.hash, to: touch.location(in: bench.view))
        }
        follow()
    }

    private func lifted(_ touches: Set<UITouch>, cancelled: Bool) {
        let taps = !cancelled && grip?.count == 1 && grip?.hasMoved == false
        let point = touches.first?.location(in: bench.view)
        for touch in touches { lift(touch.hash) }
        if taps, let point, grip == nil { tapped(at: point) }
    }

    func land(_ id: Int, at point: CGPoint) {
        guard isOut else { return }
        var held = grip ?? RulerGrip(ruler)
        held.land(id, at: point, on: ruler)
        grip = held
    }

    func move(_ id: Int, to point: CGPoint) { grip?.move(id, to: point) }

    /// The ruler goes where the fingers have taken it. While the Pencil is on
    /// the page, they are holding it still.
    func follow() {
        guard isHeld else { return }
        guard !bench.isPencilWriting else {
            grip?.hold(ruler)
            return
        }
        guard let next = grip?.take() else { return }
        ruler = next.ruler
        layIn(bench.rulerWindow)
        if next.stop != stop {
            stop = next.stop
            view.showStop(stop != nil)
            if stop != nil { feel.snapped(at: ruler.middle) }
        }
        draw()
    }

    func lift(_ id: Int) {
        guard grip != nil else { return }
        grip?.lift(id, from: ruler)
        guard grip?.isEmpty == true else { return }
        grip = nil
        stop = nil
        view.showStop(false)
        reanchor()
    }

    // MARK: Its angle, asked for

    /// The angles its menu has, which are most of what a set square is for.
    nonisolated static let angles = [0, 30, 45, 60, 90]

    private func tapped(at point: CGPoint) {
        guard view.pillFrame.contains(view.convert(point, from: bench.view)) else { return }
        menu.presentEditMenu(with: UIEditMenuConfiguration(identifier: nil, sourcePoint: ruler.middle))
    }

    func turn(to degrees: Int) {
        guard isOut, !bench.isPencilWriting else { return }
        ruler = ruler.turned(to: degrees)
        reanchor()
        guard !UIAccessibility.isReduceMotionEnabled else { return draw() }
        CanvasMotion.animate(on: Motion.settle) { self.draw() }
    }

    var actions: [UIMenuElement] {
        let angles = Self.angles.map { degrees in
            UIAction(title: "\(degrees)°", state: ruler.degrees == degrees ? .on : .off) { [weak self] _ in
                MainActor.assumeIsolated { self?.turn(to: degrees) }
            }
        }
        let away = UIAction(title: "Put away ruler") { [weak self] _ in
            MainActor.assumeIsolated { self?.bench.rulerPutAway() }
        }
        return angles + [away]
    }
}

extension CanvasRuler: UIGestureRecognizerDelegate {
    /// The ruler's own recognizer takes what is the ruler's, and the
    /// runtime's taps of two and three fingers take the rest.
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        takes(touch) == (gestureRecognizer === fingers)
    }
}

extension CanvasRuler: UIEditMenuInteractionDelegate {
    nonisolated func editMenuInteraction(
        _ interaction: UIEditMenuInteraction, menuFor configuration: UIEditMenuConfiguration, suggestedActions: [UIMenuElement]
    ) -> UIMenu? {
        MainActor.assumeIsolated { UIMenu(children: actions) }
    }

    nonisolated func editMenuInteraction(
        _ interaction: UIEditMenuInteraction, targetRectFor configuration: UIEditMenuConfiguration
    ) -> CGRect {
        MainActor.assumeIsolated {
            let side = RulerView.pillSize.height
            return CGRect(x: ruler.middle.x - side / 2, y: ruler.middle.y - side / 2, width: side, height: side)
        }
    }
}

/// Every finger that lands on the ruler. It recognizes as the first one
/// lands, which is what keeps a scroll or a page turn from starting under it.
final class RulerRecognizer: UIGestureRecognizer {
    var landed: (UITouch) -> Void = { _ in }
    var moved: (Set<UITouch>) -> Void = { _ in }
    var lifted: (_ touches: Set<UITouch>, _ cancelled: Bool) -> Void = { _, _ in }
    private var down: Set<UITouch> = []

    init() {
        super.init(target: nil, action: nil)
        delaysTouchesBegan = false
        delaysTouchesEnded = false
        allowedTouchTypes = [UITouch.TouchType.direct, .indirectPointer].map { NSNumber(value: $0.rawValue) }
    }

    override func canBePrevented(by other: UIGestureRecognizer) -> Bool { false }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        for touch in touches.sorted(by: { $0.timestamp < $1.timestamp }) {
            down.insert(touch)
            landed(touch)
        }
        state = state == .possible ? .began : .changed
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        moved(touches)
        state = .changed
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) { leave(touches, cancelled: false) }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { leave(touches, cancelled: true) }

    private func leave(_ touches: Set<UITouch>, cancelled: Bool) {
        lifted(touches, cancelled)
        down.subtract(touches)
        if down.isEmpty { state = cancelled ? .cancelled : .ended }
    }

    override func reset() {
        super.reset()
        down = []
    }
}
