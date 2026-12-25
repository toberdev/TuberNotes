import TNCore
import TNModel
import UIKit

/// A sticky note while it folds up into its strip, or opens out of it: its
/// paper alone, over the page. The ink and the words on it are the page's, so
/// they are there once the paper has come to rest. At rest a note is in the
/// page's picture like any layer, and nothing here outlives its motion.
@MainActor
final class NoteFolds {
    /// Where the paper is, one way or the other.
    private struct Shape {
        let size: CGSize
        let middle: CGPoint
        let turn: CGFloat
        let scale: Double
        let color: RGBA8
        let isFolded: Bool

        init(_ layer: Layer, _ note: StickyNote, isFolded: Bool, on page: PageAppearance) {
            let placement = (layer.with(note.with(isFolded: isFolded, tucked: Ink()))).placement, extents = placement.unitExtents
            size = CGSize(width: extents.width, height: extents.height)
            let middle = placement.apply(x: 0.5, y: 0.5)
            self.middle = CGPoint(x: middle.x, y: middle.y)
            turn = CGFloat(atan2(placement.b, placement.a))
            scale = layer.paperScale
            color = isFolded ? StickyLook.folded(note.color, on: page) : StickyLook.paper(note.color, on: page)
            self.isFolded = isFolded
        }

        @MainActor func place(_ view: UIView) {
            view.bounds.size = size
            view.center = middle
            view.transform = CGAffineTransform(rotationAngle: turn)
            view.backgroundColor = color.uiColor
            let round = isFolded ? StickyLook.foldedRadius : StickyLook.radius, curl = isFolded ? StickyLook.foldedRadius : StickyLook.curl
            view.cornerConfiguration = .corners(
                topLeftRadius: .fixed(round * scale), topRightRadius: .fixed(round * scale),
                bottomLeftRadius: .fixed(round * scale), bottomRightRadius: .fixed(curl * scale)
            )
        }
    }

    private struct Going {
        let paper: UIView
        let end: Shape
        /// What the page is told once the paper is open; it is told before one
        /// folds.
        var tell: (() -> Void)?
        /// Whether the page's picture has the note as it is going to be.
        var isAnswered = false
        var hasBegun = false
        var isMoving = false
    }

    private let page: UIView
    private var motions: [LayerID: Going] = [:]
    /// At rest, and fading off the same note in the page's picture.
    private var leaving: [UIView] = []

    init(on page: UIView) { self.page = page }

    /// Which way a note on its way is going.
    func isFolding(_ layer: LayerID) -> Bool? { motions[layer]?.end.isFolded }

    /// `layer` opens out of its strip, and then the page is told, which has
    /// what is on it.
    func open(_ layer: Layer, on appearance: PageAppearance, then tell: @escaping () -> Void) {
        guard let note = layer.sticky, motions[layer.id] == nil else { return }
        let paper = add(Shape(layer, note, isFolded: true, on: appearance))
        let end = Shape(layer, note, isFolded: false, on: appearance)
        if reduce {
            UIView.performWithoutAnimation {
                end.place(paper)
                paper.alpha = 0
            }
        }
        motions[layer.id] = Going(paper: paper, end: end, tell: tell)
        run(layer.id)
    }

    /// `layer` folds up once the page's picture has the strip that is under
    /// it, which is a moment.
    func fold(_ layer: Layer, on appearance: PageAppearance) {
        guard let note = layer.sticky, motions[layer.id] == nil else { return }
        let paper = add(Shape(layer, note, isFolded: false, on: appearance))
        motions[layer.id] = Going(paper: paper, end: Shape(layer, note, isFolded: true, on: appearance))
    }

    /// The page's picture has `layers`.
    func pictureArrived(_ layers: [Layer]) {
        for (id, motion) in motions {
            guard let note = layers.first(where: { $0.id == id })?.sticky else {
                motion.paper.removeFromSuperview()
                motions[id] = nil
                continue
            }
            guard note.isFolded == motion.end.isFolded else { continue }
            motions[id]?.isAnswered = true
            if !motion.hasBegun { run(id) }
            settle(id)
        }
    }

    /// Something else is about to happen to the page: what it has not been
    /// told yet it is told now, and nothing is left over it.
    func finish() {
        let left = motions
        drop()
        for motion in left.values { motion.tell?() }
    }

    /// The page is going. A note it had not been told was open stays folded:
    /// told now, the notebook would have ink on the page that this canvas's
    /// last report of it is without.
    func drop() {
        for paper in motions.values.map(\.paper) + leaving { paper.removeFromSuperview() }
        motions = [:]
        leaving = []
    }

    private var reduce: Bool { UIAccessibility.isReduceMotionEnabled }

    private func run(_ layer: LayerID) {
        guard let motion = motions[layer] else { return }
        motions[layer]?.hasBegun = true
        motions[layer]?.isMoving = true
        let paper = motion.paper, end = motion.end
        let done: @MainActor @Sendable () -> Void = { [weak self] in
            guard let self, motions[layer]?.paper === paper else { return }
            motions[layer]?.isMoving = false
            let tell = motions[layer]?.tell
            motions[layer]?.tell = nil
            tell?()
            settle(layer)
        }
        if reduce {
            CanvasMotion.fade(over: Motion.fadeIn) { if !end.isFolded { paper.alpha = 1 } }
        } else {
            CanvasMotion.animate(on: Motion.leave) { end.place(paper) }
        }
        // When it looks to be at rest. UIKit says so once the spring's last
        // hundredth is spent, a tenth of a second later.
        Self.after(reduce ? Motion.fadeIn : Motion.leave.duration, done)
    }

    /// Off the page over the same note in its picture. An open one's has only
    /// just come, and the surface shows it a frame or two after: a fade begun
    /// before that would show the strip under the paper.
    private func settle(_ layer: LayerID) {
        guard let motion = motions[layer], motion.isAnswered, !motion.isMoving else { return }
        motions[layer] = nil
        let paper = motion.paper
        leaving.append(paper)
        let fade: @MainActor @Sendable () -> Void = { [weak self] in
            CanvasMotion.fade(over: Motion.fadeOut, { paper.alpha = 0 }) { _ in
                paper.removeFromSuperview()
                self?.leaving.removeAll { $0 === paper }
            }
        }
        if motion.end.isFolded { fade() } else { Self.after(Motion.shown, fade) }
    }

    private static func after(_ duration: TimeInterval, _ act: @escaping @MainActor @Sendable () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + duration) { @MainActor in act() }
    }

    private func add(_ shape: Shape) -> UIView {
        let paper = UIView()
        paper.isUserInteractionEnabled = false
        UIView.performWithoutAnimation { shape.place(paper) }
        page.insertSubview(paper, at: 0)
        return paper
    }
}
