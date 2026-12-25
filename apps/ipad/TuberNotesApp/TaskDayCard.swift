import SwiftUI
import TNModel

/// The day a task is due, picked off a calendar, from the toolbar of what a
/// lasso took.
struct TaskDayCard: View {
    let day: TaskDay?
    /// Each day tapped, and nil for none.
    let choose: (TaskDay?) -> Void

    @Environment(\.macaron) private var theme

    static let width: CGFloat = 340
    /// About as tall as it is in a month of six weeks.
    static let height: CGFloat = 430

    var body: some View {
        VStack(spacing: ToolSettingsMetrics.gap) {
            DatePicker("Due day", selection: Binding(get: { (day ?? TaskDay(Date())).date }, set: { choose(TaskDay($0)) }), displayedComponents: .date)
                .datePickerStyle(.graphical)
                .labelsHidden()
                .tint(theme.accent.color)
            if day != nil {
                MenuGroup { MenuRow("No day", symbol: .close) { choose(nil) } }
            }
        }
        .frame(width: Self.width)
    }
}
