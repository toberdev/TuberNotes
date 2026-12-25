import CoreGraphics
import Foundation
import TNCore

/// Monotonic sequence numbers that cross the seam. Each is its own type so a
/// structure sequence cannot be passed where an ink sequence is expected.
package struct StructureSeq: Hashable, Sendable, Comparable {
    package let raw: UInt64
    package init(_ raw: UInt64) { self.raw = raw }
    package static func < (lhs: Self, rhs: Self) -> Bool { lhs.raw < rhs.raw }
}

package struct InkSeq: Hashable, Sendable, Comparable {
    package let raw: UInt64
    package init(_ raw: UInt64) { self.raw = raw }
    package static func < (lhs: Self, rhs: Self) -> Bool { lhs.raw < rhs.raw }
}

package struct ReportSeq: Hashable, Sendable, Comparable {
    package let raw: UInt64
    package init(_ raw: UInt64) { self.raw = raw }
    package static func < (lhs: Self, rhs: Self) -> Bool { lhs.raw < rhs.raw }
}

/// What the runtime is told about a page's structure: identity and
/// geometry. Enough to lay out a slot and draw a placeholder.
package struct PageDescriptor: Sendable, Equatable, Identifiable {
    package let id: PageID
    package let geometry: PageGeometry
    /// What the page is filled with, which also says whether it is drawn
    /// light or dark in either appearance (`PageAppearance.page(_:)`). The
    /// runtime is told this and not the paper, which is `TNRender`'s to
    /// draw.
    package let ground: PageGround
    /// What a board is marked with, which its canvas draws; `nil` for a
    /// page, whose marks are in its composite.
    package let board: BoardGround?
    /// How far apart the lines the page is written along are, which tape is
    /// as tall as; `nil` for paper with none.
    package let lines: Double?
    /// The lines the page is written along, which the zoom window follows;
    /// `nil` for a page with none, for one on its side, and for a board.
    package let writing: WritingLines?

    package init(
        id: PageID, geometry: PageGeometry, ground: PageGround = .color(.white), board: BoardGround? = nil, lines: Double? = nil, writing: WritingLines? = nil
    ) {
        TNPrecondition.require(geometry.isBoard == (board != nil), "a board has a ground of its own, and a page has none")
        self.writing = writing
        self.id = id
        self.geometry = geometry
        self.ground = ground
        self.board = board
        self.lines = lines
    }
}

/// Either end of the page order.
package enum NotebookEnd: Sendable, Hashable {
    case start, end
}

/// A rendered backdrop: paper and every static layer, as pixels. `CGImage`
/// is immutable, which is what makes the wrapper a value for the seam.
///
/// `image` is the whole page at one scale. `detail`, when there is one, is
/// the same picture of the part of the page in view at the pixels the
/// screen shows there, drawn over `image` so typed text and pictures are as
/// sharp as the ink at every zoom (`Docs/Contract.md`, *Rendering*). It is
/// never kept: the notebook holds the base, and a canvas holds the detail
/// only as a texture. `closeUp` is the same for the part the zoom window
/// shows. A composite of the same `image` with either left out says nothing
/// about it, and the canvas keeps the one it has.
package struct Composite: @unchecked Sendable, Equatable {
    package let image: CGImage
    /// The layers above any of the ink, lowest first: `image` has the paper
    /// and the layers beneath all of it.
    package let raised: [RaisedPicture]
    package let detail: CompositeDetail?
    package let closeUp: CompositeDetail?
    /// The plies over the one written on, theirs all, on nothing, over the
    /// whole page. `image` has those beneath it, their ink too.
    package let over: CGImage?
    /// That of the ply written on. Below 1 its layers beneath the ink are
    /// raised at `RaisedPicture.beneath`, so that `image` has nothing of it,
    /// and what is drawn of it is thinned by `image` over it again.
    package let opacity: Double

    package init(
        image: CGImage, raised: [RaisedPicture] = [], detail: CompositeDetail? = nil, closeUp: CompositeDetail? = nil, over: CGImage? = nil, opacity: Double = 1
    ) {
        self.over = over
        self.opacity = opacity
        self.image = image
        self.raised = raised
        self.detail = detail
        self.closeUp = closeUp
    }

    /// The whole page alone, as the notebook keeps it.
    package var base: Composite { with(detail: nil) }

    package func with(detail: CompositeDetail?, closeUp: CompositeDetail? = nil) -> Composite {
        Composite(image: image, raised: raised, detail: detail, closeUp: closeUp, over: over, opacity: opacity)
    }

    package static func == (lhs: Composite, rhs: Composite) -> Bool {
        lhs.image === rhs.image && lhs.raised == rhs.raised && lhs.detail == rhs.detail && lhs.closeUp == rhs.closeUp && lhs.over === rhs.over && lhs.opacity == rhs.opacity
    }
}

/// The layers raised at one time (`PageStack`), drawn on nothing over the
/// part of the page they reach: what goes between the ink older than
/// `raised` and the ink since.
package struct RaisedPicture: @unchecked Sendable, Equatable {
    package let raised: Int64
    package let image: CGImage
    /// Where `image` lies, in page points.
    package let rect: PageRect
    /// The one layer it is of, on a board, where each has a picture of its
    /// own: two of them can lie too far apart to share one. Those beneath
    /// all the ink are raised at `beneath`.
    package let layer: LayerID?
    /// Whether it is drawn with fewer pixels than it could show, as a board's
    /// are where there are many, so that a zoom past them is drawn again.
    package let isThinned: Bool

    package static let beneath = Int64.min

    package init(raised: Int64, image: CGImage, rect: PageRect, layer: LayerID? = nil, isThinned: Bool = false) {
        self.raised = raised
        self.image = image
        self.rect = rect
        self.layer = layer
        self.isThinned = isThinned
    }

    package static func == (lhs: RaisedPicture, rhs: RaisedPicture) -> Bool {
        lhs.image === rhs.image && lhs.raised == rhs.raised && lhs.rect == rhs.rect && lhs.layer == rhs.layer
    }
}

