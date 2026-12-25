import CoreGraphics
import Foundation
import ImageIO
import TNModel

/// Import-time normalization: any image becomes an upright HEIC with its
/// pixel size known; a PDF is kept as received and its pages measured.
package enum ImageImport {
    package struct Normalized: Sendable {
        package let heic: Data
        package let size: PixelSize
    }

    /// Whether at least half of a picture is near white, as a scanned or
    /// drawn page is and a photo is not.
    package static func isMostlyWhite(_ data: Data) -> Bool {
        let side = 64, options = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: side] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options),
              let context = Renderer.bitmap(width: side, height: side)
        else { return false }
        context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: side, height: side))
        context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        guard let pixels = context.data else { return false }
        let bytes = UnsafeRawBufferPointer(start: pixels, count: context.bytesPerRow * side)
        let white = (0..<side * side).count { at in
            let pixel = at / side * context.bytesPerRow + at % side * 4
            return bytes[pixel] > 215 && bytes[pixel + 1] > 215 && bytes[pixel + 2] > 215
        }
        return white * 2 >= side * side
    }

    /// How big a picture is, without drawing it; nil for what is no picture.
    package static func size(of data: Data) -> PixelSize? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let known = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = known[kCGImagePropertyPixelWidth] as? Int, let height = known[kCGImagePropertyPixelHeight] as? Int
        else { return nil }
        let size = PixelSize(width: width, height: height)
        return size.isValid ? size : nil
    }

    /// The few colors a picture is made of, the one there is most of first
    /// (`photo_colors` in the ink engine), read off a small copy of it.
    package static func colors(in data: Data, most: Int) -> [RGBA8] {
        let side = 96, options = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: side] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options),
              let context = Renderer.bitmap(width: image.width, height: image.height)
        else { return [] }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        guard let pixels = context.data else { return [] }
        let bytes = UnsafeRawBufferPointer(start: pixels, count: context.bytesPerRow * image.height)
        return InkEngine.photoColors((0..<image.width * image.height).map { at in
            let pixel = at / image.width * context.bytesPerRow + at % image.width * 4
            return RGBA8(red: bytes[pixel], green: bytes[pixel + 1], blue: bytes[pixel + 2], alpha: bytes[pixel + 3])
        }, most: most)
    }

    package static func normalize(_ data: Data) -> Normalized? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCache: false] as CFDictionary)
        else { return nil }
        // Orientation: bake it in so the stored pixels are upright.
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let orientation = (properties?[kCGImagePropertyOrientation] as? UInt32).flatMap(CGImagePropertyOrientation.init(rawValue:)) ?? .up
        let upright = Self.upright(image, orientation: orientation) ?? image
        guard let heic = Renderer.encode(upright, as: "public.heic" as CFString) else { return nil }
        return Normalized(heic: heic, size: PixelSize(width: upright.width, height: upright.height))
    }

    private static func upright(_ image: CGImage, orientation: CGImagePropertyOrientation) -> CGImage? {
        guard orientation != .up else { return image }
        let rotated = [CGImagePropertyOrientation.left, .right, .leftMirrored, .rightMirrored].contains(orientation)
        let width = rotated ? image.height : image.width, height = rotated ? image.width : image.height
        guard let context = Renderer.bitmap(width: width, height: height) else { return nil }
        context.translateBy(x: CGFloat(width) / 2, y: CGFloat(height) / 2)
        switch orientation {
        case .down, .downMirrored: context.rotate(by: .pi)
        case .left, .leftMirrored: context.rotate(by: .pi / 2)
        case .right, .rightMirrored: context.rotate(by: -.pi / 2)
        default: break
        }
        if [.upMirrored, .downMirrored, .leftMirrored, .rightMirrored].contains(orientation) { context.scaleBy(x: -1, y: 1) }
        context.draw(image, in: CGRect(x: -CGFloat(image.width) / 2, y: -CGFloat(image.height) / 2, width: CGFloat(image.width), height: CGFloat(image.height)))
        return context.makeImage()
    }

    /// A picture of ours as one any app reads: a JPEG, or a PNG where some of
    /// it can be seen through. Of a cropped photo, what is seen.
    package static func portable(_ heic: Data, of photo: ImageLayer? = nil) -> Data? {
        guard let source = CGImageSourceCreateWithData(heic as CFData, nil),
              let whole = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCache: false] as CFDictionary)
        else { return nil }
        var image = whole
        if let photo, let crop = photo.crop {
            guard let cut = whole.cut(to: crop, of: photo.naturalSize) else { return nil }
            image = cut
        }
        return isOpaque(image) ? jpeg(image) : Renderer.encode(image, as: "public.png" as CFString)
    }

    /// What is seen of a photo of ours, as a picture of its own: the photo
    /// itself when it isn't cropped. What was cropped away is not in it.
    package static func seen(_ heic: Data, of photo: ImageLayer) -> Data? {
        guard let crop = photo.crop else { return heic }
        guard let source = CGImageSourceCreateWithData(heic as CFData, nil),
              let whole = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCache: false] as CFDictionary),
              let cut = whole.cut(to: crop, of: photo.naturalSize) else { return nil }
        return Renderer.encode(cut, as: "public.heic" as CFString)
    }

    package static func jpeg(_ image: CGImage) -> Data? { Renderer.encode(image, as: "public.jpeg" as CFString) }

    /// Whether nothing of `image` can be seen through. One that has an alpha
    /// is looked at small: a hole too fine to show there is let go.
    private static func isOpaque(_ image: CGImage) -> Bool {
        if [.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo) { return true }
        let scale = min(1, 512 / Double(max(image.width, image.height)))
        let width = max(1, Int(Double(image.width) * scale)), height = max(1, Int(Double(image.height) * scale))
        guard let context = Renderer.bitmap(width: width, height: height) else { return false }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let pixels = context.data else { return false }
        let bytes = UnsafeRawBufferPointer(start: pixels, count: context.bytesPerRow * height)
        return (0..<height).allSatisfy { y in (0..<width).allSatisfy { bytes[y * context.bytesPerRow + $0 * 4 + 3] > 250 } }
    }

    /// A picture of ours as a PDF page it fills, `geometry` in size and turned
    /// as that is: paper for an app that takes no other kind. The picture is
    /// in it as a JPEG, a tenth of what a renderer's page of it would be.
    package static func sheet(of heic: Data, geometry: PageGeometry) -> Data? {
        guard let source = CGImageSourceCreateWithData(heic as CFData, nil),
              let decoded = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCache: false] as CFDictionary)
        else { return nil }
        // A JPEG has no holes, and would fill them in.
        let small = isOpaque(decoded) ? jpeg(decoded).flatMap { CGDataProvider(data: $0 as CFData) }.flatMap {
            CGImage(jpegDataProviderSource: $0, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        } : nil
        let image = small ?? decoded
        let pdf = NSMutableData(), upright = geometry.upright
        var box = CGRect(x: 0, y: 0, width: geometry.width, height: geometry.height)
        guard let consumer = CGDataConsumer(data: pdf as CFMutableData), let context = CGContext(consumer: consumer, mediaBox: &box, nil) else { return nil }
        context.beginPDFPage(nil)
        context.translateBy(x: 0, y: box.height)
        context.scaleBy(x: 1, y: -1)
        if let rotation = geometry.rotation { context.concatenate(rotation.transform(width: upright.width, height: upright.height).affine) }
        Renderer.drawUpright(image, in: CGRect(x: 0, y: 0, width: upright.width, height: upright.height), context: context)
        context.endPDFPage()
        context.closePDF()
        return pdf as Data
    }

    /// `path` filled, as a PDF page of no more than it covers.
    package static func sheet(of path: CGPath, filled color: RGBA8) -> Data? {
        let bounds = path.boundingBoxOfPath, pdf = NSMutableData()
        var box = CGRect(origin: .zero, size: bounds.size)
        guard bounds.width > 0, bounds.height > 0, let consumer = CGDataConsumer(data: pdf as CFMutableData),
              let context = CGContext(consumer: consumer, mediaBox: &box, nil) else { return nil }
        context.beginPDFPage(nil)
        context.concatenate(CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: -bounds.minX, ty: bounds.maxY))
        context.addPath(path)
        context.setFillColor(Renderer.cgColor(color))
        context.fillPath()
        context.endPDFPage()
        context.closePDF()
        return pdf as Data
    }

    /// `path` filled, at two pixels a point, as a picture of its bounds: what
    /// a filled shape from another app becomes on a page of ours, which has
    /// none.
    package static func picture(of path: CGPath, filled color: RGBA8) -> Normalized? {
        let bounds = path.boundingBoxOfPath
        let scale = min(2, 2048 / max(bounds.width, bounds.height))
        let width = Int((bounds.width * scale).rounded(.up)), height = Int((bounds.height * scale).rounded(.up))
        guard width > 0, height > 0, let context = Renderer.bitmap(width: width, height: height) else { return nil }
        // The picture's rows run down, as a page does.
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: CGFloat(width) / bounds.width, y: -CGFloat(height) / bounds.height)
        context.translateBy(x: -bounds.minX, y: -bounds.minY)
        context.addPath(path)
        context.setFillColor(CGColor(
            srgbRed: CGFloat(color.red) / 255, green: CGFloat(color.green) / 255,
            blue: CGFloat(color.blue) / 255, alpha: CGFloat(color.alpha) / 255
        ))
        context.fillPath()
        guard let image = context.makeImage(), let heic = Renderer.encode(image, as: "public.heic" as CFString) else { return nil }
        return Normalized(heic: heic, size: PixelSize(width: width, height: height))
    }

    /// `text` as a PDF of its box: words for a board, which has no text boxes
    /// yet, as sharp at any zoom as one's would be.
    package static func clipping(of text: TextLayer) -> Data? {
        let pdf = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: text.rect.width, height: text.rect.height)
        guard let consumer = CGDataConsumer(data: pdf as CFMutableData), let context = CGContext(consumer: consumer, mediaBox: &box, nil) else { return nil }
        context.beginPDFPage(nil)
        // A PDF's page runs up.
        context.translateBy(x: 0, y: box.height)
        context.scaleBy(x: 1, y: -1)
        TextTypesetting.draw(text.with(rect: text.rect.moved(to: PagePoint(x: 0, y: 0))), appearance: .light, in: context)
        context.endPDFPage()
        context.closePDF()
        return pdf as Data
    }
}

