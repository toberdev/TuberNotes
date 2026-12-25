import QuartzCore
import TNModel
import UIKit

/// The wheel under the Pencil: it feeds the hover and the touches to
/// `WheelLean`, which decides, and says when what the wheel shows changes.
///
/// It listens on the window, because the wheel is drawn over the bars as well
/// as the page. Nothing on the wheel is a view of the canvas's: a clear view
/// in front of everything takes the touches that are the wheel's and lets
/// every other through to whatever is there (`Docs/Contract.md`, *The wheel is
/// the editor's, drawn by the app, and aimed by the canvas*).
@MainActor final class WheelInput: NSObject {
    enum End: Equatable {
        case picked(WheelSpot, seen: Bool)
        case closed
    }

    private(set) var lean: WheelLean
    private weak var view: UIView?
    private let moved: (WheelSight) -> Void
    private let ended: (End) -> Void
    private let catcher = WheelCatcher()
    private let hover = UIHoverGestureRecognizer()
    private let beside = BesideWheelRecognizer()
    private var ticker: Timer?
    private var hasEnded = false

    /// `view` is the canvas's, whose coordinates the ring is in.
    init(_ ring: WheelRing, over view: UIView, in window: UIWindow, moved: @escaping (WheelSight) -> Void, ended: @escaping (End) -> Void) {
        lean = WheelLean(ring: ring, now: CACurrentMediaTime())
        self.view = view
        self.moved = moved
        self.ended = ended
        super.init()

        catcher.frame = window.bounds
        catcher.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        catcher.takes = { [weak self] point in self?.spot(at: point) != nil }
        catcher.touched = { [weak self] phase, touch in self?.touched(phase, touch) }
        window.addSubview(catcher)

        hover.addTarget(self, action: #selector(hovered(_:)))
        window.addGestureRecognizer(hover)
        beside.catcher = catcher
        beside.touched = { [weak self] in self?.end(.closed) }
        window.addGestureRecognizer(beside)

        if !lean.isShown {
            let ticker = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.tick() }
            }
            RunLoop.main.add(ticker, forMode: .common)
            self.ticker = ticker
        }
    }

    /// The tip that opened it, on the page, in the canvas's coordinates.
    func move(to point: CGPoint) {
        change { $0.move(to: point, now: CACurrentMediaTime()) }
    }

    /// The squeeze or the tip let go. A touch that is on the wheel decides
    /// what is picked by itself.
    func letGo() {
        let seen = lean.isShown
        var picked: WheelSpot?
        change { lean in
            picked = lean.letGo()
        }
        guard !catcher.isTouched, let picked else { return }
        end(.picked(picked, seen: seen))
    }

    /// Takes everything off the window, and reports nothing.
    func remove() {
        hasEnded = true
        ticker?.invalidate()
        ticker = nil
        catcher.removeFromSuperview()
        hover.view?.removeGestureRecognizer(hover)
        beside.view?.removeGestureRecognizer(beside)
    }

    private func end(_ how: End) {
        guard !hasEnded else { return }
        remove()
        ended(how)
    }

    private func tick() {
        change { $0.tick(now: CACurrentMediaTime()) }
        if lean.isShown {
            ticker?.invalidate()
            ticker = nil
        }
    }

    private func change(_ body: (inout WheelLean) -> Void) {
        let before = lean.sight
        body(&lean)
        if lean.sight != before { moved(lean.sight) }
    }

    /// The spot under a point of the window's.
    private func spot(at point: CGPoint) -> WheelSpot? {
        // A sheet that came up since is in front of the wheel, not behind it.
        guard let view, view.window?.rootViewController?.presentedViewController == nil else { return nil }
        return lean.touched(at: view.convert(point, from: catcher))
    }

    @objc private func hovered(_ hover: UIHoverGestureRecognizer) {
        guard let view, !catcher.isTouched else { return }
        switch hover.state {
        case .began, .changed: move(to: hover.location(in: view))
        default: change { $0.leave() }
        }
    }

    private func touched(_ phase: WheelCatcher.Phase, _ point: CGPoint) {
        guard let view else { return }
        let at = view.convert(point, from: catcher)
        switch phase {
        case .began: change { $0.press(at: at) }
        case .moved: change { $0.move(to: at, now: CACurrentMediaTime()) }
        case .ended:
            var picked: WheelSpot?
            change { picked = $0.lift(at: at) }
            if let picked { end(.picked(picked, seen: true)) }
        case .cancelled: change { $0.cancelTouch() }
        }
    }
}

/// The wheel's part of the window: it is there for a touch on the wheel and
/// for nothing else.
private final class WheelCatcher: UIView {
    enum Phase { case began, moved, ended, cancelled }

    var takes: (CGPoint) -> Bool = { _ in false }
    var touched: (Phase, CGPoint) -> Void = { _, _ in }
    private var touch: UITouch?
    var isTouched: Bool { touch != nil }

    init() {
        super.init(frame: .zero)
        isAccessibilityElement = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("WheelCatcher is created in code only")
    }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool { takes(point) }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard touch == nil, let first = touches.first(where: { !$0.isSideOfHand }) else { return }
        touch = first
        touched(.began, first.location(in: self))
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch, touches.contains(touch) else { return }
        touched(.moved, touch.location(in: self))
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        finish(.ended, touches)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        finish(.cancelled, touches)
    }

    private func finish(_ phase: Phase, _ touches: Set<UITouch>) {
        guard let touch, touches.contains(touch) else { return }
        self.touch = nil
        touched(phase, touch.location(in: self))
    }
}

