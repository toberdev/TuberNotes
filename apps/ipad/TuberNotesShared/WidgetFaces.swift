import SwiftUI
import TNModel
import UIKit
import WidgetKit

// How each widget is drawn, for the widgets and for the app, whose tests lay
// them out at every size (`Docs/Design/Feel.md`). A face is given what it shows
// and reads nothing itself.

/// The sizes a face is drawn for, in the family's own names.
enum WidgetShape: String, CaseIterable, Sendable {
    case small, medium, large, extraLarge, tall, circular, rectangular, inline

    init(_ family: WidgetFamily) {
        switch family {
        case .systemSmall: self = .small
        case .systemMedium: self = .medium
        case .systemLarge: self = .large
        case .systemExtraLarge: self = .extraLarge
        case .accessoryCircular: self = .circular
        case .accessoryRectangular: self = .rectangular
        case .accessoryInline: self = .inline
        default:
            // Not in the SDK of an Xcode before 27.
            #if compiler(>=6.4)
            if #available(iOS 27, *), family == .systemExtraLargePortrait { self = .tall } else { self = .large }
            #else
            self = .large
            #endif
        }
    }
}

/// Reads a picture a face names. The widgets read the app group's, and a test
/// or a screenshot its own.
struct GlancePictures: Sendable {
    let read: @Sendable (String) -> Data?

    func image(_ name: String?) -> UIImage? { name.flatMap(read).flatMap(UIImage.init(data:)) }
}

extension EnvironmentValues {
    @Entry var glancePictures = GlancePictures { _ in nil }
    /// Drawn in one tint, or in none, as the Lock Screen and a tinted Home
    /// Screen have it. The system's own value can only be read.
    @Entry var isWidgetTinted = false
}

/// What every widget on the Home Screen has round it: the app's own colors, by
/// day and by night, and its margin.
struct WidgetGround<Content: View>: View {
    @ViewBuilder let content: () -> Content

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let theme = ThemeChoice.system.resolve(dark: scheme == .dark)
        content()
            .environment(\.macaron, theme)
            .foregroundStyle(theme.text.color)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .dynamicTypeSize(...WidgetLook.largestText)
            .containerBackground(theme.chrome.color, for: .widget)
    }
}

enum WidgetLook {
    static let margin = Spacing.l
    /// The most a finger needs to land on.
    static let touch: CGFloat = 44
    /// A widget is as large as it is, so its words stop growing where they
    /// would no longer fit.
    static let largestText = DynamicTypeSize.xxxLarge
    /// One on the Lock Screen has the room of a few words.
    static let largestSmallText = DynamicTypeSize.large
    static let coverRadius = MacaronRadius.control
    /// A page is about as tall as a letter: a cover shows as much of its top as
    /// there is room for.
    static let coverRatio: CGFloat = 1.3
    static let ring: CGFloat = 1
}

/// One of the app's icons at the head of a widget, its working part in the
/// accent (`IconView`).
struct WidgetIcon: View {
    let icon: Icon

    @Environment(\.macaron) private var theme
    @Environment(\.isWidgetTinted) private var isTinted

    init(_ icon: Icon) { self.icon = icon }

    var body: some View {
        if isTinted {
            Image(icon: icon).symbolRenderingMode(.hierarchical).widgetAccentable()
        } else {
            // macaron: one-off the line is the color of the words round the icon, whatever that is.
            Image(icon: icon).symbolRenderingMode(.palette).foregroundStyle(.primary, theme.marker.color)
        }
    }
}

struct WidgetHeading: View {
    let title: String
    let icon: Icon
    var detail: String?

    @Environment(\.macaron) private var theme