/// The composite over `view.rect`, at `view.scale` pixels per page point
/// or less, if the pixel cap held it down.
package struct CompositeDetail: @unchecked Sendable, Equatable {
    package let image: CGImage
    /// The composite's raised pictures again, where the view meets them.
    package let raised: [RaisedPicture]
    package let view: PageView
    /// The composite's again, over the view.
    package let over: CGImage?

    package init(image: CGImage, raised: [RaisedPicture] = [], view: PageView, over: CGImage? = nil) {
        self.image = image
        self.raised = raised
        self.view = view
        self.over = over
    }

    package static func == (lhs: CompositeDetail, rhs: CompositeDetail) -> Bool {
        lhs.image === rhs.image && lhs.raised == rhs.raised && lhs.view == rhs.view && lhs.over === rhs.over
    }
}

/// The selected layers of one picture of a page, and the parts of that
/// picture around them in drawing order: of the page's own picture for
/// layers beneath the ink, and of the raised picture they are in for those
/// above any of it, where either part may have nothing. The selected layers
/// are one image, at the topmost one's place.
package struct MovingLayers: Sendable {
    package let image: CGImage
    /// Where `image` lies before it moves: the unit square onto the page.
    package let rest: PageSpaceTransform
    package let below: CGImage?
    package let above: CGImage?
    /// The layers' own `Layer.raised`.
    package let raised: Int64?
    /// The `RaisedPicture.layer` this moves in place of.
    package let layer: LayerID?
    /// The one layer is an open sticky note, and this is its paper.
    package let paper: Paper?

    /// A sticky note's paper, whose sides can be pulled without what is on it.
    package struct Paper: Sendable {
        package let width: Double
        package let height: Double
        /// Where the picture lies, in the note's points: its shadow is past the
        /// paper.
        package let picture: PageRect
        package let toPage: CGAffineTransform

        package init(width: Double, height: Double, picture: PageRect, toPage: CGAffineTransform) {
            self.width = width
            self.height = height
            self.picture = picture
            self.toPage = toPage
        }
    }

    package init(
        image: CGImage, rest: PageSpaceTransform, below: CGImage?, above: CGImage?, raised: Int64? = nil, layer: LayerID? = nil, paper: Paper? = nil
    ) {
        self.paper = paper
        TNPrecondition.require(below != nil || raised != nil, "layers beneath the ink move over their page's paper")
        self.image = image
        self.rest = rest
        self.below = below
        self.above = above
        self.raised = raised
        self.layer = layer
    }
}

/// The part of a page a canvas shows, in page points, and the pixels per
/// page point the screen draws it at: the zoom times the display's scale.
package struct PageView: Sendable, Equatable {
    package let rect: PageRect
    package let scale: Double

    package init(rect: PageRect, scale: Double) {
        TNPrecondition.require(rect.isValid && scale.isFinite && scale > 0, "a page view is a rect and a positive scale: \(rect) at \(scale)")
        self.rect = rect
        self.scale = scale
    }
}

/// A point in page space.
package struct PagePoint: Sendable, Equatable {
    package let x: Double
    package let y: Double
    package init(x: Double, y: Double) { self.x = x; self.y = y }
}

/// What the runtime is told to open: the layer as the notebook holds it.
package struct TextEditStart: Sendable, Equatable {
    package let layer: LayerID
    package let text: TextLayer
    /// Where the caret goes, as a UTF-16 offset; nil, and it goes where the
    /// tap that asked was, or to the end.
    package let caret: Int?
    /// The sticky note the words are on, whose points `text` is in. Nil for
    /// text of the page's own.
    package let paper: Paper?

    package struct Paper: Sendable, Equatable {
        package let height: Double
        /// From the note's points to the page's.
        package let toPage: CGAffineTransform
        /// What the words are kept in the middle of as they grow. Nil for a
        /// sticky note, whose words begin at its top.
        package let middle: Middle?
        /// What words typed in one that has none are typed in.
        package let begins: TextStyle?
        /// From its words to its foot, when they are not kept in its middle.
        package let foot: Double
        /// The cell of a table it is, for Tab to go on to the next.
        package let cell: TableCell?

        package enum Middle: Sendable, Equatable {
            /// A shape, which is made taller for words it has no room for.
            case shape(ShapeForm, width: Double)
            /// An arrow, which has room for any.
            case arrow
        }

        package init(
            height: Double, toPage: CGAffineTransform, middle: Middle? = nil, begins: TextStyle? = nil, foot: Double = StickyNote.margin, cell: TableCell? = nil
        ) {
            self.height = height
            self.toPage = toPage
            self.middle = middle
            self.begins = begins
            self.foot = foot
            self.cell = cell
        }
    }

    package init(layer: LayerID, text: TextLayer, caret: Int? = nil, paper: Paper? = nil) {
        self.layer = layer
        self.text = text
        self.caret = caret
        self.paper = paper
    }

    /// The words `layer` holds, or none yet for a sticky note, a shape or an
    /// arrow without any, begun as `typing` says; in `cell`, for a table. Nil
    /// for a layer that takes no words.
    package init?(_ layer: Layer, cell: TableCell? = nil, typing: TextTyping?, caret: Int? = nil) {
        switch layer.payload {
        case .text(let text): self.init(layer: layer.id, text: text, caret: caret)
        case .sticky(let note) where !note.isFolded:
            let column = StickyNote.column(on: note.width)
            let text = note.text ?? TextLayer(rect: column, runs: [], alignment: typing?.alignment ?? .leading, mode: typing?.mode == .markdown ? .markdown : .free)
            self.init(layer: layer.id, text: text, caret: caret, paper: Paper(height: note.height, toPage: layer.paperToPage))
        case .shape(let shape):
            let style = ShapeLayer.words(from: typing?.style ?? .body)
            self.init(
                layer: layer.id, text: shape.typing(), caret: caret,
                paper: Paper(height: shape.height, toPage: layer.shapeToPage, middle: .shape(shape.form, width: shape.width), begins: style)
            )
        case .arrow(let arrow):
            let style = ArrowLayer.words(from: typing?.style ?? .body, in: arrow.color)
            self.init(
                layer: layer.id, text: arrow.typing(), caret: caret,
                paper: Paper(height: 0, toPage: arrow.wordsToPage(arrow.course.middle), middle: .arrow, begins: style)
            )
        case .table(let table):
            guard let cell, let places = TablePlaces(layer), let at = places.at(cell) else { return nil }
            let column = table.columns[at.column], isHeader = table.hasHeader && at.row == 0
            let text = table.text(at.row, at.column) ?? TextLayer(rect: TableLayer.column(in: column.width), runs: [], alignment: column.alignment)
            self.init(
                layer: layer.id, text: text, caret: caret,
                paper: Paper(
                    height: table.rows[at.row].height, toPage: places.toPage(at.row, at.column), begins: isHeader ? (typing?.style ?? .body).with(bold: true) : nil,
                    foot: TableLayer.margin.height, cell: cell
                )
            )
        default: return nil
        }
    }
}