extension CGImage {
    /// The part of a photo that `crop` leaves in sight, turned, at no more
    /// than `mostPixels` on its long edge. The photo is `size` pixels, and
    /// this is it, or it drawn smaller.
    package func cut(to crop: ImageCrop, of size: PixelSize, mostPixels: CGFloat = .infinity) -> CGImage? {
        let seen = crop.shownSize, scale = CGFloat(width) / CGFloat(size.width)
        let fit = min(1, scale, mostPixels / CGFloat(max(seen.width, seen.height)))
        let across = max(1, Int((CGFloat(seen.width) * fit).rounded())), down = max(1, Int((CGFloat(seen.height) * fit).rounded()))
        let space = colorSpace.flatMap { $0.model == .rgb && $0.supportsOutput ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.sRGB)!
        guard let context = CGContext(
            data: nil, width: across, height: down, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        // A photo's own pixels, one for one, aren't blurred by being cut.
        context.interpolationQuality = fit == 1 && width == size.width ? .none : .high
        context.translateBy(x: 0, y: CGFloat(down))
        context.scaleBy(x: CGFloat(across), y: -CGFloat(down))
        context.concatenate(crop.toShown)
        Renderer.drawUpright(self, in: CGRect(x: 0, y: 0, width: size.width, height: size.height), context: context)
        return context.makeImage()
    }
}