    var body: some View {
        HStack(spacing: Spacing.s) {
            WidgetIcon(icon)
            Text(title)
            Spacer(minLength: Spacing.s)
            if let detail { Text(detail).font(Macaron.body(.footnote).monospacedDigit()).foregroundStyle(theme.muted.color) }
        }
        .font(Macaron.title(.subheadline))
        .lineLimit(1)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

/// One thing said where there is nothing to show.
private struct WidgetNote: View {
    let icon: Icon
    let words: String

    @Environment(\.macaron) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            WidgetIcon(icon).font(Macaron.title(.title2))
            Spacer(minLength: 0)
            Text(words)
                .font(Macaron.title(.subheadline))
                .foregroundStyle(theme.muted.color)
                .minimumScaleFactor(0.8)
        }
        .padding(WidgetLook.margin)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Jump back in

/// The notebooks written in last, by their covers.
struct JumpBackFace: View {
    let moment: GlanceMoment
    let shape: WidgetShape

    static let title = "Jump back in"

    private var grid: (columns: Int, rows: Int) {
        switch shape {
        case .small: (1, 1)
        case .medium: (4, 1)
        case .extraLarge: (4, 2)
        case .tall: (2, 4)
        default: (2, 2)
        }
    }

    var body: some View {
        WidgetGround {
            if let notebooks = moment.glance?.notebooks, !notebooks.isEmpty {
                VStack(alignment: .leading, spacing: Spacing.m) {
                    // Where there is one row, the covers say it.
                    if grid.rows > 1 { WidgetHeading(title: Self.title, icon: .notebook) }
                    covers(notebooks)
                }
                .padding(WidgetLook.margin)
            } else {
                WidgetNote(icon: .notebook, words: moment.glance == nil ? "Open TuberNotes to see your notebooks here" : "Your notebooks show here once you have one")
            }
        }
        .widgetURL(shape == .small ? moment.glance?.notebooks.first.map { GlanceLink.notebook($0.id).url } : nil)
    }

    /// A place for each there is room for, so three of them are as large as
    /// four.
    private func covers(_ notebooks: [Glance.Notebook]) -> some View {
        VStack(spacing: Spacing.m) {
            ForEach(0..<grid.rows, id: \.self) { row in
                HStack(spacing: Spacing.m) {
                    ForEach(0..<grid.columns, id: \.self) { column in
                        let n = row * grid.columns + column
                        if n < notebooks.count {
                            if shape == .small {
                                NotebookCover(notebook: notebooks[n])
                            } else {
                                Link(destination: GlanceLink.notebook(notebooks[n].id).url) { NotebookCover(notebook: notebooks[n]) }
                            }
                        } else {
                            Color.clear.accessibilityHidden(true)
                        }
                    }
                }
            }
        }
    }
}

private struct NotebookCover: View {
    let notebook: Glance.Notebook

    @Environment(\.macaron) private var theme
    @Environment(\.colorScheme) private var scheme
    @Environment(\.glancePictures) private var pictures
    @Environment(\.isWidgetTinted) private var isTinted

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            let shape = RoundedRectangle(cornerRadius: WidgetLook.coverRadius, style: .continuous)
            shape.fill(theme.panel.color)
                .overlay(alignment: .top) {
                    if let image = pictures.image(notebook.cover?.name(isDark: scheme == .dark)) {
                        // From its top, where a page begins.
                        Image(uiImage: image)
                            .resizable()
                            .widgetAccentedRenderingMode(.desaturated)
                            .scaledToFill()
                            .privacySensitive()
                    }
                }
                .clipShape(shape)
                .overlay { shape.strokeBorder(theme.edge, lineWidth: WidgetLook.ring) }
            Text(notebook.name)
                .font(Macaron.title(.caption))
                .lineLimit(1)
        }
        .contentShape(.rect)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(notebook.name)
        .accessibilityAddTraits(.isButton)
    }
}

// MARK: - Quick note

/// A new notebook, one tap from the Home Screen.
struct QuickNoteFace: View {
    let shape: WidgetShape

    static let title = "Quick note"

