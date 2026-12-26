import CoreGraphics
import Foundation
import Metal
import QuartzCore
import Synchronization
import TNCore
import TNModel

/// Everything one page's frames need: the page's backdrop, its kept ink as
/// curve points on the GPU, the stroke under the Pencil, and the Metal
/// objects that draw them.
///
/// The main thread changes it; frames are drawn on the canvas's render
/// thread (`InkRenderThread`), so one lock guards every mutable field. The
/// lock is held for microseconds: a call into the engine, a buffer copy, or
/// encoding one frame. Nothing here blocks on the GPU.
///
/// A frame is the page, its fills, its highlights at the highlighter's
/// opacity, the other pens over them, and the live stroke. The kept ink is
/// drawn once into view-sized layers (highlights and pens, and fills on a
/// page that has any) whenever the ink or the view's zoom and scroll change,
/// and every frame lays those under the live stroke, so a frame of drawing
/// costs the live stroke only.
///
/// Where layers are raised above some of the ink (`PageStack`), those
/// layers hold the ink above every one of them, and all beneath it, the page
/// too, is drawn once into another and laid down as one. A page with no
/// raised layer has none such.
///
/// On a page in plies, those over the one written on are drawn once into
/// another, which every frame lays over the live stroke, with the page itself
/// at the part of it that a written one that is seen through lets show.
///
/// A page is looked at through a `InkGlass`, and through a second while the
/// zoom window is up: the ink, the pictures and the live stroke are the
/// page's, once, and what is drawn at a view's size and place is the glass's.
/// While someone presents there are more, for the screen they present on and
/// its small picture beside the page: those show the page and nothing of the
/// hand's, and their frames give way to the other two.
final class InkRenderer: @unchecked Sendable {
    static let pixelFormat = MTLPixelFormat.bgra8Unorm
    private static let sampleCount = 4

    let device: any MTLDevice
    private let queue: any MTLCommandQueue
    private let pipelines: Pipelines
    private let lock = NSCondition()

    /// The page's own view.
    let glass = InkGlass(.page)

    // Guarded by `lock`.
    /// The zoom window's, while it shows this page.
    private var closeUpGlass: InkGlass?
    /// The ones an audience has.
    private var audience: [InkGlass] = []
    /// The one a frame is being drawn for.
    private var current: InkGlass
    /// The one the live stroke is drawn in, whose frames go first.
    private var writtenIn: InkGlass?
    private var page = PageUniform.blank
    /// How far apart a board's marks are and where one is, in its own points;
    /// nil for a page and for a blank board.
    private var marks: (spacing: Double, origin: CGPoint)?
    private var backdrop: (any MTLTexture)?
    /// The picture `backdrop` was made from, so the same one handed in with
    /// a new detail is not made into a texture again.
    private var backdropImage: CGImage?
    /// The composite again over part of the page, at the screen's pixels,
    /// drawn over `backdrop` where it reaches (`PageUniform.detail`), and
    /// over the part the zoom window shows, at its pixels.
    private var detail: Sharper?
    private var closeUp: Sharper?
    private var moving: [MovingPicture] = []
    /// The layers above any of the ink, lowest first: `kept.lower` has the
    /// ink beneath each.
    private var sheets: [Sheet] = []
    /// The plies over the one written on, and how solid that one is.
    private var over: Sheet?
    private var solidity: Float = 1
    private var isCovered: Bool { over != nil || solidity < 1 }
    private var kept = KeptInk()
    private var landings: [FillLanding] = []
    /// What a landing is timed by. A test sets its own.
    private var clock: @Sendable () -> Double = { CACurrentMediaTime() }
    private var live: Live?
    /// The live stroke has been finished and is kept on screen as drawn
    /// until `setInk` brings it in with the page, so no frame between the
    /// two shows the page without it.
    private var liveFinished = false
    private var hover: Spot?
    /// The laser, while it shows, and its color.
    private var laser = LaserTrail()
    private var laserColor = SIMD4<Float>(1, 0, 0, 1)
    /// Words being typed on the page, as a picture of them: the page's own
    /// picture leaves them to the text box, which no audience has.
    private var typed: (texture: any MTLTexture, corners: [SIMD4<Float>])?
    /// Each kept stroke's curve points, by the stroke: a stroke is
    /// immutable, so its points are built once. Main thread only, like
    /// `setInk`.
    private var curves: [ObjectIdentifier: (stroke: InkStroke, curve: StrokeCurve)] = [:]
    /// The page's appearance, which every curve point's colour and the live
    /// stroke's are drawn in. Main thread only, like `curves`, which it
    /// empties when it changes: a curve carries its colour.
    private(set) var appearance: PageAppearance = .light
    /// The strokes the kept ink was last built from, to part again when the
    /// raised layers change. Main thread only.
    /// What `setFloating` last had. Only the main thread reads it.
    private var afloat: [[InkStroke]] = []
    private var inkShown: [InkStroke] = []

    // What is one glass's, read off the one being drawn. What is said to be
    // out of date is so in both, because the page changed; what is said to be
    // drawn is so in the one it was drawn for.
    private var viewport: Viewport { current.viewport }
    private var pixelSize: (width: Int, height: Int) { current.pixelSize }
    private var targets: Targets? {
        get { current.targets }
        set { current.targets = newValue }
    }
    private var layersValid: Bool {
        get { current.layersValid }
        set { mark(\.layersValid, newValue) }
    }
    private var fillsValid: Bool {
        get { current.fillsValid }
        set { mark(\.fillsValid, newValue) }
    }
    private var underValid: Bool {
        get { current.underValid }
        set {
            mark(\.underValid, newValue)
            // What is laid over the ink has the page in it too.
            if !newValue { mark(\.coverValid, false) }
        }
    }
    private var coverValid: Bool {
        get { current.coverValid }
        set { mark(\.coverValid, newValue) }
    }
    private var frameOwed: Bool {
        get { current.frameOwed }
        set { if newValue { eachGlass { $0.frameOwed = true } } else { current.frameOwed = false } }
    }

    private func mark(_ layer: ReferenceWritableKeyPath<InkGlass, Bool>, _ isValid: Bool) {
        if isValid { current[keyPath: layer] = true } else { eachGlass { $0[keyPath: layer] = false } }
    }

    private func eachGlass(_ change: (InkGlass) -> Void) {
        change(glass)
        if let closeUpGlass { change(closeUpGlass) }
        audience.forEach(change)
    }

    /// A disc drawn over the ink in one translucent colour, and a ring
    /// round it: the hover dot, or the eraser's outline. Page points.
    struct Spot: Equatable {
        var centre: SIMD2<Float>
        var radius: Float
        /// Premultiplied; clear for a ring alone.
        var color: SIMD4<Float>
        /// The ring's width, inside the radius; none when 0.
        var ringWidth: Float = 0
        /// Premultiplied.
        var ringColor: SIMD4<Float> = .zero
    }

    init() {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else {
            TNPrecondition.fail("the canvas needs a Metal device")
        }
        self.device = device
        self.queue = queue
        self.pipelines = Pipelines.shared(for: device)
        current = glass
    }

    // MARK: State the main thread changes

    func owe() {
        lock.withLock { frameOwed = true }
    }

    /// How soon `view` rests once it owes no frame. It is told so by `rests`.
    func setRest(_ rest: InkGlass.Rest, of view: InkGlass) {
        lock.withLock {
            view.rest = rest
            if rest != .atOnce { view.wake() }
        }
    }

    /// Told as `view` goes to rest and as it is to be up again, in order and
    /// under the lock, from whichever thread it is.
    func onRest(of view: InkGlass, _ rests: @escaping @Sendable (Bool) -> Void) {
        lock.withLock { view.rests = rests }
    }

    #if DEBUG
    func isResting(_ view: InkGlass) -> Bool { lock.withLock { view.isResting } }
    #endif

    /// The view's size, its pixels, and the page's place in it: `zoom`
    /// screen points per page point, the page's origin at `offset` screen
    /// points from the view's.
    func setViewport(size: CGSize, pixels: (width: Int, height: Int), zoom: CGFloat, offset: CGPoint, in view: InkGlass? = nil) {
        TNPrecondition.require(zoom > 0 && zoom.isFinite, "a canvas zoom must be positive, not \(zoom)")
        let next = Viewport(
            sizePoints: SIMD2(Float(max(size.width, 1)), Float(max(size.height, 1))),
            offset: SIMD2(Float(offset.x), Float(offset.y)),
            zoom: Float(zoom),
            pad: 0
        )
        let glass = view ?? self.glass
        lock.withLock {
            if pixels != glass.pixelSize || glass.targets == nil {
                glass.pixelSize = pixels
                glass.targets = Targets(device: device, width: pixels.width, height: pixels.height, sampleCount: Self.sampleCount)
                glass.layersValid = false
            }
            if next != glass.viewport {
                glass.viewport = next
                glass.layersValid = false
            }
            placeGround(in: glass, zoom: zoom, offset: offset)
            if !glass.layersValid {
                glass.underValid = false
                glass.coverValid = false
            }
            glass.frameOwed = true
        }
    }

    /// The zoom window's view of the page, until `dropCloseUp`. It is the
    /// one its stroke is drawn in first (`renderIfOwed`).
    func openCloseUp() -> InkGlass {
        let glass = InkGlass(.closeUp)
        lock.withLock { closeUpGlass = glass }
        return glass
    }

    // MARK: The audience's

    /// A view of the page for the screen someone presents on, until
    /// `dropAudience`.
    func openAudience() -> InkGlass {
        let glass = InkGlass(.audience)
        lock.withLock { audience.append(glass) }
        return glass
    }

    func dropAudience(_ glass: InkGlass) {
        lock.withLock {
            audience.removeAll { $0 === glass }
            live?.forget(glass)
        }
    }

    /// Sends an audience's view to `camera`, which it glides to in its own
    /// frames, or is at at once. Cheap, and asked on every frame the page
    /// moves: nothing is drawn here.
    func look(_ view: InkGlass, from camera: AudienceCamera, size: CGSize, pixels: (width: Int, height: Int), atOnce: Bool) {
        TNPrecondition.require(view.purpose == .audience, "only an audience's view glides")
        let isNew = lock.withLock { () -> Bool in
            let isNew = view.goal == nil || pixels != view.pixelSize || view.targets == nil
            view.goal = camera
            view.size = size
            view.frameOwed = true
            return isNew
        }
        guard isNew || atOnce else { return }
        lock.withLock { view.camera = camera }
        setViewport(size: size, pixels: pixels, zoom: camera.zoom, offset: camera.origin(in: size), in: view)
    }

    /// On its way to where it was sent, a frame further. Called under `lock`.
    private func glide(_ view: InkGlass) {
        let now = clock(), last = view.glided ?? now - 1 / 60
        view.glided = now
        guard let goal = view.goal, let camera = view.camera, camera != goal else { return }
        let next = camera.eased(to: goal, over: min(max(now - last, 1 / 120), 1 / 20))
        view.camera = next
        let origin = next.origin(in: view.size)
        view.viewport.offset = SIMD2(Float(origin.x), Float(origin.y))
        view.viewport.zoom = Float(next.zoom)
        view.layersValid = false
        view.underValid = false
        view.coverValid = false
        placeGround(in: view, zoom: next.zoom, offset: origin)
    }

    var audienceCount: Int { lock.withLock { audience.count } }

    #if DEBUG
    func camera(of view: InkGlass) -> AudienceCamera? { lock.withLock { view.camera } }
    var isLaserLit: Bool { lock.withLock { laser.isLit } }
    #endif

    // MARK: The laser

    /// The laser is at `points`, the last of which it is at now: drawing leaves
    /// its light behind it, and hovering doesn't.
    func pointLaser(at points: [SIMD2<Float>], drawing: Bool, color: SIMD4<Float>) {
        guard !points.isEmpty else { return }
        lock.withLock {
            laserColor = color
            let now = clock()
            for point in points { laser.point(at: point, drawing: drawing, now: now) }
            frameOwed = true
        }
    }

    func liftLaser() {
        lock.withLock {
            guard laser.isLit else { return }
            laser.lift(now: clock())
            frameOwed = true
        }
    }

    // MARK: Words being typed

    /// What an audience sees of the words in an open text box, over all else
    /// on the page, or nothing.
    func setTyped(_ words: TypedWords?) {
        let made = words.flatMap { words in
            Self.texture(from: words.image, device: device).map { texture in
                // Two triangles, each corner with where it is in the picture.
                let corners = zip(words.corners, [CGPoint(x: 0, y: 0), CGPoint(x: 1, y: 0), CGPoint(x: 0, y: 1), CGPoint(x: 1, y: 1)]).map {
                    SIMD4(Float($0.x), Float($0.y), Float($1.x), Float($1.y))
                }
                return (texture, [0, 1, 2, 2, 1, 3].map { corners[$0] })
            }
        }
        lock.withLock {
            guard made != nil || typed != nil else { return }
            typed = made
            for glass in audience { glass.frameOwed = true }
        }
    }

