import Foundation

/// How long things take to move, and how far they overshoot: the numbers
/// `Docs/Design/Feel.md` sets under *Motion*, kept once, in the module every
/// layer can name. The app's kit builds its SwiftUI curves from them
/// (`MacaronCurve`) and the canvas its UIKit springs (`CanvasMotion`), so a
/// pane and the page making way for it move on one value, not two copies
/// held equal.
///
/// Plain numbers, with no SwiftUI or UIKit in them: what a duration is
/// drawn with is the layer's business.
package enum Motion {
    package static let cutoutShimmer: TimeInterval = 1.8
    package static let cutoutFlight: TimeInterval = 0.4
    /// A spring, by how long it takes to come to rest and how far past its
    /// end it swings, as a fraction: 0 comes straight to rest.
    package struct Spring: Equatable, Sendable {
        package let duration: TimeInterval
        package let bounce: Double

        package init(duration: TimeInterval, bounce: Double = 0) {
            TNPrecondition.require(duration > 0, "a spring takes some time")
            TNPrecondition.require(
                (0...Motion.mostBounce).contains(bounce),
                "a spring bounces between 0 and \(Motion.mostBounce), not \(bounce)"
            )
            self.duration = duration
            self.bounce = bounce
        }
    }

    /// The most any spring may swing past its end, which Feel.md allows only
    /// at the end of a throw and for the tabs' glass bubble.
    package static let mostBounce = 0.15

    /// A press going down, on an ease-out, so it shows the frame after the
    /// touch. It comes back up on `settle`.
    package static let press: TimeInterval = 0.1
    /// A control's own state: a segment chosen, a toggle, a ring, the held
    /// tool's wash.
    package static let control = Spring(duration: 0.18)
    /// Anything coming to rest: a press coming back, a list making room.
    package static let settle = Spring(duration: 0.3)
    /// A pill, a banner or a small panel arriving.
    package static let arrive = Spring(duration: 0.26)
    /// The same leaving: quicker than it came.
    package static let leave = Spring(duration: 0.2)
    /// A pane or a sidebar, and everything riding with it: the chrome
    /// making way and the page under it. One value, to be tuned on the iPad
    /// between 0.35 and 0.45.
    package static let pane = Spring(duration: 0.4)
    /// A notebook opening out of its cover and closing back into it. Nothing
    /// takes longer. At 0.5 the open was "painfully slow" (the maintainer,
    /// 2026-12-19): the spring's tail kept the page creeping in, and the
    /// chrome that rides with it, for most of a second. At 0.4 it was
    /// "still a little slow" (2026-12-20).
    package static let flight = Spring(duration: 0.32)
    /// How small a notebook is when it fades in or out with no cover to fly
    /// from or into: it grows from this as it fades in, and shrinks to it
    /// as it fades out. At 0.94 the fade barely moved, and it "should scale
    /// down more while fading out and scale up more when fading in" (the
    /// maintainer, 2026-12-20).
    package static let fadeScale = 0.86
    /// The end of a throw that carries the finger's speed: the toolbar let
    /// go into its slot, and the page making room for it. Quick, because a
    /// toolbar is put somewhere often, and straight to rest, because it is
    /// set down rather than dropped: the speed it carries is the finger's,
    /// so it lands without floating in (the maintainer, 2026-12-19: no
    /// snapping in, "but don't make a slow ahh animation").
    package static let land = Spring(duration: 0.26)
    /// The tabs' glass bubble sliding to the tab chosen, as the system's
    /// tab bar's does: slower than a control's own state, with a little
    /// swing at the end that the glass stretches into. At a control's 0.18
    /// it "moves so quick" (the maintainer, 2026-12-20).
    package static let thumb = Spring(duration: 0.38, bounce: 0.12)
    /// The bubble's edge on the side it goes, which leads, so the bubble
    /// stretches toward the tab chosen before the edge behind catches up.
    package static let thumbLead = Spring(duration: 0.26)
    /// Opacity and colour coming in.
    package static let fadeIn: TimeInterval = 0.18
    /// Opacity and colour going.
    package static let fadeOut: TimeInterval = 0.12
    /// How long the canvas's surface may take to show a picture it was just
    /// given: three frames at 60 a second. What was drawn over the page
    /// until then waits this long to go.
    package static let shown: TimeInterval = 0.05
    /// What every move becomes under Reduce Motion: a cross-fade.
    package static let reduced: TimeInterval = 0.2
}
