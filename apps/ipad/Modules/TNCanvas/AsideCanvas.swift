import TNCore
import TNModel
import UIKit

/// Where My notes are written (`Docs/Contract.md`, *My notes are beside the
/// page and never on it*): a narrow sheet of paper as wide as the view, that
/// grows with what is on it. The Pencil writes and a finger scrolls, as on a
/// page, and like a page's canvas it holds the ink while a hand is on it and
/// reports all of it at each lift.
final class AsideCanvas: UIView, UIScrollViewDelegate, UIGestureRecognizerDelegate {
    /// How wide the paper is, in its own points, whatever the view: what is
    /// written in a wide window is all there in a narrow one.
    static let width: CGFloat = 720
    /// Blank paper kept under the last line.
    static let room: CGFloat = 120
    static let longest: CGFloat = 20_000

    private unowned let reporter: any CanvasReporting
    private(set) var tool: CanvasTool?
    private var theme: Theme
    /// The page the ink is beside; nil until it is known, and nothing is
    /// written meanwhile.
    private(set) var page: PageID?
    private(set) var ink = Ink()

    private let surface = PageCanvasController.view()
    private let scrollView = UIScrollView()
    /// What touches are measured in, a view point for each of the paper's
    /// times `zoom`.
    private let paper = UIView()
    private let input = InkInputRecognizer(target: nil, action: nil)
    private let hover = UIHoverGestureRecognizer()

    private enum Use {
        case pen
        case erase(EraseUse)
    }
    private var use: Use?
    private var closingTap = ClosingTap()
    private var zoom: CGFloat { max(bounds.width / Self.width, 0.01) }
    private var height: CGFloat = 0

