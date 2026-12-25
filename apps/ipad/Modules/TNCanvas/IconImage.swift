import TNCore
import TNModel
import UIKit

extension UIImage {
    /// One of TuberNotes' own icons. In a menu, or anywhere that gives it no
    /// palette, its highlighter is a thinner tone of its line.
    convenience init(icon: Icon) {
        guard UIImage(named: icon.rawValue, in: Icon.bundle, compatibleWith: nil) != nil else {
            TNPrecondition.fail("the catalog has no icon named \(icon.rawValue)")
        }
        self.init(named: icon.rawValue, in: Icon.bundle, compatibleWith: nil)!
    }

    /// The icon of a menu's row that deletes, in the red the system gives the
    /// row's words. It leaves the icon out of it.
    static func deleting(_ icon: Icon) -> UIImage {
        // Not a palette: one made original forgets its colors and is black.
        // macaron: one-off UIKit's destructive color, to match the words beside it.
        UIImage(icon: icon).withTintColor(.systemRed, renderingMode: .alwaysOriginal)
    }
}
