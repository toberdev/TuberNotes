import SwiftUI
import TNModel

extension Image {
    /// For a place that takes only an image, a menu's rows above all. The
    /// system draws the highlighter there as a thinner tone of the line.
    init(icon: Icon) { self.init(icon.rawValue, bundle: Icon.bundle) }
}

extension Theme {
    /// What is late, and what is due today: the red a delete has.
    // macaron: one-off a late task is the red it is on every theme, as a delete is.
    var overdue: RGBA8 { invertsMix ? RGBA8(red: 0xFF, green: 0x8A, blue: 0x80, alpha: 0xFF) : RGBA8(red: 0xC4, green: 0x24, blue: 0x1D, alpha: 0xFF) }
    /// A day still to come: the blue a task is ticked with, light enough to
    /// read after dark.
    var dueLater: RGBA8 { invertsMix ? Theme.mix(TaskLook.done, toward: .white, 0.5) : TaskLook.done }
}

/// The round mark a task has on its page, ticked or not.
struct TaskCircle: View {
    let isDone: Bool

    @Environment(\.macaron) private var theme

    static let side: CGFloat = 22

    var body: some View {
        ZStack {
            Circle().strokeBorder(theme.text.color, lineWidth: 1.6).opacity(isDone ? 0 : 1)
            Circle().fill(TaskLook.done.color).scaleEffect(isDone ? 1 : 0.6).opacity(isDone ? 1 : 0)
            Image(icon: .check)
                .symbolRenderingMode(.hierarchical)
                .font(Macaron.title(.caption2))
                // macaron: one-off a check is white, as it is on the page.
                .foregroundStyle(.white)
                .opacity(isDone ? 1 : 0)
        }
        .frame(width: Self.side, height: Self.side)
    }
}
