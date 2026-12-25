import SwiftUI
import TNEditor
import TNModel

/// The words of the one action there is on a whole page of tape, in every
/// place that offers it.
enum Answers {
    static func title(lifts: Bool) -> String { lifts ? "Show all answers" : "Cover all answers" }
}

/// Lifts every strip of tape on the page, or puts them all back, from a
/// capsule at the foot of it. Up only on a page with tape, with the tape in
/// hand or the notebook open to read only, so it is never over a page being
/// written on
/// (`Docs/Contract.md`, *Tape hides what is under it until it is tapped*).
///
/// The editor places it; this only says when it shows.
struct AnswersButton: View {
    let editor: EditorViewModel

    @Environment(\.macaron) private var theme
    @Environment(\.glassMetrics) private var metrics
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// What it does next, while there is something for it to do.
    private var lifts: Bool? { editor.tool.isTape || editor.isReading ? editor.liftsTapes : nil }

    var body: some View {
        ZStack {
            if let lifts {
                Button {
                    // Read at the tap: a strip lifted by hand a moment ago may
                    // have been the last.
                    if let lifts = editor.liftsTapes { editor.liftTapes(lifts) }
                } label: {
                    GlassCapsule {
                        // As wide for one as for the other, so it stays put
                        // under a finger that goes back and forth.
                        ZStack {
                            label(!lifts).hidden()
                            label(lifts)
                                .id(lifts)
                                .transition(.opacity)
                        }
                        .padding(.horizontal, Spacing.m - metrics.inset / 2)
                    }
                    .frame(minHeight: 44)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Answers.title(lifts: lifts))
                .transition(.arrive(from: .bottom, reduced: reduceMotion))
            }
        }
        .animation(MacaronCurve.motion(MacaronCurve.control, reduced: reduceMotion), value: lifts)
    }

    private func label(_ lifts: Bool) -> some View {
        HStack(spacing: Spacing.s) {
            IconView(lifts ? .eye : .eyeOff).font(metrics.icon)
            Text(Answers.title(lifts: lifts)).font(Macaron.body(.subheadline))
        }
        .foregroundStyle(theme.text.color)
        .fixedSize()
    }
}
