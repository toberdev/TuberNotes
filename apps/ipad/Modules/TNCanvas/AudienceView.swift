import TNCore
import TNModel
import UIKit

/// The page someone presents, as those they present to have it
/// (`Docs/Contract.md`, *The other screen has the page and nothing else*): on
/// the other screen, or small on the iPad itself. It draws the page with the
/// page's own renderer, holds no ink, takes no touches and decides nothing.
///
/// A page is shown once its picture is there, so ink under tape is never seen
/// before the tape is, and until then the page before it stays up.
final class AudienceView: UIView {
    private weak var bench: PagedCanvasController?
    /// How many times a second it is drawn at most.
    private let frames: Float

    private struct Shown {
        let page: PageID
        let surface: InkSurfaceView
        /// The page's canvas, which may be built again while its last frame is
        /// still up here.
        weak var source: PageCanvasController?
    }
    private var shown: Shown?
    /// The next page's, until it has drawn.
    private var coming: Shown?
    /// The last ones, under the page that is fading in over them.
    private var going: [Shown] = []
    private var showsWholePage = false

    /// What a screen shows that nothing is on.
    // macaron: one-off a screen with nothing on it is black in every theme
    private static let nothing = UIColor.black

    init(of bench: PagedCanvasController, frames: Float) {
        self.bench = bench
        self.frames = frames
        super.init(frame: .zero)
        backgroundColor = Self.nothing
        clipsToBounds = true
        isUserInteractionEnabled = false
        isAccessibilityElement = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("AudienceView is created in code only") }

    /// The page it shows, or nil while it is black.
    var page: PageID? { shown?.page }

    override func layoutSubviews() {
        super.layoutSubviews()
        for one in [shown, coming].compactMap({ $0 }) where one.surface.frame != bounds {
            one.surface.frame = bounds
            look(one, atOnce: true)
        }
        follow()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        follow()
    }

    /// Shows what the canvas has now: another page, or the same another way.
    func follow() {
        guard let bench, let setup = bench.audienceSetup, !setup.isBlank, window != nil, !bounds.isEmpty else { return goBlank() }
        let turns = showsWholePage != setup.showsWholePage
        showsWholePage = setup.showsWholePage
        guard let canvas = bench.canvas(of: bench.currentPageID), canvas.hasPicture else { return }
        if shown?.source === canvas {
            // Back before the next page had come.
            letGo(\.coming)
        } else if coming?.source !== canvas {
            letGo(\.coming)
            bring(canvas)
        }
        backgroundColor = canvas.geometry.isBoard ? bench.fillShown(of: canvas.pageID).uiColor : Self.nothing
        moved(atOnce: turns && UIAccessibility.isReduceMotionEnabled)
    }

    /// The page moved on the iPad, or what is on it did. On every frame of a
    /// scroll, and never per Pencil sample.
    func moved(atOnce: Bool = false) {
        if let shown { look(shown, atOnce: atOnce) }
        if let coming { look(coming, atOnce: true) }
    }

    private func bring(_ canvas: PageCanvasController) {
        let surface = canvas.openAudience(frames: frames)
        let next = Shown(page: canvas.pageID, surface: surface, source: canvas)
        canvas.hasAudience = true
        coming = next
        surface.frame = bounds
        // Over the last page, and clear until it has drawn.
        addSubview(surface)
        look(next, atOnce: true)
        surface.afterFirstFrame { [weak self, weak surface] in
            guard let self, let surface, coming?.surface === surface else { return }
            let last = shown
            shown = coming
            coming = nil
            guard let last else { return }
            going.append(last)
            surface.alpha = 0
            CanvasMotion.fade(over: Self.turn) { surface.alpha = 1 } completion: { [weak self] _ in
                guard let self, let at = going.firstIndex(where: { $0.surface === last.surface }) else { return }
                end(going.remove(at: at))
            }
        }
    }

    /// One page into the next, on a screen a room is looking at.
    static let turn: TimeInterval = 0.2

    private func look(_ one: Shown, atOnce: Bool) {
        guard let bench, let canvas = one.source, bench.canvas(of: one.page) === canvas, let camera = bench.audienceCamera(of: canvas, in: bounds.size, whole: showsWholePage)
        else { return }
        one.surface.look(from: camera, atOnce: atOnce)
    }

    private func letGo(_ one: ReferenceWritableKeyPath<AudienceView, Shown?>) {
        guard let had = self[keyPath: one] else { return }
        self[keyPath: one] = nil
        end(had)
    }

    private func end(_ one: Shown) {
        one.surface.stop()
        one.surface.removeFromSuperview()
        one.source?.dropAudience()
    }

    /// Black, at once: what may not be seen is not faded out.
    private func goBlank() {
        going.forEach(end)
        going = []
        letGo(\.coming)
        letGo(\.shown)
        backgroundColor = Self.nothing
    }

    #if DEBUG
    /// What it draws now, for a test.
    var surfaceForTesting: InkSurfaceView? { shown?.surface }
    #endif
}
