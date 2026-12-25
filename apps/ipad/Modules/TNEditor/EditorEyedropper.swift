import CoreGraphics
import TNModel

/// The eyedropper: a color taken off the page, for whatever the colors it was
/// asked from were for (`Docs/Contract.md`, *The eyedropper takes the color
/// that is seen*).
extension EditorViewModel {
    package struct ColorPick: Identifiable {
        package let id: UInt64
        package let picture: CanvasPicture
        /// What takes the color, as it is kept, or nil when none was picked.
        let use: @MainActor (ToolColor?) -> Void
        /// The page it was asked for over: another in front, and the picture is
        /// of nothing on the screen.
        let page: PageID
    }

    /// Out, over the pages as they are now, for `use`, which hears once it is
    /// put away. False when they can't be read, which is while the Pencil is on
    /// one.
    @discardableResult package func beginColorPick(for use: @escaping @MainActor (ToolColor?) -> Void) -> Bool {
        guard !isReading else { return false }
        binding.commitTextEditing()
        guard let picture = binding.surface.pictureShown() else { return false }
        colorPicksBegun += 1
        colorPick = ColorPick(id: colorPicksBegun, picture: picture, use: use, page: currentPageID)
        return true
    }

    /// Out, for the hand: the tool in it takes the color, if it still has one.
    @discardableResult package func beginColorPick() -> Bool {
        beginColorPick { [weak self] color in
            guard let self, let color, tool.held != nil else { return }
            hold(color)
        }
    }

    /// Put away: with the color `seen` under it, which is kept as a color
    /// picked on this page is, or with none.
    package func endColorPick(with seen: RGBA8?) {
        guard let pick = colorPick else { return }
        colorPick = nil
        pick.use(seen.map { keeps(ToolColor(rgba: $0)) })
    }
}
