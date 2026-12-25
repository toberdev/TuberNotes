import SwiftUI
import TNLibrary
import TNModel

/// Every task in the library, in the person's own handwriting, under the
/// notebook it is in. A tap on its circle ticks it where it is on the page, and
/// a tap anywhere else on the row goes there.
struct LibraryTasksView: View {
    let tasks: HomeTasks

    @Environment(Workspace.self) private var workspace
    @Environment(\.macaron) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    /// Which day it is, for a list left on screen past midnight.
    @State private var today = TaskDay(Date())

    var body: some View {
        let sections = tasks.sections(on: today)
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                Text("Tasks")
                    .folderTitleStyle(theme)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.bottom, Spacing.s)
                ForEach(sections) { section in
                    Text(section.title)
                        .font(Macaron.title(.caption))
                        .foregroundStyle((section.title == "Overdue" && section.isByDay ? theme.overdue : theme.muted).color)
                        .lineLimit(1)
                        .accessibilityAddTraits(.isHeader)
                        .padding(.top, Spacing.l)
                        .padding(.bottom, Spacing.s)
                        .padding(.horizontal, Spacing.xxs)
                    // One row at a time, so a thousand of them are a screen's.
                    ForEach(Array(section.tasks.enumerated()), id: \.element.id) { offset, task in
                        TaskRow(
                            task: task, isDone: tasks.isDone(task), today: today, namesNotebook: section.isByDay, tasks: tasks,
                            tick: { withAnimation(MacaronCurve.motion(MacaronCurve.control, reduced: reduceMotion)) { tasks.tick(task) } },
                            open: { Task { await workspace.open(task) } }
                        )
                        .modifier(CardRow(isFirst: offset == 0, isLast: offset == section.tasks.count - 1))
                    }
                }
            }
            .padding(.horizontal, Macaron.inset)
            .padding(.top, Spacing.xs)
            .padding(.bottom, Spacing.xl)
        }
        .overlay {
            if sections.isEmpty {
                if tasks.isRead {
                    Text(tasks.emptyWords).font(Macaron.body(.footnote)).foregroundStyle(theme.muted.color)
                } else {
                    LibrarySlowSpinner()
                }
            }
        }
        .animation(MacaronCurve.motion(MacaronCurve.arrive, reduced: reduceMotion), value: sections.map(\.tasks.count))
        .onChange(of: scenePhase) { _, phase in if phase == .active { today = TaskDay(Date()) } }
        .onDisappear { tasks.leaveTicked() }
    }
}

/// One row of a card that is as long as its list: its corners are the first
/// and the last row's.
private struct CardRow: ViewModifier {
    let isFirst: Bool
    let isLast: Bool

    @Environment(\.macaron) private var theme

    func body(content: Content) -> some View {
        let radius = Macaron.chipRadius
        let shape = UnevenRoundedRectangle(
            topLeadingRadius: isFirst ? radius : 0, bottomLeadingRadius: isLast ? radius : 0,
            bottomTrailingRadius: isLast ? radius : 0, topTrailingRadius: isFirst ? radius : 0, style: .continuous
        )
        content
            .clipShape(shape)
            .background { shape.fill(theme.chrome.color) }
            // The outline runs on past the ends its rows meet at, and is cut
            // there, so that it has no line across and no gap down the side.
            .overlay {
                shape.inset(by: Macaron.line / 2).stroke(theme.edge, lineWidth: Macaron.line)
                    .padding(.top, isFirst ? 0 : -2 * Macaron.line)
                    .padding(.bottom, isLast ? 0 : -2 * Macaron.line)
                    .mask { Rectangle() }
            }
            .overlay(alignment: .top) {
                if !isFirst { Rectangle().fill(theme.hairline).frame(height: Macaron.line).padding(.horizontal, Macaron.inset) }
            }
    }
}

struct TaskRow: View {
    let task: HomeTask
    let isDone: Bool
    let today: TaskDay
    /// Under a day's heading the row says which notebook it is of.
    let namesNotebook: Bool
    let tasks: HomeTasks
    let tick: () -> Void
    let open: () -> Void

