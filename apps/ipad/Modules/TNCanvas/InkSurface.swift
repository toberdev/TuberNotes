import Foundation
import Metal
import QuartzCore
import TNCore
import TNModel
import UIKit

/// The view a page is drawn in: a `CAMetalLayer` the size of the page's
/// viewport, drawn by `InkRenderer` on a render thread. It takes
/// no touches; Pencil input reaches the engine through `InkInputRecognizer`
/// on the page's scroll view, and fingers pan and zoom that scroll view.
///
/// The page's paper and backdrop are drawn in the same frames as its ink,
/// so a pan or a zoom moves them together: a backdrop in a Core Animation
/// layer and ink in Metal land on the screen a frame apart.
final class InkSurfaceView: UIView {
    override class var layerClass: AnyClass { CAMetalLayer.self }

    let renderer: InkRenderer
    /// Which view of the page this one is.
    let glass: InkGlass
    private lazy var frames = InkFrames(renderer: renderer, glass: glass, rate: rate)
    private let rate: CAFrameRateRange
    /// Its frames start with the first size the view is shown at:
    /// a layer with no size has no drawable to give it.
    private enum Running { case notYet, running, stopped }
    private var running = Running.notYet

    /// How soon the page stops asking for frames while nothing on it changes.
    var rest = InkGlass.Rest.never {
        didSet { if rest != oldValue { renderer.setRest(rest, of: glass) } }
    }

    private var metalLayer: CAMetalLayer {
        guard let metal = layer as? CAMetalLayer else { TNPrecondition.fail("the ink surface's layer is not a CAMetalLayer") }
        return metal
    }

    /// What a surface is of: a page's own, with a renderer of its own, or
    /// another view of the page a renderer draws, until `stop`: the zoom
    /// window's, or an audience's, in as many frames a second as that takes.
    enum Role {
        case page
        case closeUp(InkRenderer)
        case audience(InkRenderer, frames: Float)
    }

    init(_ role: Role = .page) {
        var rate = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
        switch role {
        case .page:
            renderer = InkRenderer()
            glass = renderer.glass
        case .closeUp(let renderer):
            self.renderer = renderer
            glass = renderer.openCloseUp()
        case .audience(let renderer, let frames):
            self.renderer = renderer
            glass = renderer.openAudience()
            rate = CAFrameRateRange(minimum: frames / 2, maximum: frames, preferred: frames)
        }
        self.rate = rate
        super.init(frame: .zero)
        isOpaque = false
        backgroundColor = .clear
        isUserInteractionEnabled = false
        metalLayer.device = self.renderer.device
        metalLayer.pixelFormat = InkRenderer.pixelFormat
        metalLayer.framebufferOnly = true
        metalLayer.isOpaque = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("InkSurfaceView is built in code")
    }

    /// Whether a frame of this surface is on the screen. Before it, the
    /// surface is clear and the slot shows the ground.
    private(set) var hasDrawn = false
    private var whenDrawn: [() -> Void] = []

    /// Runs `action` once this surface's first frame has been drawn: now, if
    /// it has. Main thread only, like everything here but the render thread.
    func afterFirstFrame(_ action: @escaping () -> Void) {
        if hasDrawn { action() } else { whenDrawn.append(action) }
    }

    private func firstFrameDrawn() {
        guard !hasDrawn else { return }
        hasDrawn = true
        let actions = whenDrawn
        whenDrawn.removeAll()
        for action in actions { action() }
    }

    /// Ends its frames. A retired page's surface draws nothing more,
    /// and nor does a zoom window's that has left the page.
    func stop() {
        if running == .running { frames.stop() }
        switch glass.purpose {
        case .page: break
        case .closeUp: renderer.dropCloseUp(glass)
        case .audience: renderer.dropAudience(glass)
        }
        running = .stopped
    }

    /// The page's place in the view: `zoom` screen points per page point,
    /// the page's origin at `offset` from the view's.
    func show(zoom: CGFloat, offset: CGPoint) {
        renderer.setViewport(size: bounds.size, pixels: pixels(at: max(traitCollection.displayScale, 1)), zoom: zoom, offset: offset, in: glass)
        start()
    }

    /// The most pixels an audience's is drawn at along its longer side. Past
    /// it a frame would cost the hand's own more than a room can see.
    static let audiencePixels: CGFloat = 2560

