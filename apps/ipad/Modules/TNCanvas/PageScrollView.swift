import UIKit

/// The page's own scroll view, which UIKit may scroll up and down but never
/// sideways.
///
/// A text box that becomes first responder, and every caret move in it,
/// asks the scroll views around it to bring the caret into view
/// (`scrollRectToVisible`). Zoomed in on a box whose start or end is off
/// the screen, that scrolled the page across to it, and the page must not
/// move sideways for typing (`Docs/Contract.md`, *The keyboard moves the
/// page only for a caret*). The request keeps its rows and loses its
/// columns: it is answered for the column already in view.
final class PageScrollView: UIScrollView {
    /// Set while the runtime places the page (`PageCanvasController.
    /// setPlacedByOwner`): nothing but the runtime moves it then, and a
    /// caret the keyboard covers asks the runtime to lift the pages.
    var isPlacedFromOutside = false

    override func scrollRectToVisible(_ rect: CGRect, animated: Bool) {
        guard !isPlacedFromOutside, !rect.isNull, !rect.isInfinite else { return }
        super.scrollRectToVisible(CGRect(x: bounds.midX, y: rect.minY, width: 1, height: rect.height), animated: animated)
    }
}

/// The runtime's scroll view, which turns the pages or scrolls the strip.
///
/// In a strip the canvases can overlap so `route` names the one whose page
/// is under the touch (`PagedCanvasController.canvasView`).
/// And a strip is moved by the person and by the runtime only, never by a
/// caret UIKit wants in view, which lifts the pages through the runtime.
final class PagesScrollView: UIScrollView {
    /// The view a touch at a point is for, in a strip: a canvas, or this
    /// view where the page under the point has none. Nil in slots, where
    /// UIKit's own answer is right.
    var route: ((CGPoint) -> UIView?)?
    var permitsPan: ((CGPoint) -> Bool)?
    var keepsRectsFromScrolling = false

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === panGestureRecognizer,
           permitsPan?(panGestureRecognizer.velocity(in: self)) == false {
            return false
        }
        return super.gestureRecognizerShouldBegin(gestureRecognizer)
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard isUserInteractionEnabled, !isHidden, alpha > 0.01, self.point(inside: point, with: event),
              let target = route?(point)
        else { return super.hitTest(point, with: event) }
        if target === self { return self }
        return target.hitTest(convert(point, to: target), with: event) ?? self
    }

    override func scrollRectToVisible(_ rect: CGRect, animated: Bool) {
        guard !keepsRectsFromScrolling else { return }
        super.scrollRectToVisible(rect, animated: animated)
    }
}
