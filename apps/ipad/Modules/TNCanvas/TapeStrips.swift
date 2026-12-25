import CoreGraphics
import TNCore
import TNModel
import UIKit

/// Tape while it moves: the strip under the Pencil until the page has it, and
/// one coming off what it hides or going back on. At rest a strip is in the
/// page's picture like any layer, so nothing here outlives its motion.
@MainActor
final class TapeStrips {
    /// One strip in page space, solid, as the page's picture has it.
    private final class Strip: UIView {
        private var whole = CGSize.zero

        init(_ color: RGBA8) {
            super.init(frame: .zero)
            isUserInteractionEnabled = false
            backgroundColor = color.uiColor
            layer.cornerCurve = .circular
            layer.cornerRadius = TapeLook.radius
            // It rolls up toward its far end.
            layer.anchorPoint = CGPoint(x: 1, y: 0)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("Strip is created in code only") }

        func place(_ placement: PageSpaceTransform) {
            let size = placement.unitExtents
            guard size.width > 0, size.height > 0 else { return }
            whole = CGSize(width: size.width, height: size.height)
            bounds.size = whole
            layer.cornerRadius = min(TapeLook.radius, size.width / 2, size.height / 2)
            layer.setAffineTransform(CGAffineTransform(
                a: placement.a / size.width, b: placement.b / size.width, c: placement.c / size.height, d: placement.d / size.height, tx: 0, ty: 0
            ))
            let far = placement.apply(x: 1, y: 0)
            layer.position = CGPoint(x: far.x, y: far.y)
        }

        /// How much of it is down, from none to all.
        func roll(_ share: CGFloat) { bounds.size = CGSize(width: whole.width * share, height: whole.height) }
    }

    private struct Going {
        let strip: Strip
        let isLifted: Bool
        /// Whether the page's picture has it as it is going to be.
        var isAnswered = false
        var isMoving = false
    }

    private let page: UIView
    /// The strip under the Pencil: on the page, and in the zoom window too
    /// when it is laid there.
    private var drawn: [Strip] = []
    /// Laid, and not in the page's picture yet.
    private var laid: [(placement: PageSpaceTransform, strips: [Strip])] = []
    private var motions: [LayerID: Going] = [:]

    init(on page: UIView) { self.page = page }

    // MARK: Laying one

    func draw(_ color: RGBA8, over rect: PageRect, and other: UIView? = nil) {
        if drawn.isEmpty { drawn = [page, other].compactMap { $0.map { add(color, to: $0) } } }
        UIView.performWithoutAnimation { for strip in drawn { strip.place(.unitSquare(to: rect)) } }
    }

    func dropDrawn() {
        for strip in drawn { strip.removeFromSuperview() }
        drawn = []
    }

    /// The Pencil lifted: the strip stays as it is until the page has it.
    func lay(over rect: PageRect) {
        guard !drawn.isEmpty else { return }
        laid.append((.unitSquare(to: rect), drawn))
        drawn = []
    }

    // MARK: Lifting

    /// Where a strip is going, while it is on its way there.
    func isLifting(_ layer: LayerID) -> Bool? { motions[layer]?.isLifted }

    /// `layer` comes off, or goes back on. One coming off waits for the
    /// picture that shows what was under it, which is a moment; one going
    /// back on covers it at once.
    func move(_ layer: Layer, isLifted: Bool) {
        guard let tape = layer.tape else { return }
        let under = motions[layer.id]
        let strip = under?.strip ?? add(tape.color, to: page)
        if under == nil {
            UIView.performWithoutAnimation {
                strip.place(layer.placement)
                if !isLifted { reduce ? (strip.alpha = 0) : strip.roll(0) }
            }
        }
        motions[layer.id] = Going(strip: strip, isLifted: isLifted)
        if !isLifted { run(layer.id) }
    }

    /// The page's picture has `layers`: what was laid is in it, and what waited
    /// to come off goes.
    func pictureArrived(_ layers: [Layer]) {
        laid.removeAll { wanted in
            guard layers.contains(where: { $0.tape != nil && $0.placement == wanted.placement }) else { return false }
            wanted.strips.forEach(retire)
            return true
        }
        for (id, motion) in motions {
            guard let tape = layers.first(where: { $0.id == id })?.tape else {
                motion.strip.removeFromSuperview()
                motions[id] = nil
                continue
            }
            guard tape.isLifted == motion.isLifted else { continue }
            motions[id]?.isAnswered = true
            if motion.isLifted, !motion.isMoving { run(id) }
            settle(id)
        }
    }

    /// The page would not take the strip laid last.
    func refuseLaid() { laid.popLast()?.strips.forEach { $0.removeFromSuperview() } }

    func removeAll() {
        dropDrawn()
        for strip in laid.flatMap(\.strips) { strip.removeFromSuperview() }
        laid = []
        for motion in motions.values { motion.strip.removeFromSuperview() }
        motions = [:]
    }

    private var reduce: Bool { UIAccessibility.isReduceMotionEnabled }

    private func run(_ layer: LayerID) {
        guard let motion = motions[layer] else { return }
        motions[layer]?.isMoving = true
        let strip = motion.strip, isLifted = motion.isLifted
        let change = { [reduce] in
            if reduce { strip.alpha = isLifted ? 0 : 1 } else { strip.roll(isLifted ? 0 : 1) }
        }
        let done: (Bool) -> Void = { [weak self] _ in
            guard let self, motions[layer]?.strip === strip, motions[layer]?.isLifted == isLifted else { return }
            motions[layer]?.isMoving = false
            settle(layer)
        }
        if reduce {
            CanvasMotion.fade(over: Motion.fadeIn, change, completion: done)
        } else {
            CanvasMotion.animate(on: Motion.leave, change, completion: done)
        }
    }

    /// Gone once it has come to rest and the picture has it.
    private func settle(_ layer: LayerID) {
        guard let motion = motions[layer], motion.isAnswered, !motion.isMoving else { return }
        motions[layer] = nil
        if motion.isLifted { motion.strip.removeFromSuperview() } else { retire(motion.strip) }
    }

    /// Off the page over the same strip in its picture, which the surface
    /// draws a frame after it is told.
    private func retire(_ strip: Strip) {
        CanvasMotion.fade(over: Motion.fadeOut, { strip.alpha = 0 }) { _ in strip.removeFromSuperview() }
    }

    private func add(_ color: RGBA8, to view: UIView) -> Strip {
        let strip = Strip(color)
        view.insertSubview(strip, at: 0)
        return strip
    }
}

/// Tape under the Pencil: a tap on what is there until it has gone far enough
/// to be a strip, and a strip from then on, however far back it comes.
struct TapeUse {
    let color: RGBA8
    let start: CGPoint
    let strip: TapeStrip
    /// The strip it came down on.
    let over: LayerID?
    /// What it covers, once it is a strip.
    private(set) var rect: PageRect?

    init(color: RGBA8, start: CGPoint, strip: TapeStrip, over: LayerID?) {
        self.color = color
        self.start = start
        self.strip = strip
        self.over = over
    }

    mutating func move(to point: CGPoint, zoom: Double) {
        // A nib slips on the glass as it taps, so on a strip it goes further.
        let slip = over == nil ? TapeStrip.shortest : 2 * TapeStrip.shortest
        guard rect != nil || hypot(point.x - start.x, point.y - start.y) * zoom >= slip else { return }
        rect = strip.rect(from: start, to: point)
    }
}
