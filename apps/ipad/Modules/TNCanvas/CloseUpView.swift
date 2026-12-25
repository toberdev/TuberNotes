import TNModel
import UIKit

/// A page as the zoom window shows it: a second view of the ink the page's
/// own canvas draws, and the touches that write in it, which that canvas
/// answers as it does the page's. It holds no ink and decides nothing; the
/// zoom window says which part of the page it shows.
final class CloseUpView: UIView {
    let surface: InkSurfaceView
    /// The page over its ink, in page points: what touches are measured in,
    /// and where a selection made here has its frame.
    let overlay = PageMirrorView()
    /// Both of those, and every touch that is the page's. What floats over
    /// them, a selection's toolbar, is beside it and not in it.
    let floor = UIView()

    let input = InkInputRecognizer(target: nil, action: nil)
    let hover = UIHoverGestureRecognizer()
    let pencilTap = UITapGestureRecognizer()
    let fingerTap = UITapGestureRecognizer()
    let press = UILongPressGestureRecognizer()
    /// One finger slides the page under the window and two size it; the zoom
    /// window's.
    let pan = UIPanGestureRecognizer()
    let pinch = UIPinchGestureRecognizer()

    /// The part of the page shown, in page points, and screen points for
    /// each.
    private(set) var seen = CGRect(x: 0, y: 0, width: 1, height: 1)
    private(set) var zoom: CGFloat = 1

    init(surface: InkSurfaceView, page: CGRect) {
        self.surface = surface
        super.init(frame: .zero)
        clipsToBounds = true
        addSubview(floor)
        floor.addSubview(surface)
        overlay.backgroundColor = .clear
        overlay.bounds = page
        floor.addSubview(overlay)

        let pencil = NSNumber(value: UITouch.TouchType.pencil.rawValue)
        let finger = NSNumber(value: UITouch.TouchType.direct.rawValue)
        let pointer = NSNumber(value: UITouch.TouchType.indirectPointer.rawValue)
        // As on the page: in the simulator, which has no Pencil, one finger
        // writes and two slide.
        #if targetEnvironment(simulator)
        input.allowedTouchTypes = [pencil, finger]
        pan.minimumNumberOfTouches = 2
        #else
        input.allowedTouchTypes = [pencil]
        #endif
        hover.allowedTouchTypes = [pencil]
        pencilTap.allowedTouchTypes = [pencil]
        fingerTap.allowedTouchTypes = [finger, pointer]
        press.allowedTouchTypes = [finger]
        pan.allowedTouchTypes = [finger, pointer]
        pan.allowedScrollTypesMask = .all
        pan.maximumNumberOfTouches = 2
        pinch.allowedTouchTypes = [finger, pointer]
        for recognizer in [input, hover, pencilTap, fingerTap, press, pan, pinch] { floor.addGestureRecognizer(recognizer) }

        floor.isAccessibilityElement = true
        floor.accessibilityLabel = "Enlarged part of the page"
        floor.accessibilityTraits = .allowsDirectInteraction
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("CloseUpView is created in code only") }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard surface.frame != bounds else { return }
        floor.frame = bounds
        surface.frame = bounds
        show()
    }

    /// Shows `rect` of the page, which has this view's shape. On every frame
    /// of a slide, and never per Pencil sample.
    func look(at rect: CGRect) {
        guard rect != seen else { return }
        seen = rect
        show()
    }

    /// The page is another size, or lies another way.
    func setPage(_ page: CGRect) {
        guard overlay.bounds != page else { return }
        overlay.transform = .identity
        overlay.bounds = page
        show()
    }

    private func show() {
        guard bounds.width > 0, bounds.height > 0, seen.width > 0 else { return }
        zoom = bounds.width / seen.width
        surface.show(zoom: zoom, offset: CGPoint(x: -seen.minX * zoom, y: -seen.minY * zoom))
        let page = overlay.bounds
        overlay.transform = CGAffineTransform(scaleX: zoom, y: zoom)
        overlay.center = CGPoint(x: (page.midX - seen.minX) * zoom, y: (page.midY - seen.minY) * zoom)
    }
}
