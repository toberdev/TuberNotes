import AppIntents
import SwiftUI
import TNModel
import WidgetKit

/// The app's widgets, a program of their own: they show what the app left them
/// (`GlanceStore`) and open the app where they are tapped.
@main
struct TuberNotesWidgets: WidgetBundle {
    var body: some Widget {
        JumpBackWidget()
        QuickNoteWidget()
        ReviewWidget()
        TasksWidget()
    }
}

struct GlanceEntry: TimelineEntry {
    let moment: GlanceMoment
    var date: Date { moment.date }
}

struct GlanceProvider: TimelineProvider {
    /// Drawn as shapes where the words would be, so it says nothing.
    func placeholder(in context: Context) -> GlanceEntry { GlanceEntry(moment: GlanceMoment(date: .now, glance: GlanceStore.shared?.load())) }

    func getSnapshot(in context: Context, completion: @escaping (GlanceEntry) -> Void) {
        completion(GlanceEntry(moment: Self.moments[0]))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<GlanceEntry>) -> Void) {
        completion(Timeline(entries: Self.moments.map(GlanceEntry.init), policy: .atEnd))
    }

    private static var moments: [GlanceMoment] {
        let store = GlanceStore.shared
        return GlanceMoment.ahead(from: .now, store?.load(), store?.ticks().map(\.tick) ?? [])
    }
}

/// A face with what it reads of the system, and the app group's pictures.
private struct Face<Content: View>: View {
    @ViewBuilder let content: (WidgetShape) -> Content

    @Environment(\.widgetFamily) private var family
    @Environment(\.widgetRenderingMode) private var mode

    var body: some View {
        content(WidgetShape(family))
            .environment(\.glancePictures, GlancePictures { GlanceStore.shared?.picture($0) })
            .environment(\.isWidgetTinted, mode != .fullColor)
    }
}

private extension [WidgetFamily] {
    /// Every size there is room for `these` in, with the tall one where it is.
    static func withTall(_ these: [WidgetFamily]) -> [WidgetFamily] {
        #if compiler(>=6.4)
        if #available(iOS 27, *) { return these + [.systemExtraLargePortrait] }
        #endif
        return these
    }
}

struct JumpBackWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "JumpBack", provider: GlanceProvider()) { entry in
            Face { JumpBackFace(moment: entry.moment, shape: $0) }
        }
        .configurationDisplayName("Jump back in")
        .description("The notebooks you wrote in last.")
        .supportedFamilies(.withTall([.systemSmall, .systemMedium, .systemLarge, .systemExtraLarge]))
        .contentMarginsDisabled()
    }
}

struct QuickNoteWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "QuickNote", provider: GlanceProvider()) { _ in
            Face { QuickNoteFace(shape: $0) }
        }
        .configurationDisplayName("Quick note")
        .description("A new notebook, one tap away.")
        .supportedFamilies([.systemSmall, .accessoryCircular])
        .contentMarginsDisabled()
    }
}

struct ReviewWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "Review", provider: GlanceProvider()) { entry in
            Face { ReviewFace(moment: entry.moment, shape: $0) }
        }
        .configurationDisplayName("Review")
        .description("How many flashcards are ready today.")
        .supportedFamilies([.systemSmall, .accessoryCircular, .accessoryRectangular, .accessoryInline])
        .contentMarginsDisabled()
    }
}

struct TasksWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "Tasks", provider: GlanceProvider()) { entry in
            Face { shape in
                TasksFace(moment: entry.moment, shape: shape) { task, isDone in
                    Toggle(isOn: isDone, intent: TickTask(task, isDone: !isDone)) { EmptyView() }
                        .toggleStyle(CircleToggle())
                        .disabled(task.isLocked)
                }
            }
        }
        .configurationDisplayName("Tasks")
        .description("What there is to do, in your own handwriting. Tick a task here and it's ticked on its page.")
        .supportedFamilies([.systemMedium, .systemLarge, .accessoryCircular, .accessoryRectangular])
        .contentMarginsDisabled()
    }
}

private struct CircleToggle: ToggleStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        WidgetTaskCircle(isDone: configuration.isOn)
            .opacity(isEnabled ? 1 : 0.4)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(.rect)
    }
}

/// Writes down that a task was ticked on a widget, or that the tick was taken
/// back. The app makes it on the page.
struct TickTask: AppIntent {
    static let title: LocalizedStringResource = "Tick a task"
    /// A widget's own, and of no use to a shortcut.
    static let isDiscoverable = false

    @Parameter(title: "Task") var task: String
    @Parameter(title: "Notebook") var notebook: String
    @Parameter(title: "What it said") var said: String?
    @Parameter(title: "Done") var isDone: Bool

    init() {}

    init(_ task: Glance.Task, isDone: Bool) {
        self.task = task.id.key
        notebook = task.notebook.raw.uuidString
        said = task.words.map { String(WordsMark($0).value) }
        self.isDone = isDone
    }

    func perform() async throws -> some IntentResult {
        // One it can't write down throws, and the circle goes back.
        guard let task = GlanceTaskID(key: task), let notebook = UUID(uuidString: notebook), let store = GlanceStore.shared else { throw NotTicked() }
        try store.put(GlanceTick(task: task, notebook: NotebookID(raw: notebook), said: said.flatMap(UInt64.init), isDone: isDone, made: .now))
        return .result()
    }

    struct NotTicked: Error, CustomLocalizedStringResourceConvertible {
        var localizedStringResource: LocalizedStringResource { "The task couldn't be ticked. Open TuberNotes and try again." }
    }
}
