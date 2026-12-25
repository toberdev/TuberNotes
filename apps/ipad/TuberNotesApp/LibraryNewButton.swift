import SwiftUI
import TNCore
import TNLibrary
import TNModel
import UIKit

/// What a tap on New does, which never waits. The first tap
/// puts the menu out at once; a second tap close behind it puts the menu
/// away and makes what a double tap is set to make, whether it lands on New
/// or on the menu coming out of it; a later tap with the menu out only puts
/// it away.
///
/// New once held its first tap back for a double tap's interval before the
/// menu came out, so every menu waited a quarter of a second, and a second
/// tap that came while the menu was flying out of New landed on the menu,
/// which covered it (the maintainer, 2026-12-18: "this new button has a big
/// delay ... sometimes it just doesn't even register").
///
/// The interval runs from the first tap's lift to the second's touch, felt
/// by the window as it comes down (`NewMenuPresenter.watchSecondTouch`).
/// Counted to the second tap's lift, as it once was, it lost the time a
/// finger rests on the glass, and a person's double tap, a second touch
/// about a quarter of a second behind the first, landed just past it and
/// only put the menu away (the maintainer, 2026-12-19: "Double tapping the
/// + New button doesn't create a quick note").
struct NewTaps {
    /// From lift to touch, about UIKit's own double tap: long enough for a
    /// deliberate second tap, and shorter than a person takes to read the
    /// menu and decide to put it away.
    static let doubleTap: Duration = .milliseconds(350)

    enum Outcome: Equatable {
        case openMenu, closeMenu, doubleTap
    }

    /// When the menu last came out: the first tap's lift.
    private var opened: ContinuousClock.Instant?

    /// A tap New's button heard, lifted `now`. A second touch close behind
    /// the first is claimed by the window before the button can hear it,
    /// so one that reaches the button is usually a later tap; one that does
    /// inside the interval, with no finger (VoiceOver's, a keyboard's), is
    /// still the double tap.
    mutating func tap(at now: ContinuousClock.Instant, isMenuShown: Bool) -> Outcome {
        guard isMenuShown else {
            opened = now
            return .openMenu
        }
        defer { opened = nil }
        if isSecond(now) { return .doubleTap }
        return .closeMenu
    }

    /// A finger came down at `landed`, on New or on the menu, before New's
    /// button or the menu could hear it: whether it is a double tap's
    /// second, which neither is then to take as a tap.
    mutating func secondTouch(at landed: ContinuousClock.Instant) -> Bool {
        guard isSecond(landed) else { return false }
        opened = nil
        return true
    }

    private func isSecond(_ touchedDown: ContinuousClock.Instant) -> Bool {
        guard let opened else { return false }
        // A touch from before the menu came out is the first tap's own.
        return touchedDown >= opened && touchedDown - opened <= Self.doubleTap
    }
}

extension NewDoubleTap {
    /// The name of the tile in New's menu that the double tap stands for.
    var title: String {
        switch self {
        case .quickNote: "Quick note"
        case .notebook: "Notebook"
        case .whiteboard: "Whiteboard"
        }
    }
}

/// New's taps as they come, shared by the button, which hears a tap when it
/// lifts, and the window, which feels the second finger come down.
@MainActor
final class NewTouches {
    var taps = NewTaps()
}

/// New: the ink-black action at the end of the bar, with its menu. The
/// press and its give are the system's glass; VoiceOver has the double tap
/// as an action.
struct LibraryNewButton<Menu: View>: View {
    @Binding var isMenuShown: Bool
    let isEnabled: Bool
    /// What the double tap makes, for VoiceOver's name for it.
    let doubleTapName: String
    let doubleTap: () -> Void
    /// Called once the menu has gone, however it went.
    let menuGone: () -> Void
    @ViewBuilder let menu: () -> Menu

    @Environment(\.macaron) private var theme
    @State private var touches = NewTouches()

