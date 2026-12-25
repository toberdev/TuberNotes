import TNCore
import TNModel
import UIKit

/// A page going round as it is rotated: a picture of it as it lay, turned
/// and scaled to where the page lies now, over the page itself, which is
/// already there and is drawn beneath from the first frame. The picture is
/// what moves because the page's own drawing comes from the render thread a
/// frame or two later, and turned with its view it would be seen the old way
/// round and then the new.
///
/// The Pencil never waits for it: a touch goes to the page, and the picture
/// is gone from the moment one is a stroke. With Reduce Motion on nothing
/// goes round, and the picture fades from the page where it lay.
@MainActor
final class PageRotationFlight {
    let page: PageID
    private let turn: PageRotation
    private let canvas: PageCanvasController
    private let picture: UIView
    /// The whole page as it lay, which may reach past what was in view.
    private let from: CGRect
    private var hasEnded = false

    /// Taken before the page changes, in the coordinates of `host`. Nil for
    /// a page that is not on the screen.
    init?(page: PageID, by turn: PageRotation, canvas: PageCanvasController, in host: UIView) {
        guard host.window != nil else { return nil }
        let from = canvas.pageFrame(in: host)
        let seen = from.intersection(host.bounds)
        guard !seen.isEmpty, let picture = host.resizableSnapshotView(from: seen, afterScreenUpdates: false, withCapInsets: .zero) else { return nil }
        picture.frame = seen
        picture.isUserInteractionEnabled = false
        self.page = page
        self.turn = turn
        self.canvas = canvas
        self.picture = picture
        self.from = from
    }

    /// The page is laid out as it lies now.
    func land(in host: UIView) {
        let to = canvas.pageFrame(in: host)
        guard !to.isEmpty else { return }
        host.addSubview(picture)
        guard !UIAccessibility.isReduceMotionEnabled else {
            fadePicture()
            return
        }
        // A mask with nothing in it: the page takes its touches, and is not
        // seen under the picture that is still turning.
        canvas.view.layer.mask = CALayer()
        canvas.onToolBegan = { [weak self] in self?.end() }
        let angle: CGFloat = switch turn {
        case .clockwise: .pi / 2
        case .half: .pi
        case .counterclockwise: -.pi / 2
        }
        let scale = to.width / (turn.swapsEdges ? from.height : from.width)
        // About the page's own middle, which goes to its new one. The
        // picture's middle is not the page's when some of it was off screen.
        let round = CGAffineTransform(rotationAngle: angle).scaledBy(x: scale, y: scale)
        let arm = CGPoint(x: picture.center.x - from.midX, y: picture.center.y - from.midY).applying(round)
        let transform = CGAffineTransform(
            a: round.a, b: round.b, c: round.c, d: round.d,
            tx: to.midX - picture.center.x + arm.x, ty: to.midY - picture.center.y + arm.y
        )
        CanvasMotion.animate(on: Motion.pane) { [picture] in
            picture.transform = transform
        } completion: { [self] _ in end() }
    }

    /// The page as it is, and the picture off it. Text is upright in the page
    /// and turned in the picture, so one fades to the other.
    func end() {
        guard !hasEnded else { return }
        hasEnded = true
        canvas.view.layer.mask = nil
        canvas.onToolBegan = nil
        fadePicture()
    }

    private func fadePicture() {
        CanvasMotion.fade(over: Motion.fadeOut) { [picture] in
            picture.alpha = 0
        } completion: { [picture] _ in picture.removeFromSuperview() }
    }
}