    /// An audience's view of the page, from `camera`.
    func look(from camera: AudienceCamera, atOnce: Bool) {
        guard bounds.width > 0, bounds.height > 0, running != .stopped else { return }
        let scale = min(max(traitCollection.displayScale, 1), Self.audiencePixels / max(bounds.width, bounds.height))
        renderer.look(glass, from: camera, size: bounds.size, pixels: pixels(at: scale), atOnce: atOnce)
        start()
    }

    private func pixels(at scale: CGFloat) -> (width: Int, height: Int) {
        metalLayer.contentsScale = scale
        let pixels = (width: max(1, Int((bounds.width * scale).rounded())), height: max(1, Int((bounds.height * scale).rounded())))
        let drawable = CGSize(width: pixels.width, height: pixels.height)
        if metalLayer.drawableSize != drawable { metalLayer.drawableSize = drawable }
        return pixels
    }

    private func start() {
        if running == .notYet, bounds.width > 0, bounds.height > 0 {
            running = .running
            frames.start(layer: metalLayer) { [weak self] shownAt in
                let wait = max(0, shownAt - CACurrentMediaTime())
                DispatchQueue.main.asyncAfter(deadline: .now() + wait) { @MainActor in self?.firstFrameDrawn() }
            }
        }
    }
}

/// Where frames are drawn: off the main thread, so they never wait behind its
/// touch handling, nor touch handling behind them. Of five ways an ink-latency
/// spike, since removed, measured on an iPad, a `CAMetalDisplayLink` off the
/// main thread was the steadiest, about 19 ms from sample to screen.
///
/// All pages share one, all zoom windows one and all audiences one. A link
/// that wakes late puts its frame off, which QuartzCore notes without its lock,
/// and `dispatch_deferred_display_links` on the main thread counts those,
/// makes room for so many and one at most besides, and then writes down as many
/// as there are by then: one more quits the app (iOS 26.5). Links on threads
/// of their own are all woken by the same refresh, so they are all late at the
/// same moment. On one thread each comes after the last, and the fewer are
/// going the better (`InkGlass.Rest`). A view waits for
/// another of the same page (`InkRenderer.renderIfOwed`), so those are never on
/// the same one.
///
/// It is never ended: it sleeps while no link is on it.
final class InkRenderThread: @unchecked Sendable {
    private static let pages = InkRenderThread("ink render")
    private static let closeUps = InkRenderThread("ink render, zoom window")
    private static let audiences = InkRenderThread("ink render, audience")

    static func of(_ purpose: InkGlass.Purpose) -> InkRenderThread {
        switch purpose {
        case .page: pages
        case .closeUp: closeUps
        case .audience: audiences
        }
    }

    /// Set before `init` returns, and never again.
    private var runLoop: CFRunLoop!

    private init(_ name: String) {
        let isUp = DispatchSemaphore(value: 0)
        let thread = Thread { [self] in
            // A run loop with nothing to wait for comes straight back.
            RunLoop.current.add(NSMachPort(), forMode: .default)
            runLoop = CFRunLoopGetCurrent()
            isUp.signal()
            while true { autoreleasepool { _ = RunLoop.current.run(mode: .default, before: .distantFuture) } }
        }
        thread.name = name
        thread.qualityOfService = .userInteractive
        thread.start()
        isUp.wait()
    }

    /// Runs `work` on the thread, in the order asked for.
    func perform(_ work: @escaping @Sendable () -> Void) {
        CFRunLoopPerformBlock(runLoop, CFRunLoopMode.defaultMode.rawValue, work)
        CFRunLoopWakeUp(runLoop)
    }
}

/// The frames of one view of a page: its display link, on the thread for views
/// of its kind.
final class InkFrames: NSObject, CAMetalDisplayLinkDelegate, @unchecked Sendable {
    private let renderer: InkRenderer
    private let glass: InkGlass
    private let rate: CAFrameRateRange
    private let thread: InkRenderThread
    private let state = NSLock()
    // Guarded by `state`.
    private var stopped = false
    /// Told once, with the media time the first frame is shown at.
    private var onFirstFrame: (@Sendable (CFTimeInterval) -> Void)?
    /// Made and ended on the render thread, which has it until `stop`.
    private var link: CAMetalDisplayLink?

    init(renderer: InkRenderer, glass: InkGlass, rate: CAFrameRateRange) {
        self.renderer = renderer
        self.glass = glass
        self.rate = rate
        thread = .of(glass.purpose)
    }