    var body: some View {
        Group {
            if shape == .circular {
                ZStack {
                    AccessoryWidgetBackground()
                    WidgetIcon(.write).font(Macaron.title(.title2))
                }
                .dynamicTypeSize(...WidgetLook.largestSmallText)
        .containerBackground(for: .widget) { EmptyView() }
            } else {
                WidgetGround {
                    VStack(alignment: .leading, spacing: Spacing.s) {
                        WidgetIcon(.write).font(Macaron.title(.title))
                        Spacer(minLength: 0)
                        Text(Self.title).font(Macaron.title(.body)).lineLimit(2)
                    }
                    .padding(WidgetLook.margin)
                }
            }
        }
        .widgetURL(GlanceLink.quickNote.url)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Self.title)
        .accessibilityAddTraits(.isButton)
    }
}

// MARK: - Cards to review

/// How many cards wait today.
struct ReviewFace: View {
    let moment: GlanceMoment
    let shape: WidgetShape

    static let title = "Review"

    private var count: Int { moment.due }
    private var words: String {
        guard let glance = moment.glance else { return "Open TuberNotes to see your cards here" }
        guard glance.hasCards else { return "Your flashcards show here once you have some" }
        return count == 0 ? "Nothing to review" : count == 1 ? "1 card to review" : "\(count.formatted()) cards to review"
    }

    var body: some View {
        Group {
            switch shape {
            case .inline: Text(moment.glance?.hasCards == true ? words : Self.title).dynamicTypeSize(...WidgetLook.largestSmallText)
            case .circular: circular
            case .rectangular: rectangular
            default: small
            }
        }
        .widgetURL(GlanceLink.review.url)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(words)
        .accessibilityAddTraits(.isButton)
    }

    private var small: some View {
        WidgetGround {
            if moment.glance?.hasCards == true, count > 0 {
                VStack(alignment: .leading, spacing: 0) {
                    WidgetIcon(.cards).font(Macaron.title(.title))
                    Spacer(minLength: Spacing.s)
                    Text(count.formatted())
                        .font(Macaron.title(.title).monospacedDigit())
                        .contentTransition(.numericText())
                    Text(count == 1 ? "card to review" : "cards to review")
                        .font(Macaron.title(.subheadline))
                }
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .padding(WidgetLook.margin)
            } else {
                WidgetNote(icon: .cards, words: words)
            }
        }
    }

    private var circular: some View {
        ZStack {
            AccessoryWidgetBackground()
            VStack(spacing: 0) {
                WidgetIcon(.cards).font(Macaron.title(.subheadline))
                Text(count.formatted()).font(Macaron.title(.title2).monospacedDigit()).minimumScaleFactor(0.5).lineLimit(1)
            }
            .padding(Spacing.xs)
        }
        .dynamicTypeSize(...WidgetLook.largestSmallText)
        .containerBackground(for: .widget) { EmptyView() }
    }

    private var rectangular: some View {
        HStack(spacing: Spacing.s) {
            WidgetIcon(.cards).font(Macaron.title(.title2))
            Text(moment.glance?.hasCards == true ? words : Self.title).font(Macaron.title(.subheadline)).lineLimit(2)
            Spacer(minLength: 0)
        }
        .dynamicTypeSize(...WidgetLook.largestSmallText)
        .containerBackground(for: .widget) { EmptyView() }
    }
}

// MARK: - Tasks

/// The first tasks there are to do, in the person's own handwriting. `tick`
/// makes the circle that ticks one, which only a widget can.
struct TasksFace<Tick: View>: View {
    let moment: GlanceMoment
    let shape: WidgetShape
    @ViewBuilder let tick: (Glance.Task, Bool) -> Tick

    static var title: String { "Tasks" }

    /// Grows with the text, and never under a finger's width.
    @ScaledMetric(relativeTo: .body) private var scaledRow = WidgetLook.touch
    private var row: CGFloat { max(WidgetLook.touch, scaledRow) }

