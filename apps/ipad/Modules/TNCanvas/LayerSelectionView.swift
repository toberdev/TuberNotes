import TNCore
import TNModel
import UIKit

/// The selected object's frame: a border, its handles, a rotate control,
/// and one pan recognizer whose mode is decided at
/// `.began` by where it landed. Locked, it is the border and a lock badge:
/// no handles, no drag, and the menu offers Unlock and nothing else. Around
/// a link or a text box it is the border alone, and every drag moves.
///
/// With no layer of its own it is round everything a lasso took, once
/// Resize is chosen: the same corners and rotate control, with no sides to
/// stretch, since handwriting pulled one way is nobody's handwriting.
///
/// Images and ink move in the page renderer under this frame, at their
/// original depth. The frame sends a new placement for each preview frame
/// and reports the finished transform once. A frame being moved is its
/// border alone, so nothing hides what it is being lined up with.
///
/// Framed in page space as a subview of the page's overlay, like
/// `TextEditingView`. The overlay is placed on every scroll and zoom tick, as
/// a change of frame, not a draw, so the frame pans and zooms with the page.
@MainActor
final class LayerSelectionView: UIView {
    /// Which corner a drag grabbed, in unit-square coordinates.
    enum Corner: CaseIterable {
        case topLeft, topRight, bottomLeft, bottomRight

        /// The corner's position in the source unit square.
        var unit: (u: Double, v: Double) {
            switch self {
            case .topLeft: (0, 0)
            case .topRight: (1, 0)
            case .bottomLeft: (0, 1)
            case .bottomRight: (1, 1)
            }
        }

        var opposite: Corner {
            switch self {
            case .topLeft: .bottomRight
            case .topRight: .bottomLeft
            case .bottomLeft: .topRight
            case .bottomRight: .topLeft
            }
        }
    }

    /// What the pan in flight is doing. Fixed at `.began` by where the touch
    /// landed, so a drag that wanders over a handle does not change meaning
    /// halfway through.
    private enum DragMode {
        /// Where the hand has it, before it is lined up with anything.
        case move(PageSpaceTransform)
        case scale(Corner, offset: CGPoint)
        case stretch(Side, offset: CGPoint)
        case rotate(startTouchAngle: Double, startRotation: Double)
        /// A shape's corner, which goes where the hand does: longer and taller
        /// each as far as that is.
        case reshape(Corner, offset: CGPoint)
        case arrow(ArrowPull, offset: CGPoint)
        /// A table's row, column or line.
        case table
    }

    /// What of an arrow a drag has: a new one's far end, out of the side of a
    /// shape, or either end of one that is there.
    enum ArrowPull: Equatable {
        case side(ShapeSide)
        case end(ArrowEnd.Which)

        var isNew: Bool { if case .side = self { true } else { false } }
    }

    enum Side: CaseIterable {
        case top, right, bottom, left

        var unit: (u: Double, v: Double) {
            switch self {
            case .top: (0.5, 0)
            case .right: (1, 0.5)
            case .bottom: (0.5, 1)
            case .left: (0, 0.5)
            }
        }

        var horizontal: Bool { self == .left || self == .right }
    }

    /// The object it is round, or nil for a lasso's content.
    let layerID: LayerID?
    private var isRegion: Bool { layerID == nil }

    /// The placement the notebook holds, restated by every `setLayers`.
    private(set) var accepted: PageSpaceTransform
    /// The placement this drag is building. The frame shows `working` and
    /// reports it once, at the pan's end.
    private(set) var working: PageSpaceTransform

    let panRecognizer = UIPanGestureRecognizer()
    let tapRecognizer = UITapGestureRecognizer()

    /// The pan ended; `working` is the whole transform to report. One report
    /// per drag, by construction.
    var onMenuRequested: (@MainActor () -> Void)?
    var onDragEnded: (@MainActor (PageSpaceTransform) -> Void)?
    var onDragChanged: (@MainActor (PageSpaceTransform) -> Void)?
    /// Where a move comes to rest for where the hand has it: the page's,
    /// which knows what else is on it to line up with.
    var align: (@MainActor (PageSpaceTransform) -> PageSpaceTransform)?
    /// A turn came upright, or a quarter from it.
    var onSettled: (@MainActor () -> Void)?
    /// Delete, chosen from the frame's edit menu.
    var onDeleteRequested: (@MainActor () -> Void)?
    /// Move up, down, left or right, from VoiceOver.
    var onNudged: (@MainActor (CGVector) -> Void)?
    /// Lock or Unlock, chosen from the same menu; the value is the one asked
    /// for. The frame changes nothing itself: the composite that answers
    /// restates the flag through `setLocked`.
    var onLockRequested: (@MainActor (Bool) -> Void)?
    /// Keep as text, from a note's menu.
    var onKeepRequested: (@MainActor () -> Void)?
    var onRemoveBackgroundRequested: (@MainActor () -> Void)?
    var onCropRequested: (@MainActor () -> Void)?
    /// An arrow is being drawn, with its end at a point of the page, and was
    /// let go there.
    var onArrowDragged: (@MainActor (ArrowPull, CGPoint) -> Void)?
    /// Nowhere, when the drag was taken away.
    var onArrowEnded: (@MainActor (ArrowPull, CGPoint?) -> Void)?
    /// The linked words the press that picked this text up was on.
    var link: TouchedLink?
    var onLinkChosen: (@MainActor (TouchedLink, LinkTouch) -> Void)?

    /// The frame is round one of the assistant's notes, whose menu is Keep
    /// as text and Dismiss: a note is not locked, and dismissing is its
    /// delete.
    let isNote: Bool

    /// The flag the notebook holds, restated by every `setLayers`.
    private(set) var isLocked: Bool

