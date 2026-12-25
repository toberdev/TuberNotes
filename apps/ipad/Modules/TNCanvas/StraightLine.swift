import CoreGraphics
import Foundation
import TNCore
import TNModel

/// When a stroke lands as a straight line: the highlighter's. A stroke close to
/// straight lands straight when it lifts, and holding the Pencil still at the
/// end of any stroke straightens it there (`HoldUse`). The straight stroke
/// keeps its first and last real samples and no others.
///
/// The thresholds are taste, tuned on the maintainer's own writing (156
/// strokes over 15 points from the iPad library of 2026-12-18, which holds
/// a single highlighter stroke): strokes meant straight bow by under 0.07 of
/// their length, curves by 0.23 and more, and a 45° arc bows by 0.10.
enum StraightLine {
    /// The shortest straight line, in page points: a dab is left a dab.
    static let shortest: Double = 16
    /// How far a stroke may bow from the line between its ends, at most
    /// `bow` of that line's length, or `wobble` points on a short one.
    static let bow: Double = 0.05
    static let wobble: Double = 1.5
    /// How much longer than the line the stroke's own path may run: a
    /// stroke that doubles back is a scrub, not a line.
    static let detour: Double = 1.12
    /// How far the Pencil may drift while it rests at a stroke's end, in
    /// screen points. How long it rests is draw and hold's time.
    static let stillness: Double = 4

    /// Whether `points`, a stroke's in order, read as one straight line.
    static func isClose(_ points: [CGPoint]) -> Bool {
        guard let a = points.first, let b = points.last else { return false }
        let (dx, dy) = (Double(b.x - a.x), Double(b.y - a.y))
        let chord = hypot(dx, dy)
        guard chord >= shortest else { return false }
        var bowed = 0.0
        var path = 0.0
        var previous = a
        for point in points {
            bowed = max(bowed, abs(dx * Double(point.y - a.y) - dy * Double(point.x - a.x)) / chord)
            path += hypot(Double(point.x - previous.x), Double(point.y - previous.y))
            previous = point
        }
        return bowed <= max(wobble, bow * chord) && path <= detour * chord
    }

    /// The straight stroke from `first` to `last`, two real samples, drawn
    /// by the engine as every stroke is.
    static func stroke(_ pen: Pen, from first: PenSample, to last: PenSample) -> LiveStroke {
        let live = LiveStroke(pen: pen)
        live.add([first, last])
        return live
    }
}

/// A pen stroke under the Pencil that a hold may turn: its ends, and where
/// the Pencil last came to rest. Tracked per sample with nothing but
/// arithmetic; the canvas's recognizer is the only caller. Once the hold
/// has turned the stroke it keeps the stroke as the hand drew it, which the
/// report carries, and for draw and hold the shape the engine read.
struct HoldUse {
    let first: PenSample
    /// The highlighter's: the hold draws the stroke straight, and a stroke
    /// close to straight lands so when it lifts.
    let straightens: Bool
    private(set) var last: PenSample
    /// Where the Pencil came to rest, and when, in the samples' own clock and
    /// in the screen's, so a Pencil that sends nothing while still is caught
    /// by a frame tick.
    private(set) var rest: PenSample
    private(set) var restedAt: CFTimeInterval
    /// How long the Pencil must rest; infinite for a highlighter that only
    /// lands straight when it lifts.
    let hold: TimeInterval
    /// What the rest may do to a stroke that is not straightened: select
    /// the ink a loop circles, and turn the stroke into its shape.
    let selects: Bool
    let shapes: Bool
    /// The shapes the hold may make.
    let families: ShapeFamilies
    /// The rest the canvas found nothing to turn the stroke into at: the
    /// next is a rest somewhere else.
    private var passedOver = false
    /// What the hold turned the stroke into, once it has.
    private(set) var turned: Turned?

    struct Turned {
        /// The stroke as the hand drew it up to the hold, unfinished.
        let drawn: LiveStroke
        /// The shape draw and hold read, or nil for a highlight held
        /// straight.
        let shape: HeldShape?
        /// The force and angles the shape is drawn at.
        let like: PenSample
        /// Where an open shape meets the shapes already on the page.
        var join: ShapeJoin?
    }

    var isTurned: Bool { turned != nil }

    init(_ first: PenSample, straightens: Bool, hold: PenHold?, at now: CFTimeInterval) {
        self.first = first
        self.straightens = straightens
        self.hold = hold?.seconds ?? .infinity
        self.selects = hold?.selects ?? false
        self.shapes = hold?.shapes ?? false
        families = hold?.families ?? .all
        last = first
        rest = first
        restedAt = now
    }

    /// The samples of one move. `stillness` is in page points at the
    /// zoom drawn at. True when the Pencil has now rested long enough and
    /// the stroke is not yet turned.
    mutating func track(_ samples: [PenSample], stillness: Double, now: CFTimeInterval) -> Bool {
        guard let newest = samples.last else { return false }
        var due = false
        for sample in samples {
            last = sample
            if hypot(Double(sample.x - rest.x), Double(sample.y - rest.y)) > stillness {
                rest = sample
                restedAt = now
                passedOver = false
            } else if sample.t - rest.t >= hold {
                due = true
            }
        }
        last = newest
        return due && !passedOver && turned == nil
    }

    /// A frame with no samples: the Pencil is still. True when it has been
    /// still long enough to turn the stroke now.
    func tick(now: CFTimeInterval) -> Bool {
        turned == nil && !passedOver && now - restedAt >= hold
    }

    /// The hold turned the stroke.
    mutating func turn(_ turned: Turned) {
        TNPrecondition.require(self.turned == nil, "a stroke was turned twice")
        self.turned = turned
    }

    /// The turned shape's end met another, or left it.
    mutating func rejoin(_ join: ShapeJoin) {
        TNPrecondition.require(turned != nil, "a stroke not yet turned met a shape")
        turned?.join = join
    }

    /// Nothing to turn the stroke into where the Pencil rests: a Pencil
    /// resting where it landed is a dot, and a scribble stays a scribble.
    mutating func passOver() {
        passedOver = true
    }
}