    private var tasks: [Glance.Task] { moment.tasks }
    private var isLarge: Bool { shape == .large }

    var body: some View {
        switch shape {
        case .rectangular: rectangular
        case .circular: circular
        default: board
        }
    }

    private var board: some View {
        WidgetGround {
            if tasks.isEmpty {
                WidgetNote(icon: .checklist, words: moment.glance == nil ? "Open TuberNotes to see your tasks here" : "Nothing to do")
            } else {
                VStack(spacing: 0) {
                    // Three rows are as much as a wide widget has room for, and
                    // a heading would cost it one.
                    if isLarge {
                        WidgetHeading(title: Self.title, icon: .checklist, detail: moment.toDo > 0 ? moment.toDo.formatted() : nil)
                            .padding(.horizontal, WidgetLook.margin)
                            .padding(.top, WidgetLook.margin)
                            .padding(.bottom, Spacing.xs)
                    }
                    GeometryReader { room in
                        let count = min(tasks.count, max(1, Int(room.size.height / row)))
                        VStack(spacing: 0) {
                            ForEach(Array(tasks.prefix(count).enumerated()), id: \.element.id) { offset, task in
                                TaskFaceRow(task: task, isDone: moment.isDone(task), today: moment.today, isFirst: offset == 0, tick: tick)
                                    .frame(height: isLarge ? row : room.size.height / CGFloat(max(count, Int(room.size.height / row))))
                            }
                        }
                    }
                    .padding(.vertical, isLarge ? Spacing.xs : Spacing.xxs)
                }
            }
        }
        .widgetURL(GlanceLink.tasks.url)
    }

