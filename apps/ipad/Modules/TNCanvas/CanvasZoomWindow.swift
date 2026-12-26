import TNCore
import TNModel
import UIKit

/// The zoom window over the runtime's pages: which part of which page it
/// shows, when that goes on by itself, and the fingers on its frame and in it
/// (`Docs/Contract.md`, *The zoom window shows a part of the page enlarged*).
/// `ZoomPaper` is the arithmetic, `ZoomWindowView` and `ZoomFrameView` the
/// drawing. The ink written in it is the page's canvas's, like any other.
@MainActor
final class CanvasZoomWindow: NSObject {
    private unowned let bench: PagedCanvasController
    let view: ZoomWindowView
    private let mark: ZoomFrameView
    private(set) var isOut = false
    private var setup = ZoomWindowSetup()

    /// The page it shows, and where on it; where it was on the others while
    /// it has been out, and how wide its person has made it.
    private(set) var page: PageID?
    private(set) var frame: ZoomFrame?
    private var left: [PageID: ZoomFrame] = [:]
    private var width: CGFloat?
    /// The view of the page in it, and the one that goes once that has drawn.
    private(set) var closeUp: CloseUpView?
    /// The line the next page is come to on, by the arrow down.
    private var arrivesAt: CGFloat?

    private var paper: ZoomPaper?

    private let fingers = RulerRecognizer()
    private var hold: Hold?
    private var said: [Int: (at: TimeInterval, takes: Bool)] = [:]

    /// A finger on the frame.
    private struct Hold {
        let touch: Int
        let part: ZoomFrameView.Part
        let from: CGPoint
        let frame: ZoomFrame
        let landed: TimeInterval
        var hasMoved = false
    }

    init(over bench: PagedCanvasController, theme: Theme) {
        self.bench = bench
        weak var window: CanvasZoomWindow?
        view = ZoomWindowView(theme: theme) { window?.perform($0) }
        mark = ZoomFrameView(theme: theme)
        super.init()
        window = self
        view.mayPress = { [weak self] touch in
            guard let self else { return false }
            return touch.type == .pencil || touch.majorRadius <= TwoFingerTap.fingertip && !self.bench.isPencilWriting
        }
        fingers.landed = { [weak self] in self?.landed($0) }
        fingers.moved = { [weak self] in self?.moved($0) }
        fingers.lifted = { [weak self] in self?.lifted($0, cancelled: $1) }
        fingers.delegate = self
        fingers.isEnabled = false
        bench.view.addGestureRecognizer(fingers)
    }

    // MARK: Out and away

    /// Up from the foot, on the page in front, where it was left there if
    /// that is still seen.
    func bringOut(_ setup: ZoomWindowSetup) {
        let redirected = setup.isRightToLeft != self.setup.isRightToLeft
        self.setup = setup
        view.setHand(setup.hand)
        view.shade.setDirection(isRightToLeft: setup.isRightToLeft)
        mark.setDirection(isRightToLeft: setup.isRightToLeft)
        guard bench.zoomWindowPlace != nil else { return }
        if !isOut {
            isOut = true
            fingers.isEnabled = true
            let isNew = view.superview == nil
            if isNew { bench.placeZoomWindow(view) }
            // Once whatever put it away has let its page go.
            layInPlace()
            if isNew { UIView.performWithoutAnimation { goAway() } }
            follow(bench.currentPageID)
            CanvasMotion.animate(on: reduced(Motion.arrive)) { [self] in
                view.transform = .identity
                view.alpha = 1
            }
            UIAccessibility.post(notification: .layoutChanged, argument: view)
        } else if redirected {
            measure()
            layOutShade()
            offer()
        }
        CanvasMotion.fade(over: setup.isHidden ? Motion.fadeOut : Motion.fadeIn) { [self] in
            view.alpha = setup.isHidden ? 0 : 1
            mark.alpha = setup.isHidden ? 0 : 1
        }
    }