    var body: some View {
        Button(action: tapped) {
            // Drawn rather than a `Label`, which a bar shows as its glyph
            // alone: New says its name.
            HStack(spacing: Spacing.xs) {
                IconView(.plus).font(Macaron.title(.footnote))
                Text("New").font(Macaron.title(.subheadline))
            }
            .foregroundStyle(theme.label(on: theme.ink).color)
            .padding(.horizontal, Spacing.xs)
            // Inside the label, so UIKit finds New's own piece of the bar
            // from it (`NewMenuPopover`).
            .background {
                NewMenuPopover(
                    isPresented: $isMenuShown, theme: theme, touches: touches,
                    secondTouch: doubleTap, gone: menuGone
                ) {
                    menu().environment(\.macaron, theme)
                }
            }
        }
        .accessibilityLabel("New")
        .buttonStyle(.glassProminent)
        .tint(theme.ink.color)
        .disabled(!isEnabled)
        .accessibilityAction(named: Text(doubleTapName), doubleTap)
    }

    private func tapped() {
        let outcome = touches.taps.tap(at: .now, isMenuShown: isMenuShown)
        NewTrace.log("tap on New, menu \(isMenuShown ? "out" : "in"): \(outcome)")
        switch outcome {
        case .openMenu: isMenuShown = true
        case .closeMenu: isMenuShown = false
        case .doubleTap: doubleTap()
        }
    }
}

/// New's menu, presented by UIKit as a popover off New, below it, with New
/// left to take taps while the menu is out.
///
/// UIKit's and not SwiftUI's `.popover`, for two things SwiftUI's cannot
/// do. Out of a bar's glass button, SwiftUI's popover grows out of the
/// button and covers it, so the second tap of a double tap landed on the
/// menu's Import tile, at the button's place; UIKit's, pointed at New
/// from below, sits under it. And SwiftUI's popover takes every tap outside
/// it to put itself away, New's included; UIKit's lets the views named as
/// its passthrough views take theirs, and New's piece of the bar is named.
private struct NewMenuPopover<Content: View>: UIViewRepresentable {
    @Binding var isPresented: Bool
    let theme: Theme
    let touches: NewTouches
    /// A double tap whose second tap came down before New's button or the
    /// menu could take it.
    let secondTouch: () -> Void
    let gone: () -> Void
    @ViewBuilder let content: () -> Content

    func makeCoordinator() -> NewMenuPresenter { NewMenuPresenter() }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        context.coordinator.anchor = view
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        let coordinator = context.coordinator
        coordinator.anchor = view
        coordinator.content = AnyView(
            content()
                // The popover's ground is the app's frosted glass, tinted by
                // the theme, as every popover's is (`frostedPopover`).
                .background {
                    Rectangle()
                        .fill(.clear)
                        .glassEffect(.regular.tint(theme.glassTint), in: .rect)
                        .ignoresSafeArea()
                }
                // Hosted apart from the tree, so it reads the window's text
                // size, not the bar's.
                .macaronDenseText()
        )
        coordinator.putAway = { [binding = $isPresented] in
            if binding.wrappedValue { binding.wrappedValue = false }
        }
        coordinator.gone = gone
        coordinator.touches = touches
        coordinator.secondTouch = secondTouch
        // Out of the update: UIKit presents between passes, not inside one,
        // and the bar's views are in the window by then.
        let wanted = isPresented
        DispatchQueue.main.async { coordinator.want(wanted) }
    }
}

/// What puts New's menu out and away, for `NewMenuPopover`: told whether
/// the menu is wanted, it presents and dismisses, and says when the menu
/// has gone.
@MainActor
final class NewMenuPresenter: NSObject, UIPopoverPresentationControllerDelegate {
    weak var anchor: UIView?
    var content = AnyView(EmptyView())
    var putAway: () -> Void = {}
    var gone: () -> Void = {}
    var touches = NewTouches()
    var secondTouch: () -> Void = {}

