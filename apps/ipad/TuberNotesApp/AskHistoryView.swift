import SwiftUI
import TNAssistant
import TNModel

/// The chats that are kept, newest first and by when they last went on: a
/// field to find one, a tap to go on with it, and a way to name one or take it
/// out.
struct AskHistoryView: View {
    let history: ChatHistory
    /// The chat this tab is on, which has its mark.
    let current: UUID
    let onOpen: (UUID) -> Void

    @Environment(\.macaron) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var query = ""
    @State private var renaming: AskChatEntry?
    @State private var name = ""

    var body: some View {
        VStack(spacing: Spacing.s) {
            if !history.shown.isEmpty {
                MacaronField(prompt: "Search chats", text: $query, symbol: .search)
                    .padding(.horizontal, Spacing.m)
                    .padding(.top, Spacing.m)
            }
            if groups.isEmpty {
                Text(history.shown.isEmpty ? "No chats yet" : "No chats found")
                    .font(Macaron.body(.subheadline))
                    .foregroundStyle(theme.muted.color)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(groups, id: \.title) { group in
                            Text(group.title)
                                .font(Macaron.title(.caption))
                                .foregroundStyle(theme.muted.color)
                                .padding(.horizontal, Spacing.l)
                                .padding(.top, Spacing.m)
                                .padding(.bottom, Spacing.xxs)
                            ForEach(group.entries) { entry in row(entry) }
                        }
                    }
                    .padding(.bottom, Spacing.s)
                    .animation(MacaronCurve.motion(MacaronCurve.arrive, reduced: reduceMotion), value: history.shown.map(\.id))
                }
                .scrollIndicators(.hidden)
            }
            if history.deleted != nil {
                HStack(spacing: Spacing.s) {
                    Text("Chat deleted")
                        .font(Macaron.body(.subheadline))
                        .foregroundStyle(theme.text.color)
                    Spacer(minLength: Spacing.s)
                    MacaronButton(title: "Undo") { history.putBack() }
                }
                .padding(.leading, Spacing.l)
                .padding([.trailing, .bottom], Spacing.m)
                .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(MacaronCurve.motion(MacaronCurve.arrive, reduced: reduceMotion), value: history.deleted?.id)
        // With none, no taller than the words that say so.
        .frame(width: Self.size.width, height: history.shown.isEmpty && history.deleted == nil ? Self.emptyHeight : Self.size.height)
        .clipped()
        .onDisappear { history.finishDeleting() }
        .alert("Rename chat", isPresented: Binding { renaming != nil } set: { if !$0 { renaming = nil } }, presenting: renaming) { entry in
            TextField("Name", text: $name)
            Button("Cancel", role: .cancel) {}
            Button("Rename") { history.retitle(entry.id, to: name) }
        }
    }

    private static let size = CGSize(width: 320, height: 420)
    private static let emptyHeight: CGFloat = 96

    private func row(_ entry: AskChatEntry) -> some View {
        Button { onOpen(entry.id) } label: {
            HStack(spacing: Spacing.s) {
                Text(entry.title)
                    .font(Macaron.body(.subheadline))
                    .foregroundStyle(theme.text.color)
                    .lineLimit(1)
                Spacer(minLength: Spacing.s)
                if entry.id == current {
                    IconView(.check)
                        .font(Macaron.title(.footnote))
                        .foregroundStyle(theme.muted.color)
                        .accessibilityLabel("Open now")
                }
            }
            .padding(.horizontal, Spacing.l)
            .frame(minHeight: 44)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("Rename", icon: .rename) { beginRenaming(entry) }
            Button("Delete", icon: .trash, role: .destructive) { history.remove(entry.id) }
        }
        .accessibilityAction(named: "Rename") { beginRenaming(entry) }
        .accessibilityAction(named: "Delete") { history.remove(entry.id) }
    }

    private func beginRenaming(_ entry: AskChatEntry) {
        name = entry.title
        renaming = entry
    }

    private var groups: [(title: String, entries: [AskChatEntry])] {
        Self.groups(history.matching(query), now: .now)
    }

    /// Today, Yesterday, the last seven days, and the rest.
    static func groups(_ entries: [AskChatEntry], now: Date, calendar: Calendar = .current) -> [(title: String, entries: [AskChatEntry])] {
        let today = calendar.startOfDay(for: now)
        func days(_ entry: AskChatEntry) -> Int {
            calendar.dateComponents([.day], from: calendar.startOfDay(for: entry.updated), to: today).day ?? 0
        }
        let named = Dictionary(grouping: entries) { entry in
            switch days(entry) {
            case ...0: 0
            case 1: 1
            case 2...7: 2
            default: 3
            }
        }
        return ["Today", "Yesterday", "Previous 7 days", "Earlier"].enumerated().compactMap { index, title in
            named[index].map { (title, $0) }
        }
    }
}