    /// The layer is placed by a rect, which this frame only moves, so it has
    /// no handle and no knob. A text box's size changes only in its text
    /// session.
    let movesOnly: Bool
    let isImage: Bool
    /// Each side can be pulled by itself: an image's and a strip of tape's.
    let hasSides: Bool
    /// Square corners over a bare border, with the rotate control beneath,
    /// round an image and a resized lasso.
    private var hasCorners: Bool { hasSides || isRegion || shape != nil || table != nil }
    /// The size of an open sticky note's paper, in its own points: the box
    /// follows its corners.
    var paper: CGSize? { didSet { if paper != oldValue { setNeedsLayout() } } }
    /// The shape or the arrow it is round, as the notebook has it. A shape has
    /// a dot on each side, which an arrow is drawn from, and an arrow has one
    /// at each end and no box.
    var drawn: Layer? { didSet { if drawn != oldValue { setNeedsLayout() } } }
    private var shape: ShapeLayer? { drawn?.shape }
    /// The table it is round, as the notebook has it: its rows and columns have
    /// grips of their own.
    var table: Layer? {
        didSet {
            guard table != oldValue else { return }
            if let places = table.flatMap(TablePlaces.init) { tableFrame?.table = places }
            setNeedsLayout()
        }
    }
    private var tableFrame: TableFrame?
    /// The row or the column that is picked, whose buttons the toolbar has.
    var picked: TablePart? {
        get { tableFrame?.picked }
        set {
            tableFrame?.picked = newValue
            setNeedsLayout()
        }
    }
    /// A row or a column was picked, or let go; a cell tapped; the table
    /// changed.
    var onPicked: (@MainActor () -> Void)?
    var onCellTapped: (@MainActor (TableCell, CGPoint) -> Void)?
    var onTableDragged: (@MainActor () -> Void)?
    var onTableEdited: (@MainActor (TableEdit?) -> Void)?
    private var arrow: ArrowLayer? { drawn?.arrow }
    /// Whether the Pencil has a tool in hand that marks, and so writes on a
    /// note rather than drags it.
    var takesInk: (@MainActor () -> Bool)?
    /// A side is being pulled, which leaves what is on a note its size.
    var isPulling: Bool { if case .stretch = drag { true } else { false } }
    var isReshaping: Bool { if case .reshape = drag { true } else { false } }

    /// The theme the frame draws in, restated by every theme change.
    private(set) var theme: Theme
    /// The page it sits on, whose paper its handles are and whose lightness
    /// its locked line is drawn away from.
    private(set) var appearance: PageAppearance

    /// Neither extent may fall below this. `Layer.validated()` refuses a
    /// determinant near zero, and a floor here is what keeps a handle from
    /// ever reaching one — the same shape as `TextEditingView.resize`
    /// flooring at a line.
    static let minimumExtent: Double = 8

    /// The least a side may leave of what is `extents` across: of a note, what
    /// its own points allow.
    private var shortestSide: Double {
        guard let paper else { return Self.minimumExtent }
        return StickyNote.shortest * accepted.unitExtents.width / paper.width
    }

    /// What is drawn, in screen points: small open squares, side bars and a
    /// rotate circle (the maintainer, 2026-12-22: "the handles are way too
    /// big"). What answers a touch is `Reach`, far wider than what is drawn.
    private static let handleSize: CGFloat = 10
    private static let sideSize = CGSize(width: 5, height: 16)
    private static let knobSize: CGFloat = 24
    private static let knobOffset: CGFloat = 26
    /// Clear of the dot beneath a shape, and out of the way of an arrow drawn
    /// from it.
    private static let farKnobOffset: CGFloat = 44
    private static let dotSize: CGFloat = 11
    private static let lineWidth: CGFloat = 1.25
    /// Only a locked box is dashed: it can be seen and not moved.
    private static let dashPattern: [NSNumber] = [5, 4]
    /// How much of the accent the box lays over what it surrounds.
    private static let fillAlpha: CGFloat = 0.06

    private var handles: [Corner: UIView] = [:]
    private var sides: [Side: UIView] = [:]
    /// Round a shape or an arrow: where arrows are pulled from.
    private var dots: [(pull: ArrowPull, view: UIView)] = []
    private let box = CAShapeLayer()
    private let knob = UIView()
    private let rotateGlyph = CAShapeLayer()
    private let badge = UIImageView(image: UIImage(icon: .lock))
    private lazy var editMenu = UIEditMenuInteraction(delegate: self)
    private var isMenuOut = false
    private var isLeaving = false
    private var drag: DragMode?
    /// The sides of the shape being pulled are equal.
    private var wasEven = false
    /// Where the arrow being drawn ends.
    private var arrowPoint: CGPoint?

    /// How far from a handle's middle a touch still means it, in screen
    /// points. A finger covers what it aims at and lands wide, so it is given
    /// 88 points across; the Pencil lands where it is put, and past this it
    /// is writing beside the selection.
    enum Reach: CGFloat {
        case finger = 44
        case pencil = 24

        @MainActor init(_ touch: UITouch) { self = touch.type == .pencil ? .pencil : .finger }
    }

    private(set) var zoom: CGFloat = 1