    init(reporter: any CanvasReporting, tool: CanvasTool?, theme: Theme) {
        self.reporter = reporter
        self.tool = tool
        self.theme = theme
        super.init(frame: .zero)
        clipsToBounds = true
        addSubview(surface)
        scrollView.contentInsetAdjustmentBehavior = .never
        scrollView.backgroundColor = .clear
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.alwaysBounceVertical = true
        scrollView.delegate = self
        addSubview(scrollView)
        paper.backgroundColor = .clear
        scrollView.addSubview(paper)

        let pencil = NSNumber(value: UITouch.TouchType.pencil.rawValue)
        #if targetEnvironment(simulator)
        // As on a page, where there is no Pencil to write with.
        input.allowedTouchTypes = [pencil, NSNumber(value: UITouch.TouchType.direct.rawValue)]
        scrollView.panGestureRecognizer.minimumNumberOfTouches = 2
        #else
        input.allowedTouchTypes = [pencil]
        #endif
        scrollView.panGestureRecognizer.allowedTouchTypes = CanvasTouches.navigating(isReading: false)
        hover.allowedTouchTypes = [pencil]
        input.delegate = self
        input.onTouches = { [weak self] phase, real, predicted in
            guard let self else { return }
            took(phase, real.map(sample), predicted: predicted.map(sample))
        }
        input.onEstimatesUpdated = { [weak self] touches in
            guard let self, case .pen = use else { return }
            let updates = PageCanvasController.forces(of: touches)
            if !updates.isEmpty { surface.renderer.updateForces(updates) }
        }
        hover.addTarget(self, action: #selector(hovered(_:)))
        paper.addGestureRecognizer(input)
        paper.addGestureRecognizer(hover)

        isAccessibilityElement = true
        accessibilityLabel = "My notes"
        accessibilityTraits = .allowsDirectInteraction
        paint()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("AsideCanvas is created in code only") }

    // MARK: Told

    /// The ink beside `page`, or nil while it is not known. A stroke still
    /// being drawn beside another page lands there first.
    func install(_ ink: Ink?, beside page: PageID) {
        if page != self.page || ink == nil { finish() }
        let turns = page != self.page
        self.page = ink == nil ? nil : page
        self.ink = ink ?? Ink()
        // An eraser at work was at the ink there was.
        if case .erase = use { use = nil }
        surface.renderer.setInk(self.ink)
        input.isEnabled = canWrite
        grow()
        if turns { scrollView.contentOffset = .zero }
    }

    func apply(_ tool: CanvasTool?, theme: Theme) {
        if tool != self.tool {
            finish()
            self.tool = tool
            input.isEnabled = canWrite
            surface.renderer.setHover(nil)
        }
        if theme != self.theme {
            self.theme = theme
            paint()
        }
    }

    private var canWrite: Bool { page != nil && tool?.marks == true }

    private func paint() {
        surface.renderer.setAppearance(appearance)
        surface.renderer.setInk(ink)
        backgroundColor = theme.seatRow.uiColor
        layPaper()
    }

    private var appearance: PageAppearance { theme.invertsMix ? .dark : .light }

    private func layPaper() {
        surface.renderer.setPage(
            CGRect(x: 0, y: 0, width: Self.width, height: max(height, 1)), paper: PageCanvasController.premultiplied(theme.seatRow.uiColor),
            outline: .zero, radius: 0, lineWidth: 0
        )
    }

    /// The app is closing the notebook: what is being written lands, and
    /// nothing is drawn again.
    func stop() {
        finish()
        page = nil
        input.isEnabled = false
        surface.stop()
    }

    // MARK: Laid out

    override func layoutSubviews() {
        super.layoutSubviews()
        guard surface.frame != bounds, !bounds.isEmpty else { return }
        surface.frame = bounds
        scrollView.frame = bounds
        grow()
    }

    /// The paper under all that is on it, and at least as long as the view.
    private func grow() {
        guard !bounds.isEmpty else { return }
        let written = ink.isEmpty ? 0 : ink.bounds.maxY + Self.room
        height = max(bounds.height / zoom, min(written, Self.longest))
        let size = CGSize(width: bounds.width, height: height * zoom)
        paper.frame = CGRect(origin: .zero, size: size)
        scrollView.contentSize = size
        layPaper()
        show()
    }

    private func show() {
        guard !bounds.isEmpty else { return }
        surface.show(zoom: zoom, offset: CGPoint(x: -scrollView.contentOffset.x, y: -scrollView.contentOffset.y))
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) { show() }

    // MARK: Written in

    private func sample(_ touch: UITouch) -> PenSample {
        let at = touch.preciseLocation(in: paper)
        return PageCanvasController.sample(touch, at: CGPoint(x: at.x / zoom, y: at.y / zoom), in: paper)
    }

    /// One event's samples, or a test's.
    func took(_ phase: InkInputRecognizer.Phase, _ real: [PenSample], predicted: [PenSample] = []) {
        switch phase {
        case .began: begin(real, predicted: predicted)
        case .moved: go(real, predicted: predicted)
        case .ended:
            if use != nil, closingTap.ended(real, zoom: zoom) { return cancel() }
            go(real, predicted: [])
            finish()
        case .cancelled: cancel()
        }
    }

    private func begin(_ real: [PenSample], predicted: [PenSample]) {
        guard canWrite, use == nil, let first = real.first else { return }
        closingTap.began(at: first, in: window)
        surface.renderer.setHover(nil)
        // The hand resting beside the Pencil is no finger scrolling.
        scrollView.isScrollEnabled = false
        switch tool {
        case .pen(let pen, _, _):
            use = .pen
            surface.renderer.begin(LiveStroke(pen: pen))
            go(real, predicted: predicted)
        case .eraser(let eraser):
            use = .erase(EraseUse(eraser, at: CGPoint(x: Double(first.x), y: Double(first.y)), ink: ink, covers: [], zoom: Double(zoom)))
            go(real, predicted: [])
        case nil, .bucket, .lasso, .text, .tape, .laser:
            scrollView.isScrollEnabled = true
        }
    }

    private func go(_ real: [PenSample], predicted: [PenSample]) {
        closingTap.stillCloses(real, zoom: zoom)
        switch use {
        case .pen:
            surface.renderer.add(real)
            surface.renderer.predict(predicted)
        case .erase(var erase):
            erase.changedThisMove = false
            for sample in real {
                erase.move(to: CGPoint(x: Double(sample.x), y: Double(sample.y)), ink: &ink, minimumStep: 1 / Double(zoom))
            }
            if erase.changedThisMove { surface.renderer.setInk(ink) }
            use = .erase(erase)
        case nil: break
        }
    }

    /// The Pencil lifted, or what is under it is about to go: what it did
    /// stays.
    private func finish() {
        guard let open = use, let page else { return }
        use = nil
        scrollView.isScrollEnabled = true
        switch open {
        case .pen:
            let created = Date(timeIntervalSince1970: Double(PageStack.time(above: ink, [])) / 1000)
            guard let stroke = surface.renderer.finish(id: StrokeID(), created: created) else { return }
            ink.strokes.append(stroke)
        case .erase(var erase):
            erase.end(&ink)
            guard erase.changed else { return }
            ink.strokes.removeAll { !$0.isVisible }
        }
        surface.renderer.setInk(ink)
        grow()
        reporter.asideChanged(beside: page, ink)
    }

    private func cancel() {
        guard let open = use else { return }
        use = nil
        scrollView.isScrollEnabled = true
        switch open {
        case .pen: surface.renderer.cancel()
        case .erase(let erase):
            ink = erase.before
            surface.renderer.setInk(ink)
        }
    }

    var isStrokeInFlight: Bool { use != nil }

    @objc private func hovered(_ hover: UIHoverGestureRecognizer) {
        guard hover.state == .began || hover.state == .changed, canWrite, use == nil else { return surface.renderer.setHover(nil) }
        let at = hover.location(in: paper), centre = SIMD2(Float(at.x / zoom), Float(at.y / zoom))
        let opacity = Float(0.75 - 0.45 * min(1, max(0, hover.zOffset)))
        switch tool {
        case .pen(let pen, _, _):
            var color = appearance.draws(pen).premultiplied
            color = SIMD4(color.x, color.y, color.z, 1) * opacity
            surface.renderer.setHover(InkRenderer.Spot(centre: centre, radius: Float(max(pen.widthPoints / 2, 1 / Double(zoom))), color: color))
        case .eraser(let eraser):
            surface.renderer.setHover(PageCanvasController.eraserOutline(radius: eraser.reach(atZoom: Double(zoom)), at: centre, opacity: opacity, zoom: zoom))
        case nil, .bucket, .lasso, .text, .tape, .laser: surface.renderer.setHover(nil)
        }
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
}
