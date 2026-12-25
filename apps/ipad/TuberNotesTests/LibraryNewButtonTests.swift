import SwiftUI
import Testing
import UIKit
@testable import TuberNotes

/// New: its menu out on the first tap, never later, and a
/// second tap close behind it making what a double tap makes.
@Suite("Home: New's taps")
@MainActor
struct LibraryNewButtonTests {
    private let start = ContinuousClock.now

    @Test("The first tap puts the menu out at once: nothing waits to see whether a second comes")
    func firstTapOpens() {
        var taps = NewTaps()
        #expect(taps.tap(at: start, isMenuShown: false) == .openMenu)
    }

    @Test("A second tap within the double tap's interval is the double tap, up to the interval itself")
    func secondTapIsDoubleTap() {
        var taps = NewTaps()
        _ = taps.tap(at: start, isMenuShown: false)
        #expect(taps.tap(at: start + .milliseconds(180), isMenuShown: true) == .doubleTap)

        var atTheEdge = NewTaps()
        _ = atTheEdge.tap(at: start, isMenuShown: false)
        #expect(atTheEdge.tap(at: start + NewTaps.doubleTap, isMenuShown: true) == .doubleTap)
    }

    @Test("A tap later than that, with the menu out, only puts the menu away")
    func laterTapCloses() {
        var taps = NewTaps()
        _ = taps.tap(at: start, isMenuShown: false)
        #expect(taps.tap(at: start + NewTaps.doubleTap + .milliseconds(1), isMenuShown: true) == .closeMenu)
    }

    /// A person's second tap rests on the glass a tenth of a second or so,
    /// so it lifts past the interval though it touched well inside it. The
    /// window counts it as it comes down.
    @Test("The interval runs to the second tap's touch, not its lift")
    func countedToTheTouch() {
        var taps = NewTaps()
        _ = taps.tap(at: start, isMenuShown: false)
        let touched = taps.secondTouch(at: start + .milliseconds(280))
        #expect(touched)

        var late = NewTaps()
        _ = late.tap(at: start, isMenuShown: false)
        let lateTouch = late.secondTouch(at: start + NewTaps.doubleTap + .milliseconds(1))
        #expect(!lateTouch)
    }

    /// A touch can be heard a while after it came down, when the app is
    /// busy; counted from when it was heard, a double tap's second touch
    /// would only put the menu away.
    @Test("A second touch is counted from when the finger came down, not from when the app hears it")
    func countedFromTheFinger() {
        var taps = NewTaps()
        _ = taps.tap(at: start, isMenuShown: false)
        let heard = start + .milliseconds(629)
        let landed = TouchDownWatcher.landed(stampedAt: 1000.229, uptime: 1000.629, now: heard)
        let early = start + .milliseconds(228)
        let late = start + .milliseconds(230)
        #expect(landed > early && landed < late)
        let isSecond = taps.secondTouch(at: landed)
        #expect(isSecond)

        var asHeard = NewTaps()
        _ = asHeard.tap(at: start, isMenuShown: false)
        let heardLate = asHeard.secondTouch(at: heard)
        #expect(!heardLate)
    }

    @Test("A touch from before the menu came out is the first tap's, not a second")
    func staleTouchIsNoSecond() {
        var taps = NewTaps()
        _ = taps.tap(at: start, isMenuShown: false)
        let early = taps.secondTouch(at: start - .milliseconds(100))
        #expect(!early)
    }

    @Test("A second touch close behind the first is the double tap, once, and a later one is a plain tap")
    func secondTapOnTheMenu() {
        var taps = NewTaps()
        _ = taps.tap(at: start, isMenuShown: false)
        let second = taps.secondTouch(at: start + .milliseconds(200))
        let third = taps.secondTouch(at: start + .milliseconds(250))
        #expect(second)
        #expect(!third)

        var slow = NewTaps()
        _ = slow.tap(at: start, isMenuShown: false)
        let late = slow.secondTouch(at: start + NewTaps.doubleTap + .milliseconds(1))
        #expect(!late)
        // The menu is chosen from, so a tap on New after it only puts it away.
        #expect(slow.tap(at: start + .seconds(2), isMenuShown: true) == .closeMenu)
    }

    @Test("A third tap close behind a double tap is no second double tap")
    func thirdTap() {
        var taps = NewTaps()
        _ = taps.tap(at: start, isMenuShown: false)
        #expect(taps.tap(at: start + .milliseconds(150), isMenuShown: true) == .doubleTap)
        // A notebook's double tap leaves the menu out, on its setup.
        #expect(taps.tap(at: start + .milliseconds(300), isMenuShown: true) == .closeMenu)
    }

