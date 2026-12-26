import SwiftUI
import TNLibrary
import TNModel

/// What imports brought in differently, a notebook to a row, and what they
/// refused. A tap opens the notebook at the first page concerned. The rows
/// are made as they are reached: a whole GoodNotes library may be here.
struct ImportDifferencesPage: View {
    @Environment(Workspace.self) private var workspace
    @Environment(\.macaron) private var theme
    @State private var isClearing = false

    private var differences: ImportDifferences { workspace.library.importDifferences }

    var body: some View {
        let missing = differences.listed.filter { $0.notebook.isMissingSomething }
        let changed = differences.listed.filter { !$0.notebook.isMissingSomething }
        SettingsPageBody(title: Self.title) {
            group("Couldn't be imported", differences.refusals) { refusal in
                ImportRow(symbol: .importFile, name: refusal.name, folder: refusal.folder, lines: [refusal.reason])
                    .removable { await differences.remove(refusal: refusal.id) }
            }
            group("Something's missing", missing, row: row)
            group("Looks different", changed, row: row)
            if differences.count > 0 {
                SettingsTrayGroup {
                    SettingsButtonRow(title: "Clear list", role: .destructive) { isClearing = true } accessory: { EmptyView() }
                }
            } else {
                MacaronNote(text: "Nothing's different").padding(.leading, MacaronRadius.trayInset + SettingsMetrics.rowInset)
            }
        }
        .confirmationDialog("Clear this list?", isPresented: $isClearing, titleVisibility: .visible) {
            Button("Clear list", role: .destructive) { Task { await differences.removeAll() } }
        } message: {
            Text("Your notebooks stay as they are.")
        }
        .task { await differences.refresh() }
    }

    static let title = "What's different"

    private func row(_ listed: ImportDifferences.Listed) -> some View {
        Button {
            workspace.isSettingsShown = false
            Task { await workspace.open(listed.id, at: listed.notebook.differences.lazy.compactMap(\.page).first) }
        } label: {
            ImportRow(
                symbol: listed.item.document == .whiteboard ? .whiteboard : .notebook, name: listed.item.name, folder: listed.item.parentPath,
                lines: listed.notebook.differences.map { $0.words(onBoards: listed.item.document == .whiteboard) }, opens: true
            )
        }
        .buttonStyle(SettingsRowStyle())
        .removable { await differences.remove(notebook: listed.id) }
    }

    /// A tray as Settings' others are, but for its rows, which are drawn only
    /// once they are on the screen.
    @ViewBuilder private func group<Item: Identifiable>(_ title: String, _ items: [Item], @ViewBuilder row: @escaping (Item) -> some View) -> some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: SettingsMetrics.labelGap) {
                Text("\(title) (\(items.count.formatted()))")
                    .font(Macaron.title(.footnote))
                    .foregroundStyle(theme.muted.color)
                    .padding(.leading, MacaronRadius.trayInset + SettingsMetrics.rowInset)
                    .accessibilityAddTraits(.isHeader)
                SettingsTray {
                    LazyVStack(spacing: 0) {
                        ForEach(items) { item in
                            if item.id != items.first?.id {
                                Rectangle().fill(theme.hairline).frame(height: Macaron.line).padding(.leading, SettingsMetrics.rowInset)
                            }
                            row(item)
                        }
                    }
                }
            }
        }
    }
}

/// A notebook or a file, the folder it is in, and a line for each way it is
/// different.
private struct ImportRow: View {
    let symbol: Icon
    let name: String
    let folder: String
    let lines: [String]
    var opens = false

    @Environment(\.macaron) private var theme
    @ScaledMetric(relativeTo: .body) private var glyph = SettingsMetrics.glyph

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.m) {
            IconView(symbol)
                .font(Macaron.body(.body))
                .frame(width: glyph)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Spacing.xs) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(name)
                        .font(Macaron.body(.body))
                    if !folder.isEmpty {
                        Text(folder.replacing("/", with: " / "))
                            .font(Macaron.body(.footnote))
                            .foregroundStyle(theme.muted.color)
                    }
                }
                ForEach(lines, id: \.self) { line in
                    Text(line).font(Macaron.body(.subheadline))
                }
            }
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            if opens { SettingsChevron() }
        }
        .foregroundStyle(theme.text.color)
        .padding(.horizontal, SettingsMetrics.rowInset)
        .padding(.vertical, Spacing.m)
        .frame(minHeight: SettingsMetrics.row)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

private extension View {
    /// Takes the row off the list, from a long press or VoiceOver's actions.
    func removable(_ remove: @escaping @MainActor () async -> Void) -> some View {
        contextMenu { Button("Remove from list", icon: .remove) { Task { await remove() } } }
            .accessibilityAction(named: "Remove from list") { Task { await remove() } }
    }
}

extension ImportFindings.Notebook {
    var isMissingSomething: Bool { differences.contains { $0.kind.isMissing } }
}

extension ImportDifference {
    /// The difference as the list says it, how many of them and what became
    /// of them.
    func words(onBoards: Bool) -> String {
        func said(_ one: String, _ many: String) -> String { count == 1 ? "1 \(one)" : "\(count.formatted()) \(many)" }
        return switch kind {
        case .lines: said("line was left out", "lines were left out")
        case .pictures: said("picture was left out", "pictures were left out")
        case .text: said("text box was left out", "text boxes were left out")
        case .things: said("thing couldn't be read", "things couldn't be read")
        case .papers: said("page came in without its paper", "pages came in without their paper")
        case .recordings: said("recording was left out: its audio is missing or damaged", "recordings were left out: their audio is missing or damaged")
        case .outline: said("outline entry was left out", "outline entries were left out")
        case .changes: said("page may look different or be out of order", "pages may look different or be out of order")
        case .grounds: said("board came in without its background", "boards came in without their background")
        case .colors: said("board came in white", "boards came in white")
        case .sizes where onBoards: said("board was made smaller to fit", "boards were made smaller to fit")
        case .sizes: said("page was resized to fit", "pages were resized to fit")
        case .dashes: said("dashed line came in solid", "dashed lines came in solid")
        case .pencil: said("pencil line came in without its texture", "pencil lines came in without their texture")
        case .links: said("link doesn't open here", "links don't open here")
        case .unaligned: said("board's background isn't lined up with its writing", "boards' backgrounds aren't lined up with their writing")
        }
    }
}