/// What the Pencil does on the canvas: draw with a pen, fill an area, erase,
/// lasso, loop part of the page for the assistant, lay tape, or type, when the
/// drawing gesture is off.
///
/// Equatable so the runtime can tell a changed tool from a restated one: a
/// canvas handed a tool commits an open session, clears a selection, or
/// restyles selected words.
package enum CanvasTool: Sendable, Equatable {
    /// `straightens`, the highlighter's switch: a stroke close to a straight
    /// line lands as one. `hold`: how long the Pencil rests at a stroke's
    /// end before the rest acts, and what it may do there: a pen that
    /// straightens draws its straight line, and any other pen selects the
    /// ink a loop circles or turns into the shape it was meant to be, as
    /// the hold allows; nil, and a rest does nothing.
    case pen(Pen, straightens: Bool = false, hold: PenHold? = nil)
    /// Paint bucket: a tap fills the area the lines round it close.
    case bucket(RGBA8)
    case eraser(CanvasEraser)
    case lasso(LassoShape)
    case text(TextStyle, TextAlignment)
    /// Tape: a drag lays a strip of the color, a tap lifts one or puts it
    /// back.
    case tape(RGBA8)
    /// The laser of someone presenting, in the color: light where it points,
    /// and nothing on the page. The Pencil points, or one finger.
    case laser(RGBA8)

    package var isLasso: Bool {
        if case .lasso = self { true } else { false }
    }

    /// Whether it changes the page as it goes: a pen, paint bucket, an
    /// eraser or tape.
    package var marks: Bool {
        switch self {
        case .pen, .bucket, .eraser, .tape: true
        case .lasso, .text, .laser: false
        }
    }
}

/// How a page is put on the other screen while someone presents
/// (`Docs/Contract.md`, *The other screen has the page and nothing else*).
package struct AudienceSetup: Sendable, Equatable {
    /// All of the page, still while it is zoomed on the iPad; otherwise the
    /// part of it that is seen there.
    package let showsWholePage: Bool
    /// Nothing at all.
    package let isBlank: Bool

    package init(showsWholePage: Bool, isBlank: Bool) {
        self.showsWholePage = showsWholePage
        self.isBlank = isBlank
    }
}

/// What a rest at the end of a pen stroke may do, and after how long.
package struct PenHold: Sendable, Equatable {
    package let seconds: TimeInterval
    /// Draw and hold: the stroke becomes the shape it was meant to be.
    package let shapes: Bool
    /// Circle to select while drawing: a loop drawn round ink selects what
    /// the lasso would take inside it, and draws nothing.
    package let selects: Bool
    /// Circle to select after drawing: the Pencil pressed and held on a
    /// loop round ink that has landed turns the loop into the lasso's line,
    /// and that selects what it goes round.
    package let selectsByPress: Bool
    /// The shapes draw and hold may make.
    package let families: ShapeFamilies

    package init(
        seconds: TimeInterval, shapes: Bool = true, selects: Bool = false, selectsByPress: Bool = false,
        families: ShapeFamilies = .all
    ) {
        TNPrecondition.require(seconds.isFinite && seconds > 0, "a hold of \(seconds) seconds")
        self.seconds = seconds
        self.shapes = shapes
        self.selects = selects
        self.selectsByPress = selectsByPress
        self.families = families
    }
}

/// How the lasso is drawn: a loop by hand, which takes what it closes
/// around, or a box dragged corner to corner.
package enum LassoShape: String, Sendable, Codable, CaseIterable {
    case freehand, rectangle
}

/// How far beyond the outline the lasso reaches, at every zoom.
package enum LassoSensitivity: Int, Sendable, Codable, CaseIterable {
    case off = 0
    case low = 2
    case medium = 6
    case high = 12
}

