import CoreGraphics
import Foundation
import TNCore
import TNModel

/// Pictures of part of a board: its cover in the library, its cell in the
/// boards' sidebar, and what a question about it carries. The whole of one is
/// never drawn.
extension Renderer {
    /// How far round what is on a board a picture of all of it goes.
    static let surrounding: CGFloat = 24

    /// The part of a board that has something on it, and a little round that;
    /// nil for a board with nothing. The assistant's notes are not of it.
    package static func occupied(_ layers: [Layer], _ ink: Ink) -> PageRect? {
        let all = layers.reduce(ink.bounds) { $1.isNote ? $0 : $0.union(reach(of: $1)) }
        guard !all.isNull else { return nil }
        let part = all.insetBy(dx: -surrounding, dy: -surrounding).integral.intersection(PageGeometry.board.rect)
        return part.isNull || part.isEmpty ? nil : PageRect(x: part.minX, y: part.minY, width: part.width, height: part.height)
    }

    /// `region` of a board as a PNG, on its ground and by day, for a question
    /// about it: `snapshot`, of what has no edges.
    package func boardSnapshot(of region: PageRect, ground: BoardGround, layers: [Layer], ink: Ink, width: Int, height: Int) async -> Data? {
        TNPrecondition.require(region.isValid && width > 0 && height > 0, "a snapshot has an area: \(region), \(width) x \(height)")
        guard let image = await picture(
            of: CGRect(x: region.x, y: region.y, width: region.width, height: region.height), ground: ground, layers: layers, ink: ink,
            width: width, height: height, appearance: .light
        ) else { return nil }
        return Self.encode(image, as: "public.png" as CFString)
    }

    /// A board's picture is as tall as this for each point of width, the
    /// shape of the covers it sits among.
    package static let boardAspect: Double = 4.0 / 3

    /// What a cover shows of a board: what was in the middle of the screen,
    /// as wide as a portrait iPad shows.
    package static func cover(at camera: BoardCamera) -> CGRect {
        let width = 834 / camera.zoom, height = width * boardAspect
        return CGRect(x: camera.centre.x - width / 2, y: camera.centre.y - height / 2, width: width, height: height)
    }

    /// A board's cover, small. Kept by `key`, whose version names the camera
    /// as well as the ink (`boardVersion(_:_:)`).
    package func boardThumbnail(_ key: ThumbnailKey, at camera: BoardCamera, ground: BoardGround, layers: [Layer], ink: Ink) async -> CGImage? {
        if let hit = cachedThumbnail(key) { return hit }
        let part = Self.cover(at: camera)
        let height = Self.thumbnailLongEdgePixels, width = Int((Double(height) / Self.boardAspect).rounded())
        guard let image = await picture(
            of: part, ground: ground, layers: layers, ink: ink, width: width, height: height, appearance: key.appearance
        ), !Task.isCancelled else { return nil }
        keep(image, for: key)
        return image
    }

    /// One version for a picture of `content` seen from `camera`.
    package static func boardVersion(_ content: UInt64, _ camera: BoardCamera) -> UInt64 {
        var hasher = Hasher()
        hasher.combine(content)
        hasher.combine(camera.centre.x)
        hasher.combine(camera.centre.y)
        hasher.combine(camera.zoom)
        return UInt64(bitPattern: Int64(hasher.finalize()))
    }

    /// What a canvas shows of a page beneath its ink: the page's composite,
    /// or a board's layers.
    package func screenPicture(
        of record: PageRecord, layers: [Layer], beside: Beside = .none, scale: CGFloat, appearance: PageAppearance, notes: Double
    ) async -> Composite? {
        guard record.geometry.isBoard else {
            return await composite(
                geometry: record.geometry, paper: record.paper, layers: layers, beside: beside, scale: scale, appearance: appearance, notes: notes
            )
        }
        return await boardComposite(layers: layers, appearance: appearance, notes: notes)
    }