    @Environment(\.macaron) private var theme
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.dynamicTypeSize) private var textSize

    /// What is beside the words where there is room goes under them.
    private var isNarrow: Bool { sizeClass == .compact || textSize.isAccessibilitySize }

    var body: some View {
        HStack(spacing: 0) {
            Button(action: tick) {
                TaskCircle(isDone: isDone)
                    .padding(.leading, Macaron.inset)
                    .padding(.trailing, Spacing.m)
                    .frame(minWidth: 52, maxHeight: .infinity)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .disabled(task.task.isLocked)
            .opacity(task.task.isLocked ? 0.4 : 1)
            .accessibilityHidden(true)
            Button(action: open) {
                Group {
                    if isNarrow {
                        VStack(alignment: .leading, spacing: Spacing.xxs) {
                            words
                            place
                        }
                    } else {
                        WordsBesidePlace(gap: Spacing.l) {
                            words
                            place
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, Spacing.s)
                .padding(.trailing, Macaron.inset)
                .frame(minHeight: 60)
                .contentShape(.rect)
            }
            .buttonStyle(LibraryPressStyle())
            .accessibilityHidden(true)
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(isDone ? "Done" : "To do")
        .accessibilityHint("Goes to its page")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(.default, open)
        .accessibilityAction(named: isDone ? "Mark as not done" : "Mark as done", tick)
    }

    @ViewBuilder private var words: some View {
        switch task.task.words {
        case .written: WrittenTask(task: task, isDone: isDone, tasks: tasks)
        case .typed(let words, _, _, _):
            Text(words)
                .font(Macaron.body(.body))
                .strikethrough(isDone)
                .foregroundStyle((isDone ? theme.muted : theme.text).color)
                .lineLimit(2)
        }
    }

    /// The day it is due, in colored words, and the page.
    private var place: some View {
        // One under the other where neither has room beside it.
        let layout = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: Spacing.xxs)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: Spacing.l))
        return layout {
            if let due = task.task.due, !isDone {
                Text(due.words(from: today))
                    .font(Macaron.title(.footnote))
                    .foregroundStyle((due <= today ? theme.overdue : theme.dueLater).color)
                    .fixedSize()
            }
            Text(namesNotebook ? "\(task.place.name) · \(task.whereItIs)" : task.whereItIs)
                .font(Macaron.body(.footnote).monospacedDigit())
                .foregroundStyle(theme.muted.color)
                .lineLimit(1)
                .truncationMode(.middle)
        }
    }

    private var label: String {
        let words = switch task.task.words {
        case .written: "Handwritten task"
        case .typed(let words, _, _, _): words
        }
        let due = task.task.due.map { ", due \($0.words(from: today))" } ?? ""
        return "\(words)\(due), \(task.place.name), \(task.whereItIs)"
    }
}

/// What a task says, and at the row's other end where it is, which takes no
/// more than it needs and never half of the row.
struct WordsBesidePlace: Layout {
    let gap: CGFloat

    private func widths(_ whole: CGFloat, _ place: LayoutSubview) -> (words: CGFloat, place: CGFloat) {
        let own = min(place.sizeThatFits(.unspecified).width.rounded(.up), 0.45 * whole)
        return (max(whole - own - gap, 0), own)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let whole = proposal.replacingUnspecifiedDimensions(by: CGSize(width: 600, height: 0)).width, widths = widths(whole, subviews[1])
        let heights = [subviews[0].sizeThatFits(.init(width: widths.words, height: nil)).height, subviews[1].sizeThatFits(.init(width: widths.place, height: nil)).height]
        return CGSize(width: whole, height: heights.max()!)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let widths = widths(bounds.width, subviews[1])
        subviews[0].place(at: CGPoint(x: bounds.minX, y: bounds.midY), anchor: .leading, proposal: .init(width: widths.words, height: nil))
        subviews[1].place(at: CGPoint(x: bounds.maxX, y: bounds.midY), anchor: .trailing, proposal: .init(width: widths.place, height: nil))
    }
}

/// A task's own handwriting, on one line, fading out where the row ends.
private struct WrittenTask: View {
    let task: HomeTask
    let isDone: Bool
    let tasks: HomeTasks

    @Environment(\.macaron) private var theme
    @Environment(\.displayScale) private var displayScale
    @ScaledMetric(relativeTo: .body) private var growth: CGFloat = 1
    @State private var writing: TaskWriting?
    /// Its page can't be read now.
    @State private var isGone = false

    var body: some View {
        let growth = min(growth, 1.8)
        ZStack(alignment: .leading) {
            if let writing {
                let size = CGSize(width: writing.size.width * growth, height: writing.size.height * growth)
                GeometryReader { proxy in
                    Image(decorative: writing.image, scale: 1)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: size.width, height: size.height)
                        .overlay {
                            if isDone { Rectangle().fill(theme.text.color).frame(height: 1.5) }
                        }
                        .opacity(isDone ? 0.45 : 1)
                        .frame(width: proxy.size.width, height: proxy.size.height, alignment: .leading)
                        .clipped()
                        .mask {
                            LinearGradient(
                                stops: [.init(color: .black, location: 0.92), .init(color: size.width > proxy.size.width ? .clear : .black, location: 1)],
                                startPoint: .leading, endPoint: .trailing
                            )
                        }
                }
                .transition(.opacity)
            } else if isGone {
                Text("Handwriting").font(Macaron.body(.body)).foregroundStyle(theme.muted.color)
            }
        }
        .frame(height: HomeTasks.tallest * growth)
        .task(id: "\(task)|\(theme.invertsMix)") {
            let drawn = await tasks.writing(of: task, isDark: theme.invertsMix, density: displayScale * growth)
            guard !Task.isCancelled else { return }
            withAnimation(writing == nil ? MacaronCurve.fadeIn : nil) { (writing, isGone) = (drawn, drawn == nil) }
        }
    }
}

/// Which of them the list shows: to do, due or done, and of which notebook.
struct TasksFilterMenu: View {
    @Bindable var tasks: HomeTasks

    var body: some View {
        Menu {
            Picker("Show", selection: $tasks.filter) {
                ForEach(HomeTasks.Filter.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .pickerStyle(.inline)
            if tasks.groups.count > 1 {
                Picker("Notebook", selection: $tasks.notebook) {
                    Text("Every notebook").tag(NotebookID?.none)
                    ForEach(tasks.groups) { Text($0.place.name).tag(NotebookID?.some($0.id)) }
                }
                .pickerStyle(.inline)
            }
        } label: {
            Label("View", icon: .view)
        }
        .accessibilityLabel("View options")
        .accessibilityValue(tasks.filter.title)
    }
}