/// An eraser as the canvas is told it: what it does to the ink it passes
/// over, and how wide it is on the glass, the same at every zoom. On the
/// page it reaches that divided by the zoom, and the outline drawn under
/// the Pencil, the sweep and the mask all take that one figure, `reach`.
package struct CanvasEraser: Sendable, Equatable {
    package enum Kind: Sendable, Equatable {
        /// Takes every stroke it touches, whole.
        case stroke
        /// Takes the part of each stroke it passes over, the line's whole
        /// width there, and leaves the rest as strokes of their own.
        case standard
        /// Cuts each stroke exactly along its own outline.
        case precision
    }

    package let kind: Kind
    /// Screen points across.
    package let diameter: Double
    /// Erase highlighter only: ink from the other pens is left alone.
    package let highlighterOnly: Bool

    package init(_ kind: Kind, diameter: Double, highlighterOnly: Bool = false) {
        TNPrecondition.require(diameter.isFinite && diameter > 0, "an eraser \(diameter) points across")
        self.kind = kind
        self.diameter = diameter
        self.highlighterOnly = highlighterOnly
    }

    /// How far either side of the Pencil it reaches on the page at `zoom`,
    /// screen points a page point: half its size on the glass, over the
    /// zoom.
    package func reach(atZoom zoom: Double) -> Double {
        TNPrecondition.require(zoom.isFinite && zoom > 0, "an eraser at zoom \(zoom)")
        return diameter / 2 / zoom
    }

    /// Whether this eraser may touch `stroke` at all.
    package func reaches(_ stroke: InkStroke) -> Bool {
        !highlighterOnly || stroke.pen.kind.isHighlighter
    }
}

/// The colors to type in: the toolbar's, and every palette under its name.
package struct TypingColors: Sendable, Equatable {
    package struct Palette: Sendable, Equatable {
        package let name: String
        package let colors: [NamedColor]

        package init(name: String, colors: [NamedColor]) {
            self.name = name
            self.colors = colors
        }
    }

    package let toolbar: [NamedColor]
    package let palettes: [Palette]

    package init(toolbar: [NamedColor] = [], palettes: [Palette] = []) {
        self.toolbar = toolbar
        self.palettes = palettes
    }
}

/// What the runtime is told about the editing environment: the tool, the
/// theme, the appearance the pages are drawn in, and how they scroll.
package struct CanvasEnvironment: Sendable {
    package let tool: CanvasTool
    package let theme: Theme
    package let appearance: PageAppearance
    package let scrolling: PageScrolling
    package let lassoSensitivity: LassoSensitivity
    /// Whether a dragged selection lines up with what is around it.
    package let linesUp: Bool
    /// What a finger's double tap types with while a pen or an eraser is in
    /// hand, and how the text tool types.
    package let typing: TextTyping
    /// What taps of two and three fingers do, and a finger's double tap.
    package let fingerTaps: FingerTaps
    /// Whether a Pencil held still where it landed is a gesture.
    package let tipHolds: Bool
    /// The fonts the person added, which the font menu lists. One that came
    /// or went is also a font words on a page may name, so an open box is
    /// set again.
    package let fonts: [TextFont]
    /// Whether the ruler is out. Where it lies is the runtime's.
    package let isRulerOut: Bool
    /// Whether the notebook is open to read only: the canvas takes no ink and
    /// changes nothing, and the Pencil scrolls and opens links as a finger does.
    package let isReading: Bool
    /// The zoom window, while it is out. What it shows is the runtime's.
    package let zoomWindow: ZoomWindowSetup?
    /// What an arrow drawn from the side of a shape looks like.
    package let arrows: ArrowLook
    /// How the page is shown to an audience, while someone presents.
    package let audience: AudienceSetup?
    /// The pen or the eraser that writes in My notes, while they are out.
    package let asideTool: CanvasTool?
    /// The colors the bar over the keyboard offers.
    package let typingColors: TypingColors
    package init(
        tool: CanvasTool, theme: Theme, appearance: PageAppearance,
        scrolling: PageScrolling = .builtIn, lassoSensitivity: LassoSensitivity = .off, linesUp: Bool = true, typing: TextTyping = .builtIn,
        fingerTaps: FingerTaps = .builtIn, tipHolds: Bool = false, fonts: [TextFont] = [], isRulerOut: Bool = false, isReading: Bool = false,
        zoomWindow: ZoomWindowSetup? = nil, arrows: ArrowLook = ArrowLook(), audience: AudienceSetup? = nil, asideTool: CanvasTool? = nil,
        typingColors: TypingColors = TypingColors()
    ) {
        self.typingColors = typingColors
        self.arrows = arrows
        self.audience = audience
        self.asideTool = asideTool
        self.isReading = isReading
        self.zoomWindow = zoomWindow
        self.isRulerOut = isRulerOut
        self.fingerTaps = fingerTaps
        self.tipHolds = tipHolds
        self.fonts = fonts
        self.typing = typing
        self.tool = tool
        self.theme = theme
        self.appearance = appearance
        self.scrolling = scrolling
        self.lassoSensitivity = lassoSensitivity
        self.linesUp = linesUp
    }
}

