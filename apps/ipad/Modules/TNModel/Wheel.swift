import CoreGraphics
import Foundation

/// The hand the person writes with, which says where the Pencil's barrel lies
/// and so which way the wheel opens.
package enum WritingHand: String, CaseIterable, Codable, Sendable {
    case right, left

    /// The way from the tip to the hand, in degrees clockwise from the right
    /// of the screen.
    package var barrel: Double { self == .right ? 50 : 130 }
}

/// Somewhere on the wheel a tip can point at.
package enum WheelSpot: Hashable, Sendable {
    /// One of the six places round the tip, by its number clockwise from the
    /// lowest for the right hand, and the same places mirrored for the left.
    case place(Int)
    /// One of what a place shows past the ring, by its number clockwise.
    case option(of: Int, Int)

    /// The place it is, or is one of the options of.
    package var place: Int {
        switch self {
        case .place(let place), .option(let place, _): place
        }
    }
}

/// What a place shows past the ring.
package struct WheelFan: Equatable, Sendable {
    /// How many there are, in runs with a gap between them: five colors and
    /// three widths.
    package let runs: [Int]
    /// Whether they stand past their own place, as an eraser's modes do,
    /// rather than round the whole wheel.
    package let isPastItsPlace: Bool

    package init(_ runs: [Int], isPastItsPlace: Bool = false) {
        self.runs = runs.filter { $0 > 0 }
        self.isPastItsPlace = isPastItsPlace
    }

    package static let none = WheelFan([])
    package var count: Int { runs.reduce(0, +) }
}

