import CoreGraphics
import TNCore
import TNModel
import UIKit

/// The arithmetic of the continuous layouts, as a value: the pages run on as
/// one strip, each fitted across the part of the viewport the chrome leaves
/// clear, one after another along the axis with `gap` between them.
///
/// Measured in strip points, the strip at a zoom of one. The scroll view
/// zooms the whole strip, so a point of the scroll view's content is a strip
/// point times the zoom, and a page shows at its fit times the zoom: the
/// whole strip zooms together, and a page zoomed in pans on into the next.
/// The window is `SlotLayout.window`'s, by index, with every page on the
/// screen added to the live one.
///
/// Every place the strip's offset is decided is here or in the runtime's
/// strip section, so the way the pages behave at an edge can change in one
/// place.
package struct StripLayout: Equatable, Sendable {
    /// Between two pages, in strip points: a strip of ground, so a page's
    /// edge reads as an edge.
    package static let gap: CGFloat = 16

    /// The scroll view's bounds.
    package let viewport: CGSize
    /// The part of the viewport the chrome leaves clear (`PageFit.clear`).
    package let clear: CGRect
    package let direction: PageScrolling.Direction
    private let hasRoomPastEnd: Bool
    /// What the zoom window or a card covers of the viewport's foot, and a
    /// card of its head, which the strip may be scrolled clear of.
    private let footRoom: CGFloat
    private let headRoom: CGFloat
    /// Each page's rect in the strip.
    package let pages: [CGRect]
    /// Each page's fit: screen points per page point at a zoom of one.
    package let fits: [CGFloat]
    /// The strip's size at a zoom of one.
    package let size: CGSize
    /// The deepest the strip zooms: as far as `ZoomCap` lets the page with
    /// the largest fit go, so no page is drawn past it.
    package let maximumZoom: CGFloat

    package init(
        viewport: CGSize, insets: UIEdgeInsets, geometries: [PageGeometry],
        direction: PageScrolling.Direction, ceiling: CGFloat, hasRoomPastEnd: Bool = true, footRoom: CGFloat = 0, headRoom: CGFloat = 0
    ) {
        self.footRoom = footRoom
        self.headRoom = headRoom
        self.viewport = viewport
        self.direction = direction
        self.hasRoomPastEnd = hasRoomPastEnd
        let usable = viewport.width > 0 && viewport.height > 0 && !geometries.isEmpty
        let clear = usable ? PageFit.clear(viewport, insets: insets) : .zero
        self.clear = clear
        let across = direction.across(clear.size)
        var pages: [CGRect] = []
        var fits: [CGFloat] = []
        var start: CGFloat = 0
        if usable {
            pages.reserveCapacity(geometries.count)
            fits.reserveCapacity(geometries.count)
            for geometry in geometries {
                let page = CGSize(width: geometry.width, height: geometry.height)
                // Fitted across the clear area. A page so narrow that
                // fitting it would draw past the zoom cap is drawn at the
                // cap, narrower, in the middle.
                let fit = min(across / direction.across(page), ceiling)
                let shown = CGSize(width: page.width * fit, height: page.height * fit)
                let lead = ((across - direction.across(shown)) / 2).rounded()
                pages.append(CGRect(origin: direction.point(along: start, across: lead), size: shown))
                fits.append(fit)
                start += direction.along(shown) + Self.gap
            }
        }
        self.pages = pages
        self.fits = fits
        self.size = pages.isEmpty ? .zero : direction.size(along: start - Self.gap, across: across)
        self.maximumZoom = max(1, ceiling / (fits.max() ?? 1))
    }

    package var isEmpty: Bool { pages.isEmpty }
    package var pageCount: Int { pages.count }

    /// The scroll view's content inset: the chrome's, so each end and each
    /// side of the strip can be scrolled clear of it, and of the zoom window
    /// unless `overZoomWindow`.
    package func contentInset(at zoom: CGFloat, overZoomWindow: Bool = false) -> UIEdgeInsets {
        let bottom = viewport.height - clear.maxY
        let extraRoom = hasRoomPastEnd && !CanvasRoom.isAtFit(zoom: zoom, fit: 1)
        let top = max(clear.minY, overZoomWindow ? 0 : headRoom)
        // Room at the head pushes nothing down: a strip shorter than the
        // viewport still rests where it did.
        let rest = top > clear.minY ? viewport.height - size.height * zoom - clear.minY : 0
        return UIEdgeInsets(
            top: top, left: clear.minX,
            bottom: max(extraRoom ? CanvasRoom.roomPastEnd(viewport: viewport, clear: clear) : bottom, overZoomWindow ? 0 : footRoom, rest),
            right: viewport.width - clear.maxX
        )
    }

    /// The page at `index` in the scroll view's content at `zoom`.
    package func rect(at index: Int, zoom: CGFloat) -> CGRect {
        let page = pages[index]
        return CGRect(x: page.minX * zoom, y: page.minY * zoom, width: page.width * zoom, height: page.height * zoom)
    }

    /// The least and the most offset the strip rests at, at `zoom`: the
    /// strip's ends and sides clear of the chrome.
    package func offsets(zoom: CGFloat, overZoomWindow: Bool = false) -> (low: CGPoint, high: CGPoint) {
        let inset = contentInset(at: zoom, overZoomWindow: overZoomWindow)
        let content = CGSize(width: size.width * zoom, height: size.height * zoom)
        let low = CGPoint(x: -inset.left, y: -inset.top)
        let high = CGPoint(
            x: max(low.x, content.width + inset.right - viewport.width),
            y: max(low.y, content.height + inset.bottom - viewport.height)
        )
        return (low, high)
    }

    package func clamped(_ offset: CGPoint, zoom: CGFloat, overZoomWindow: Bool = false) -> CGPoint {
        let (low, high) = offsets(zoom: zoom, overZoomWindow: overZoomWindow)
        return CGPoint(x: min(max(offset.x, low.x), high.x), y: min(max(offset.y, low.y), high.y))
    }

    /// The offset that puts the start of the page at `index` at the start
    /// of the clear area, as far as the strip lets it, keeping `offset`
    /// across the axis.
    package func offset(showing index: Int, zoom: CGFloat, from offset: CGPoint) -> CGPoint {
        let lead = direction.along(clear.origin)
        let along = direction.along(rect(at: index, zoom: zoom).origin) - lead
        return clamped(direction.point(along: along, across: direction.across(offset)), zoom: zoom)
    }

    /// The clear area of a viewport resting at `offset`, in the content.
    package func clearArea(at offset: CGPoint) -> CGRect {
        clear.offsetBy(dx: offset.x, dy: offset.y)
    }

    /// The offsets that pan one page along the strip, with the chrome clear.
    package func dragRange(on index: Int, zoom: CGFloat) -> ClosedRange<CGFloat> {
        let page = rect(at: index, zoom: zoom)
        let start = direction.along(page.origin) - direction.along(clear.origin)
        let endRoom = direction == .vertical && index == pages.count - 1
            ? contentInset(at: zoom).bottom - (viewport.height - clear.maxY) : 0
        let end = start + direction.along(page.size) - direction.along(clear.size) + endRoom
        let bounds = offsets(zoom: zoom)
        let low = direction.along(bounds.low)
        let high = direction.along(bounds.high)
        return min(max(start, low), high)...min(max(start, end, low), high)
    }

    /// The pages any part of which is in `area` of the content at `zoom`,
    /// or within `reach` of it along the axis, in viewport lengths.
    package func pages(in area: CGRect, zoom: CGFloat, reach: CGFloat = 0) -> ClosedRange<Int>? {
        guard !isEmpty, zoom > 0 else { return nil }
        let margin = reach * direction.along(viewport)
        let from = (direction.along(area.origin) - margin) / zoom
        let to = (direction.along(area.origin) + direction.along(area.size) + margin) / zoom
        // The first page that ends past `from`, and the last that starts
        // before `to`: the pages run in order, so both are a search.
        let first = firstIndex { direction.along($0.origin) + direction.along($0.size) > from }
        let last = firstIndex { direction.along($0.origin) >= to } - 1
        guard first < pages.count, last >= first else { return nil }
        return first...last
    }

    /// The page that fills most of `area`, of those in it: the current page
    /// of a strip. Of two that fill as much, the first.
    package func mostShown(in area: CGRect, zoom: CGFloat) -> Int? {
        guard let shown = pages(in: area, zoom: zoom) else { return nil }
        var best: (index: Int, area: CGFloat)?
        for index in shown {
            let part = rect(at: index, zoom: zoom).intersection(area)
            let filled = part.isNull ? 0 : part.width * part.height
            if filled > (best?.area ?? -1) + 0.5 { best = (index, filled) }
        }
        return best?.index
    }

    /// How far past the strip's start or its end the view is pulled, in
    /// points.
    package func pull(past end: NotebookEnd, at offset: CGPoint, zoom: CGFloat) -> CGFloat {
        guard !isEmpty else { return 0 }
        let along = direction.along(offset), (low, high) = offsets(zoom: zoom)
        return max(0, end == .start ? direction.along(low) - along : along - direction.along(high))
    }

    /// A drag that ended here asks for a page at that end.
    package func isPast(_ end: NotebookEnd, at offset: CGPoint, zoom: CGFloat) -> Bool {
        pull(past: end, at: offset, zoom: zoom) > SlotLayout.boundaryFraction * direction.along(viewport)
    }

    /// Where the page at `index` is in a viewport resting at `offset`, and
    /// the zoom it shows at: what its canvas is told.
    package func place(of index: Int, zoom: CGFloat, at offset: CGPoint) -> (zoom: CGFloat, origin: CGPoint) {
        let page = rect(at: index, zoom: zoom)
        return (fits[index] * zoom, CGPoint(x: page.minX - offset.x, y: page.minY - offset.y))
    }

    /// A short page needs a short drawable even if the strip shows many
    /// pages at once. Keep room for a selection handle on either edge.
    /// Round up so a pinch need not resize every short drawable every frame.
    package func surfaceFrame(at index: Int, zoom: CGFloat, in viewport: CGRect) -> CGRect {
        let page = rect(at: index, zoom: zoom)
        let handleRoom: CGFloat = 44
        let sizeStep: CGFloat = 128
        let padded = direction.along(page.size) + 2 * handleRoom
        let length = (padded / sizeStep).rounded(.up) * sizeStep
        guard length < direction.along(viewport.size) else { return viewport }

        let centre = direction.along(page.origin) + direction.along(page.size) / 2
        return CGRect(
            origin: direction.point(along: centre - length / 2, across: direction.across(viewport.origin)),
            size: direction.size(along: length, across: direction.across(viewport.size))
        )
    }

    private func firstIndex(where predicate: (CGRect) -> Bool) -> Int {
        var low = 0, high = pages.count
        while low < high {
            let middle = (low + high) / 2
            if predicate(pages[middle]) { high = middle } else { low = middle + 1 }
        }
        return low
    }
}