    @Test("Each time the menu comes out, the interval is counted from then")
    func countedFromEachOpening() {
        var taps = NewTaps()
        _ = taps.tap(at: start, isMenuShown: false)
        // Put away by a tap elsewhere, then out again a second later.
        let again = start + .seconds(1)
        #expect(taps.tap(at: again, isMenuShown: false) == .openMenu)
        #expect(taps.tap(at: again + .milliseconds(200), isMenuShown: true) == .doubleTap)
    }

    /// A bar as the system builds one, by size: the label, the views round
    /// it as big as the capsule and its give, and the bar itself.
    @Test("New's piece of the bar is the outermost view no bigger than its capsule, never the bar")
    func barPiece() {
        // The window's place, as a view: with no window over it, the top of
        // the tree is what frames are read in.
        let window = UIView(frame: CGRect(x: 0, y: 0, width: 834, height: 1210))
        let bar = UIView(frame: CGRect(x: 0, y: 32, width: 834, height: 54))
        let capsule = UIView(frame: CGRect(x: 738.5, y: 0, width: 85.5, height: 44))
        let item = UIView(frame: CGRect(x: 4, y: 4, width: 77.5, height: 36))
        let anchor = UIView(frame: CGRect(x: 6, y: 7, width: 65.5, height: 22))
        window.addSubview(bar)
        bar.addSubview(capsule)
        capsule.addSubview(item)
        item.addSubview(anchor)
        #expect(NewBarPiece.holding(anchor) === capsule)

        // A label with nothing round it that fits is its own piece.
        let alone = UIView(frame: CGRect(x: 10, y: 10, width: 40, height: 20))
        bar.addSubview(alone)
        #expect(NewBarPiece.holding(alone) === alone)
    }

    // MARK: The menu, presented for real

    /// A window of its own over the app's, with a capsule standing in for
    /// New's piece of the bar and a label in it to present from.
    @MainActor
    private final class Stage {
        let window: UIWindow
        let root = UIViewController()
        let capsule = UIView(frame: CGRect(x: 700, y: 40, width: 86, height: 44))
        let anchor = UIView(frame: CGRect(x: 10, y: 11, width: 66, height: 22))
        let presenter = NewMenuPresenter()
        var gone = 0
        var putAway = 0

        init() throws {
            let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
            window = UIWindow(windowScene: scene)
            window.frame = scene.effectiveGeometry.coordinateSpace.bounds
            window.windowLevel = .alert + 1
            window.rootViewController = root
            window.makeKeyAndVisible()
            root.view.addSubview(capsule)
            capsule.addSubview(anchor)
            anchor.isUserInteractionEnabled = false
            presenter.anchor = anchor
            presenter.content = AnyView(Color.clear.frame(width: 340, height: 300))
            presenter.gone = { [unowned self] in gone += 1 }
            presenter.putAway = { [unowned self] in putAway += 1 }
        }

        var menu: UIViewController? { root.presentedViewController }

        func tearDown() {
            menu?.dismiss(animated: false)
            window.isHidden = true
        }
    }

