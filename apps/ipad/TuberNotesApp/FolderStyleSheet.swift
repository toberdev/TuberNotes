import SwiftUI
import TNLibrary
import TNModel

/// What a folder's colors are called. The durable names are English
/// already, but a raw value is not a label. The symbols' names are in
/// `FolderSymbols`.
enum FolderStyleNames {
    static func color(_ color: FolderColor) -> String {
        switch color {
        case .neutral: "Default"
        case .red: "Red"
        case .orange: "Orange"
        case .yellow: "Yellow"
        case .green: "Green"
        case .blue: "Blue"
        case .purple: "Purple"
        case .pink: "Pink"
        }
    }
}

/// How a folder looks: the folder as it will be, its colors in a row under
/// its name, and every symbol by subject, with a field that finds one. A new
/// folder is named and made on the same sheet.
///
/// The sheet chooses and the store writes, once, when it is done: a look
/// tried and passed over is not a change to a library that syncs.
struct FolderStyleSheet: View {
    /// The folder being changed; nil for a new one.
    private let folder: String?
    private let opened: FolderDecoration
    private let apply: (String, FolderDecoration) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.macaron) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize

    @State private var name = ""
    @State private var color: FolderColor
    @State private var symbol: FolderSymbol
    @State private var query = ""
    @State private var isScrolled = false
    @FocusState private var isNaming: Bool
    /// A symbol's room, a finger's at least, growing with Larger Text.
    @ScaledMetric(relativeTo: .title2) private var cell: CGFloat = 56

    /// Eight symbols across, under the eight colors.
    private static let width: CGFloat = 540
    /// The folder, its colors and the field, then five rows of symbols and
    /// part of another, which says there are more.
    private static let height: CGFloat = 660
    private static let title: CGFloat = 60
    private static let field: CGFloat = 44
    private static let gap = Spacing.xs
    private static let margin = MacaronRadius.sheetInset
    private static let top = "top"

    /// A folder's look, opened on the one it has. One whose record can't be
    /// read opens on the plain look it is drawn with.
    init(customizing name: String, decoration: FolderDecoration?, apply: @escaping (FolderDecoration) -> Void) {
        self.init(folder: name, opened: decoration ?? .plain) { apply($1) }
    }

    /// A new folder's name and look.
    init(create: @escaping (String, FolderDecoration) -> Void) {
        self.init(folder: nil, opened: .plain, apply: create)
    }

    private init(folder: String?, opened: FolderDecoration, apply: @escaping (String, FolderDecoration) -> Void) {
        self.folder = folder
        self.opened = opened
        self.apply = apply
        _color = State(initialValue: opened.color)
        _symbol = State(initialValue: opened.symbol)
    }

    private var chosen: FolderDecoration { FolderDecoration(color: color, symbol: symbol) }

    var body: some View {
        VStack(spacing: 0) {
            header
            // What is chosen stays in sight over the symbols, until the text
            // is so large that they would have no room.
            if !typeSize.isAccessibilitySize { folderAndField.padding(.bottom, Spacing.m) }
            symbols.overlay(alignment: .top) {
                Rectangle().fill(theme.hairline).frame(height: Macaron.line).opacity(isScrolled ? 1 : 0)
                    .animation(MacaronCurve.fadeIn, value: isScrolled)
            }
        }
        .frame(minWidth: 0, idealWidth: Self.width, maxWidth: .infinity, idealHeight: Self.height)
        .background(theme.chrome.color)
        .presentationBackground(theme.chrome.color)
        .presentationCornerRadius(MacaronRadius.sheet)
        .presentationSizing(.fitted)
        .onAppear { isNaming = folder == nil }
    }

    // MARK: The top

    private var header: some View {
        ZStack {
            Text(folder == nil ? "New folder" : "Customize folder")
                .font(Macaron.title(.body))
                .foregroundStyle(theme.text.color)
                .lineLimit(1)
                .accessibilityAddTraits(.isHeader)
            HStack {
                Button { dismiss() } label: {
                    IconView(.close)
                        .font(Macaron.title(.subheadline))
                        .foregroundStyle(theme.muted.color)
                        .frame(width: 44, height: 44)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close")
                Spacer()
                LibraryActionButton(title: folder == nil ? "Create" : "Done", action: finish)
            }
            // The close's touch reaches past its glyph, so the glyph and
            // not the touch lines up with what is under it.
            .padding(.leading, Self.margin - Spacing.m)
            .padding(.trailing, Self.margin)
        }
        .frame(height: Self.title)
        .macaronDenseText()
    }

    private func finish() {
        dismiss()
        if folder == nil || chosen != opened { apply(name, chosen) }
    }

    private var folderAndField: some View {
        VStack(spacing: Spacing.m) {
            LibraryTray {
                LibraryTrayCard {
                    preview
                    Rectangle().fill(theme.hairline).frame(height: Macaron.line)
                    colors
                }
            }
            MacaronField(prompt: "Find a symbol", text: $query, symbol: .search, height: Self.field, clears: true)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
        }
        .padding(.horizontal, Self.margin)
    }

    /// The folder as the library shows it, its symbol on the same gray tile
    /// beside its name, and what the symbol is called, which a picture of an
    /// op amp doesn't say.
    private var preview: some View {
        HStack(spacing: Spacing.m) {
            LibraryFolderGlyph(decoration: chosen)
                .id(chosen)
                .transition(.opacity)
                .frame(width: 40, height: 40)
                .frame(width: 60, height: 60)
                .background {
                    RoundedRectangle(cornerRadius: MacaronRadius.control, style: .continuous).fill(theme.hover.color)
                }
                .animation(MacaronCurve.motion(MacaronCurve.control, reduced: reduceMotion), value: chosen)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                if let folder {
                    Text(verbatim: folder)
                        .font(Macaron.title(.body))
                        .foregroundStyle(theme.text.color)
                        .lineLimit(2)
                        .truncationMode(.middle)
                } else {
                    TextField("Name", text: $name, prompt: Text("New folder").foregroundStyle(theme.faint.color))
                        .font(Macaron.title(.body))
                        .foregroundStyle(theme.text.color)
                        .tint(theme.accent.color)
                        .submitLabel(.done)
                        .focused($isNaming)
                        .onSubmit(finish)
                        .accessibilityLabel("Name")
                }
                if symbol != .folder, let look = FolderSymbols.look(of: symbol) {
                    Text(look.name)
                        .font(Macaron.body(.footnote))
                        .foregroundStyle(theme.muted.color)
                        .contentTransition(.opacity)
                        .transition(.opacity)
                        .accessibilityHidden(true)
                }
            }
            .animation(MacaronCurve.motion(MacaronCurve.control, reduced: reduceMotion), value: symbol)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(Spacing.m)
        .contentShape(.rect)
        .onTapGesture { isNaming = folder == nil }
    }

    // MARK: The colors

    /// All in one row, or in two where the window is too narrow to give each
    /// a finger's room.
    private var colors: some View {
        ViewThatFits(in: .horizontal) {
            swatches(FolderColor.allCases[...])
            VStack(spacing: 0) {
                swatches(FolderColor.allCases.prefix(4))
                swatches(FolderColor.allCases.dropFirst(4))
            }
        }
        .padding(.horizontal, Spacing.xs)
        .padding(.vertical, Spacing.xs)
    }

    private func swatches(_ colors: ArraySlice<FolderColor>) -> some View {
        HStack(spacing: 0) {
            ForEach(colors, id: \.self) { candidate in
                Button { color = candidate } label: {
                    Color.clear
                        .frame(width: 30, height: 30)
                        .modifier(KeycapFace(fill: LibraryStyle.marker(candidate, in: theme), style: .swatch, isHeld: candidate == color))
                        .animation(MacaronCurve.motion(MacaronCurve.control, reduced: reduceMotion), value: color)
                        .frame(minWidth: 44, maxWidth: .infinity, minHeight: 52)
                        .contentShape(.rect)
                }
                .buttonStyle(PressGive())
                .accessibilityLabel(FolderStyleNames.color(candidate))
                .accessibilityAddTraits(candidate == color ? .isSelected : [])
            }
        }
    }

    // MARK: The symbols

    /// A run of symbols under a title, or under none for what was found.
    private struct Run: Identifiable {
        var title: String?
        let looks: [FolderSymbolLook]
        var id: String { title ?? "" }
    }

    private var isFinding: Bool { query.contains { !$0.isWhitespace } }

    private var runs: [Run] {
        if isFinding { return [Run(looks: FolderSymbols.found(for: query))] }
        let suggested = FolderSymbols.suggested(for: folder ?? name).prefix(Self.across)
        return (suggested.isEmpty ? [] : [Run(title: "Suggested", looks: Array(suggested))])
            + FolderSymbols.subjects.map { Run(title: $0.title, looks: $0.looks) }
    }

    /// How many a sheet at its full width has across, and so how many are
    /// suggested: one row.
    private static let across = 8

    private var symbols: some View {
        let runs = runs
        return ScrollViewReader { reader in
            ScrollView {
                VStack(spacing: Spacing.l) {
                    if typeSize.isAccessibilitySize { folderAndField.padding(.horizontal, -Self.margin) }
                    if isFinding, runs.allSatisfy(\.looks.isEmpty) {
                        MacaronNote(text: "No matching symbols").frame(maxWidth: .infinity).padding(.vertical, Spacing.xl).transition(.opacity)
                    } else {
                        grid(runs)
                    }
                }
                .padding(EdgeInsets(top: Spacing.xs, leading: Self.margin, bottom: Self.margin, trailing: Self.margin))
                .id(Self.top)
                .animation(MacaronCurve.motion(MacaronCurve.arrive, reduced: reduceMotion), value: runs.map { [$0.id] + $0.looks.map(\.symbol.rawValue) })
            }
            .scrollIndicatorsFlash(onAppear: true)
            .scrollDismissesKeyboard(.interactively)
            .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top > Spacing.xs } action: { isScrolled = $1 }
            // What is found begins at the top, and so does the whole list
            // once the field is emptied.
            .onChange(of: query) { reader.scrollTo(Self.top, anchor: .top) }
        }
    }

    private func grid(_ runs: [Run]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: cell), spacing: Self.gap)], alignment: .leading, spacing: Self.gap) {
            ForEach(runs) { run in
                Section {
                    // By its place as well as its name: one that stays where
                    // it was stays up, and any other fades out there and in
                    // at its new place, rather than crossing the rest.
                    ForEach(run.looks.enumerated().map { Spot(symbol: $1.symbol, place: $0) }, id: \.self) { spot in
                        button(run.looks[spot.place]).transition(.giveWay)
                    }
                } header: {
                    if let title = run.title {
                        MacaronHeading(text: title)
                            .accessibilityAddTraits(.isHeader)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.top, run.id == runs.first?.id ? 0 : Spacing.s)
                    }
                }
            }
        }
    }

    private struct Spot: Hashable {
        let symbol: FolderSymbol
        let place: Int
    }

    private func button(_ look: FolderSymbolLook) -> some View {
        let isChosen = look.symbol == symbol
        let shape = RoundedRectangle(cornerRadius: MacaronRadius.control, style: .continuous)
        return Button { symbol = look.symbol } label: {
            IconView(look.icon)
                .environment(\.iconMarker, .folder(color))
                .font(Macaron.body(.title2))
                .foregroundStyle(theme.text.color)
                .frame(maxWidth: .infinity, minHeight: cell)
                .background { shape.fill(theme.hover.color).opacity(isChosen ? 1 : 0) }
                .overlay { shape.strokeBorder(theme.ink.color, lineWidth: Macaron.heldRing).opacity(isChosen ? 1 : 0) }
                .animation(MacaronCurve.motion(MacaronCurve.control, reduced: reduceMotion), value: isChosen)
                .contentShape(.rect)
        }
        .buttonStyle(PressGive())
        .accessibilityLabel(look.name)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}