    init(layer: LayerID?, transform: PageSpaceTransform, locked: Bool, movesOnly: Bool, isNote: Bool = false,
         isImage: Bool = false, hasSides: Bool? = nil, paper: CGSize? = nil, drawn: Layer? = nil, table: Layer? = nil, theme: Theme, appearance: PageAppearance) {
        self.layerID = layer
        self.drawn = drawn
        self.table = table
        self.paper = paper
        self.isNote = isNote
        self.isImage = isImage
        self.hasSides = hasSides ?? isImage
        self.accepted = transform
        self.working = transform
        self.isLocked = locked
        self.movesOnly = movesOnly
        self.theme = theme
        self.appearance = appearance
        super.init(frame: .zero)

        isOpaque = false
        backgroundColor = .clear
        // The anchor is the bounds origin, so `position` is the placement's
        // translation and nothing has to compensate for a centre.
        self.layer.anchorPoint = .zero
        // Added before the handles, so it sits under them however the
        // subviews' own layers stack.
        box.lineWidth = Self.lineWidth
        // Not view-backed, so its path and frame would implicitly animate and
        // trail the handles for a quarter second on every resize step.
        box.actions = ["path": NSNull(), "bounds": NSNull(), "position": NSNull()]
        self.layer.addSublayer(box)

        for corner in Corner.allCases {
            let handle = UIView()
            addSubview(handle)
            handles[corner] = handle
        }
        if self.hasSides {
            for side in Side.allCases {
                let handle = UIView()
                addSubview(handle)
                sides[side] = handle
            }
        }
        let pulls: [ArrowPull] = shape != nil ? ShapeSide.allCases.map { .side($0) } : arrow != nil ? ArrowEnd.Which.allCases.map { .end($0) } : []
        for pull in pulls {
            let dot = UIView()
            addSubview(dot)
            dots.append((pull, dot))
        }
        if let places = table.flatMap(TablePlaces.init) {
            let own = TableFrame(table: places, theme: theme)
            insertSubview(own, at: 0)
            tableFrame = own
        }
        rotateGlyph.actions = ["path": NSNull(), "bounds": NSNull(), "position": NSNull()]
        knob.layer.addSublayer(rotateGlyph)
        addSubview(knob)
        badge.contentMode = .scaleAspectFit
        addSubview(badge)
        applyTheme()

        panRecognizer.addTarget(self, action: #selector(handlePan(_:)))
        panRecognizer.delegate = self
        tapRecognizer.delegate = self
        addGestureRecognizer(panRecognizer)
        tapRecognizer.addTarget(self, action: #selector(handleTap(_:)))
        addGestureRecognizer(tapRecognizer)
        addInteraction(editMenu)
        // A table's rows and columns are elements of their own.
        isAccessibilityElement = table == nil
        accessibilityLabel = "Selection"
        if isRegion { accessibilityTraits = .adjustable }
        accessibilityCustomActions = Nudge.actions { [weak self] in self?.onNudged?($0) }

        applyLock()
        place()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("LayerSelectionView is created in code only")
    }

    // MARK: - Placement

    /// Bounds are the object's own extents; the residual affine — the
    /// placement with those extents divided out — is the rotation. So the
    /// view is the object's own rectangle rotated into place, and its
    /// handles keep page-point sizes at any rotation.
    private func place() {
        let extents = working.unitExtents
        bounds = CGRect(x: 0, y: 0, width: extents.width, height: extents.height)
        layer.setAffineTransform(CGAffineTransform(
            a: working.a / extents.width, b: working.b / extents.width,
            c: working.c / extents.height, d: working.d / extents.height,
            tx: 0, ty: 0
        ))
        layer.position = CGPoint(x: working.tx, y: working.ty)
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        box.frame = bounds
        // The page's overlay scale is set on the view and its subviews, and
        // a sublayer is neither, so the box has to be told the same number
        // or its dashes are drawn at one-to-one and go soft under zoom.
        box.contentsScale = layer.contentsScale
        box.lineWidth = Self.lineWidth / zoom
        box.lineDashPattern = isLocked ? Self.dashPattern.map { NSNumber(value: $0.doubleValue / zoom) } : nil
        // Stroked on the bounds rather than inside them, so the line's own
        // centre is where the object's edge actually is.
        box.path = outline
        let size = Self.handleSize / zoom
        for (corner, handle) in handles {
            let place = place(of: corner)
            handle.frame = CGRect(x: place.x - size / 2, y: place.y - size / 2, width: size, height: size)
            handle.layer.cornerRadius = hasCorners ? 1.5 / zoom : size / 2
            handle.layer.borderWidth = Self.lineWidth / zoom
        }
        for (side, handle) in sides {
            let unit = side.unit
            // A bar lies along the side it moves.
            let along = Self.sideSize.height / zoom, across = Self.sideSize.width / zoom
            let bar = side.horizontal ? CGSize(width: across, height: along) : CGSize(width: along, height: across)
            handle.frame = CGRect(x: bounds.width * unit.u - bar.width / 2, y: bounds.height * unit.v - bar.height / 2,
                                  width: bar.width, height: bar.height)
            handle.layer.cornerRadius = across / 2
        }
        let dotSize = Self.dotSize / zoom
        for (pull, dot) in dots {
            let place = place(of: pull)
            dot.frame = CGRect(x: place.x - dotSize / 2, y: place.y - dotSize / 2, width: dotSize, height: dotSize)
            dot.layer.cornerRadius = dotSize / 2
            dot.layer.borderWidth = Self.lineWidth / zoom
        }
        if arrow != nil { box.lineWidth = (6 + 2 * zoom) / zoom }
        let knobSize = Self.knobSize / zoom
        let offset = (shape != nil ? Self.farKnobOffset : table != nil ? TableFrame.foot + 4 : Self.knobOffset) / zoom
        knob.frame = CGRect(
            x: (bounds.width - knobSize) / 2,
            y: hasCorners ? bounds.maxY + offset : -offset - knobSize,
            width: knobSize, height: knobSize
        )
        knob.layer.cornerRadius = knobSize / 2
        knob.layer.borderWidth = Self.lineWidth / zoom
        rotateGlyph.frame = knob.bounds
        rotateGlyph.contentsScale = layer.contentsScale
        var glyphPlacement = CGAffineTransform(a: 1 / zoom, b: 0, c: 0, d: 1 / zoom, tx: knob.bounds.midX, ty: knob.bounds.midY)
        rotateGlyph.path = Self.rotatePath.copy(using: &glyphPlacement)
        // At a note's foot, which is written on last.
        badge.frame = CGRect(x: 4, y: paper == nil && table == nil ? 4 : bounds.maxY - 30, width: 26, height: 26)
        if let tableFrame {
            tableFrame.frame = bounds
            tableFrame.layer.contentsScale = layer.contentsScale
            tableFrame.setZoom(zoom)
            tableFrame.layoutIfNeeded()
            let elements = tableFrame.elements(in: self) { [weak self] in self?.act($0) }
            for element in elements { element.accessibilityCustomActions = accessibilityCustomActions }
            accessibilityElements = elements
        }
    }

    /// What the box is drawn along: the object's own edge.
    private var outline: CGPath {
        if let arrow {
            let path = CGMutablePath()
            path.addLines(between: arrow.course.points.map { CGPoint(x: $0.x - accepted.tx, y: $0.y - accepted.ty) })
            return path
        }
        guard let paper else { return CGPath(rect: bounds, transform: nil) }
        // As its corners are once a pulled side has let go.
        let scale = (accepted.unitExtents.width / paper.width).magnitude
        let size = isPulling ? CGSize(width: bounds.width / scale, height: bounds.height / scale) : paper
        return StickyLook.outline(width: size.width, height: size.height, by: CGAffineTransform(scaleX: bounds.width / size.width, y: bounds.height / size.height))
    }

    /// Where `corner`'s handle is: on the line, which cuts a note's round
    /// corner.
    private func place(of corner: Corner) -> CGPoint {
        let unit = corner.unit, place = CGPoint(x: bounds.width * unit.u, y: bounds.height * unit.v)
        guard let paper, corner == .bottomRight else { return place }
        let curl = min(StickyLook.curl, paper.width / 2, paper.height / 2) * (1 - 0.5.squareRoot()) * accepted.unitExtents.width / paper.width
        return CGPoint(x: place.x - curl, y: place.y - curl)
    }

    /// Where a dot is: on the shape's own edge there, or at the arrow's end.
    private func place(of pull: ArrowPull) -> CGPoint {
        switch pull {
        case .side(let side):
            guard let shape else { return .zero }
            let port = shape.form.port(side, CGSize(width: shape.width, height: shape.height))
            return CGPoint(x: port.x / shape.width * bounds.width, y: port.y / shape.height * bounds.height)
        case .end(let end):
            guard let at = arrow?.end(end).at else { return .zero }
            return CGPoint(x: at.x - accepted.tx, y: at.y - accepted.ty)
        }
    }

    /// Two arrows chasing each other round, about the origin, to be filled.
    private static let rotatePath: CGPath = {
        let radius = 5.25
        let arc = CGMutablePath()
        let end = -0.22 * Double.pi
        arc.addArc(center: .zero, radius: radius, startAngle: -.pi, endAngle: end, clockwise: false)
        // The head goes on from the arc's end, the way the arc is going.
        let ahead = CGPoint(x: -sin(end + 0.1), y: cos(end + 0.1))
        let middle = CGPoint(x: radius * cos(end), y: radius * sin(end))
        let head = CGMutablePath()
        head.addLines(between: [
            CGPoint(x: middle.x + 2.4 * ahead.x, y: middle.y + 2.4 * ahead.y),
            CGPoint(x: middle.x - 0.8 * ahead.x - 2.2 * ahead.y, y: middle.y - 0.8 * ahead.y + 2.2 * ahead.x),
            CGPoint(x: middle.x - 0.8 * ahead.x + 2.2 * ahead.y, y: middle.y - 0.8 * ahead.y - 2.2 * ahead.x),
        ])
        head.closeSubpath()
        // One outline, so where the head lies over the arc is filled once.
        let arrow = arc.copy(strokingWithWidth: 1.25, lineCap: .round, lineJoin: .round, miterLimit: 1).union(head)
        let path = CGMutablePath()
        path.addPath(arrow)
        path.addPath(arrow, transform: CGAffineTransform(rotationAngle: .pi))
        return path
    }()

    func setZoom(_ scale: CGFloat) {
        guard scale > 0, zoom != scale else { return }
        zoom = scale
        setNeedsLayout()
    }

    /// The three image corners locate the source unit square in the window,
    /// including rotation and stretch. A bounding rect loses both axes.
    var imagePlacementInWindow: CGAffineTransform {
        let origin = convert(bounds.origin, to: nil)
        let right = convert(CGPoint(x: bounds.maxX, y: bounds.minY), to: nil)
        let bottom = convert(CGPoint(x: bounds.minX, y: bounds.maxY), to: nil)
        return CGAffineTransform(a: right.x - origin.x, b: right.y - origin.y,
                                 c: bottom.x - origin.x, d: bottom.y - origin.y,
                                 tx: origin.x, ty: origin.y)
    }

    /// The handles and the knob lie outside the bounds; without this a touch
    /// on one never reaches the view at all. Locked, or moving only, there is
    /// nothing outside the bounds to reach.
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool { takes(point, within: .finger) }

    /// Whether a touch at `point` is the frame's: in the box, or near enough
    /// to a handle to have meant it.
    func takes(_ point: CGPoint, within reach: Reach) -> Bool {
        if tableFrame?.control(at: point, within: reach.rawValue) != nil { return true }
        if arrow != nil { return isOnArrow(point, within: reach) || !isLocked && mode(forTouchAt: point, within: reach) != nil }
        if bounds.contains(point) { return true }
        if isLocked || movesOnly { return false }
        return mode(forTouchAt: point, within: reach) != nil
    }

    private func isOnArrow(_ point: CGPoint, within reach: Reach) -> Bool {
        let there = CGPoint(x: point.x + working.tx, y: point.y + working.ty)
        return arrow?.moved(by: .translation(x: working.tx - accepted.tx, y: working.ty - accepted.ty))
            .distance(to: there) ?? .infinity <= reach.rawValue / 2 / zoom
    }

    /// The Pencil writes on a note or in a shape rather than moves it, whose
    /// edge it takes by the handles alone.
    func takes(_ touch: UITouch) -> Bool {
        let point = touch.location(in: self)
        if touch.type == .pencil, paper != nil || drawn != nil || table != nil, bounds.contains(point), takesInk?() == true { return false }
        return takes(point, within: Reach(touch))
    }

    // MARK: - Lock

    /// The notebook restated the flag. A drag cannot start on a locked
    /// frame; one in flight when a lock lands ends by reporting a transform
    /// the notebook refuses, and `adopt` answers that as it answers any
    /// refusal.
    func setLocked(_ locked: Bool) {
        guard locked != isLocked else { return }
        isLocked = locked
        applyLock()
    }

    private func applyLock() {
        for handle in handles.values { handle.isHidden = isLocked || movesOnly || arrow != nil }
        for (_, dot) in dots { dot.isHidden = isLocked }
        for handle in sides.values { handle.isHidden = isLocked }
        knob.isHidden = isLocked || movesOnly || arrow != nil
        badge.isHidden = !isLocked
        panRecognizer.isEnabled = !isLocked
        tableFrame?.isLocked = isLocked
        applyTheme()
    }

    /// The frame draws in the accent and the paper, so it belongs to the
    /// theme and never borrows the ink it sits over: a solid line in the
    /// accent over a faint wash of it, and handles of the paper ringed in
    /// the accent. Locked, the line drops to the accent's own outline tint
    /// and is dashed, the dimmer end of the one colour the lasso is allowed.
    /// The frame sits on the page, so the tint is the outline over the
    /// page, and the paper is the page's own.
    private func applyTheme() {
        let accent = theme.accent.uiColor
        let tint = theme.outlineOnPaper(of: theme.accent, on: appearance).uiColor
        let paper = appearance.paper.uiColor
        box.fillColor = hasCorners || arrow != nil ? UIColor.clear.cgColor : accent.withAlphaComponent(Self.fillAlpha).cgColor
        box.strokeColor = (isLocked ? tint : arrow == nil ? accent : accent.withAlphaComponent(0.3)).cgColor
        for (_, dot) in dots {
            dot.backgroundColor = paper
            dot.layer.borderColor = accent.cgColor
        }
        box.lineDashPattern = isLocked ? Self.dashPattern : nil
        for handle in handles.values {
            handle.backgroundColor = paper
            handle.layer.borderColor = accent.cgColor
        }
        for handle in sides.values { handle.backgroundColor = accent }
        knob.backgroundColor = paper
        rotateGlyph.fillColor = accent.cgColor
        knob.layer.borderColor = accent.cgColor
        badge.tintColor = tint
        tableFrame?.apply(theme)
    }

    // MARK: - Told

    /// The theme or the page's appearance changed. The frame stays up;
    /// only its colours change.
    func apply(_ theme: Theme, appearance: PageAppearance) {
        self.theme = theme
        self.appearance = appearance
        applyTheme()
    }

    /// The notebook restated the placement, or refused the one reported. A
    /// restatement that lands while a pan is in flight records the value and
    /// leaves the drag alone: the pan's end reports, and the composite that
    /// answers it restates again.
    func adopt(_ transform: PageSpaceTransform) {
        accepted = transform
        guard !isDragging else { return }
        showArrow(true)
        working = transform
        place()
    }

    // MARK: - The gesture

    /// `delta` in page points.
    private static func shifted(_ placement: PageSpaceTransform, by delta: CGPoint) -> PageSpaceTransform {
        PageSpaceTransform(
            a: placement.a, b: placement.b, c: placement.c, d: placement.d,
            tx: placement.tx + delta.x, ty: placement.ty + delta.y
        )
    }

    /// Uniform, about the opposite corner, along the diagonal the drag is
    /// on. Floored so neither extent can fall below `minimumExtent`.
    func scale(fromCorner corner: Corner, to point: CGPoint) {
        let fixed = pageCorner(corner.opposite)
        let dragged = pageCorner(corner)
        let current = (x: dragged.x - fixed.x, y: dragged.y - fixed.y)
        let wanted = (x: Double(point.x) - fixed.x, y: Double(point.y) - fixed.y)
        let length = current.x * current.x + current.y * current.y
        guard length > 0 else { return }
        var factor = (wanted.x * current.x + wanted.y * current.y) / length

        let extents = working.unitExtents
        // A lasso's content may be one flat line, so its longer side is what
        // the floor holds, and nothing already under the floor is forced up.
        let floor = isRegion
            ? min(1, Self.minimumExtent / max(extents.width, extents.height))
            : max(Self.minimumExtent / extents.width, Self.minimumExtent / extents.height)
        factor = max(factor, floor)

        let a = working.a * factor, b = working.b * factor
        let c = working.c * factor, d = working.d * factor
        // The opposite corner stays where it is: the new origin is whatever
        // puts it back.
        let unit = corner.opposite.unit
        working = PageSpaceTransform(
            a: a, b: b, c: c, d: d,
            tx: fixed.x - (a * unit.u + c * unit.v),
            ty: fixed.y - (b * unit.u + d * unit.v)
        )
        place()
    }

    /// `angle` is the direction the source's width edge points in page space.
    /// The centre stays where it is.
    func rotate(to angle: CGFloat) {
        let centre = pageCentre
        let delta = Double(angle) - rotation
        let cosine = cos(delta), sine = sin(delta)
        let a = working.a * cosine - working.b * sine
        let b = working.a * sine + working.b * cosine
        let c = working.c * cosine - working.d * sine
        let d = working.c * sine + working.d * cosine
        working = PageSpaceTransform(
            a: a, b: b, c: c, d: d,
            tx: centre.x - (a + c) / 2,
            ty: centre.y - (b + d) / 2
        )
        place()
    }

    /// A shape's corner goes where the hand has it, with the one opposite
    /// fixed. Its sides stay along their own ways, and no shorter than it can
    /// be or than its words need; sides all but equal are equal.
    func reshape(fromCorner corner: Corner, to point: CGPoint) {
        guard let shape, let inverse = working.inverted else { return }
        let own = inverse.apply(x: point.x, y: point.y), unit = corner.unit, extents = working.unitExtents
        // As drawn: how large its own points are on the page.
        let size = accepted.unitExtents, across = size.width / shape.width, down = size.height / shape.height
        var width = max((unit.u == 1 ? own.x : 1 - own.x) * extents.width / across, ShapeLayer.shortest)
        var height = max((unit.v == 1 ? own.y : 1 - own.y) * extents.height / down, ShapeLayer.shortest)
        let isEven = abs(width - height) * across < 4 / zoom
        if isEven {
            width = max(width, height)
            height = width
        }
        if isEven != wasEven {
            wasEven = isEven
            if isEven { onSettled?() }
        }
        height = shape.form.height(holding: shape.text.map { Double(TextTypesetting.size(of: $0, width: shape.form.room(CGSize(width: width, height: height)).width).height) } ?? 0, width: width, least: height)
        let sx = width * across / extents.width, sy = height * down / extents.height
        let fixed = corner.opposite.unit, anchor = working.apply(x: fixed.u, y: fixed.v)
        working = PageSpaceTransform(
            a: working.a * sx, b: working.b * sx, c: working.c * sy, d: working.d * sy,
            tx: anchor.x - (working.a * sx * fixed.u + working.c * sy * fixed.v),
            ty: anchor.y - (working.b * sx * fixed.u + working.d * sy * fixed.v)
        )
        place()
    }

    /// Move one edge along its own axis. The other edge and the other
    /// dimension stay fixed, even on a rotated or sheared image.
    func stretch(fromSide side: Side, to point: CGPoint) {
        guard let inverse = working.inverted else { return }
        let position = inverse.apply(x: point.x, y: point.y)
        let extents = working.unitExtents
        let factor: Double
        switch side {
        case .top: factor = 1 - position.y
        case .right: factor = position.x
        case .bottom: factor = position.y
        case .left: factor = 1 - position.x
        }
        let scale = max(factor, shortestSide / (side.horizontal ? extents.width : extents.height))
        let sx = side.horizontal ? scale : 1, sy = side.horizontal ? 1 : scale
        let fixed = (u: 1 - side.unit.u, v: 1 - side.unit.v)
        let anchor = working.apply(x: fixed.u, y: fixed.v)
        working = PageSpaceTransform(
            a: working.a * sx, b: working.b * sx, c: working.c * sy, d: working.d * sy,
            tx: anchor.x - (working.a * sx * fixed.u + working.c * sy * fixed.v),
            ty: anchor.y - (working.b * sx * fixed.u + working.d * sy * fixed.v)
        )
        place()
    }

    /// The direction of the transformed width edge.
    var rotation: Double { atan2(working.b, working.a) }

    var pageCentre: (x: Double, y: Double) {
        (working.tx + (working.a + working.c) / 2, working.ty + (working.b + working.d) / 2)
    }

    private func pageCorner(_ corner: Corner) -> (x: Double, y: Double) {
        let unit = corner.unit
        return working.apply(x: unit.u, y: unit.v)
    }

    /// A point in this view's own bounds space, as page space. The
    /// recognizer answers in the view's own coordinates, which the layer
    /// transform relates to page space with no zoom in it — the scroll
    /// view's scale never enters the arithmetic.
    private func pagePoint(_ local: CGPoint) -> CGPoint {
        let extents = working.unitExtents
        let page = working.apply(x: Double(local.x) / extents.width, y: Double(local.y) / extents.height)
        return CGPoint(x: page.x, y: page.y)
    }

    /// A translation in this view's own space as a page-space delta: the
    /// residual rotation applied, and nothing else.
    private func pageDelta(_ local: CGPoint) -> CGPoint {
        let extents = working.unitExtents
        return CGPoint(
            x: working.a / extents.width * local.x + working.c / extents.height * local.y,
            y: working.b / extents.width * local.x + working.d / extents.height * local.y
        )
    }

    /// A drag's three moments, in this view's own coordinate space.
    ///
    /// Split from the recognizer deliberately: what a drag *means* is
    /// arithmetic and is checkable here, while what a recognizer says is a
    /// touch stream the simulator does not have. The gesture below is the
    /// only production caller and adds nothing but the touch.
    ///
    /// `direction` is the way the touch has gone since it landed, which says
    /// which of two handles near it was meant.
    func beginDrag(at local: CGPoint, toward direction: CGPoint = .zero) {
        guard !isLocked else { return }
        drag = mode(forTouchAt: local, toward: direction, within: .finger)
        if case .table = drag, let control = tableFrame?.control(at: local, toward: direction, within: Reach.finger.rawValue) {
            tableFrame?.begin(control, at: local)
            onTableDragged?()
        }
        switch drag {
        case .move: showHandles(false)
        case .arrow(.end, _): showArrow(false)
        default: break
        }
    }

    /// The line round an arrow, while a hand has an end of it: it is drawn on
    /// the page then.
    private func showArrow(_ shown: Bool) {
        box.isHidden = !shown
        for (_, dot) in dots { dot.alpha = shown ? 1 : 0 }
    }

    /// The page did not take what was drawn, so the arrow is where it was.
    func endArrow() { showArrow(true) }

    private func showHandles(_ shown: Bool) {
        CanvasMotion.fade(over: shown ? Motion.fadeIn : Motion.fadeOut) {
            for view in Array(self.handles.values) + Array(self.sides.values) + self.dots.map(\.view) + [self.knob] { view.alpha = shown ? 1 : 0 }
        }
    }

    /// Everything the frame draws, in its own bounds, and the 44 points a
    /// finger has for the rotate control: what its toolbar, which would take
    /// the touch, has to stand clear of.
    var occupied: CGRect {
        guard !movesOnly, !isLocked else { return bounds }
        return grips.reduce(tableFrame?.occupied ?? bounds) { $0.union($1) }
    }

    /// The room each control has to itself, in its own bounds: the rotate
    /// control's first, then the corners'. None when there is nothing to grip.
    var grips: [CGRect] {
        guard !movesOnly, !isLocked else { return [] }
        // The toolbar goes up in the same turn as the frame, before anything
        // has laid the controls out.
        layoutIfNeeded()
        // A table is never so small that its corners are in each other's way,
        // and what stands on its grips would take their touch.
        let half = Reach.pencil.rawValue / zoom
        return (arrow == nil ? [knob] + handles.values : dots.map(\.view)).map { CGRect(x: $0.center.x - half, y: $0.center.y - half, width: 2 * half, height: 2 * half) }
    }

    /// A turn within three degrees of upright, or of a quarter from it, is
    /// one: nobody can hold a page of writing that straight by eye.
    private func settled(_ angle: Double) -> Double {
        let quarter = (angle / (.pi / 2)).rounded() * (.pi / 2)
        guard abs(angle - quarter) < 3 * .pi / 180 else { return angle }
        if abs(remainder(rotation - quarter, 2 * .pi)) > 1e-6 { onSettled?() }
        return quarter
    }

    /// `local` is where the touch is now; `delta` is how far it moved since
    /// the last call. Both in this view's own space.
    func continueDrag(to local: CGPoint, by delta: CGPoint) {
        switch drag {
        case .move(let hand):
            let next = Self.shifted(hand, by: pageDelta(delta))
            drag = .move(next)
            working = align?(next) ?? next
            place()
        case .scale(let corner, let offset):
            let point = pagePoint(local)
            scale(fromCorner: corner, to: CGPoint(x: point.x + offset.x, y: point.y + offset.y))
        case .stretch(let side, let offset):
            let point = pagePoint(local)
            stretch(fromSide: side, to: CGPoint(x: point.x + offset.x, y: point.y + offset.y))
        case .reshape(let corner, let offset):
            let point = pagePoint(local)
            reshape(fromCorner: corner, to: CGPoint(x: point.x + offset.x, y: point.y + offset.y))
        case .arrow(let pull, let offset):
            let point = pagePoint(local)
            let end = CGPoint(x: point.x + offset.x, y: point.y + offset.y)
            arrowPoint = end
            onArrowDragged?(pull, end)
            return
        case .table:
            tableFrame?.move(to: local)
            return
        case .rotate(let startTouchAngle, let startRotation):
            let touch = angle(from: pageCentre, to: pagePoint(local))
            rotate(to: CGFloat(settled(startRotation + touch - startTouchAngle)))
        case nil:
            return
        }
        onDragChanged?(working)
    }

    /// The system took the drag away, which is nobody letting go: what was
    /// carried is where it was.
    func cancelDrag() {
        guard let taken = drag else { return }
        switch taken {
        case .arrow(let pull, _):
            drag = nil
            arrowPoint = nil
            onArrowEnded?(pull, nil)
        case .table:
            drag = nil
            _ = tableFrame?.end()
            onTableEdited?(nil)
        case .move, .scale, .stretch, .reshape, .rotate:
            working = accepted
            place()
            onDragChanged?(working)
            endDrag()
        }
    }

    /// The hand let go. One report, whole, once.
    func endDrag() {
        guard let ended = drag else { return }
        drag = nil
        if case .arrow(let pull, _) = ended {
            if let arrowPoint { onArrowEnded?(pull, arrowPoint) } else { endArrow() }
            arrowPoint = nil
            return
        }
        if case .table = ended {
            onTableEdited?(tableFrame?.end())
            return
        }
        if case .move = ended { showHandles(true) }
        onDragEnded?(working)
    }

    /// Whether a drag is in flight, which is what makes a restatement from
    /// the notebook record `accepted` and leave `working` alone.
    var isDragging: Bool { drag != nil }

    @objc private func handlePan(_ recognizer: UIPanGestureRecognizer) {
        switch recognizer.state {
        case .began:
            let point = recognizer.location(in: self)
            let delta = recognizer.translation(in: self)
            beginDrag(at: CGPoint(x: point.x - delta.x, y: point.y - delta.y), toward: delta)
            continueDrag(to: point, by: delta)
            recognizer.setTranslation(.zero, in: self)
        case .changed:
            continueDrag(to: recognizer.location(in: self), by: recognizer.translation(in: self))
            recognizer.setTranslation(.zero, in: self)
        case .ended:
            endDrag()
        case .cancelled, .failed:
            cancelDrag()
        default:
            break
        }
    }

    /// What a drag from `local` does, fixed once, at `.began`.
    ///
    /// Every control within reach is weighed by how near it is and by whether
    /// the drag goes the way it moves: a corner along its diagonal, a side
    /// straight out or in, the rotate control round the middle. So between
    /// the rotate control and the side above it, sideways turns the picture
    /// and up or down stretches it. Outside the box the best of them has the
    /// touch, since nothing else there wants it. Inside, moving is weighed
    /// too, and a control reaches no more than a quarter of the way across,
    /// so the middle of a small selection still moves it.
    private func mode(forTouchAt local: CGPoint, toward direction: CGPoint = .zero, within reach: Reach) -> DragMode? {
        let inside = local.x >= bounds.minX && local.x <= bounds.maxX && local.y >= bounds.minY && local.y <= bounds.maxY
        if movesOnly { return inside ? .move(working) : nil }
        if arrow != nil { return arrowMode(forTouchAt: local, within: reach) }
        switch tableFrame?.control(at: local, toward: direction, within: reach.rawValue) {
        case .grip: return .table
        case .line where !handles.values.contains(where: { hypot(local.x - $0.center.x, local.y - $0.center.y) < 20 / zoom }): return .table
        case .addRow: return nil
        case .line, .cell, nil: break
        }
        let radius = inside ? min(reach.rawValue * 0.64 / zoom, min(bounds.width, bounds.height) / 4) : reach.rawValue / zoom
        let length = hypot(direction.x, direction.y)
        let touch = pagePoint(local)
        let middle = CGPoint(x: bounds.midX, y: bounds.midY)
        var best = inside ? Self.moveCost : .infinity
        var picked: DragMode? = inside ? .move(working) : nil
        func consider(_ control: UIView?, along way: (CGPoint) -> CGPoint, make: () -> DragMode) {
            guard let control else { return }
            let distance = hypot(local.x - control.center.x, local.y - control.center.y)
            guard distance <= radius else { return }
            var cost = radius > 0 ? distance / radius : 0
            let way = way(CGPoint(x: control.center.x - middle.x, y: control.center.y - middle.y))
            let span = hypot(way.x, way.y) * length
            if span > 0 { cost += Self.wayCost * (1 - abs(way.x * direction.x + way.y * direction.y) / span) }
            guard cost < best else { return }
            best = cost
            picked = make()
        }
        func offset(_ unit: (u: Double, v: Double)) -> CGPoint {
            let point = working.apply(x: unit.u, y: unit.v)
            return CGPoint(x: point.x - touch.x, y: point.y - touch.y)
        }
        // In a fixed order, so controls that overlap answer the same way
        // every time.
        for corner in Corner.allCases {
            consider(handles[corner], along: { $0 }) { shape == nil ? .scale(corner, offset: offset(corner.unit)) : .reshape(corner, offset: offset(corner.unit)) }
        }
        for (pull, dot) in dots {
            consider(dot, along: { $0 }) {
                let at = pagePoint(dot.center)
                return .arrow(pull, offset: CGPoint(x: at.x - touch.x, y: at.y - touch.y))
            }
        }
        for side in Side.allCases {
            consider(sides[side], along: { $0 }) { .stretch(side, offset: offset(side.unit)) }
        }
        // Outside the box alone: a drag in it by the edge above is a move.
        if !inside {
            consider(knob, along: { CGPoint(x: -$0.y, y: $0.x) }) {
                .rotate(startTouchAngle: angle(from: pageCentre, to: touch), startRotation: rotation)
            }
        }
        return picked
    }

    /// The nearer end of the arrow, or all of it when neither end is on a
    /// shape. Nil on the line of one that is: it goes where its shapes do.
    private func arrowMode(forTouchAt local: CGPoint, within reach: Reach) -> DragMode? {
        let near = dots.map { ($0, hypot(local.x - $0.view.center.x, local.y - $0.view.center.y)) }.min { $0.1 < $1.1 }
        // The middle of a short one still moves it.
        let ends = dots.count == 2 ? hypot(dots[0].view.center.x - dots[1].view.center.x, dots[0].view.center.y - dots[1].view.center.y) : 0
        let isOn = isOnArrow(local, within: reach), isLoose = arrow?.held.isEmpty == true
        if let near, near.1 <= (isOn && isLoose ? min(reach.rawValue / zoom, ends / 3) : reach.rawValue / zoom) {
            let touch = pagePoint(local), at = pagePoint(near.0.view.center)
            return .arrow(near.0.pull, offset: CGPoint(x: at.x - touch.x, y: at.y - touch.y))
        }
        return isOn && isLoose ? .move(working) : nil
    }

    /// What going against the way a control moves costs, where being as far
    /// from it as it reaches costs one, and what moving costs from anywhere
    /// in the box.
    private static let wayCost: CGFloat = 0.6
    private static let moveCost: CGFloat = 0.9

    private func angle(from centre: (x: Double, y: Double), to point: CGPoint) -> Double {
        atan2(Double(point.y) - centre.y, Double(point.x) - centre.x)
    }

    // MARK: - Without a drag

    /// VoiceOver's swipe up and down on a lasso's content: larger and
    /// smaller by a tenth, about its middle.
    override func accessibilityIncrement() { size(by: 1.1) }
    override func accessibilityDecrement() { size(by: 1 / 1.1) }

    private func size(by factor: Double) {
        guard isRegion, drag == nil else { return }
        let centre = pageCentre
        working = PageSpaceTransform(
            a: working.a * factor, b: working.b * factor, c: working.c * factor, d: working.d * factor,
            tx: centre.x + (working.tx - centre.x) * factor, ty: centre.y + (working.ty - centre.y) * factor
        )
        place()
        onDragEnded?(working)
    }

    // MARK: - Delete

    @objc private func handleTap(_ recognizer: UITapGestureRecognizer) {
        guard recognizer.state == .ended else { return }
        let point = recognizer.location(in: self)
        if !isLocked, let control = tableFrame?.control(at: point, within: Reach.finger.rawValue) {
            act(control)
            return
        }
        // A tap that only just missed a handle meant nothing here: it
        // neither lets the selection go nor puts its toolbar away.
        guard arrow == nil ? bounds.contains(point) : isOnArrow(point, within: .finger) else { return }
        if isLocked { presentMenu(at: point) } else { onMenuRequested?() }
    }

    /// What a tap on a part of a table does: a grip picks its row or column,
    /// and lets go of the one it had.
    func act(_ control: TableFrame.Control) {
        switch control {
        case .grip(let part):
            picked = picked == part ? nil : part
            onPicked?()
        case .addRow:
            if let table = tableFrame?.table.table { onTableEdited?(.addRow(at: table.rows.count)) }
        case .cell(let cell):
            guard let places = tableFrame?.table, let at = places.at(cell) else { return }
            let rect = places.rect(at.row, at.column)
            onCellTapped?(cell, CGPoint(x: rect.midX, y: rect.midY).applying(places.toPage))
        case .line: break
        }
    }

    func presentMenu(at point: CGPoint) {
        editMenu.presentEditMenu(with: UIEditMenuConfiguration(
            identifier: nil, sourcePoint: point
        ))
    }

    /// Off the page. The edit menu closes toward this view, so a frame
    /// whose menu is still closing, as after Delete, only hides until it
    /// has: the selection bar waits for its menus for the same reason
    /// (`SelectionBar.dismiss`).
    func leave() {
        guard isMenuOut else {
            removeFromSuperview()
            return
        }
        isLeaving = true
        isHidden = true
        editMenu.dismissMenu()
    }

    private func menuClosed() {
        isMenuOut = false
        if isLeaving { removeFromSuperview() }
    }

    /// The menu's actions, and the only things a test can drive: whether
    /// `UIEditMenuInteraction` actually presents is not observable here.
    func deleteRequested() {
        onDeleteRequested?()
    }

    func lockRequested(_ locked: Bool) {
        onLockRequested?(locked)
    }

    func removeBackgroundRequested() {
        guard !isLocked else { return }
        onRemoveBackgroundRequested?()
    }

    func cropRequested() {
        guard !isLocked else { return }
        onCropRequested?()
    }

    /// What can be done about the link the press was on. Opening it says
    /// where it goes, which its words may not.
    private func linkActions() -> [UIAction] {
        guard let link, case .address(let address) = link.target else { return [] }
        func action(_ title: String, _ icon: Icon, _ touch: LinkTouch) -> UIAction {
            UIAction(title: title, image: UIImage(icon: icon)) { [weak self] _ in
                MainActor.assumeIsolated { self?.onLinkChosen?(link, touch) }
            }
        }
        let place = address.place.count > 32 ? address.place.prefix(31) + "\u{2026}" : address.place
        let actions = [action("Open \(place)", .openOutside, .open), action("Copy link", .copy, .copy)]
        return isLocked ? actions : actions + [action("Edit link", .rename, .edit)]
    }

    /// Unlock alone on a locked frame, after what a link on it opens. Image
    /// processing is offered only when the selected object is an unlocked
    /// image.
    func menuActions() -> [UIAction] {
        if isNote {
            return [
                UIAction(title: "Keep as Text", image: UIImage(icon: .text)) { [weak self] _ in
                    MainActor.assumeIsolated { self?.onKeepRequested?() }
                },
                UIAction(title: "Dismiss", image: .deleting(.close), attributes: .destructive) { [weak self] _ in
                    MainActor.assumeIsolated { self?.deleteRequested() }
                },
            ]
        }
        if isLocked {
            return linkActions() + [UIAction(title: "Unlock", image: UIImage(icon: .unlock)) { [weak self] _ in
                MainActor.assumeIsolated { self?.lockRequested(false) }
            }]
        }
        var actions = linkActions()
        if onCropRequested != nil {
            actions.append(UIAction(title: "Crop", image: UIImage(icon: .crop)) { [weak self] _ in
                MainActor.assumeIsolated { self?.cropRequested() }
            })
        }
        if onRemoveBackgroundRequested != nil {
            actions.append(UIAction(title: "Remove background", image: UIImage(icon: .removeBackground)) { [weak self] _ in
                MainActor.assumeIsolated { self?.removeBackgroundRequested() }
            })
        }
        actions += [
            UIAction(title: "Lock", image: UIImage(icon: .lock)) { [weak self] _ in
                MainActor.assumeIsolated { self?.lockRequested(true) }
            },
            UIAction(title: "Delete", image: .deleting(.trash), attributes: .destructive) { [weak self] _ in
                MainActor.assumeIsolated { self?.deleteRequested() }
            },
        ]
        return actions
    }
}

extension LayerSelectionView: UIEditMenuInteractionDelegate {
    nonisolated func editMenuInteraction(
        _ interaction: UIEditMenuInteraction,
        menuFor configuration: UIEditMenuConfiguration,
        suggestedActions: [UIMenuElement]
    ) -> UIMenu? {
        MainActor.assumeIsolated { UIMenu(children: menuActions()) }
    }

    nonisolated func editMenuInteraction(
        _ interaction: UIEditMenuInteraction,
        willPresentMenuFor configuration: UIEditMenuConfiguration,
        animator: any UIEditMenuInteractionAnimating
    ) {
        MainActor.assumeIsolated { isMenuOut = true }
    }

    nonisolated func editMenuInteraction(
        _ interaction: UIEditMenuInteraction,
        willDismissMenuFor configuration: UIEditMenuConfiguration,
        animator: any UIEditMenuInteractionAnimating
    ) {
        MainActor.assumeIsolated {
            animator.addCompletion { [weak self] in self?.menuClosed() }
        }
    }
}

extension LayerSelectionView: UIGestureRecognizerDelegate {
    /// The Pencil just past the handles is writing, not reaching for them.
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool { takes(touch) }
}
