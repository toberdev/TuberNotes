import CoreGraphics
import TNCore
import TNModel
import UIKit

/// The paging arithmetic of the runtime, as a value, for the layouts that
/// turn a page at a time.
///
/// One slot per page, exactly one viewport wide and tall, whatever the page in
/// it measures: the page varies inside its slot, the slot never varies. That is
/// what keeps `isPagingEnabled` — which snaps on multiples of the scroll view's
/// *bounds* — the framework's own rather than a gesture arbitration of
/// ours, and it keeps every offset in the runtime the one expression
/// `slot length * index`, along the axis the pages turn on: across for
/// horizontal pages, down for vertical ones. The continuous layouts have
/// `StripLayout` instead, and share the window arithmetic here.
///
/// It is a value with no view in it so the arithmetic can be read, and tested,
/// without a hosted runtime. The runtime holds no second copy: it builds one of
/// these from the scroll view's bounds every time it needs to place something.
package struct SlotLayout: Equatable, Sendable {
    /// The live window is the focus slot and one either side, and the slot
    /// `liveLead` ahead the way the pages last moved; the decoded window
    /// reaches four ahead and two behind, or two either side before they
    /// have moved. Every radius lives here, because "one expression in one
    /// place" is the rule the fork doc states for them.
    package static let liveRadius = 1
    /// The page past the next one, built while the pages rest, so a turn
    /// that carries on past the next page finds it drawn and a single turn
    /// builds nothing while it moves.
    package static let liveLead = 2
    /// How near the screen, in slots or viewports, a page must come before it is built
    /// while the pages move: nearer than this it is built at once, further
    /// it waits for the pages to rest, because a canvas built under a finger
    /// costs the frame it is built in.
    package static let buildReachInMotion: CGFloat = 0.5
    package static let decodedRadius = 2
    package static let decodedAhead = 4

    /// How far past either end a drag must end before it counts as asking
    /// for a new page, as a share of the viewport's length along the axis
    /// the pages move on. The continuous layouts' strip uses it too.
    ///
    /// Measured on hardware (2026-08-08, iPad Air 5) for the runtime this
    /// replaces: the rubber band damps a full natural pull to ~0.25–0.29 of the
    /// viewport width in either orientation, and 0.35 was therefore out of
    /// reach — append was simply dead. The deliberate gesture measured 0.24+ of
    /// the width, so 0.15 sits under the weakest of them and far above the
    /// overshoot an ordinary turn leaves at finger-lift. The rubber band damps
    /// by the length it runs along, so the share holds down a viewport too.
    package static let boundaryFraction: CGFloat = 0.15

    /// Closer than this to a slot's offset is resting on that slot: the
    /// difference is rounding, not a distance anyone can see.
    package static let settleTolerance: CGFloat = 0.5

    package let slot: CGSize
    package let pageCount: Int
    /// The way the pages turn: across, or down.
    package let direction: PageScrolling.Direction

    package init(slot: CGSize, pageCount: Int, direction: PageScrolling.Direction = .horizontal) {
        self.slot = slot
        self.pageCount = pageCount
        self.direction = direction
    }

    /// No slot has a size yet, or there are no pages. Every question below
    /// answers "nothing" rather than dividing by zero.
    package var isEmpty: Bool {
        !(slot.width > 0 && slot.height > 0) || pageCount <= 0
    }

    /// A slot's length along the axis the pages turn on.
    package var slotLength: CGFloat { direction.along(slot) }

    package var contentSize: CGSize {
        guard !isEmpty else { return .zero }
        let along = slotLength * CGFloat(pageCount)
        return direction == .horizontal
            ? CGSize(width: along, height: slot.height)
            : CGSize(width: slot.width, height: along)
    }

    /// Where the slot at `index` starts, along the axis.
    package func start(at index: Int) -> CGFloat {
        slotLength * CGFloat(index)
    }

    /// The offset that rests on the slot at `index`.
    package func offset(at index: Int) -> CGPoint {
        direction.point(along: start(at: index), across: 0)
    }

    package func frame(at index: Int) -> CGRect {
        CGRect(origin: offset(at: index), size: slot)
    }

    /// The current index at rest: the offset along the axis over a slot's
    /// length, rounded, and clamped to the pages that exist, because a
    /// rubber-banded offset is past the last slot and still describes the
    /// last page.
    package func settledIndex(at offset: CGPoint) -> Int? {
        let along = direction.along(offset)
        guard !isEmpty, along.isFinite else { return nil }
        let rounded = (along / slotLength).rounded()
        guard rounded.isFinite, abs(rounded) < CGFloat(Int.max) else { return nil }
        return min(max(Int(rounded), 0), pageCount - 1)
    }

    /// The slots any part of which is in a viewport resting at `offset`,
    /// closer than a rounding.
    package func shown(at offset: CGPoint) -> ClosedRange<Int>? {
        guard !isEmpty else { return nil }
        let along = direction.along(offset), length = slotLength
        let tolerance = Self.settleTolerance
        let first = max(0, Int(((along + tolerance) / length).rounded(.down)))
        let last = min(pageCount - 1, Int(((along + length - tolerance) / length).rounded(.up)) - 1)
        return first <= last ? first...last : nil
    }

    /// Whether the slot at `index` comes within `reach` slots of a
    /// viewport at `offset`.
    package func isNear(_ index: Int, at offset: CGPoint, reach: CGFloat) -> Bool {
        guard !isEmpty else { return true }
        let x = direction.along(offset) / slotLength
        return CGFloat(index + 1) > x - reach && CGFloat(index) < x + 1 + reach
    }

    /// How far past the first slot or the last the view is pulled, in
    /// points: nothing while it is on a page or turning between two.
    package func pull(past end: NotebookEnd, at offset: CGPoint) -> CGFloat {
        guard !isEmpty else { return 0 }
        let along = direction.along(offset)
        return max(0, end == .start ? -along : along - start(at: pageCount - 1))
    }

    package func liveWindow(around index: Int) -> ClosedRange<Int>? {
        window(around: index, radius: Self.liveRadius)
    }

    package func decodedWindow(around index: Int) -> ClosedRange<Int>? {
        window(around: index, radius: Self.decodedRadius)
    }

    /// The pages to hold, nearest the focus first: the live window around
    /// the focus, and around the page the focus came from while the pages
    /// move between the two neighbours, or that page alone when the focus
    /// jumped there from further away, each with its page `liveLead` ahead;
    /// and the decoded window, which holds
    /// every live page, reaching `decodedAhead` the way the pages last
    /// moved (`travel`, +1 forward, -1 back, 0 at the start) and
    /// `decodedRadius` the other way.
    package func window(focus: Int, previous: Int?, travel: Int) -> PageWindow? {
        Self.window(focus: focus, previous: previous, travel: travel, pageCount: pageCount)
    }

    /// The same window for `pageCount` pages, whatever their layout: the
    /// strip's pages are held by the same arithmetic as the slots'.
    package static func window(focus: Int, previous: Int?, travel: Int, pageCount: Int, shown: ClosedRange<Int>? = nil) -> PageWindow? {
        func around(_ index: Int, _ radius: Int) -> ClosedRange<Int>? {
            guard pageCount > 0, index >= 0, index < pageCount else { return nil }
            return max(0, index - radius)...min(pageCount - 1, index + radius)
        }
        guard let nearFocus = around(focus, liveRadius) else { return nil }
        let lead = travel < 0 ? -1 : 1
        var live = Set(nearFocus)
        func leading(_ index: Int) {
            let ahead = index + lead * liveLead
            if ahead >= 0, ahead < pageCount { live.insert(ahead) }
        }
        leading(focus)
        if let previous, previous >= 0, previous < pageCount {
            if abs(previous - focus) <= 1, let behind = around(previous, liveRadius) {
                live.formUnion(behind)
                leading(previous)
            } else {
                live.insert(previous)
            }
        }
        // Every page on the screen has a canvas, however many a strip of
        // short pages shows at once.
        if let shown { live.formUnion(shown.clamped(to: 0...(pageCount - 1))) }
        let ahead = travel == 0 ? decodedRadius : decodedAhead
        let lower = max(0, focus - (travel < 0 ? ahead : decodedRadius))
        let upper = min(pageCount - 1, focus + (travel < 0 ? decodedRadius : ahead))
        let decoded = Set(lower...upper).union(live)
        // Nearest first, and of two as near, the one the pages move toward.
        func nearer(_ a: Int, _ b: Int) -> Bool {
            let (da, db) = (abs(a - focus), abs(b - focus))
            return da != db ? da < db : (a - focus) * lead > (b - focus) * lead
        }
        return PageWindow(live: live.sorted(by: nearer), decoded: decoded.sorted(by: nearer))
    }

    private func window(around index: Int, radius: Int) -> ClosedRange<Int>? {
        guard pageCount > 0, index >= 0, index < pageCount else { return nil }
        return max(0, index - radius)...min(pageCount - 1, index + radius)
    }

    /// A drag that ended here asks for a page at that end.
    package func isPast(_ end: NotebookEnd, at offset: CGPoint) -> Bool {
        guard !isEmpty, direction.along(offset).isFinite else { return false }
        return pull(past: end, at: offset) > Self.boundaryFraction * slotLength
    }
}