    func dropCloseUp(_ glass: InkGlass) {
        lock.withLock {
            guard closeUpGlass === glass else { return }
            closeUpGlass = nil
            if writtenIn === glass { writtenIn = nil }
            closeUp = nil
            over?.closeUp = nil
            for n in sheets.indices { sheets[n].closeUp = nil }
            lock.broadcast()
        }
    }

    /// Where a board's marks fall on the glass. Worked out here in 64 bits
    /// and handed over in screen points: the shader's 32 would have them
    /// tremble far from the middle. Marks too close to tell apart are drawn
    /// every second, fourth or eighth. Called under `lock`.
    private func placeGround(in glass: InkGlass, zoom: CGFloat, offset: CGPoint) {
        guard let marks else { return }
        let pointsPerPixel = CGFloat(glass.viewport.sizePoints.x) / CGFloat(max(glass.pixelSize.width, 1))
        var pitch = marks.spacing * zoom
        while pitch < Self.closestMarks { pitch *= 2 }
        glass.groundPitch = Float(pitch)
        let mark = CGPoint(x: offset.x + marks.origin.x * zoom, y: offset.y + marks.origin.y * zoom)
        glass.groundPhase = SIMD2(Float(mark.x.truncatingRemainder(dividingBy: pitch)), Float(mark.y.truncatingRemainder(dividingBy: pitch)))
        glass.groundPixel = Float(pointsPerPixel)
        let thickness = page.ground == PageUniform.dots ? DrawnPaper.dotRadius : DrawnPaper.ruleWidth / 2
        // Never thinner than a pixel, which would flicker as it moved.
        glass.groundRadius = Float(max(thickness * zoom, page.ground == PageUniform.dots ? pointsPerPixel : pointsPerPixel / 2))
    }

    private static let closestMarks: CGFloat = 8

    /// The page: where it is in its own points, its paper colour and
    /// outline, and the backdrop that replaces the paper colour once it
    /// lands. A board has its ground and the colour of its marks in place of
    /// a backdrop.
    func setPage(_ rect: CGRect, paper: SIMD4<Float>, outline: SIMD4<Float>, radius: CGFloat, lineWidth: CGFloat, ground: (BoardGround, SIMD4<Float>)? = nil) {
        lock.withLock {
            page.origin = SIMD2(Float(rect.minX), Float(rect.minY))
            page.sizePoints = SIMD2(Float(rect.width), Float(rect.height))
            marks = ground?.0.spacing.map { ($0, ground?.0.origin ?? .zero) }
            page.ground = switch ground?.0.kind {
            case nil, .blank: 0
            case .dotted: PageUniform.dots
            case .grid: PageUniform.grid
            }
            page.mark = ground?.1 ?? .zero
            eachGlass { glass in
                let seen = glass.viewport
                placeGround(in: glass, zoom: CGFloat(seen.zoom), offset: CGPoint(x: CGFloat(seen.offset.x), y: CGFloat(seen.offset.y)))
            }
            page.paper = paper
            page.outline = outline
            page.radius = Float(radius)
            page.lineWidth = Float(lineWidth)
            underValid = false
            frameOwed = true
        }
    }

    /// The page turned light or dark. The curves are built again, in the new
    /// colours, at the next `setInk`, which the canvas sends next; a stroke
    /// under the Pencil keeps the colour it began in.
    func setAppearance(_ appearance: PageAppearance) {
        guard appearance != self.appearance else { return }
        self.appearance = appearance
        curves = [:]
        // The runs hold the old colours: the next `setInk` builds them all.
        lock.withLock {
            kept.runs = []
            kept.lower = kept.lower.map { _ in [] }
            landings = []
        }
    }

    /// The composite, and its detail and the zoom window's if it has them.
    /// All of it lands in one frame, with the ink parted round its raised
    /// layers, so a detail of the old layers is never drawn over the new.
    /// `over` and `opacity` are the composite's.
    func setBackdrop(
        _ image: CGImage?, raised: [RaisedPicture] = [], detail: CompositeDetail? = nil, closeUp: CompositeDetail? = nil, over: CGImage? = nil, opacity: Double = 1,
        discardMoving: Bool = false
    ) {
        let same = image != nil && image === backdropImage
        let texture = same ? nil : image.flatMap { Self.texture(from: $0, device: device) }
        // The one it had is not made into a texture again.
        let (previousDetail, previousCloseUp) = lock.withLock { (self.detail, self.closeUp) }
        // Of the same picture, one that is left out is the one there is.
        // A board has no picture of its own, only its layers'.
        let sharper = image == nil ? nil : detail.map { Sharper($0.image, $0.view.rect, reusing: previousDetail, device: device) } ?? (same ? previousDetail : nil)
        let closest = closeUp.map { Sharper($0.image, $0.view.rect, reusing: previousCloseUp, device: device) } ?? (same ? previousCloseUp : nil)
        backdropImage = image
        let (previous, wasOver) = lock.withLock { (self.sheets, self.over) }
        let cover = over.flatMap { picture -> Sheet? in
            let isSame = wasOver?.picture.image === picture
            guard let texture = isSame ? wasOver?.texture : Self.texture(from: picture, device: device) else { return nil }
            func sharper(_ next: CompositeDetail?, _ old: Sharper?) -> Sharper? {
                guard let next else { return same && isSame ? old : nil }
                return next.over.flatMap { Sharper($0, next.view.rect, reusing: old, device: device) }
            }
            let rect = lock.withLock { page.rect }
            var sheet = Sheet(picture: RaisedPicture(raised: .max, image: picture, rect: rect), texture: texture)
            sheet.detail = sharper(detail, wasOver?.detail)
            sheet.closeUp = sharper(closeUp, wasOver?.closeUp)
            return sheet
        }
        // Two layers with one picture, as two pages of one paper have on a
        // board, have one texture.
        var made = Dictionary(previous.map { (ObjectIdentifier($0.picture.image), $0.texture) }) { first, _ in first }
        let sheets = raised.compactMap { picture -> Sheet? in
            guard let texture = made[ObjectIdentifier(picture.image)] ?? Self.texture(from: picture.image, device: device) else { return nil }
            made[ObjectIdentifier(picture.image)] = texture
            var sheet = Sheet(picture: picture, texture: texture)
            let old = previous.first { $0.picture.raised == picture.raised && $0.picture.layer == picture.layer }
            if let sharper = detail?.raised.first(where: { $0.raised == picture.raised && $0.layer == picture.layer }) {
                sheet.detail = Sharper(sharper.image, sharper.rect, reusing: old?.detail, device: device)
            } else if same, detail == nil {
                sheet.detail = old?.detail
            }
            if let sharper = closeUp?.raised.first(where: { $0.raised == picture.raised && $0.layer == picture.layer }) {
                sheet.closeUp = Sharper(sharper.image, sharper.rect, reusing: old?.closeUp, device: device)
            } else if same, closeUp == nil {
                sheet.closeUp = old?.closeUp
            }
            return sheet
        }
        let times = Sheet.times(of: sheets)
        let bands = times == Sheet.times(of: previous) ? nil : bands(of: inkShown, at: times)
        defer { if bands != nil, !afloat.isEmpty { refloat() } }
        lock.withLock {
            self.sheets = sheets
            self.over = cover
            solidity = Float(opacity)
            if !isCovered { eachGlass { $0.targets?.dropCover() } }
            underValid = false
            if let bands {
                kept.lower = Array(bands.dropLast())
                kept.runs = bands[bands.count - 1]
                layersValid = false
                keepLandings(in: inkShown)
            }
            if sheets.isEmpty { eachGlass { $0.targets?.dropUnder() } }
            if discardMoving { moving = [] }
            if !same {
                backdrop = texture
                page.hasBackdrop = texture == nil ? 0 : 1
            }
            self.detail = sharper
            self.closeUp = closest
            frameOwed = true
        }
    }

    /// The zoom window's part of the composite there is, made into textures
    /// wherever this is called from.
    struct ReadyCloseUp: @unchecked Sendable {
        fileprivate let picture: Sharper
        fileprivate let raised: [(raised: Int64, layer: LayerID?, picture: Sharper)]
        fileprivate let over: Sharper?
    }

    nonisolated func prepared(_ detail: CompositeDetail) async -> ReadyCloseUp? {
        await Self.prepared(detail, device: device)
    }

    @concurrent private static func prepared(_ detail: CompositeDetail, device: any MTLDevice) async -> ReadyCloseUp? {
        guard let picture = Sharper(detail.image, detail.view.rect, reusing: nil, device: device) else { return nil }
        let raised = detail.raised.compactMap { raised in
            Sharper(raised.image, raised.rect, reusing: nil, device: device).map { (raised.raised, raised.layer, $0) }
        }
        return ReadyCloseUp(picture: picture, raised: raised, over: detail.over.flatMap { Sharper($0, detail.view.rect, reusing: nil, device: device) })
    }

    func setCloseUp(_ ready: ReadyCloseUp) {
        lock.withLock {
            guard closeUpGlass != nil else { return }
            closeUp = ready.picture
            over?.closeUp = ready.over
            for n in sheets.indices {
                sheets[n].closeUp = ready.raised.first { $0.raised == sheets[n].picture.raised && $0.layer == sheets[n].picture.layer }?.picture
            }
            closeUpGlass?.underValid = false
            closeUpGlass?.coverValid = false
            closeUpGlass?.frameOwed = true
        }
    }

    /// The selection's layers as pictures of their own, for `moveLayers`.
    /// All of them or none: some moving without the rest would tear the
    /// selection apart.
    func setMoving(_ layers: [MovingLayers]) {
        let pictures = layers.compactMap { MovingPicture($0, device: device) }
        lock.withLock {
            moving = pictures.count == layers.count ? pictures : []
            underValid = false
            frameOwed = true
        }
    }

    /// The picture that moves for `layer`, drawn again as a pull has it, or as
    /// nothing at all: at `place` once it has moved by `move`.
    func redrawMoving(_ layer: LayerID, raised: Int64?, _ image: CGImage?, at place: PageSpaceTransform, by move: CGAffineTransform) {
        guard move.a * move.d != move.b * move.c, let texture = image.map({ Self.texture(from: $0, device: device) }) ?? nothing else { return }
        lock.withLock {
            guard let n = moving.firstIndex(where: { $0.layers.layer.map { $0 == layer } ?? (($0.layers.raised ?? RaisedPicture.beneath) == (raised ?? RaisedPicture.beneath)) }) else { return }
            moving[n].show(texture, at: place, by: move)
            underValid = false
            frameOwed = true
        }
    }

    private lazy var nothing: (any MTLTexture)? = CGContext(
        data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )?.makeImage().flatMap { Self.texture(from: $0, device: device) }

    /// Whether the selection's layers can be moved: their pictures are here.
    var hasMovingLayers: Bool { lock.withLock { !moving.isEmpty } }

    /// Those layers as far from where the page's picture has them as `move`
    /// takes them, or as that picture has them.
    func moveLayers(by move: CGAffineTransform?) {
        lock.withLock {
            guard !moving.isEmpty else { return }
            for n in moving.indices { moving[n].move(by: move) }
            underValid = false
            frameOwed = true
        }
    }

    #if DEBUG
    var showsMovingLayers: Bool { lock.withLock { moving.contains { $0.placed != nil } } }
    /// Whether a third view-sized layer is held (`Targets.under`).
    var holdsUnder: Bool { lock.withLock { glass.targets?.under != nil } }
    /// Whether one is held for what lies over the ink (`Targets.cover`).
    var holdsCover: Bool { lock.withLock { glass.targets?.cover != nil } }
    var holdsCloseUp: Bool { lock.withLock { closeUp != nil } }
    #endif

    /// The detail alone goes: the zoom came back to where the composite is
    /// enough.
    func dropDetail() {
        lock.withLock {
            detail = nil
            over?.detail = nil
            for n in sheets.indices { sheets[n].detail = nil }
            underValid = false
            frameOwed = true
        }
    }

    /// The page's kept ink, all of it: what an install, a restore, an erase
    /// and a move change. Strokes in `hidden` are left out, to be drawn by
    /// `setFloating` instead. Every stroke's points are built here, on the
    /// calling thread, before the lock is taken.
    func setInk(_ ink: Ink, hidden: Set<StrokeID> = []) {
        let strokes = ink.strokes.filter { !hidden.contains($0.id) }
        let curves = curves(of: strokes, keeping: true)
        // Only this thread replaces the runs, so the ones read here are
        // still the kept ones when the new ones go in.
        let (previous, times) = lock.withLock { (kept.runs, Sheet.times(of: sheets)) }
        let bands = times.isEmpty
            ? [KeptInk.runs(of: strokes, curves: curves, reusing: previous, device: device)]
            : bands(of: strokes, at: times)
        inkShown = strokes
        lock.withLock {
            kept.lower = Array(bands.dropLast())
            kept.runs = bands[bands.count - 1]
            underValid = false
            if liveFinished {
                live = nil
                liveFinished = false
            }
            layersValid = false
            keepLandings(in: strokes)
            if !kept.hasFills { eachGlass { $0.targets?.dropFills() } }
            frameOwed = true
        }
    }

