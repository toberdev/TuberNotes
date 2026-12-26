import SwiftUI
import TNCore
import UIKit

// Settings rises at the size it ends at. The system's sheet on iPadOS 26
// starts narrower than it ends and widens as it rises, which reads as the
// sheet stretching on its way up (the maintainer, 9:09 of the recording of
// 18 December 2026: "Why is the width increasing as it comes out from the
// bottom of the viewport? It should not change width"). No setting of the
// sheet's turns that off, so Settings is presented by UIKit's own modal
// presentation with a transition of its own: a view controller presented
// modally like any sheet, over a dimmed window, that slides up whole and
// slides back down, follows a finger pulling its bar down, and goes when
// the dimmed window around it is tapped. Under Reduce Motion it fades.

extension View {
    /// `content` presented over the window while `isPresented` holds, at its
    /// final size from the first frame.
    func settingsPresentation<Content: View>(
        isPresented: Binding<Bool>,
        @ViewBuilder content: @escaping () -> Content
    ) -> some View {
        background {
            SettingsPresenter(isPresented: isPresented, content: content)
                .frame(width: 0, height: 0)
                .accessibilityHidden(true)
        }
    }
}

/// The measurements of the presented card, in the window's points.
enum SettingsCard {
    /// The widest it gets: the system's page sheet on a 13-inch iPad in
    /// landscape, measured on iPadOS 26.2.
    static let widest: CGFloat = 1168
    /// The least room between its sides and the window's.
    static let side = MacaronRadius.sheetInset
    /// Below the system's strip, as far as the editor's row sits below it.
    static let top = MacaronGlass.rowTop
    static let bottom = MacaronRadius.sheetInset

    /// Where the card sits in a window of `bounds` with `safeArea`.
    static func frame(in bounds: CGRect, safeArea: UIEdgeInsets) -> CGRect {
        let width = min(widest, bounds.width - 2 * side)
        let top = max(safeArea.top, MacaronGlass.systemBar) + top
        let bottom = max(safeArea.bottom, bottom)
        return CGRect(x: bounds.midX - width / 2, y: bounds.minY + top, width: width, height: bounds.height - top - bottom)
    }
}

/// An invisible view controller in the window that presents and dismisses
/// the card as `isPresented` changes.
private struct SettingsPresenter<Content: View>: UIViewControllerRepresentable {
    @Binding var isPresented: Bool
    let content: () -> Content

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeCoordinator() -> SettingsPresenterCoordinator { SettingsPresenterCoordinator() }

    func makeUIViewController(context: Context) -> SettingsAnchor {
        let anchor = SettingsAnchor()
        // Asked to present before the window was up, as a launch straight
        // into Settings is, the anchor presents once it is in the window.
        anchor.onAppear = { [weak coordinator = context.coordinator] in coordinator?.presentIfWanted() }
        context.coordinator.anchor = anchor
        return anchor
    }

    func updateUIViewController(_ anchor: SettingsAnchor, context: Context) {
        let coordinator = context.coordinator
        coordinator.transition.reduceMotion = reduceMotion
        coordinator.dismissed = { isPresented = false }
        coordinator.wanted = isPresented
        if isPresented {
            let root = AnyView(content())
            if let host = coordinator.host {
                host.rootView = root
            } else {
                coordinator.content = root
                coordinator.presentIfWanted()
            }
        } else {
            coordinator.dismissIfPresented()
        }
    }

    static func dismantleUIViewController(_ anchor: SettingsAnchor, coordinator: SettingsPresenterCoordinator) {
        coordinator.wanted = false
        coordinator.dismissIfPresented()
    }
}

/// Holds the card while it is up, and says when it went by itself.
@MainActor
final class SettingsPresenterCoordinator {
    weak var anchor: SettingsAnchor?
    var host: UIHostingController<AnyView>?
    var content: AnyView?
    var wanted = false
    /// Tells SwiftUI the card has gone, when it went by a pull or a tap
    /// rather than by `isPresented` turning false.
    var dismissed: () -> Void = {}
    let transition = SettingsTransition()

    init() {
        transition.requestDismissal = { [weak self] in self?.dismissed() }
        transition.didDismissInteractively = { [weak self] in
            self?.host = nil
            self?.dismissed()
        }
    }

    func presentIfWanted() {
        guard wanted, host == nil, let content, let window = anchor?.view.window,
              var presenter = window.rootViewController else { return }
        // Over whatever is already presented, as a sheet over a sheet is.
        while let presented = presenter.presentedViewController, !presented.isBeingDismissed {
            presenter = presented
        }
        let host = UIHostingController(rootView: content)
        host.modalPresentationStyle = .custom
        host.transitioningDelegate = transition
        host.view.backgroundColor = .clear
        self.host = host
        self.content = nil
        presenter.present(host, animated: true)
    }

