import TNCanvas
import TNRender
import UIKit

extension EditorViewModel {
    /// Where the current page sits in an editor `size` big when it is at
    /// its fit, as the canvas fits it inside the chrome's insets: what a
    /// notebook going into its cover lays over the cover, which shows the
    /// page edge to edge. A page zoomed or scrolled away from its fit is
    /// elsewhere; the cover is then met by the fitted page's place.
    ///
    /// A board has no fit, and its cover shows what is round the middle of
    /// the screen, at the size it is there (`Renderer.cover(at:)`).
    package func pageAtFit(in size: CGSize) -> CGRect {
        if isWhiteboard {
            let clear = PageFit.clear(size, insets: chromeInsets), shown = Renderer.cover(at: .home)
            return CGRect(x: clear.midX - shown.width / 2, y: clear.midY - shown.height / 2, width: shown.width, height: shown.height)
        }
        return PageFit.rect(notebook.currentRecord.geometry, in: size, insets: chromeInsets)
    }
}
