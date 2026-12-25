import TNCore
import UIKit

/// How the canvas moves what it moves (the page, a selection's outline, the
/// lasso's loop): on `Motion`'s timings, the ones the app's kit builds its
/// curves from, so the page makes way for a pane on the pane's own spring.
/// Every one is a UIKit spring, interruptible from where it has got to, and
/// none is ink, which is never animated (`Docs/Design/Feel.md`, *Motion*).
@MainActor
enum CanvasMotion {
    /// `changes` on `spring`. A second call mid-flight turns it around
    /// from where it is; touches go on reaching the canvas meanwhile unless
    /// `options` leaves `.allowUserInteraction` out.
    static func animate(
        on spring: Motion.Spring,
        options: UIView.AnimationOptions = [.allowUserInteraction, .beginFromCurrentState],
        _ changes: @escaping () -> Void,
        completion: ((Bool) -> Void)? = nil
    ) {
        UIView.animate(
            springDuration: spring.duration, bounce: spring.bounce, initialSpringVelocity: 0, delay: 0,
            options: options, animations: changes, completion: completion
        )
    }

    /// The keyboard's own motion, its duration and curve as its notification
    /// gives them: the one the system moves the keyboard on, so a caret
    /// lifted clear of it rises with it. The system's, not `Motion`'s.
    struct Keyboard: Sendable {
        var duration: TimeInterval
        var curve: UInt

        /// What the keyboard moves on when a notification does not say:
        /// UIKit's own keyboard curve, 7, over its usual quarter second.
        static let standard = Keyboard(duration: 0.25, curve: 7)

        init(duration: TimeInterval, curve: UInt) {
            self.duration = duration
            self.curve = curve
        }

        init(_ info: [AnyHashable: Any]?) {
            let duration = (info?[UIResponder.keyboardAnimationDurationUserInfoKey] as? NSNumber)?.doubleValue
            let curve = (info?[UIResponder.keyboardAnimationCurveUserInfoKey] as? NSNumber)?.uintValue
            self.init(duration: duration ?? Self.standard.duration, curve: curve ?? Self.standard.curve)
        }

        /// `changes` on this motion, from where any motion under way has got
        /// to. The curve is shifted into the options as UIKit's own keyboard
        /// animations take it, which names no public case for 7.
        @MainActor func animate(_ changes: @escaping () -> Void) {
            UIView.animate(
                withDuration: duration, delay: 0,
                options: [UIView.AnimationOptions(rawValue: curve << 16), .beginFromCurrentState, .allowUserInteraction],
                animations: changes
            )
        }
    }

    /// `changes`, an opacity, over `duration` with nothing to travel: one
    /// of `Motion`'s fades, as a spring that comes straight to rest.
    static func fade(
        over duration: TimeInterval,
        options: UIView.AnimationOptions = [.allowUserInteraction, .beginFromCurrentState],
        _ changes: @escaping () -> Void,
        completion: ((Bool) -> Void)? = nil
    ) {
        animate(on: Motion.Spring(duration: duration), options: options, changes, completion: completion)
    }
}