    /// A board's layers, a picture each, in the order they are drawn in, and
    /// nothing for the board itself: its canvas draws the ground.
    package func boardComposite(layers: [Layer], appearance: PageAppearance, notes: Double) async -> Composite? {
        boardLayers = boardLayers.filter { $0.value.image != nil }
        let thinning = Self.thinning(of: layers)
        func held(_ layer: Layer) -> RaisedPicture? {
            guard let held = boardLayers[layer.id], held.layer == layer, held.appearance == appearance, held.notes == notes, held.thinning == thinning,
                  let image = held.image else { return nil }
            return RaisedPicture(raised: layer.raised ?? RaisedPicture.beneath, image: image, rect: held.rect, layer: layer.id, isThinned: thinning < 1)
        }
        var pictures: [RaisedPicture] = []
        let stack = PageStack(layers), leafScale = Self.leafScale(of: layers)
        for layer in stack.beneath + stack.raised.flatMap(\.layers) {
            if layer.leaf != nil {
                guard let picture = await picture(ofLeaf: layer, scale: leafScale, appearance: appearance) else { return nil }
                pictures.append(picture)
                continue
            }
            if let picture = held(layer) {
                pictures.append(picture)
                continue
            }
            let reach = Self.reach(of: layer)
            guard let drawn = await picture(of: [layer], within: reach, scale: Self.boardScale(of: layer, reach: reach) * thinning, appearance: appearance, notes: notes),
                  !Task.isCancelled else { return nil }
            // Another call may have drawn it meanwhile: the canvas keeps a
            // texture for as long as the picture is the same one.
            if let picture = held(layer) {
                pictures.append(picture)
                continue
            }
            boardLayers[layer.id] = BoardLayer(layer: layer, appearance: appearance, notes: notes, thinning: thinning, image: drawn.image, rect: drawn.rect)
            pictures.append(RaisedPicture(raised: layer.raised ?? RaisedPicture.beneath, image: drawn.image, rect: drawn.rect, layer: layer.id, isThinned: thinning < 1))
        }
        guard let nothing = Self.bitmap(width: 1, height: 1)?.makeImage() else { return nil }
        return Composite(image: nothing, raised: pictures)
    }

    /// The picture of a page lying on a board. Pages of one paper and one size,
    /// which is most of a notebook's, share one: it is the same paper wherever
    /// it lies.
    private func picture(ofLeaf layer: Layer, scale: CGFloat, appearance: PageAppearance) async -> RaisedPicture? {
        guard let leaf = layer.leaf else { return nil }
        let place = layer.transform, key = LeafKey(leaf: leaf, sides: [place.a, place.b, place.c, place.d], appearance: appearance, scale: scale)
        func shared() -> RaisedPicture? {
            guard let sheet = boardLeaves[key], let image = sheet.image else { return nil }
            let rect = sheet.rect
            return RaisedPicture(
                raised: layer.raised ?? RaisedPicture.beneath, image: image,
                rect: PageRect(x: rect.x + place.tx, y: rect.y + place.ty, width: rect.width, height: rect.height), layer: layer.id, isThinned: true
            )
        }
        boardLeaves = boardLeaves.filter { $0.value.image != nil }
        if let picture = shared() { return picture }
        let alone = layer.withTransform(PageSpaceTransform(a: place.a, b: place.b, c: place.c, d: place.d, tx: 0, ty: 0)), reach = Self.reach(of: alone)
        let capped = min(scale, Self.maximumLongEdgePixels / max(reach.width, reach.height))
        guard let drawn = await picture(of: [alone], within: reach, scale: capped, appearance: appearance, notes: 0), !Task.isCancelled else { return nil }
        // Another call may have drawn it meanwhile.
        if let picture = shared() { return picture }
        boardLeaves[key] = LeafPicture(image: drawn.image, rect: drawn.rect)
        return withExtendedLifetime(drawn.image) { shared() }
    }

    /// The most pixels the pages on one board are drawn with between them,
    /// 160 MB of them: a notebook that is a PDF has a picture for every page.
    static let leafPixels = 40.0 * 1_024 * 1_024

    /// Pixels a point the pages of a board are drawn at, by quarters, so a page
    /// more or less seldom draws the rest again. Where the screen has more,
    /// what is on it is drawn again at the screen's (`boardDetail`).
    static func leafScale(of layers: [Layer]) -> CGFloat {
        var areas: [LeafKey: Double] = [:]
        for layer in layers {
            guard let leaf = layer.leaf else { continue }
            let place = layer.transform
            areas[LeafKey(leaf: leaf, sides: [place.a, place.b, place.c, place.d], appearance: .light, scale: 1)] = abs(place.determinant)
        }
        let area = areas.values.reduce(0, +)
        guard area > 0 else { return 3 }
        return min(max(((leafPixels / area).squareRoot() * 4).rounded(.down) / 4, 0.25), 3)
    }

    /// The most pixels all else on a board is drawn with between them, 160 MB
    /// of them and as much again on the GPU. Each picture has its own at most,
    /// but a lecture's seventy slides, each as large as the screen, had over a
    /// gigabyte, and iPadOS closed the app (the maintainer's recording of
    /// 2026-12-24).
    static let layerPixels = 40.0 * 1_024 * 1_024