    /// Has `fill`, which the next `setInk` brings, spread over its area from
    /// `point`, over the color `previous` when it is that fill in a new one.
    func land(_ fill: InkStroke, over previous: RGBA8?, from point: CGPoint) {
        guard let shape = FillShape(fill, appearance: appearance) else { return }
        let under = previous.map { appearance.draws(.fill($0)).premultiplied } ?? .zero
        let landing = FillLanding(fill, mesh: FillMesh(shape, device: device), under: under, from: point)
        lock.withLock {
            landings.removeAll { $0.mesh.id == fill.id }
            landings.append(landing)
            fillsValid = false
            frameOwed = true
        }
    }

    /// Those whose fill is still there, as it was, and above every raised
    /// layer: only the ink above them all is drawn over again each frame. The
    /// rest are as they will be at once. Called under `lock`.
    private func keepLandings(in strokes: [InkStroke]) {
        guard !landings.isEmpty else { return }
        let times = Sheet.times(of: sheets)
        landings.removeAll { landing in
            PageStack.part(of: landing.stroke.order, among: times) < times.count || !strokes.contains { $0 === landing.stroke }
        }
    }

    #if DEBUG
    func setClock(_ clock: @escaping @Sendable () -> Double) { lock.withLock { self.clock = clock } }
    var isLanding: Bool { lock.withLock { !landings.isEmpty } }
    /// Whether any view-sized layer is held for fills.
    var holdsFills: Bool { lock.withLock { glass.targets?.stencil != nil } }
    /// The groups of ink drawn apart from the page's.
    var floatingCount: Int { lock.withLock { kept.moves.count } }
    #endif

    /// Strokes drawn apart from the kept ink: a lasso selection while it is
    /// dragged. Empty puts nothing there.
    ///
    /// What is on a sticky note is drawn at the note's own place in the order,
    /// which something may lie over, and everything else above it all.
    func setFloating(_ strokes: [InkStroke]) { setFloating(groups: strokes.isEmpty ? [] : [strokes]) }

    /// The same in groups, each carried by a move of its own.
    func setFloating(groups: [[InkStroke]]) { float(groups, FloatingMoves(groups.count)) }

    private func float(_ groups: [[InkStroke]], _ moves: FloatingMoves) {
        let times = lock.withLock { Sheet.times(of: sheets) }
        let built = (0...times.count).map { part -> FloatingInk? in
            let own = groups.map { $0.filter { ($0.hold == nil ? times.count : PageStack.part(of: $0.order, among: times)) == part } }
            guard own.contains(where: { !$0.isEmpty }) else { return nil }
            var curves = curves(of: own.flatMap(\.self), keeping: false)[...]
            return FloatingInk(own.map { group in
                defer { curves = curves.dropFirst(group.count) }
                return Array(curves.prefix(group.count))
            }, device: device)
        }
        afloat = groups
        lock.withLock {
            let floats = Array(built.dropLast())
            if kept.floatsAmongSheets || floats.contains(where: { $0 != nil }) { underValid = false }
            kept.floating = built[times.count]
            kept.floats = floats
            kept.moves = moves
            frameOwed = true
        }
    }

    /// The floating strokes among layers that lie otherwise now, as far as
    /// they had come.
    private func refloat() { float(afloat, lock.withLock { kept.moves }) }

    /// Draws the floating strokes carried by `move`, from where they are on
    /// the page: moved, scaled or turned, their widths with them.
    func moveFloating(by move: CGAffineTransform) { moveFloating(to: [InkMove(move)]) }

    /// Each group by its own move, at once or, from wherever it is, over
    /// `seconds`.
    func moveFloating(to moves: [InkMove], over seconds: Double = 0) {
        lock.withLock {
            guard !kept.moves.isEmpty else { return }
            kept.moves.move(to: moves, over: seconds, at: clock())
            if kept.floatsAmongSheets { underValid = false }
            frameOwed = true
        }
    }

    /// The strokes in the stretches that layers raised at `times` lie
    /// between, one more than there are times, keeping every run that holds
    /// the very same strokes.
    private func bands(of strokes: [InkStroke], at times: [Int64]) -> [[KeptInk.Run]] {
        let previous = lock.withLock { kept.lower.flatMap { $0 } + kept.runs }
        return Ink(strokes: strokes).parted(at: times).map { part in
            KeptInk.runs(of: part.strokes, curves: curves(of: part.strokes, keeping: false), reusing: previous, device: device)
        }
    }

    /// The strokes' curves, from the cache where it has them. With
    /// `keeping`, the cache keeps these strokes' curves and lets every
    /// other go: it follows the page's ink.
    private func curves(of strokes: [InkStroke], keeping: Bool) -> [StrokeCurve] {
        var next: [ObjectIdentifier: (stroke: InkStroke, curve: StrokeCurve)] = [:]
        if keeping { next.reserveCapacity(strokes.count) }
        let built = strokes.map { stroke -> StrokeCurve in
            let key = ObjectIdentifier(stroke)
            let curve = curves[key]?.curve ?? StrokeCurve(stroke, appearance: appearance)
            if keeping { next[key] = (stroke, curve) }
            return curve
        }
        if keeping { curves = next }
        return built
    }

    func setHover(_ spot: Spot?) {
        if let spot {
            TNPrecondition.require(spot.radius > 0 && spot.radius.isFinite, "a hover dot needs a positive radius, not \(spot.radius)")
        }
        lock.withLock {
            guard hover != spot else { return }
            hover = spot
            frameOwed = true
        }
    }

    /// `inCloseUp` when it is being written in the zoom window.
    func begin(_ stroke: LiveStroke, inCloseUp: Bool = false) {
        let color = appearance.draws(stroke.pen)
        lock.withLock {
            TNPrecondition.require(live == nil || liveFinished, "a stroke began while another was open")
            writtenIn = inCloseUp ? closeUpGlass : nil
            liveFinished = false
            live = Live(stroke: stroke, color: color, device: device)
            frameOwed = true
        }
    }

    func add(_ samples: [PenSample]) {
        lock.withLock {
            live?.stroke.add(samples)
            frameOwed = true
        }
    }

    /// The open stroke drawn again as `stroke`, in the same pen: a stroke
    /// a hold turned under the Pencil. Its buffers are reused. Returns the
    /// stroke it replaced, which nothing here touches again.
    @discardableResult
    func restart(_ stroke: LiveStroke) -> LiveStroke {
        lock.withLock {
            guard let live, !liveFinished else {
                TNPrecondition.fail("a stroke was drawn again with none open")
            }
            TNPrecondition.require(live.stroke.pen == stroke.pen, "a stroke was drawn again in another pen")
            let replaced = live.stroke
            live.restart(stroke)
            frameOwed = true
            return replaced
        }
    }

    /// The open stroke's real samples so far, as the page keeps them.
    func liveSamples() -> [StrokeSample] {
        lock.withLock {
            guard let live, !liveFinished else {
                TNPrecondition.fail("the samples of a stroke asked for with none open")
            }
            return live.stroke.kept
        }
    }

    func predict(_ samples: [PenSample]) {
        lock.withLock {
            live?.stroke.predict(samples)
            frameOwed = true
        }
    }

    /// The Pencil's final forces for samples the open stroke drew with an
    /// estimate.
    func updateForces(_ updates: [(number: Int, force: Float)]) {
        lock.withLock {
            guard let live, !liveFinished else { return }
            live.stroke.updateForces(updates)
            frameOwed = true
        }
    }

    /// Settles the open stroke and returns it as the page keeps it. The
    /// stroke stays on screen as it was drawn until `setInk` brings it in
    /// with the rest of the page, in the same turn.
    func finish(id: StrokeID, created: Date) -> InkStroke? {
        lock.withLock {
            guard let open = live, !liveFinished else { return nil }
            let kept = open.stroke.finish(id: id, created: created)
            if kept == nil { live = nil } else { liveFinished = true }
            writtenIn = nil
            frameOwed = true
            return kept
        }
    }

    /// Drops the open stroke without keeping it.
    func cancel() {
        lock.withLock {
            live = nil
            liveFinished = false
            writtenIn = nil
            frameOwed = true
        }
    }

    /// The page's outline, premultiplied, as the next frame draws it.
    var pageOutline: SIMD4<Float> { lock.withLock { page.outline } }

    // MARK: Frames, from the render thread

    /// For a display link's tick: draws only if something changed.
    ///
    /// A stroke written in the zoom window is on two screens at once, and
    /// the one under the Pencil goes first: the page's own frame waits for
    /// the window's of the same refresh, a moment at most, so that a GPU
    /// with too much to do shows the small line late and never the large one.
    @discardableResult
    func renderIfOwed(into drawable: any CAMetalDrawable, for view: InkGlass? = nil) -> Bool {
        let glass = view ?? self.glass
        return lock.withLock {
            guard glass.frameOwed else {
                glass.owedNothing()
                return false
            }
            let latest = Date(timeIntervalSinceNow: Self.courtesy)
            if glass.purpose == .audience {
                // An audience sees the stroke a moment later, and the hand that
                // draws it never waits for them.
                while live != nil, self.glass.frameOwed || closeUpGlass?.frameOwed == true, lock.wait(until: latest) {}
                glide(glass)
            } else if let writtenIn, writtenIn !== glass, writtenIn.frameOwed {
                while self.writtenIn === writtenIn, writtenIn.frameOwed, lock.wait(until: latest) {}
            }
            // The view became another size since the system gave this one out:
            // what is drawn in one size can't be put in the other, and the
            // next one is right.
            let texture = drawable.texture
            guard (texture.width, texture.height) == glass.pixelSize else { return false }
            current = glass
            defer { current = self.glass }
            frameOwed = false
            guard let commands = queue.makeCommandBuffer() else { return true }
            encodeFrame(into: texture, commands)
            if glass.camera != glass.goal { glass.frameOwed = true }
            #if DEBUG
            if let timed { commands.addCompletedHandler { timed(glass.purpose, $0.gpuEndTime - $0.gpuStartTime) } }
            #endif
            commands.present(drawable)
            commands.commit()
            if glass.isCloseUp || glass.purpose == .page && !audience.isEmpty { lock.broadcast() }
            return true
        }
    }

    /// How long the page's frame waits for the zoom window's: a quarter of a
    /// refresh at 120 a second.
    private static let courtesy: TimeInterval = 0.002

    #if DEBUG
    /// Told how long the GPU took over each frame, and which view it was for.
    private var timed: (@Sendable (_ view: InkGlass.Purpose, _ seconds: Double) -> Void)?
    func timeFrames(_ timed: (@Sendable (_ view: InkGlass.Purpose, _ seconds: Double) -> Void)?) { lock.withLock { self.timed = timed } }
    #endif