    private var rectangular: some View {
        VStack(alignment: .leading, spacing: Spacing.xxs) {
            HStack(spacing: Spacing.xs) {
                WidgetIcon(.checklist)
                Text(moment.toDo == 0 ? "Nothing to do" : "\(moment.toDo.formatted()) to do")
            }
            .font(Macaron.title(.footnote))
            ForEach(tasks.filter { !moment.isDone($0) }.prefix(2)) { task in
                TaskWords(task: task, isDone: false, height: 18, text: .footnote)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .dynamicTypeSize(...WidgetLook.largestSmallText)
        .containerBackground(for: .widget) { EmptyView() }
        // As wide as it is, however long the writing in it goes on.
        .contentShape(.accessibility, .rect)
        .widgetURL(GlanceLink.tasks.url)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(moment.toDo == 1 ? "1 task to do" : "\(moment.toDo) tasks to do")
        .accessibilityAddTraits(.isButton)
    }

    private var circular: some View {
        ZStack {
            AccessoryWidgetBackground()
            VStack(spacing: 0) {
                WidgetIcon(.checklist).font(Macaron.title(.subheadline))
                Text(moment.toDo.formatted()).font(Macaron.title(.title2).monospacedDigit()).minimumScaleFactor(0.5).lineLimit(1)
            }
            .padding(Spacing.xs)
        }
        .dynamicTypeSize(...WidgetLook.largestSmallText)
        .containerBackground(for: .widget) { EmptyView() }
        .widgetURL(GlanceLink.tasks.url)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(moment.toDo == 1 ? "1 task to do" : "\(moment.toDo) tasks to do")
        .accessibilityAddTraits(.isButton)
    }
}

/// A task: the circle to tick, what it says, and the day it is due.
private struct TaskFaceRow<Tick: View>: View {
    let task: Glance.Task
    let isDone: Bool
    let today: TaskDay
    let isFirst: Bool
    let tick: (Glance.Task, Bool) -> Tick

    @Environment(\.macaron) private var theme

    var body: some View {
        HStack(spacing: 0) {
            // As wide as the widget's edge lets it be: a finger's width and
            // more, round a circle the size of the one on the page.
            tick(task, isDone)
                .frame(width: WidgetLook.margin + TaskCircle.side + Spacing.m)
                .frame(maxHeight: .infinity)
                .accessibilityLabel(label)
            Link(destination: GlanceLink.task(task.id, in: task.notebook).url) {
                HStack(spacing: Spacing.m) {
                    TaskWords(task: task, isDone: isDone, height: 26, text: .subheadline)
                    if let due = task.due, !isDone {
                        Text(due.nearWords(from: today))
                            .font(Macaron.title(.footnote))
                            .foregroundStyle((due <= today ? theme.overdue : theme.dueLater).color)
                            .fixedSize()
                    }
                }
                .padding(.trailing, WidgetLook.margin)
                .frame(maxHeight: .infinity)
                .contentShape(.rect)
            }
            .accessibilityLabel(label)
            .accessibilityHint("Goes to its page")
        }
        .overlay(alignment: .top) {
            if !isFirst { Rectangle().fill(theme.hairline).frame(height: WidgetLook.ring).padding(.leading, WidgetLook.margin + TaskCircle.side + Spacing.m) }
        }
    }

    private var label: String {
        "\(task.words ?? "Handwritten task")\(task.due.map { ", due \($0.words(from: today))" } ?? ""), \(task.name)"
    }
}

/// What a task says: its handwriting on one line, fading out where the row
/// ends, or the words as typed.
private struct TaskWords: View {
    let task: Glance.Task
    let isDone: Bool
    let height: CGFloat
    let text: TypeScale

    @Environment(\.macaron) private var theme
    @Environment(\.colorScheme) private var scheme
    @Environment(\.glancePictures) private var pictures
    @Environment(\.isWidgetTinted) private var isTinted

    var body: some View {
        if let words = task.words {
            Text(words)
                .font(Macaron.body(text))
                .strikethrough(isDone)
                .foregroundStyle((isDone ? theme.muted : theme.text).color)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .privacySensitive()
        } else if let writing = task.writing, let image = pictures.image(writing.name(isDark: scheme == .dark || isTinted)) {
            // No larger than it was drawn, and smaller only where the row is.
            let scale = min(1, height / writing.height)
            GeometryReader { room in
                let isCut = writing.width * scale > room.size.width
                Image(uiImage: image)
                    .resizable()
                    .interpolation(.high)
                    .widgetAccentedRenderingMode(.desaturated)
                    .frame(width: writing.width * scale, height: writing.height * scale)
                    .overlay { if isDone { Rectangle().frame(height: WidgetLook.ring) } }
                    .opacity(isDone ? 0.45 : 1)
                    .frame(width: room.size.width, height: room.size.height, alignment: .leading)
                    .clipped()
                    .mask {
                        LinearGradient(
                            stops: [.init(color: .black, location: 0.9), .init(color: isCut ? .clear : .black, location: 1)], startPoint: .leading, endPoint: .trailing
                        )
                    }
            }
            .frame(height: height)
            .privacySensitive()
        } else {
            Text("Handwriting").font(Macaron.body(text)).foregroundStyle(theme.muted.color).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// The circle, in the one color a tinted widget has.
struct WidgetTaskCircle: View {
    let isDone: Bool

    @Environment(\.isWidgetTinted) private var isTinted

    var body: some View {
        if isTinted {
            ZStack {
                Circle().strokeBorder(lineWidth: 1.6)
                if isDone { Image(icon: .check).font(Macaron.title(.caption2)) }
            }
            .frame(width: TaskCircle.side, height: TaskCircle.side)
            .widgetAccentable()
        } else {
            TaskCircle(isDone: isDone)
        }
    }
}

extension TaskDay {
    /// As `words(from:)`, with no more room than a widget's row has: a day of
    /// the week by its first letters.
    func nearWords(from today: TaskDay) -> String {
        (2...6).contains(days(since: today)) ? date.formatted(.dateTime.weekday(.abbreviated)) : words(from: today)
    }
}
