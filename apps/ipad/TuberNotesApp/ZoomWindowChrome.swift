import SwiftUI
import TNEditor
import TNModel

/// Tells the editor where the zoom window stands on the canvas, and moves
/// what stands at the foot over it as it comes and goes.
struct ZoomWindowRoom: ViewModifier {
    let editor: EditorViewModel
    /// Nil in a window with no room for it.
    let place: CGRect?
    /// How far a window at a place lifts what stands at the foot.
    let lift: (CGRect) -> CGFloat
    /// It came up: one floating panel at a time.
    let onShown: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .onDrawn(with: place) { editor.setZoomWindowPlace($0, lifting: $0.map(lift) ?? 0) }
            .onChange(of: editor.showsZoomWindow) { _, isShown in if isShown { onShown() } }
            .animation(MacaronCurve.motion(MacaronCurve.arrive, reduced: reduceMotion), value: editor.showsZoomWindow)
    }
}

/// The thickness of the tool in hand, off the zoom window's own bar: the
/// toolbar's three widths, and what sets the one in hand to another size or
/// line, which are the same calls the toolbar makes.
struct ZoomWindowWidths: View {
    let editor: EditorViewModel

    @Environment(\.macaron) private var theme

    var body: some View {
        if editor.tool.takesWidth {
            VStack(spacing: Spacing.m) {
                HStack(spacing: Spacing.s) {
                    ForEach(ToolWidth.allCases, id: \.self) { width in
                        GlassControl(name: width.name(editor.palette.widths, for: editor.tool), isHeld: width == editor.heldWidth, held: .choice) {
                            guard editor.tool.takesWidth else { return }
                            editor.setWidth(width)
                        } label: {
                            WidthMark(tool: editor.tool, width: width, widths: editor.palette.widths)
                                .foregroundStyle(theme.text.color)
                        }
                    }
                }
                if let width = editor.heldWidth { WidthSizeSlider(editor: editor, width: width) }
            }
        }
    }
}
