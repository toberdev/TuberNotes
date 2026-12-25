import SwiftUI
import TNEditor
import TNModel

/// How the text tool types, and what with: font, size, weight, alignment
/// and colour, in a bubble off the text tool's cap. A choice restyles the selection in
/// an open box, or what the caret types next.
///
/// Flat, as every bubble is. A held choice is filled with the accent; a
/// held colour, which is its own fill, carries a check.
struct TextStylePopover: View {
    let editor: EditorViewModel

    @Environment(Workspace.self) private var workspace
    @Environment(\.macaron) private var theme
    @Environment(\.dismiss) private var dismiss
    /// More fonts was chosen: the Fonts place opens once this bubble is gone,
    /// since two cannot be up at once.
    @State private var wantsFonts = false
    /// The color menu is in this one's place.
    @State private var isChoosingColor = false

    var body: some View {
        if isChoosingColor {
            // It keeps its own margins, and not the bubble's round them.
            ColorPanel(editor: editor, use: .text, isInside: true) { isChoosingColor = false }.padding(-MacaronRadius.groupInset)
        } else if case .text(let style, let alignment) = editor.tool {
            VStack(alignment: .leading, spacing: Macaron.columnGap) {
                Picker("Typing", selection: Binding(get: { editor.palette.textMode }, set: { editor.setTextMode($0) })) {
                    ForEach(TextMode.allCases, id: \.self) { mode in Text(mode.name).tag(mode) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                fontMenu(style.font)
                HStack(spacing: Macaron.rowGap) {
                    ForEach(TextPreset.sizes, id: \.self) { size in
                        selector("\(Int(size)) point", isHeld: size == style.size) {
                            restyle { $0.with(size: size) }
                        } label: {
                            Text(verbatim: "\(Int(size))").font(Macaron.title(.footnote))
                        }
                    }
                }
                HStack(spacing: Macaron.rowGap) {
                    selector("Bold", isHeld: style.bold) {
                        restyle { $0.with(bold: !$0.bold) }
                    } label: {
                        IconView(.bold).font(Macaron.body(.subheadline))
                    }
                    MacaronDivider()
                    ForEach(TNModel.TextAlignment.allCases, id: \.self) { choice in
                        selector(choice.name, isHeld: choice == alignment) {
                            align(choice)
                        } label: {
                            IconView(choice.symbol).font(Macaron.body(.subheadline))
                        }
                    }
                }
                // The toolbar's, and its own when it is not one of them, as the
                // page draws typed text.
                let toolbar = editor.colors.toolbar.map(\.color), own = editor.tool.held ?? .black
                ColorGrid(columns: 7) {
                    ForEach(toolbar + (toolbar.contains(own) ? [] : [own]), id: \.self) { color in
                        let isHeld = color == own
                        Button { restyle { $0.with(color: color.rgba) } } label: { ColorCell(color: editor.shows(color).rgba, isHeld: isHeld) }
                            .buttonStyle(PressGive())
                            .accessibilityLabel(Text(verbatim: color.spoken))
                            .accessibilityAddTraits(isHeld ? .isSelected : [])
                    }
                    PanelButton(name: "Colors", icon: .palette) { isChoosingColor = true }
                }
                .padding(.leading, -Spacing.s)
            }
            .onDisappear { if wantsFonts { editor.askForFonts() } }
        }
    }

    /// The system's four faces, then the fonts added, then the way to more.
    /// One the iPad lacks says so, and the way to more offers it.
    private func fontMenu(_ held: TextFont) -> some View {
        Menu {
            Picker("Font", selection: Binding(get: { held }, set: { font in restyle { $0.with(font: font) } })) {
                ForEach(TextFont.builtIn, id: \.self) { Text($0.name).tag($0) }
            }
            .pickerStyle(.inline)
            .labelsHidden()
            let isOther = held.isHere && !TextFont.builtIn.contains(held) && !editor.fonts.contains(held)
            let own = isOther ? editor.fonts + [held] : editor.fonts
            if !own.isEmpty {
                Picker("Added fonts", selection: Binding(get: { held }, set: { font in restyle { $0.with(font: font) } })) {
                    ForEach(own, id: \.self) { Text($0.name).tag($0) }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            }
            if !held.isHere {
                // A toggle for its check: it is the font held all the same.
                Toggle(isOn: Binding(get: { true }, set: { _ in moreFonts() })) {
                    Text(held.name)
                    Text("Not on this iPad")
                }
            }
            Button("More fonts\u{2026}", action: moreFonts)
        } label: {
            HStack {
                Text("Font").foregroundStyle(theme.text.color)
                Spacer(minLength: Macaron.columnGap)
                Text(held.name).foregroundStyle(theme.muted.color).lineLimit(1)
                IconView(.choose).font(Macaron.body(.caption)).foregroundStyle(theme.muted.color)
            }
            .font(Macaron.body(.subheadline))
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
    }

    private func moreFonts() {
        wantsFonts = true
        dismiss()
    }

    private func selector<Label: View>(
        _ name: String,
        isHeld: Bool,
        action: @escaping () -> Void,
        @ViewBuilder label: @escaping () -> Label
    ) -> some View {
        Button(action: action) {
            FlatChip(isHeld: isHeld, label: label)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityAddTraits(isHeld ? .isSelected : [])
    }

    // Each reads the tool again at the tap, as the bar's swatches and
    // widths do: another tool can be taken in the same turn, and the editor
    // traps on a style for a tool that types nothing.

    /// The style in hand, changed by `change`.
    func restyle(_ change: (TextStyle) -> TextStyle) {
        guard case .text(let style, _) = editor.tool else { return }
        editor.setTextStyle(change(style))
    }

    func align(_ alignment: TNModel.TextAlignment) {
        guard case .text = editor.tool else { return }
        editor.setTextAlignment(alignment)
    }
}

private extension TextMode {
    var name: String {
        switch self {
        case .free: "Where you tap"
        case .page: "Down the page"
        case .markdown: "Markdown"
        }
    }
}

private extension TNModel.TextAlignment {
    var symbol: Icon {
        switch self {
        case .leading: .alignLeft
        case .center: .alignCenter
        case .trailing: .alignRight
        }
    }

    var name: String {
        switch self {
        case .leading: "Align left"
        case .center: "Center"
        case .trailing: "Align right"
        }
    }
}