    /// Whether the menu is asked for, as the binding last said.
    private var wanted = false
    private var menu: NewMenuHost?
    /// Put away before it finished coming out: it goes as soon as it has,
    /// already faded.
    private var leavesOnArrival = false

    func want(_ wanted: Bool) {
        self.wanted = wanted
        if wanted {
            if let menu {
                menu.rootView = content
                if leavesOnArrival {
                    // Asked back before it could go: it stays, and comes
                    // back into sight.
                    leavesOnArrival = false
                    Self.fade(menu, to: 1, over: Motion.fadeIn)
                }
            } else {
                present()
            }
        } else if menu != nil {
            dismiss()
        }
    }

    private func present() {
        guard let anchor, let window = anchor.window, var top = window.rootViewController else { return }
        while let next = top.presentedViewController, !next.isBeingDismissed { top = next }
        let menu = NewMenuHost(rootView: content)
        menu.sizingOptions = .preferredContentSize
        menu.view.backgroundColor = .clear
        menu.modalPresentationStyle = .popover
        let piece = NewBarPiece.holding(anchor)
        if let popover = menu.popoverPresentationController {
            popover.sourceView = piece
            popover.sourceRect = piece.bounds
            popover.permittedArrowDirections = .up
            popover.passthroughViews = [piece]
            // The content draws the glass.
            popover.backgroundColor = .clear
            popover.delegate = self
        }
        self.menu = menu
        leavesOnArrival = false
        NewTrace.log("menu presenting from \(NewTrace.describe(piece))")
        watchSecondTouch(in: window, piece: piece, menu: menu)
        top.present(menu, animated: true) { [weak self] in
            NewTrace.log("menu presented")
            guard let self, self.leavesOnArrival, self.menu === menu else { return }
            menu.dismiss(animated: false) { [weak self] in self?.left(menu) }
        }
    }

    private func dismiss() {
        guard let menu, !leavesOnArrival, !menu.isBeingDismissed else { return }
        NewTrace.log("menu put away\(menu.isBeingPresented ? " while still coming out" : "")")
        if menu.isBeingPresented {
            // The second tap of a double tap comes while the menu is still
            // coming out, and UIKit holds a dismissal until the menu has
            // landed and then plays it out, so the menu would stay in sight
            // for its whole arrival and its leaving. It fades now instead,
            // and is put away unanimated the moment it lands.
            leavesOnArrival = true
            Self.fade(menu, to: 0, over: Motion.fadeOut)
            return
        }
        menu.dismiss(animated: true) { [weak self] in self?.left(menu) }
    }

    /// Fades the view the popover, its arrow and its glass are drawn in. In
    /// the first moments of the presentation UIKit has not made that view
    /// yet, so the fade then runs with the presentation, at its own pace.
    private static func fade(_ menu: UIViewController, to alpha: CGFloat, over duration: TimeInterval) {
        let fade = { (container: UIView) in
            MacaronCurve.fade(over: duration, options: [.overrideInheritedDuration, .overrideInheritedCurve]) {
                container.alpha = alpha
            }
        }
        if let container = menu.presentationController?.containerView {
            fade(container)
        } else {
            menu.transitionCoordinator?.animate(alongsideTransition: { fade($0.containerView) })
        }
    }

    /// The menu has gone. A tap that asked for it again while it was
    /// going brings it back, rather than being lost.
    private func left(_ menu: NewMenuHost) {
        guard self.menu === menu else { return }
        self.menu = nil
        leavesOnArrival = false
        gone()
        for watcher in secondTouchWatchers { watcher.view?.removeGestureRecognizer(watcher) }
        secondTouchWatchers = []
        if wanted { present() }
    }

    /// What feels a double tap's second touch, on the window and on the
    /// popover's own, while the menu is out.
    private var secondTouchWatchers: [TouchDownWatcher] = []

