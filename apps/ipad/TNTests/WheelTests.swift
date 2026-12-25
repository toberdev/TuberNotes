import CoreGraphics
import Foundation
import Testing
@testable import TNEditor
@testable import TNModel

/// Where the wheel is and what a tip points at, with no Pencil and no view
/// (`Docs/Contract.md`, *The wheel is the editor's, drawn by the app, and
/// aimed by the canvas*).
@Suite("The wheel")
struct WheelTests {
    private let screen = CGRect(x: 0, y: 0, width: 834, height: 1210)
    /// The pen with its colors and widths, and a tool with choices of its own.
    private let fans = [WheelFan([5]), .none, WheelFan([5, 3]), WheelFan([3], isPastItsPlace: true), WheelFan([5, 3]), WheelFan([2], isPastItsPlace: true)]

    private func ring(
        at tip: CGPoint = CGPoint(x: 420, y: 600), hand: WritingHand = .right, held: Int? = 4, waits: Bool = true
    ) -> WheelRing {
        WheelRing(tip: tip, hand: hand, fans: fans, held: held, waits: waits, clear: screen, screen: screen)
    }

    /// `distance` from `tip` toward a place.
    private func toward(_ place: Int, of ring: WheelRing, _ distance: CGFloat = 60) -> CGPoint {
        WheelRing.point(ring.places[place], distance, from: ring.tip)
    }

    // MARK: Where things are

    @Test("The places go round from the lowest, away from the barrel, and mirror for the left hand")
    func places() {
        let right = ring(), left = ring(hand: .left)
        #expect(right.places == [135, 173, 211, 249, 287, 325])
        for place in 0..<WheelRing.placeCount {
            let one = right.point(of: .place(place))!, other = left.point(of: .place(place))!
            #expect(abs((one.x - 420) + (other.x - 420)) < 0.01 && abs(one.y - other.y) < 0.01, "place \(place)")
        }
        #expect(right.point(of: .place(0))!.y > 600, "the first is the lowest")
    }

    @Test("Colors, then widths, stand past the ring where the drawing has them")
    func fan() {
        #expect(ring().options[2] == [158.5, 177.5, 196.5, 215.5, 234.5, 263.5, 282.5, 301.5])
        #expect(ring().options[3] == [230, 249, 268], "an eraser's modes are past the eraser")
        #expect(ring().options[1].isEmpty)
    }

    @Test("Wherever the tip is, in any window, nothing is cut off and no place changes direction")
    func edges() {
        for size in [CGSize(width: 834, height: 1210), CGSize(width: 1210, height: 834), CGSize(width: 1376, height: 1032), CGSize(width: 390, height: 1210)] {
            let screen = CGRect(origin: .zero, size: size), clear = screen.inset(by: 90, bottom: 20)
            for x in stride(from: 0, through: size.width, by: 13) {
                for y in stride(from: 0, through: size.height, by: 13) {
                    for hand in WritingHand.allCases {
                        let ring = WheelRing(tip: CGPoint(x: x, y: y), hand: hand, fans: fans, held: 4, waits: true, clear: clear, screen: screen)
                        #expect(Set(ring.places) == Set(self.ring(hand: hand).places))
                        for place in 0..<WheelRing.placeCount {
                            let at = ring.point(of: .place(place))!, half = WheelRing.placeSize / 2
                            #expect(clear.contains(CGRect(x: at.x, y: at.y, width: 0, height: 0).insetBy(dx: -half, dy: -half)), "place \(place) from \(x), \(y)")
                            for option in ring.options[place].indices {
                                let at = ring.point(of: .option(of: place, option))!, half = WheelRing.optionSize / 2
                                #expect(screen.contains(CGRect(x: at.x, y: at.y, width: 0, height: 0).insetBy(dx: -half, dy: -half)), "option \(option) of \(place) from \(x), \(y) in \(size)")
                            }
                        }
                    }
                }
            }
        }
    }

    @Test("Every place and option is what is under its own middle, and beside the wheel is nothing")
    func spots() {
        let ring = ring()
        for place in 0..<WheelRing.placeCount {
            #expect(ring.spot(at: ring.point(of: .place(place))!, lead: nil) == .place(place))
            for option in ring.options[place].indices {
                let spot = WheelSpot.option(of: place, option)
                #expect(ring.spot(at: ring.point(of: spot)!, lead: place) == spot)
                #expect(ring.spot(at: ring.point(of: spot)!, lead: nil) == nil, "what is not showing cannot be touched")
            }
        }
        #expect(ring.spot(at: ring.center, lead: 4) == nil)
        #expect(ring.spot(at: CGPoint(x: ring.center.x + 60, y: ring.center.y + 60), lead: 4) == nil, "the hand's side is the page's")
        #expect(ring.spot(at: CGPoint(x: ring.center.x - 260, y: ring.center.y), lead: 4) == nil)
    }

    // MARK: Leaning

    @Test("A lean let go before a pause picks by its direction, however far it went, and nothing is seen")
    func blind() {
        for place in 0..<WheelRing.placeCount {
            for distance in [30.0, 90, 400] {
                var lean = WheelLean(ring: ring(), now: 0)
                lean.move(to: toward(place, of: lean.ring, 12), now: 0.03)
                lean.move(to: toward(place, of: lean.ring, distance), now: 0.08)
                lean.tick(now: 0.1)
                #expect(!lean.isShown)
                #expect(lean.letGo() == .place(place), "place \(place) at \(distance)")
            }
        }
    }

