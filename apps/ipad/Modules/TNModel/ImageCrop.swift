import CoreGraphics
import Foundation

/// The part of a photo that is seen, in the photo's own pixels, and how it is
/// turned (`Docs/Contract.md`, *A crop keeps the whole photo*).
package struct ImageCrop: Codable, Sendable, Hashable {
    package let x: Int
    package let y: Int
    package let width: Int
    package let height: Int
    /// Quarter turns clockwise, 0 to 3.
    package let turns: Int

    package init(x: Int, y: Int, width: Int, height: Int, turns: Int) {
        self.x = x; self.y = y; self.width = width; self.height = height; self.turns = turns
    }

    /// All of a photo, the way it came: the same as no crop.
    package static func whole(_ size: PixelSize) -> ImageCrop {
        ImageCrop(x: 0, y: 0, width: size.width, height: size.height, turns: 0)
    }

    /// Whether this is a part of a photo of `size`, and not all of it as it
    /// came, which is written as no crop at all.
    package func isValid(in size: PixelSize) -> Bool {
        (0...3).contains(turns) && x >= 0 && y >= 0 && width > 0 && height > 0
            && width <= size.width - x && height <= size.height - y && self != .whole(size)
    }

    package var rect: CGRect { CGRect(x: x, y: y, width: width, height: height) }

    /// The size of what is seen, as it is turned.
    package var shownSize: PixelSize {
        turns.isMultiple(of: 2) ? PixelSize(width: width, height: height) : PixelSize(width: height, height: width)
    }

    /// Takes the photo's own pixels onto the unit square of what is seen.
    package var toShown: CGAffineTransform {
        let turn = switch turns {
        case 1: CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 1, ty: 0)
        case 2: CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: 1, ty: 1)
        case 3: CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: 1)
        default: CGAffineTransform.identity
        }
        return CGAffineTransform(translationX: -CGFloat(x), y: -CGFloat(y))
            .concatenating(CGAffineTransform(scaleX: 1 / CGFloat(width), y: 1 / CGFloat(height)))
            .concatenating(turn)
    }
}

extension ImageLayer {
    /// What of the photo is seen: its crop, or all of it.
    package var shown: ImageCrop { crop ?? .whole(naturalSize) }

    package func with(asset: AssetRef) -> ImageLayer { ImageLayer(asset: asset, naturalSize: naturalSize, crop: crop) }

    /// A crop of the whole photo the way it came is no crop.
    package func with(crop: ImageCrop?) -> ImageLayer {
        ImageLayer(asset: asset, naturalSize: naturalSize, crop: crop == .whole(naturalSize) ? nil : crop)
    }
}

extension Layer {
    /// The layer with `crop` of its photo seen, or all of it for nil. What is
    /// still seen stays where it was, at its size, and a turn goes round the
    /// middle of what was seen before and is still, so turning back puts it
    /// back. Turned on `page` until it no longer fits, it is
    /// made smaller until it does, and moved in from an edge it would cross.
    /// Nil for a layer that is no photo, and for a crop that isn't of it.
    package func cropped(to crop: ImageCrop?, on page: PageGeometry) -> Layer? {
        guard case .image(let image) = payload else { return nil }
        let next = image.with(crop: crop), old = image.shown, new = next.shown
        guard next.crop?.isValid(in: image.naturalSize) ?? true else { return nil }
        // One of the photo's pixels, along each side of what is seen. One side
        // may have been pulled longer than the other, and that goes round with
        // the photo.
        let sides = transform.unitExtents, seen = old.shownSize
        var pixel = CGSize(width: sides.width / Double(seen.width), height: sides.height / Double(seen.height))
        let isTurned = new.turns != old.turns
        if !(new.turns - old.turns).isMultiple(of: 2) { pixel = CGSize(width: pixel.height, height: pixel.width) }
        var width = pixel.width * Double(new.shownSize.width), height = pixel.height * Double(new.shownSize.height)
        let across = CGVector(dx: transform.a / sides.width, dy: transform.b / sides.width)
        let down = CGVector(dx: transform.c / sides.height, dy: transform.d / sides.height)
        let both = old.rect.intersection(new.rect), still = both.isEmpty ? new.rect : both
        let pivot = CGPoint(x: still.midX, y: still.midY), stays = pivot.applying(old.toShown).applying(transform.affine)
        let at = pivot.applying(new.toShown)
        var middle = CGPoint(
            x: stays.x - across.dx * width * (at.x - 0.5) - down.dx * height * (at.y - 0.5),
            y: stays.y - across.dy * width * (at.x - 0.5) - down.dy * height * (at.y - 0.5)
        )
        if isTurned, !page.isBoard {
            func box() -> CGSize {
                CGSize(width: abs(across.dx) * width + abs(down.dx) * height, height: abs(across.dy) * width + abs(down.dy) * height)
            }
            let smaller = min(1, page.width / box().width, page.height / box().height)
            width *= smaller
            height *= smaller
            let half = CGSize(width: box().width / 2, height: box().height / 2)
            middle.x = min(max(middle.x, half.width), page.width - half.width)
            middle.y = min(max(middle.y, half.height), page.height - half.height)
        }
        let placed = PageSpaceTransform(
            a: across.dx * width, b: across.dy * width, c: down.dx * height, d: down.dy * height,
            tx: middle.x - (across.dx * width + down.dx * height) / 2, ty: middle.y - (across.dy * width + down.dy * height) / 2
        )
        guard placed.isValid else { return nil }
        return Layer(id: id, transform: placed, payload: .image(next), locked: locked, raised: raised)
    }
}