extension PageScrolling.Direction {
    /// A size's length along this direction.
    package func along(_ size: CGSize) -> CGFloat { self == .horizontal ? size.width : size.height }
    /// A size's length across it.
    package func across(_ size: CGSize) -> CGFloat { self == .horizontal ? size.height : size.width }
    package func along(_ point: CGPoint) -> CGFloat { self == .horizontal ? point.x : point.y }
    package func across(_ point: CGPoint) -> CGFloat { self == .horizontal ? point.y : point.x }
    package func point(along: CGFloat, across: CGFloat) -> CGPoint {
        self == .horizontal ? CGPoint(x: along, y: across) : CGPoint(x: across, y: along)
    }
    package func size(along: CGFloat, across: CGFloat) -> CGSize {
        self == .horizontal ? CGSize(width: along, height: across) : CGSize(width: across, height: along)
    }
}

/// The positions a runtime holds pages at, nearest the focus first.
package struct PageWindow: Equatable, Sendable {
    /// The pages with a canvas.
    package let live: [Int]
    /// The pages whose content is kept, the live ones among them.
    package let decoded: [Int]
}

/// Where a page sits inside its slot: fitted on both edges of the part the
/// chrome leaves clear, and centred there.
///
/// The same scale is the canvas's zoom floor and the placeholder's rect, so a
/// page that has not been given content yet occupies exactly the rectangle the
/// page will occupy once it has.
package enum PageFit {
    /// The most of a slot's width, or of its height, the chrome's insets may
    /// take between them. Past it they are scaled down together until they
    /// take this much: a window dragged narrow under an open sidebar is an
    /// ordinary state, and the page keeps a quarter of it (*Navigation and
    /// the window*).
    package static let insetShare: CGFloat = 0.75

    /// The part of a slot the chrome leaves clear, in the slot's own
    /// coordinates.
    package static func clear(_ slot: CGSize, insets: UIEdgeInsets) -> CGRect {
        func share(_ lead: CGFloat, _ trail: CGFloat, of length: CGFloat) -> (CGFloat, CGFloat) {
            let lead = max(lead, 0), trail = max(trail, 0)
            let most = length * insetShare
            guard lead + trail > most, lead + trail > 0 else { return (lead, trail) }
            let scale = most / (lead + trail)
            return (lead * scale, trail * scale)
        }
        let (left, right) = share(insets.left, insets.right, of: slot.width)
        let (top, bottom) = share(insets.top, insets.bottom, of: slot.height)
        return CGRect(x: left, y: top, width: slot.width - left - right, height: slot.height - top - bottom)
    }

    /// The fit inside the chrome's insets.
    package static func scale(_ geometry: PageGeometry, in slot: CGSize, insets: UIEdgeInsets) -> CGFloat {
        scale(geometry, in: clear(slot, insets: insets).size)
    }

    /// The page's rect in its slot, fitted and centred inside the insets.
    package static func rect(_ geometry: PageGeometry, in slot: CGSize, insets: UIEdgeInsets) -> CGRect {
        let area = clear(slot, insets: insets)
        return rect(geometry, in: area.size).offsetBy(dx: area.minX.rounded(), dy: area.minY.rounded())
    }

    package static func scale(_ geometry: PageGeometry, in slot: CGSize) -> CGFloat {
        TNPrecondition.require(
            slot.width > 0 && slot.height > 0 && geometry.width > 0 && geometry.height > 0,
            "a \(geometry.width)x\(geometry.height) page was fitted to a \(slot.width)x\(slot.height) slot"
        )
        return min(slot.width / CGFloat(geometry.width), slot.height / CGFloat(geometry.height))
    }

    package static func rect(_ geometry: PageGeometry, in slot: CGSize) -> CGRect {
        let scale = scale(geometry, in: slot)
        let size = CGSize(
            width: CGFloat(geometry.width) * scale,
            height: CGFloat(geometry.height) * scale
        )
        return CGRect(
            x: ((slot.width - size.width) / 2).rounded(),
            y: ((slot.height - size.height) / 2).rounded(),
            width: size.width,
            height: size.height
        )
    }
}
