import CoreGraphics
import Foundation

/// One page's extent in page points. Origin top-left, x right, y down.
/// Chosen when the page is created, and changed only by asset paper on an
/// empty page and by rotating the page.
package struct PageGeometry: Codable, Sendable, Equatable {
    /// The page as it is shown, rotated.
    package let width: Double
    package let height: Double
    /// How the paper lies on the page. `nil`, and no key where it is
    /// written, for a page nobody has rotated.
    package let rotation: PageRotation?

    package init(width: Double, height: Double, rotation: PageRotation? = nil) {
        self.width = width
        self.height = height
        self.rotation = rotation
    }

    /// The page as its paper lies upright: what a new page of its size is.
    package var upright: PageGeometry {
        rotation?.swapsEdges == true ? PageGeometry(width: height, height: width) : PageGeometry(width: width, height: height)
    }

    /// The page as it is shown, with paper lying upright on it: what paper
    /// chosen for a rotated page makes of it.
    package var shown: PageGeometry { PageGeometry(width: width, height: height) }

    /// The page after a rotation, on top of the one it has.
    package func rotated(by turn: PageRotation) -> PageGeometry {
        let next = rotation.map { $0.then(turn) } ?? turn
        return turn.swapsEdges
            ? PageGeometry(width: height, height: width, rotation: next)
            : PageGeometry(width: width, height: height, rotation: next)
    }

    /// What a new notebook opens on: Letter's shape, three quarters its size.
    package static let standard = PageGeometry(width: 455.04, height: 588.45)
    /// US Letter. What a page created without a source gets when there is no
    /// current page to copy.
    package static let letter = PageGeometry(width: 612, height: 792)

    /// A page `width` wide in an asset's shape, `aspect` being its height
    /// over its width: asset paper fills the page rectangle, so the
    /// rectangle is the asset's shape.
    package static func fitting(width: Double, aspect: Double) -> PageGeometry {
        PageGeometry(width: width, height: width * aspect)
    }

    package var isWithinBounds: Bool {
        PageBounds.contains(width) && PageBounds.contains(height)
    }

    /// All of a board (`BoardExtent`). No page is this large, so it says a
    /// board from a page, and its origin is in its middle.
    package static let board = PageGeometry(width: 2 * BoardExtent.halfEdge, height: 2 * BoardExtent.halfEdge)
    package var isBoard: Bool { self == .board }

    /// The page in its own points: from the origin, or, for a board, around
    /// it.
    package var rect: CGRect {
        let origin = isBoard ? -BoardExtent.halfEdge : 0
        return CGRect(x: origin, y: origin, width: width, height: height)
    }
}

/// The bounds every page edge must satisfy. Both carry their derivation.
package enum PageBounds {
    /// The smallest page fit-width can open under the zoom cap on the widest
    /// supported viewport: `1376 × 0.05 × 2 = 137.6`. Below it the page's
    /// fit-width scale exceeds the ceiling the runtime can deliver.
    package static let minEdge: Double = ZoomCap.widestSupportedViewportPoints
        * ZoomCap.pagePointsPerPixel * ZoomCap.minimumDisplayScale

    /// Chosen so a pixel-capped composite is still legible at fit-width.
    /// Needs device evidence; the one constant here expected to move.
    package static let maxEdge: Double = 4096

    /// The bounds as a person reads them. `%g` rather than interpolation:
    /// `minEdge` is derived and prints its binary tail as
    /// `137.60000000000002`.
    package static let description = String(format: "%g to %g", minEdge, maxEdge)

    package static func contains(_ edge: Double) -> Bool {
        edge.isFinite && edge >= minEdge && edge <= maxEdge
    }
}

/// The zoom cap is a code constant (D12): 0.05 page points per pixel,
/// twenty pixels per page point at the deepest zoom, which is a zoom of 10
/// on a 2x display: 1/(10 × 2) = 0.05. It was PencilKit's silent clamp; the
/// ink engine has none, and the number stayed.
package enum ZoomCap {
    package static let pagePointsPerPixel: Double = 0.05
    package static let minimumDisplayScale: Double = 2
    /// The long edge of the 13-inch iPad Pro, the widest viewport a page is
    /// fitted into.
    package static let widestSupportedViewportPoints: Double = 1376

    package static func maximumZoomScale(displayScale: Double) -> Double {
        1 / (pagePointsPerPixel * displayScale)
    }
}