    /// What the pixels a point of everything on a board but its pages are cut
    /// to, to stay within `layerPixels`: 1 for none. By steps, so a picture
    /// more or less seldom draws the rest again. Zoomed in past them, what is
    /// on the screen is drawn again at the screen's (`boardDetail`).
    static func thinning(of layers: [Layer]) -> CGFloat {
        let wanted = layers.reduce(0.0) { sum, layer in
            guard layer.leaf == nil else { return sum }
            let reach = reach(of: layer), scale = boardScale(of: layer, reach: reach)
            return sum + reach.width * reach.height * scale * scale
        }
        guard wanted > layerPixels else { return 1 }
        return pow(2, (log2((layerPixels / wanted).squareRoot()) * 2).rounded(.down) / 2)
    }

    /// What `rect` shows of a board's pages, and of all else on it that is
    /// drawn with fewer pixels than it could show, at `scale`: what the canvas
    /// draws over their pictures while it is zoomed in past them.
    func boardDetail(layers: [Layer], over rect: CGRect, at scale: CGFloat, appearance: PageAppearance, notes: Double = 1) async -> CompositeDetail? {
        guard let nothing = Self.bitmap(width: 1, height: 1)?.makeImage() else { return nil }
        var raised: [RaisedPicture] = []
        let isThinned = Self.thinning(of: layers) < 1
        for layer in layers.stacked where layer.leaf != nil || isThinned {
            guard let drawn = await picture(of: [layer], within: rect, scale: min(scale, Self.ownScale(of: layer) ?? scale), appearance: appearance, notes: notes) else { continue }
            guard !Task.isCancelled else { return nil }
            raised.append(RaisedPicture(raised: layer.raised ?? RaisedPicture.beneath, image: drawn.image, rect: drawn.rect, layer: layer.id))
        }
        return CompositeDetail(image: nothing, raised: raised, view: PageView(rect: PageRect(rect), scale: scale))
    }

    /// What a drag of `selected` moves on a board: each layer's own picture.
    package func movingOnBoard(_ selected: Set<LayerID>, without following: Set<LayerID> = [], layers: [Layer], appearance: PageAppearance, notes: Double) async -> [MovingLayers]? {
        guard let pictures = await boardComposite(layers: layers, appearance: appearance, notes: notes)?.raised else { return nil }
        // One note by itself may have a side pulled.
        if selected.count == 1, let picture = pictures.first(where: { $0.layer.map(selected.contains) ?? false }),
           let layer = layers.first(where: { $0.id == picture.layer }),
           let (image, rest, paper) = await self.picture(ofPaper: layer, scale: Self.boardScale(of: layer, reach: Self.reach(of: layer)), appearance: appearance) {
            return [MovingLayers(image: image, rest: rest, below: nil, above: nil, raised: picture.raised, layer: picture.layer, paper: paper)]
        }
        return pictures.compactMap { picture in
            guard let layer = picture.layer else { return nil }
            if following.contains(layer), let (nothing, rest, _) = Self.nothing {
                return MovingLayers(image: nothing, rest: rest, below: nil, above: nil, raised: picture.raised, layer: layer)
            }
            guard selected.contains(layer) else { return nil }
            return MovingLayers(image: picture.image, rest: .unitSquare(to: picture.rect), below: nil, above: nil, raised: picture.raised, layer: layer)
        }
    }

    /// Pixels a point: a photo's own, and no more for anything than stay
    /// sharp at half again its size on the glass, or than fit the pixel cap.
    private static func boardScale(of layer: Layer, reach: CGRect) -> CGFloat {
        min(3, ownScale(of: layer) ?? 3, maximumLongEdgePixels / max(reach.width, reach.height))
    }

    /// The pixels a point a photo has itself, and nil for all that is drawn as
    /// sharp as it is asked for.
    private static func ownScale(of layer: Layer) -> CGFloat? {
        guard case .image(let image) = layer.payload else { return nil }
        let placed = hypot(layer.placement.a, layer.placement.b)
        return placed > 0 ? CGFloat(image.shown.shownSize.width) / placed : nil
    }

    /// `part` of a board as one image for its words to be read off, by day
    /// and on nothing: its pictures or its writing. Writing is drawn at the
    /// size a page's is, whatever size it is on the board; a board can be
    /// looked at from anywhere, and so written on at any size.
    func reading(part: CGRect, layers: [Layer], ink: Ink) async -> CGImage? {
        let heights = ink.strokes.map(\.bounds.height).filter { $0 > 0 }.sorted()
        let scale = min(
            heights.isEmpty ? Self.readingScale : 30 / heights[heights.count / 2],
            Self.maximumReadingLongEdgePixels / max(part.width, part.height)
        )
        return await picture(
            of: part, ground: .blank, layers: layers, ink: ink,
            width: max(1, Int((part.width * scale).rounded(.up))), height: max(1, Int((part.height * scale).rounded(.up))), appearance: .light
        )
    }

