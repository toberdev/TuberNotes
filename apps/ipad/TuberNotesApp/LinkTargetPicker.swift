import SwiftUI
import TNEditor
import TNModel

/// Where a link goes: a page, picked by its picture, or a web page or an
/// email, typed into the one field over them. The field finds pages too, by
/// number, bookmark or section.
///
/// The same sheet edits a link that is there: the page it goes to is ringed,
/// and it can be taken off.
///
/// An address goes on the page as words that open it, which is what the
/// format has for one. A whiteboard takes no typed text, so its links go to
/// pages alone.
///
/// Open notebooks only, read from `Workspace.tabs`. A closed notebook would
/// mean reading its index behind a folder picker, and a link this build
/// cannot follow back is not worth minting: following is already built for
/// both scopes, and a notebook the reader is holding is the one they can
/// point at.
struct LinkTargetPicker: View {
    let workspace: Workspace
    let editor: EditorViewModel
    /// The link being changed; nil for a new one.
    private let editing: LinkEditing?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.macaron) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var query = ""
    @State private var words = ""
    /// The notebook whose pages are shown.
    @State private var notebook: NotebookID
    /// The room across the sheet, which a narrow window has less of.
    @State private var width = Self.width
    @State private var isScrolled = false
    @FocusState private var isNaming: Bool

    /// Four pictures across, each as wide as the side panel's.
    private static let width: CGFloat = 4 * card + 3 * gap + 2 * margin
    private static let card: CGFloat = 116
    /// The narrowest a picture gets before there is one less across.
    private static let smallest: CGFloat = 92
    private static let gap = Spacing.l
    private static let margin = MacaronRadius.sheetInset
    /// What is said under a picture: its number, and a line of its title.
    private static let caption: CGFloat = 24
    private static let title: CGFloat = 60
    private static let field: CGFloat = 44
    private static let top = "top"
    /// Tall enough for the pages in it, up to three rows and part of another,
    /// which says there are more.
    private static let tallest: CGFloat = 800

    init(workspace: Workspace, editor: EditorViewModel, editing: LinkEditing? = nil) {
        self.workspace = workspace
        self.editor = editor
        self.editing = editing
        var shown = editor.notebookID
        if case .externalPage(let held, _)? = editing?.target, workspace.app.tabs.contains(where: { $0.id == held }), workspace.library.locks.mayShow(held) { shown = held }
        _notebook = State(initialValue: shown)
    }

    var body: some View {
        VStack(spacing: 0) {
            // Solid, not the system's glass: white pages passing under that
            // after dark are a gray haze behind the field.
            header.overlay(alignment: .bottom) {
                Rectangle().fill(theme.hairline).frame(height: Macaron.line).opacity(isScrolled ? 1 : 0)
                    .animation(MacaronCurve.fadeIn, value: isScrolled)
            }
            pages
        }
        // As wide as the window lets it be, however wide the pictures in it
        // are, and measured from there: they are laid out by it.
        .frame(minWidth: 0, idealWidth: Self.width, maxWidth: .infinity, idealHeight: height)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .background(theme.chrome.color)
        .presentationBackground(theme.chrome.color)
        .presentationCornerRadius(MacaronRadius.sheet)
        .presentationSizing(.fitted)
    }

    private var pages: some View {
        let found = found
        return ScrollViewReader { reader in
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.xl) {
                    if let address { offer(address).transition(.appear(reduced: reduceMotion)) }
                    if let lost { MacaronNote(text: lost) }
                    if found.isEmpty {
                        if let nothing { MacaronNote(text: nothing).frame(maxWidth: .infinity).padding(.vertical, Spacing.xl).transition(.opacity) }
                    } else {
                        grid(found).transition(.opacity)
                    }
                }
                .padding(EdgeInsets(top: Spacing.s, leading: Self.margin, bottom: Self.margin, trailing: Self.margin))
                .id(Self.top)
                .animation(MacaronCurve.motion(MacaronCurve.arrive, reduced: reduceMotion), value: found.map(\.id))
                .animation(MacaronCurve.motion(MacaronCurve.arrive, reduced: reduceMotion), value: address)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollIndicatorsFlash(onAppear: true)
            .scrollDismissesKeyboard(.interactively)
            .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top > Spacing.s } action: { isScrolled = $1 }
            .onAppear { show(in: reader) }
            .onChange(of: notebook) { show(in: reader) }
            // What is found begins at the top, and a field emptied is back
            // where it was.
            .onChange(of: query) {
                if query.isEmpty { show(in: reader) } else { reader.scrollTo(Self.top, anchor: .top) }
            }
        }
    }

    // MARK: The top

    private var header: some View {
        VStack(spacing: Spacing.m) {
            ZStack {
                Text(editing == nil ? "Link to" : "Edit link")
                    .font(Macaron.title(.body))
                    .foregroundStyle(theme.text.color)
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
                    if let editing {
                        LibraryActionButton(title: "Remove link", isPrimary: false) {
                            dismiss()
                            editor.remove(editing)
                        }
                    }
                }
                // The close's touch reaches past its glyph, so the glyph and
                // not the touch lines up with what is under it.
                .padding(.leading, Self.margin - Spacing.m)
                .padding(.trailing, Self.margin)
            }
            .frame(height: Self.title)
            .padding(.bottom, -Spacing.m)
            MacaronField(prompt: prompt, text: $query, symbol: address == nil ? .search : .web, height: Self.field, clears: true)
                .keyboardType(.webSearch)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.go)
                .onSubmit(submit)
                .padding(.horizontal, Self.margin)
            if tabs.count > 1 { notebooks }
        }
        .padding(.bottom, Spacing.s)
    }

    private var prompt: String {
        editor.isWhiteboard ? "Find a board or page" : "Find a page or enter a web address"
    }

    /// The open notebooks, this one first.
    private var notebooks: some View {
        ScrollViewReader { reader in
            ScrollView(.horizontal) {
                GlassTrack {
                    ForEach(tabs) { tab in
                        GlassSegment(title: tab.name, isChosen: tab.id == notebook) {
                            withAnimation(MacaronCurve.motion(MacaronCurve.arrive, reduced: reduceMotion)) { notebook = tab.id }
                        }
                        .id(tab.id)
                    }
                }
                .padding(.horizontal, Self.margin)
                .frame(minHeight: 44)
            }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            .frame(maxWidth: .infinity, alignment: .leading)
            .onAppear { reader.scrollTo(notebook) }
        }
    }

    // MARK: An address

    private var address: WebAddress? { editor.isWhiteboard ? nil : WebAddress(typed: query) }

    /// The address typed, where it goes, and the words to put on the page
    /// for it, which are the address unless others are given.
    private func offer(_ address: WebAddress) -> some View {
        SettingsTrayGroup {
            HStack(spacing: Spacing.m) {
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text(verbatim: address.place)
                        .font(Macaron.title(.body))
                        .foregroundStyle(theme.text.color)
                        .lineLimit(1)
                        .truncationMode(.head)
                    if address.whole != address.place {
                        Text(verbatim: address.whole)
                            .font(Macaron.body(.footnote))
                            .foregroundStyle(theme.muted.color)
                            .lineLimit(2)
                            .truncationMode(.middle)
                    }
                }
                .accessibilityElement(children: .combine)
                Spacer(minLength: 0)
                LibraryActionButton(title: editing == nil ? "Add link" : "Save") { add(address) }
            }
            .padding(.horizontal, SettingsMetrics.rowInset)
            .padding(.vertical, Spacing.m)
            HStack(spacing: Spacing.m) {
                Text("Text")
                    .font(Macaron.body(.body))
                    .foregroundStyle(theme.text.color)
                TextField("Text", text: $words, prompt: Text(verbatim: typed).foregroundStyle(theme.faint.color))
                    .font(Macaron.body(.body))
                    .foregroundStyle(theme.text.color)
                    .tint(theme.accent.color)
                    .multilineTextAlignment(.trailing)
                    .submitLabel(.done)
                    .onSubmit { add(address) }
                    .focused($isNaming)
            }
            .padding(.horizontal, SettingsMetrics.rowInset)
            .frame(minHeight: SettingsMetrics.row)
            .contentShape(.rect)
            .onTapGesture { isNaming = true }
        }
    }

    private var typed: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func add(_ address: WebAddress) {
        dismiss()
        // An address with no words of its own reads as it was typed.
        let said = words.contains { !$0.isWhitespace } ? words : typed
        Task {
            if let editing { await editor.replace(editing, with: address, saying: said) } else { await editor.addLink(to: address, saying: said) }
        }
    }

    // MARK: The pages

    /// This notebook first: most links point into the one the reader is
    /// already in. A `sorted` would not be stable, so the two halves are
    /// filtered and joined instead.
    private var tabs: [Workspace.Tab] {
        let mine = editor.notebookID
        // The pages of a locked one are looked at only from inside it.
        return workspace.app.tabs.filter { $0.id == mine } + workspace.app.tabs.filter { $0.id != mine && workspace.library.locks.mayShow($0.id) }
    }

    private var shown: EditorViewModel { workspace.app.tabs.first { $0.id == notebook }?.editor ?? editor }

    private var found: [LinkPage] {
        let shown = shown
        return LinkPage.found(for: query, in: shown.navigatorPages, outline: shown.guide.outline.rows, onWhiteboard: shown.isWhiteboard)
    }

    /// The page the link being changed goes to.
    private var held: PageID? {
        switch editing?.target {
        case .internalPage(let page): notebook == editor.notebookID ? page : nil
        case .externalPage(let other, let page): notebook == other ? page : nil
        case nil: nil
        }
    }

    /// Why nothing is ringed, for a link whose page can't be shown.
    private var lost: String? {
        guard let target = editing?.target, query.isEmpty else { return nil }
        switch target {
        case .internalPage(let page):
            return editor.navigatorPages.contains { $0.id == page } ? nil : "The page this goes to isn't in this notebook. Pick another."
        case .externalPage(let other, let page):
            guard workspace.library.locks.mayShow(other) else { return "This goes to a notebook that is locked." }
            guard let tab = workspace.app.tabs.first(where: { $0.id == other }) else { return "This goes to a notebook that isn't open." }
            return tab.editor.navigatorPages.contains { $0.id == page } ? nil : "The page this goes to isn't in \(tab.name). Pick another."
        }
    }

    /// Said where the pages would be, when there are none.
    private var nothing: String? {
        if address != nil { return nil }
        if editor.isWhiteboard, WebAddress(typed: query) != nil { return "Links on a whiteboard go to pages, not web addresses." }
        return shown.isWhiteboard ? "No matching boards" : "No matching pages"
    }

    private var columns: Int { max(2, Int((width - 2 * Self.margin + Self.gap) / (Self.smallest + Self.gap))) }
    private var column: CGFloat { max(1, (width - 2 * Self.margin - CGFloat(columns - 1) * Self.gap) / CGFloat(columns)) }

    private func grid(_ found: [LinkPage]) -> some View {
        LazyVGrid(
            columns: Array(repeating: GridItem(.fixed(column), spacing: Self.gap, alignment: .top), count: columns),
            alignment: .leading, spacing: Spacing.l
        ) {
            // By its place as well as its page: a picture that stays where
            // it was stays up, and any other fades out there and in at its
            // new place. Moved, they would cross over each other.
            ForEach(found.enumerated().map { Spot(page: $1.id, place: $0) }, id: \.self) { spot in
                cell(found[spot.place]).transition(.giveWay)
            }
        }
    }

    private struct Spot: Hashable {
        let page: PageID
        let place: Int
    }

    private func cell(_ found: LinkPage) -> some View {
        let shown = shown, isHere = notebook == editor.notebookID && found.page.isCurrent, isHeld = found.id == held
        return VStack(alignment: .leading, spacing: Spacing.s) {
            PageCard(editor: shown, page: found.page, number: found.number, width: column, isRinged: isHeld) { choose(found.page) }
                .overlay(alignment: .bottomTrailing) {
                    if isHeld { IconCheck().font(Macaron.title(.body)).padding(Spacing.s).allowsHitTesting(false).accessibilityHidden(true) }
                }
                .accessibilityHint(isHere ? shown.isWhiteboard ? "This board" : "This page" : "")
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                HStack(spacing: Spacing.xs) {
                    Text(verbatim: shown.isWhiteboard ? BoardCell(page: found.page, number: found.number).name : "\(found.number)")
                        .foregroundStyle((isHere || isHeld ? theme.text : theme.muted).color)
                        .layoutPriority(1)
                    if isHere {
                        Spacer(minLength: 0)
                        // Beside a board's name there is often no room for both words.
                        ViewThatFits(in: .horizontal) {
                            Text(shown.isWhiteboard ? "This board" : "This page")
                            Text("Here")
                        }
                        .foregroundStyle(theme.accent.color)
                    }
                }
                .font(Macaron.title(.footnote).monospacedDigit())
                .lineLimit(1)
                if let title = found.title {
                    Text(title)
                        .font(Macaron.body(.caption))
                        .foregroundStyle(theme.muted.color)
                        .lineLimit(2)
                }
            }
            .frame(width: column, alignment: .leading)
            .accessibilityHidden(true)
        }
    }

    /// The page the link goes to, or the one being read, in view: the
    /// first rows are, as the sheet opens.
    private func show(in reader: ScrollViewProxy) {
        let pages = shown.navigatorPages
        guard query.isEmpty, let index = pages.firstIndex(where: { $0.id == held }) ?? pages.firstIndex(where: \.isCurrent) else { return }
        if index < 2 * columns { reader.scrollTo(Self.top, anchor: .top) } else { reader.scrollTo(Spot(page: pages[index].id, place: index), anchor: .center) }
    }

    private func submit() {
        if let address { return add(address) }
        if let page = LinkPage.answer(to: query, among: found, onWhiteboard: shown.isWhiteboard) { choose(page.page) }
    }

    /// The scope is decided by identity, not by which tab is active: a link
    /// into this notebook must stay internal even when it is minted from a
    /// tab that is not the front one.
    private func choose(_ page: NavigatorPage) {
        let target: LinkTarget = notebook == editor.notebookID ? .internalPage(page.id) : .externalPage(notebook: notebook, page: page.id)
        dismiss()
        if let editing { editor.retarget(editing, to: target) } else { Task { await editor.addLink(to: target) } }
    }

    // MARK: How tall

    /// As tall as the most any of the notebooks has in it, so that going from
    /// one to another, or typing, never moves the sheet under the finger.
    private var height: CGFloat {
        let most = tabs.map { tab in
            let pages = tab.editor.navigatorPages, rows = stride(from: 0, to: min(pages.count, 24), by: 4)
            return rows.reduce(CGFloat(0)) { sum, start in
                let row = pages[start..<min(start + 4, pages.count)]
                let tallest = row.map { Self.card * $0.picture.height / $0.picture.width }.max() ?? 0
                let isNamed = !tab.editor.isWhiteboard && row.contains { $0.bookmark?.isEmpty == false }
                return sum + tallest + Self.caption + (isNamed ? 2 * Self.caption : 0) + Spacing.l
            }
        }.max() ?? 0
        let top = Self.title + Self.field + Spacing.s + (tabs.count > 1 ? 44 + Spacing.m : 0)
        // The last row has nothing under it to stand off from.
        return min(top + Spacing.s + max(most - Spacing.l, 240) + Self.margin, Self.tallest)
    }
}