    func dismissIfPresented() {
        guard let host else { return }
        self.host = nil
        content = nil
        // By what presented it, which takes down what is up over it too: asked
        // itself, a view controller takes down only that.
        if let presenter = host.presentingViewController, !host.isBeingDismissed {
            presenter.dismiss(animated: true)
        }
    }
}

/// The view controller the presenter stands in the window as.
final class SettingsAnchor: UIViewController {
    var onAppear: () -> Void = {}

    override func loadView() {
        view = UIView()
        view.isUserInteractionEnabled = false
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        onAppear()
    }
}

// MARK: - The transition

/// The card's presentation: where it sits, the dimming under it, the slide
/// up and down, and the pull that takes it down.
@MainActor
final class SettingsTransition: NSObject, UIViewControllerTransitioningDelegate {
    var reduceMotion = false
    /// A tap on the dimmed window asks for the card to go; SwiftUI decides.
    var requestDismissal: () -> Void = {}
    /// A pull took the card down.
    var didDismissInteractively: () -> Void = {}

    fileprivate let pull = SettingsPull()

    func presentationController(
        forPresented presented: UIViewController,
        presenting: UIViewController?,
        source: UIViewController
    ) -> UIPresentationController? {
        let controller = SettingsPresentationController(presentedViewController: presented, presenting: presenting)
        controller.tapOutside = { [weak self] in self?.requestDismissal() }
        controller.pull = pull
        pull.finished = { [weak self] in self?.didDismissInteractively() }
        return controller
    }

    func animationController(
        forPresented presented: UIViewController,
        presenting: UIViewController,
        source: UIViewController
    ) -> UIViewControllerAnimatedTransitioning? {
        SettingsSlide(isPresenting: true, reduceMotion: reduceMotion)
    }

    func animationController(forDismissed dismissed: UIViewController) -> UIViewControllerAnimatedTransitioning? {
        SettingsSlide(isPresenting: false, reduceMotion: reduceMotion)
    }

    func interactionControllerForDismissal(using animator: UIViewControllerAnimatedTransitioning) -> UIViewControllerInteractiveTransitioning? {
        pull.isPulling ? pull : nil
    }
}

/// Places the card, dims the window round it, and rounds the card's corners.
private final class SettingsPresentationController: UIPresentationController {
    var tapOutside: () -> Void = {}
    weak var pull: SettingsPull?

    private let dimming = UIView()
    /// The card's shadow, which the card itself cannot cast: its corners are
    /// clipped.
    private let shade = UIView()

    override var frameOfPresentedViewInContainerView: CGRect {
        guard let container = containerView else { return .zero }
        return SettingsCard.frame(in: container.bounds, safeArea: container.safeAreaInsets)
    }

    override func presentationTransitionWillBegin() {
        guard let container = containerView else { return }
        dimming.backgroundColor = UIColor { traits in
            // The system's own dimming under a sheet, a step deeper after dark.
            UIColor.black.withAlphaComponent(traits.userInterfaceStyle == .dark ? 0.4 : 0.2)
        }
        dimming.alpha = 0
        dimming.frame = container.bounds
        dimming.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped)))
        dimming.isAccessibilityElement = true
        dimming.accessibilityLabel = "Close Settings"
        dimming.accessibilityTraits = .button
        container.insertSubview(dimming, at: 0)

        shade.layer.shadowColor = UIColor.black.cgColor
        shade.layer.shadowOpacity = 0.16
        shade.layer.shadowRadius = 24
        shade.layer.shadowOffset = CGSize(width: 0, height: 8)
        shade.isUserInteractionEnabled = false
        container.insertSubview(shade, aboveSubview: dimming)

        if let card = presentedView {
            card.layer.cornerRadius = MacaronRadius.sheet
            card.layer.cornerCurve = .continuous
            card.clipsToBounds = true
            card.accessibilityViewIsModal = true
            pull?.attach(to: card, of: presentedViewController)
        }

        animateAlongside { [dimming] in dimming.alpha = 1 }
    }

    override func dismissalTransitionWillBegin() {
        animateAlongside { [dimming] in dimming.alpha = 0 }
    }

    override func dismissalTransitionDidEnd(_ completed: Bool) {
        guard completed else { return }
        dimming.removeFromSuperview()
        shade.removeFromSuperview()
    }

    override func containerViewWillLayoutSubviews() {
        super.containerViewWillLayoutSubviews()
        guard let container = containerView else { return }
        dimming.frame = container.bounds
        // Laid out only while nothing is moving it: the slide moves the card
        // by its transform, never its frame, so this is where it rests.
        if presentedView?.transform == .identity {
            presentedView?.frame = frameOfPresentedViewInContainerView
        }
        followCard()
    }

    /// The shadow stands where the card stands, moved and faded with it.
    func followCard() {
        guard let card = presentedView else { return }
        shade.bounds = CGRect(origin: .zero, size: card.bounds.size)
        shade.center = card.center
        shade.transform = card.transform
        shade.alpha = card.alpha
        shade.layer.shadowPath = UIBezierPath(
            roundedRect: shade.bounds,
            cornerRadius: MacaronRadius.sheet
        ).cgPath
    }

    @objc private func tapped() { tapOutside() }

    private func animateAlongside(_ change: @escaping () -> Void) {
        guard let coordinator = presentedViewController.transitionCoordinator else {
            change()
            return
        }
        coordinator.animate(alongsideTransition: { [weak self] _ in
            change()
            self?.followCard()
        })
    }
}