/// Sees every touch that is not the wheel's and takes none: the Pencil's puts
/// the wheel away as it lands, so the stroke it begins is a stroke like any
/// other, and a finger's once it has tapped or dragged. The side of a hand
/// that comes down to write or to pick does neither.
private final class BesideWheelRecognizer: UIGestureRecognizer {
    weak var catcher: UIView?
    var touched: () -> Void = {}

    private struct Finger {
        let at: CGPoint
        let time: TimeInterval
        var isHand: Bool
    }
    private var fingers: [Int: Finger] = [:]

    /// A finger that stays this long is resting.
    private static let tap: TimeInterval = 0.4
    /// As far as a scroll takes to begin.
    private static let drag: CGFloat = 10

    init() {
        super.init(target: nil, action: nil)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
    }

    override func canPrevent(_ other: UIGestureRecognizer) -> Bool { false }
    override func canBePrevented(by other: UIGestureRecognizer) -> Bool { false }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        for touch in touches where touch.view !== catcher {
            if touch.isPencils {
                touched()
            } else {
                fingers[touch.hash] = Finger(at: touch.location(in: view), time: touch.timestamp, isHand: touch.isSideOfHand)
            }
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        for touch in touches {
            guard var finger = fingers[touch.hash] else { continue }
            finger.isHand = finger.isHand || touch.isSideOfHand
            fingers[touch.hash] = finger
            let at = touch.location(in: view)
            if !finger.isHand, hypot(at.x - finger.at.x, at.y - finger.at.y) > Self.drag { touched() }
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        for touch in touches {
            guard let finger = fingers.removeValue(forKey: touch.hash) else { continue }
            if !finger.isHand, !touch.isSideOfHand, touch.timestamp - finger.time < Self.tap { touched() }
        }
        if fingers.isEmpty { state = .failed }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        for touch in touches { fingers.removeValue(forKey: touch.hash) }
        if fingers.isEmpty { state = .failed }
    }

    override func reset() {
        super.reset()
        fingers = [:]
    }
}

/// The Pencil held still where it landed, which may be a gesture
/// (`TipHold`). It takes no touch and nothing waits for it. Once it has fired
/// it follows the same touch, for a wheel to be leaned into.
final class TipHoldRecognizer: UIGestureRecognizer {
    /// Asked at the moment the hold is long enough: true when it was one.
    var held: (CGPoint) -> Bool = { _ in false }
    var moved: (CGPoint) -> Void = { _ in }
    var lifted: () -> Void = {}
    var cancelled: () -> Void = {}

    private var hold: (touch: UITouch, tip: TipHold)?
    private var isHeld = false
    private var timer: Timer?

    init() {
        super.init(target: nil, action: nil)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
        var types = [NSNumber(value: UITouch.TouchType.pencil.rawValue)]
        #if targetEnvironment(simulator)
        // A finger stands in for the Pencil there, as it does for the ink.
        types.append(NSNumber(value: UITouch.TouchType.direct.rawValue))
        #endif
        allowedTouchTypes = types
    }

    override func canPrevent(_ other: UIGestureRecognizer) -> Bool { false }
    override func canBePrevented(by other: UIGestureRecognizer) -> Bool { false }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        guard hold == nil, touches.count == 1, let touch = touches.first,
              !sequence(first: touch.view, next: { $0?.superview }).contains(where: { $0 is UIControl })
        else {
            // A second finger, in the simulator, is a pan.
            if !isHeld { stop() }
            return
        }
        hold = (touch, TipHold(at: touch.preciseLocation(in: view), now: touch.timestamp))
        let left = touch.timestamp + TipHold.time - CACurrentMediaTime()
        let timer = Timer(timeInterval: max(0, left) + 0.001, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.due() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func due() {
        guard let hold, hold.tip.isDue(at: CACurrentMediaTime()) else { return }
        isHeld = held(hold.tip.start)
        if !isHeld { stop() }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard var hold, touches.contains(hold.touch) else { return }
        let point = hold.touch.preciseLocation(in: view)
        if isHeld {
            moved(point)
            return
        }
        hold.tip.moved(to: point)
        self.hold = hold
        if hold.tip.hasMoved { stop() }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        if isHeld, let hold, touches.contains(hold.touch) { lifted() }
        state = .failed
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        if isHeld, let hold, touches.contains(hold.touch) { cancelled() }
        state = .failed
    }

    /// This touch is writing, and nothing more of it is looked at.
    private func stop() {
        timer?.invalidate()
        timer = nil
        state = .failed
    }

    override func reset() {
        super.reset()
        timer?.invalidate()
        timer = nil
        hold = nil
        isHeld = false
    }
}

private extension UITouch {
    /// The widest a fingertip is on the glass, as `TwoFingerTap` has it.
    var isSideOfHand: Bool { type == .direct && majorRadius > TwoFingerTap.fingertip }

    /// The Pencil's, or a pointer's, which means a place as exactly.
    var isPencils: Bool {
        #if targetEnvironment(simulator)
        // A finger draws there, and is the Pencil to the page.
        return true
        #else
        return type != .direct
        #endif
    }
}