/// Where the wheel is and where each thing on it stands: the one geometry the
/// canvas points into and the app draws from. Angles are in degrees clockwise
/// from the right, as the screen has them.
///
/// The six places keep their directions wherever the wheel is, so a lean
/// learned in the middle of a page is the same lean in its corner. Only what
/// is past the ring turns, as far as it must to stay on the screen.
package struct WheelRing: Equatable, Sendable {
    package static let placeCount = 6
    /// From the middle to a place's middle, and how large it is.
    package static let placeRadius: CGFloat = 84
    package static let placeSize: CGFloat = 46
    /// The same for what is past the ring.
    package static let optionRadius: CGFloat = 146
    package static let optionSize: CGFloat = 44
    /// Between neighbors on the ring, past it, and between two runs past it.
    static let placeStep = 38.0
    static let optionStep = 19.0
    static let runStep = 29.0

    /// Nearer the middle than this points at nothing.
    static let middle: CGFloat = 26
    /// Where the ring ends and what is past it begins, and where that ends.
    static let ringEnd: CGFloat = 114
    package static let fanEnd: CGFloat = 210
    /// How far to the side of its middle a place and an option are still
    /// meant. A lean with nothing to see is given more.
    static let placeHalf = 20.0
    static let optionHalf = 12.0
    static let leanHalf = 34.0
    /// Round the place the tip was, the page keeps every touch, whatever part
    /// of a wheel that stepped in lies over it.
    static let tipReach: CGFloat = 14

    /// Where the tip was as it opened, which a lean is measured from.
    package let tip: CGPoint
    /// The wheel's middle: the tip, stepped in from an edge it is near.
    package let center: CGPoint
    package let hand: WritingHand
    /// Each place's angle, and those of what it shows.
    package let places: [Double]
    package let options: [[Double]]
    /// The place whose options show until another is pointed at.
    package let held: Int?
    /// Whether it is seen only after a pause.
    package let waits: Bool

    /// `clear` is the room the places keep to, clear of the bars; `screen`
    /// what the options may use besides.
    package init(tip: CGPoint, hand: WritingHand, fans: [WheelFan], held: Int?, waits: Bool, clear: CGRect, screen: CGRect) {
        let axis = hand.barrel + 180
        var places = Self.spread([Self.placeCount], step: Self.placeStep, about: axis)
        // The same place is the same lean, mirrored for the other hand.
        if hand == .left { places.reverse() }
        let reach = Self.placeSize / 2 + 10
        let corners = places.map { Self.point($0, Self.placeRadius, from: .zero) }
        center = CGPoint(
            x: Self.step(tip.x, from: clear.minX - corners.map(\.x).min()! + reach, to: clear.maxX - corners.map(\.x).max()! - reach),
            y: Self.step(tip.y, from: clear.minY - corners.map(\.y).min()! + reach, to: clear.maxY - corners.map(\.y).max()! - reach)
        )
        self.tip = tip
        self.hand = hand
        self.places = places
        self.held = held
        self.waits = waits
        let middle = center
        options = fans.enumerated().map { index, fan in
            let about = fan.isPastItsPlace ? places[index] : axis
            return Self.turned(Self.spread(fan.runs, step: Self.optionStep, about: about), from: middle, toFit: screen)
        }
    }

    /// The middle of `spot`, or nil for one it has not.
    package func point(of spot: WheelSpot) -> CGPoint? {
        switch spot {
        case .place(let place):
            places.indices.contains(place) ? Self.point(places[place], Self.placeRadius, from: center) : nil
        case .option(let place, let option):
            options.indices.contains(place) && options[place].indices.contains(option)
                ? Self.point(options[place][option], Self.optionRadius, from: center) : nil
        }
    }

    /// What is under `point`, with `lead`'s options past the ring.
    package func spot(at point: CGPoint, lead: Int?) -> WheelSpot? {
        let (distance, angle) = Self.way(from: center, to: point)
        if distance < Self.middle { return nil }
        if distance < Self.ringEnd {
            return Self.nearest(angle, in: places, within: Self.placeHalf).map(WheelSpot.place)
        }
        guard distance < Self.fanEnd, let lead, options.indices.contains(lead) else { return nil }
        return Self.nearest(angle, in: options[lead], within: Self.optionHalf).map { .option(of: lead, $0) }
    }

    /// The place a lean to `point` means with nothing to see: its direction
    /// from where the tip was, however far it goes.
    package func lean(to point: CGPoint) -> WheelSpot? {
        let (distance, angle) = Self.way(from: tip, to: point)
        guard distance >= Self.middle else { return nil }
        return Self.nearest(angle, in: places, within: Self.leanHalf).map(WheelSpot.place)
    }

    // MARK: Angles

    package static func point(_ angle: Double, _ radius: CGFloat, from middle: CGPoint) -> CGPoint {
        let radians = angle * .pi / 180
        return CGPoint(x: middle.x + radius * cos(radians), y: middle.y + radius * sin(radians))
    }

    /// Runs of angles, `step` apart, the whole centered `about` one.
    static func spread(_ runs: [Int], step: Double, about middle: Double) -> [Double] {
        var angles: [Double] = []
        var at = 0.0
        for run in runs {
            if !angles.isEmpty { at += runStep - step }
            for _ in 0..<run {
                angles.append(at)
                at += step
            }
        }
        guard let last = angles.last else { return [] }
        return angles.map { $0 - last / 2 + middle }
    }

    /// `value` kept between the two, or halfway when there is no room.
    private static func step(_ value: CGFloat, from least: CGFloat, to most: CGFloat) -> CGFloat {
        least <= most ? min(max(value, least), most) : (least + most) / 2
    }

    private static func way(from middle: CGPoint, to point: CGPoint) -> (distance: CGFloat, angle: Double) {
        let (dx, dy) = (point.x - middle.x, point.y - middle.y)
        return (hypot(dx, dy), Double(atan2(dy, dx)) * 180 / .pi)
    }

    private static func nearest(_ angle: Double, in angles: [Double], within half: Double) -> Int? {
        let apart = angles.map { abs(((angle - $0).truncatingRemainder(dividingBy: 360) + 540).truncatingRemainder(dividingBy: 360) - 180) }
        guard let least = apart.min(), least < half else { return nil }
        return apart.firstIndex(of: least)
    }

    /// The options turned together, by the least that has every one of them
    /// inside `screen`, or the turn that cuts least when none does.
    private static func turned(_ angles: [Double], from middle: CGPoint, toFit screen: CGRect) -> [Double] {
        guard !angles.isEmpty else { return [] }
        let reach = optionSize / 2 + 4
        var best = angles, least = CGFloat.infinity
        for step in 0..<72 {
            let turn = Double(step.isMultiple(of: 2) ? -(step / 2) : (step + 1) / 2) * 5
            let tried = angles.map { $0 + turn }
            let cut = tried.reduce(CGFloat.zero) { cut, angle in
                let at = point(angle, optionRadius, from: middle)
                return cut + max(0, screen.minX + reach - at.x) + max(0, at.x - screen.maxX + reach)
                    + max(0, screen.minY + reach - at.y) + max(0, at.y - screen.maxY + reach)
            }
            if cut < least - 0.5 { (best, least) = (tried, cut) }
            if least < 0.5 { break }
        }
        return best
    }
}

/// What the wheel shows as it is pointed into. Reported when it changes,
/// never as the tip moves.
package struct WheelSight: Equatable, Sendable {
    package let isShown: Bool
    package let pointed: WheelSpot?
    /// The place whose options stand past the ring.
    package let lead: Int?

    package init(isShown: Bool, pointed: WheelSpot?, lead: Int?) {
        self.isShown = isShown
        self.pointed = pointed
        self.lead = lead
    }
}