    func putAway() {
        guard isOut else { return }
        isOut = false
        // A finger still on it says nothing of how it ended once it has gone.
        pinchFrom = nil
        bench.canvas(of: page)?.liftFromCloseUp()
        fingers.isEnabled = false
        hold = nil
        stopGoing()
        waiting?.invalidate()
        waiting = nil
        if let page, let frame { left[page] = frame }
        CanvasMotion.fade(over: Motion.fadeOut) { [mark] in mark.alpha = 0 }
        CanvasMotion.animate(on: reduced(Motion.leave)) { [self] in goAway() } completion: { [weak self] _ in
            guard let self, !isOut else { return }
            letGoOfPage()
            view.removeFromSuperview()
        }
    }

    private func reduced(_ spring: Motion.Spring) -> Motion.Spring {
        UIAccessibility.isReduceMotionEnabled ? Motion.Spring(duration: Motion.reduced) : spring
    }

    /// Off the foot of the canvas; under Reduce Motion only out of sight.
    private func goAway() {
        if UIAccessibility.isReduceMotionEnabled {
            view.alpha = 0
        } else {
            view.transform = CGAffineTransform(translationX: 0, y: bench.view.bounds.height - (bench.zoomWindowPlace?.minY ?? view.center.y - view.bounds.height / 2))
        }
    }

    /// The canvas or what stands beside the window changed.
    func placeChanged() {
        guard isOut else { return }
        bench.canvas(of: page)?.liftFromCloseUp()
        layInPlace()
        guard let frame, let paper else { return }
        // The same lines, at the size there is room to show them in.
        show(paper.resized(frame, to: frame.rect.width))
    }

    private func layInPlace() {
        guard let place = bench.zoomWindowPlace else { return }
        view.bounds.size = place.size
        view.center = CGPoint(x: place.midX, y: place.midY)
        view.layoutIfNeeded()
        closeUp?.frame = view.content.bounds
        closeUp?.layoutIfNeeded()
        measure()
        layOutShade()
    }

    private func layOutShade() {
        let size = view.content.bounds.size, width = (size.width * ZoomPaper.shade).rounded()
        view.shade.frame = CGRect(x: setup.isRightToLeft ? 0 : size.width - width, y: 0, width: width, height: size.height)
    }

    func apply(_ theme: Theme) {
        view.apply(theme)
        mark.apply(theme)
    }

    func paint(_ fill: RGBA8) { view.content.backgroundColor = fill.uiColor }

    // MARK: The page it shows

    /// A finger has the pages, so they no longer go where the arrow down sent
    /// them.
    func fingersTookPages() { arrivesAt = nil }

    /// Whether a finger is moving what it shows.
    var isUnderFingers: Bool { hold?.hasMoved == true || isPinching }

    /// The page in front is shown, unless the one there is still has the
    /// frame in sight, in a strip of several.
    func pagesSettled() {
        // Not from under a Pencil: `pencilUsed` comes back to it.
        guard isOut, !bench.isPencilWriting, let current = bench.currentPageID else { return }
        if current == page, closeUp != nil { return }
        if closeUp != nil, arrivesAt == nil, let page, let frame, bench.isInSight(frame.rect, on: page) { return }
        follow(current)
    }

    /// The pages were told again: one may have gone, or be ruled or shaped
    /// another way.
    func pagesChanged() {
        guard isOut else { return }
        left = left.filter { bench.descriptor(of: $0.key) != nil }
        guard let page, let descriptor = bench.descriptor(of: page) else { return follow(bench.currentPageID) }
        let before = paper
        measure()
        guard paper != before, let paper, let frame else { return }
        closeUp?.setPage(descriptor.geometry.rect)
        paint(bench.fillShown(of: page))
        show(paper.settled(paper.kept(frame.rect)))
    }

    /// `page` has a canvas, or has lost it.
    func canvasCame(for page: PageID) { if isOut, page == self.page || self.page == nil, closeUp == nil { follow(page) } }
    func canvasGone(from page: PageID) {
        guard page == self.page else { return }
        if let frame { left[page] = frame }
        stopGoing()
        pinchFrom = nil
        closeUp?.removeFromSuperview()
        closeUp = nil
        mark.removeFromSuperview()
        offer()
    }

