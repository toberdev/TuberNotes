import CoreGraphics
import TNModel

/// The two pictures a search's result has: the page it is on, small, and the
/// line it is in, in the person's own writing. Neither is kept here: a
/// result is on screen for as long as it takes to choose one.
extension Renderer {
    /// Twice a result's own size, on its long edge.
    package static let foundLongEdgePixels = 168

    /// The page small, whole; for a board, as much of it as is round `place`.
    package func smallPicture(of page: PageRecord, layers: [Layer], ink: Ink, beside: Beside, around place: PageRect, appearance: PageAppearance) async -> CGImage? {
        guard let ground = page.boardGround else {
            let scale = CGFloat(Self.foundLongEdgePixels) / max(page.geometry.width, page.geometry.height)
            return await flatten(
                geometry: page.geometry, paper: page.paper, layers: layers, ink: ink, beside: beside, scale: scale,
                width: max(1, Int((page.geometry.width * scale).rounded())), height: max(1, Int((page.geometry.height * scale).rounded())), appearance: appearance
            )
        }
        let height = Self.foundLongEdgePixels, width = Int((Double(height) / Self.boardAspect).rounded())
        let across = max(place.width * 1.6, place.height * 14), down = across * Self.boardAspect
        let part = CGRect(x: place.x + place.width / 2 - across / 2, y: place.y + place.height / 2 - down / 2, width: across, height: down)
        return await picture(of: part, ground: ground, layers: layers, ink: ink, width: width, height: height, appearance: appearance)
    }

    /// The ink of the line at `line`, on nothing, `scale` pixels a point, and
    /// the part of the page it shows. A stroke much taller than the line is
    /// a drawing it is part of, and is left out.
    package nonisolated static func writing(in ink: Ink, on line: PageRect, scale: CGFloat, appearance: PageAppearance) -> (image: CGImage, region: PageRect)? {
        let around = line.rect.insetBy(dx: -line.height * 0.15, dy: -line.height * 0.15)
        let strokes = ink.strokes.filter { stroke in
            let bounds = stroke.bounds
            return !bounds.isNull && bounds.height < line.height * 2 && around.contains(CGPoint(x: bounds.midX, y: bounds.midY))
        }
        guard !strokes.isEmpty else { return nil }
        let reach = strokes.reduce(around) { $0.union($1.bounds) }.insetBy(dx: -1, dy: -1)
        guard let image = InkDrawing.rasterize(Ink(strokes: strokes), in: reach, scale: scale, appearance: appearance) else { return nil }
        return (image, PageRect(reach))
    }

    /// A task's writing on one line, on nothing, `density` pixels a point, its
    /// small letters `letter` points tall and all of it no taller than
    /// `tallest`; and how many points it is across and down.
    package nonisolated static func writing(
        of words: [InkStroke], letter: CGFloat, tallest: CGFloat, widest: CGFloat, density: CGFloat, appearance: PageAppearance
    ) -> (image: CGImage, size: CGSize)? {
        let line = words.onOneLine, box = line.strokes.reduce(CGRect.null) { $0.union($1.bounds) }
        guard !box.isNull else { return nil }
        let reach = box.insetBy(dx: -1, dy: -1), scale = min(letter / max(line.letter, 0.5), tallest / max(reach.height, 1))
        // What is off the end of the row is never seen.
        let part = CGRect(x: reach.minX, y: reach.minY, width: min(reach.width, widest / scale), height: reach.height)
        guard let image = InkDrawing.rasterize(Ink(strokes: line.strokes), in: part, scale: scale * density, appearance: appearance) else { return nil }
        return (image, CGSize(width: part.width * scale, height: part.height * scale))
    }
}