    /// Feels every touch that comes down in `window`, and in the window the
    /// popover is presented in if it is another, and claims one that comes
    /// down on New or on the menu within a double tap's interval of the
    /// menu coming out, before anything under it can hear it.
    ///
    /// On the window and not on New or the menu because whichever view the
    /// second touch is given to while the menu comes out is UIKit's to
    /// choose, and the window hears every touch in it whatever the
    /// presentation is doing. On an iPad with iPadOS 27 the menu takes half
    /// a second to come out, and a person's second touch comes down 100 to
    /// 300 ms after the first tap, while it is still coming out. A watcher
    /// on New's piece of the bar never heard one, and a double tap did
    /// nothing (the maintainer, 2026-12-19: "double tapping new still
    /// doesn't do anything"); the window's hears every one.
    private func watchSecondTouch(in window: UIWindow, piece: UIView, menu: NewMenuHost) {
        let watch = { [weak self, weak piece, weak menu] (view: UIView) in
            guard let self else { return }
            let watcher = TouchDownWatcher(mayClaim: true)
            watcher.touched = { [weak self, weak piece, weak menu] landed, point in
                guard let self else { return false }
                let isOnNew = piece.map {
                    $0.convert($0.bounds, to: nil).insetBy(dx: -NewBarPiece.reach, dy: -NewBarPiece.reach).contains(point)
                } ?? false
                let isOnMenu = menu.map { $0.view.window != nil && $0.view.convert($0.view.bounds, to: nil).contains(point) } ?? false
                let place = isOnNew ? "on New" : isOnMenu ? "on the menu" : "elsewhere"
                let heard = "touch down \(place) at \(Int(point.x)),\(Int(point.y)), heard \(NewTrace.milliseconds(ContinuousClock.now - landed)) ms after"
                guard isOnNew || isOnMenu else {
                    NewTrace.log(heard)
                    return false
                }
                let isSecond = self.touches.taps.secondTouch(at: landed)
                NewTrace.log("\(heard): \(isSecond ? "double tap" : "a tap")")
                guard isSecond else { return false }
                self.secondTouch()
                return true
            }
            view.addGestureRecognizer(watcher)
            self.secondTouchWatchers.append(watcher)
        }
        watch(window)
        menu.transitionCoordinator?.animate(alongsideTransition: { context in
            if let popoverWindow = context.containerView.window, popoverWindow !== window { watch(popoverWindow) }
        })
    }

    /// A popover stays a popover in a narrow window, as the bar's other
    /// menus do.
    func adaptivePresentationStyle(for controller: UIPresentationController, traitCollection: UITraitCollection) -> UIModalPresentationStyle {
        .none
    }

    /// A touch outside the menu and its passthrough views, which UIKit
    /// takes as a tap away.
    func presentationControllerShouldDismiss(_ presentationController: UIPresentationController) -> Bool {
        NewTrace.log("touch outside the menu: tapped away")
        return true
    }

    /// Tapped away: the person put it away, so it is not asked for.
    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        guard let menu else { return }
        wanted = false
        putAway()
        left(menu)
    }
}

/// New's taps in the trace (`TN_TRACE`), each with its time, so a capture
/// on the iPad says where every touch of a double tap went.
enum NewTrace {
    @MainActor
    static func log(_ message: String) {
        TNLog.event(.library, "new \(String(format: "%.3f", CACurrentMediaTime())): \(message)")
    }

    static func milliseconds(_ duration: Duration) -> Int {
        Int(Double(duration.components.seconds) * 1000 + Double(duration.components.attoseconds) / 1e15)
    }

    @MainActor
    static func describe(_ view: UIView) -> String {
        let frame = view.convert(view.bounds, to: nil)
        return "\(type(of: view)) \(Int(frame.minX)),\(Int(frame.minY)) \(Int(frame.width))x\(Int(frame.height))"
            + (view.isUserInteractionEnabled ? "" : " (no touches)")
    }
}

