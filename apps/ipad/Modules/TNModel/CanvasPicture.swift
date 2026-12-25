import CoreGraphics
import Foundation
import TNCore

/// The pages as they are on the glass at one moment: what the eyedropper
/// reads (`Docs/Contract.md`, *The eyedropper takes the color that is seen*).
/// The ground, the paper, everything on it and the ink, at the screen's own
/// pixels; no bar, no frame round a selection, and nothing the canvas has not
/// drawn yet.
package struct CanvasPicture: Sendable {
    package let width: Int
    package let height: Int
    /// Pixels to a point of the canvas.
    package let scale: Double
    /// Rows of red, green, blue and one unused byte, from the top.
    private let bytes: [UInt8]
    /// The photos and PDFs on it, topmost first, each as what takes a point
    /// of the canvas to the unit square it fills.
    private let things: [Thing]

    package struct Thing: Sendable {
        package let source: Source
        package let toUnit: CGAffineTransform

        package init(_ source: Source, toUnit: CGAffineTransform) {
            self.source = source
            self.toUnit = toUnit
        }
    }

    /// What a color came off.
    package enum Source: Sendable, Equatable {
        case page, photo, pdf
    }

    package init(width: Int, height: Int, scale: Double, bytes: [UInt8], things: [Thing] = []) {
        TNPrecondition.require(
            width > 0 && height > 0 && scale > 0 && bytes.count == width * height * 4,
            "a picture \(width) by \(height) at \(scale) with \(bytes.count) bytes"
        )
        self.width = width
        self.height = height
        self.scale = scale
        self.bytes = bytes
        self.things = things
    }

    /// The canvas's size, in points.
    package var size: CGSize { CGSize(width: Double(width) / scale, height: Double(height) / scale) }

    /// The pixel a point of the canvas falls in, or the nearest there is.
    package func pixel(at point: CGPoint) -> (x: Int, y: Int) {
        func within(_ value: Double, _ count: Int) -> Int { Int(min(max((value * scale).rounded(.down), 0), Double(count - 1))) }
        return (within(point.x, width), within(point.y, height))
    }

    /// A pixel's color, or nil past the edge.
    package func color(x: Int, y: Int) -> RGBA8? {
        guard (0..<width).contains(x), (0..<height).contains(y) else { return nil }
        let at = (y * width + x) * 4
        return RGBA8(red: bytes[at], green: bytes[at + 1], blue: bytes[at + 2], alpha: 255)
    }

    package func color(at point: CGPoint) -> RGBA8 {
        let at = pixel(at: point)
        guard let color = color(x: at.x, y: at.y) else { TNPrecondition.fail("a picture has no pixel \(at)") }
        return color
    }

    package func source(at point: CGPoint) -> Source {
        things.first { thing in
            let unit = point.applying(thing.toUnit)
            return (0...1).contains(unit.x) && (0...1).contains(unit.y)
        }?.source ?? .page
    }
}
