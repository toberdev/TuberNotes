import CoreGraphics
import TNModel

extension Composite {
    /// The same picture on a page that has been rotated by `turn`, `move`
    /// being where the rotation takes a point of the page. What a canvas
    /// shows until the page is drawn again, so the page is never seen
    /// stretched to its new shape. The detail is of the page as it lay, and
    /// is left out. Nil when a picture could not be drawn.
    package func rotated(by turn: PageRotation, move: PageSpaceTransform) -> Composite? {
        guard let image = image.rotated(by: turn) else { return nil }
        var pictures: [RaisedPicture] = []
        for picture in raised {
            guard let image = picture.image.rotated(by: turn) else { return nil }
            pictures.append(RaisedPicture(raised: picture.raised, image: image, rect: picture.rect.rotated(by: move)))
        }
        let above = over?.rotated(by: turn)
        guard (above == nil) == (over == nil) else { return nil }
        return Composite(image: image, raised: pictures, over: above, opacity: opacity)
    }
}

extension CGImage {
    fileprivate func rotated(by turn: PageRotation) -> CGImage? {
        let (across, down) = turn.swapsEdges ? (height, width) : (width, height)
        guard let colorSpace, let context = CGContext(
            data: nil, width: across, height: down, bitsPerComponent: bitsPerComponent, bytesPerRow: 0,
            space: colorSpace, bitmapInfo: bitmapInfo.rawValue
        ) else { return nil }
        // Pixels one for one, so nothing is blurred by being moved.
        context.interpolationQuality = .none
        context.setBlendMode(.copy)
        // y down, as `transform` has it, and back for the image itself.
        context.translateBy(x: 0, y: CGFloat(down))
        context.scaleBy(x: 1, y: -1)
        context.concatenate(turn.transform(width: Double(width), height: Double(height)).affine)
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)
        context.draw(self, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }
}