    /// The frame as it would be drawn now, in rows of BGRA pixels
    /// with what is under the page left clear. It waits for the picture, so it
    /// is asked for by a button and never while anyone writes.
    func pixels(of view: InkGlass? = nil) -> (bytes: [UInt8], width: Int, height: Int) {
        lock.withLock {
            current = view ?? glass
            defer { current = glass }
            let (width, height) = pixelSize
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: Self.pixelFormat, width: width, height: height, mipmapped: false)
            descriptor.usage = .renderTarget
            descriptor.storageMode = .private
            guard let texture = device.makeTexture(descriptor: descriptor),
                  let buffer = device.makeBuffer(length: width * height * 4, options: .storageModeShared),
                  let commands = queue.makeCommandBuffer()
            else { TNPrecondition.fail("no room to read a \(width)x\(height) frame") }
            encodeFrame(into: texture, commands)
            guard let blit = commands.makeBlitCommandEncoder() else { TNPrecondition.fail("no encoder to read a frame with") }
            blit.copy(from: texture, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(), sourceSize: MTLSize(width: width, height: height, depth: 1),
                      to: buffer, destinationOffset: 0, destinationBytesPerRow: width * 4, destinationBytesPerImage: width * height * 4)
            blit.endEncoding()
            commands.commit()
            commands.waitUntilCompleted()
            return (Array(UnsafeRawBufferPointer(start: buffer.contents(), count: width * height * 4)), width, height)
        }
    }

    // MARK: Under the lock

    private func encodeFrame(into texture: any MTLTexture, _ commands: any MTLCommandBuffer) {
        guard let targets else { return }
        if !layersValid {
            drawKeptInk(into: targets, commands: commands)
            layersValid = true
        }
        let now = landings.isEmpty && kept.moves.isEmpty ? 0 : clock()
        let floatingMoves = kept.moves.moves(at: now), isMoving = kept.moves.isMoving(at: now)
        if isMoving { frameOwed = true }
        if landings.contains(where: { $0.hasLanded(at: now) }) {
            landings.removeAll { $0.hasLanded(at: now) }
            fillsValid = false
        }
        if !fillsValid {
            drawKeptFills(commands)
            fillsValid = true
        }
        let hasLooseFills = drawLooseFills(at: now, dragged: floatingMoves, commands)
        if !sheets.isEmpty, !underValid {
            drawUnder(floatingMoves, commands)
            // What moves among the layers is somewhere else in the next one.
            underValid = !(isMoving && kept.floatsAmongSheets)
        }
        if isCovered, !coverValid {
            drawCover(commands)
            coverValid = true
        }
        let isLit = drawLaser(commands)
        let liveHighlight = live.map { $0.stroke.pen.kind.isHighlighter } ?? false
        let floatingHighlights = kept.floating?.buffers.highlights != nil
        let highlightsInScratch = liveHighlight || floatingHighlights
        if highlightsInScratch {
            // A highlight under the Pencil, or dragged, joins the page's
            // highlights before their opacity, so it does not darken where it
            // crosses them.
            let pass = Self.pass(msaa: targets.msaa, resolve: targets.scratch, clear: true)
            if let encoder = commands.makeRenderCommandEncoder(descriptor: pass) {
                layer(targets.highlights, opacity: 1, encoder)
                scissor(encoder)
                drawFloating(kept.floating, highlights: true, floatingMoves, encoder)
                if liveHighlight, let live { drawLive(live, encoder) }
                encoder.endEncoding()
            }
        }

        let pass = Self.pass(msaa: targets.msaa, resolve: texture, clear: true)
        guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return }
        if !sheets.isEmpty, let under = self.targets?.under {
            layer(under, opacity: 1, encoder)
        } else {
            drawPage(standIn: targets.scratch, encoder)
        }

        if let fills = self.targets?.fills, kept.runs.contains(where: \.hasFills) { layer(fills, opacity: 1, encoder) }
        if hasLooseFills, let loose = self.targets?.looseFills { layer(loose, opacity: 1, encoder) }
        if highlightsInScratch || kept.hasHighlights {
            layer(highlightsInScratch ? targets.scratch : targets.highlights, opacity: Float(PenKind.highlighterOpacity), encoder)
        }
        layer(targets.pens, opacity: 1, encoder)
        if kept.floating != nil {
            scissor(encoder)
            drawFloating(kept.floating, highlights: false, floatingMoves, encoder)
        }
        if let live, !liveHighlight {
            scissor(encoder)
            drawLive(live, encoder)
        }
        if current.purpose == .audience, let typed { drawTyped(typed.texture, typed.corners, encoder) }
        if isCovered, let cover = self.targets?.cover { layer(cover, opacity: 1, encoder) }
        if current.purpose != .audience, let hover {
            encoder.setScissorRect(MTLScissorRect(x: 0, y: 0, width: pixelSize.width, height: pixelSize.height))
            drawSpot(hover, encoder)
        }
        if isLit, let light = self.targets?.laser { layer(light, opacity: 1, encoder) }
        encoder.endEncoding()
    }

    /// What lies over the ink, into `targets.cover`: the page again at the
    /// part of it that shows through the ply written on, which thins all that
    /// is drawn of that one as one picture, and the plies above.
    private func drawCover(_ commands: any MTLCommandBuffer) {
        targets?.holdCover(device: device)
        guard let targets, let cover = targets.cover else { return }
        if solidity < 1, let encoder = commands.makeRenderCommandEncoder(descriptor: Self.pass(msaa: targets.msaa, resolve: targets.scratch, clear: true)) {
            drawPage(standIn: targets.pens, encoder)
            encoder.endEncoding()
        }
        guard let encoder = commands.makeRenderCommandEncoder(descriptor: Self.pass(msaa: targets.msaa, resolve: cover, clear: true)) else { return }
        if solidity < 1 { layer(targets.scratch, opacity: 1 - solidity, encoder) }
        if let over { draw(over, targets, encoder) }
        encoder.endEncoding()
    }

    /// The laser in a layer of its own, where its light is as strong as its
    /// strongest and never stronger for crossing itself. False with none.
    private func drawLaser(_ commands: any MTLCommandBuffer) -> Bool {
        let now = laser.isLit ? clock() : 0
        if laser.isLit { laser.tidy(now: now) }
        // On the glass it is a size of its own, and at the back of a room it is
        // seen from as far as the page is.
        let short = min(viewport.sizePoints.x, viewport.sizePoints.y)
        let lights = laser.isLit ? laser.lights(radius: current.purpose == .audience ? max(short * 0.012, 2) : 6.5, now: now) : []
        guard !lights.isEmpty, let held = lights.withUnsafeBytes({ device.makeBuffer(bytes: $0.baseAddress!, length: $0.count, options: .storageModeShared) }) else {
            targets?.dropLaser()
            return false
        }
        targets?.holdLaser(device: device)
        guard let targets, let layer = targets.laser,
              let encoder = commands.makeRenderCommandEncoder(descriptor: Self.pass(msaa: targets.msaa, resolve: layer, clear: true))
        else { return false }
        var viewport = self.viewport, color = laserColor
        encoder.setRenderPipelineState(pipelines.laser)
        encoder.setVertexBuffer(held, offset: 0, index: 0)
        encoder.setVertexBytes(&viewport, length: MemoryLayout<Viewport>.stride, index: 1)
        encoder.setFragmentBytes(&viewport, length: MemoryLayout<Viewport>.stride, index: 1)
        encoder.setFragmentBytes(&color, length: MemoryLayout<SIMD4<Float>>.stride, index: 2)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6, instanceCount: lights.count)
        encoder.endEncoding()
        if laser.changes(now: now) { frameOwed = true }
        return true
    }

    private func drawTyped(_ texture: any MTLTexture, _ corners: [SIMD4<Float>], _ encoder: any MTLRenderCommandEncoder) {
        var viewport = self.viewport, corners = corners
        scissor(encoder)
        encoder.setRenderPipelineState(pipelines.typed)
        encoder.setVertexBytes(&corners, length: MemoryLayout<SIMD4<Float>>.stride * corners.count, index: 0)
        encoder.setVertexBytes(&viewport, length: MemoryLayout<Viewport>.stride, index: 1)
        encoder.setFragmentTexture(texture, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6)
    }

    /// The paper and the layers beneath all the ink. `standIn` is any texture
    /// but the one drawn into, for those the page has none of.
    private func drawPage(standIn: any MTLTexture, _ encoder: any MTLRenderCommandEncoder) {
        var viewport = self.viewport
        let detail = current.isCloseUp ? closeUp ?? detail : detail
        var page = current.places(self.page)
        page.hasDetail = detail == nil ? 0 : 1
        page.detail = detail?.rect.simd ?? .zero
        let moving = moving.first { $0.layers.raised == nil && $0.placed != nil }
        moving?.place(in: &page)
        encoder.setRenderPipelineState(pipelines.page)
        encoder.setVertexBytes(&viewport, length: MemoryLayout<Viewport>.stride, index: 1)
        encoder.setVertexBytes(&page, length: MemoryLayout<PageUniform>.stride, index: 2)
        encoder.setFragmentBytes(&viewport, length: MemoryLayout<Viewport>.stride, index: 1)
        encoder.setFragmentBytes(&page, length: MemoryLayout<PageUniform>.stride, index: 2)
        encoder.setFragmentTexture(backdrop ?? standIn, index: 0)
        encoder.setFragmentTexture(detail?.texture ?? standIn, index: 1)
        encoder.setFragmentTexture(moving?.image ?? standIn, index: 2)
        encoder.setFragmentTexture(moving?.below ?? standIn, index: 3)
        encoder.setFragmentTexture(moving?.above ?? standIn, index: 4)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6)
    }

    /// The page up to and with its topmost raised layers, into
    /// `targets.under`: the page, and then the ink beneath each time
    /// `sheets` are raised at and the sheets over it.
    private func drawUnder(_ moves: [InkMove], _ commands: any MTLCommandBuffer) {
        /// What floats in the stretch `part`.
        func afloat(_ part: Int) -> FloatingInk? { kept.floats.indices.contains(part) ? kept.floats[part] : nil }
        let highlighted = Set(kept.lower.indices.filter { n in
            kept.lower[n].contains { $0.buffers.highlights != nil } || afloat(n)?.buffers.highlights != nil
        })
        targets?.holdUnder(highlighted: highlighted, device: device)
        guard let targets, let under = targets.under else { return }
        for (n, runs) in kept.lower.enumerated() {
            guard let highlights = targets.underHighlights[n] else { continue }
            let pass = Self.pass(msaa: targets.msaa, resolve: highlights, clear: true)
            guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { continue }
            scissor(encoder)
            for run in shown(runs) { drawCurves(run.buffers, highlights: true, encoder) }
            drawFloating(afloat(n), highlights: true, moves, encoder)
            encoder.endEncoding()
        }
        let fills = kept.lower.enumerated().map { n, runs in
            let loose = afloat(n)
            return runs.contains(where: \.hasFills) || loose?.buffers.fills.isEmpty == false ? drawFills(shown(runs), loose: loose, moves, beneath: n, commands) : nil
        }
        let pass = Self.pass(msaa: targets.msaa, resolve: under, clear: true)
        guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return }
        drawPage(standIn: targets.scratch, encoder)
        for (n, time) in Sheet.times(of: sheets).enumerated() {
            if let fills = fills[n] { layer(fills, opacity: 1, encoder) }
            if let highlights = targets.underHighlights[n] { layer(highlights, opacity: Float(PenKind.highlighterOpacity), encoder) }
            scissor(encoder)
            for run in shown(kept.lower[n]) { drawCurves(run.buffers, highlights: false, encoder) }
            drawFloating(afloat(n), highlights: false, moves, encoder)
            for sheet in sheets where sheet.picture.raised == time { draw(sheet, targets, encoder) }
        }
        encoder.endEncoding()
    }

    private func draw(_ sheet: Sheet, _ targets: Targets, _ encoder: any MTLRenderCommandEncoder) {
        var viewport = self.viewport
        var page = current.places(self.page)
        var uniform = SheetUniform(rect: sheet.picture.rect.simd)
        let detail = current.isCloseUp ? sheet.closeUp ?? sheet.detail : sheet.detail
        if let detail {
            uniform.hasDetail = 1
            uniform.detail = detail.rect.simd
        }
        // Layers being moved are drawn in the sheet they are of.
        let moving = moving.first { $0.layers.raised == sheet.picture.raised && $0.layers.layer == sheet.picture.layer && $0.placed != nil }
        if let moving {
            moving.place(in: &page)
            uniform.hasTransform = 1
            uniform.hasBelow = moving.below == nil ? 0 : 1
        }
        let whole = MTLScissorRect(x: 0, y: 0, width: pixelSize.width, height: pixelSize.height)
        if sheet.picture.layer != nil, moving == nil {
            // A board can have many, most of them off the screen.
            guard let shown = scissor(round: sheet.picture.rect) else { return }
            encoder.setScissorRect(shown)
        } else {
            encoder.setScissorRect(whole)
        }
        encoder.setRenderPipelineState(pipelines.sheet)
        encoder.setVertexBytes(&viewport, length: MemoryLayout<Viewport>.stride, index: 1)
        encoder.setVertexBytes(&page, length: MemoryLayout<PageUniform>.stride, index: 2)
        encoder.setFragmentBytes(&viewport, length: MemoryLayout<Viewport>.stride, index: 1)
        encoder.setFragmentBytes(&page, length: MemoryLayout<PageUniform>.stride, index: 2)
        encoder.setFragmentBytes(&uniform, length: MemoryLayout<SheetUniform>.stride, index: 3)
        encoder.setFragmentTexture(sheet.texture, index: 0)
        encoder.setFragmentTexture(detail?.texture ?? targets.scratch, index: 1)
        encoder.setFragmentTexture(moving?.image ?? targets.scratch, index: 2)
        encoder.setFragmentTexture(moving?.below ?? targets.scratch, index: 3)
        encoder.setFragmentTexture(moving?.above ?? targets.scratch, index: 4)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6)
    }

    /// The pixels `rect` of the page covers, or nil when none is in view.
    private func scissor(round rect: PageRect) -> MTLScissorRect? {
        let scale = Double(pixelSize.width) / Double(viewport.sizePoints.x), zoom = Double(viewport.zoom)
        let corner = (x: (rect.x * zoom + Double(viewport.offset.x)) * scale, y: (rect.y * zoom + Double(viewport.offset.y)) * scale)
        let left = max(0, corner.x.rounded(.down)), top = max(0, corner.y.rounded(.down))
        let right = min(Double(pixelSize.width), (corner.x + rect.width * zoom * scale).rounded(.up))
        let bottom = min(Double(pixelSize.height), (corner.y + rect.height * zoom * scale).rounded(.up))
        guard left < right, top < bottom else { return nil }
        return MTLScissorRect(x: Int(left), y: Int(top), width: Int(right - left), height: Int(bottom - top))
    }

    /// The runs with ink in view. A board has far more than its screen
    /// shows, and what is written together lies together, so most of its
    /// runs are passed over whole.
    private func shown(_ runs: [KeptInk.Run]) -> [KeptInk.Run] {
        let zoom = CGFloat(max(viewport.zoom, 1e-6))
        let view = CGRect(
            x: CGFloat(-viewport.offset.x) / zoom, y: CGFloat(-viewport.offset.y) / zoom,
            width: CGFloat(viewport.sizePoints.x) / zoom, height: CGFloat(viewport.sizePoints.y) / zoom
        ).insetBy(dx: -2 / zoom, dy: -2 / zoom)
        return runs.filter { $0.bounds.intersects(view) }
    }

    /// How many runs the next frame draws, and how many there are.
    var runsShown: (drawn: Int, kept: Int) { runsShown(in: glass) }

    func runsShown(in view: InkGlass) -> (drawn: Int, kept: Int) {
        lock.withLock {
            current = view
            defer { current = glass }
            return (shown(kept.runs).count, kept.runs.count)
        }
    }

    /// The kept ink into the two layers, at the view's zoom and scroll.
    private func drawKeptInk(into targets: Targets, commands: any MTLCommandBuffer) {
        for (texture, highlights) in [(targets.highlights, true), (targets.pens, false)] {
            let pass = Self.pass(msaa: targets.msaa, resolve: texture, clear: true)
            guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { continue }
            scissor(encoder)
            for run in shown(kept.runs) { drawCurves(run.buffers, highlights: highlights, encoder) }
            encoder.endEncoding()
        }
    }

    /// The fills above every raised layer, but for those landing.
    private func drawKeptFills(_ commands: any MTLCommandBuffer) {
        guard kept.runs.contains(where: \.hasFills) else { return }
        targets?.holdFills(device: device)
        guard let fills = targets?.fills else { return }
        let landing = Set(landings.map(\.mesh.id))
        fillPass(into: fills, commands) { encoder in
            for run in shown(kept.runs) {
                for fill in run.buffers.fills where !landing.contains(fill.id) {
                    pipelines.fills.draw(fill, viewport: viewport, move: InkMove(.identity), encoder)
                }
            }
        }
    }

    /// The fills that change from frame to frame, which are the ones being
    /// dragged and the ones landing. False when there are none, and then no
    /// layer is held for them.
    private func drawLooseFills(at now: Double, dragged moves: [InkMove], _ commands: any MTLCommandBuffer) -> Bool {
        guard kept.floating?.buffers.fills.isEmpty == false || !landings.isEmpty else {
            targets?.looseFills = nil
            return false
        }
        targets?.holdLooseFills(device: device)
        guard let loose = targets?.looseFills else { return false }
        for n in landings.indices { landings[n].start(at: now) }
        fillPass(into: loose, commands) { encoder in
            for landing in landings {
                pipelines.fills.draw(landing.mesh, cover: landing.cover(at: now, zoom: viewport.zoom), viewport: viewport, move: InkMove(.identity), encoder)
            }
            drawFills(of: kept.floating, moves, encoder)
        }
        // Until the last of them has landed.
        if !landings.isEmpty { frameOwed = true }
        return true
    }

    /// The fills of `runs`, and those that float, in a layer of their own: the
    /// stretch of ink beneath the raised layers numbered `part`.
    private func drawFills(_ runs: [KeptInk.Run], loose: FloatingInk?, _ moves: [InkMove], beneath part: Int, _ commands: any MTLCommandBuffer) -> (any MTLTexture)? {
        guard let layer = targets?.holdUnderFills(beneath: part, device: device) else { return nil }
        fillPass(into: layer, commands) { encoder in
            for run in runs {
                for fill in run.buffers.fills { pipelines.fills.draw(fill, viewport: viewport, move: InkMove(.identity), encoder) }
            }
            drawFills(of: loose, moves, encoder)
        }
        return layer
    }

    private func fillPass(into texture: any MTLTexture, _ commands: any MTLCommandBuffer, _ draw: (any MTLRenderCommandEncoder) -> Void) {
        guard let targets, let stencil = targets.stencil else { return }
        let pass = Self.pass(msaa: targets.msaa, resolve: texture, clear: true)
        pass.stencilAttachment.texture = stencil
        pass.stencilAttachment.loadAction = .clear
        pass.stencilAttachment.clearStencil = 0
        pass.stencilAttachment.storeAction = .dontCare
        guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return }
        scissor(encoder)
        draw(encoder)
        encoder.endEncoding()
    }

    private func drawCurves(_ ink: KeptInk.Buffers?, highlights: Bool, _ encoder: any MTLRenderCommandEncoder) {
        guard let ink, let set = highlights ? ink.highlights : ink.pens else { return }
        bind(set, encoder)
        var move = InkMove(.identity)
        encoder.setVertexBytes(&move, length: MemoryLayout<InkMove>.stride, index: 2)
        if set.pointCount > 1 {
            encoder.setRenderPipelineState(pipelines.quads)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6, instanceCount: set.pointCount - 1)
        }
        if set.discCount > 0 {
            encoder.setRenderPipelineState(pipelines.discs)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 96, instanceCount: set.discCount)
        }
    }

    /// The floating ink, a group at a time: each group's lines and then its
    /// discs, over the group before it, as the page has them.
    private func drawFloating(_ floating: FloatingInk?, highlights: Bool, _ moves: [InkMove], _ encoder: any MTLRenderCommandEncoder) {
        guard let floating, let set = highlights ? floating.buffers.highlights : floating.buffers.pens else { return }
        bind(set, encoder)
        for (group, move) in zip(floating.groups, moves) {
            let points = highlights ? group.highlights : group.pens, discs = highlights ? group.highlightDiscs : group.penDiscs
            var move = move
            encoder.setVertexBytes(&move, length: MemoryLayout<InkMove>.stride, index: 2)
            if points.count > 1 {
                encoder.setRenderPipelineState(pipelines.quads)
                encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6, instanceCount: points.count - 1, baseInstance: points.lowerBound)
            }
            if !discs.isEmpty {
                encoder.setRenderPipelineState(pipelines.discs)
                encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 96, instanceCount: discs.count, baseInstance: discs.lowerBound)
            }
        }
    }

    private func drawFills(of floating: FloatingInk?, _ moves: [InkMove], _ encoder: any MTLRenderCommandEncoder) {
        guard let floating else { return }
        for (group, move) in zip(floating.groups, moves) {
            for fill in floating.buffers.fills[group.fills] { pipelines.fills.draw(fill, viewport: viewport, move: move, encoder) }
        }
    }

    private func bind(_ set: KeptInk.Set, _ encoder: any MTLRenderCommandEncoder) {
        var viewport = self.viewport
        encoder.setVertexBuffer(set.points, offset: 0, index: 0)
        encoder.setVertexBytes(&viewport, length: MemoryLayout<Viewport>.stride, index: 1)
        encoder.setVertexBuffer(set.discs, offset: 0, index: 3)
        // A precise cut's capsules, which the fragments inside are dropped
        // by; a set with none binds the empty one and reads nothing.
        encoder.setFragmentBuffer(set.capsules ?? pipelines.noCapsules, offset: 0, index: 0)
        encoder.setFragmentBytes(pipelines.samplePositions, length: MemoryLayout<SIMD2<Float>>.stride * 4, index: 1)
    }

    private func drawLive(_ live: Live, _ encoder: any MTLRenderCommandEncoder) {
        var viewport = self.viewport
        var color = live.color
        encoder.setRenderPipelineState(pipelines.live)
        encoder.setVertexBytes(&viewport, length: MemoryLayout<Viewport>.stride, index: 1)
        encoder.setVertexBytes(&color, length: MemoryLayout<SIMD4<Float>>.stride, index: 2)
        let settled = live.uploadStable()
        if settled > 0, let stable = live.stable {
            encoder.setVertexBuffer(stable, offset: 0, index: 0)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: settled)
        }
        if let (tail, count) = live.uploadTail(for: current) {
            encoder.setVertexBuffer(tail, offset: 0, index: 0)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: count)
        }
    }

    private func layer(_ texture: any MTLTexture, opacity: Float, _ encoder: any MTLRenderCommandEncoder) {
        var opacity = opacity
        encoder.setScissorRect(MTLScissorRect(x: 0, y: 0, width: pixelSize.width, height: pixelSize.height))
        encoder.setRenderPipelineState(pipelines.layer)
        encoder.setFragmentTexture(texture, index: 0)
        encoder.setFragmentBytes(&opacity, length: MemoryLayout<Float>.stride, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
    }

    private func drawSpot(_ spot: Spot, _ encoder: any MTLRenderCommandEncoder) {
        var viewport = self.viewport
        encoder.setRenderPipelineState(pipelines.spot)
        encoder.setVertexBytes(&viewport, length: MemoryLayout<Viewport>.stride, index: 1)
        let ring = min(spot.ringWidth, spot.radius)
        if spot.color.w > 0 {
            var color = spot.color
            var disc = Self.disc(spot.centre, spot.radius - ring)
            encoder.setVertexBytes(&disc, length: MemoryLayout<SIMD2<Float>>.stride * disc.count, index: 0)
            encoder.setVertexBytes(&color, length: MemoryLayout<SIMD4<Float>>.stride, index: 2)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: disc.count)
        }
        if ring > 0 {
            var color = spot.ringColor
            var band = Self.ring(spot.centre, outer: spot.radius, inner: spot.radius - ring)
            encoder.setVertexBytes(&band, length: MemoryLayout<SIMD2<Float>>.stride * band.count, index: 0)
            encoder.setVertexBytes(&color, length: MemoryLayout<SIMD4<Float>>.stride, index: 2)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: band.count)
        }
    }

    /// Ink is drawn on the page and nowhere else.
    private func scissor(_ encoder: any MTLRenderCommandEncoder) {
        let scale = Float(pixelSize.width) / viewport.sizePoints.x
        let from = viewport.offset + page.origin * viewport.zoom, to = from + page.sizePoints * viewport.zoom
        let x0 = max(0, from.x * scale)
        let y0 = max(0, from.y * scale)
        let x1 = min(Float(pixelSize.width), to.x * scale)
        let y1 = min(Float(pixelSize.height), to.y * scale)
        guard x1 > x0, y1 > y0 else {
            encoder.setScissorRect(MTLScissorRect(x: 0, y: 0, width: 1, height: 1))
            return
        }
        encoder.setScissorRect(MTLScissorRect(
            x: Int(x0.rounded(.down)), y: Int(y0.rounded(.down)),
            width: max(1, Int((x1 - x0).rounded(.up))), height: max(1, Int((y1 - y0).rounded(.up)))
        ).clamped(width: pixelSize.width, height: pixelSize.height))
    }

    private static func pass(msaa: any MTLTexture, resolve: any MTLTexture, clear: Bool) -> MTLRenderPassDescriptor {
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = msaa
        pass.colorAttachments[0].resolveTexture = resolve
        pass.colorAttachments[0].loadAction = clear ? .clear : .dontCare
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        pass.colorAttachments[0].storeAction = .multisampleResolve
        return pass
    }

    /// A disc as a triangle fan: 32 sides, 96 corners, well under the 4 KB
    /// `setVertexBytes` takes.
    private static func disc(_ centre: SIMD2<Float>, _ radius: Float) -> [SIMD2<Float>] {
        let sides = 32
        var corners: [SIMD2<Float>] = []
        corners.reserveCapacity(sides * 3)
        for side in 0..<sides {
            let a = Float(side) / Float(sides) * 2 * .pi
            let b = Float(side + 1) / Float(sides) * 2 * .pi
            corners.append(centre)
            corners.append(centre + radius * SIMD2(cos(a), sin(a)))
            corners.append(centre + radius * SIMD2(cos(b), sin(b)))
        }
        return corners
    }

    /// A ring as triangles: 48 sides, 288 corners, under the 4 KB
    /// `setVertexBytes` takes.
    private static func ring(_ centre: SIMD2<Float>, outer: Float, inner: Float) -> [SIMD2<Float>] {
        let sides = 48
        var corners: [SIMD2<Float>] = []
        corners.reserveCapacity(sides * 6)
        for side in 0..<sides {
            let a = Float(side) / Float(sides) * 2 * .pi
            let b = Float(side + 1) / Float(sides) * 2 * .pi
            let (ua, ub) = (SIMD2(cos(a), sin(a)), SIMD2(cos(b), sin(b)))
            corners += [centre + outer * ua, centre + inner * ua, centre + outer * ub]
            corners += [centre + outer * ub, centre + inner * ua, centre + inner * ub]
        }
        return corners
    }

    /// The backdrop as a texture: premultiplied RGBA, the image's own size.
    fileprivate static func texture(from image: CGImage, device: any MTLDevice) -> (any MTLTexture)? {
        let (width, height) = (image.width, image.height)
        guard width > 0, height > 0,
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                  data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                  space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              )
        else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let data = context.data else { return nil }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: width, height: height, mipmapped: false)
        descriptor.usage = .shaderRead
        guard let texture = device.makeTexture(descriptor: descriptor) else { return nil }
        texture.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0, withBytes: data, bytesPerRow: width * 4)
        return texture
    }
}

