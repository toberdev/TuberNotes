import SwiftUI
import TNEditor
import TNModel

/// How large a new table is: a finger on the squares says how many rows and
/// columns, and lifting makes it. Larger ones are made larger on the page,
/// where a row is one tap.
struct TablePicker: View {
    let editor: EditorViewModel
    /// The one under the finger; before that, the one most tables begin as.
    @State private var size = Size(rows: 4, columns: 3)
    @State private var isPicking = false

    @Environment(\.dismiss) private var dismiss
    @Environment(\.macaron) private var theme

    struct Size: Equatable {
        var rows: Int
        var columns: Int

        var words: String { "\(rows) \(rows == 1 ? "row" : "rows"), \(columns) \(columns == 1 ? "column" : "columns")" }
    }

    static let most = Size(rows: 8, columns: 6)
    /// A square with the room round it, which is a fingertip's.
    static let square: CGFloat = 44
    private static let gap = Spacing.xs
    static let grid = CGSize(width: CGFloat(most.columns) * square, height: CGFloat(most.rows) * square)

    /// The table whose far corner is at `point` of the squares. Nil well past
    /// them, which is a finger gone away to pick none.
    static func size(at point: CGPoint) -> Size? {
        guard CGRect(origin: .zero, size: grid).insetBy(dx: -square, dy: -square).contains(point) else { return nil }
        return Size(
            rows: min(max(Int(point.y / square) + 1, 1), most.rows), columns: min(max(Int(point.x / square) + 1, 1), most.columns)
        )
    }

    var body: some View {
        VStack(spacing: Spacing.m) {
            VStack(spacing: Spacing.xxs) {
                Text("Table")
                    .font(Macaron.title(.subheadline))
                    .foregroundStyle(theme.text.color)
                Text(size.words)
                    .font(Macaron.body(.footnote).monospacedDigit())
                    .foregroundStyle(theme.muted.color)
                    .contentTransition(.identity)
            }
            .padding(.top, Spacing.xs)
            squares
        }
        .padding(Spacing.m)
        .fixedSize()
    }

    private var squares: some View {
        Canvas { context, _ in
            for row in 0..<Self.most.rows {
                for column in 0..<Self.most.columns {
                    let rect = CGRect(x: CGFloat(column) * Self.square, y: CGFloat(row) * Self.square, width: Self.square, height: Self.square)
                        .insetBy(dx: Self.gap / 2, dy: Self.gap / 2)
                    let path = Path(roundedRect: rect, cornerRadius: MacaronRadius.tile, style: .continuous)
                    let isIn = row < size.rows && column < size.columns
                    context.fill(path, with: .color(isIn ? theme.accent.color.opacity(isPicking ? 0.32 : 0.2) : theme.text.color.opacity(0.05)))
                    context.stroke(path, with: .color(isIn ? theme.accent.color.opacity(0.7) : theme.text.color.opacity(0.14)), lineWidth: Macaron.line)
                }
            }
        }
        .frame(width: Self.grid.width, height: Self.grid.height)
        .contentShape(.rect)
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { drag in
                    guard let picked = Self.size(at: drag.location) else {
                        isPicking = false
                        return
                    }
                    isPicking = true
                    if picked != size { size = picked }
                }
                .onEnded { drag in
                    isPicking = false
                    if let picked = Self.size(at: drag.location) { insert(picked) }
                }
        )
        .sensoryFeedback(.selection, trigger: size)
        .accessibilityRepresentation {
            VStack {
                Stepper("Rows", value: $size.rows, in: 1...TableLayer.mostRows)
                Stepper("Columns", value: $size.columns, in: 1...TableLayer.mostColumns)
                Button("Insert table") { insert(size) }
            }
        }
        // A name for all of the squares, and not for each thing that says them.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("Table size")
    }

    private func insert(_ size: Size) {
        dismiss()
        editor.insertTable(rows: size.rows, columns: size.columns)
    }
}

extension View {
    /// Table's squares off this view, while the workspace asks for them.
    func tablePicker(for editor: EditorViewModel) -> some View { modifier(TablePickerPopover(editor: editor)) }
}

private struct TablePickerPopover: ViewModifier {
    let editor: EditorViewModel
    @Environment(Workspace.self) private var workspace

    func body(content: Content) -> some View {
        content.frostedPopover(isPresented: Binding {
            workspace.isPickingTable && workspace.activeTabID == editor.notebookID
        } set: { if !$0 { workspace.isPickingTable = false } }) { TablePicker(editor: editor) }
    }
}
