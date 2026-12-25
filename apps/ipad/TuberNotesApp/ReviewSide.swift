import SwiftUI
import TNLibrary
import TNModel

/// Beside the card in Review: how many come up each day, whose cards there
/// are, the reminder, and with an assistant, making cards from a page.
struct ReviewSide: View {
    let desk: CardDesk
    let sit: (NotebookID) -> Void
    let list: (FlashcardDeck) -> Void
    let make: (FlashcardDeck) -> Void
    /// Goes through a locked notebook's, once its owner has been asked.
    let unlock: (NotebookID) -> Void

    @Environment(Workspace.self) private var workspace
    @Environment(\.macaron) private var theme

    static let days = 7

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    Text("Coming up")
                        .font(Macaron.title(.body))
                        .foregroundStyle(theme.text.color)
                        .accessibilityAddTraits(.isHeader)
                    Text("Cards to review each day")
                        .font(Macaron.body(.footnote))
                        .foregroundStyle(theme.muted.color)
                }
                .padding(.horizontal, Spacing.xs)
                ReviewForecast(days: desk.forecast(days: Self.days))
                    .padding(.top, Spacing.l)
                    .padding(.bottom, Spacing.l)
                line
                Text("Decks")
                    .font(Macaron.body(.footnote))
                    .foregroundStyle(theme.muted.color)
                    .padding(.horizontal, Spacing.xs)
                    .padding(.top, Spacing.m)
                    .accessibilityAddTraits(.isHeader)
                ForEach(workspace.decks) { deck in row(deck) }
                ForEach(workspace.lockedDecks) { deck in
                    ReviewRow(icon: .lock, title: deck.name, detail: "Locked") { unlock(deck.id) }
                }
                line.padding(.vertical, Spacing.s)
                ReminderRow(reminder: workspace.reminder)
                if workspace.canWriteCards, let deck = workspace.decks.first(where: { $0.id == workspace.sitting?.deck && !$0.isWhiteboard }) ?? workspace.decks.first(where: { !$0.isWhiteboard }) {
                    ReviewRow(icon: .quiz, title: "Make cards from a page", detail: nil) { make(deck) }
                }
            }
            .padding(.horizontal, Spacing.m)
            .padding(.vertical, Spacing.l)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    private var line: some View { Rectangle().fill(theme.hairline).frame(height: Macaron.line).padding(.horizontal, Spacing.xs) }

    private func row(_ deck: FlashcardDeck) -> some View {
        let due = desk.dueToday(in: deck.id)
        return ReviewRow(icon: .cards, title: deck.name, detail: due == 0 ? "Done" : "\(due) due", isCurrent: workspace.sitting?.deck == deck.id) { sit(deck.id) }
            .contextMenu { Button("All cards", icon: .cards) { list(deck) } }
            .accessibilityAction(named: "All cards") { list(deck) }
    }
}

/// A row of the side: a mark, a name, and what there is to say at its end.
struct ReviewRow: View {
    let icon: Icon
    let title: String
    let detail: String?
    var isCurrent = false
    let action: () -> Void

    @Environment(\.macaron) private var theme

    var body: some View {
        Button(action: action) {
            HStack(spacing: Spacing.m) {
                IconView(icon)
                    .font(Macaron.body(.body))
                    .foregroundStyle(theme.text.color)
                    .frame(width: 24)
                Text(title)
                    .font(Macaron.body(.subheadline))
                    .foregroundStyle(theme.text.color)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: Spacing.s)
                if let detail {
                    Text(detail)
                        .font(Macaron.body(.subheadline).monospacedDigit())
                        .foregroundStyle(theme.muted.color)
                        .contentTransition(.numericText())
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, Spacing.s)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background { if isCurrent { RoundedRectangle(cornerRadius: MacaronRadius.control, style: .continuous).fill(theme.hover.color) } }
            .contentShape(.rect)
        }
        .buttonStyle(LibraryPressStyle())
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }
}

/// How many cards come up on each day, as bars, today's in the accent.
struct ReviewForecast: View {
    let days: [(day: StudyDay, count: Int)]

    @Environment(\.macaron) private var theme

    private static let height: CGFloat = 84
    private static let least: CGFloat = 6

    /// How tall a bar is: a day with none has a line of one, so the days read
    /// as a row.
    static func height(of count: Int, most: Int) -> CGFloat {
        count == 0 ? 2 : max(height * CGFloat(count) / CGFloat(max(most, 1)), least)
    }

    static func name(of day: StudyDay, isToday: Bool, in calendar: Calendar = .current) -> String {
        guard !isToday else { return "Today" }
        return calendar.shortWeekdaySymbols[calendar.component(.weekday, from: day.start(in: calendar)) - 1]
    }

    var body: some View {
        let most = days.map(\.count).max() ?? 0
        HStack(alignment: .bottom, spacing: Spacing.xs) {
            ForEach(Array(days.enumerated()), id: \.element.day) { index, day in
                let name = Self.name(of: day.day, isToday: index == 0)
                VStack(spacing: Spacing.xs) {
                    Text("\(day.count)")
                        .font(Macaron.body(.caption2).monospacedDigit())
                        .foregroundStyle(theme.muted.color)
                        .opacity(day.count == 0 ? 0 : 1)
                        .contentTransition(.numericText())
                    RoundedRectangle(cornerRadius: min(MacaronRadius.control, Self.height(of: day.count, most: most) / 2), style: .continuous)
                        .fill((index == 0 ? theme.accent : Theme.mix(theme.accent, toward: theme.chrome, 0.68)).color)
                        .frame(height: Self.height(of: day.count, most: most))
                    Text(name)
                        .font(Macaron.body(.caption))
                        .foregroundStyle((index == 0 ? theme.text : theme.muted).color)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .frame(maxWidth: .infinity)
                .accessibilityElement()
                .accessibilityLabel("\(name), \(day.count == 1 ? "1 card" : "\(day.count) cards")")
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .frame(minHeight: Self.height + 40, alignment: .bottom)
        .accessibilityElement(children: .contain)
    }
}

/// The reminder: off until a person sets an hour, and asked for no sooner.
struct ReminderRow: View {
    let reminder: StudyReminder

    @Environment(\.macaron) private var theme
    @Environment(\.openURL) private var openURL
    @State private var isShown = false

    var body: some View {
        ReviewRow(icon: .timer, title: "Remind me", detail: reminder.isOn ? StudyReminder.words(for: reminder.minutes) : "Off") { isShown = true }
            .popover(isPresented: $isShown) {
                VStack(alignment: .leading, spacing: Spacing.m) {
                    Toggle(isOn: Binding { reminder.isOn } set: { reminder.turn($0) }) {
                        Text("Remind me").font(Macaron.body(.body)).foregroundStyle(theme.text.color)
                    }
                    .frame(minHeight: 44)
                    if reminder.isOn {
                        DatePicker("At", selection: Binding { reminder.time } set: { reminder.set($0) }, displayedComponents: .hourAndMinute)
                            .font(Macaron.body(.body))
                            .foregroundStyle(theme.text.color)
                            .frame(minHeight: 44)
                    }
                    Text(reminder.words)
                        .font(Macaron.body(.footnote))
                        .foregroundStyle(theme.muted.color)
                        .fixedSize(horizontal: false, vertical: true)
                    if reminder.isRefused, let settings = StudyReminder.settings {
                        SheetButton(title: "Open Settings", icon: .settings) { openURL(settings) }
                    }
                }
                .padding(Spacing.l)
                .frame(width: 300)
                .tint(theme.accent.color)
                .presentationBackground(theme.chrome.color)
                .presentationCompactAdaptation(.popover)
            }
    }
}