/// One use of the wheel, from the gesture that opened it: what the tip points
/// at, when it is seen, and what letting go picks. Every decision of it is
/// here, with no view and no clock but the ones it is given.
package struct WheelLean: Equatable, Sendable {
    /// A tip still for this long is waiting to see it.
    package static let pause: TimeInterval = 0.2
    /// Within this the tip has not leaned: a hand is never quite still.
    static let still: CGFloat = 4
    /// The tip has to have gone this far for letting go to pick anything, so
    /// a wheel that stepped in under it is not picked from.
    static let leaves: CGFloat = 18

    package let ring: WheelRing
    /// The squeeze or the tip that opened it has not let go.
    package private(set) var isHeld = true
    package private(set) var isShown: Bool
    package private(set) var pointed: WheelSpot?
    private var lead: Int?
    private var hasLeft = false
    private var at: CGPoint
    private var rest: CGPoint
    private var restedAt: TimeInterval

    package init(ring: WheelRing, now: TimeInterval) {
        self.ring = ring
        isShown = !ring.waits
        at = ring.tip
        rest = ring.tip
        restedAt = now
    }

    package var sight: WheelSight { WheelSight(isShown: isShown, pointed: pointed, lead: lead ?? ring.held) }

    package mutating func move(to point: CGPoint, now: TimeInterval) {
        at = point
        if hypot(point.x - ring.tip.x, point.y - ring.tip.y) > Self.leaves { hasLeft = true }
        if hypot(point.x - rest.x, point.y - rest.y) > Self.still {
            rest = point
            restedAt = now
        }
        aim()
    }

    /// Time passing with nothing moving: a pause shows it.
    package mutating func tick(now: TimeInterval) {
        guard !isShown, now - restedAt >= Self.pause else { return }
        isShown = true
        aim()
    }

    /// The Pencil went out of the screen's reach. A lean still held is meant;
    /// over a wheel that stands, nothing is pointed at.
    package mutating func leave() {
        if !isHeld { pointed = nil }
    }

    /// The squeeze or the tip let go: what it picks, or nil for a wheel that
    /// stays up to be touched.
    package mutating func letGo() -> WheelSpot? {
        guard isHeld else { return nil }
        isHeld = false
        if let pointed { return pointed }
        isShown = true
        aim()
        return nil
    }

    /// The place or option a touch at `point` is on, or nil where the touch
    /// is the page's: beside the wheel, in its middle, before it is seen, and
    /// where the tip was.
    package func touched(at point: CGPoint) -> WheelSpot? {
        guard isShown, hypot(point.x - ring.tip.x, point.y - ring.tip.y) >= WheelRing.tipReach else { return nil }
        return ring.spot(at: point, lead: lead ?? ring.held)
    }

    /// A touch landed on `spot`.
    package mutating func press(at point: CGPoint) {
        at = point
        hasLeft = true
        aim()
    }

    /// The touch lifted where it may pick.
    package mutating func lift(at point: CGPoint) -> WheelSpot? {
        press(at: point)
        return pointed
    }

    package mutating func cancelTouch() { pointed = nil }

    private mutating func aim() {
        guard hasLeft else { return }
        pointed = isShown ? ring.spot(at: at, lead: lead ?? ring.held) : ring.lean(to: at)
        if case .place(let place)? = pointed {
            lead = place
        } else if hypot(at.x - ring.center.x, at.y - ring.center.y) < WheelRing.middle {
            lead = nil
        }
    }
}

/// Whether a Pencil that touched and has not moved is making a gesture: asked
/// of one touch, once. A tip that has gone anywhere is writing until it
/// lifts.
package struct TipHold: Equatable, Sendable {
    /// How long, and within how many screen points.
    package static let time: TimeInterval = 0.35
    package static let drift: CGFloat = 4

    package let start: CGPoint
    package let began: TimeInterval
    package private(set) var hasMoved = false

    package init(at start: CGPoint, now: TimeInterval) {
        self.start = start
        began = now
    }

    package mutating func moved(to point: CGPoint) {
        if hypot(point.x - start.x, point.y - start.y) > Self.drift { hasMoved = true }
    }

    package func isDue(at now: TimeInterval) -> Bool { !hasMoved && now - began >= Self.time }
}

/// What a quick tap of two or of three fingers does.
package enum FingerTapEffect: String, CaseIterable, Codable, Sendable {
    case undo, redo, editMenu, fitPage, nothing
}

/// What two quick taps of one finger do.
package enum FingerDoubleTapEffect: String, CaseIterable, Codable, Sendable {
    case typeHere, fitPage, nothing
}

/// What the fingers do on the page besides moving it.
package struct FingerTaps: Equatable, Sendable {
    package var two: FingerTapEffect
    package var three: FingerTapEffect
    package var double: FingerDoubleTapEffect

    package init(two: FingerTapEffect = .undo, three: FingerTapEffect = .editMenu, double: FingerDoubleTapEffect = .typeHere) {
        self.two = two
        self.three = three
        self.double = double
    }

    package static let builtIn = FingerTaps()
}
