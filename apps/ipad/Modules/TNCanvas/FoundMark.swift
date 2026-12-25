import TNCore
import TNModel
import UIKit

/// What a search found, marked on its page for a moment: a ring of the
/// highlighter's yellow round the words and a thin wash of it over them,
/// which leaves by itself or at the first touch. The ring does the pointing:
/// the page and its ink are one picture under this, so a wash strong enough
/// to be seen by itself would fade the very words it marks.
///
/// It is a view over the page and no part of it. The notebook is never told
/// of it, so there is nothing to save, undo or export, and it takes no
/// touch, so a Pencil that lands on it writes as if it were not there.
final class FoundMark: UIView {
    /// How long it is there, once it has come.
    static let stay: Duration = .milliseconds(2400)
    /// How far past the words the wash reaches, and how round its corners
    /// are, in screen points.
    private static let reach: CGFloat = 3
    private static let corner: CGFloat = 5
    private static let ring: CGFloat = 2
    private static let wash: CGFloat = 0.25
    /// How much larger it is as it comes, so the eye goes to it.
    private static let start: CGFloat = 1.25

    private var leaving: Task<Void, Never>?

    /// `rects` in the points of the page it goes on, seen at `zoom`.
    init(_ rects: [CGRect], appearance: PageAppearance, zoom: CGFloat) {
        let zoom = max(zoom, 0.01)
        let washes = rects.map { $0.insetBy(dx: -Self.reach / zoom, dy: -Self.reach / zoom) }
        let around = washes.reduce(CGRect.null) { $0.union($1) }
        TNPrecondition.require(!around.isNull && !around.isEmpty, "a search's mark over nothing")
        super.init(frame: around)
        isUserInteractionEnabled = false
        accessibilityElementsHidden = true
        for rect in washes {
            let wash = UIView(frame: rect.offsetBy(dx: -around.minX, dy: -around.minY))
            let yellow = UIColor(cgColor: TextTypesetting.highlight(true, appearance: .light))
            wash.backgroundColor = yellow.withAlphaComponent(Self.wash)
            wash.layer.borderColor = yellow.withAlphaComponent(appearance == .dark ? 0.8 : 1).cgColor
            wash.layer.borderWidth = Self.ring / zoom
            wash.layer.cornerRadius = Self.corner / zoom
            wash.layer.cornerCurve = .continuous
            addSubview(wash)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("FoundMark is created in code only")
    }

    /// Comes on, stays, and goes: `gone` is called as it starts to leave.
    func come(then gone: @escaping @MainActor () -> Void) {
        alpha = 0
        let isReduced = UIAccessibility.isReduceMotionEnabled
        if !isReduced { for wash in subviews { wash.transform = CGAffineTransform(scaleX: Self.start, y: Self.start) } }
        CanvasMotion.fade(over: Motion.fadeIn) { self.alpha = 1 }
        CanvasMotion.animate(on: Motion.arrive) { for wash in self.subviews { wash.transform = .identity } }
        leaving = Task { [weak self] in
            try? await Task.sleep(for: Self.stay)
            guard !Task.isCancelled, self != nil else { return }
            gone()
        }
    }

    func leave() {
        leaving?.cancel()
        CanvasMotion.fade(over: Motion.fadeOut, options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.alpha = 0
        } completion: { _ in
            self.removeFromSuperview()
        }
    }
}
