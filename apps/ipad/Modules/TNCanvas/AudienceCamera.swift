import Foundation
import TNModel

/// What part of a page the screen shows that someone presents on
/// (`Docs/Contract.md`, *The other screen has the page and nothing else*): the
/// point of the page at its middle, and its points for each of the page's.
struct AudienceCamera: Equatable {
    var centre: CGPoint
    var zoom: CGFloat

    /// Where the page's origin lies in a view of `size`.
    func origin(in size: CGSize) -> CGPoint {
        CGPoint(x: size.width / 2 - centre.x * zoom, y: size.height / 2 - centre.y * zoom)
    }

    /// All of `page`, as large as `size` has room for.
    static func whole(_ page: CGRect, in size: CGSize) -> AudienceCamera {
        AudienceCamera(centre: CGPoint(x: page.midX, y: page.midY), zoom: fit(page.size, in: size))
    }

    /// The part `seen` of `page` as large as `size` has room for, and as much
    /// of the page round it as there is room for besides: the edge of the page
    /// is never further in than it need be. A board has no edge, so there the
    /// part seen is only put in the middle.
    static func following(_ seen: CGRect, on page: CGRect, isBoard: Bool, in size: CGSize) -> AudienceCamera {
        let part = isBoard ? seen : seen.intersection(page)
        guard !part.isNull, part.width > 0, part.height > 0 else { return whole(page, in: size) }
        let zoom = max(fit(part.size, in: size), isBoard ? 0 : fit(page.size, in: size))
        guard !isBoard else { return AudienceCamera(centre: CGPoint(x: part.midX, y: part.midY), zoom: zoom) }
        func along(_ middle: CGFloat, _ low: CGFloat, _ high: CGFloat, _ room: CGFloat) -> CGFloat {
            let half = room / zoom / 2
            return high - low <= half * 2 ? (low + high) / 2 : min(max(middle, low + half), high - half)
        }
        return AudienceCamera(
            centre: CGPoint(x: along(part.midX, page.minX, page.maxX, size.width), y: along(part.midY, page.minY, page.maxY, size.height)), zoom: zoom
        )
    }

    private static func fit(_ content: CGSize, in size: CGSize) -> CGFloat {
        guard content.width > 0, content.height > 0, size.width > 0, size.height > 0 else { return 1 }
        return min(size.width / content.width, size.height / content.height)
    }

    /// How soon it is most of the way to where it is going.
    static let ease = 0.09

    /// `seconds` nearer to `goal`, and at it once it is as good as there.
    func eased(to goal: AudienceCamera, over seconds: Double) -> AudienceCamera {
        let part = CGFloat(1 - exp(-seconds / Self.ease))
        let next = AudienceCamera(
            centre: CGPoint(x: centre.x + (goal.centre.x - centre.x) * part, y: centre.y + (goal.centre.y - centre.y) * part),
            zoom: zoom * pow(goal.zoom / zoom, part)
        )
        let left = hypot(goal.centre.x - next.centre.x, goal.centre.y - next.centre.y) * goal.zoom
        return left < 0.25 && abs(next.zoom / goal.zoom - 1) < 0.0005 ? goal : next
    }
}
