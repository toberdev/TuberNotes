import CoreGraphics
import QuartzCore
import TNCore
import TNModel
import UIKit

/// Circle to select after drawing: the Pencil pressed and held on a loop
/// round ink that has landed. Still under the nib for `waits`, the loop
/// starts turning into the lasso's dashed line, and `turns` later it is
/// the lasso; moving away or lifting before then leaves it ink. Timed in
/// the samples' clock and the screen's, whichever is further on, so a
/// Pencil that sends nothing while still is caught by a frame tick.
struct RingPress {
    /// The loop pressed on, as the page holds it.
    let ring: StrokeID
    /// Its samples on the page, which the lasso takes.
    let loop: [CGPoint]
    /// The line as the page draws it, and the pen it is drawn in: what the
    /// press turns, dash by dash, into the lasso's line.
    let line: [CGPoint]
    let pen: Pen
    /// What it goes round, the loop itself left out.
    let caught: Set<StrokeID>
    /// Where the nib came down.
    let first: PenSample
    private let began: CFTimeInterval
    private var lastT: TimeInterval
    /// Whether the line has started across the loop.
    private(set) var isShown = false

    /// Long enough that a stroke begun on a loop is on its way before
    /// anything shows; short enough to read as a press. Taste.
    static let waits: TimeInterval = 0.2
    /// How long the line takes round the loop, the press's progress.
    static let turns: TimeInterval = 0.6

    init(ring: Found, first: PenSample, at now: CFTimeInterval) {
        self.ring = ring.id
        loop = ring.loop
        line = ring.line
        pen = ring.pen
        caught = ring.caught
        self.first = first
        began = now
        lastT = first.t
    }

    /// Where the press stands after `samples`, or with none, a frame.
    enum Step: Equatable { case waiting, shows, completes, leaves }

    /// How far a held Pencil may drift from where it came down and still be
    /// pressing, in screen points: more than a resting nib wanders in a
    /// second, much less than a stroke begun on the loop travels before the
    /// line shows. Taste.
    static let drift: Double = 12

    /// One move or frame. `stillness` is `drift` in page points at the zoom
    /// drawn at; a sample further than that from where the nib came down
    /// leaves the press.
    mutating func step(_ samples: [PenSample], stillness: Double, now: CFTimeInterval) -> Step {
        for sample in samples {
            if hypot(Double(sample.x - first.x), Double(sample.y - first.y)) > stillness { return .leaves }
            lastT = max(lastT, sample.t)
        }
        let held = max(now - began, lastT - first.t)
        if held >= Self.waits + Self.turns { return .completes }
        if held >= Self.waits, !isShown {
            isShown = true
            return .shows
        }
        return .waiting
    }

    /// The loop under the nib at `point` that a press would turn into the
    /// lasso: the newest stroke whose line passes within `reach` of it,
    /// that reads as a loop most of the way round, and that goes round ink.
    /// A press anywhere else is ink.
    /// `reach` is in page points, from the line's middle; the line's own
    /// half width is added to it.
    @MainActor
    static func ring(under point: CGPoint, in ink: Ink, reach: Double) -> Found? {
        for stroke in ink.strokes.reversed() {
            let near = reach + stroke.pen.widthPoints / 2
            guard stroke.isVisible, stroke.bounds.insetBy(dx: -near, dy: -near).contains(point) else { continue }
            let line = stroke.pagePoints
            guard Self.distance(from: point, to: line) <= near else { continue }
            let affine = stroke.transform.affine
            let loop = stroke.samples.map { $0.point.applying(affine) }
            guard CircleReading.isCircle(loop, closing: CircleReading.landedClosingFraction) else { continue }
            var caught = PageCanvasController.strokes(in: loop, of: ink)
            caught.remove(stroke.id)
            // A shape filled in goes round its own color, which is no more
            // ink than the shape is.
            guard ink.strokes.contains(where: { caught.contains($0.id) && !$0.isFill }) else { continue }
            return Found(id: stroke.id, loop: loop, line: line, pen: stroke.pen, caught: caught)
        }
        return nil
    }

    /// A loop a press may turn into the lasso.
    struct Found {
        let id: StrokeID
        let loop: [CGPoint]
        let line: [CGPoint]
        let pen: Pen
        let caught: Set<StrokeID>
    }

    private static func distance(from point: CGPoint, to line: [CGPoint]) -> Double {
        guard var previous = line.first else { return .infinity }
        var nearest = hypot(point.x - previous.x, point.y - previous.y)
        for next in line.dropFirst() {
            let dx = next.x - previous.x, dy = next.y - previous.y
            let span = dx * dx + dy * dy
            let along = span > 0 ? max(0, min(1, ((point.x - previous.x) * dx + (point.y - previous.y) * dy) / span)) : 0
            nearest = min(nearest, hypot(point.x - (previous.x + along * dx), point.y - (previous.y + along * dy)))
            previous = next
        }
        return Double(nearest)
    }
}

/// What the Pencil feels when the canvas does something under the nib:
/// a click when draw and hold snaps a stroke, and when a loop becomes the
/// lasso. Points are on the page.
@MainActor
protocol CanvasFeel: AnyObject {
    func prepare()
    func snapped(at point: CGPoint)
    func selected(at point: CGPoint)
}

/// The system's canvas feedback, which plays on an Apple Pencil Pro and
/// on nothing else, and which the Pencil's own haptics switch in Settings
/// silences. One generator for the canvas, kept, as Apple's sample keeps
/// its own, tied to the view the Pencil's touches arrive on and readied
/// as each Pencil touch with a hold comes down; the page's points are
/// given to it in that view's space. Every click is an alignment: the one
/// the maintainer has felt fire. Each is numbered under `TN_TRACE`, so a
/// capture can match a click that did not play to its request.
@MainActor
final class PencilFeel: CanvasFeel {
    private weak var touches: UIView?
    private weak var page: UIView?
    let generator: UICanvasFeedbackGenerator
    private var clicks = 0

    init(touches: UIView, page: UIView) {
        self.touches = touches
        self.page = page
        generator = UICanvasFeedbackGenerator(view: touches)
    }

    func prepare() { generator.prepare() }
    func snapped(at point: CGPoint) { click("a snap", at: point) }
    func selected(at point: CGPoint) { click("the lasso", at: point) }

    private func click(_ what: String, at point: CGPoint) {
        guard let touches, let page else { return }
        clicks += 1
        let at = page.convert(point, to: touches)
        TNLog.event(.canvas, "the Pencil clicks, #\(clicks), for \(what) at \(at)")
        generator.alignmentOccurred(at: at)
    }
}
