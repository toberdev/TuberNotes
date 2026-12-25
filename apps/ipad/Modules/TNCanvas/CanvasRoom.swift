import CoreGraphics
import UIKit

/// When the page moves for something over it, and where to.
///
/// Three things cover the canvas, and each moves the page by its own rule
/// (`Docs/Contract.md`, *Navigation and the window*):
///
/// - The **room**: the bars along the top and the panes docked at the
///   sides, the pages sidebar and the Ask pane. A change of room puts the
///   page point that was in the middle of the old room in the middle of the
///   new one, and a pane keeps the zoom as it does; the bars changing re-fit a page at its fit.
/// - The **toolbar**, parked on an edge. The page makes room for it only
///   while the whole page is in view, at the fit, so the page stays whole
///   beside it. Zoomed in, the toolbar is glass over the page and moving it
///   moves nothing.
/// - The **keyboard**, which moves nothing, but for one case: a text box
///   being typed in whose caret the docked keyboard would cover, or that
///   sits too close to the top, lifts the page up or down, never sideways.
///
/// Pure geometry, so the rules are tested without a canvas.
package enum CanvasRoom {
    /// How far past the fit, as a share of it, the toolbar still has a say
    /// in where the page is centred. At the fit it has all of it; a tenth
    /// past, none. In between the say fades, so a pinch out of the fit never
    /// jumps the page by half the toolbar.
    package static let toolbarFade: CGFloat = 0.1

    /// A zoom this close above the fit is the fit: a zoom settles to within
    /// a rounding of it.
    package static let fitTolerance: CGFloat = 0.002

    /// How much of the toolbar's inset the centring heeds `ratio` times
    /// past the fit, for a pinch that started at the fit.
    package static func toolbarWeight(ratio: CGFloat) -> CGFloat {
        min(1, max(0, 1 - (ratio - 1) / toolbarFade))
    }

    /// The toolbar's say in the centring, `say`, once the person's zoom has
    /// gone from `old` to `new` times the fit. It is all of it at the fit,
    /// and a pinch moves it by as much as it moves `toolbarWeight`, so it
    /// never jumps: zooming in from the fit takes it away over the first
    /// tenth, and zooming back out gives it back. Only the person's zoom
    /// moves it. A pane docking changes the fit under a zoom it keeps, and
    /// leaves the say as it was, so the page slides beside the pane and
    /// nothing else of it moves.
    package static func toolbarSay(_ say: CGFloat, from old: CGFloat, to new: CGFloat) -> CGFloat {
        if new <= 1 + fitTolerance { return 1 }
        return min(1, max(0, say + toolbarWeight(ratio: new) - toolbarWeight(ratio: old)))
    }

    /// Whether `zoom` shows the whole page, at the fit.
    package static func isAtFit(zoom: CGFloat, fit: CGFloat) -> Bool {
        zoom <= fit * (1 + fitTolerance)
    }

    /// A swipe that starts at this edge and goes outward may leave the page.
    /// A drag reaching the edge from within the page settles there.
    package static func canLeavePage(from offset: CGFloat, toward travel: CGFloat, within range: ClosedRange<CGFloat>) -> Bool {
        let tolerance = SlotLayout.settleTolerance
        if range.upperBound - range.lowerBound <= tolerance { return true }
        if travel > 0 { return offset >= range.upperBound - tolerance }
        if travel < 0 { return offset <= range.lowerBound + tolerance }
        return false
    }

    /// The bottom scroll inset that can bring the last line to mid-screen.
    package static func roomPastEnd(viewport: CGSize, clear: CGRect) -> CGFloat {
        viewport.height - clear.midY
    }

    /// The zoom once the chrome has moved. A pane docking or leaving at a
    /// side, `paneMoved`, keeps the zoom the page had, raised to the new fit
    /// where the room grew past it. For the toolbar
    /// or the bars along the top, a page at the fit stays at the fit, so the
    /// whole page stays in view clear of them, and a zoomed page keeps its
    /// zoom.
    package static func zoom(_ zoom: CGFloat, oldFit: CGFloat, newFit: CGFloat, paneMoved: Bool) -> CGFloat {
        if !paneMoved, isAtFit(zoom: zoom, fit: oldFit) { return newFit }
        return max(zoom, newFit)
    }

    /// The scroll view's inset for a page `content` big in a viewport
    /// `bounds` big, under `insets` of chrome of which `toolbar` is the
    /// toolbar's.
    ///
    /// Along an axis where the page is smaller than the room, it is centred
    /// in the room less the toolbar's faded share, and the range is that one
    /// place. Along one where it is larger, every edge may be scrolled clear
    /// of all the chrome, the toolbar included. At the seam between the two
    /// the inset changes but the place it allows does not, so the page never
    /// jumps as it grows past the room.
    package static func contentInset(
        content: CGSize, bounds: CGSize, insets: UIEdgeInsets, toolbar: UIEdgeInsets, weight: CGFloat
    ) -> UIEdgeInsets {
        let full = PageFit.clear(bounds, insets: insets)
        let unheeded = 1 - weight
        let centring = PageFit.clear(bounds, insets: UIEdgeInsets(
            top: insets.top - toolbar.top * unheeded,
            left: insets.left - toolbar.left * unheeded,
            bottom: insets.bottom - toolbar.bottom * unheeded,
            right: insets.right - toolbar.right * unheeded
        ))
        func axis(_ content: CGFloat, _ viewport: CGFloat, centring: (CGFloat, CGFloat), full: (CGFloat, CGFloat)) -> (CGFloat, CGFloat) {
            let room = centring.1 - centring.0
            guard content < room else { return (full.0, viewport - full.1) }
            let lead = centring.0 + (room - content) / 2
            return (lead, viewport - lead - content)
        }
        let (left, right) = axis(content.width, bounds.width, centring: (centring.minX, centring.maxX), full: (full.minX, full.maxX))
        let (top, bottom) = axis(content.height, bounds.height, centring: (centring.minY, centring.maxY), full: (full.minY, full.maxY))
        return UIEdgeInsets(top: top, left: left, bottom: bottom, right: right)
    }

    /// `offset` kept inside the range `inset` allows a page `content` big
    /// in a viewport `bounds` big.
    package static func clamped(_ offset: CGPoint, content: CGSize, bounds: CGSize, inset: UIEdgeInsets) -> CGPoint {
        func within(_ value: CGFloat, lead: CGFloat, trail: CGFloat, content: CGFloat, viewport: CGFloat) -> CGFloat {
            let low = -lead
            let high = max(low, content + trail - viewport)
            return min(max(value, low), high)
        }
        return CGPoint(
            x: within(offset.x, lead: inset.left, trail: inset.right, content: content.width, viewport: bounds.width),
            y: within(offset.y, lead: inset.top, trail: inset.bottom, content: content.height, viewport: bounds.height)
        )
    }

    // MARK: The zoom window

    /// The part of a viewport `bounds` big a page is seen in: clear of the
    /// chrome's `insets`, and of the zoom window and a card, which cover `foot`
    /// of it from the bottom edge and `head` from the top one.
    package static func open(_ bounds: CGSize, insets: UIEdgeInsets, foot: CGFloat, head: CGFloat = 0) -> CGRect {
        var area = PageFit.clear(bounds, insets: insets)
        if head > 0, area.minY < head { area = CGRect(x: area.minX, y: head, width: area.width, height: max(0, area.maxY - head)) }
        if foot > 0, area.maxY > bounds.height - foot { area.size.height = max(0, bounds.height - foot - area.minY) }
        return area
    }

    /// How far the page scrolls to bring `rect` into `area`, both on the
    /// glass; nil where it is there already. Only as far as brings it in,
    /// but off the foot, for one that `goesOn` down the page, to a third of
    /// the way down the area, with room for the lines after it.
    package static func shift(bringing rect: CGRect, into area: CGRect, goesOn: Bool, margin: CGFloat = 12) -> CGVector? {
        guard area.width > 0, area.height > 0 else { return nil }
        var shift = CGVector.zero
        // Closer than a rounding is there.
        let slack: CGFloat = 0.5
        if rect.height > area.height {
            // There is no showing all of it.
        } else if rect.minY < area.minY - slack {
            shift.dy = rect.minY - area.minY
        } else if rect.maxY > area.maxY + slack {
            shift.dy = rect.maxY - area.maxY
            if goesOn { shift.dy = max(shift.dy, rect.minY - area.minY - area.height / 3) }
        }
        if rect.width > area.width - 2 * margin {
            if rect.minX > area.midX || rect.maxX < area.midX { shift.dx = rect.midX - area.midX }
        } else if rect.maxX > area.maxX - margin {
            shift.dx = rect.maxX - (area.maxX - margin)
        } else if rect.minX < area.minX + margin {
            shift.dx = rect.minX - (area.minX + margin)
        }
        return shift == .zero ? nil : shift
    }

    // MARK: The keyboard

    /// How far a caret is kept from the docked keyboard's top and from the
    /// foot of the chrome along the top, at the least.
    package static let comfort: CGFloat = 48

    /// Shorter than this, what the keyboard reports is the bar a hardware
    /// keyboard leaves on screen, not a keyboard to type on.
    package static let shortestKeyboard: CGFloat = 120

    /// The top of the keyboard, in the screen's coordinates, when it is the
    /// docked one: across the whole width of the screen, at its foot, and
    /// tall enough to type on. A floating or split keyboard, a hardware
    /// keyboard's bar, or none, answers nil, and moves nothing: a floating
    /// keyboard is moved out of the way by the person, not the page.
    package static func dockedKeyboardTop(_ keyboard: CGRect?, screen: CGRect) -> CGFloat? {
        guard let keyboard, keyboard.height >= shortestKeyboard,
              keyboard.maxY >= screen.maxY - 1,
              keyboard.minX <= screen.minX + 1, keyboard.maxX >= screen.maxX - 1
        else { return nil }
        return keyboard.minY
    }

    /// How far to scroll the page up, or down where negative, so the box
    /// being typed in sits clear of the keyboard and of the chrome along the
    /// top, in the viewport's coordinates: as little as puts it `comfort`
    /// from either. A box taller than the band between them keeps only its
    /// caret's line in the band, and where even that does not fit, the
    /// keyboard wins: the line being typed is shown above it.
    package static func caretLift(box: CGRect, caret: CGRect, top: CGFloat, keyboardTop: CGFloat) -> CGFloat {
        let floor = keyboardTop - comfort
        let ceiling = top + comfort
        let shown = box.union(caret).height <= floor - ceiling ? box.union(caret) : caret
        if shown.maxY > floor { return shown.maxY - floor }
        if shown.minY < ceiling { return shown.minY - ceiling }
        return 0
    }
}

extension UIEdgeInsets {
    /// These insets less `other`, edge by edge: the room, once the toolbar's
    /// share is taken out of the chrome's.
    package func subtracting(_ other: UIEdgeInsets) -> UIEdgeInsets {
        UIEdgeInsets(top: top - other.top, left: left - other.left, bottom: bottom - other.bottom, right: right - other.right)
    }
}