/// One page's content, pushed down as a value. Two shapes, two factories:
/// an editable page carries ink (empty means no strokes) and a sequence;
/// a placeholder carries faults and no ink. The memberwise form is private
/// so no third shape can be built.
package struct PageSnapshot: Sendable, Equatable {
    package let id: PageID
    package let ink: Ink?
    package let layers: [Layer]
    package let composite: Composite?
    package let faults: [PageFault]
    package let inkSeq: InkSeq?
    /// What shows of the page's other plies. The ink and the layers are of the
    /// one written on.
    package let beside: Beside

    private init(id: PageID, ink: Ink?, layers: [Layer], composite: Composite?, faults: [PageFault], inkSeq: InkSeq?, beside: Beside) {
        self.beside = beside
        self.id = id
        self.ink = ink
        self.layers = layers
        self.composite = composite
        self.faults = faults
        self.inkSeq = inkSeq
    }

    package static func editable(id: PageID, ink: Ink, layers: [Layer], beside: Beside = .none, composite: Composite?, inkSeq: InkSeq) -> PageSnapshot {
        PageSnapshot(id: id, ink: ink, layers: layers, composite: composite, faults: [], inkSeq: inkSeq, beside: beside)
    }

    /// At least one fault: with none, `isEditable` would say yes to a page
    /// with no ink.
    package static func placeholder(id: PageID, faults: [PageFault]) -> PageSnapshot {
        TNPrecondition.require(!faults.isEmpty, "page \(id) was made a placeholder with no fault")
        return PageSnapshot(id: id, ink: nil, layers: [], composite: nil, faults: faults, inkSeq: nil, beside: .none)
    }

    package var isEditable: Bool { faults.isEmpty }
}

package enum TransformOutcome: Sendable, Equatable {
    case accepted
    case refused(reason: String)
}

/// A point of a page, where a drag let something go.
package struct PageSpot: Sendable, Equatable {
    package let page: PageID
    package let point: PagePoint

    package init(page: PageID, point: PagePoint) {
        self.page = page
        self.point = point
    }
}

/// What the lasso has up on a page, as the edit menu's Copy and Cut name
/// it: the strokes it caught, or the one layer it selected.
package enum CanvasSelection: Sendable, Hashable {
    case strokes(Set<StrokeID>)
    case layer(LayerID)
    case region(Set<StrokeID>, [LayerID])

    package var strokeIDs: Set<StrokeID> {
        switch self {
        case .strokes(let ids), .region(let ids, _): ids
        case .layer: []
        }
    }

    package var layerIDs: [LayerID] {
        switch self {
        case .strokes: []
        case .layer(let id): [id]
        case .region(_, let ids): ids
        }
    }
}

/// What the edit menu puts on the pasteboard and looks for there, named
/// once for both sides of the seam: the runtime asks the pasteboard whether
/// it holds one, and the editor writes and reads it.
package enum Clipboard {
    /// Strokes copied in TuberNotes: the engine's bytes for them, as a
    /// page's ink is written (`InkEngine.encode`). They belong to no page,
    /// and a paste mints each a new identity (`Docs/Contract.md`, *Copied
    /// strokes belong to no page*).
    package static let strokesType = "com.tubernotes.strokes"
    /// Which of those strokes are tasks, beside them.
    package static let tasksType = "com.tubernotes.tasks"
    package static let selectionType = "com.tubernotes.selection"
    /// A whole page copied in TuberNotes, which pastes as a page.
    package static let pageType = "com.tubernotes.page"
}

/// Down: the runtime is driven.
@MainActor package protocol CanvasSurface: AnyObject {
    func setPages(_ pages: [PageDescriptor], seq: StructureSeq, answering: ReportSeq?)
    /// The `setPages` after this has `page` rotated by `turn`: said first,
    /// so the runtime can show the page going round. A geometry alone does
    /// not say it, since new paper lays a rotated page upright again.
    func willRotate(_ page: PageID, by turn: PageRotation)
    func installContent(_ snapshot: PageSnapshot)
    /// `crossing` when it is another ply's than the ink the canvas has.
    func restoreInk(on page: PageID, _ ink: Ink, seq: InkSeq, crossing: PlyCrossing?)
    func scroll(to page: PageID)
    /// The notebook dropped this page's content (`prune`). The runtime
    /// forgets its snapshot; the page gets a canvas again only from a later
    /// `installContent`. Never sent for a page with a canvas.
    func unload(_ page: PageID)
    /// A refreshed backdrop for a live page, with the layer list it was
    /// rendered from and what shows of its other plies, so the runtime's hit
    /// rects match the picture. Ink is untouched.
    func updateComposite(on page: PageID, _ composite: Composite, layers: [Layer], beside: Beside)
    /// The links in the PDFs on a page the runtime has content for: what a
    /// finger may touch there. Kept with the page, and again only when they
    /// are others. Nothing on the screen changes.
    func setLinks(_ links: PageLinks, on page: PageID)
    /// The selection's layers as pictures a drag moves, one for each picture
    /// of the page they are in.
    func installMovingLayers(_ moving: [MovingLayers], on page: PageID, answering request: UUID)
    /// The layer and its value; arrives with the composite that omits the
    /// layer, and the runtime raises a live text view over it.
    func beginTextEditing(on page: PageID, _ start: TextEditStart)
    /// Arrives with the composite that has the committed text; the runtime
    /// takes the live view down.
    func endTextEditing(on page: PageID, layer: LayerID)
    /// The tool and the theme, pushed, never parked here. The runtime acts
    /// on what changed: a theme alone sends no tool.
    func apply(_ environment: CanvasEnvironment)
    /// Typing owns undo while a box is open. One-way; the text view's own
    /// manager answers and nothing is reported back.
    func undoTyping()
    func redoTyping()
    /// Lifts every strip of tape on `page`, or puts them back, answered by
    /// `tapesLifted`. Asked of the canvas so that each is seen to move.
    func liftTapes(_ isLifted: Bool, on page: PageID)
}