    @Test("From a corner the same lean is the same place, though the wheel would stand elsewhere")
    func blindInACorner() {
        var lean = WheelLean(ring: ring(at: CGPoint(x: 5, y: 1200)), now: 0)
        #expect(lean.ring.center != lean.ring.tip)
        lean.move(to: toward(3, of: lean.ring), now: 0.05)
        #expect(lean.letGo() == .place(3))
    }

    @Test("A tip that has hardly moved picks nothing, and the wheel stays up to be touched")
    func noLean() {
        var lean = WheelLean(ring: ring(), now: 0)
        lean.move(to: toward(1, of: lean.ring, 10), now: 0.05)
        #expect(lean.letGo() == nil)
        #expect(lean.isShown && !lean.isHeld)
        #expect(lean.touched(at: lean.ring.point(of: .place(1))!) == .place(1))
        #expect(lean.letGo() == nil, "it lets go once")
    }

    @Test("A pause shows it: at the start, or at the end of a lean, but not during one")
    func pause() {
        var still = WheelLean(ring: ring(), now: 0)
        still.tick(now: 0.19)
        #expect(!still.isShown)
        still.tick(now: 0.2)
        #expect(still.isShown)

        var leaning = WheelLean(ring: ring(), now: 0)
        for step in 1...10 { leaning.move(to: toward(2, of: leaning.ring, CGFloat(step) * 8), now: Double(step) * 0.05) }
        leaning.tick(now: 0.55)
        #expect(!leaning.isShown, "half a second of moving is no pause")
        leaning.tick(now: 0.71)
        #expect(leaning.isShown && leaning.pointed == .place(2))

        #expect(WheelLean(ring: ring(waits: false), now: 0).isShown, "or at once, if that is asked for")
    }

    @Test("A wheel that stepped in under the tip is not picked from until the tip has gone somewhere, and the page has that spot")
    func steppedIn() {
        // The wheel's own place lies where the tip was.
        var lean = WheelLean(ring: ring(at: CGPoint(x: 30, y: 600)), now: 0)
        lean.tick(now: 0.3)
        let ring = lean.ring
        #expect(ring.spot(at: ring.tip, lead: nil) != nil)
        #expect(lean.pointed == nil)
        #expect(lean.letGo() == nil)
        #expect(lean.touched(at: ring.tip) == nil, "writing goes on where it was")
        #expect(lean.touched(at: ring.point(of: .place(4))!) == .place(4))
    }

    @Test("Pointing at a place shows its options, which stay while one is reached for, and the middle brings the held tool's back")
    func lead() {
        var lean = WheelLean(ring: ring(), now: 0)
        lean.tick(now: 0.3)
        #expect(lean.sight == WheelSight(isShown: true, pointed: nil, lead: 4))
        let ring = lean.ring
        lean.move(to: ring.point(of: .place(3))!, now: 0.4)
        #expect(lean.sight == WheelSight(isShown: true, pointed: .place(3), lead: 3))
        lean.move(to: ring.point(of: .option(of: 3, 2))!, now: 0.5)
        #expect(lean.sight == WheelSight(isShown: true, pointed: .option(of: 3, 2), lead: 3))
        lean.move(to: ring.center, now: 0.6)
        #expect(lean.sight == WheelSight(isShown: true, pointed: nil, lead: 4))
    }

    @Test("Letting go on a place or a color picks it; a Pencil lifted out of reach over a standing wheel points at nothing")
    func letGo() {
        var lean = WheelLean(ring: ring(), now: 0)
        lean.tick(now: 0.3)
        lean.move(to: lean.ring.point(of: .option(of: 4, 1))!, now: 0.4)
        lean.leave()
        #expect(lean.letGo() == .option(of: 4, 1), "a lean still held is meant")

        var standing = WheelLean(ring: ring(), now: 0)
        _ = standing.letGo()
        standing.move(to: standing.ring.point(of: .place(1))!, now: 0.4)
        #expect(standing.pointed == .place(1))
        standing.leave()
        #expect(standing.pointed == nil)
    }

    @Test("A touch picks where it lifts, not where it landed, and nothing beside the wheel")
    func touch() {
        var lean = WheelLean(ring: ring(), now: 0)
        #expect(lean.touched(at: lean.ring.point(of: .place(1))!) == nil, "not seen yet: the page has it")
        _ = lean.letGo()
        lean.press(at: lean.ring.point(of: .place(1))!)
        #expect(lean.pointed == .place(1))
        var slid = lean
        #expect(slid.lift(at: lean.ring.point(of: .place(2))!) == .place(2))
        #expect(lean.lift(at: CGPoint(x: 10, y: 10)) == nil)
    }

    // MARK: The tip held still

    @Test("A tip still for long enough is a gesture, and one that has moved never is, however long it then rests")
    func tipHold() {
        var hold = TipHold(at: CGPoint(x: 100, y: 100), now: 1)
        #expect(!hold.isDue(at: 1.34))
        hold.moved(to: CGPoint(x: 102, y: 103))
        #expect(hold.isDue(at: 1.35), "a hand is never quite still")
        hold.moved(to: CGPoint(x: 104, y: 104))
        hold.moved(to: CGPoint(x: 100, y: 100))
        #expect(!hold.isDue(at: 9))
    }
}

private extension CGRect {
    func inset(by top: CGFloat, bottom: CGFloat) -> CGRect {
        CGRect(x: minX, y: minY + top, width: width, height: height - top - bottom)
    }
}
