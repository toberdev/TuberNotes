import CoreGraphics
import CoreText
import Foundation
import ImageIO
import TNCore
import TNFormat
import TNModel

/// What one thumbnail was rendered from. `version` is the notebook's per-page
/// content version, so paper, geometry, layers, and ink are all folded into
/// one number and the key never names them. `appearance` is how the page
/// was drawn, which no version moves.
package struct ThumbnailKey: Hashable, Sendable {
    package let page: PageID
    package let version: UInt64
    package let appearance: PageAppearance

    package init(page: PageID, version: UInt64, appearance: PageAppearance) {
        self.page = page
        self.version = version
        self.appearance = appearance
    }
}

/// Composites and thumbnails, off the main actor. A composite is paper plus
/// every static layer as pixels, the layers above any of the ink as pictures
/// of their own; the ink is never in it.
///
/// Cache: decoded assets by reference. Owner: this actor. Bound:
/// `assetCacheBound` bytes, evicting oldest first. Evictor:
/// `BoundedCache.insert`, on insert, and `purge()` on memory pressure from
/// the app.
///
/// Cache: page thumbnails by `ThumbnailKey`. Owner: this actor, one per
/// notebook. Bound: `thumbnailCacheBound` bytes, evicting oldest first.
/// Evictor: `BoundedCache.insert`, on insert, and `purge()` on memory
/// pressure from the app.
package actor Renderer {
    package static let maximumLongEdgePixels: CGFloat = 2800
    /// The long edge of a composite's detail at most: the part of a page in
    /// view, a little past the screen, at the screen's pixels. 4096 holds the
    /// 13-inch iPad's whole screen, 2752 by 2064 pixels, with the canvas's
    /// margin round it, and is at most 64 MB however deep the zoom, because
    /// the deeper the zoom, the less of the page is in view.
    package static let maximumDetailLongEdgePixels: CGFloat = 4096
    package static let assetCacheBound = 48 * 1024 * 1024
    /// One value, so `ThumbnailKey` does not carry it. A US Letter thumbnail
    /// is 371 by 480 pixels, about 710 KB; the bound holds about 45.
    package static let thumbnailLongEdgePixels = 480
    package static let thumbnailCacheBound = 32 * 1024 * 1024

    private let assets: any AssetReading
    private var decoded = BoundedCache<AssetPart, DecodedAsset>(bound: Renderer.assetCacheBound, cost: \.bytes)
    private var thumbnails = BoundedCache<ThumbnailKey, CGImage>(bound: Renderer.thumbnailCacheBound, cost: { $0.bytesPerRow * $0.height })
    /// Asset reads in flight. Not a cache, so it declares no bound: an entry
    /// lives only until its read lands. This actor is reentrant across a
    /// read, and a render that misses `decoded` waits here instead of opening
    /// a read of its own.
    private var reading: [AssetPart: Task<DecodedAsset?, Never>] = [:]

    /// An asset, or the part of a photo a crop leaves in sight.
    private struct AssetPart: Hashable {
        let asset: AssetRef
        var crop: ImageCrop?
    }

    private enum DecodedAsset: Sendable {
        case image(CGImage, bytes: Int)
        case pdf(PDFSource, bytes: Int)
        var bytes: Int {
            switch self {
            case .image(_, let bytes), .pdf(_, let bytes): bytes
            }
        }
    }

    /// The boards' layers as last drawn, so one that changed is drawn again
    /// and the rest are not (`boardComposite`).
    var boardLayers: [LayerID: BoardLayer] = [:]
    var boardLeaves: [LeafKey: LeafPicture] = [:]

    package init(assets: any AssetReading) {
        self.assets = assets
    }

    /// What this iPad shows on a planner's pages. It is drawn into the screen's
    /// pictures and into no other: not a thumbnail or a cover, which are kept,
    /// nor what the assistant or a search reads.
    private(set) var plannerMarks = PlannerMarks.none
    private var markTurn: UInt64 = 0

    /// The one asked for last wins, whichever comes first.
    package func show(_ marks: PlannerMarks, turn: UInt64) {
        guard turn > markTurn else { return }
        markTurn = turn
        plannerMarks = marks
    }

    package func purge() {
        decoded.removeAll()
        thumbnails.removeAll()
        boardLayers.removeAll()
        boardLeaves.removeAll()
        plyPictures.removeAll()
    }

    /// The scale that fits the long edge under the pixel cap, no more than
    /// `requested`.
    package static func cappedScale(for geometry: PageGeometry, requested: CGFloat) -> CGFloat {
        let longEdge = max(geometry.width, geometry.height)
        return min(requested, maximumLongEdgePixels / longEdge)
    }

    /// One ply on its way into a picture, or all that is on a page with none.
    struct Contents {
        let layers: [Layer]
        /// Nil where the canvas draws it.
        let ink: Ink?
        /// All of it, for one that is drawn already.
        var picture: CGImage?
        var opacity = 1.0

        static func of(_ plies: [Beside.Shown]) -> [Contents] { plies.map { Contents(layers: $0.content.layers, ink: $0.content.ink, opacity: $0.opacity) } }

        /// A page's plies, `layers` and `ink` on the one written on.
        static func whole(_ layers: [Layer], _ ink: Ink, _ beside: Beside) -> [Contents] {
            of(beside.below) + [Contents(layers: layers, ink: ink, opacity: beside.opacity)] + of(beside.above)
        }
    }

    /// The part of the page a picture's ink is drawn over, and its pixels a
    /// point.
    struct InkGrid {
        let rect: CGRect
        let scale: CGFloat
    }

    /// One of a page's plies beside the one written on, whole and on nothing,
    /// over the whole page.
    ///
    /// Cache: the last few drawn, so that one shown, thinned, ordered or gone to
    /// draws none of the ink of the rest again, nor does what is done to a photo
    /// beside them. Owner: this actor. Bound: `plyBound` pictures, a composite's
    /// pixels each. Evictor: `pictured`, the one longest unused first, and
    /// `purge()`.
    private struct PlyPicture {
        let content: PlyContent
        let geometry: PageGeometry
        let scale: CGFloat
        let appearance: PageAppearance
        let notes: Double
        let image: CGImage

        func isOf(_ content: PlyContent, _ geometry: PageGeometry, _ scale: CGFloat, _ appearance: PageAppearance, _ notes: Double) -> Bool {
            self.geometry == geometry && self.scale == scale && self.appearance == appearance && self.notes == notes && self.content == content
        }
    }

    private var plyPictures: [PlyPicture] = []
    private static let plyBound = 6

    /// `plies` each as its picture, to be laid over one another.
    private func pictured(_ plies: [Beside.Shown], geometry: PageGeometry, scale: CGFloat, width: Int, height: Int, appearance: PageAppearance, notes: Double) async -> [Contents]? {
        var contents: [Contents] = []
        for ply in plies {
            if let at = plyPictures.firstIndex(where: { $0.isOf(ply.content, geometry, scale, appearance, notes) }) {
                plyPictures.append(plyPictures.remove(at: at))
                contents.append(Contents(layers: [], ink: nil, picture: plyPictures.last!.image, opacity: ply.opacity))
                continue
            }
            guard let context = Self.page(width: width, height: height, scale: scale) else { return nil }
            let grid = InkGrid(rect: CGRect(x: 0, y: 0, width: geometry.width, height: geometry.height), scale: scale)
            let drewAll = await draw([Contents(layers: ply.content.layers, ink: ply.content.ink)], grid: grid, appearance: appearance, notes: notes, in: context)
            guard !Task.isCancelled, let image = context.makeImage() else { return nil }
            contents.append(Contents(layers: [], ink: nil, picture: image, opacity: ply.opacity))
            // One whose photo did not draw is drawn again.
            guard drewAll else { continue }
            plyPictures.append(PlyPicture(content: ply.content, geometry: geometry, scale: scale, appearance: appearance, notes: notes, image: image))
            if plyPictures.count > Self.plyBound { plyPictures.removeFirst() }
        }
        return contents
    }

    /// Paper and layers at `scale` pixels per point, capped, drawn in the
    /// page's appearance. The screen's picture is the one that draws the
    /// assistant's notes, at `notes` opacity, where 0 leaves them out; every
    /// other picture leaves them out.
    /// `beside` is what shows of the page's other plies, ink and all.
    package func composite(
        geometry: PageGeometry, paper: Paper, layers: [Layer], beside: Beside = .none, scale requested: CGFloat, appearance: PageAppearance, notes: Double = 1
    ) async -> Composite? {
        TNPrecondition.require(notes >= 0 && notes <= 1, "a note opacity is between 0 and 1: \(notes)")
        let scale = Self.cappedScale(for: geometry, requested: requested)
        let width = Int((geometry.width * scale).rounded(.up)), height = Int((geometry.height * scale).rounded(.up))
        let stack = PageStack(layers, isApart: beside.opacity < 1), beneath = [Contents(layers: stack.beneath, ink: nil)]
        let page = CGRect(x: 0, y: 0, width: geometry.width, height: geometry.height), shown = appearance.page(paper)
        guard let below = await pictured(beside.below, geometry: geometry, scale: scale, width: width, height: height, appearance: shown, notes: notes),
              let above = await pictured(beside.above, geometry: geometry, scale: scale, width: width, height: height, appearance: shown, notes: notes),
              let image = await compose(
                  geometry: geometry, paper: paper, contents: below + beneath, scale: scale, width: width, height: height, appearance: appearance, notes: notes, marks: plannerMarks
              ) else { return nil }
        var over: CGImage?
        if !above.isEmpty {
            over = await compose(geometry: geometry, paper: nil, contents: above, scale: scale, width: width, height: height, appearance: shown)
            guard over != nil else { return nil }
        }
        var raised: [RaisedPicture] = []
        for group in stack.raised {
            // A group all off the page still has its place in the ink, which
            // an image dragged back in is drawn at: one empty pixel.
            let drawn = await picture(of: group, within: page, scale: scale, appearance: appearance.page(paper), notes: notes)
                ?? Self.bitmap(width: 1, height: 1)?.makeImage().map {
                    RaisedPicture(raised: group.raised, image: $0, rect: PageRect(x: 0, y: 0, width: 1 / scale, height: 1 / scale))
                }
            guard let drawn else { return nil }
            raised.append(drawn)
        }
        return Composite(image: image, raised: raised, over: over, opacity: beside.opacity)
    }

    /// Layers raised together, as one picture.
    private func picture(of group: PageStack.Group, within rect: CGRect, scale: CGFloat, appearance: PageAppearance, notes: Double) async -> RaisedPicture? {
        await picture(of: group.layers, within: rect, scale: scale, appearance: appearance, notes: notes).map {
            RaisedPicture(raised: group.raised, image: $0.image, rect: $0.rect)
        }
    }

    /// `layers` on nothing, over the part of `rect` they reach, on `rect`'s
    /// own grid of pixels. Nil when they reach none.
    func picture(of layers: [Layer], within rect: CGRect, scale: CGFloat, appearance: PageAppearance, notes: Double) async -> (image: CGImage, rect: PageRect)? {
        let reach = layers.reduce(CGRect.null) { $0.union(Self.reach(of: $1)) }.intersection(rect)
        guard !reach.isNull, reach.width > 0, reach.height > 0 else { return nil }
        let left = ((reach.minX - rect.minX) * scale).rounded(.down), top = ((reach.minY - rect.minY) * scale).rounded(.down)
        let width = ((reach.maxX - rect.minX) * scale).rounded(.up) - left, height = ((reach.maxY - rect.minY) * scale).rounded(.up) - top
        let origin = CGPoint(x: rect.minX + left / scale, y: rect.minY + top / scale)
        guard let context = Self.bitmap(width: Int(width), height: Int(height)) else { return nil }
        context.translateBy(x: 0, y: height)
        context.scaleBy(x: scale, y: -scale)
        context.translateBy(x: -origin.x, y: -origin.y)
        _ = await drawLayers(layers, appearance: appearance, notes: notes, in: context)
        guard let image = context.makeImage() else { return nil }
        return (image, PageRect(x: origin.x, y: origin.y, width: width / scale, height: height / scale))
    }

    /// Everything a layer draws, with a little room for its lines and for
    /// the soft edge of a picture.
    package static func reach(of layer: Layer) -> CGRect {
        let corners = [(0.0, 0.0), (1.0, 0.0), (0.0, 1.0), (1.0, 1.0)].map { layer.placement.apply(x: $0.0, y: $0.1) }
        var reach = corners.reduce(CGRect.null) { $0.union(CGRect(x: $1.x, y: $1.y, width: 0, height: 0)) }
        if case .note(let note) = layer.payload {
            reach = reach.union(CGRect(x: note.anchor.x, y: note.anchor.y, width: note.anchor.width, height: note.anchor.height + 2 * noteUnderline))
        }
        // The shadow of a sticky note and of a page falls past its paper.
        let room: Double = if let leaf = layer.leaf {
            LeafLook.reach * layer.transform.unitExtents.width / leaf.width
        } else {
            max(2, layer.sticky != nil ? StickyLook.reach * layer.paperScale : layer.shape == nil ? 0 : ShapeLayer.weight * layer.shapeScale)
        }
        return reach.insetBy(dx: -room, dy: -room)
    }

    /// What a drag of `selected` moves, a part for each picture of the page
    /// that has any of them. An image alone moves as the picture it is, at
    /// its own pixels. `following` are in none of it: a part of the page that
    /// has only those moves nothing, and is there to be without them. Nil when
    /// a part did not draw.
    package func movingLayers(
        _ selected: Set<LayerID>, without following: Set<LayerID> = [], geometry: PageGeometry, paper: Paper, layers: [Layer], beside: Beside = .none, scale: CGFloat,
        appearance: PageAppearance, notes: Double
    ) async -> [MovingLayers]? {
        let stack = PageStack(layers, isApart: beside.opacity < 1), under = Beside(below: beside.below, above: [], opacity: 1)
        var parts: [MovingLayers] = []
        for (raised, group) in [(nil, stack.beneath)] + stack.raised.map({ (Optional($0.raised), $0.layers) }) {
            guard let top = group.lastIndex(where: { selected.contains($0.id) && !following.contains($0.id) })
                ?? group.lastIndex(where: { following.contains($0.id) }) else { continue }
            let held = group.filter { selected.contains($0.id) && !following.contains($0.id) }, stays = { !selected.contains($0) && !following.contains($0) }
            let lower = group[..<top].filter { stays($0.id) }, upper = group[(top + 1)...].filter { stays($0.id) }
            let moving = held.isEmpty ? Self.nothing : await picture(moving: held, scale: scale, appearance: appearance.page(paper), notes: notes)
            guard !Task.isCancelled, let (image, rest, sheet) = moving else { return nil }
            var below: CGImage?, above: CGImage?
            if raised == nil {
                below = await composite(geometry: geometry, paper: paper, layers: lower, beside: under, scale: scale, appearance: appearance, notes: notes)?.image
                guard below != nil else { return nil }
            } else if !lower.isEmpty {
                below = await overlay(lower, geometry: geometry, scale: scale, appearance: appearance.page(paper), notes: notes)
                guard below != nil else { return nil }
            }
            if !upper.isEmpty {
                above = await overlay(upper, geometry: geometry, scale: scale, appearance: appearance.page(paper), notes: notes)
                guard above != nil else { return nil }
            }
            parts.append(MovingLayers(image: image, rest: rest, below: below, above: above, raised: raised, paper: sheet))
        }
        return parts
    }

    /// A picture of nothing, for a part of the page nothing moves on.
    static var nothing: (CGImage, PageSpaceTransform, MovingLayers.Paper?)? {
        bitmap(width: 1, height: 1)?.makeImage().map { ($0, .identity, nil) }
    }

    /// `layers` as one image, and where on the page it lies: all they reach,
    /// off the page too, since a drag can bring that in.
    private func picture(
        moving layers: [Layer], scale: CGFloat, appearance: PageAppearance, notes: Double
    ) async -> (CGImage, PageSpaceTransform, MovingLayers.Paper?)? {
        if layers.count == 1, case .image(let layer) = layers[0].payload {
            guard case .image(let image, _)? = await decodedAsset(layer.asset, crop: layer.crop, of: layer.naturalSize) else { return nil }
            return (image, layers[0].placement, nil)
        }
        if layers.count == 1, let made = await picture(ofPaper: layers[0], scale: scale, appearance: appearance) { return made }
        let reach = layers.reduce(CGRect.null) { $0.union(Self.reach(of: $1)) }
        let capped = min(scale, Self.maximumLongEdgePixels / max(reach.width, reach.height))
        guard let drawn = await picture(of: layers, within: reach, scale: capped, appearance: appearance, notes: notes) else { return nil }
        return (drawn.image, .unitSquare(to: drawn.rect), nil)
    }

    /// An open sticky note drawn as it is on its own paper, not as it is turned
    /// on the page, so that a side of it can be pulled. Nil for any other
    /// layer.
    func picture(
        ofPaper layer: Layer, scale: CGFloat, appearance: PageAppearance
    ) async -> (CGImage, PageSpaceTransform, MovingLayers.Paper?)? {
        guard let note = layer.sticky, !note.isFolded else { return nil }
        let flat = layer.with(note, at: .unitSquare(to: PageRect(x: 0, y: 0, width: note.width, height: note.height)))
        let reach = Self.reach(of: flat)
        let capped = min(scale * layer.paperScale, Self.maximumLongEdgePixels / max(reach.width, reach.height))
        guard let drawn = await picture(of: [flat], within: reach, scale: capped, appearance: appearance, notes: 1) else { return nil }
        let paper = MovingLayers.Paper(width: note.width, height: note.height, picture: drawn.rect, toPage: layer.paperToPage)
        return (drawn.image, PageSpaceTransform.unitSquare(to: drawn.rect).concatenating(PageSpaceTransform(layer.paperToPage)), paper)
    }

    /// `layers` on nothing, over the whole page.
    private func overlay(_ layers: [Layer], geometry: PageGeometry, scale requested: CGFloat, appearance: PageAppearance, notes: Double) async -> CGImage? {
        let scale = Self.cappedScale(for: geometry, requested: requested)
        let width = Int((geometry.width * scale).rounded(.up)), height = Int((geometry.height * scale).rounded(.up))
        guard let canvas = Self.bitmap(width: width, height: height) else { return nil }
        canvas.translateBy(x: 0, y: CGFloat(height))
        canvas.scaleBy(x: scale, y: -scale)
        _ = await drawLayers(layers, appearance: appearance, notes: notes, in: canvas)
        return canvas.makeImage()
    }

    /// The composite over `view.rect` alone, at `view.scale`, capped at
    /// `maximumDetailLongEdgePixels`: what a canvas draws over the composite
    /// where it is zoomed past the composite's pixels. The one draw path,
    /// clipped, so the detail and the composite cannot disagree. The view it
    /// answers with is the pixels it drew, rounded out to whole ones, and the
    /// scale it drew them at.
    package func detail(
        geometry: PageGeometry, paper: Paper, layers: [Layer], beside: Beside = .none, view: PageView, appearance: PageAppearance, notes: Double = 1
    ) async -> CompositeDetail? {
        TNPrecondition.require(notes >= 0 && notes <= 1, "a note opacity is between 0 and 1: \(notes)")
        let rect = CGRect(x: view.rect.x, y: view.rect.y, width: view.rect.width, height: view.rect.height)
        let scale = Self.detailScale(for: view)
        guard !geometry.isBoard else { return await boardDetail(layers: layers, over: rect, at: scale, appearance: appearance, notes: notes) }
        let width = Int((rect.width * scale).rounded(.up)), height = Int((rect.height * scale).rounded(.up))
        guard width > 0, height > 0 else { return nil }
        func drawn(_ contents: [Contents], on paper: Paper?, appearance: PageAppearance) async -> CGImage? {
            guard let context = Self.bitmap(width: width, height: height) else { return nil }
            context.translateBy(x: 0, y: CGFloat(height))
            context.scaleBy(x: scale, y: -scale)
            context.translateBy(x: -rect.minX, y: -rect.minY)
            context.clip(to: rect)
            await drawPage(
                geometry: geometry, paper: paper, contents: contents, grid: InkGrid(rect: rect, scale: scale), appearance: appearance, notes: notes,
                marks: plannerMarks, in: context
            )
            return Task.isCancelled ? nil : context.makeImage()
        }
        let stack = PageStack(layers, isApart: beside.opacity < 1)
        guard let image = await drawn(Contents.of(beside.below) + [Contents(layers: stack.beneath, ink: nil)], on: paper, appearance: appearance) else { return nil }
        var over: CGImage?
        if !beside.above.isEmpty {
            over = await drawn(Contents.of(beside.above), on: nil, appearance: appearance.page(paper))
            guard over != nil else { return nil }
        }
        var raised: [RaisedPicture] = []
        for group in stack.raised {
            if let drawn = await picture(of: group, within: rect, scale: scale, appearance: appearance.page(paper), notes: notes) { raised.append(drawn) }
        }
        let covered = PageRect(x: rect.minX, y: rect.minY, width: Double(width) / scale, height: Double(height) / scale)
        return CompositeDetail(image: image, raised: raised, view: PageView(rect: covered, scale: scale), over: over)
    }

    /// The scale a detail of `view` is drawn at: the view's own, unless its
    /// long edge would pass `maximumDetailLongEdgePixels`.
    package static func detailScale(for view: PageView) -> CGFloat {
        min(view.scale, maximumDetailLongEdgePixels / max(view.rect.width, view.rect.height))
    }

    /// A page's ink as rasters over `rect`: one for each stretch of it its
    /// raised layers lie between, nil for a stretch with none.
    struct InkPictures {
        let rect: CGRect
        let parts: [CGImage?]
    }

    /// Paper, layers, and the ink if there is any, into one bitmap of exactly
    /// `width` by `height` pixels, drawn at `scale`. A composite
    /// rounds the pixels up from its scale; a thumbnail picks its pixels
    /// first and derives the scale. `whole` refuses a page with an asset that
    /// did not draw, which a page leaving the app wants and the screen does
    /// not.
    private func compose(
        geometry: PageGeometry, paper: Paper?, contents: [Contents], scale: CGFloat, width: Int, height: Int, appearance: PageAppearance,
        whole: Bool = false, notes: Double = 0, marks: PlannerMarks = .none
    ) async -> CGImage? {
        guard width > 0, height > 0, let context = Self.page(width: width, height: height, scale: scale) else { return nil }
        let grid = InkGrid(rect: CGRect(x: 0, y: 0, width: geometry.width, height: geometry.height), scale: scale)
        let drewAll = await drawPage(geometry: geometry, paper: paper, contents: contents, grid: grid, appearance: appearance, notes: notes, marks: marks, in: context)
        guard drewAll || !whole else { return nil }
        return context.makeImage()
    }

    /// Room for a picture of a page, in the page's own space: from its top left
    /// corner, y down.
    private static func page(width: Int, height: Int, scale: CGFloat) -> CGContext? {
        let context = bitmap(width: width, height: height)
        context?.translateBy(x: 0, y: CGFloat(height))
        context?.scaleBy(x: scale, y: -scale)
        return context
    }

    /// The page and its ink as one bitmap, every ply that shows.
    func flatten(
        geometry: PageGeometry, paper: Paper?, layers: [Layer], ink: Ink, beside: Beside = .none, scale: CGFloat, width: Int, height: Int, appearance: PageAppearance,
        whole: Bool = false, marks: PlannerMarks = .none
    ) async -> CGImage? {
        await compose(
            geometry: geometry, paper: paper, contents: Contents.whole(layers, ink, beside), scale: scale, width: width, height: height, appearance: appearance,
            whole: whole, marks: marks
        )
    }

    /// One page into a context already in page space: the appearance's
    /// paper, its marks or its asset, every layer, and the ink if there is
    /// any, each in its place among them, a ply at a time. The one draw
    /// path, so a composite and a page leaving the canvas cannot disagree —
    /// a composite passes no ink because the live canvas draws it, and an
    /// export, a thumbnail, or a flatten passes it because nothing draws ink
    /// over it.
    ///
    /// False when the paper or a layer names an asset that did not draw. A
    /// composite shows what it can; an export refuses, because a worksheet
    /// handed in as ink on blank paper is worse than no export.
    ///
    /// `notes` is the opacity the assistant's notes are drawn at, and 0, the
    /// value every path but the screen's passes, leaves them out: a note is
    /// not the person's, so it stays on the device and off what leaves it.
    ///
    /// No paper is an export that leaves it out: nothing is drawn under the
    /// layers and the ink, not even white.
    @discardableResult
    private func drawPage(
        geometry: PageGeometry, paper: Paper?, contents: [Contents], grid: InkGrid, appearance notebook: PageAppearance, notes: Double = 0,
        marks: PlannerMarks = .none, in context: CGContext
    ) async -> Bool {
        let appearance = Self.appearance(notebook, on: paper)
        var drewAll = true
        if let paper {
            context.setFillColor(Self.cgColor(notebook.fill(paper.ground)))
            context.fill(CGRect(x: 0, y: 0, width: geometry.width, height: geometry.height))
            drewAll = await draw(paper, geometry: geometry, appearance: appearance, marks: marks, in: context)
        }
        if await !draw(contents, grid: grid, appearance: appearance, notes: notes, in: context) { drewAll = false }
        return drewAll
    }

    /// Plies over one another, one that is seen through drawn whole first and
    /// then thinned. A stretch of ink with none in it is no picture of nothing:
    /// a PDF would keep it as one.
    private func draw(_ contents: [Contents], grid: InkGrid, appearance: PageAppearance, notes: Double, in context: CGContext) async -> Bool {
        var drewAll = true
        for part in contents {
            if let picture = part.picture {
                context.saveGState()
                context.setAlpha(part.opacity)
                // On the pixels it was drawn on.
                context.interpolationQuality = .none
                Self.drawUpright(picture, in: CGRect(x: 0, y: 0, width: CGFloat(picture.width) / grid.scale, height: CGFloat(picture.height) / grid.scale), context: context)
                context.restoreGState()
                continue
            }
            var pictures: InkPictures?
            if let ink = part.ink {
                let near = Ink(strokes: ink.strokes.filter { $0.bounds.intersects(grid.rect) })
                if !near.isEmpty { pictures = await Self.rasterize(near, among: part.layers, in: grid.rect, scale: grid.scale, appearance: appearance) }
            }
            if part.opacity < 1 {
                context.saveGState()
                context.setAlpha(part.opacity)
                context.beginTransparencyLayer(in: grid.rect, auxiliaryInfo: nil)
            }
            if await !drawContents(layers: part.layers, ink: pictures, appearance: appearance, notes: notes, in: context) { drewAll = false }
            if part.opacity < 1 {
                context.endTransparencyLayer()
                context.restoreGState()
            }
        }
        return drewAll
    }

    /// Every layer and the ink's rasters, each in its place among them, over
    /// whatever is under them.
    @discardableResult
    func drawContents(layers: [Layer], ink: InkPictures?, appearance: PageAppearance, notes: Double, in context: CGContext) async -> Bool {
        var drewAll = true
        let stack = PageStack(layers)
        if await !drawLayers(stack.beneath, appearance: appearance, notes: notes, in: context) { drewAll = false }
        if let ink, let lowest = ink.parts[0] { Self.drawUpright(lowest, in: ink.rect, context: context) }
        for (n, group) in stack.raised.enumerated() {
            if await !drawLayers(group.layers, appearance: appearance, notes: notes, in: context) { drewAll = false }
            if let ink, let over = ink.parts[n + 1] { Self.drawUpright(over, in: ink.rect, context: context) }
        }
        return drewAll
    }

    /// A photo or a PDF page is never recoloured, so its page is light, and
    /// dark paper is a dark page.
    private static func appearance(_ notebook: PageAppearance, on paper: Paper?) -> PageAppearance {
        paper.map(notebook.page) ?? notebook
    }

    func drawLayers(_ layers: some Sequence<Layer>, appearance: PageAppearance, notes: Double, in context: CGContext) async -> Bool {
        var drewAll = true
        for layer in layers {
            if case .note(let note) = layer.payload {
                if notes > 0 { Self.drawNote(note, opacity: notes, appearance: appearance, in: context) }
                continue
            }
            if await !draw(layer, appearance: appearance, in: context) { drewAll = false }
        }
        return drewAll
    }

    static func cgColor(_ color: RGBA8) -> CGColor {
        CGColor(
            srgbRed: CGFloat(color.red) / 255, green: CGFloat(color.green) / 255,
            blue: CGFloat(color.blue) / 255, alpha: CGFloat(color.alpha) / 255
        )
    }

    /// A CGImage into `rect` of a y-down context: CGImage draws y-up, so it
    /// is flipped within the rect.
    static func drawUpright(_ image: CGImage, in rect: CGRect, context: CGContext) {
        context.saveGState()
        context.translateBy(x: 0, y: rect.minY + rect.maxY)
        context.scaleBy(x: 1, y: -1)
        context.draw(image, in: rect)
        context.restoreGState()
    }

    /// Also ImageImport's, so an imported image and a render share one
    /// pixel format.
    static func bitmap(width: Int, height: Int) -> CGContext? {
        CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    }

    // MARK: Thumbnails

    /// The long edge is exactly `thumbnailLongEdgePixels`; the short edge is
    /// the rounded proportion.
    package static func thumbnailPixels(for geometry: PageGeometry) -> (width: Int, height: Int) {
        let long = thumbnailLongEdgePixels
        if geometry.width >= geometry.height {
            return (long, max(1, Int((Double(long) * geometry.height / geometry.width).rounded())))
        }
        return (max(1, Int((Double(long) * geometry.width / geometry.height).rounded())), long)
    }

    package func cachedThumbnail(_ key: ThumbnailKey) -> CGImage? { thumbnails[key] }
    func keep(_ image: CGImage, for key: ThumbnailKey) { thumbnails.insert(image, for: key) }

    /// The page rendered small, the ink rasterized in the caller's task, so
    /// a cell that scrolls away cancels the work it asked for. A cancelled
    /// render caches nothing.
    package func thumbnail(_ key: ThumbnailKey, geometry: PageGeometry, paper: Paper, layers: [Layer], ink: Ink, beside: Beside = .none) async -> CGImage? {
        if let hit = thumbnails[key] { return hit }
        let (width, height) = Self.thumbnailPixels(for: geometry)
        let scale = CGFloat(max(width, height)) / max(geometry.width, geometry.height)
        if Task.isCancelled { return nil }
        guard let image = await flatten(
            geometry: geometry, paper: paper, layers: layers, ink: ink, beside: beside, scale: scale, width: width, height: height, appearance: key.appearance
        ) else { return nil }
        if Task.isCancelled { return nil }
        thumbnails.insert(image, for: key)
        return image
    }

    /// The ink is rasterized on the generic executor, off this actor and
    /// off the main one, in the caller's task: a thumbnail is droppable
    /// work, so it must inherit cancellation.
    nonisolated static func rasterize(_ ink: Ink, among layers: [Layer], in rect: CGRect, scale: CGFloat, appearance: PageAppearance) async -> InkPictures {
        let parts = ink.parted(at: PageStack(layers).raised.map(\.raised))
        return InkPictures(rect: rect, parts: parts.map { part in
            if part.isEmpty { return nil }
            return InkDrawing.rasterize(part, in: rect, scale: scale, appearance: appearance)
        })
    }

    /// The page's paper, and false when its asset did not draw. An asset
    /// fills the page rectangle exactly: the geometry was set from the
    /// asset's aspect when the paper was applied, so filling is not
    /// stretching. On a rotated page the paper is drawn as it lies upright,
    /// turned to where the page lies.
    private func draw(_ paper: Paper, geometry shown: PageGeometry, appearance: PageAppearance, marks: PlannerMarks = .none, in context: CGContext) async -> Bool {
        let geometry = shown.upright
        context.saveGState()
        defer { context.restoreGState() }
        if let rotation = shown.rotation {
            context.concatenate(rotation.transform(width: geometry.width, height: geometry.height).affine)
        }
        switch paper {
        case .drawn(let drawn):
            PaperRenderer.draw(drawn, geometry: geometry, appearance: appearance, marks: marks, in: context)
            guard let artwork = drawn.artwork else { return true }
            guard let art = await art(of: artwork) else { return false }
            art.draw(on: geometry, keepsColors: artwork.keepsColors, appearance: appearance, in: context)
        case .image(let ref):
            guard case .image(let image, _)? = await decodedAsset(ref) else { return false }
            Self.drawUpright(image, in: CGRect(x: 0, y: 0, width: geometry.width, height: geometry.height), context: context)
        case .pdf(let ref, let sourcePageIndex):
            guard case let (page, extent)? = await pdfPage(ref, index: sourcePageIndex) else { return false }
            context.saveGState()
            context.concatenate(CGAffineTransform(scaleX: geometry.width, y: geometry.height))
            PDFSource.draw(page, extent: extent, in: context)
            context.restoreGState()
        }
        return true
    }

    /// Height over width of an asset paper: an image's from the file's own
    /// pixel size, since its decode is capped and may have rounded; a PDF
    /// page's from its displayed extent. Drawn paper has no aspect of its own.
    package func aspect(of paper: Paper) async -> Double? {
        switch paper {
        case .drawn:
            return nil
        case .image(let ref):
            guard let data = try? await assets.readAsset(ref),
                  let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                  let width = properties[kCGImagePropertyPixelWidth] as? Int,
                  let height = properties[kCGImagePropertyPixelHeight] as? Int, width > 0
            else { return nil }
            return Double(height) / Double(width)
        case .pdf(let ref, let sourcePageIndex):
            guard case let (_, extent)? = await pdfPage(ref, index: sourcePageIndex), extent.width > 0 else { return nil }
            return extent.height / extent.width
        }
    }

    /// A page lying on a board: its paper, with its rules and what is printed
    /// on it, over the shadow it casts there.
    private func draw(_ leaf: PageLeaf, of layer: Layer, appearance: PageAppearance, in context: CGContext) async -> Bool {
        var toPage = layer.leafToPage
        let scale = layer.transform.unitExtents.width / leaf.width, paper = leaf.paper(on: appearance), ground = PageGround.color(paper.color)
        let outline = CGPath(
            roundedRect: CGRect(x: 0, y: 0, width: leaf.width, height: leaf.height),
            cornerWidth: LeafLook.radius, cornerHeight: LeafLook.radius, transform: &toPage
        )
        // Read before anything is drawn: the actor may take another call here,
        // and a context left clipped would clip that one's drawing too.
        let art: PaperArt?
        if let artwork = paper.artwork {
            art = await self.art(of: artwork)
            guard art != nil else { return false }
        } else {
            art = nil
        }
        context.saveGState()
        defer { context.restoreGState() }
        StickyDrawing.fill(outline, with: appearance.fill(ground), over: LeafLook.shadows, at: scale, in: context)
        context.saveGState()
        context.addPath(outline)
        context.clip()
        context.concatenate(toPage)
        PaperRenderer.draw(paper, geometry: leaf.geometry, appearance: appearance.page(ground), in: context)
        art?.draw(on: leaf.geometry, keepsColors: paper.artwork?.keepsColors ?? false, appearance: appearance.page(ground), in: context)
        context.restoreGState()
        context.addPath(outline)
        context.setStrokeColor(Self.cgColor(LeafLook.edge(on: appearance)))
        context.setLineWidth(scale)
        context.strokePath()
        return true
    }

    /// A template's artwork decoded, or nil when its asset did not decode.
    private func art(of artwork: TemplateArtwork) async -> PaperArt? {
        guard let index = artwork.sourcePageIndex else {
            guard case .image(let image, _)? = await decodedAsset(artwork.asset) else { return nil }
            return .image(image)
        }
        guard case .pdf(let source, _)? = await decodedAsset(artwork.asset),
              let extent = source.page(at: index).flatMap(PDFSource.displayExtent(of:))
        else { return nil }
        return .pdf(source, index: index, extent: extent)
    }

    /// A page of `template` with nothing on it, artwork and all, `width`
    /// pixels wide: what a picker shows. `appearance` is the notebook's. Nil
    /// when its artwork did not draw.
    package func picture(of template: PageTemplate, geometry: PageGeometry, appearance notebook: PageAppearance, reduced: PaperRenderer.Reduction = .none, width: Int) async -> CGImage? {
        let scale = CGFloat(width) / geometry.width
        guard width > 0, let context = Self.bitmap(width: width, height: max(1, Int((geometry.height * scale).rounded()))) else { return nil }
        context.translateBy(x: 0, y: CGFloat(context.height))
        context.scaleBy(x: scale, y: -scale)
        PaperRenderer.drawPage(template, geometry: geometry, appearance: notebook, reduced: reduced, in: context)
        if let artwork = template.artwork {
            guard let art = await art(of: artwork) else { return nil }
            art.draw(on: geometry, keepsColors: artwork.keepsColors, appearance: notebook.page(.color(template.color)), in: context)
        }
        return context.makeImage()
    }

    /// What is on a page, as the artwork of a template: its layers and its
    /// ink by day, on nothing, as one PDF page the way its paper lies
    /// upright. Text and a PDF stay vector and the ink is a picture, as in an
    /// export. What the paper itself shows goes in too, a photo, a PDF page
    /// or artwork it already had; a drawn paper's marks do not, since the
    /// template has them. The assistant's notes are left out. Nil when an
    /// asset did not draw.
    package func artwork(geometry: PageGeometry, paper: Paper, layers: [Layer], ink: Ink, beside: Beside = .none) async -> Data? {
        let upright = geometry.upright
        var box = CGRect(x: 0, y: 0, width: upright.width, height: upright.height)
        let page = CGRect(x: 0, y: 0, width: geometry.width, height: geometry.height)
        let scale = Self.cappedScale(for: geometry, requested: .greatestFiniteMagnitude)
        let output = NSMutableData()
        guard let consumer = CGDataConsumer(data: output), let context = CGContext(consumer: consumer, mediaBox: &box, nil) else { return nil }
        context.beginPage(mediaBox: &box)
        context.translateBy(x: 0, y: upright.height)
        context.scaleBy(x: 1, y: -1)
        var drewAll = true
        switch paper {
        case .drawn(let template):
            if let printed = template.artwork {
                if let art = await art(of: printed) {
                    art.draw(on: upright, keepsColors: true, appearance: .light, in: context)
                } else {
                    drewAll = false
                }
            }
        case .image, .pdf:
            drewAll = await draw(paper, geometry: upright, appearance: .light, in: context)
        }
        // The page as it is shown, turned back to how its paper lies.
        if let rotation = geometry.rotation {
            context.concatenate(rotation.transform(width: upright.width, height: upright.height).affine.inverted())
        }
        let whole = Contents.whole(layers, ink, beside)
        if await !drawPage(geometry: geometry, paper: nil, contents: whole, grid: InkGrid(rect: page, scale: scale), appearance: .light, in: context) { drewAll = false }
        context.endPage()
        context.closePDF()
        return drewAll ? output as Data : nil
    }

    /// One page of a PDF asset and its displayed extent, or nil when the
    /// asset did not decode or has no such page.
    private func pdfPage(_ ref: AssetRef, index: Int) async -> (CGPDFPage, SourceExtent)? {
        guard case .pdf(let source, _)? = await decodedAsset(ref),
              let page = source.page(at: index),
              let extent = PDFSource.displayExtent(of: page)
        else { return nil }
        return (page, extent)
    }

    /// A page's composite and its ink as one image at asset resolution: the
    /// long edge at `maximumLongEdgePixels`, which is what a flattened page
    /// becomes as paper. The page it renders is not changed.
    ///
    /// `type` is a UTI: `"public.heic"` for a flatten, which becomes an
    /// asset of the notebook, and `"public.png"` for a page exported as an
    /// image, which leaves the device lossless. One function, because the
    /// pixels are the same and only the encoder differs. A page with an
    /// asset that did not draw is nil, as an exported PDF page is. With no
    /// `paper` the picture is transparent where nothing was put on the page.
    ///
    /// A light page's, whatever appearance the page shows: a page leaving the
    /// app is drawn as it is kept (*A stroke is kept once and drawn two
    /// ways*). On its own paper, dark among them, for an export; a flatten
    /// passes `Paper.byDay`.
    ///
    /// `marks` are what an export of a planner's page shows from the iPad's
    /// calendars.
    package func flattened(
        geometry: PageGeometry, paper: Paper?, layers: [Layer], ink: Ink, beside: Beside = .none, marks: PlannerMarks = .none, as type: CFString
    ) async -> Data? {
        let scale = Self.cappedScale(for: geometry, requested: .greatestFiniteMagnitude)
        let width = Int((geometry.width * scale).rounded(.up)), height = Int((geometry.height * scale).rounded(.up))
        guard let image = await flatten(
            geometry: geometry, paper: paper, layers: layers, ink: ink, beside: beside, scale: scale, width: width, height: height, appearance: .light, whole: true,
            marks: marks
        ) else { return nil }
        return Self.encode(image, as: type)
    }

    /// The page and its ink as a PNG of exactly `width` by `height` pixels,
    /// for a question about it: the one draw path, at the size the
    /// assistant's provider reads, so a pixel it names is a pixel drawn here.
    /// The caller keeps the aspect; the scale is the width's. A page with an
    /// asset that did not draw still draws, as a composite does: the picture
    /// stays on the device until the person sends it, and they see what
    /// they send. It is drawn by day, as an export is, so the colours the
    /// model reads are the colours the notebook keeps (`Docs/Contract.md`,
    /// *A stroke is kept once and drawn two ways*).
    ///
    /// `region` draws part of the page instead, its top left corner at the
    /// picture's, at the scale `width` gives the region's width: a question
    /// about a lasso selection.
    package func snapshot(
        geometry: PageGeometry, paper: Paper, layers: [Layer], ink: Ink, beside: Beside = .none, region: PageRect? = nil, width: Int, height: Int
    ) async -> Data? {
        TNPrecondition.require(width > 0 && height > 0, "a snapshot has pixels: \(width) x \(height)")
        let paper = paper.byDay
        guard let region else {
            let scale = CGFloat(width) / geometry.width
            guard let image = await flatten(
                geometry: geometry, paper: paper, layers: layers, ink: ink, beside: beside, scale: scale, width: width, height: height, appearance: .light
            ) else { return nil }
            return Self.encode(image, as: "public.png" as CFString)
        }
        TNPrecondition.require(region.isValid, "a snapshot's region has an area: \(region)")
        let scale = CGFloat(width) / region.width
        // Only the region's ink is rasterized.
        let regionRect = CGRect(x: region.x, y: region.y, width: region.width, height: region.height)
        guard let context = Self.bitmap(width: width, height: height) else { return nil }
        // Page space, moved so the region's corner is the picture's.
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: scale, y: -scale)
        context.translateBy(x: -region.x, y: -region.y)
        await drawPage(
            geometry: geometry, paper: paper, contents: Contents.whole(layers, ink, beside), grid: InkGrid(rect: regionRect, scale: scale), appearance: .light, in: context
        )
        guard let image = context.makeImage() else { return nil }
        return Self.encode(image, as: "public.png" as CFString)
    }

    /// Pixels a point a page is drawn at for its words to be read off it:
    /// enough for small handwriting, on a page whose long edge stays under
    /// `maximumReadingLongEdgePixels`.
    static let readingScale: CGFloat = 3
    static let maximumReadingLongEdgePixels: CGFloat = 2400

    /// The page as one image for its words to be read off, by day. Nil when
    /// an asset it names did not draw: the words of half a page would be
    /// kept as the words of the page.
    package func reading(geometry: PageGeometry, paper: Paper, layers: [Layer], ink: Ink) async -> CGImage? {
        let scale = min(Self.readingScale, Self.maximumReadingLongEdgePixels / max(geometry.width, geometry.height))
        let width = Int((geometry.width * scale).rounded(.up)), height = Int((geometry.height * scale).rounded(.up))
        return await flatten(geometry: geometry, paper: paper, layers: layers, ink: ink, scale: scale, width: width, height: height, appearance: .light, whole: true)
    }

    /// Strokes alone, as a PNG for another app: by day, on nothing, at two
    /// pixels a point, the long edge at most `maximumLongEdgePixels`. What a
    /// copy of a lasso selection carries beside the strokes themselves. On
    /// the caller's thread: a copy is one tap, and the picture must be on
    /// the pasteboard before the menu closes.
    package nonisolated static func picture(of ink: Ink) -> Data? {
        let bounds = ink.bounds
        guard !bounds.isNull, !bounds.isEmpty else { return nil }
        let rect = bounds.insetBy(dx: -1, dy: -1)
        let scale = min(2, maximumLongEdgePixels / max(rect.width, rect.height))
        guard let image = InkDrawing.rasterize(ink, in: rect, scale: scale, appearance: .light) else { return nil }
        return encode(image, as: "public.png" as CFString)
    }

    /// A sticky note or a table and what is written on it, as a PNG for another
    /// app: by day, on nothing, as `picture(of:)` draws strokes alone.
    package nonisolated static func picture(of layer: Layer, with ink: Ink) -> Data? {
        layer.holdsInk ? picture(of: [layer], with: ink) : nil
    }

    /// Shapes and the arrows between them, with what is written over them.
    /// Nil when there is anything else among them, which has a file to read.
    package nonisolated static func picture(ofShapes layers: [Layer], with ink: Ink) -> Data? {
        layers.allSatisfy { $0.shape != nil || $0.arrow != nil } ? picture(of: layers, with: ink) : nil
    }

    private nonisolated static func picture(of layers: [Layer], with ink: Ink) -> Data? {
        let rect = layers.reduce(ink.bounds.isNull ? CGRect.null : ink.bounds) { $0.union(reach(of: $1)) }
        guard !rect.isNull else { return nil }
        let scale = min(2, maximumLongEdgePixels / max(rect.width, rect.height))
        let width = Int((rect.width * scale).rounded(.up)), height = Int((rect.height * scale).rounded(.up))
        guard let context = bitmap(width: width, height: height) else { return nil }
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: scale, y: -scale)
        context.translateBy(x: -rect.minX, y: -rect.minY)
        for layer in layers {
            if let note = layer.sticky {
                StickyDrawing.draw(layer, note, appearance: .light, in: context)
            } else if layer.table != nil {
                TableDrawing.draw(layer, appearance: .light, in: context)
            } else {
                ShapeDrawing.draw(layer, appearance: .light, in: context)
            }
        }
        if !ink.isEmpty { InkDrawing.draw(ink, appearance: .light, in: context) }
        return context.makeImage().flatMap { encode($0, as: "public.png" as CFString) }
    }

    private static let heicQuality = 0.9

    /// The quality key is set for every type and read only by the lossy
    /// ones: PNG ignores it, HEIC uses it. Also ImageImport's encoder.
    static func encode(_ image: CGImage, as type: CFString) -> Data? {
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, type, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: heicQuality] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return output as Data
    }

    // MARK: Export

    /// One PDF of `pageCount` pages, each asked for in turn and drawn by the
    /// code a composite is drawn by: paper, text, and an imported PDF page
    /// are vector, the ink is a raster at the flatten scale. By day, on
    /// white paper, as a flatten is; a page given with no paper has none.
    /// Pages are indexed from zero, as every index here is. `records` are
    /// the same pages as the notebook has them, for the document's links to
    /// go to one another (`PDFExportLinks`); with none it has no links.
    ///
    /// The document and its data are locals, so there is no export state on
    /// this actor: it is reentrant at every `await page(n)`, and composites
    /// for the live canvas are served between pages. A page the source
    /// cannot give, a page with an asset that did not draw, or a
    /// cancellation between pages, returns nil — an export with a hole in it
    /// is worse than no export.
    ///
    /// Measured: one US Letter page carrying 300 strokes is 161 KB, so two
    /// hundred such pages are about 32 MB in one `Data` — inside an iPad's
    /// foreground budget, which is why the document is built in memory and
    /// no file is written. The ink raster is 2164 by 2800 pixels while the
    /// page is drawn, 24 MB, and is dropped with the page; the PDF's image
    /// stream is Flate-compressed and a handwriting page is almost entirely
    /// transparent. `RendererExportTests.aPageCostsWhatTheDocCommentSays`
    /// holds the number.
    package func pdf(
        pageCount: Int,
        records: [PageRecord] = [],
        marks: PlannerMarks = .none,
        page: @MainActor (Int) async -> (geometry: PageGeometry, paper: Paper?, layers: [Layer], ink: Ink, beside: Beside)?
    ) async -> Data? {
        guard pageCount > 0 else { return nil }
        TNPrecondition.require(records.isEmpty || records.count == pageCount, "\(records.count) records for a document of \(pageCount) pages")
        let links = PDFExportLinks(records, assets: assets)
        let output = NSMutableData()
        guard let consumer = CGDataConsumer(data: output) else { return nil }
        // The document's own box; each page names its own below, so this one
        // only has to be valid.
        var documentBox = CGRect(x: 0, y: 0, width: PageGeometry.letter.width, height: PageGeometry.letter.height)
        guard let context = CGContext(consumer: consumer, mediaBox: &documentBox, nil) else { return nil }
        for index in 0..<pageCount {
            if Task.isCancelled { return nil }
            guard let source = await page(index) else { return nil }
            let geometry = source.geometry
            var box = CGRect(x: 0, y: 0, width: geometry.width, height: geometry.height)
            let scale = Self.cappedScale(for: geometry, requested: .greatestFiniteMagnitude)
            context.beginPage(mediaBox: &box)
            // Page space: origin top-left, y down, in points.
            context.translateBy(x: 0, y: geometry.height)
            context.scaleBy(x: 1, y: -1)
            let drewAll = await drawPage(
                geometry: geometry, paper: source.paper, contents: Contents.whole(source.layers, source.ink, source.beside), grid: InkGrid(rect: box, scale: scale),
                appearance: .light, marks: marks, in: context
            )
            if let links {
                let own = await links.links(geometry, paper: source.paper, layers: source.beside.layers(around: source.layers))
                PDFExportLinks.mark(own, geometry, page: index, in: context)
            }
            context.endPage()
            guard drewAll else { return nil }
        }
        if Task.isCancelled { return nil }
        context.closePDF()
        return output as Data
    }

    /// One layer, and false when it names an asset that did not draw. An
    /// image and a PDF are drawn as they are on either paper; a link and
    /// a text box take the appearance's colours.
    private func draw(_ layer: Layer, appearance: PageAppearance, in context: CGContext) async -> Bool {
        let t = layer.transform
        let affine = CGAffineTransform(a: t.a, b: t.b, c: t.c, d: t.d, tx: t.tx, ty: t.ty)
        switch layer.payload {
        case .image(let image):
            guard case .image(let cgImage, _)? = await decodedAsset(image.asset, crop: image.crop, of: image.naturalSize) else { return false }
            context.saveGState()
            context.concatenate(affine)
            Self.drawUpright(cgImage, in: CGRect(x: 0, y: 0, width: 1, height: 1), context: context)
            context.restoreGState()
        case .pdf(let pdf):
            guard case .pdf(let source, _)? = await decodedAsset(pdf.asset), let page = source.page(at: pdf.sourcePageIndex) else { return false }
            guard PDFSource.displayExtent(of: page) == pdf.sourceExtent else {
                TNLog.event(.format, "pdf layer \(layer.id) extent disagrees with the asset; not drawn")
                return false
            }
            context.saveGState()
            context.concatenate(affine)
            PDFSource.draw(page, extent: pdf.sourceExtent, in: context)
            context.restoreGState()
        case .link(let link):
            Self.drawLink(link, appearance: appearance, in: context)
        case .text(let text):
            TextTypesetting.draw(text, appearance: appearance, in: context)
        case .tape(let tape):
            Self.drawTape(tape, placed: layer.placement, appearance: appearance, in: context)
        case .sticky(let note):
            StickyDrawing.draw(layer, note, appearance: appearance, in: context)
        case .leaf(let leaf):
            return await draw(leaf, of: layer, appearance: appearance, in: context)
        case .shape, .arrow:
            ShapeDrawing.draw(layer, appearance: appearance, in: context)
        case .table:
            TableDrawing.draw(layer, appearance: appearance, in: context)
        case .note:
            TNPrecondition.fail("a note reached the layer draw; drawPage draws notes at the opacity it was given")
        }
        return true
    }

    /// A strip in its own color on either paper, as a highlighter is; lifted,
    /// a wash of it over what it hid, and a dashed line round that.
    private static func drawTape(_ tape: TapeLayer, placed placement: PageSpaceTransform, appearance: PageAppearance, in context: CGContext) {
        let outline = TapeLook.outline(of: placement), color = cgColor(tape.color)
        context.saveGState()
        context.addPath(outline)
        if tape.isLifted {
            context.setFillColor(color.copy(alpha: TapeLook.wash)!)
            context.fillPath()
            context.addPath(outline)
            context.setStrokeColor(cgColor(TapeLook.edge(tape.color, on: appearance)))
            context.setLineWidth(TapeLook.edgeWidth)
            context.setLineDash(phase: 0, lengths: TapeLook.dashes)
            context.strokePath()
        } else {
            context.setFillColor(color)
            context.fillPath()
        }
        context.restoreGState()
    }

    /// The label in the note's violet beside its anchor, and a line under the
    /// anchor, both at `opacity` and in the page's appearance.
    private static func drawNote(_ note: NoteLayer, opacity: Double, appearance: PageAppearance, in context: CGContext) {
        context.saveGState()
        context.setAlpha(opacity)
        context.beginTransparencyLayer(auxiliaryInfo: nil)
        // On a dark page the violet's night twin, as the label's text is.
        let color = appearance.draws(NoteLayer.color)
        context.setStrokeColor(CGColor(
            srgbRed: CGFloat(color.red) / 255, green: CGFloat(color.green) / 255, blue: CGFloat(color.blue) / 255, alpha: 1
        ))
        context.setLineWidth(noteUnderline)
        context.setLineCap(.round)
        let underline = note.anchor.y + note.anchor.height + noteUnderline
        context.move(to: CGPoint(x: note.anchor.x, y: underline))
        context.addLine(to: CGPoint(x: note.anchor.x + note.anchor.width, y: underline))
        context.strokePath()
        TextTypesetting.draw(TextLayer(rect: note.rect, runs: note.runs, alignment: .leading), appearance: appearance, in: context)
        context.endTransparencyLayer()
        context.restoreGState()
    }

    /// The width of the line under a note's anchor, in points.
    private static let noteUnderline: CGFloat = 1.5

    /// A chain and where the link goes, over a wash that what is under it is
    /// read through.
    private static func drawLink(_ link: LinkLayer, appearance: PageAppearance, in context: CGContext) {
        let shown = link.shown, rect = CGRect(x: shown.x, y: shown.y, width: shown.width, height: shown.height), height = shown.height
        let color = cgColor(appearance.draws(TextStyle.linkBlue)), scale = height / LinkLook.height
        context.saveGState()
        context.addPath(CGPath(roundedRect: rect, cornerWidth: min(rect.width, height) / 2, cornerHeight: height / 2, transform: nil))
        context.setFillColor(color.copy(alpha: LinkLook.wash)!)
        context.fillPath()
        let mark = height * LinkLook.mark
        context.addPath(LinkLook.chain(at: CGPoint(x: rect.minX + height * LinkLook.lead, y: rect.midY - mark / 2), size: mark))
        context.setStrokeColor(color)
        context.setLineWidth(mark / 11)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        context.strokePath()

        if let line = linkWords(link, appearance: appearance) {
            // CoreText draws y-up; flip about the baseline, which centers the
            // height of a capital.
            let baseline = rect.midY + CTFontGetCapHeight(TextTypesetting.resolve(LinkLook.style)) * scale / 2
            context.translateBy(x: rect.minX + height * (LinkLook.lead + LinkLook.mark + LinkLook.gap), y: baseline)
            context.scaleBy(x: scale, y: -scale)
            context.textPosition = .zero
            CTLineDraw(line, context)
        }
        context.restoreGState()
    }

    /// The words of a link's label at the label's own size, cut with an
    /// ellipsis only where half the page has no room for them.
    static func linkWords(_ link: LinkLayer, appearance: PageAppearance) -> CTLine? {
        let attributes = TextTypesetting.attributes(for: LinkLook.style, alignment: .leading, appearance: appearance)
        let whole = CTLineCreateWithAttributedString(NSAttributedString(string: link.label.words, attributes: attributes))
        let shown = link.shown, around = LinkLook.lead + LinkLook.mark + LinkLook.gap + LinkLook.trail
        // A hair over, so a label as wide as its words is not cut.
        let room = (shown.width / shown.height - around) * LinkLook.height + 0.1
        // One with room is never handed to be cut: a name narrower than the
        // ellipsis comes back as no line at all.
        if CTLineGetTypographicBounds(whole, nil, nil, nil) <= room { return whole }
        guard room > 0 else { return nil }
        return CTLineCreateTruncatedLine(whole, room, .end, CTLineCreateWithAttributedString(NSAttributedString(string: "\u{2026}", attributes: attributes)))
    }

    /// `ref` decoded, and for a cropped photo, whose whole size is `size`,
    /// only the part in sight, turned as it is seen.
    private func decodedAsset(_ ref: AssetRef, crop: ImageCrop? = nil, of size: PixelSize? = nil) async -> DecodedAsset? {
        let part = AssetPart(asset: ref, crop: crop)
        if let cached = decoded[part] { return cached }
        if let running = reading[part] { return await running.value }
        let read = Task { [assets] in await Self.decode(ref, crop: crop, of: size, from: assets) }
        reading[part] = read
        let asset = await read.value
        reading[part] = nil
        if let asset { decoded.insert(asset, for: part) }
        return asset
    }

    /// A whole photo, cropped or not, as large as any render draws it.
    package func photo(_ ref: AssetRef) async -> CGImage? {
        guard case .image(let image, _)? = await decodedAsset(ref) else { return nil }
        return image
    }

    /// An image at no more than `maximumLongEdgePixels` on its long edge,
    /// the most any render draws, so a decoded photo costs at most about
    /// 31 MB and fits the cache. A cropped one is read large enough for the
    /// part in sight to be as sharp, but never at more than twice that edge,
    /// and only the part is kept.
    private static func decode(_ ref: AssetRef, crop: ImageCrop?, of size: PixelSize?, from assets: any AssetReading) async -> DecodedAsset? {
        let data: Data
        do { data = try await assets.readAsset(ref) } catch { return nil }
        switch ref.format {
        case .heic:
            var edge = maximumLongEdgePixels
            if let crop, let size {
                edge *= min(2, CGFloat(max(size.width, size.height)) / CGFloat(max(crop.width, crop.height)))
            }
            let options = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: edge,
            ] as CFDictionary
            guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let whole = CGImageSourceCreateThumbnailAtIndex(source, 0, options)
            else { return nil }
            guard let crop, let size else { return .image(whole, bytes: whole.bytesPerRow * whole.height) }
            guard let image = whole.cut(to: crop, of: size, mostPixels: maximumLongEdgePixels) else { return nil }
            return .image(image, bytes: image.bytesPerRow * image.height)
        case .pdf:
            guard let source = PDFSource(data: data) else { return nil }
            return .pdf(source, bytes: data.count)
        case .m4a:
            return nil
        }
    }
}
