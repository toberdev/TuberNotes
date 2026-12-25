import CoreGraphics
import TNModel
import UIKit

/// A touch that lands while a menu or a popover is up. The system puts it away
/// for the touch and lets the touch through: a tap there is only that, and a
/// stroke writes from where it began.
@MainActor
struct ClosingTap {
    /// What was up as the touch landed, while the touch has gone nowhere.
    private var closes: (over: UIViewController, from: CGPoint)?
    /// What a tap has put away already. It is a moment going, and the next tap
    /// in that moment is the page's.
    private weak var putAway: UIViewController?

    /// How far a tap may slip, in screen points.
    private static let slip: CGFloat = 6

    /// A touch landed at `first`, in points of what it writes on.
    mutating func began(at first: PenSample, in window: UIWindow?) {
        let over = window?.rootViewController?.presentedViewController
        closes = over.flatMap { $0 === putAway ? nil : ($0, CGPoint(x: Double(first.x), y: Double(first.y))) }
    }

    /// Once the touch has gone farther than a tap slips, it is the page's.
    @discardableResult
    mutating func stillCloses(_ samples: [PenSample], zoom: CGFloat) -> Bool {
        guard let from = closes?.from else { return false }
        let slip = Self.slip / zoom
        if samples.contains(where: { hypot(CGFloat($0.x) - from.x, CGFloat($0.y) - from.y) > slip }) { closes = nil }
        return closes != nil
    }

    /// The touch lifted: whether all it did was put away what was up.
    mutating func ended(_ samples: [PenSample], zoom: CGFloat) -> Bool {
        guard stillCloses(samples, zoom: zoom) else { return false }
        putAway = closes?.over
        closes = nil
        return true
    }
}