/// Up: value reports and answered questions.
@MainActor package protocol CanvasReporting: AnyObject {
    /// A tool use ended and changed the page's ink: the whole value. An
    /// install is never reported back. `drawn`: when a hold turned the
    /// stroke that landed, its last, into a shape or a straight line, that
    /// stroke as the hand drew it up to the hold, under an identity of its
    /// own.
    func inkChanged(on page: PageID, _ ink: Ink, drawn: InkStroke?)
    /// One selection edit, including any ink and layers it changes.
    func selectionEdited(on page: PageID, _ selection: CanvasSelection, edit: SelectionEdit) -> SelectionEditOutcome
    func layerTransformed(on page: PageID, layer: LayerID, to transform: PageSpaceTransform) -> TransformOutcome
    /// A link's or a text box's new origin, from a drag of its selection
    /// frame, and nothing else: the frame never resizes or rotates one, and a
    /// text box's size reaches the notebook only through `textEditingEnded`.
    /// Answered the way a transform is.
    func layerMoved(on page: PageID, layer: LayerID, to origin: PagePoint) -> TransformOutcome
    /// Delete from the selected object's menu. Answered by an
    /// `updateComposite` that omits the layer, which is also what takes the
    /// selection frame down.
    func layerDeleteRequested(on page: PageID, layer: LayerID)
    /// Lock or Unlock from the selected object's menu. Answered by an
    /// `updateComposite` whose layer list carries the flag, which is what
    /// takes the handles down or puts them back.
    func layerLockRequested(on page: PageID, layer: LayerID, locked: Bool)
    /// Open a preview in the editor; the canvas and notebook are unchanged.
    func imageBackgroundRemovalRequested(on page: PageID, layer: LayerID, placement: CGAffineTransform)
    /// Crop, from a selected photo's toolbar or menu: where the photo is in
    /// the window, for it to be lifted from. Answered by an `updateComposite`
    /// once the crop is done, and by nothing when it is canceled.
    func imageCropRequested(on page: PageID, layer: LayerID, placement: CGAffineTransform)
    /// Unlocked layers were selected, or their page's picture changed under
    /// the selection. Answered by `installMovingLayers`.
    func movingLayersRequested(on page: PageID, layers: [LayerID], request: UUID)
    /// Keep as text, from a selected note's menu. Answered by an
    /// `updateComposite` whose layer list holds a text box where the note
    /// was, which takes the note's frame down.
    func noteKeepRequested(on page: PageID, layer: LayerID)
    /// Ask, from a lasso's toolbar: `region` is the part of the page the
    /// lasso is around, what the question is about, and `frame` is where
    /// that frame is on the canvas, for the question to be asked beside it.
    /// One-way: nothing on the canvas changes.
    func askRequested(on page: PageID, about region: PageRect, at frame: CGRect)
    /// Color, from a selection's toolbar: the colors it is in now, its
    /// button's place on the canvas, and what each color picked there is
    /// given to. Nothing is picked until the person does.
    func selectionColorsRequested(on page: PageID, _ held: SelectionColors, at frame: CGRect, choose: @escaping @MainActor (SelectionColor) -> Void)
    /// Writing, from a lasso's toolbar: what is selected, and where the
    /// toolbar and the selection are on the canvas, for the card to come up
    /// beside them. Answered by `showWriting`.
    func writingRequested(on page: PageID, _ selection: CanvasSelection, bar: CGRect, around frame: CGRect)
    /// The page moved under the card, for the zoom window gone, the chrome
    /// or a window turned: where the two are now.
    func writingMoved(on page: PageID, bar: CGRect, around frame: CGRect)
    /// The card has to go. `keeping`: a touch on the page put it away, so
    /// what the person sees there stays. Otherwise what it was about is no
    /// longer selected, and nothing is left of it.
    func writingPutAway(on page: PageID, keeping: Bool)
    /// The Pencil lifted from My notes and changed them: all that is written
    /// beside the page. The page itself is as it was.
    func asideChanged(beside page: PageID, _ ink: Ink)
    /// A zoom or a pan came to rest showing `view` of the page, at more
    /// pixels than its composite has: the notebook renders that part again
    /// at them, and keeps doing so with every composite of the page, until
    /// a report of nil, when the composite is enough again. One-way: the
    /// answer is an `updateComposite` with a detail.
    func viewSettled(on page: PageID, _ view: PageView?)
    /// The zoom window came to rest on `view` of the page, at more pixels
    /// than its composite has: rendered and kept up as `viewSettled`'s is,
    /// until a report of nil. The answer is an `updateComposite` with a
    /// `closeUp`.
    func closeUpSettled(on page: PageID, _ view: PageView?)
    /// A board's pan or zoom came to rest at `camera`, which is kept for the
    /// next time the board is opened. Never per frame.
    func cameraSettled(on page: PageID, _ camera: BoardCamera)
    func pageBecameCurrent(_ page: PageID)
    /// A side tab was tapped, or held, and where it is on the canvas.
    func sideTabTouched(_ tab: SideTabID, at frame: CGRect, isHeld: Bool)

    /// A tag beside the page was tapped, or, for nil, the label that stands
    /// for those there was no room for.
    func tagTouched(_ tag: TagID?, at frame: CGRect)
    /// Where the pages are going while they move: the page a jump slides
    /// to, or the one nearest the middle under a finger, each time that
    /// changes; nil once they come to rest, after the `pageBecameCurrent`
    /// of a turn that landed somewhere new. Never per frame. One-way: the
    /// editor shows the page count from it, and the notebook is not told.
    func pagesTurning(toward page: PageID?)
    func windowChanged(to pages: [PageID])
    /// A drag let go far enough past the first page or the last to ask for
    /// another there.
    func boundaryReached(_ end: NotebookEnd, seq: ReportSeq)
    func linkActivated(on page: PageID, layer: LayerID)
    /// A finger tapped or held a link in typed words or in a PDF, or an
    /// action of the held words' menu was chosen. One-way: the editor says
    /// where it goes, and follows it.
    func linkTouched(on page: PageID, _ link: TouchedLink, _ touch: LinkTouch)
    /// Link, from the bar over the keyboard: the address the words have now,
    /// where they are on the canvas, and what the one given is handed to,
    /// nil for none. `end` once the question is put away, however it was.
    func linkAddressRequested(
        on page: PageID, held: String?, at frame: CGRect, choose: @escaping @MainActor (String?) -> Void, end: @escaping @MainActor () -> Void
    )
    /// More fonts, from the bar over the keyboard: the font the words are in,
    /// and what the one picked is handed to. `end` once the list is put away.
    func fontsRequested(held: TextFont, choose: @escaping @MainActor (TextFont) -> Void, end: @escaping @MainActor () -> Void)
    /// Edit link, from a selected link's toolbar: which page it goes to is
    /// asked for by the editor, which answers with a composite like any
    /// other edit.
    func linkTargetRequested(on page: PageID, layer: LayerID)
    func retired(_ page: PageID, finalInk: Ink?)
    /// The system undo gesture or the toolbar, arriving through the runtime.
    func undoRequested()
    func redoRequested()
    /// A quick tap of the fingers that undoes, by the box round them on the
    /// canvas: what it took back is said beside them.
    func undoTapped(by fingers: CGRect)
    /// Paint bucket was tapped where no lines close an area, by the box round
    /// the Pencil or the finger on the canvas: nothing was filled, and that is
    /// said beside it.
    func foundNothingToFill(on page: PageID, at tap: CGRect)
    /// A strip of tape was laid over `rect`. Answered by the composite that
    /// has it, or by false when the page cannot take one now.
    func tapeLaid(on page: PageID, over rect: PageRect, color: RGBA8) -> Bool
    /// Strips of tape were lifted off what they hide, or put back. Answered by
    /// the composite that shows them so.
    func tapesLifted(on page: PageID, layers: Set<LayerID>, isLifted: Bool)
    /// A sticky note was folded up, or opened. Answered by the composite that
    /// shows it so, and by the ink that has what is written on it or does not.
    func stickyFolded(on page: PageID, layer: LayerID, isFolded: Bool)
    /// A table's rows, columns or header were changed. Answered as an edit of a
    /// layer is, or with false when the page cannot take it.
    func tableEdited(on page: PageID, layer: LayerID, _ edit: TableEdit) -> Bool
    /// Strokes were written in a table and the Pencil has been up a while since:
    /// rows they came to the foot of make room. Never while a stroke is in
    /// flight, since that may move the ink of the rows below.
    func tableWritten(on page: PageID, layer: LayerID, _ strokes: Set<StrokeID>)
    /// A cell of a table to be typed in. Answered as `textEditRequested` is.
    func cellTyped(on page: PageID, layer: LayerID, _ cell: TableCell)
    /// An arrow was drawn from the side of a shape, or an end of one was let
    /// go. Answered with the arrow, whose composite follows, or with nil when
    /// the page cannot take it.
    func arrowDrawn(on page: PageID, _ drawing: ArrowDrawing) -> LayerID?
    /// The one shape or arrow that is selected and at rest, for its card, or
    /// nil. Again when it changes. One-way.
    func styledSelected(on page: PageID, _ selection: StyledSelection?)
    /// The Pencil rested where it landed, at `point` on the canvas, and what
    /// it began there is taken back. Answered by `openWheel`, or by nothing.
    func tipHeld(at point: CGPoint)
    /// The wheel came up, or another of its places is pointed at.
    func wheelMoved(_ sight: WheelSight)
    /// A place was picked, and the wheel is gone. `seen`: it was up to be
    /// looked at.
    func wheelPicked(_ spot: WheelSpot, seen: Bool)
    /// The wheel is gone with nothing picked.
    func wheelClosed()
    /// Put away, from the ruler's own menu. Answered by an environment
    /// without it.
    func rulerPutAway()
    /// Closed, from the zoom window's own bar. Answered as the ruler is.
    func zoomWindowPutAway()
    /// The thickness of the tool in hand, asked for in the zoom window's bar,
    /// by its button's place on the canvas. The editor puts up what sets it.
    func zoomWindowWidthsRequested(at frame: CGRect)
    /// A tap on paper with the text tool, or a finger's double tap with a
    /// pen; the style rides with it. Answered by `beginTextEditing` once the
    /// composite omits the layer.
    func textBoxRequested(on page: PageID, at point: PagePoint, typing: TextTyping)
    /// A tap in a text rect with the text tool. Answered the same way, or by
    /// `endTextEditing` alone when the notebook opens no session.
    func textEditRequested(on page: PageID, layer: LayerID)
    /// A checklist item's circle, tapped on the page. Answered by the
    /// composite that draws it.
    func textTickRequested(on page: PageID, layer: LayerID, cell: TableCell?, paragraph: Int)
    /// A handwritten task's circle, tapped on the page. Answered by
    /// `restoreInk`.
    func taskTickRequested(on page: PageID, task: TaskID)
    /// *Choose a day*, from the toolbar of a selection with tasks in it: the
    /// day they have now, the button's place on the canvas, and what the day
    /// picked is given to.
    func taskDayRequested(on page: PageID, _ held: TaskDay?, at frame: CGRect, choose: @escaping @MainActor (TaskDay?) -> Void)
    /// The style typed with was changed from the bar over the keyboard, so
    /// the next text begins in it.
    func textStyleChosen(_ style: TextStyle, _ alignment: TextAlignment)
    /// The page's own text grew or shrank by `distance` at `y`: what is
    /// beside it below there moves as far. Answered as any edit of the ink
    /// or the layers is, and at once with how low the text may go: the
    /// column's foot, or the top of what has no room left to move.
    func textMadeRoom(on page: PageID, below y: Double, by distance: Double) -> Double
    /// The page's own text reached the foot of its column, and `rest` no
    /// longer fits. The next page takes it, at the head of its own text;
    /// with `caret`, a place in `rest`, the caret goes with it, and the
    /// session on this page has ended. False, and nothing was taken, when
    /// the next page is not ready.
    func textRanOver(from page: PageID, _ rest: TextPassage, caret: Int?) -> Bool
    /// The whole committed value. Answered by `endTextEditing` once the
    /// composite has the text.
    func textEditingEnded(on page: PageID, layer: LayerID, _ text: TextLayer)
    /// Copy from the edit menu, or the copy a cut makes before its delete:
    /// what the lasso has up on the current page. One-way: the editor
    /// writes the pasteboard from the notebook's copy, nothing on the canvas
    /// changes, and a cut's delete follows as the selection's Delete
    /// reports it.
    func copyRequested(on page: PageID, _ selection: CanvasSelection)
    /// Export, in the menu of a selection on a board.
    func exportRequested(on page: PageID, _ selection: CanvasSelection)
    /// Save as element, in a selection's menu. The editor asks its name and
    /// the library keeps it; nothing on the canvas changes.
    func elementRequested(on page: PageID, _ selection: CanvasSelection)
    /// Make a card, in a selection's menu or a strip of tape's. The editor asks
    /// what is the question and what the answer; nothing on the canvas changes.
    func cardRequested(on page: PageID, _ selection: CanvasSelection)
    /// The page's other plies, from the top, for a selection's menu to have
    /// where it can go. None on a page nobody gave any.
    func pliesRequested(on page: PageID) -> [Ply]
    /// Move to layer, in a selection's menu. Answered by the restore and the
    /// composite that have it there, or by false when it can't go.
    func plyMoveRequested(on page: PageID, _ selection: CanvasSelection, to ply: PlyID) -> Bool
    /// Whether anything on the page is selected, told as that changes.
    func selectionChanged(on page: PageID, isSelecting: Bool)
    func copyBeforeCut(on page: PageID, _ selection: CanvasSelection, then: @escaping @MainActor () -> Void)
    /// Paste from the edit menu: `point` is the middle of the part of the
    /// page on screen, in page points, inside the page. Answered as an
    /// insert is, by the restore that holds pasted strokes or the composite
    /// that holds a pasted layer.
    func pasteRequested(on page: PageID, at point: PagePoint)
}