// MARK: - Uniforms and targets

/// One view of a page: where it looks, and all that is drawn at its size. The
/// renderer's lock guards every field but the first.
final class InkGlass: @unchecked Sendable {
    enum Purpose { case page, closeUp, audience }

    /// When a view that owes no frame stops asking for them. The one the hand
    /// is on never does, so that a stroke is never a frame late. One that is
    /// only seen does after a while, and one nobody sees at once.
    enum Rest { case never, afterAWhile, atOnce }
    /// The while, in frames: a second of a page's at 60 a second.
    static let aWhile = 60

    let purpose: Purpose
    /// The zoom window's, which shows `CompositeDetail`s of its own.
    var isCloseUp: Bool { purpose == .closeUp }
    /// Where an audience's looks from, where it is going, how large it is and
    /// when it last moved on.
    fileprivate var camera: AudienceCamera?
    fileprivate var goal: AudienceCamera?
    fileprivate var size = CGSize.zero
    fileprivate var glided: Double?
    fileprivate var viewport = Viewport(sizePoints: SIMD2(1, 1), offset: .zero, zoom: 1, pad: 0)
    fileprivate var pixelSize = (width: 1, height: 1)
    fileprivate var targets: Targets?
    fileprivate var frameOwed = true {
        didSet { if frameOwed { wake() } }
    }
    fileprivate var rest: Rest
    /// Frames asked for in a row with nothing to draw.
    fileprivate var quiet = 0
    fileprivate private(set) var isResting = false
    fileprivate var rests: (@Sendable (Bool) -> Void)?
    /// `targets` holds the page's ink as it is.
    fileprivate var layersValid = false {
        didSet { if !layersValid { fillsValid = false } }
    }
    /// `targets.fills` holds the page's fills as they are, but for those
    /// still landing.
    fileprivate var fillsValid = false
    /// `targets.under` holds the page up to the last raised layer as it is.
    fileprivate var underValid = false
    /// `targets.cover` holds what lies over the ink as it is.
    fileprivate var coverValid = false
    /// Where a board's marks fall in it (`PageUniform`).
    fileprivate var groundPitch: Float = 1, groundRadius: Float = 0, groundPixel: Float = 1
    fileprivate var groundPhase: SIMD2<Float> = .zero