    func start(layer: CAMetalLayer, onFirstFrame: @escaping @Sendable (CFTimeInterval) -> Void) {
        state.withLock { self.onFirstFrame = onFirstFrame }
        renderer.onRest(of: glass) { [weak self] isResting in self?.rest(isResting) }
        let layerBox = UncheckedBox(layer)
        thread.perform { [self] in
            guard !state.withLock({ stopped }) else { return }
            let link = CAMetalDisplayLink(metalLayer: layerBox.value)
            link.delegate = self
            link.preferredFrameLatency = 1
            link.preferredFrameRateRange = rate
            state.withLock { self.link = link }
            link.add(to: .current, forMode: .default)
        }
    }

    /// Pauses the link or lets it go on. The renderer says so under its lock,
    /// so the last thing said is the one that holds.
    private func rest(_ isResting: Bool) {
        state.withLock { link }?.isPaused = isResting
    }

    /// The link ends at the thread's next turn.
    func stop() {
        state.withLock { stopped = true }
        thread.perform { [self] in
            let link = state.withLock { () -> CAMetalDisplayLink? in
                defer { self.link = nil }
                return self.link
            }
            link?.invalidate()
        }
    }

    /// The first frame is reported with the time it reaches the screen: the
    /// link draws ahead of the refresh that shows the frame. A frame put off is
    /// asked for from the main thread, so this is not always the render one.
    func metalDisplayLink(_ link: CAMetalDisplayLink, needsUpdate update: CAMetalDisplayLink.Update) {
        guard renderer.renderIfOwed(into: update.drawable, for: glass) else { return }
        let first = state.withLock {
            defer { onFirstFrame = nil }
            return onFirstFrame
        }
        first?(update.targetPresentationTimestamp)
    }
}

/// Carries a value the compiler cannot prove Sendable onto the render
/// thread, which is the only thread that uses it from then on.
private final class UncheckedBox<Value>: @unchecked Sendable {
    let value: Value
    init(_ value: Value) { self.value = value }
}

/// Pencil touches, delivered as they arrive: the recognizer hands every
/// event's coalesced and predicted samples to `onTouches` before UIKit's
/// gesture state machine runs, so a sample reaches the engine in the same
/// turn it arrives in.
///
/// It recognizes from the first touch and never cancels touches in its
/// view, so a tap recognized beside it still lands.
final class InkInputRecognizer: UIGestureRecognizer {
    enum Phase { case began, moved, ended, cancelled }

    /// The tracked touch's samples since the last call: every real one,
    /// oldest first, and the predicted ones after them.
    var onTouches: ((Phase, _ real: [UITouch], _ predicted: [UITouch]) -> Void)?
    /// Samples of the tracked touch whose estimated values the Pencil has
    /// now sent: the final force of a sample `onTouches` gave with an
    /// estimate, under its `estimationUpdateIndex`.
    var onEstimatesUpdated: (([UITouch]) -> Void)?

    private var tracked: UITouch?

    override init(target: Any?, action: Selector?) {
        super.init(target: target, action: action)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        guard tracked == nil, let touch = touches.first else {
            // A second touch while one is tracked is a palm or a finger; it
            // is not this recognizer's.
            for touch in touches where touch !== tracked { ignore(touch, for: event) }
            return
        }
        tracked = touch
        for other in touches where other !== touch { ignore(other, for: event) }
        onTouches?(.began, real(touch, event), predicted(touch, event))
        state = .began
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let touch = tracked, touches.contains(touch) else { return }
        onTouches?(.moved, real(touch, event), predicted(touch, event))
        state = .changed
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let touch = tracked, touches.contains(touch) else { return }
        tracked = nil
        onTouches?(.ended, real(touch, event), [])
        state = .ended
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let touch = tracked, touches.contains(touch) else { return }
        tracked = nil
        onTouches?(.cancelled, [], [])
        state = .cancelled
    }

    override func touchesEstimatedPropertiesUpdated(_ touches: Set<UITouch>) {
        guard tracked != nil else { return }
        onEstimatesUpdated?(Array(touches))
    }

    override func reset() {
        super.reset()
        if tracked != nil {
            tracked = nil
            onTouches?(.cancelled, [], [])
        }
    }

    private func real(_ touch: UITouch, _ event: UIEvent) -> [UITouch] {
        let coalesced = event.coalescedTouches(for: touch) ?? []
        return coalesced.isEmpty ? [touch] : coalesced
    }

    private func predicted(_ touch: UITouch, _ event: UIEvent) -> [UITouch] {
        event.predictedTouches(for: touch) ?? []
    }
}
