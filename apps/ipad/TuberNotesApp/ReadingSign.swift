import SwiftUI
import TNModel

/// What a notebook open to read only says of itself, small, over the foot of
/// the page, and the way out of it (`Docs/Contract.md`, *A notebook open to
/// read is not changed*).
struct ReadingSign: View {
    let edit: () -> Void

    @Environment(\.macaron) private var theme

    var body: some View {
        GlassCapsule {
            HStack(spacing: Spacing.s) {
                IconView(.read)
                    .font(GlassMetrics.editor.icon)
                    .accessibilityHidden(true)
                Text("Reading only")
                    .font(Macaron.body(.subheadline))
            }
            .foregroundStyle(theme.text.color)
            .padding(.leading, Spacing.l)
            .padding(.trailing, Spacing.s)
            .accessibilityElement(children: .combine)
            Button(action: edit) {
                Text("Edit")
                    .font(Macaron.title(.subheadline))
                    .foregroundStyle(theme.heldGlyph.color)
                    .padding(.horizontal, Spacing.l)
                    .frame(height: GlassMetrics.editor.wash)
                    .background { Capsule().fill(theme.heldWash) }
                    .padding(.trailing, GlassMetrics.editor.washInset)
                    .frame(minWidth: GlassMetrics.editor.control, minHeight: GlassMetrics.editor.control)
                    .contentShape(.rect)
            }
            .buttonStyle(PressGive())
            .accessibilityHint("Lets you write in this notebook again")
        }
        .environment(\.glassMetrics, .editor)
        // One line in a capsule, as the bars are, so its words grow no
        // further than theirs.
        .lineLimit(1)
        .fixedSize()
        .macaronDenseText()
    }
}
