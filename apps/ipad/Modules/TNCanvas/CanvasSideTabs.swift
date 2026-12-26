import TNCore
import TNModel
import UIKit

/// What stands at the page's edge: the notebook's side tabs, and at their foot
/// the tags of the page being read. The views of them under the pages, and the
/// touches that are theirs (`Docs/Contract.md`, *Side tabs lie
/// under the page's edge*). There is one only while the notebook has a
/// side tab or a tagged page.
///
/// Where they stand is read when the pages are laid out and never as they
/// move: a page on its way lies over them.
@MainActor
final class CanvasSideTabs: NSObject {
    private unowned let bench: PagedCanvasController
    let view: SideTabsView
    let tags: PageTagsView
    private let tap = UITapGestureRecognizer()
    private let hold = UILongPressGestureRecognizer()
    private let pan = UIPanGestureRecognizer()
    /// Where the column was as a finger took it.
    private var pannedFrom: CGFloat = 0

    init(over bench: PagedCanvasController, theme: Theme) {
        self.bench = bench
        view = SideTabsView(theme: theme)
        tags = PageTagsView(theme: theme)
        super.init()
        for recognizer in [tap, hold, pan] as [UIGestureRecognizer] {
            recognizer.delegate = self
            recognizer.cancelsTouchesInView = false
            bench.view.addGestureRecognizer(recognizer)
        }
        tap.addTarget(self, action: #selector(tapped))
        hold.addTarget(self, action: #selector(held))
        pan.addTarget(self, action: #selector(panned))
        pan.maximumNumberOfTouches = 1
        pan.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        // UIKit can hold a view past what it stood for, and tell it of a
        // change as it leaves its window.
        view.touched = { [weak self] tab, isHeld in self?.report(tab, isHeld: isHeld) }
        tags.touched = { [weak self] tag in self?.report(tag: tag) }
        view.onTextSize = { [weak self] in self?.place(follows: false) }
    }

    func putAway() {
        for recognizer in [tap, hold, pan] as [UIGestureRecognizer] { bench.view.removeGestureRecognizer(recognizer) }
        view.removeFromSuperview()
        tags.removeFromSuperview()
    }

    /// The tabs where the pages are laid out to rest.
    func place(follows: Bool) {
        guard let room = bench.sideTabRoom, let page = bench.sideTabPage else { return }
        tags.show(bench.tagsShown, of: bench.sideTabPageID)
        for view in [view, tags] as [UIView] {
            // A frame says nothing to a view turned or slid.
            view.bounds.size = bench.view.bounds.size
            view.center = CGPoint(x: bench.view.bounds.midX, y: bench.view.bounds.midY)
            // Over the pages only where they run on sideways, and then not
            // over one a person has zoomed into.
            if room.isOver { bench.view.insertSubview(view, aboveSubview: bench.scrollView) } else { bench.view.insertSubview(view, belowSubview: bench.scrollView) }
            view.alpha = room.isOver && !bench.isStripAtFit ? 0 : 1
        }
        let left = tags.place(in: room, besideTabs: !view.sections.isEmpty)
        let current = view.sections.lastIndex { $0.first <= page }
        view.place(in: left, current: current, follows: follows)
    }

    /// The strip was pinched past its fit, or back to it.
    func stripZoomed() {
        let alpha: CGFloat = bench.sideTabRoom?.isOver == true && !bench.isStripAtFit ? 0 : 1
        guard view.alpha != alpha else { return }
        CanvasMotion.fade(over: Motion.leave.duration) {
            self.view.alpha = alpha
            self.tags.alpha = alpha
        }
    }

    /// A touch that is a tab's and nothing else's: the Pencil's only on the tab
    /// itself, off the page.
    func takes(_ touch: UITouch) -> Bool { item(under: touch) != nil }

    /// What stands at the edge: a side tab, or a tag's label and where it is.
    enum Item: Equatable {
        case tab(SideTabID)
        case tag(TagID?, CGRect)
    }

    private func item(under touch: UITouch) -> Item? {
        let point = touch.location(in: bench.view)
        if touch.type == .pencil {
            // Over a page, the page is what the Pencil is on.
            if bench.sideTabRoom?.isOver == true { return nil }
            return item(at: point, byFinger: false)
        }
        if touch.type == .direct, touch.majorRadius > TwoFingerTap.fingertip || bench.isPencilNear(bench.currentPageID) { return nil }
        guard !bench.rulerTakes(touch), !bench.isOnControl(touch) else { return nil }
        return item(at: point, byFinger: touch.type == .direct)
    }

    /// The side tab at `point` of the canvas, unless something is over it.
    func tab(at point: CGPoint, byFinger: Bool) -> SideTabID? {
        if case .tab(let tab) = item(at: point, byFinger: byFinger) { tab } else { nil }
    }

    func item(at point: CGPoint, byFinger: Bool) -> Item? {
        guard view.alpha > 0.5 else { return nil }
        let found: (item: Item, seen: CGRect)
        if let tab = view.tab(at: point, byFinger: byFinger), let seen = view.seen(tab) {
            found = (.tab(tab), seen)
        } else if let label = tags.label(at: point, byFinger: byFinger) {
            found = (.tag(label.tag, label.frame), label.frame)
        } else {
            return nil
        }
        guard !bench.canvases.values.contains(where: { !$0.view.isHidden && $0.selectionTakes(bench.view.convert(point, to: $0.view), within: .finger) }) else { return nil }
        guard bench.sideTabRoom?.isOver == false else { return found.item }
        return bench.isCovered(found.seen) ? nil : found.item
    }

    private func report(tag: TagID?) {
        guard let frame = tags.frame(of: tag) else { return }
        bench.tagTouched(tag, at: frame)
    }

    private func report(_ tab: SideTabID, isHeld: Bool) {
        guard let seen = view.seen(tab) else { return }
        bench.sideTabTouched(tab, at: seen, isHeld: isHeld)
    }

    @objc private func tapped() {
        switch item(at: tap.location(in: bench.view), byFinger: true) {
        case .tab(let tab): report(tab, isHeld: false)
        case .tag(let tag, _): report(tag: tag)
        case nil: break
        }
    }

    @objc private func held() {
        guard hold.state == .began else { return }
        switch item(at: hold.location(in: bench.view), byFinger: true) {
        case .tab(let tab): report(tab, isHeld: true)
        case .tag(let tag, _): report(tag: tag)
        case nil: break
        }
    }

    @objc private func panned() {
        switch pan.state {
        case .began: pannedFrom = view.offset
        case .changed: view.scroll(to: pannedFrom - pan.translation(in: view).y)
        case .ended:
            let to = view.offset - pan.velocity(in: view).y * 0.18
            CanvasMotion.animate(on: Motion.settle) { self.view.scroll(to: to) }
        default: break
        }
    }
}

extension CanvasSideTabs: UIGestureRecognizerDelegate {
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard let item = item(under: touch) else { return false }
        guard gestureRecognizer === pan else { return true }
        // Only the side tabs scroll, and only when there are more than fit.
        if case .tab = item { return (view.shown?.overflow ?? 0) > 0 }
        return false
    }

    /// The pages scroll under a finger that starts on a tab, but not while it
    /// is the column that scrolls.
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
        gestureRecognizer === pan && other.view is UIScrollView
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { false }
}
