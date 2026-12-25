import CoreGraphics
import Foundation
import UIKit

/// Whether two fingers on the page were a tap, which undoes, or anything
/// else: a hand resting, a pinch, a scroll, a swipe, or a hand that is
/// writing. Told each touch as it comes, moves and goes, it answers once the
/// last finger has left (`Docs/Contract.md`, *Two fingers' tap undoes*).
///
/// Every doubt is a no. An undo nobody asked for takes ink away while a
/// person is looking at something else, and a tap that is missed is tapped
/// again.
struct TwoFingerTap {
    /// How long after the first finger the second may land.
    static let together: TimeInterval = 0.12
    /// The longest from the first finger down to the last one up. A hand laid
    /// down to write stays.
    static let longest: TimeInterval = 0.3
    /// How far a finger may slide, in screen points: as far as UIKit lets a
    /// tap before a scroll begins.
    static let drift: CGFloat = 10
    /// The widest touch that is a fingertip, by its radius in points. The
    /// side of a hand is wider.
    static let fingertip: CGFloat = 45
    /// The furthest apart two fingers of one hand tap: further, and it is a
    /// finger of each, one of them holding the iPad.
    static let span: CGFloat = 260
    /// How long after the Pencil was last on the page or over it a hand is
    /// still the hand that writes.
    static let afterPencil: TimeInterval = 0.7

    /// What else is going on, as a finger lands or leaves.
    struct Surroundings: Equatable {
        /// The Pencil is on the page, or over it.
        var pencilIsHere = false
        /// When it, or any use of a tool, last was.
        var pencilLeft: TimeInterval = -.infinity
        /// Something is under way that a finger is part of or an undo would
        /// land in the middle of: a scroll or a zoom, a page turning, a drag
        /// or a resize, a lasso, a text box.
        var isBusy = false
    }

    enum Refusal: Equatable {
        case oneFinger, moreFingers, notTogether, tooLong, moved, wide, twoHands, pencil, busy, cancelled
    }

    enum Verdict: Equatable {
        case no(Refusal)
        /// A tap, by the box round the two fingers.
        case tap(CGRect)
    }

    private struct Finger {
        let start: CGPoint
        let landed: TimeInterval
    }

    private var down: [Int: Finger] = [:]
    private var landed: [Finger] = []
    /// The first thing that made this no tap, kept until every finger is up.
    private var refusal: Refusal?

    private mutating func refuse(_ why: Refusal) { if refusal == nil { refusal = why } }

    private mutating func look(_ around: Surroundings, at time: TimeInterval) {
        if around.pencilIsHere || time - around.pencilLeft < Self.afterPencil { refuse(.pencil) }
        if around.isBusy { refuse(.busy) }
    }

    mutating func landed(_ finger: Int, at point: CGPoint, radius: CGFloat, time: TimeInterval, around: Surroundings) {
        let new = Finger(start: point, landed: time)
        down[finger] = new
        landed.append(new)
        look(around, at: time)
        if radius > Self.fingertip { refuse(.wide) }
        if landed.count > 2 { refuse(.moreFingers) }
        guard landed.count == 2, let first = landed.first else { return }
        if time - first.landed > Self.together { refuse(.notTogether) }
        if hypot(point.x - first.start.x, point.y - first.start.y) > Self.span { refuse(.twoHands) }
    }

    mutating func moved(_ finger: Int, to point: CGPoint, radius: CGFloat) {
        guard let start = down[finger]?.start else { return }
        if hypot(point.x - start.x, point.y - start.y) > Self.drift { refuse(.moved) }
        // A hand settling widens after it lands.
        if radius > Self.fingertip { refuse(.wide) }
    }

    /// The answer when `finger` was the last one up, and nil while another is
    /// still down.
    mutating func left(_ finger: Int, at point: CGPoint, time: TimeInterval, around: Surroundings) -> Verdict? {
        moved(finger, to: point, radius: 0)
        guard down.removeValue(forKey: finger) != nil else { return nil }
        guard down.isEmpty else { return nil }
        look(around, at: time)
        if let first = landed.first, time - first.landed > Self.longest { refuse(.tooLong) }
        if landed.count < 2 { refuse(.oneFinger) }
        let answer: Verdict
        if let refusal {
            answer = .no(refusal)
        } else {
            answer = .tap(landed.reduce(CGRect.null) { $0.union(CGRect(origin: $1.start, size: .zero)) })
        }
        self = TwoFingerTap()
        return answer
    }

    /// The system took the touches back, as it does a palm's.
    mutating func cancelled() { self = TwoFingerTap() }
}

/// Feeds `TwoFingerTap` the fingers on the page. It never recognizes, so it
/// holds up no gesture beside it and none holds it up: a tap, a pinch and a
/// three-finger tap are as they were.
final class TwoFingerTapRecognizer: UIGestureRecognizer {
    /// What else is going on, asked as each finger lands and as the last
    /// leaves.
    var surroundings: () -> TwoFingerTap.Surroundings = { .init(isBusy: true) }
    /// The two fingers of a tap, in the view's coordinates.
    var tapped: (CGRect) -> Void = { _ in }

    private var tap = TwoFingerTap()

    init() {
        super.init(target: nil, action: nil)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
        allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
    }

    override func canPrevent(_ other: UIGestureRecognizer) -> Bool { false }
    override func canBePrevented(by other: UIGestureRecognizer) -> Bool { false }

    private func around(_ event: UIEvent) -> TwoFingerTap.Surroundings {
        var around = surroundings()
        if event.allTouches?.contains(where: { $0.type == .pencil }) == true { around.pencilIsHere = true }
        return around
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        let around = around(event)
        for touch in touches.sorted(by: { $0.timestamp < $1.timestamp }) {
            // A finger on a button is pressing it.
            if sequence(first: touch.view, next: { $0?.superview }).contains(where: { $0 is UIControl || $0 is SelectionBar || $0 is ZoomPill }) {
                ignore(touch, for: event)
                continue
            }
            tap.landed(touch.hash, at: touch.location(in: view), radius: touch.majorRadius, time: touch.timestamp, around: around)
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        for touch in touches { tap.moved(touch.hash, to: touch.location(in: view), radius: touch.majorRadius) }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        var around: TwoFingerTap.Surroundings?
        for touch in touches {
            let now = around ?? self.around(event)
            around = now
            guard let verdict = tap.left(touch.hash, at: touch.location(in: view), time: touch.timestamp, around: now) else { continue }
            state = .failed
            if case .tap(let fingers) = verdict { tapped(fingers) }
        }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        tap.cancelled()
        state = .failed
    }

    override func reset() {
        super.reset()
        tap = TwoFingerTap()
    }
}
