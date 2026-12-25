import CoreGraphics
import Testing
@testable import TNCanvas
@testable import TNModel
import UIKit

/// What two fingers' tap is, and everything it must not be taken for, asked
/// of the rule itself and of a hosted canvas in each state a hand finds it in
/// (`Docs/Contract.md`, *Two fingers' tap undoes*).
@Suite("Two fingers' tap")
@MainActor
final class TwoFingerTapTests: HostingSuite {
    /// One finger of a gesture: where it lands, when, where it goes, when it
    /// leaves, and how wide it is.
    private struct Touch {
        var at: CGPoint
        var down: Double
        var up: Double
        var to: CGPoint?
        var radius: CGFloat = 22
        var widens: CGFloat?
    }

    private typealias Around = TwoFingerTap.Surroundings

    /// The touches played in the order they happen.
    private func play(_ touches: [Touch], landing: Around = Around(), leaving: Around? = nil) -> TwoFingerTap.Verdict? {
        enum Step { case down(Int), move(Int), up(Int) }
        var steps: [(Double, Step)] = []
        for (index, touch) in touches.enumerated() {
            steps.append((touch.down, .down(index)))
            steps.append(((touch.down + touch.up) / 2, .move(index)))
            steps.append((touch.up, .up(index)))
        }
        var tap = TwoFingerTap(), verdict: TwoFingerTap.Verdict?
        for (time, step) in steps.sorted(by: { $0.0 < $1.0 }) {
            switch step {
            case .down(let i): tap.landed(i, at: touches[i].at, radius: touches[i].radius, time: time, around: landing)
            case .move(let i): tap.moved(i, to: touches[i].to ?? touches[i].at, radius: touches[i].widens ?? touches[i].radius)
            case .up(let i):
                if let answer = tap.left(i, at: touches[i].to ?? touches[i].at, time: time, around: leaving ?? landing) {
                    #expect(verdict == nil, "one answer for one gesture")
                    verdict = answer
                }
            }
        }
        return verdict
    }

    private let index = Touch(at: CGPoint(x: 300, y: 400), down: 10, up: 10.12)
    private let middle = Touch(at: CGPoint(x: 360, y: 380), down: 10.02, up: 10.14)

    @Test("Two fingers down together and up at once are a tap, by the box round them")
    func aTap() {
        #expect(play([index, middle]) == .tap(CGRect(x: 300, y: 380, width: 60, height: 20)))
        var late = middle
        late.down = 10.11
        late.up = 10.28
        #expect(play([index, late]) == .tap(CGRect(x: 300, y: 380, width: 60, height: 20)), "as slowly as a tap goes")
        var slid = middle
        slid.to = CGPoint(x: 368, y: 384)
        #expect(play([index, slid]) != nil && play([index, slid]) != .no(.moved), "a finger that rolls as it lifts")
    }

    @Test("One finger, three, and two one after the other are not")
    func theWrongFingers() {
        #expect(play([index]) == .no(.oneFinger))
        #expect(play([index, middle, Touch(at: CGPoint(x: 420, y: 400), down: 10.03, up: 10.13)]) == .no(.moreFingers), "three open the edit menu")
        #expect(play([index, middle, Touch(at: CGPoint(x: 420, y: 400), down: 10.13, up: 10.2)]) == .no(.moreFingers), "however late the third")
        var after = middle
        after.down = 10.2
        after.up = 10.28
        var held = index
        held.up = 10.29
        #expect(play([held, after]) == .no(.notTogether), "a finger resting, and another")
        #expect(play([index, Touch(at: CGPoint(x: 700, y: 900), down: 10.02, up: 10.14)]) == .no(.twoHands), "a thumb on the edge and a finger")
    }

    @Test("A hand laid down is not: it stays, and it is wide")
    func aHand() {
        var resting = middle
        resting.up = 12
        #expect(play([index, resting]) == .no(.tooLong))
        var stays = [index, middle]
        stays[0].up = 10.5
        stays[1].up = 10.5
        #expect(play(stays) == .no(.tooLong))
        var side = middle
        side.radius = 60
        #expect(play([index, side]) == .no(.wide))
        side.radius = 25
        side.widens = 70
        #expect(play([index, side]) == .no(.wide), "a hand that settles as it lands")
    }

    @Test("A pinch, a pan, a turn and a swipe are not, at their start or at their end")
    func movement() {
        var apart = middle, near = index
        apart.to = CGPoint(x: 390, y: 360)
        near.to = CGPoint(x: 270, y: 420)
        #expect(play([near, apart]) == .no(.moved), "a pinch")
        var left = index, right = middle
        left.to = CGPoint(x: 260, y: 400)
        right.to = CGPoint(x: 320, y: 380)
        #expect(play([left, right]) == .no(.moved), "a swipe")
        #expect(play([index, middle], landing: Around(isBusy: true)) == .no(.busy), "fingers that land on a page still moving")
        #expect(play([index, middle], leaving: Around(isBusy: true)) == .no(.busy), "and ones that leave it moving")
    }