/// New's menu in its popover, whose size follows the page it shows on the
/// pane's spring once it is out, so the popover and the pages turning
/// inside it move together. Coming out, it takes its size at once, as
/// UIKit's presentation sizes it, and under Reduce Motion it changes size
/// at once as the pages cross-fade.
final class NewMenuHost: UIHostingController<AnyView> {
    override var preferredContentSize: CGSize {
        get { super.preferredContentSize }
        set {
            guard newValue != super.preferredContentSize else { return }
            guard viewIfLoaded?.window != nil, !isBeingPresented, !UIAccessibility.isReduceMotionEnabled else {
                super.preferredContentSize = newValue
                return
            }
            // After the pass that asked for it, which is the pass that lays
            // the new page out: begun inside it, the popover's spring ran
            // in the render server while SwiftUI's was held up by that
            // layout, and the popover grew a few frames ahead of the pages.
            pendingSize = newValue
            DispatchQueue.main.async { [weak self] in
                guard let self, let size = self.pendingSize else { return }
                self.pendingSize = nil
                MacaronCurve.move(on: Motion.pane) {
                    self.setSize(size)
                    self.popoverPresentationController?.containerView?.layoutIfNeeded()
                }
            }
        }
    }

    private var pendingSize: CGSize?

    private func setSize(_ size: CGSize) {
        super.preferredContentSize = size
    }
}

/// Feels a finger come down, and either lets it be, failing at once so
/// nothing under it waits, or claims it, so the views under it are not
/// touched at all.
final class TouchDownWatcher: UIGestureRecognizer, UIGestureRecognizerDelegate {
    /// Told each finger's touch as it comes down, with when it came down
    /// (`landed(stampedAt:uptime:now:)`) and where in its window; true
    /// claims it.
    var touched: (ContinuousClock.Instant, CGPoint) -> Bool = { _, _ in false }
    /// Whether it ever claims a touch: one that only feels them stands
    /// beside the view's own gestures, and one that may claim stands in
    /// their way once it has.
    let mayClaim: Bool

    init(mayClaim: Bool) {
        self.mayClaim = mayClaim
        super.init(target: nil, action: nil)
        cancelsTouchesInView = true
        delaysTouchesBegan = false
        delaysTouchesEnded = false
        delegate = self
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        guard state == .possible, let touch = touches.first else { return }
        let landed = Self.landed(stampedAt: touch.timestamp, uptime: ProcessInfo.processInfo.systemUptime, now: .now)
        state = touched(landed, touch.location(in: nil)) ? .recognized : .failed
    }

    /// When a touch stamped `timestamp` (seconds since the iPad started, as
    /// UIKit stamps touches) came down, on the clock taps are counted on.
    /// The finger's own time and not the moment it is heard, so a second
    /// touch heard behind a busy moment still counts. On the iPad touches
    /// were heard 8 to 17 ms after they came down while the menu came out.
    static func landed(stampedAt timestamp: TimeInterval, uptime: TimeInterval, now: ContinuousClock.Instant) -> ContinuousClock.Instant {
        now - .seconds(uptime - timestamp)
    }

    func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        !mayClaim
    }
}

/// New's own piece of the bar: the outermost view round the anchor that is
/// still no more than the button and its glass. The menu points at it, and
/// it alone takes taps while the menu is out, so a tap on search or Select
/// puts the menu away first. Found by size and not by name, because the
/// bar's views are the system's and private; if nothing round the anchor
/// fits, the anchor is the piece, and a tap on New only puts the menu away.
enum NewBarPiece {
    /// How far past the anchor, the button's label, its piece may reach: a
    /// 44-point capsule round a 22-point label, grown by the glass's give
    /// under a finger.
    static let reach: CGFloat = 24

    @MainActor static func holding(_ anchor: UIView) -> UIView {
        let bound = anchor.convert(anchor.bounds, to: nil).insetBy(dx: -reach, dy: -reach)
        var piece = anchor
        var next = anchor.superview
        while let view = next, !(view is UIWindow), bound.contains(view.convert(view.bounds, to: nil)) {
            piece = view
            next = view.superview
        }
        return piece
    }
}