    fileprivate init(_ purpose: Purpose) {
        self.purpose = purpose
        rest = purpose == .audience ? .afterAWhile : .never
    }

    fileprivate func owedNothing() {
        guard !isResting, let rests else { return }
        quiet += 1
        guard rest == .atOnce || rest == .afterAWhile && quiet >= Self.aWhile else { return }
        isResting = true
        rests(true)
    }

    fileprivate func wake() {
        quiet = 0
        guard isResting else { return }
        isResting = false
        rests?(false)
    }

    /// The page, with a board's marks where this view has them.
    fileprivate func places(_ page: PageUniform) -> PageUniform {
        var page = page
        page.groundPitch = groundPitch
        page.groundPhase = groundPhase
        page.groundPixel = groundPixel
        page.groundRadius = groundRadius
        // An audience has the page to its corners, with no line round it.
        if purpose == .audience { (page.radius, page.lineWidth, page.outline) = (0, 0, .zero) }
        return page
    }
}

/// `Viewport` in `InkShaders`.
struct Viewport: Equatable {
    var sizePoints: SIMD2<Float>
    var offset: SIMD2<Float>
    var zoom: Float
    var pad: Float
}

/// `Move` in `InkShaders`: a change of the page, as the shader applies it.
struct InkMove {
    var x: SIMD2<Float>
    var y: SIMD2<Float>
    var origin: SIMD2<Float>
    /// How much wider lines are drawn before the move: 1, and they scale
    /// with it.
    var width: Float = 1
    var pad: Float = 0

    init(_ affine: CGAffineTransform) {
        x = SIMD2(Float(affine.a), Float(affine.b))
        y = SIMD2(Float(affine.c), Float(affine.d))
        origin = SIMD2(Float(affine.tx), Float(affine.ty))
    }

    /// The same with every line as wide as it was, as `InkStroke.carried`
    /// keeps it.
    init(keepingWidth affine: CGAffineTransform) {
        self.init(affine)
        let scale = InkStroke.scale(of: affine)
        width = scale > 0 ? Float(1 / scale) : 1
    }

    /// Part of the way from this one to `other`.
    func toward(_ other: InkMove, by part: Float) -> InkMove {
        var move = self
        move.x += (other.x - x) * part
        move.y += (other.y - y) * part
        move.origin += (other.origin - origin) * part
        move.width += (other.width - width) * part
        return move
    }
}

/// Ink drawn apart from the page's: a selection being dragged, all of it by
/// one move, or being straightened, each word by its own. One set of buffers
/// whatever it is, so a word costs a draw and no more.
struct FloatingInk {
    /// One group's part of each buffer.
    struct Group {
        var pens = 0..<0, penDiscs = 0..<0
        var highlights = 0..<0, highlightDiscs = 0..<0
        var fills = 0..<0
    }

    let buffers: KeptInk.Buffers
    let groups: [Group]

    init(_ curves: [[StrokeCurve]], device: any MTLDevice) {
        var groups: [Group] = []
        var at = Group()
        for curves in curves {
            var group = Group(
                pens: at.pens.upperBound..<at.pens.upperBound, penDiscs: at.penDiscs.upperBound..<at.penDiscs.upperBound,
                highlights: at.highlights.upperBound..<at.highlights.upperBound,
                highlightDiscs: at.highlightDiscs.upperBound..<at.highlightDiscs.upperBound,
                fills: at.fills.upperBound..<at.fills.upperBound
            )
            for curve in curves {
                if curve.fill != nil { group.fills = group.fills.lowerBound..<group.fills.upperBound + 1 }
                if curve.isHighlight {
                    group.highlights = group.highlights.lowerBound..<group.highlights.upperBound + curve.points.count
                    group.highlightDiscs = group.highlightDiscs.lowerBound..<group.highlightDiscs.upperBound + curve.discs.count
                } else {
                    group.pens = group.pens.lowerBound..<group.pens.upperBound + curve.points.count
                    group.penDiscs = group.penDiscs.lowerBound..<group.penDiscs.upperBound + curve.discs.count
                }
            }
            groups.append(group)
            at = group
        }
        self.groups = groups
        buffers = KeptInk.buffers(curves.flatMap(\.self)[...], device: device)
    }
}

/// Where each group of the ink drawn apart is going, and where it was when it
/// set off.
struct FloatingMoves {
    private var to: [InkMove]
    private var from: [InkMove] = []
    private var began = 0.0, lasts = 0.0

    init(_ count: Int) { to = Array(repeating: InkMove(.identity), count: count) }

    var count: Int { to.count }
    var isEmpty: Bool { to.isEmpty }

    /// Sets each group off to `moves` from wherever it is at `now`.
    mutating func move(to moves: [InkMove], over seconds: Double, at now: Double) {
        TNPrecondition.require(moves.count == to.count, "\(moves.count) moves for \(to.count) groups of ink")
        from = seconds > 0 ? self.moves(at: now) : []
        to = moves
        (began, lasts) = (now, seconds)
    }

    func isMoving(at now: Double) -> Bool { !from.isEmpty && now < began + lasts }

    func moves(at now: Double) -> [InkMove] {
        guard isMoving(at: now) else { return to }
        let left = 1 - max(0, now - began) / lasts
        let part = Float(1 - left * left * left)
        return zip(from, to).map { $0.toward($1, by: part) }
    }
}

/// `Page` in `InkShaders`.
struct PageUniform {
    var sizePoints: SIMD2<Float>
    var radius: Float
    var lineWidth: Float
    var paper: SIMD4<Float>
    var outline: SIMD4<Float>
    var hasBackdrop: UInt32
    var hasDetail: UInt32 = 0
    var hasTransform: UInt32 = 0, hasAbove: UInt32 = 0
    /// Where the detail reaches, in page points: x, y, width, height.
    var detail: SIMD4<Float> = .zero
    var imageX: SIMD4<Float> = .zero
    var imageY: SIMD4<Float> = .zero
    /// The size, across and down, of a moving picture with a side pulled out
    /// or in, and the one it was drawn at. `imageX.w` is how much of its far
    /// ends keeps its size, and nothing for a picture that is whole.
    var slice: SIMD4<Float> = .zero
    /// A board's marks: their colour, how far apart they are and how far
    /// the first is from the view's corner, their half width and a pixel,
    /// all in screen points.
    var mark: SIMD4<Float> = .zero
    var origin: SIMD2<Float> = .zero
    var groundPhase: SIMD2<Float> = .zero
    var groundPitch: Float = 1
    var groundRadius: Float = 0
    var groundPixel: Float = 1
    var ground: UInt32 = 0

    static let dots: UInt32 = 1, grid: UInt32 = 2

    static let blank = PageUniform(
        sizePoints: SIMD2(1, 1), radius: 0, lineWidth: 0, paper: SIMD4(1, 1, 1, 1), outline: .zero, hasBackdrop: 0
    )
}

/// `Sheet` in `InkShaders`.
struct SheetUniform {
    /// Where the picture lies, in page points: x, y, width, height.
    var rect: SIMD4<Float>
    var detail: SIMD4<Float> = .zero
    var hasDetail: UInt32 = 0
    var hasTransform: UInt32 = 0, hasBelow: UInt32 = 0
    var pad: UInt32 = 0
}

private extension PageUniform {
    var rect: PageRect { PageRect(x: Double(origin.x), y: Double(origin.y), width: Double(sizePoints.x), height: Double(sizePoints.y)) }
}

private extension PageRect {
    var simd: SIMD4<Float> { SIMD4(Float(x), Float(y), Float(width), Float(height)) }
}

/// Part of a picture of the page again, at more pixels, on the GPU.
private struct Sharper {
    let image: CGImage
    let texture: any MTLTexture
    /// Where it reaches, in page points.
    let rect: PageRect

    init?(_ image: CGImage, _ rect: PageRect, reusing old: Sharper?, device: any MTLDevice) {
        guard let texture = old?.image === image ? old?.texture : InkRenderer.texture(from: image, device: device) else { return nil }
        self.image = image
        self.texture = texture
        self.rect = rect
    }
}

/// The layers raised at one time, on the GPU.
private struct Sheet {
    let picture: RaisedPicture
    let texture: any MTLTexture
    /// The same picture again at the screen's pixels, where the detail
    /// reaches, and at the zoom window's.
    var detail: Sharper?
    var closeUp: Sharper?

    /// The times `sheets`, lowest first, are raised at: a stretch of ink
    /// lies beneath each, and none between two raised at one.
    static func times(of sheets: [Sheet]) -> [Int64] {
        sheets.reduce(into: []) { if $0.last != $1.picture.raised { $0.append($1.picture.raised) } }
    }
}

/// `MovingLayers` on the GPU.
private struct MovingPicture {
    let layers: MovingLayers
    private(set) var image: any MTLTexture
    /// Where `image` lies before it moves.
    private var rest: CGAffineTransform
    /// It was drawn again, so nothing is left to stretch.
    private var isRedrawn = false
    let below: (any MTLTexture)?
    let above: (any MTLTexture)?
    /// Page space onto the image's unit square where the drag has it, or nil
    /// while the page's own picture shows the layers.
    var placed: (x: SIMD4<Float>, y: SIMD4<Float>)?
    private var slice = SIMD4<Float>.zero

    init?(_ layers: MovingLayers, device: any MTLDevice) {
        guard let image = InkRenderer.texture(from: layers.image, device: device) else { return nil }
        self.layers = layers
        self.image = image
        rest = layers.rest.affine
        below = layers.below.flatMap { InkRenderer.texture(from: $0, device: device) }
        above = layers.above.flatMap { InkRenderer.texture(from: $0, device: device) }
        guard (layers.below == nil) == (below == nil), (layers.above == nil) == (above == nil) else { return nil }
    }

