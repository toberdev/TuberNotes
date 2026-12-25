import CoreGraphics
import TNModel

/// Words in an open text box as an audience sees them. The page's own picture
/// leaves the layer to the box on the iPad, which no other screen has, so they
/// are drawn once more for it, away from the main thread.
struct TypedWords: Sendable {
    let image: CGImage
    /// The picture's corners on the page: top left, top right, bottom left,
    /// bottom right.
    let corners: [CGPoint]

    /// Pixels for each of the text's points.
    private static let scale = 3.0
    /// The most of them along an edge.
    private static let most = 4096.0

    @concurrent static func drawn(_ text: TextLayer, toPage: CGAffineTransform, appearance: PageAppearance) async -> TypedWords? {
        let rect = text.rect.rect
        guard rect.width >= 1, rect.height >= 1 else { return nil }
        let scale = min(scale, most / max(rect.width, rect.height))
        let width = Int((rect.width * scale).rounded(.up)), height = Int((rect.height * scale).rounded(.up))
        guard let space = CGColorSpace(name: CGColorSpace.sRGB), let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        // Down the page, as the words are laid out.
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: scale, y: -scale)
        context.translateBy(x: -rect.minX, y: -rect.minY)
        TextTypesetting.draw(text, appearance: appearance, in: context)
        guard let image = context.makeImage() else { return nil }
        let corners = [
            CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY), CGPoint(x: rect.minX, y: rect.maxY), CGPoint(x: rect.maxX, y: rect.maxY),
        ].map { $0.applying(toPage) }
        return TypedWords(image: image, corners: corners)
    }
}
