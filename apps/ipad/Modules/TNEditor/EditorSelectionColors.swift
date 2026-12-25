import CoreGraphics
import TNModel

/// Color, from a selection's toolbar: the choices the app puts up at the
/// button, and the color each one leaves the selection in. They stay up
/// while one after another is tried on the page, so what is held here is
/// the color the selection is in now.
extension EditorViewModel {
    package struct SelectionColoring: Identifiable {
        package let id: UInt64
        /// The button's place on the canvas.
        package let frame: CGRect
        package let areHighlights: Bool
        /// The one color the selection is in, as its strokes keep it, or nil for
        /// more than one.
        package fileprivate(set) var current: ToolColor?
        let choose: @MainActor (SelectionColor) -> Void
    }

    func selectionColorsRequested(_ held: SelectionColors, at frame: CGRect, choose: @escaping @MainActor (SelectionColor) -> Void) {
        selectionColoring = SelectionColoring(
            id: (selectionColoring?.id ?? 0) + 1, frame: frame, areHighlights: held.areHighlights,
            current: held.kept.count == 1 ? held.kept.first.map { ToolColor(rgba: $0) } : nil, choose: choose
        )
    }

    /// The selection takes `color` in one step of the history, its highlights as
    /// the highlighter lays it, and the choices stay up for another.
    package func colorSelection(_ color: ToolColor) {
        guard let coloring = selectionColoring, !isSelection(in: color) else { return }
        let laid = colors.laid(color)
        selectionColoring?.current = ToolColor(rgba: coloring.areHighlights ? laid.highlight : laid.ink)
        coloring.choose(laid)
    }

    /// The eyedropper out, for the selection. What it picks goes onto it, though
    /// the choices have closed by then.
    @discardableResult package func beginSelectionColorPick() -> Bool {
        guard let coloring = selectionColoring else { return false }
        return beginColorPick { [weak self] color in
            guard let self, let color else { return }
            coloring.choose(colors.laid(color))
        }
    }

    package func dismissSelectionColoring() { selectionColoring = nil }

    /// Whether the selection is in `color` already. A highlight keeps what was
    /// laid, so that is what is compared.
    package func isSelection(in color: ToolColor) -> Bool {
        guard let coloring = selectionColoring, let current = coloring.current else { return false }
        return current == (coloring.areHighlights ? colors.highlight(of: color) : color)
    }

    /// A color as the selection would show it: `shows` for what is selected and
    /// not the tool in hand.
    package func showsOnSelection(_ color: ToolColor) -> ToolColor {
        selectionColoring?.areHighlights == true ? colors.highlightShown(color) : ToolColor(rgba: pageAppearance.draws(color.rgba))
    }
}