    /// A move that leaves nothing to see keeps the place it had.
    mutating func move(by move: CGAffineTransform?) {
        guard let move else { placed = nil; return }
        let pulled = isRedrawn ? nil : layers.paper.flatMap { Pulled($0, by: move) }
        guard let inverse = PageSpaceTransform(pulled?.place ?? rest.concatenating(move)).inverted else { return }
        placed = (
            SIMD4(Float(inverse.a), Float(inverse.c), Float(inverse.tx), Float(pulled?.end ?? 0)),
            SIMD4(Float(inverse.b), Float(inverse.d), Float(inverse.ty), 0)
        )
        slice = pulled?.slice ?? .zero
    }

    mutating func show(_ texture: any MTLTexture, at place: PageSpaceTransform, by move: CGAffineTransform) {
        image = texture
        rest = place.affine.concatenating(move.inverted())
        isRedrawn = true
        self.move(by: move)
    }

    /// A sticky note one side of which is being pulled: its paper longer or
    /// shorter, with its corners, its shadow and its words the size they are.
    private struct Pulled {
        /// The unit square of the picture as it is pulled, onto the page.
        let place: CGAffineTransform
        /// The size the picture has now and the one it was drawn at, in the
        /// note's points: `Page.slice` in `InkShaders`.
        let slice: SIMD4<Float>
        /// How much of the picture's far ends keeps its size.
        let end: Double

        /// Nil when it is as much longer as it is wider, a note made larger.
        init?(_ paper: MovingLayers.Paper, by move: CGAffineTransform) {
            let from = PageSpaceTransform(paper.toPage).unitExtents, to = PageSpaceTransform(paper.toPage.concatenating(move)).unitExtents
            let across = to.width / from.width, down = to.height / from.height
            guard across > 0, down > 0, abs(across - down) > 1e-6 * max(across, down) else { return nil }
            let picture = paper.picture
            let size = (width: picture.width + paper.width * (across - 1), height: picture.height + paper.height * (down - 1))
            place = CGAffineTransform(scaleX: size.width, y: size.height).concatenating(CGAffineTransform(translationX: picture.x, y: picture.y))
                .concatenating(CGAffineTransform(scaleX: 1 / across, y: 1 / down)).concatenating(paper.toPage).concatenating(move)
            slice = SIMD4(Float(size.width), Float(size.height), Float(picture.width), Float(picture.height))
            end = picture.x + picture.width - paper.width + StickyNote.margin
        }
    }

    func place(in page: inout PageUniform) {
        guard let placed else { return }
        page.hasTransform = 1
        page.hasAbove = above == nil ? 0 : 1
        page.imageX = placed.x
        page.imageY = placed.y
        page.slice = slice
    }
}

private struct Targets {
    /// The samples every pass draws into, resolved into its own target.
    let msaa: any MTLTexture
    let highlights: any MTLTexture
    let pens: any MTLTexture
    /// A live highlight over the page's highlights, and the backdrop's
    /// stand-in until one lands.
    let scratch: any MTLTexture
    /// Everything up to the topmost raised layer, while the page has one,
    /// and the highlights beneath each that has some beneath it: a board can
    /// have a great many raised, and each of these is as large as the screen.
    private(set) var under: (any MTLTexture)?
    private(set) var underHighlights: [Int: any MTLTexture] = [:]
    /// What lies over the ink, while the page has any such.
    private(set) var cover: (any MTLTexture)?
    /// The page's fills, while it has any, those being dragged or landing,
    /// while there are any, and the stencil they are drawn by.
    private(set) var fills: (any MTLTexture)?
    private var underFills: [Int: any MTLTexture] = [:]
    fileprivate(set) var looseFills: (any MTLTexture)?
    private(set) var stencil: (any MTLTexture)?
    /// The laser's light, while there is any.
    private(set) var laser: (any MTLTexture)?

    mutating func holdLaser(device: any MTLDevice) { if laser == nil { laser = layer(device: device) } }
    mutating func dropLaser() { laser = nil }

    private func layer(device: any MTLDevice) -> any MTLTexture {
        Self.texture(device: device, width: pens.width, height: pens.height, samples: 1, usage: [.renderTarget, .shaderRead], storage: .private)
    }

    mutating func holdUnder(highlighted parts: Set<Int>, device: any MTLDevice) {
        if under == nil { under = layer(device: device) }
        underHighlights = underHighlights.filter { parts.contains($0.key) }
        for part in parts where underHighlights[part] == nil { underHighlights[part] = layer(device: device) }
    }

    private mutating func holdStencil(device: any MTLDevice) {
        guard stencil == nil else { return }
        stencil = Self.texture(
            device: device, width: pens.width, height: pens.height, samples: msaa.sampleCount, usage: .renderTarget, storage: msaa.storageMode,
            format: FillPipelines.stencilFormat
        )
    }

    mutating func holdFills(device: any MTLDevice) {
        holdStencil(device: device)
        if fills == nil { fills = layer(device: device) }
    }

    mutating func holdUnderFills(beneath part: Int, device: any MTLDevice) -> any MTLTexture {
        holdStencil(device: device)
        if let held = underFills[part] { return held }
        let made = layer(device: device)
        underFills[part] = made
        return made
    }

    mutating func holdLooseFills(device: any MTLDevice) {
        holdStencil(device: device)
        if looseFills == nil { looseFills = layer(device: device) }
    }

    mutating func dropFills() {
        fills = nil
        underFills = [:]
        looseFills = nil
        stencil = nil
    }

    mutating func holdCover(device: any MTLDevice) {
        if cover == nil { cover = layer(device: device) }
    }

    mutating func dropCover() { cover = nil }

    mutating func dropUnder() {
        under = nil
        underHighlights = [:]
        underFills = [:]
    }

    private static func texture(
        device: any MTLDevice, width: Int, height: Int, samples: Int, usage: MTLTextureUsage, storage: MTLStorageMode,
        format: MTLPixelFormat = InkRenderer.pixelFormat
    ) -> any MTLTexture {
        let descriptor = MTLTextureDescriptor()
        descriptor.textureType = samples > 1 ? .type2DMultisample : .type2D
        descriptor.pixelFormat = format
        descriptor.width = max(1, width)
        descriptor.height = max(1, height)
        descriptor.sampleCount = samples
        descriptor.usage = usage
        descriptor.storageMode = storage
        guard let texture = device.makeTexture(descriptor: descriptor) else {
            TNPrecondition.fail("could not make a \(width)x\(height) canvas texture")
        }
        return texture
    }

    init(device: any MTLDevice, width: Int, height: Int, sampleCount: Int) {
        func texture(samples: Int, usage: MTLTextureUsage, storage: MTLStorageMode) -> any MTLTexture {
            Self.texture(device: device, width: width, height: height, samples: samples, usage: usage, storage: storage)
        }
        #if targetEnvironment(simulator)
        let transient = MTLStorageMode.private
        #else
        // Lives only in the GPU's tile memory: every pass resolves its
        // samples straight into its target and never writes them out.
        let transient = MTLStorageMode.memoryless
        #endif
        msaa = texture(samples: sampleCount, usage: .renderTarget, storage: transient)
        highlights = texture(samples: 1, usage: [.renderTarget, .shaderRead], storage: .private)
        pens = texture(samples: 1, usage: [.renderTarget, .shaderRead], storage: .private)
        scratch = texture(samples: 1, usage: [.renderTarget, .shaderRead], storage: .private)
    }
}

private extension MTLScissorRect {
    func clamped(width: Int, height: Int) -> MTLScissorRect {
        let x = min(self.x, max(0, width - 1)), y = min(self.y, max(0, height - 1))
        return MTLScissorRect(x: x, y: y, width: max(1, min(self.width, width - x)), height: max(1, min(self.height, height - y)))
    }
}

// MARK: - Kept ink on the GPU

/// `CurvePoint` in `InkShaders`.
struct CurvePoint {
    var x: Float
    var y: Float
    var r: Float
    var rgba: UInt32
    /// `last` and `disc`, and above `cutShift` how many capsules carve
    /// the point.
    var flags: UInt32
    /// The first of them, in its set's capsules.
    var cutFirst: UInt32 = 0

    static let last: UInt32 = 1
    static let disc: UInt32 = 2
    static let cutShift: UInt32 = 8

    var cutCount: UInt32 { flags >> Self.cutShift }
}

/// `Capsule` in `InkShaders`: one move of a precise erase, on the page.
struct CutCapsule {
    var ax: Float
    var ay: Float
    var bx: Float
    var by: Float
    var r: Float
}

/// One kept stroke's curve points, on the page, and which of them carry a
/// disc. Built once per stroke: a stroke never changes.
///
/// The engine draws a stroke as a disc at every curve point and a quad
/// between neighbours. Curve points lie a fraction of a point apart, so
/// along most of a line a disc adds nothing the two quads either side of
/// it have not drawn. A disc is drawn where it adds more than `slack`:
/// at a piece's ends, where the line turns, and where the width changes
/// fast enough for the disc to bulge past the quads.
///
/// A fill has no curve, and `fill` in its place.
struct StrokeCurve {
    let isHighlight: Bool
    let fill: FillShape?
    let points: [CurvePoint]
    /// Indexes into `points`.
    let discs: [UInt32]
    /// What carves the points, on the page; each point's `cutFirst` counts
    /// from the first of these.
    let capsules: [CutCapsule]

    /// Page points: a fifth of a pixel at the deepest zoom.
    static let slack: Float = 0.01

    /// In the colour the page's appearance draws the stroke's pen in: the
    /// one function the renderer asks too, so the canvas and a thumbnail
    /// cannot disagree about it.
    init(_ stroke: InkStroke, appearance: PageAppearance) {
        isHighlight = stroke.pen.kind.isHighlighter
        fill = stroke.isFill ? FillShape(stroke, appearance: appearance) : nil
        guard stroke.isVisible, !stroke.isFill else {
            points = []
            discs = []
            capsules = []
            return
        }
        let rgba = appearance.draws(stroke.pen).rgba
        let affine = stroke.transform.affine
        let moved = stroke.transform != .identity
        let scale = Float(sqrt(abs(affine.a * affine.d - affine.b * affine.c)))
        let onPage = { (x: Float, y: Float) -> (Float, Float) in
            guard moved else { return (x, y) }
            let p = CGPoint(x: Double(x), y: Double(y)).applying(affine)
            return (Float(p.x), Float(p.y))
        }
        let shape = stroke.drawn
        var points: [CurvePoint] = []
        var discs: [UInt32] = []
        for (index, piece) in shape.pieces.enumerated() {
            let first = points.count
            let cuts = shape.cuts?[index]
            for (k, knot) in piece.enumerated() {
                let (x, y) = onPage(knot.x, knot.y)
                var point = CurvePoint(x: x, y: y, r: moved ? knot.r * scale : knot.r, rgba: rgba, flags: 0)
                if let cut = cuts?[k] {
                    point.flags = cut.count << CurvePoint.cutShift
                    point.cutFirst = cut.first
                }
                points.append(point)
            }
            let last = points.count - 1
            points[last].flags |= CurvePoint.last
            for i in first...last where i == first || i == last || Self.needsDisc(points, at: i) {
                points[i].flags |= CurvePoint.disc
                discs.append(UInt32(i))
            }
        }
        self.points = points
        self.discs = discs
        capsules = shape.capsules.map { capsule in
            let (ax, ay) = onPage(capsule.ax, capsule.ay)
            let (bx, by) = onPage(capsule.bx, capsule.by)
            return CutCapsule(ax: ax, ay: ay, bx: bx, by: by, r: moved ? capsule.r * scale : capsule.r)
        }
    }

    /// Whether the disc at `i` reaches past the quads either side of it:
    /// by about r·θ on the outside of a turn of θ, and by about r·k²/2
    /// where the width changes by k for each point along the line.
    private static func needsDisc(_ points: [CurvePoint], at i: Int) -> Bool {
        let (a, b, c) = (points[i - 1], points[i], points[i + 1])
        let (ux, uy) = (b.x - a.x, b.y - a.y)
        let (vx, vy) = (c.x - b.x, c.y - b.y)
        let lu = (ux * ux + uy * uy).squareRoot(), lv = (vx * vx + vy * vy).squareRoot()
        guard lu > 1e-6, lv > 1e-6 else { return true }
        let cosine = max(-1, min(1, (ux * vx + uy * vy) / (lu * lv)))
        if b.r * acos(cosine) > slack { return true }
        let k = max(abs(b.r - a.r) / lu, abs(c.r - b.r) / lv)
        return b.r * k * k / 2 > slack
    }
}

