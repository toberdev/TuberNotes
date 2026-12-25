import Foundation
import TNCore

/// The size a provider reads an image at, so the app can draw the page at
/// exactly that size and no resize happens on the way.
///
/// Claude reads an image within its limits as it is, and downscales a larger
/// one to the largest size that keeps its aspect and fits both limits; the
/// coordinates it names are then in the smaller image. Drawn at that size
/// here, the picture Claude reads is the picture this app made, pixel for
/// pixel, and a note's box maps back to the page with no guess about a
/// resize (Anthropic, "Image coordinates and resizing", read 2026-12-18).
package struct ImageLimits: Sendable, Equatable {
    /// The longest edge, in pixels, once padded to a multiple of the tile.
    package let maxEdge: Int
    /// `ceil(w / tile) * ceil(h / tile)` may not pass this.
    package let maxTokens: Int
    /// The square, in pixels, the provider covers a picture with.
    package let tile: Int

    /// Claude 4.7 and later, which every model this build offers is.
    package static let claudeHighResolution = ImageLimits(maxEdge: 2576, maxTokens: 4784, tile: 28)
    /// Every earlier Claude. Not offered; kept because the provider's own
    /// worked example is on this tier, and the sizing is tested against it.
    package static let claudeStandard = ImageLimits(maxEdge: 1568, maxTokens: 1568, tile: 28)
    /// OpenAI at `detail: "high"`, the strictest of its families' own: within
    /// 2,048 pixels a side and 2,500 patches of 32. A picture that fits is
    /// read as it is by every model offered, whichever family's sizing it
    /// has (OpenAI, "Images and vision", read 2026-12-18).
    package static let openAIHigh = ImageLimits(maxEdge: 2048, maxTokens: 2500, tile: 32)

    package init(maxEdge: Int, maxTokens: Int, tile: Int) {
        TNPrecondition.require(maxEdge > 0 && maxTokens > 0 && tile > 0, "image limits are positive: \(maxEdge), \(maxTokens), \(tile)")
        self.maxEdge = maxEdge
        self.maxTokens = maxTokens
        self.tile = tile
    }

    private func fits(_ width: Int, _ height: Int) -> Bool {
        let across = (width + tile - 1) / tile
        let down = (height + tile - 1) / tile
        return across * tile <= maxEdge && down * tile <= maxEdge && across * down <= maxTokens
    }

    /// The largest size with the aspect of `width` by `height` that the
    /// provider reads without resizing. A size that already fits is its
    /// own answer. Rounding sends an exact half to the even neighbour, as
    /// the provider's does, so the two agree on the last pixel.
    package func fitting(width: Int, height: Int) -> (width: Int, height: Int) {
        TNPrecondition.require(width > 0 && height > 0, "an image has a size: \(width) x \(height)")
        if fits(width, height) { return (width, height) }
        if height > width {
            let turned = fitting(width: height, height: width)
            return (turned.height, turned.width)
        }
        let aspect = Double(width) / Double(height)
        func tall(_ wide: Int) -> Int { max(Int((Double(wide) / aspect).rounded(.toNearestOrEven)), 1) }
        // `low` always fits and `high` never does.
        var low = 1, high = width
        while low + 1 < high {
            let middle = (low + high) / 2
            if fits(middle, tall(middle)) { low = middle } else { high = middle }
        }
        return (low, tall(low))
    }
}

extension ImageLimits {
    /// The largest picture of a page `width` by `height` points that the
    /// provider reads as it is: drawn from a long edge at the limit, then
    /// brought within the token bound.
    package func largest(forPageWidth width: Double, height: Double) -> (width: Int, height: Int) {
        TNPrecondition.require(width.isFinite && height.isFinite && width > 0 && height > 0, "a page has a size: \(width) x \(height)")
        let scale = Double(maxEdge) / max(width, height)
        return fitting(width: max(Int((width * scale).rounded(.down)), 1), height: max(Int((height * scale).rounded(.down)), 1))
    }

    /// Pixels per point a picture of part of a page is drawn at, at most:
    /// past it a few words of writing would be drawn the size of a page,
    /// which costs the person tokens and tells the model nothing more.
    package static let regionScale = 4.0

    /// The picture of a region `width` by `height` points: the largest the
    /// provider reads as it is, but no more than `regionScale` pixels a
    /// point, which is still within both limits.
    package func largest(forRegionWidth width: Double, height: Double) -> (width: Int, height: Int) {
        let page = largest(forPageWidth: width, height: height)
        guard Double(page.width) > width * Self.regionScale else { return page }
        return (max(Int((width * Self.regionScale).rounded(.down)), 1), max(Int((height * Self.regionScale).rounded(.down)), 1))
    }
}