/// The colors a selection is in, each once: `kept`, as its strokes and
/// words hold them, and `shown`, as the page draws them.
package struct SelectionColors: Sendable, Equatable {
    package let kept: [RGBA8]
    package let shown: [RGBA8]
    /// Highlighter and nothing else, whose colors are offered as its own.
    package let areHighlights: Bool

    package init(kept: [RGBA8], shown: [RGBA8], areHighlights: Bool) {
        self.kept = kept
        self.shown = shown
        self.areHighlights = areHighlights
    }
}

/// A color a selection is given: what its ink, words and shapes take, and what
/// the highlights among them do.
package struct SelectionColor: Sendable, Equatable {
    package let ink: RGBA8
    package let highlight: RGBA8

    package init(ink: RGBA8, highlight: RGBA8) {
        self.ink = ink
        self.highlight = highlight
    }
}

extension CanvasReporting {
    /// A runtime of pages has no camera to report.
    package func cameraSettled(on page: PageID, _ camera: BoardCamera) {}

    package func undoTapped(by fingers: CGRect) { undoRequested() }
    package func tipHeld(at point: CGPoint) {}
    package func wheelMoved(_ sight: WheelSight) {}
    package func wheelPicked(_ spot: WheelSpot, seen: Bool) {}
    package func wheelClosed() {}
    package func rulerPutAway() {}
    package func sideTabTouched(_ tab: SideTabID, at frame: CGRect, isHeld: Bool) {}
    package func tagTouched(_ tag: TagID?, at frame: CGRect) {}
    package func zoomWindowPutAway() {}
    package func zoomWindowWidthsRequested(at frame: CGRect) {}
    package func closeUpSettled(on page: PageID, _ view: PageView?) {}
    package func writingRequested(on page: PageID, _ selection: CanvasSelection, bar: CGRect, around frame: CGRect) {}
    package func writingMoved(on page: PageID, bar: CGRect, around frame: CGRect) {}
    package func writingPutAway(on page: PageID, keeping: Bool) {}