/// A page's kept strokes on the GPU, in runs of strokes in page order:
/// each run one buffer for its highlights and one for its other pens, each
/// with the points that carry a disc. A change to a stroke builds its run
/// again and leaves the rest, so an erase over a page dense with ink costs
/// the run it is in, not the page.
struct KeptInk {
    struct Set {
        let points: any MTLBuffer
        let pointCount: Int
        let discs: (any MTLBuffer)?
        let discCount: Int
        /// Nil when no precise cut reaches any of the set's strokes.
        let capsules: (any MTLBuffer)?
    }

    struct Buffers {
        let pens: Set?
        let highlights: Set?
        let fills: [FillMesh]
    }

    /// Strokes in page order and their buffers. The run holds its strokes,
    /// so no stroke it was built from can be freed and another take its
    /// identity while it is kept.
    struct Run {
        let strokes: [InkStroke]
        let buffers: Buffers
        /// Where its ink lies, in page points.
        let bounds: CGRect

        var hasFills: Bool { !buffers.fills.isEmpty }
    }

    /// The ink above every raised layer, which is all of it on a page with
    /// none.
    var runs: [Run] = []
    /// The ink beneath each raised layer and above the one before it,
    /// lowest first.
    var lower: [[Run]] = []
    var floating: FloatingInk?
    /// The same for what is on a sticky note, for each stretch of `lower`.
    var floats: [FloatingInk?] = []
    var moves = FloatingMoves(0)
    var floatsAmongSheets: Bool { floats.contains { $0 != nil } }

    var hasHighlights: Bool { runs.contains { $0.buffers.highlights != nil } }
    /// Any at all, those beneath the raised layers and those being dragged
    /// too.
    var hasFills: Bool { runs.contains(where: \.hasFills) || lower.contains { $0.contains(where: \.hasFills) } || (floats + [floating]).contains { $0?.buffers.fills.isEmpty == false } }

    init() {}

    /// A run ends after a stroke whose identity's last byte is a multiple
    /// of `runLength`, so the boundaries belong to the strokes and not to
    /// where they sit: a stroke added or taken away moves only its own run's.
    /// A run is cut at `longestRun` whatever the identities say.
    static let runLength: UInt8 = 16
    static let longestRun = 64

    /// The runs of `strokes`, whose curves are `curves`, keeping every run
    /// of `previous` that holds the very same strokes.
    static func runs(of strokes: [InkStroke], curves: [StrokeCurve], reusing previous: [Run], device: any MTLDevice) -> [Run] {
        TNPrecondition.require(strokes.count == curves.count, "\(strokes.count) strokes and \(curves.count) curves")
        var byFirst: [ObjectIdentifier: Run] = [:]
        for run in previous { if let first = run.strokes.first { byFirst[ObjectIdentifier(first)] = run } }
        var runs: [Run] = []
        var start = 0
        while start < strokes.count {
            var end = start + 1
            while end < strokes.count, end - start < longestRun, strokes[end - 1].id.raw.uuid.15 % runLength != 0 { end += 1 }
            let slice = strokes[start..<end]
            if let old = byFirst[ObjectIdentifier(strokes[start])], old.strokes.count == slice.count,
               zip(old.strokes, slice).allSatisfy({ $0 === $1 }) {
                runs.append(old)
            } else {
                runs.append(Run(
                    strokes: Array(slice), buffers: buffers(curves[start..<end], device: device),
                    bounds: slice.reduce(CGRect.null) { $0.union($1.bounds) }
                ))
            }
            start = end
        }
        return runs
    }

    /// One set of buffers for `curves`, drawn in their order.
    static func buffers(_ curves: ArraySlice<StrokeCurve>, device: any MTLDevice) -> Buffers {
        var pens: [CurvePoint] = [], penDiscs: [UInt32] = [], penCapsules: [CutCapsule] = []
        var highlights: [CurvePoint] = [], highlightDiscs: [UInt32] = [], highlightCapsules: [CutCapsule] = []
        for curve in curves where !curve.points.isEmpty {
            if curve.isHighlight {
                Self.append(curve, to: &highlights, discs: &highlightDiscs, capsules: &highlightCapsules)
            } else {
                Self.append(curve, to: &pens, discs: &penDiscs, capsules: &penCapsules)
            }
        }
        return Buffers(
            pens: Self.set(pens, penDiscs, penCapsules, device: device),
            highlights: Self.set(highlights, highlightDiscs, highlightCapsules, device: device),
            fills: curves.compactMap(\.fill).map { FillMesh($0, device: device) }
        )
    }

    private static func append(_ curve: StrokeCurve, to points: inout [CurvePoint], discs: inout [UInt32], capsules: inout [CutCapsule]) {
        let offset = UInt32(points.count)
        if curve.capsules.isEmpty {
            points.append(contentsOf: curve.points)
        } else {
            let first = UInt32(capsules.count)
            capsules.append(contentsOf: curve.capsules)
            points.append(contentsOf: curve.points.map { point in
                var point = point
                point.cutFirst += first
                return point
            })
        }
        discs.append(contentsOf: curve.discs.map { $0 + offset })
    }

    private static func set(_ points: [CurvePoint], _ discs: [UInt32], _ capsules: [CutCapsule], device: any MTLDevice) -> Set? {
        guard !points.isEmpty else { return nil }
        guard let pointBuffer = device.makeBuffer(bytes: points, length: points.count * MemoryLayout<CurvePoint>.stride, options: .storageModeShared) else {
            TNPrecondition.fail("could not keep \(points.count) curve points")
        }
        let discBuffer = discs.isEmpty ? nil : device.makeBuffer(bytes: discs, length: discs.count * MemoryLayout<UInt32>.stride, options: .storageModeShared)
        let capsuleBuffer = capsules.isEmpty ? nil : device.makeBuffer(bytes: capsules, length: capsules.count * MemoryLayout<CutCapsule>.stride, options: .storageModeShared)
        return Set(points: pointBuffer, pointCount: points.count, discs: discBuffer, discCount: discBuffer == nil ? 0 : discs.count, capsules: capsuleBuffer)
    }
}

// MARK: - The live stroke

/// The stroke under the Pencil and the buffers its triangles go into.
private final class Live {
    private(set) var stroke: LiveStroke
    let color: SIMD4<Float>
    private let device: any MTLDevice
    private(set) var stable: (any MTLBuffer)?
    private var stableUploaded = 0
    /// Three for each view of the page, made as they are first drawn from.
    private var tails: [ObjectIdentifier: [(any MTLBuffer)?]] = [:]
    private var tailSlots: [ObjectIdentifier: Int] = [:]

    /// `drawn` is the pen's colour as the page draws it, the colour the
    /// stroke lands in.
    init(stroke: LiveStroke, color drawn: RGBA8, device: any MTLDevice) {
        self.stroke = stroke
        self.device = device
        // A highlighter's colour is opaque here: its opacity is laid on with
        // the page's highlights.
        color = SIMD4(Float(drawn.red) / 255, Float(drawn.green) / 255, Float(drawn.blue) / 255, 1)
    }

    /// Another stroke in this one's place. The stable buffer is dropped
    /// rather than written over, since a frame may still be drawing from it;
    /// the tails rotate, so they are safe to keep.
    func restart(_ next: LiveStroke) {
        stroke = next
        stable = nil
        stableUploaded = 0
    }

    /// Copies only the stable vertices added since the last frame.
    func uploadStable() -> Int {
        stroke.withStable { vertices, count in
            guard let vertices, count > 0 else { return 0 }
            if count > stableUploaded {
                let stride = LiveStroke.vertexStride
                let buffer = ensure(&stable, holds: count, keeping: stableUploaded)
                (buffer.contents() + stableUploaded * stride)
                    .copyMemory(from: vertices + stableUploaded * stride, byteCount: (count - stableUploaded) * stride)
                stableUploaded = count
            }
            return count
        }
    }

    /// The tail goes into the next of three buffers, so a frame the GPU is
    /// still drawing never has its vertices overwritten.
    func uploadTail(for glass: InkGlass) -> (any MTLBuffer, Int)? {
        let view = ObjectIdentifier(glass)
        return stroke.withTail { vertices, count in
            guard let vertices, count > 0 else { return nil }
            let slot = (tailSlots[view, default: 0] + 1) % 3
            tailSlots[view] = slot
            let buffer = ensure(&tails[view, default: [nil, nil, nil]][slot], holds: count, keeping: 0)
            buffer.contents().copyMemory(from: vertices, byteCount: count * LiveStroke.vertexStride)
            return (buffer, count)
        }
    }

    /// A view that has gone, whose place in memory another may take.
    func forget(_ glass: InkGlass) {
        tails[ObjectIdentifier(glass)] = nil
        tailSlots[ObjectIdentifier(glass)] = nil
    }

    private func ensure(_ slot: inout (any MTLBuffer)?, holds vertices: Int, keeping kept: Int) -> any MTLBuffer {
        let stride = LiveStroke.vertexStride
        if let buffer = slot, buffer.length >= vertices * stride { return buffer }
        let length = max(vertices * 2, 16 * 1024) * stride
        guard let grown = device.makeBuffer(length: length, options: .storageModeShared) else {
            TNPrecondition.fail("could not make a \(length)-byte vertex buffer")
        }
        if let old = slot, kept > 0 {
            grown.contents().copyMemory(from: old.contents(), byteCount: kept * stride)
        }
        slot = grown
        return grown
    }
}

// MARK: - Pipelines

/// The pipelines, made once per device: every canvas shares them.
private final class Pipelines: @unchecked Sendable {
    let live: any MTLRenderPipelineState
    let quads: any MTLRenderPipelineState
    let discs: any MTLRenderPipelineState
    let layer: any MTLRenderPipelineState
    let page: any MTLRenderPipelineState
    let sheet: any MTLRenderPipelineState
    let spot: any MTLRenderPipelineState
    let laser: any MTLRenderPipelineState
    let typed: any MTLRenderPipelineState
    let fills: FillPipelines
    /// Bound where a set has no capsules, which the shader then never reads.
    let noCapsules: any MTLBuffer
    /// Where the four samples of a pixel lie, from its corner, as the device
    /// places them: a precise cut is tested at each.
    let samplePositions: [SIMD2<Float>]

    private static let made = Mutex<[ObjectIdentifier: Pipelines]>([:])

    static func shared(for device: any MTLDevice) -> Pipelines {
        made.withLock { made in
            if let pipelines = made[ObjectIdentifier(device)] { return pipelines }
            let pipelines = Pipelines(device: device)
            made[ObjectIdentifier(device)] = pipelines
            return pipelines
        }
    }

    private init(device: any MTLDevice) {
        let library: any MTLLibrary
        do {
            library = try device.makeLibrary(source: InkShaders.source, options: nil)
        } catch {
            TNPrecondition.fail("the canvas's shaders did not compile: \(error)")
        }
        func pipeline(_ vertex: String, _ fragment: String, blended: Bool, strongest: Bool = false) -> any MTLRenderPipelineState {
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = library.makeFunction(name: vertex)
            descriptor.fragmentFunction = library.makeFunction(name: fragment)
            descriptor.colorAttachments[0].pixelFormat = InkRenderer.pixelFormat
            descriptor.rasterSampleCount = 4
            if blended, let colour = descriptor.colorAttachments[0] {
                // Premultiplied "over".
                colour.isBlendingEnabled = true
                colour.sourceRGBBlendFactor = .one
                colour.destinationRGBBlendFactor = .oneMinusSourceAlpha
                colour.sourceAlphaBlendFactor = .one
                colour.destinationAlphaBlendFactor = .oneMinusSourceAlpha
                if strongest { (colour.rgbBlendOperation, colour.alphaBlendOperation) = (.max, .max) }
            }
            do {
                return try device.makeRenderPipelineState(descriptor: descriptor)
            } catch {
                TNPrecondition.fail("canvas pipeline \(vertex)/\(fragment): \(error)")
            }
        }
        live = pipeline("liveVertex", "inkFragment", blended: true)
        quads = pipeline("quadVertex", "keptFragment", blended: true)
        discs = pipeline("discVertex", "keptFragment", blended: true)
        layer = pipeline("layerVertex", "layerFragment", blended: true)
        page = pipeline("pageVertex", "pageFragment", blended: true)
        sheet = pipeline("pageVertex", "sheetFragment", blended: true)
        spot = pipeline("spotVertex", "inkFragment", blended: true)
        typed = pipeline("typedVertex", "typedFragment", blended: true)
        laser = pipeline("laserVertex", "laserFragment", blended: true, strongest: true)
        guard let none = device.makeBuffer(length: MemoryLayout<CutCapsule>.stride, options: .storageModeShared) else {
            TNPrecondition.fail("could not make the canvas's empty capsule buffer")
        }
        noCapsules = none
        let positions = device.getDefaultSamplePositions(sampleCount: 4)
        TNPrecondition.require(positions.count == 4, "the device placed \(positions.count) samples for four")
        samplePositions = positions.map { SIMD2($0.x, $0.y) }
        fills = FillPipelines(device: device, library: library, samplePositions: samplePositions)
    }
}