/// The slide: up from below the window, at the card's own size, and back
/// down; or under Reduce Motion a short fade.
private final class SettingsSlide: NSObject, UIViewControllerAnimatedTransitioning {
    let isPresenting: Bool
    let reduceMotion: Bool
    private var animator: UIViewPropertyAnimator?

    init(isPresenting: Bool, reduceMotion: Bool) {
        self.isPresenting = isPresenting
        self.reduceMotion = reduceMotion
    }

    func transitionDuration(using transitionContext: UIViewControllerContextTransitioning?) -> TimeInterval {
        reduceMotion ? Motion.reduced : Motion.pane.duration
    }

    func animateTransition(using transitionContext: UIViewControllerContextTransitioning) {
        interruptibleAnimator(using: transitionContext).startAnimation()
    }

    func interruptibleAnimator(using transitionContext: UIViewControllerContextTransitioning) -> UIViewImplicitlyAnimating {
        if let animator { return animator }
        let key: UITransitionContextViewControllerKey = isPresenting ? .to : .from
        let controller = transitionContext.viewController(forKey: key)
        let card = transitionContext.view(forKey: isPresenting ? .to : .from) ?? controller?.view ?? UIView()
        let container = transitionContext.containerView
        if isPresenting, let controller {
            card.frame = transitionContext.finalFrame(for: controller)
            container.addSubview(card)
        }
        let presentation = controller?.presentationController as? SettingsPresentationController
        // Far enough down that the card's top edge, and its shadow, start
        // below the window's bottom edge.
        let below = CGAffineTransform(translationX: 0, y: container.bounds.height - card.frame.minY + 40)
        let away: (UIView) -> Void = { [reduceMotion] view in
            if reduceMotion { view.alpha = 0 } else { view.transform = below }
        }
        let here: (UIView) -> Void = { view in
            view.alpha = 1
            view.transform = .identity
        }
        if isPresenting { away(card) }
        presentation?.followCard()

        let duration = transitionDuration(using: transitionContext)
        let animator = reduceMotion
            ? UIViewPropertyAnimator(duration: duration, curve: .easeInOut)
            // The pane's spring, with no bounce: things arrive and leave
            // quickly and nothing performs (`Motion.pane`).
            : UIViewPropertyAnimator(duration: duration, dampingRatio: 1)
        animator.addAnimations { [isPresenting] in
            if isPresenting { here(card) } else { away(card) }
            presentation?.followCard()
        }
        animator.addCompletion { [isPresenting] position in
            let finished = position == .end && !transitionContext.transitionWasCancelled
            if !isPresenting, !finished { here(card) }
            presentation?.followCard()
            if !isPresenting, finished { card.removeFromSuperview() }
            transitionContext.completeTransition(finished)
        }
        self.animator = animator
        return animator
    }
}

/// The pull that takes the card down: a drag down from its bar, which the
/// card follows; let go far or fast enough and it goes, otherwise it springs
/// back.
private final class SettingsPull: UIPercentDrivenInteractiveTransition, UIGestureRecognizerDelegate {
    private(set) var isPulling = false
    var finished: () -> Void = {}
    private weak var card: UIView?
    private weak var controller: UIViewController?

    /// Where a pull can start: the card's bar, its title and Done.
    private static let bar: CGFloat = 72

    func attach(to card: UIView, of controller: UIViewController) {
        self.card = card
        self.controller = controller
        let pan = UIPanGestureRecognizer(target: self, action: #selector(panned(_:)))
        pan.delegate = self
        card.addGestureRecognizer(pan)
    }

    func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
        guard let pan = gesture as? UIPanGestureRecognizer, let card else { return false }
        let velocity = pan.velocity(in: card)
        return pan.location(in: card).y < Self.bar && velocity.y > abs(velocity.x)
    }

    @objc private func panned(_ pan: UIPanGestureRecognizer) {
        guard let card else { return }
        let travel = max(card.bounds.height, 1)
        let progress = min(max(pan.translation(in: card).y / travel, 0), 1)
        switch pan.state {
        case .began:
            isPulling = true
            wantsInteractiveStart = true
            controller?.dismiss(animated: true) { [weak self] in
                guard let self, self.controller?.presentingViewController == nil else { return }
                self.finished()
            }
        case .changed:
            update(progress)
        case .ended:
            isPulling = false
            if progress > 0.3 || pan.velocity(in: card).y > 900 {
                finish()
            } else {
                cancel()
            }
        default:
            isPulling = false
            cancel()
        }
    }
}