    /// Waits for `condition`, three seconds at most: a presentation is
    /// UIKit's to finish, on its own clock.
    private func settle(_ condition: @MainActor () -> Bool) async {
        let deadline = ContinuousClock.now + .seconds(3)
        while !condition(), ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(20))
        }
    }

    @Test("The menu hangs below New, points at it, and leaves it to take the second tap")
    func menuLeavesNewUncovered() async throws {
        let stage = try Stage()
        defer { stage.tearDown() }
        stage.presenter.want(true)
        let menu = try #require(stage.menu)
        await settle { !menu.isBeingPresented }
        let popover = try #require(menu.popoverPresentationController)
        #expect(popover.sourceView === stage.capsule)
        #expect(popover.passthroughViews?.contains { $0 === stage.capsule } == true)
        let capsule = stage.capsule.convert(stage.capsule.bounds, to: nil)
        let shown = menu.view.convert(menu.view.bounds, to: nil)
        #expect(shown.minY >= capsule.maxY)
        // A touch on New finds New, not the menu or the dimming behind it.
        let hit = stage.window.hitTest(CGPoint(x: capsule.midX, y: capsule.midY), with: nil)
        #expect(hit === stage.capsule)
    }

    /// A double tap's second tap comes while the menu is still coming out,
    /// and UIKit would hold the dismissal until the menu had landed.
    @Test("Put away while it is still coming out, the menu leaves sight at once, goes once it lands, and says so once")
    func putAwayWhileComingOut() async throws {
        let stage = try Stage()
        defer { stage.tearDown() }
        stage.presenter.want(true)
        let menu = try #require(stage.menu)
        #expect(menu.isBeingPresented)
        stage.presenter.want(false)
        #expect(stage.menu === menu)
        // Fading while it still comes out, not waiting out its arrival in
        // full sight.
        var fadedComingOut = false
        await settle {
            if menu.isBeingPresented, menu.presentationController?.containerView?.alpha == 0 { fadedComingOut = true }
            return fadedComingOut || !menu.isBeingPresented
        }
        #expect(fadedComingOut)
        await settle { stage.menu == nil && stage.gone > 0 }
        #expect(stage.menu == nil)
        #expect(stage.gone == 1)
        #expect(stage.putAway == 0)
    }

    /// The second tap of a person's double tap comes while the menu is still
    /// coming out, and UIKit may hand it to New, to the menu or to the
    /// presentation round them. Delivering a real touch needs the UI tests,
    /// which cannot land one mid-presentation; this holds what the window
    /// does with one. With the watchers on New and the menu only, there was
    /// nothing on the window to find.
    @Test("Mid-presentation, the window claims a second touch on New or on the menu, and lets anything else through")
    func windowClaimsTheSecondTouchMidPresentation() async throws {
        let stage = try Stage()
        defer { stage.tearDown() }
        var doubleTaps = 0
        stage.presenter.secondTouch = { doubleTaps += 1 }
        let opened = ContinuousClock.now
        _ = stage.presenter.touches.taps.tap(at: opened, isMenuShown: false)
        stage.presenter.want(true)
        let menu = try #require(stage.menu)
        #expect(menu.isBeingPresented)
        let watcher = try #require(stage.window.gestureRecognizers?.compactMap { $0 as? TouchDownWatcher }.first)
        #expect(watcher.mayClaim)
        #expect(watcher.cancelsTouchesInView)
        #expect(!watcher.delaysTouchesBegan)
        let capsule = stage.capsule.convert(stage.capsule.bounds, to: nil)
        let onNew = CGPoint(x: capsule.midX, y: capsule.midY)
        let elsewhere = CGPoint(x: 20, y: stage.window.bounds.maxY - 20)
        // A touch far from New and the menu is not the double tap's.
        #expect(!watcher.touched(opened + .milliseconds(150), elsewhere))
        #expect(watcher.touched(opened + .milliseconds(200), onNew))
        #expect(doubleTaps == 1)
        // A double tap is one: a third touch is a plain tap.
        #expect(!watcher.touched(opened + .milliseconds(250), onNew))
        #expect(doubleTaps == 1)
    }

    @Test("Once the menu is out, a touch on it inside the interval is the double tap, and one later is a tap on the menu")
    func windowClaimsASecondTouchOnTheMenu() async throws {
        let stage = try Stage()
        defer { stage.tearDown() }
        var doubleTaps = 0
        stage.presenter.secondTouch = { doubleTaps += 1 }
        stage.presenter.want(true)
        let menu = try #require(stage.menu)
        await settle { !menu.isBeingPresented }
        let watcher = try #require(stage.window.gestureRecognizers?.compactMap { $0 as? TouchDownWatcher }.first)
        let shown = menu.view.convert(menu.view.bounds, to: nil)
        let onMenu = CGPoint(x: shown.midX, y: shown.midY)
        let opened = ContinuousClock.now
        _ = stage.presenter.touches.taps.tap(at: opened, isMenuShown: false)
        #expect(!watcher.touched(opened + NewTaps.doubleTap + .milliseconds(1), onMenu))
        #expect(doubleTaps == 0)

        var again = NewTaps()
        _ = again.tap(at: opened, isMenuShown: false)
        stage.presenter.touches.taps = again
        #expect(watcher.touched(opened + .milliseconds(200), onMenu))
        #expect(doubleTaps == 1)
    }

    @Test("The window's watcher goes with the menu")
    func windowWatcherLeavesWithTheMenu() async throws {
        let stage = try Stage()
        defer { stage.tearDown() }
        stage.presenter.want(true)
        let menu = try #require(stage.menu)
        await settle { !menu.isBeingPresented }
        #expect(stage.window.gestureRecognizers?.contains { $0 is TouchDownWatcher } == true)
        stage.presenter.want(false)
        await settle { stage.menu == nil && stage.gone > 0 }
        #expect(stage.window.gestureRecognizers?.contains { $0 is TouchDownWatcher } != true)
    }

    @Test("Asked for again while it is going, the menu comes back rather than the tap being lost")
    func askedBackWhileGoing() async throws {
        let stage = try Stage()
        defer { stage.tearDown() }
        stage.presenter.want(true)
        let first = try #require(stage.menu)
        await settle { !first.isBeingPresented }
        stage.presenter.want(false)
        #expect(first.isBeingDismissed)
        stage.presenter.want(true)
        await settle { stage.gone == 1 && stage.menu != nil && stage.menu?.isBeingPresented == false }
        #expect(stage.gone == 1)
        #expect(stage.menu != nil && stage.menu !== first)
    }
}
