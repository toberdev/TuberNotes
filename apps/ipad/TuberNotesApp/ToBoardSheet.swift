import SwiftUI
import TNLibrary
import TNModel

/// A notebook a whiteboard may be made from: what the dialog that asks is
/// about.
struct BoardRequest: Identifiable, Equatable {
    let id: NotebookID
    let name: String
    let folder: String
    let pages: PagesToLayOut
}

/// Turning a notebook into a whiteboard: how its pages lie there, and how many
/// boards that takes. It goes away as the making begins, which shows at the
/// foot of the screen as an import does, with the way to stop it.
struct ToBoardSheet: View {
    let request: BoardRequest
    let make: (PagesLayout) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.macaron) private var theme
    @Environment(\.dynamicTypeSize) private var typeSize

    @State private var layout: PagesLayout
    /// What it says, measured; until then the sheet asks what it says itself, so
    /// it doesn't come in at another height and change.
    @State private var height: CGFloat?

    private static let width: CGFloat = 520
    private static let margin = MacaronRadius.sheetInset

    init(request: BoardRequest, make: @escaping (PagesLayout) -> Void) {
        self.request = request
        self.make = make
        // A few pages are read along; more of them are seen at once in a grid.
        _layout = State(initialValue: request.pages.sizes.count <= 4 ? .row : .grid)
    }

    var body: some View {
        ScrollView {
            content.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(minWidth: 0, idealWidth: Self.width, maxWidth: .infinity, idealHeight: height)
        .background(theme.chrome.color)
        .presentationBackground(theme.chrome.color)
        .presentationCornerRadius(MacaronRadius.sheet)
        .presentationSizing(.fitted)
        .presentationDetents([height.map { .height($0) } ?? .medium])
    }

    /// All of it but the sheet it is on.
    var content: some View {
        VStack(alignment: .leading, spacing: Spacing.l) {
            VStack(alignment: .leading, spacing: Spacing.s) {
                Text("Turn \(request.name) into a whiteboard?")
                    .font(Macaron.title(.body))
                    .foregroundStyle(theme.text.color)
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .accessibilityAddTraits(.isHeader)
                Text(words)
                    .font(Macaron.body(.subheadline))
                    .foregroundStyle(theme.muted.color)
                    .contentTransition(.opacity)
                    .fixedSize(horizontal: false, vertical: true)
            }
            // Side by side, or one over the other where the words need the room.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Spacing.m) {
                    heading.fixedSize()
                    Spacer(minLength: 0)
                    choices
                }
                VStack(alignment: .leading, spacing: Spacing.s) {
                    heading
                    choices
                }
            }
            actions
        }
        .padding(Self.margin)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var heading: some View {
        Text("Lay pages out")
            .font(Macaron.body(.subheadline))
            .foregroundStyle(theme.text.color)
    }

    private var choices: some View {
        Picker("Lay pages out", selection: $layout) {
            ForEach(PagesLayout.allCases, id: \.self) { Text($0.title).tag($0) }
        }
        .pickerStyle(.segmented)
        .controlSize(.large)
        .frame(minWidth: 240, idealWidth: 264, maxWidth: 264, minHeight: 44)
    }

    @ViewBuilder private var actions: some View {
        let cancel = SheetButton(title: "Cancel", isPrimary: false) { dismiss() }
        let go = SheetButton(title: "Make whiteboard", icon: .whiteboard) {
            dismiss()
            make(layout)
        }
        if typeSize.isAccessibilitySize {
            VStack(spacing: Spacing.s) {
                go
                cancel
            }
        } else {
            HStack(spacing: Spacing.m) {
                cancel
                go
            }
        }
    }

    private var words: String { Self.words(for: request.pages, as: layout) }

    static func words(for pages: PagesToLayOut, as layout: PagesLayout) -> String {
        let count = pages.sizes.count, boards = PagesOnBoard.boards(for: pages.sizes, as: layout)
        let most = boards.map(\.pages.count).max() ?? count
        var words = if count == 1 {
            "The page goes on one board. Your notebook stays as it is."
        } else if boards.count == 1 {
            "The \(count) pages go on one board. Your notebook stays as it is."
        } else {
            "The \(count) pages go on \(boards.count) boards, up to \(most) on each. Your notebook stays as it is."
        }
        if pages.recordings > 0 { words += pages.recordings == 1 ? " Its recording stays there." : " Its \(pages.recordings) recordings stay there." }
        return words
    }
}

extension PagesLayout {
    var title: String {
        switch self {
        case .row: "Row"
        case .grid: "Grid"
        case .column: "Column"
        }
    }
}

/// One of a small dialog's two buttons, each as wide as there is room for.
struct SheetButton: View {
    let title: String
    var icon: Icon?
    var isPrimary = true
    let action: () -> Void

    @Environment(\.macaron) private var theme

    var body: some View {
        Button(action: action) {
            HStack(spacing: Spacing.s) {
                if let icon { IconView(icon).font(Macaron.title(.subheadline)) }
                Text(title)
                    .font(Macaron.title(.subheadline))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .foregroundStyle(isPrimary ? theme.label(on: theme.ink).color : theme.text.color)
            .environment(\.iconMarker, isPrimary ? .line : .accent)
            .padding(.horizontal, Spacing.m)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background {
                Capsule().fill((isPrimary ? theme.ink : theme.chrome).color)
                    .overlay { if !isPrimary { Capsule().strokeBorder(theme.edge, lineWidth: Macaron.line) } }
            }
            .contentShape(.capsule)
        }
        .buttonStyle(PressGive())
    }
}

/// One word to tap in a sheet, in the accent: what is tapped is a finger's
/// size, however short the word.
struct SheetWord: View {
    let title: String
    var role: ButtonRole?
    let action: () -> Void

    @Environment(\.macaron) private var theme
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(role: role, action: action) {
            Text(title)
                .font(Macaron.title(.subheadline))
                // macaron: one-off the system's destructive red, as its own menus have it.
                .foregroundStyle(role == .destructive ? .red : theme.accent.color)
                .opacity(isEnabled ? 1 : 0.4)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(.rect)
        }
        .buttonStyle(PressGive())
    }
}
