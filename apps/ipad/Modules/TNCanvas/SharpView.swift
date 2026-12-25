import CoreGraphics
import TNModel

/// When a canvas asks for its composite's detail, and of what: the rule
/// that keeps typed text, pictures and paper as sharp as the ink at every
/// zoom (`Docs/Contract.md`, *Rendering*). Pure, so it is tested without a
/// screen.
///
/// The composite is the whole page at one scale, about two pixels a page
/// point. The screen draws `zoom × displayScale` pixels a page point, so
/// past the composite's own the picture is magnified and goes soft. Once a
/// zoom or a pan comes to rest there, the canvas asks for the part in view
/// at the screen's pixels, and draws it over the composite. During the
/// pinch itself nothing is drawn: the detail is magnified with the rest, and
/// sharpens on the frame after the new one lands.
enum SharpView {
    /// How far under the screen's pixels a picture may be before it is drawn
    /// again: a tenth, so the zoom a finger leaves after a pinch that barely
    /// moved draws nothing.
    static let slack: Double = 1.1
    /// A detail drawn at more than this many times the screen's pixels is
    /// drawn again at the screen's: zoomed out of far enough, the texture
    /// is sampled too sparsely to stay smooth.
    static let oversample: Double = 2
    /// The detail reaches this share of the view past each side, so a short
    /// pan stays sharp while the next is drawn.
    static let margin: Double = 0.125

    enum Decision: Equatable {
        /// What is drawn, or on its way, already serves.
        case keep
        /// The composite is enough here: the detail goes, and the notebook
        /// stops drawing one.
        case giveUp
        /// Ask for this view at the screen's pixels.
        case ask(PageView)
    }

    /// The pixels a page point takes on the screen.
    static func screenScale(zoom: Double, displayScale: Double) -> Double {
        zoom * displayScale
    }

    /// `visible` is the viewport in page points; `held` the detail drawn,
    /// `asked` the one last asked for, which may not have landed; `margin` how
    /// far past the view to reach, which is nothing for the zoom window: it
    /// says where it goes next.
    static func decide(
        visible: CGRect, page: PageGeometry, zoom: Double, displayScale: Double,
        compositeScale: Double, held: PageView?, asked: PageView?, margin: Double = margin
    ) -> Decision {
        let needed = screenScale(zoom: zoom, displayScale: displayScale)
        guard needed > compositeScale * slack else {
            return held != nil || asked != nil ? .giveUp : .keep
        }
        let pageRect = page.rect
        let shown = visible.intersection(pageRect)
        guard !shown.isNull, shown.width > 0, shown.height > 0 else { return .keep }
        func serves(_ view: PageView?) -> Bool {
            guard let view else { return false }
            let reach = CGRect(x: view.rect.x, y: view.rect.y, width: view.rect.width, height: view.rect.height)
            return reach.insetBy(dx: -0.5, dy: -0.5).contains(shown)
                && view.scale * slack >= needed && view.scale <= needed * oversample
        }
        // The one asked for counts while it is on its way, and after: the
        // renderer may have drawn it under the scale asked, past its cap,
        // and asking again would draw the same pixels.
        if serves(held) || serves(asked) { return .keep }
        let reach = shown
            .insetBy(dx: -shown.width * margin, dy: -shown.height * margin)
            .intersection(pageRect)
            .integral
            .intersection(pageRect)
        return .ask(PageView(
            rect: PageRect(x: reach.minX, y: reach.minY, width: reach.width, height: reach.height),
            scale: needed
        ))
    }
}
