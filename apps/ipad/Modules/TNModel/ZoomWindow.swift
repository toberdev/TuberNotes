import CoreGraphics
import TNCore

/// The lines a page is written along, as the page is shown: what the zoom
/// window goes along and from one to the next of.
package struct WritingLines: Sendable, Equatable {
    /// The first line, from the top of the page, and from each to the next.
    package let first: Double
    package let spacing: Double
    /// Where a line begins and ends, from the page's left edge.
    package let left: Double
    package let right: Double

    package init(first: Double, spacing: Double, left: Double, right: Double) {
        TNPrecondition.require(
            first.isFinite && spacing.isFinite && spacing > 0 && left < right, "lines \(spacing) apart from \(first), \(left) to \(right)"
        )
        self.first = first
        self.spacing = spacing
        self.left = left
        self.right = right
    }
}

extension Paper {
    /// The lines on a page of this paper and `geometry`: ruled, squared and
    /// dotted paper down its whole height have them. Staves, boxes and pages
    /// set out in parts have none that a line of writing goes along, and nor
    /// does a page on its side, whose lines run down it.
    package func writingLines(on geometry: PageGeometry) -> WritingLines? {
        guard let template = drawn, let spacing = template.spacing, template.layout.staff == nil, template.layout.rows == 1,
              !template.layout.frames, geometry.rotation?.swapsEdges != true else { return nil }
        let layout = template.layout, top = layout.margins.top, first = top > 0 ? top : spacing
        let left = max(layout.margins.leading, (layout.side?.at ?? 0) * geometry.width), right = geometry.width - layout.margins.trailing
        guard first < geometry.height, left < right else { return nil }
        guard geometry.rotation == .half else { return WritingLines(first: first, spacing: spacing, left: left, right: right) }
        let last = first + ((geometry.height - first) / spacing).rounded(.down) * spacing, fromTop = geometry.height - last
        return WritingLines(
            first: fromTop > 1 ? fromTop : fromTop + spacing, spacing: spacing, left: geometry.width - right, right: geometry.width - left
        )
    }
}

/// How the zoom window is written in, which is the person's: which way their
/// lines run, and which hand they write with.
package struct ZoomWindowSetup: Sendable, Equatable {
    package var isRightToLeft: Bool
    package var hand: WritingHand
    /// Out, and not to be seen for a moment, because the eyedropper is
    /// reading the page under it. The page stays where it is meanwhile.
    package var isHidden: Bool

    package init(isRightToLeft: Bool = false, hand: WritingHand = .right, isHidden: Bool = false) {
        self.isRightToLeft = isRightToLeft
        self.hand = hand
        self.isHidden = isHidden
    }
}

/// Where the zoom window stands: along the foot of the window, between
/// whatever is docked at its sides.
package enum ZoomWindowPlace {
    /// Its bar, and the least and the most of the page's part under it.
    package static let bar: CGFloat = 52
    package static let least: CGFloat = 120
    package static let most: CGFloat = 300
    /// How much wider than tall the page's part is, where nothing holds it
    /// taller or shorter: a few words of one line, with a little of the next.
    package static let shape: CGFloat = 3.92
    /// How much of the window's height the whole may take, so that more of
    /// the page is seen than is covered.
    package static let share: CGFloat = 0.44

    /// In a canvas `size` big, `sides` clear of what stands at its left and
    /// right and `margin` clear of its foot. Nil in a window too small to
    /// show anything over it.
    package static func rect(in size: CGSize, left: CGFloat, right: CGFloat, margin: CGFloat) -> CGRect? {
        let width = size.width - left - right
        let room = (size.height * share).rounded(.down) - bar
        guard width >= 200, room >= 60 else { return nil }
        let height = min(max((width / shape).rounded(), least), most, room)
        return CGRect(x: left, y: size.height - margin - bar - height, width: width, height: bar + height)
    }
}