    package func foundNothingToFill(on page: PageID, at tap: CGRect) {}
    package func tapeLaid(on page: PageID, over rect: PageRect, color: RGBA8) -> Bool { false }
    package func tapesLifted(on page: PageID, layers: Set<LayerID>, isLifted: Bool) {}
    package func stickyFolded(on page: PageID, layer: LayerID, isFolded: Bool) {}
    package func arrowDrawn(on page: PageID, _ drawing: ArrowDrawing) -> LayerID? { nil }
    package func tableEdited(on page: PageID, layer: LayerID, _ edit: TableEdit) -> Bool { false }
    package func tableWritten(on page: PageID, layer: LayerID, _ strokes: Set<StrokeID>) {}
    package func cellTyped(on page: PageID, layer: LayerID, _ cell: TableCell) {}
    package func styledSelected(on page: PageID, _ selection: StyledSelection?) {}

    package func copyBeforeCut(on page: PageID, _ selection: CanvasSelection, then: @escaping @MainActor () -> Void) {
        copyRequested(on: page, selection)
        then()
    }

    package func selectionEdited(on page: PageID, _ selection: CanvasSelection, edit: SelectionEdit) -> SelectionEditOutcome {
        .refused(reason: "selection edits are unavailable")
    }

    /// A tool use's ink that no hold turned.
    package func inkChanged(on page: PageID, _ ink: Ink) {
        inkChanged(on: page, ink, drawn: nil)
    }
}
