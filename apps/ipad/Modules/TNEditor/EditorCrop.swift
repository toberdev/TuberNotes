import CoreGraphics
import Foundation
import TNCore
import TNFormat
import TNModel
import TNNotebook
import TNRender

/// One photo being cropped: which it is, as the page holds it, and where what
/// is seen of it lies in the window, for it to be lifted from there.
package struct ImageCropRequest: Identifiable {
    package let id = UUID()
    let page: PageID
    let layer: LayerID
    /// Takes the unit square of what is seen into the window.
    package let placement: CGAffineTransform
    package let image: ImageLayer
    /// The page's width to its height, and nil on a board, which has no shape.
    package let pageShape: CGFloat?
}

/// Cropping a photo (`Docs/Contract.md`, *A crop keeps the whole photo*). The
/// app shows it; the notebook has the one edit it ends in.
extension EditorViewModel {
    func beginCrop(on page: PageID, layer: LayerID, placement: CGAffineTransform) {
        guard !isPhotoLifted, let image = try? notebook.photo(on: page, layer: layer), let geometry = notebook.index.record(of: page)?.geometry else { return }
        cropRequest = ImageCropRequest(
            page: page, layer: layer, placement: placement, image: image,
            pageShape: geometry.isBoard ? nil : geometry.width / geometry.height
        )
    }

    /// The whole photo, or nil when its file can't be read.
    package func photo(for request: ImageCropRequest) async -> CGImage? {
        await notebook.renderer.photo(request.image.asset)
    }

    /// Crops the photo, and says where what is seen of it is in the window
    /// then. Nil when the photo is no longer there to crop.
    package func crop(_ request: ImageCropRequest, to crop: ImageCrop?) async -> CGAffineTransform? {
        guard cropRequest?.id == request.id, !isReading,
              let before = notebook.state(of: request.page)?.content?.layers.first(where: { $0.id == request.layer })?.transform.inverted else { return nil }
        commitTextEditing()
        do {
            let after = try await notebook.cropPhoto(request.layer, on: request.page, to: crop, original: request.image)
            binding.drain()
            return after.concatenating(before).affine.concatenating(request.placement)
        } catch {
            TNLog.event(.canvas, "a crop was refused: \(error)")
            return nil
        }
    }

    package func dismissCrop() { cropRequest = nil }
}
