import SwiftUI
import TNEditor
import TNModel

/// The colors a side tab or a tag comes in, in one row a finger can pick from.
struct LabelSwatches: View {
    let color: LabelColor
    let choose: (LabelColor) -> Void

    @Environment(\.macaron) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 0) {
            ForEach(LabelColor.all, id: \.self) { candidate in
                Button { choose(candidate) } label: {
                    Color.clear
                        .frame(width: 26, height: 26)
                        .modifier(KeycapFace(fill: candidate.paper(in: theme), style: .swatch, isHeld: candidate == color))
                        .animation(MacaronCurve.motion(MacaronCurve.control, reduced: reduceMotion), value: color)
                        .frame(minWidth: 44, maxWidth: .infinity, minHeight: 44)
                        .contentShape(.rect)
                }
                .buttonStyle(PressGive())
                .accessibilityLabel(candidate.name)
                .accessibilityAddTraits(candidate == color ? .isSelected : [])
            }
        }
    }
}

/// What can be changed about a side tab: its name and its color as they are
/// typed and picked, the page it stands at, and whether it is there at all.
/// The same in the card off the tab and on the document menu.
struct SideTabEditor: View {
    let editor: EditorViewModel
    let section: NotebookSection
    /// Once it is gone.
    let onDelete: () -> Void

    @State private var name: String
    @State private var isDeleting = false

    init(editor: EditorViewModel, section: NotebookSection, onDelete: @escaping () -> Void) {
        self.editor = editor
        self.section = section
        self.onDelete = onDelete
        _name = State(initialValue: section.tab.name)
    }

    /// The page being read can have it: another one, with no tab of its own.
    private var canMoveHere: Bool { section.first != editor.currentPageIndex && editor.sideTabHere == nil }

    var body: some View {
        VStack(alignment: .leading, spacing: ToolSettingsMetrics.gap) {
            MacaronField(prompt: "Name", name: "Side tab name", text: $name, height: 44, clears: true)
                .submitLabel(.done)
                // The tab says it as it is typed. An empty one changes nothing.
                .onChange(of: name) { _, name in editor.renameSideTab(section.id, to: name) }
            LabelSwatches(color: section.tab.color) { editor.recolorSideTab(section.id, to: $0) }
            MenuGroup {
                if canMoveHere {
                    MenuRow("Move to this page", symbol: .move, value: "Page \(editor.currentPageIndex + 1)") { editor.moveSideTabHere(section.id) }
                }
                MenuRow("Delete side tab", symbol: .trash, role: .destructive) { isDeleting = true }
            }
        }
        .alert("Delete “\(section.tab.name)”?", isPresented: $isDeleting) {
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive) {
                editor.removeSideTab(section.id)
                onDelete()
            }
        } message: {
            Text("The pages stay.")
        }
    }
}

/// A new side tab at the page being read.
struct NewSideTab: View {
    let editor: EditorViewModel
    let done: () -> Void

    @State private var name = ""
    @State private var color: LabelColor
    @FocusState private var isFocused: Bool
    @Environment(\.macaron) private var theme

    init(editor: EditorViewModel, done: @escaping () -> Void) {
        self.editor = editor
        self.done = done
        _color = State(initialValue: .next(after: editor.sections.map(\.tab.color)))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: ToolSettingsMetrics.gap) {
            MacaronField(prompt: "Name", name: "Side tab name", text: $name, height: 44)
                .focused($isFocused)
                .submitLabel(.done)
                .onSubmit(add)
            LabelSwatches(color: color) { color = $0 }
            Keycap(
                fill: theme.accent, size: CGSize(width: DocumentMenu.width - 2 * ToolSettingsMetrics.padding, height: 44),
                radius: ToolSettingsMetrics.groupRadius, isEnabled: EditorViewModel.sideTabName(name) != nil, action: add
            ) {
                Text("Add to page \(editor.currentPageIndex + 1)").font(Macaron.title(.subheadline))
            }
        }
        .task {
            // Once the page has slid in: the keyboard with it would move the
            // popover on its way.
            try? await Task.sleep(for: .milliseconds(350))
            isFocused = true
        }
    }

    private func add() {
        guard editor.addSideTab(named: name, color: color) != nil else { return }
        done()
    }
}

/// A side tab in a list: its color, its name, the page it stands at, and the
/// way to change it. The rest of the row goes there.
struct SideTabRow: View {
    let section: NotebookSection
    let isCurrent: Bool
    let canEdit: Bool
    let go: () -> Void
    let edit: () -> Void

    @Environment(\.macaron) private var theme

    var body: some View {
        HStack(spacing: 0) {
            Button(action: go) {
                HStack(spacing: Spacing.m) {
                    UnevenRoundedRectangle(bottomTrailingRadius: 5, topTrailingRadius: 5, style: .continuous)
                        .fill(section.tab.color.paper(in: theme).color)
                        .frame(width: 24, height: 16)
                        .accessibilityHidden(true)
                    Text(section.tab.name)
                        .font(Macaron.body(.subheadline))
                        .foregroundStyle(theme.text.color)
                        .lineLimit(1)
                    Spacer(minLength: Spacing.s)
                    MenuValue(text: "\(section.first + 1)", symbol: nil)
                }
                .padding(.leading, Spacing.m)
                .padding(.trailing, canEdit ? 0 : Spacing.m)
                .frame(minHeight: 44)
                .contentShape(.rect)
            }
            .buttonStyle(SettingsRowStyle())
            .accessibilityLabel(section.tab.name)
            .accessibilityValue("Page \(section.first + 1)")
            .accessibilityAddTraits(isCurrent ? .isSelected : [])
            if canEdit {
                Button(action: edit) {
                    IconView(.more)
                        .font(Macaron.body(.subheadline))
                        .foregroundStyle(theme.muted.color)
                        .frame(width: 44, height: 44)
                        .contentShape(.rect)
                }
                .buttonStyle(PressGive())
                .accessibilityLabel("Edit \(section.tab.name)")
            }
        }
        .background { if isCurrent { theme.heldWash } }
    }
}

/// The card off a tab that was held, or tapped on its own page.
struct SideTabCardView: View {
    let editor: EditorViewModel
    let card: EditorViewModel.SideTabCard

    @Environment(\.macaron) private var theme

    var body: some View {
        if let section = editor.sections.first(where: { $0.id == card.tab }) {
            VStack(alignment: .leading, spacing: ToolSettingsMetrics.gap) {
                Text("Side tab")
                    .font(Macaron.title(.subheadline))
                    .foregroundStyle(theme.text.color)
                    .frame(maxWidth: .infinity)
                    .accessibilityAddTraits(.isHeader)
                SideTabEditor(editor: editor, section: section) { editor.dismissSideTabCard() }
            }
            .padding(Spacing.xs)
            .ridesBubble(width: DocumentMenu.width - 2 * ToolSettingsMetrics.padding + 2 * Spacing.xs)
        }
    }
}