    /// A saved element on nothing, `side` pixels along its longer side.
    package func picture(of drawing: ElementDrawing, side: Int, appearance: PageAppearance) async -> CGImage? {
        let part = drawing.layers.reduce(drawing.ink.bounds.insetBy(dx: -1, dy: -1)) { $0.union(Self.reach(of: $1)) }
        guard !part.isNull, part.width > 0, part.height > 0 else { return nil }
        let scale = CGFloat(side) / max(part.width, part.height)
        return await picture(
            of: part, ground: nil, layers: drawing.layers, ink: drawing.ink,
            width: max(1, Int((part.width * scale).rounded())), height: max(1, Int((part.height * scale).rounded())), appearance: appearance
        )
    }

    /// One side of a flashcard on nothing, `scale` pixels a point but no more
    /// than a page's picture has, and the part of its points it shows.
    package func picture(of drawing: ElementDrawing, scale: CGFloat, appearance: PageAppearance) async -> (image: CGImage, part: CGRect)? {
        let part = drawing.layers.reduce(drawing.ink.bounds.insetBy(dx: -1, dy: -1)) { $0.union(Self.reach(of: $1)) }
        guard !part.isNull, part.width > 0, part.height > 0 else { return nil }
        let scale = min(scale, Self.maximumLongEdgePixels / max(part.width, part.height))
        let image = await picture(
            of: part, ground: nil, layers: drawing.layers, ink: drawing.ink,
            width: max(1, Int((part.width * scale).rounded(.up))), height: max(1, Int((part.height * scale).rounded(.up))), appearance: appearance
        )
        return image.map { ($0, part) }
    }

    /// `part` of a board in `width` by `height` pixels: its ground, then its
    /// layers and its ink, each in its place among them. With no ground they
    /// are on nothing.
    func picture(of part: CGRect, ground: BoardGround?, layers: [Layer], ink: Ink, width: Int, height: Int, appearance: PageAppearance) async -> CGImage? {
        let scale = CGFloat(width) / part.width
        let near = Ink(strokes: ink.strokes.filter { $0.bounds.intersects(part) })
        let pictures = await Self.rasterize(near, among: layers, in: part, scale: scale, appearance: appearance)
        guard !Task.isCancelled, let context = Self.bitmap(width: width, height: height) else { return nil }
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: scale, y: -scale)
        context.translateBy(x: -part.minX, y: -part.minY)
        if let ground {
            context.setFillColor(Self.cgColor(appearance.fill(.color(.white))))
            context.fill(part)
            PaperRenderer.draw(ground, part: part, appearance: appearance, scale: scale, in: context)
        }
        await drawContents(layers: layers, ink: pictures, appearance: appearance, notes: 0, in: context)
        return context.makeImage()
    }
}

/// One layer of a board as it was last drawn, and what it was drawn from.
/// The boards that are open hold the pictures, so one closed costs nothing.
struct BoardLayer {
    let layer: Layer
    let appearance: PageAppearance
    let notes: Double
    let thinning: CGFloat
    weak var image: CGImage?
    let rect: PageRect
}

/// What one sheet of paper on a board looks like, wherever it lies.
struct LeafKey: Hashable {
    let leaf: PageLeaf
    let sides: [Double]
    let appearance: PageAppearance
    let scale: CGFloat
}

/// A sheet as it was last drawn, from where its corner lies. The boards that
/// are open hold the pictures.
struct LeafPicture {
    weak var image: CGImage?
    let rect: PageRect
}

extension PaperRenderer {
    /// A board's marks over `part` of it, where the canvas draws them: at
    /// every multiple of the spacing from the ground's origin. Drawn small,
    /// at `scale` pixels to a point, only as many as can be told apart.
    static func draw(_ ground: BoardGround, part: CGRect, appearance: PageAppearance, scale: CGFloat, in context: CGContext) {
        guard let spacing = ground.spacing else { return }
        var every = 1
        while spacing * Double(every) * scale < 8 { every *= 2 }
        let pitch = spacing * Double(every)
        func before(_ edge: Double, _ origin: Double) -> Double { ((edge - origin) / pitch).rounded(.down) * pitch - pitch + origin }
        let corner = CGPoint(x: before(part.minX, ground.origin.x), y: before(part.minY, ground.origin.y))
        context.saveGState()
        context.clip(to: part)
        context.translateBy(x: corner.x, y: corner.y)
        draw(
            PageTemplate(ground.pattern, spacing: spacing), geometry: PageGeometry(width: part.maxX - corner.x + pitch, height: part.maxY - corner.y + pitch),
            appearance: appearance, reduced: Reduction(hairline: 1 / scale, markEvery: every), in: context
        )
        context.restoreGState()
    }
}
