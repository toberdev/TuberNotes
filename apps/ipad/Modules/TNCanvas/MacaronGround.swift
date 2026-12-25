import TNModel
import UIKit

extension RGBA8 {
    var uiColor: UIColor {
        // macaron: one-off this converts a theme role's own components; it names no colour.
        UIColor(
            red: CGFloat(red) / 255,
            green: CGFloat(green) / 255,
            blue: CGFloat(blue) / 255,
            alpha: CGFloat(alpha) / 255
        )
    }
}

/// The ground behind the page: the theme's one colour, plain, with no
/// pattern on it in any theme.
///
/// Set on the paging scroll view alone, and the page controllers are clear,
/// so the ground is one surface across a page turn.
enum MacaronGround {
    static func colour(_ theme: Theme) -> UIColor { theme.ground.uiColor }
}

/// What the paper looks like from the outside: radius 8 and a hairline
/// ring in the ink, faded, the ring every card in the chrome has.
///
/// No shadow. The page is what the pen writes on, and a shadow under it is
/// one more thing composited behind every stroke for a look the ring
/// already gives.
enum MacaronPage {
    static let radius: CGFloat = 8
    static let lineWidth: CGFloat = 1

    static func outline(_ theme: Theme) -> UIColor {
        theme.ink.uiColor.withAlphaComponent(theme.invertsMix ? 0.15 : 0.18)
    }

    /// The words a placeholder says. They sit on the page's paper, so they
    /// take the paper's own outline over the page rather than the ring's
    /// faded ink.
    static func label(_ theme: Theme, on page: PageAppearance) -> UIColor {
        theme.outlineOnPaper(of: page.paper, on: page).uiColor
    }
}