    private func follow(_ next: PageID?) {
        guard let next, bench.descriptor(of: next) != nil else { return letGoOfPage() }
        let isSame = next == page
        if !isSame {
            if let page, let frame { left[page] = frame }
            leavePage(keepingPicture: true)
        }
        page = next
        paint(bench.fillShown(of: next))
        measure()
        guard let paper, let canvas = bench.canvas(of: next) else {
            closeUp?.removeFromSuperview()
            closeUp = nil
            frame = nil
            return offer()
        }
        let old = closeUp
        let view = canvas.openCloseUp()
        if view !== old {
            closeUp = view
            view.pan.addTarget(self, action: #selector(panned(_:)))
            view.pinch.addTarget(self, action: #selector(pinched(_:)))
            view.pan.delegate = self
            view.pinch.delegate = self
            view.frame = self.view.content.bounds
            self.view.content.addSubview(view)
            view.insertSubview(self.view.shade, aboveSubview: view.floor)
            // The last page's stays under it until it has drawn.
            view.surface.afterFirstFrame { [weak self, weak view] in
                for case let other as CloseUpView in self?.view.content.subviews ?? [] where other !== view { other.removeFromSuperview() }
            }
        }
        if mark.superview == nil {
            UIView.performWithoutAnimation { mark.alpha = 0 }
            CanvasMotion.fade(over: Motion.fadeIn) { [self] in mark.alpha = isOut && !setup.isHidden ? 1 : 0 }
        }
        canvas.zoomFrame = mark
        let seen = bench.shownPage(next)
        let width = min(max(width ?? paper.width(at: canvas.zoomScale), paper.widths.lowerBound), paper.widths.upperBound)
        if arrivesAt != nil {
            arrive()
        } else if let kept = left[next], bench.isInSight(kept.rect, on: next) {
            show(paper.resized(kept, to: kept.rect.width))
        } else {
            show(paper.opening(on: seen, ink: canvas.ink.strokes.lazy.filter(\.isVisible).map(\.bounds), width: width))
        }
        bringClear()
    }

    /// On to a page come to by the arrow down: its first line, begun where
    /// the last one was.
    private func arrive() {
        guard let start = arrivesAt, let paper, let size = frame.map(\.rect.size) ?? left.values.first?.rect.size else { return }
        arrivesAt = nil
        show(paper.firstLine(from: start, below: paper.page.minY, size: paper.size(width: size.width)))
        bringClear()
    }

    private func letGoOfPage() {
        leavePage(keepingPicture: false)
        page = nil
        frame = nil
        offer()
    }

    private func leavePage(keepingPicture: Bool) {
        stopGoing()
        waiting?.invalidate()
        waiting = nil
        armed = nil
        guard let page else { return }
        if let canvas = bench.canvas(of: page) {
            canvas.zoomFrame = nil
            canvas.closeCloseUp()
        }
        mark.removeFromSuperview()
        if !keepingPicture {
            closeUp?.removeFromSuperview()
            closeUp = nil
        }
    }

    /// The page as the arithmetic has it, for the size there is.
    private func measure() {
        guard let page, let descriptor = bench.descriptor(of: page), !view.content.bounds.isEmpty else {
            paper = nil
            return
        }
        paper = ZoomPaper(
            page: descriptor.geometry.rect, isBoard: descriptor.geometry.isBoard, lines: descriptor.writing, isRightToLeft: setup.isRightToLeft,
            content: view.content.bounds.size,
            deepest: CGFloat(ZoomCap.maximumZoomScale(displayScale: Double(max(bench.traitCollection.displayScale, 1))))
        )
    }

    // MARK: Going

    /// On its way to `frame`, a frame at a time: the content by its own
    /// clock, so that the ink, which Metal draws, and what lies over it are
    /// told the same place in one turn.
    private struct Going {
        let from: CGRect
        /// The same for what is in the window, unless it is there already.
        let seen: CGRect?
        let before: ZoomFrame
        let began: CFTimeInterval
        /// The window went by itself, and not because someone asked it to.
        let isItsOwn: Bool
    }
    private var going: Going?
    private var clock: CADisplayLink?

    /// To `next`, seen to go there.
    private func go(to next: ZoomFrame, isItsOwn: Bool = false) {
        guard let from = frame, let closeUp else { return show(next) }
        let drawn = closeUp.seen
        let isFar = abs(next.rect.midX - drawn.midX) > drawn.width * 1.2 || abs(next.rect.midY - drawn.midY) > drawn.height * 1.6
        frame = next
        // Too far off to be followed there, it is there at once.
        if UIAccessibility.isReduceMotionEnabled || isFar {
            closeUp.look(at: next.rect)
            closeUp.floor.alpha = 0.2
            CanvasMotion.fade(over: UIAccessibility.isReduceMotionEnabled ? Motion.reduced : Motion.fadeIn) { closeUp.floor.alpha = 1 }
        }
        going = Going(from: mark.frame, seen: isFar ? nil : drawn, before: from, began: CACurrentMediaTime(), isItsOwn: isItsOwn)
        if UIAccessibility.isReduceMotionEnabled {
            stopGoing()
        } else if clock == nil {
            let clock = CADisplayLink(target: ZoomClock(self), selector: #selector(ZoomClock.tick))
            clock.add(to: .main, forMode: .common)
            self.clock = clock
        }
        bringClear()
        offer()
        ask()
    }

    fileprivate func step() {
        guard let going, let frame else { return stopGoing() }
        let turn = 2 * Double.pi / Motion.settle.duration * (CACurrentMediaTime() - going.began)
        let share = CGFloat(1 - (1 + turn) * exp(-turn))
        guard share < 0.9985 else { return stopGoing() }
        func along(_ from: CGFloat, _ to: CGFloat) -> CGFloat { from + (to - from) * share }
        func way(_ from: CGRect, _ to: CGRect) -> CGRect {
            CGRect(x: along(from.minX, to.minX), y: along(from.minY, to.minY), width: along(from.width, to.width), height: along(from.height, to.height))
        }
        mark.place(way(going.from, frame.rect))
        if let seen = going.seen { look(at: way(seen, frame.rect)) }
    }

    /// Where it was going, at once.
    private func stopGoing() {
        clock?.invalidate()
        clock = nil
        guard going != nil else { return }
        going = nil
        if let frame { draw(frame.rect) }
    }

    /// At `next`, under a finger or as the window changes.
    private func show(_ next: ZoomFrame) {
        clock?.invalidate()
        clock = nil
        going = nil
        frame = next
        draw(next.rect)
        offer()
        if hold == nil, !isPinching { ask() }
    }

    private func draw(_ rect: CGRect) {
        mark.place(rect)
        look(at: rect)
    }

    private func look(at rect: CGRect) {
        closeUp?.look(at: rect)
        bench.canvas(of: page)?.closeUpMoved()
    }

    /// The part shown and the one after it, drawn at the window's pixels.
    private func ask() {
        guard let page, let frame, let paper, let closeUp else { return }
        let most = 4000 / (closeUp.zoom * max(bench.traitCollection.displayScale, 1))
        bench.canvas(of: page)?.settleCloseUp(on: paper.ahead(of: frame, within: most))
    }

    private func bringClear() {
        guard let page, let frame, isOut, hold == nil, !bench.isPencilWriting else { return }
        bench.bringClear(frame.rect, on: page)
    }

    /// The canvas, the chrome or the window's own place changed: the page
    /// where it rests, moved only as far as shows the whole frame.
    func keepInSight(animated: Bool) {
        guard let page, let frame, isOut, hold == nil, !bench.isPencilWriting else { return }
        bench.bringClear(frame.rect, on: page, goesOn: false, animated: animated)
    }

    // MARK: Its bar

    func perform(_ action: ZoomWindowView.Action) {
        guard isOut, !bench.isPencilWriting else { return }
        switch action {
        case .left, .right:
            disarm()
            guard let frame, let paper else { return }
            let isOn = (action == .right) != setup.isRightToLeft
            guard let next = isOn ? paper.onward(from: frame) : paper.back(from: frame) else { return }
            go(to: next)
        case .down:
            disarm()
            guard let frame, let paper else { return }
            if let next = paper.nextLine(from: frame) { return go(to: next) }
            guard bench.canGoPast(page) else { return }
            arrivesAt = frame.lineStart
            bench.goPast(page)
        case .follow:
            disarm()
            view.setFollows(!view.follows)
            offer()
        case .undo: bench.undoFromZoomWindow()
        case .widths:
            guard let button = view.buttons[.widths] else { return }
            bench.zoomWindowWidths(at: button.convert(button.bounds, to: bench.view))
        case .close: bench.zoomWindowPutAway()
        }
    }

    /// Which arrows have somewhere to go, and the shade only where writing in
    /// it does something.
    func offer() {
        let ahead = frame.flatMap { paper?.onward(from: $0) }, behind = frame.flatMap { paper?.back(from: $0) }
        view.setEnabled((setup.isRightToLeft ? ahead : behind) != nil, .left)
        view.setEnabled((setup.isRightToLeft ? behind : ahead) != nil, .right)
        let hasLine = frame.flatMap { paper?.nextLine(from: $0) } != nil
        view.setEnabled(hasLine || frame != nil && paper?.isBoard == false && bench.canGoPast(page), .down)
        view.setEnabled(bench.canUndo, .undo)
        view.setEnabled(bench.toolHasWidth, .widths)
        let shows = view.follows && ahead != nil
        guard (view.shade.alpha > 0.5) != shows else { return }
        CanvasMotion.fade(over: shows ? Motion.fadeIn : Motion.fadeOut) { [view] in view.shade.alpha = shows ? 1 : 0 }
    }

    // MARK: Going on by itself

    /// How long the Pencil is away after a stroke in the shade before the
    /// window goes on: longer than between the strokes of a letter, and
    /// shorter than a person waits.
    static let pause: TimeInterval = 0.4
    /// How much longer it waits while the Pencil hovers there, for a dot
    /// still to come.
    static let hoverPause: TimeInterval = 0.5
    /// A Pencil that lands this soon after the window went was still
    /// writing: the window goes back under it.
    static let grace: TimeInterval = 0.15

    /// The stroke in the shade that makes it go on, once the Pencil has been
    /// up for `pause`.
    private var armed: StrokeID?
    private var waiting: Timer?
    private var liftedAt: CFTimeInterval = 0

    private func disarm() {
        armed = nil
        arrivesAt = nil
        waiting?.invalidate()
        waiting = nil
    }

    /// The Pencil comes down in the window. Nothing moves under it: what was
    /// going is there at once, or back where the writer still was.
    func pencilLands() {
        waiting?.invalidate()
        waiting = nil
        if let going, going.isItsOwn, CACurrentMediaTime() - going.began < Self.grace {
            show(going.before)
        } else {
            stopGoing()
        }
        if let pinchFrom, CACurrentMediaTime() - gestureBegan < Self.grace { show(pinchFrom) }
        for recognizer in [closeUp?.pan, closeUp?.pinch].compactMap({ $0 as UIGestureRecognizer? }) where recognizer.state != .possible {
            recognizer.isEnabled = false
            recognizer.isEnabled = true
        }
        closeUp?.floor.layer.removeAllAnimations()
        closeUp?.floor.alpha = 1
    }

    /// The Pencil has left the window, with `stroke` on the page or nothing.
    func pencilUsed(wrote stroke: InkStroke?) {
        guard isOut, let frame, let paper else { return }
        if view.follows, let stroke, paper.isShaded(stroke.bounds, in: frame) { armed = stroke.id }
        offer()
        pagesSettled()
        guard armed != nil else { return }
        liftedAt = CACurrentMediaTime()
        wait(Self.pause)
    }

    /// Something was drawn on the page itself: the writer is elsewhere.
    func pageUsed(_ page: PageID) { disarm() }

    private func wait(_ time: TimeInterval) {
        waiting?.invalidate()
        let timer = Timer(timeInterval: time, repeats: false) { [weak self] _ in MainActor.assumeIsolated { self?.goOn() } }
        RunLoop.main.add(timer, forMode: .common)
        waiting = timer
    }

    func goOn() {
        waiting = nil
        guard isOut, view.follows, let armed, let page, let canvas = bench.canvas(of: page), let frame, let paper else { return disarm() }
        guard !bench.isPencilWriting, hold == nil, !isPinching else { return disarm() }
        // Taken back, or a scribble that was never meant as ink.
        guard canvas.ink.strokes.contains(where: { $0.id == armed }) else { return disarm() }
        if canvas.isPencilOver, CACurrentMediaTime() - liftedAt < Self.pause + Self.hoverPause { return wait(0.1) }
        disarm()
        guard let next = paper.onward(from: frame) else { return }
        go(to: next, isItsOwn: true)
    }

    // MARK: Fingers in the window

    /// Where it was as a finger began to slide or size it.
    private var pinchFrom: ZoomFrame?
    private var gestureBegan: CFTimeInterval = 0
    private var isPinching: Bool { pinchFrom != nil }

    @objc private func panned(_ pan: UIPanGestureRecognizer) {
        guard let closeUp, let paper else { return }
        switch pan.state {
        case .began:
            disarm()
            stopGoing()
            if pinchFrom == nil {
                pinchFrom = frame
                gestureBegan = CACurrentMediaTime()
            }
            pan.setTranslation(.zero, in: closeUp)
        case .changed:
            guard pinchFrom != nil, let frame else { return }
            let slid = pan.translation(in: closeUp)
            pan.setTranslation(.zero, in: closeUp)
            show(paper.kept(frame.rect.offsetBy(dx: -slid.x / closeUp.zoom, dy: -slid.y / closeUp.zoom)))
        default: gestureEnded(pan, other: closeUp.pinch)
        }
    }

    @objc private func pinched(_ pinch: UIPinchGestureRecognizer) {
        guard let closeUp, let paper else { return }
        switch pinch.state {
        case .began:
            disarm()
            stopGoing()
            if pinchFrom == nil {
                pinchFrom = frame
                gestureBegan = CACurrentMediaTime()
            }
        case .changed:
            guard pinchFrom != nil, let frame, pinch.scale > 0.01 else { return }
            let next = paper.scaled(frame, by: 1 / pinch.scale, about: pinch.location(in: closeUp.overlay))
            pinch.scale = 1
            width = next.rect.width
            show(next)
        default: gestureEnded(pinch, other: closeUp.pan)
        }
    }

    private func gestureEnded(_ recognizer: UIGestureRecognizer, other: UIGestureRecognizer) {
        guard pinchFrom != nil, ![.began, .changed].contains(other.state) else { return }
        pinchFrom = nil
        letGo(settles: recognizer.state == .ended)
    }

    /// A finger let go of it: onto the line it is nearly on.
    private func letGo(settles: Bool) {
        guard let frame, let paper else { return }
        let next = settles ? paper.settled(frame) : frame
        if next == frame {
            ask()
            bringClear()
        } else {
            go(to: next)
        }
    }

    // MARK: Fingers on its frame

    /// Whether `touch` is the frame's and not the page's: a finger or a
    /// pointer on it, on nothing else the page has over it.
    func takes(_ touch: UITouch) -> Bool {
        guard isOut, !setup.isHidden, touch.type != .pencil else { return false }
        if let told = said[touch.hash], told.at == touch.timestamp { return told.takes }
        let takes = hold == nil && touch.view is UIScrollView && part(at: touch.location(in: bench.view)) != nil && !bench.isMovingPages
        said = said.filter { touch.timestamp - $0.value.at < 1 }
        said[touch.hash] = (touch.timestamp, takes)
        return takes
    }

    private func part(at point: CGPoint) -> ZoomFrameView.Part? {
        guard mark.superview != nil, let page, let place = bench.placeOnGlass(of: page) else { return nil }
        return mark.part(at: CGPoint(x: (point.x - place.origin.x) / place.zoom, y: (point.y - place.origin.y) / place.zoom))
    }

    private func landed(_ touch: UITouch) {
        guard hold == nil, touch.majorRadius <= TwoFingerTap.fingertip else { return }
        land(touch.hash, at: touch.location(in: bench.view), time: touch.timestamp)
    }

    private func moved(_ touches: Set<UITouch>) {
        for touch in touches where touch.hash == hold?.touch {
            guard touch.majorRadius <= TwoFingerTap.fingertip else { return lift(touch.hash, at: nil) }
            move(touch.hash, to: touch.location(in: bench.view))
        }
    }

    private func lifted(_ touches: Set<UITouch>, cancelled: Bool) {
        for touch in touches where touch.hash == hold?.touch {
            lift(touch.hash, at: cancelled ? nil : touch.location(in: bench.view), time: touch.timestamp)
        }
    }

    func land(_ touch: Int, at point: CGPoint, time: TimeInterval) {
        guard let frame, let part = part(at: point) else { return }
        disarm()
        stopGoing()
        hold = Hold(touch: touch, part: part, from: point, frame: frame, landed: time)
    }

    /// How far a finger goes before it is taking the frame along and was not
    /// a tap.
    private static let slack: CGFloat = 8

    func move(_ touch: Int, to point: CGPoint) {
        guard var held = hold, held.touch == touch, let page, let paper, let place = bench.placeOnGlass(of: page) else { return }
        let far = CGVector(dx: point.x - held.from.x, dy: point.y - held.from.y)
        if !held.hasMoved {
            guard hypot(far.dx, far.dy) >= Self.slack else { return }
            held.hasMoved = true
            hold = held
        }
        // The hand that writes rests where it likes.
        guard !bench.isPencilWriting else { return }
        switch held.part {
        case .middle:
            show(paper.kept(held.frame.rect.offsetBy(dx: far.dx / place.zoom, dy: far.dy / place.zoom)))
        case .corner:
            // Along the way the corner moves, whichever way it is pulled.
            let size = held.frame.rect.size, out = setup.isRightToLeft ? -far.dx : far.dx
            let grown = (out * size.width + far.dy * size.height) / (size.width * size.width + size.height * size.height) / place.zoom
            let next = paper.resized(held.frame, to: size.width * (1 + grown))
            width = next.rect.width
            show(next)
        }
    }

    func lift(_ touch: Int, at point: CGPoint?, time: TimeInterval = 0) {
        guard let held = hold, held.touch == touch else { return }
        hold = nil
        if held.hasMoved { return letGo(settles: held.part == .middle) }
        // What lies under the frame is still there to be tapped.
        guard let point, let page, time - held.landed < 0.4, let place = bench.placeOnGlass(of: page) else { return }
        bench.canvas(of: page)?.tapped(
            at: CGPoint(x: (point.x - place.origin.x) / place.zoom, y: (point.y - place.origin.y) / place.zoom), withFinger: true
        )
    }

    /// The content's place on the glass, for the ruler that lies over it.
    var placeOnGlass: PageCanvasController.PagePlace? {
        guard isOut, let closeUp, closeUp.window != nil else { return nil }
        return PageCanvasController.PagePlace(zoom: closeUp.zoom, origin: closeUp.overlay.convert(CGPoint.zero, to: bench.view))
    }
}

extension CanvasZoomWindow: UIGestureRecognizerDelegate {
    /// The frame's own recognizer takes what is on the frame. In the window a
    /// finger slides and sizes only away from the hand that writes: its side
    /// is wider than a finger, and it comes with the Pencil.
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        if gestureRecognizer === fingers { return takes(touch) && !bench.rulerCovers(touch) }
        return touch.majorRadius <= TwoFingerTap.fingertip && !bench.rulerCovers(touch)
    }

    /// The frame lies on the page, in the views that scroll it: none of them
    /// scrolls under a finger that has the frame.
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
        gestureRecognizer === fingers && other.view is UIScrollView
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer !== fingers else { return true }
        return !bench.isPencilNear(page)
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        gestureRecognizer !== fingers && (other === closeUp?.pan || other === closeUp?.pinch)
    }
}

/// The display link's target, so the link does not hold the window.
@MainActor
private final class ZoomClock: NSObject {
    private weak var window: CanvasZoomWindow?

    init(_ window: CanvasZoomWindow) { self.window = window }

    @objc func tick(_ link: CADisplayLink) {
        guard let window else { return link.invalidate() }
        window.step()
    }
}
