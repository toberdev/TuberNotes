import Testing
import TNModel
import UIKit
@testable import TNCanvas

@Suite("The icon of a menu's row that deletes")
@MainActor
struct DeletingIconTests {
    /// Of the opaque pixels, how many are redder than they are anything else.
    private func reds(of image: UIImage) -> (red: Int, drawn: Int) {
        let size = CGSize(width: 40, height: 40)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let drawn = UIGraphicsImageRenderer(size: size, format: format).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
        guard let picture = drawn.cgImage else { return (0, 0) }
        var bytes = [UInt8](repeating: 0, count: 40 * 40 * 4)
        let context = CGContext(
            data: &bytes, width: 40, height: 40, bitsPerComponent: 8, bytesPerRow: 160,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )
        context?.draw(picture, in: CGRect(origin: .zero, size: size))
        let pixels = stride(from: 0, to: bytes.count, by: 4).filter { bytes[$0 + 3] > 40 }
        return (pixels.count { Int(bytes[$0]) > Int(bytes[$0 + 1]) + 20 && Int(bytes[$0]) > Int(bytes[$0 + 2]) + 20 }, pixels.count)
    }

    @Test("It is red all over, and a menu leaves its color alone")
    func isRed() {
        for icon in [Icon.trash, .close] {
            let image = UIImage.deleting(icon)
            let (red, drawn) = reds(of: image)
            #expect(drawn > 50)
            #expect(red == drawn)
            #expect(image.renderingMode == .alwaysOriginal)
        }
    }
}
