import CoreGraphics
import Foundation
import ImageIO

/// A small picture of a page as the bytes it is kept in between one launch
/// and the next, and drawn from them again. A JPEG: a page's picture has no
/// clear parts, and one the size of a cover is read in about a millisecond.
package enum KeptPicture {
    package static func data(of image: CGImage) -> Data? { Renderer.encode(image, as: "public.jpeg" as CFString) }

    /// Decoded whole here, off the main actor, into the pixels a page is drawn
    /// in: a picture handed on as it is read is decoded by whoever draws it
    /// first, which is the screen.
    @concurrent
    package nonisolated static func image(of data: Data) async -> CGImage? {
        guard !Task.isCancelled, let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
              let context = Renderer.bitmap(width: image.width, height: image.height) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return context.makeImage()
    }
}