    @Test("A hand beside the Pencil is not: with it down, over the page, or gone a moment ago")
    func thePencil() {
        #expect(play([index, middle], landing: Around(pencilIsHere: true)) == .no(.pencil))
        #expect(play([index, middle], leaving: Around(pencilIsHere: true)) == .no(.pencil), "it came while the fingers were down")
        #expect(play([index, middle], landing: Around(pencilLeft: 9.8)) == .no(.pencil), "it lifted a fifth of a second ago")
        #expect(play([index, middle], landing: Around(pencilLeft: 9.2)) != .no(.pencil), "it has been put down")
    }

    @Test("The first thing that made it no tap is kept, and the next gesture starts afresh")
    func startsAfresh() {
        var tap = TwoFingerTap()
        tap.landed(1, at: .zero, radius: 80, time: 0, around: Around())
        #expect(tap.left(1, at: .zero, time: 0.1, around: Around()) == .no(.wide))
        tap.landed(1, at: .zero, radius: 20, time: 1, around: Around())
        tap.cancelled()
        #expect(tap.left(1, at: .zero, time: 1.1, around: Around()) == nil, "the system took it back")
        tap.landed(1, at: .zero, radius: 20, time: 2, around: Around())
        tap.landed(2, at: CGPoint(x: 50, y: 0), radius: 20, time: 2.01, around: Around())
        #expect(tap.left(2, at: CGPoint(x: 50, y: 0), time: 2.1, around: Around()) == nil, "one is still down")
        #expect(tap.left(1, at: .zero, time: 2.12, around: Around()) == .tap(CGRect(x: 0, y: 0, width: 50, height: 0)))
    }

    // MARK: What the canvas says is going on

    /// Long enough after the page came on screen that nothing of it moves.
    private func settled(_ runtime: PagedCanvasController) async throws {
        try await waitUntil { !runtime.aroundFingers().isBusy }
    }

    @Test("A stroke, an open text box, and a drag of a selection keep it from undoing; a selection at rest does not")
    func whatIsUnderWay() async throws {
        let reporter = RecordingReporter()
        let image = imageLayer(x: 100, y: 200)
        let (runtime, page, canvas) = try livePage(reporter, layers: [image, textLayer("hi", x: 100, y: 500)])
        try await settled(runtime)

        canvas.tapped(at: CGPoint(x: 160, y: 240))
        let frame = try #require(canvas.overlayView.subviews.compactMap { $0 as? LayerSelectionView }.first)
        #expect(!runtime.aroundFingers().isBusy, "something selected is not something going on")
        frame.beginDrag(at: CGPoint(x: 60, y: 40))
        frame.continueDrag(to: CGPoint(x: 90, y: 60), by: CGPoint(x: 30, y: 20))
        #expect(runtime.aroundFingers().isBusy)
        frame.endDrag()
        #expect(!runtime.aroundFingers().isBusy)

        penDown(on: canvas, at: CGPoint(x: 400, y: 300))
        #expect(runtime.aroundFingers().isBusy, "a lasso being drawn")
        canvas.toolEnded([penSample(CGPoint(x: 420, y: 320), t: 0.1)])
        let left = CACurrentMediaTime() - runtime.aroundFingers().pencilLeft
        #expect(left >= 0 && left < 0.5, "and the hand that drew it has only just finished")

        runtime.apply(CanvasEnvironment(tool: .text(.body, .leading), theme: .macaron, appearance: .light))
        canvas.tapped(at: CGPoint(x: 400, y: 700))
        #expect(runtime.aroundFingers().isBusy, "a text box on its way up")
        _ = page
        _ = runtime.retireAll()
    }

    @Test("The switch turns the gesture off, and no other gesture waits for it")
    func theSwitch() throws {
        let reporter = RecordingReporter()
        let (runtime, _, _) = try livePage(reporter, layers: [])
        let gesture = try #require(runtime.view.gestureRecognizers?.compactMap { $0 as? TwoFingerTapRecognizer }.first)
        let menu = try #require(runtime.view.gestureRecognizers?.compactMap { $0 as? UITapGestureRecognizer }.first { $0.numberOfTouchesRequired == 3 })
        #expect(gesture.isEnabled)
        #expect(!gesture.canPrevent(menu) && !gesture.canBePrevented(by: menu))
        #expect(!gesture.cancelsTouchesInView && !gesture.delaysTouchesBegan && !gesture.delaysTouchesEnded)
        #expect(gesture.allowedTouchTypes == [NSNumber(value: UITouch.TouchType.direct.rawValue)], "the Pencil's touches never reach it")
        runtime.apply(CanvasEnvironment(tool: .lasso(.freehand), theme: .macaron, appearance: .light, fingerTaps: FingerTaps(two: .nothing)))
        #expect(!gesture.isEnabled)
        _ = runtime.retireAll()
    }
}
