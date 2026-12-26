import SwiftUI
import TNEditor
import TNModel
import TNRender
import UIKit
import UniformTypeIdentifiers

/// Share, off the open tab: which pages to export, each a picture of them,
/// and printing. Printing makes its PDF here and hands it to the system's
/// print panel; an export's choices are the export sheet's
/// (`ExportOptionsSheet`), which takes this one's place. Nothing here reads
/// the notebook.
struct ExportSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.macaron) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let editor: EditorViewModel
    /// The tab's name, which the notebook does not know. It names the file
    /// a person saves or mails, and the print job.
    let name: String
    /// Where the print panel is anchored from: iPad has no unanchored
    /// presentation.
    let anchor: () -> (rect: CGRect, view: UIView)?

    /// The PDF the print panel is for, once this has gone: UIKit shows
    /// nothing asked for while a popover is leaving.
    @State private var printout: Data?
    /// Whether the export sheet was asked for, so this going is not the
    /// person putting the export away.
    @State private var isDrafting = false
    /// This, on UIKit's side.
    @State private var panel = AnchorBox()
    /// The pages being made ready to print, or that could not be.
    @State private var printing: EditorViewModel.ExportScope?
    @State private var showsProgress = false

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            VStack(alignment: .leading, spacing: Spacing.s) {
                MacaronHeading(text: "Export")
                    .padding(.leading, LibraryTrayMetrics.inset)
                    .accessibilityAddTraits(.isHeader)
                LibraryTray(axis: .horizontal) {
                    tile("This \(word)", detail: editor.exportName(of: editor.currentPageIndex + 1), .thisPage)
                    tile("All \(word)s", detail: editor.pageCount == 1 ? "1 \(word)" : "\(editor.pageCount) \(word)s", .allPages)
                    // Some of one page is the page.
                    if editor.pageCount > 1, !editor.isWhiteboard { tile("Some pages", detail: "Choose", .somePages) }
                }
            }
            LibraryTray {
                LibraryTrayCard {
                    printRow("Print this \(word)", .thisPage, isFirst: true)
                    if editor.pageCount > 1 { printRow("Print all \(word)s", .allPages) }
                }
            }
            if let refusal = editor.exportRefusal, let printing {
                ExportRefusalNote(refusal: refusal, isOnlyPage: printing == .thisPage, isBoard: editor.isWhiteboard)
                    .transition(.appear(reduced: reduceMotion))
            }
        }
        .padding(NewMenu.padding)
        .frame(width: NewMenu.width)
        .animation(MacaronCurve.motion(MacaronCurve.arrive, reduced: reduceMotion), value: editor.exportRefusal)
        .presentationBackground { FrostedPresentation() }
        .background { AnchorView(box: panel) }
        .task(id: editor.exportProgress != nil) { await holdBack($showsProgress, while: editor.exportProgress != nil) }
        .onChange(of: editor.exportedFiles) { _, files in
            guard let pdf = files.first else { return }
            printout = pdf.data
            leave()
        }
        .onDisappear {
            if isDrafting { return }
            // Put away mid-walk stops it.
            editor.closeExport()
            if let printout { presentPrintPanel(printout, named: name, from: anchor()) }
        }
    }

    private var word: String { editor.isWhiteboard ? "board" : "page" }

    /// Makes way for the sheet or the print panel. Neither starts until this
    /// popover's own leaving has come to rest, which was two thirds of a
    /// second of nothing on screen, so it goes at once and what comes up is
    /// the one move. `dismiss` takes no transaction: UIKit is asked, and
    /// SwiftUI told.
    private func leave() {
        panel.view?.owningController?.dismiss(animated: false)
        dismiss()
    }

    // MARK: Export

    /// A white card in the tray, as New's tiles are, with the pages it
    /// exports drawn on it.
    private func tile(_ title: String, detail: String, _ scope: EditorViewModel.ExportScope) -> some View {
        let card = RoundedRectangle(cornerRadius: LibraryTrayMetrics.cardRadius, style: .continuous)
        return Button {
            isDrafting = true
            editor.draftExport(anew: scope, named: name)
            leave()
        } label: {
            VStack(spacing: Spacing.s) {
                ExportPagesPicture(editor: editor, scope: scope)
                VStack(spacing: Spacing.xxs) {
                    Text(title)
                        .font(Macaron.title(.footnote))
                        .foregroundStyle(theme.text.color)
                    Text(detail)
                        .font(Macaron.body(.caption).monospacedDigit())
                        .foregroundStyle(theme.muted.color)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.85)
            }
            .padding(.vertical, Spacing.m)
            .frame(maxWidth: .infinity)
            .contentShape(.rect)
        }
        .buttonStyle(LibraryPressStyle())
        .background { card.fill(theme.trayCard.color) }
        .clipShape(card)
        .overlay { card.strokeBorder(theme.hairline, lineWidth: Macaron.line) }
        .accessibilityLabel("Export \(title.lowercased())")
        .accessibilityValue(detail)
    }

    // MARK: Print

    private func printRow(_ title: String, _ scope: EditorViewModel.ExportScope, isFirst: Bool = false) -> some View {
        let progress = showsProgress && printing == scope ? editor.exportProgress : nil
        return Button {
            printing = scope
            editor.exportToPrint(scope, named: name)
        } label: {
            LibraryTrayRow(isFirst: isFirst) {
                IconView(.printer)
                    .font(Macaron.body(.subheadline))
                    .foregroundStyle(theme.muted.color)
                    .frame(width: 24)
                Text(title)
                    .font(Macaron.body(.subheadline))
                    .foregroundStyle(theme.text.color)
                Spacer(minLength: 0)
            }
            .contentShape(.rect)
        }
        .buttonStyle(LibraryPressStyle())
        .allowsHitTesting(editor.exportProgress == nil)
        .overlay(alignment: .trailing) {
            if let progress {
                ExportProgressRing(progress: progress) { editor.cancelExport() }
                    .transition(.opacity)
            }
        }
        .animation(MacaronCurve.fadeIn, value: progress == nil)
    }
}

/// The system's print panel, handed the PDF itself, because Print is what a
/// person looks for and the share sheet's own Print row is two taps further
/// in.
@MainActor private func presentPrintPanel(_ pdf: Data, named name: String, from anchor: (rect: CGRect, view: UIView)?) {
    let controller = UIPrintInteractionController.shared
    let info = UIPrintInfo.printInfo()
    info.outputType = .general
    info.jobName = name
    controller.printInfo = info
    controller.printingItem = pdf
    guard let anchor else { return }
    controller.present(from: anchor.rect, in: anchor.view, animated: true, completionHandler: nil)
}

private extension EditorViewModel {
    func exportToPrint(_ scope: ExportScope, named name: String) {
        export(ExportRequest(format: .pdf, pages: pages(of: scope), name: name))
    }
}

/// The menu bar's Print: the page on screen straight to the system's print
/// panel, with no panel of the app's on the way.
struct PrintsPage: ViewModifier {
    let editor: EditorViewModel
    let name: String
    let anchor: () -> (rect: CGRect, view: UIView)?

    @Environment(Workspace.self) private var workspace
    @State private var isPrinting = false

    func body(content: Content) -> some View {
        content
            .onChange(of: workspace.menuAsk) { _, ask in
                guard ask?.what == .print, workspace.activeTabID == editor.notebookID, editor.exportProgress == nil else { return }
                isPrinting = true
                editor.closeExport()
                editor.exportToPrint(.thisPage, named: name)
            }
            // Each is set as the walk ends, whichever it came to.
            .onChange(of: editor.exportedFiles) { _, files in
                guard isPrinting, let pdf = files.first else { return }
                isPrinting = false
                editor.closeExport()
                presentPrintPanel(pdf.data, named: name, from: anchor())
            }
            .onChange(of: editor.exportRefusal) { _, refusal in
                guard isPrinting, let refusal else { return }
                isPrinting = false
                editor.closeExport()
                workspace.banner = refusal.words(isOnlyPage: true, isBoard: editor.isWhiteboard)
            }
    }
}

/// The pages a scope exports, as they look: the page on screen alone, or a
/// few of them one behind another.
private struct ExportPagesPicture: View {
    let editor: EditorViewModel
    let scope: EditorViewModel.ExportScope

    @Environment(\.macaron) private var theme

    /// The room every picture has, so the names under them line up.
    private static let room = CGSize(width: 72, height: 64)
    private static let page = CGSize(width: 48, height: 60)
    /// How far each page behind stands out from the one before it.
    private static let step = Spacing.xs

    var body: some View {
        let stack = stack
        ZStack {
            ForEach(Array(stack.enumerated()).reversed(), id: \.element.id) { depth, page in
                sheet(page).offset(x: CGFloat(depth) * Self.step, y: -CGFloat(depth) * Self.step)
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if scope == .somePages { ExportCheck().offset(x: Spacing.s, y: Spacing.xs) }
        }
        .offset(x: -CGFloat(stack.count - 1) * Self.step / 2, y: CGFloat(stack.count - 1) * Self.step / 2)
        .frame(width: Self.room.width, height: Self.room.height)
        .accessibilityHidden(true)
    }

    /// Front to back: the notebook from its first page, or from the one on
    /// screen and round.
    private var stack: [NavigatorPage] {
        let pages = editor.navigatorPages
        let first = scope == .allPages ? 0 : pages.firstIndex(where: \.isCurrent) ?? 0
        return (0..<(scope == .thisPage ? 1 : min(pages.count, 3))).map { pages[(first + $0) % pages.count] }
    }

    private func sheet(_ page: NavigatorPage) -> some View {
        let shape = RoundedRectangle(cornerRadius: Spacing.xs, style: .continuous)
        let scale = min(Self.page.width / page.picture.width, Self.page.height / page.picture.height)
        return ZStack {
            shape.fill(editor.appearance.paper.color)
            PageThumbnail(editor: editor, page: page)
        }
        .clipShape(shape)
        .overlay { shape.strokeBorder(theme.edge, lineWidth: Macaron.line) }
        // The tile shows between one page and the next: white on white, a
        // PDF's pages in the dark have no edge of their own.
        .background { shape.fill(theme.trayCard.color).padding(-Self.step / 2) }
        .frame(width: page.picture.width * scale, height: page.picture.height * scale)
    }
}

/// A picked page's mark.
private struct ExportCheck: View {
    var body: some View {
        IconCheck()
            .font(Macaron.title(.subheadline))
            .accessibilityHidden(true)
    }
}

/// How far a walk has got, round the square that stops it, as the system
/// draws a download.
private struct ExportProgressRing: View {
    let progress: EditorViewModel.ExportProgress
    let stop: () -> Void

    @Environment(\.macaron) private var theme

    private static let size: CGFloat = 24
    private static let line: CGFloat = 2.5

    var body: some View {
        Button(action: stop) {
            ZStack {
                Circle().stroke(theme.segment.color, lineWidth: Self.line)
                Circle()
                    .trim(from: 0, to: max(0.04, Double(progress.done) / Double(progress.total)))
                    .stroke(theme.accent.color, style: StrokeStyle(lineWidth: Self.line, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(MacaronCurve.settle, value: progress.done)
                RoundedRectangle(cornerRadius: Spacing.xxs, style: .continuous)
                    .fill(theme.accent.color)
                    .frame(width: Self.size / 3, height: Self.size / 3)
            }
            .frame(width: Self.size, height: Self.size)
            .frame(width: 44, height: 44)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Stop")
        .accessibilityValue(progress.total > 1 ? "Page \(progress.done + 1) of \(progress.total)" : "")
    }
}

/// Says a walk is worth showing once it has gone on for a moment. One page is
/// made before a ring could be read, and would only flash it.
@MainActor private func holdBack(_ showsProgress: Binding<Bool>, while isWalking: Bool) async {
    if isWalking { try? await Task.sleep(for: .milliseconds(300)) }
    guard !Task.isCancelled else { return }
    showsProgress.wrappedValue = isWalking
}

/// Why nothing was made, and what to do about it.
private struct ExportRefusalNote: View {
    let refusal: EditorViewModel.ExportRefusal
    /// Whether it was the one page asked for, so there is no leaving it out.
    let isOnlyPage: Bool
    let isBoard: Bool

    @Environment(\.macaron) private var theme

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
            IconView(.alert).accessibilityHidden(true)
            Text(refusal.words(isOnlyPage: isOnlyPage, isBoard: isBoard)).fixedSize(horizontal: false, vertical: true)
        }
        .font(Macaron.body(.footnote))
        .foregroundStyle(theme.text.color)
        .padding(.horizontal, Spacing.xs)
        .accessibilityElement(children: .combine)
    }
}

extension EditorViewModel.ExportRefusal {
    fileprivate func words(isOnlyPage: Bool, isBoard: Bool) -> String {
        let fault: String
        switch self {
        case .unsaved: return "The latest changes couldn't be saved. Try again in a moment."
        case .unreadableRecording: return "A recording couldn't be read. Delete it to export the rest."
        case .tooBig: return "It's too big for one file."
        case .unreadableNotebook: return "This \(isBoard ? "whiteboard" : "notebook") couldn't be read."
        case .unreadable(let page): fault = "\(isBoard ? "Board" : "Page") \(page) couldn't be read."
        case .undrawn(let page): fault = "A picture or PDF on \(isBoard ? "board" : "page") \(page) couldn't be opened."
        }
        // There is no choosing among boards.
        if isBoard { return fault }
        return isOnlyPage ? fault : "\(fault) Export some pages without it."
    }
}

// MARK: - The export sheet

/// An export's choices, for the pages Share was asked for: what they go out
/// as, what the file is called and what is on them. Export walks the pages,
/// and the system's share sheet comes up off the button with what it made.
/// The choices are this export's; the next opens on the usual ones.
struct ExportOptionsSheet: View {
    let editor: EditorViewModel
    let draft: EditorViewModel.ExportDraft
    /// The file's name when none is typed.
    private let proposed: String

    @Environment(\.dismiss) private var dismiss
    @Environment(\.macaron) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @Environment(Workspace.self) private var workspace

    /// A whiteboard's is a PDF, of whichever `style`, or a file of its own.
    @State private var format = EditorViewModel.ExportFormat.pdf
    /// What a board goes out as, and the dots an inch each comes to.
    @State private var style: BoardExportStyle
    @State private var dpi: [BoardExportStyle: Int] = [:]
    @State private var name: String
    @State private var includesPaper = true
    @State private var includesAnnotations = true
    @State private var includesEvents = true
    /// Some pages, as they are typed. The one record of which: a tap on a
    /// page rewrites it.
    @State private var numbers: String
    @State private var shareAnchor = AnchorBox()
    @State private var showsProgress = false
    /// Something is written in My notes, which no page has on it.
    @State private var hasNotes = false

    private static let width: CGFloat = 480

    init(editor: EditorViewModel, draft: EditorViewModel.ExportDraft, tab: String, style: BoardExportStyle) {
        self.editor = editor
        self.draft = draft
        proposed = draft.name.isEmpty ? tab : draft.name
        _name = State(initialValue: proposed)
        _style = State(initialValue: style)
        _numbers = State(initialValue: PageNumbers.text(for: draft.numbers ?? Set(editor.pages(of: draft.scope))))
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.xl) {
                    if let refusal = editor.exportRefusal {
                        ExportRefusalNote(refusal: refusal, isOnlyPage: request.pages.count == 1 || format == .spud, isBoard: editor.isWhiteboard)
                            .transition(.appear(reduced: reduceMotion))
                    }
                    if draft.scope == .somePages { picker }
                    if editor.isWhiteboard { styles } else { formats }
                    SettingsTrayGroup(title: "File name") { nameRow }
                    if format != .spud { options.transition(.appear(reduced: reduceMotion)) }
                    if hasNotes {
                        Text(Self.note(on: format))
                            .font(Macaron.body(.footnote))
                            .foregroundStyle(theme.muted.color)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, Spacing.xs)
                    }
                }
                .padding(.horizontal, MacaronRadius.sheetInset)
                .padding(.top, Spacing.s)
                .padding(.bottom, MacaronRadius.sheetInset)
            }
            .scrollBounceBehavior(.basedOnSize)
            // The choices a walk was asked with stay as they are under it.
            .allowsHitTesting(!isWalking)
        }
        .frame(width: Self.width)
        .background(theme.chrome.color)
        .presentationBackground(theme.chrome.color)
        .presentationCornerRadius(MacaronRadius.sheet)
        .presentationSizing(.fitted)
        .animation(MacaronCurve.motion(MacaronCurve.arrive, reduced: reduceMotion), value: editor.exportRefusal)
        .animation(MacaronCurve.motion(MacaronCurve.arrive, reduced: reduceMotion), value: format == .spud)
        .onChange(of: editor.exportedFiles) { _, files in
            if !files.isEmpty { share(files) }
        }
        .task(id: isWalking) { await holdBack($showsProgress, while: isWalking) }
        .task { hasNotes = await editor.hasAsides() }
        .task { if editor.isWhiteboard { dpi = await editor.boardExportDPI(of: request.pages, selection: selection) } }
    }

    /// Where My notes are when the file has gone to someone.
    static func note(on format: EditorViewModel.ExportFormat) -> String {
        format == .spud ? "My notes are in this file. Whoever opens it can read them." : "My notes are not in this file."
    }

    private var isWalking: Bool { editor.exportProgress != nil }

    private var progress: EditorViewModel.ExportProgress? { showsProgress ? editor.exportProgress : nil }

    private var request: EditorViewModel.ExportRequest {
        EditorViewModel.ExportRequest(
            format: format,
            pages: draft.scope == .somePages ? (chosen ?? []).sorted() : editor.pages(of: draft.scope),
            name: name.allSatisfy(\.isWhitespace) ? proposed : name,
            includesPaper: includesPaper, includesAnnotations: includesAnnotations, includesEvents: includesEvents,
            boardStyle: style, selection: selection
        )
    }

    private var selection: CanvasSelection? {
        if case .selection(let held) = draft.scope { held } else { nil }
    }

    // MARK: The header

    /// Close, what is being exported, and Export, the one ink-black action,
    /// which a walk turns into how far it has got.
    private var header: some View {
        ZStack {
            VStack(spacing: Spacing.xxs) {
                Text(title)
                    .font(Macaron.title(.body))
                    .foregroundStyle(theme.text.color)
                Text(subtitle)
                    .font(Macaron.body(.caption).monospacedDigit())
                    .foregroundStyle(theme.muted.color)
                    .contentTransition(reduceMotion ? .opacity : .numericText())
                    .animation(MacaronCurve.motion(MacaronCurve.control, reduced: reduceMotion), value: subtitle)
            }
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
                // The button holds its place under the ring, so the share
                // sheet comes off the same spot either way.
                LibraryActionButton(title: "Export", isEnabled: request.isComplete) { editor.export(request) }
                    .allowsHitTesting(!isWalking)
                    .opacity(progress == nil ? 1 : 0)
                    .accessibilityHidden(progress != nil)
                    .overlay {
                        if let progress {
                            ExportProgressRing(progress: progress) { editor.cancelExport() }
                                .transition(.appear(reduced: reduceMotion))
                        }
                    }
                    .background { AnchorView(box: shareAnchor) }
                    .animation(MacaronCurve.motion(MacaronCurve.control, reduced: reduceMotion), value: progress == nil)
            }
            // The close's touch reaches past its glyph, so the glyph and not
            // the touch lines up with the trays under it.
            .padding(.leading, MacaronRadius.sheetInset - Spacing.m)
            .padding(.trailing, MacaronRadius.sheetInset)
        }
        .frame(minHeight: 44)
        .padding(.vertical, Spacing.m)
    }

    private var title: String {
        switch draft.scope {
        case .thisPage: editor.isWhiteboard ? "Export this board" : "Export this page"
        case .allPages: editor.isWhiteboard ? "Export all boards" : "Export all pages"
        case .somePages: "Export some pages"
        case .selection: "Export selection"
        }
    }

    private var subtitle: String {
        let pages = request.pages
        if let progress, format != .spud { return "\(editor.isWhiteboard ? "Board" : "Page") \(progress.done + 1) of \(progress.total)" }
        if pages.isEmpty { return "No pages" }
        return pages.count == 1 ? editor.exportName(of: pages[0]) : "\(pages.count) \(editor.isWhiteboard ? "boards" : "pages")"
    }

    // MARK: The pages

    /// The pages picked; nil while what is typed names none there are.
    private var chosen: Set<Int>? { PageNumbers.pages(in: numbers, of: editor.pageCount) }

    /// Every page in a row to tap, and their numbers to type, which is the
    /// quicker way through a long notebook.
    private var picker: some View {
        SettingsTrayGroup(
            title: "Pages",
            footer: chosen == nil ? "Pages go from 1 to \(editor.pageCount)." : nil
        ) {
            ScrollViewReader { reader in
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .bottom, spacing: Spacing.m) {
                        ForEach(Array(editor.navigatorPages.enumerated()), id: \.element.id) { index, page in
                            ExportPageChoice(editor: editor, page: page, number: index + 1, isChosen: chosen?.contains(index + 1) == true) {
                                var pages = chosen ?? []
                                if pages.remove(index + 1) == nil { pages.insert(index + 1) }
                                numbers = PageNumbers.text(for: pages)
                            }
                            .id(index + 1)
                        }
                    }
                    .padding(.horizontal, SettingsMetrics.rowInset)
                    .padding(.vertical, Spacing.m)
                }
                .scrollIndicators(.hidden)
                .fixedSize(horizontal: false, vertical: true)
                .onAppear { reader.scrollTo(editor.currentPageIndex + 1, anchor: .center) }
            }
            SettingsRowFace(title: "Page numbers") {
                TextField("Page numbers", text: $numbers, prompt: Text(verbatim: "1-3, 5").foregroundStyle(theme.faint.color))
                    .font(Macaron.body(.body).monospacedDigit())
                    .foregroundStyle(theme.text.color)
                    .multilineTextAlignment(.trailing)
                    .keyboardType(.numbersAndPunctuation)
                    .submitLabel(.done)
            }
        }
    }

    // MARK: The file

    /// What the pages go out as, each a card. A zip is for several, so one
    /// page is not offered it, and a file of the app's own is all of them.
    private var formats: some View {
        let isOnePage = draft.scope == .thisPage || editor.pageCount == 1
        return cards(count: (isOnePage ? 2 : 3) + (isWhole ? 1 : 0)) {
            card("PDF", "One document", .pdf, isChosen: format == .pdf) { format = .pdf }
            card(isOnePage ? "Image" : "Images", isOnePage ? "PNG" : "A PNG per page", .photo, isChosen: format == .image) { format = .image }
            if !isOnePage { card("Zip", "PNGs in one file", .zip, isChosen: format == .zip) { format = .zip } }
            if isWhole { spud }
        }
    }

    private var isWhole: Bool { draft.scope == .allPages }

    private var spud: some View {
        card("TuberNotes", ".\(EditorViewModel.ExportFormat.spud.fileExtension)", .write, isChosen: format == .spud) { format = .spud }
    }

    /// Up to three in a row, and four two by two.
    private func cards(count: Int, @ViewBuilder _ cards: () -> some View) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Spacing.m), count: count == 4 ? 2 : count), spacing: Spacing.m, content: cards)
    }

    /// What a board's PDF is made of, each a card, remembered for the next,
    /// and the app's own file.
    private var styles: some View {
        cards(count: isWhole ? 4 : 3) {
            card("Vector", "Sharp at any size", .vector, isChosen: isChosen(.vector)) { choose(.vector) }
            card("Image", resolution(.image150), .photo, isChosen: isChosen(.image150)) { choose(.image150) }
            card("Image", resolution(.image300), .photos, isChosen: isChosen(.image300)) { choose(.image300) }
            if isWhole { spud }
        }
    }

    private func isChosen(_ style: BoardExportStyle) -> Bool { format == .pdf && self.style == style }

    private func choose(_ style: BoardExportStyle) {
        format = .pdf
        self.style = style
        workspace.app.chooseBoardExport(style)
    }

    /// The dots an inch, which a board too large for them has fewer of.
    private func resolution(_ style: BoardExportStyle) -> String {
        guard let asked = style.dpi else { return "" }
        guard let got = dpi[style], got < asked else { return "\(asked) dpi" }
        return "\(got) dpi at this size"
    }

    private func card(_ title: String, _ detail: String, _ symbol: Icon, isChosen: Bool, choose: @escaping () -> Void) -> some View {
        Button(action: choose) {
            VStack(alignment: .leading, spacing: Spacing.s) {
                IconView(symbol)
                    .font(Macaron.body(.title2))
                    .foregroundStyle((isChosen ? theme.accent : theme.muted).color)
                    .frame(height: 26)
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text(title)
                        .font(Macaron.title(.subheadline))
                        .foregroundStyle(theme.text.color)
                    Text(detail)
                        .font(Macaron.body(.caption))
                        .foregroundStyle(theme.muted.color)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.85)
            }
            .padding(Spacing.m)
            .frame(maxWidth: .infinity, alignment: .leading)
            .modifier(KeycapFace(fill: theme.chrome, radius: MacaronRadius.tray, style: .card, isHeld: isChosen))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .animation(MacaronCurve.motion(MacaronCurve.control, reduced: reduceMotion), value: isChosen)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }

    /// The name as it goes out, its extension after it.
    private var nameRow: some View {
        HStack(spacing: Spacing.xs) {
            TextField("File name", text: $name, prompt: Text(verbatim: proposed).foregroundStyle(theme.faint.color))
                .font(Macaron.body(.body))
                .foregroundStyle(theme.text.color)
                .submitLabel(.done)
                .autocorrectionDisabled()
            Text(verbatim: ".\(format.fileExtension)")
                .font(Macaron.body(.body))
                .foregroundStyle(theme.muted.color)
        }
        .padding(.horizontal, SettingsMetrics.rowInset)
        .frame(minHeight: SettingsMetrics.row)
    }

    /// Whether anything of the calendars is on what is going out.
    private var showsEvents: Bool {
        includesPaper && workspace.calendars.access == .allowed && !workspace.calendars.shown.isEmpty && editor.hasPlanners(among: request.pages)
    }

    private var options: some View {
        SettingsTrayGroup(
            title: "Options",
            footer: includesPaper || includesAnnotations ? nil : "Turn one of these on to export."
        ) {
            SettingsToggleRow(title: editor.isWhiteboard ? "Include background" : "Include page background", isOn: $includesPaper)
            // With no paper of its own, a board is what was put on it.
            if !editor.isWhiteboard { SettingsToggleRow(title: "Include annotations", isOn: $includesAnnotations) }
            // Whoever it is sent to would see them.
            if showsEvents { SettingsToggleRow(title: "Include calendar events", isOn: $includesEvents) }
        }
    }

    // MARK: The share sheet

    /// The system's share sheet off the Export button, with the files as
    /// their bytes. Sent somewhere, the export is done and this goes; put
    /// away, it stays, for another format or another name.
    private func share(_ files: [EditorViewModel.ExportedFile]) {
        guard let view = shareAnchor.view else { return }
        let items = files.map { file in
            let item = NSItemProvider()
            item.suggestedName = file.name
            item.registerDataRepresentation(forTypeIdentifier: file.type.identifier, visibility: .all) { hand in
                hand(file.data, nil)
                return nil
            }
            return item
        }
        presentShareSheet(of: items, titled: files.count == 1 ? files[0].name : "\(files.count) images", from: view, .up) { isSent in
            if isSent { editor.closeExport() }
        }
    }
}

/// The system's share sheet with `items`, off `view`, or in the middle of it
/// where nothing on the screen is what it comes from.
@MainActor private func presentShareSheet(
    of items: [NSItemProvider], titled title: String, from view: UIView, _ arrow: UIPopoverArrowDirection, onDone: @escaping (_ isSent: Bool) -> Void
) {
    let configuration = UIActivityItemsConfiguration(itemProviders: items)
    // What the sheet says it is sharing.
    configuration.metadataProvider = { $0 == .title ? title : nil }
    // A keyboard still up for the name would leave the sheet no room.
    view.window?.endEditing(true)
    let sheet = UIActivityViewController(activityItemsConfiguration: configuration)
    sheet.popoverPresentationController?.sourceView = view
    sheet.popoverPresentationController?.sourceRect = arrow.isEmpty ? CGRect(x: view.bounds.midX, y: view.bounds.midY, width: 0, height: 0) : view.bounds
    sheet.popoverPresentationController?.permittedArrowDirections = arrow
    sheet.completionWithItemsHandler = { _, isSent, _, _ in onDone(isSent) }
    // Over whatever was opened while the files were made: with something up
    // already, a view controller presents nothing.
    guard var top = view.owningController else { return onDone(false) }
    while let next = top.presentedViewController, !next.isBeingDismissed { top = next }
    top.present(sheet, animated: true)
}

/// The share sheet over Home, with the PDFs made for it. They are deleted once
/// it has gone, wherever it sent them.
struct SharesNotebooks: ViewModifier {
    @Environment(Workspace.self) private var workspace
    @State private var anchor = AnchorBox()

    func body(content: Content) -> some View {
        content
            .background { AnchorView(box: anchor) }
            .onChange(of: workspace.shared?.id) {
                guard let shared = workspace.shared, let view = anchor.view else { return }
                presentShareSheet(of: shared.files.compactMap { NSItemProvider(contentsOf: $0.url) }, titled: shared.title, from: view, []) { _ in
                    workspace.closeShared()
                }
            }
    }
}

private extension EditorViewModel {
    /// What page `number` is called: its number, or a board's name.
    func exportName(of number: Int) -> String {
        guard isWhiteboard else { return "Page \(number)" }
        return BoardCell(page: navigatorPages[number - 1], number: number).name
    }
}

/// A page in the export sheet's row: tapped, it is in or out.
private struct ExportPageChoice: View {
    let editor: EditorViewModel
    let page: NavigatorPage
    let number: Int
    let isChosen: Bool
    let toggle: () -> Void

    @Environment(\.macaron) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let width: CGFloat = 60

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: MacaronRadius.tile, style: .continuous)
        Button(action: toggle) {
            VStack(spacing: Spacing.xs) {
                ZStack {
                    shape.fill(editor.appearance.paper.color)
                    PageThumbnail(editor: editor, page: page)
                }
                .frame(width: Self.width, height: Self.width * page.geometry.height / page.geometry.width)
                .clipShape(shape)
                .overlay {
                    shape.strokeBorder(isChosen ? theme.accent.color : theme.edge, lineWidth: isChosen ? Macaron.heldRing : Macaron.line)
                }
                .overlay(alignment: .bottomTrailing) {
                    if isChosen {
                        ExportCheck()
                            .padding(Spacing.xs)
                            .transition(.appear(reduced: reduceMotion))
                    }
                }
                Text(verbatim: "\(number)")
                    .font(Macaron.title(.caption).monospacedDigit())
                    .foregroundStyle((isChosen ? theme.text : theme.muted).color)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .animation(MacaronCurve.motion(MacaronCurve.control, reduced: reduceMotion), value: isChosen)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Page \(number)")
        .accessibilityAddTraits(isChosen ? [.isButton, .isSelected] : .isButton)
    }
}

/// A view with nothing on it, for UIKit to hang the share sheet off.
private struct AnchorView: UIViewRepresentable {
    let box: AnchorBox

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        box.view = view
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {}
}

@MainActor private final class AnchorBox {
    weak var view: UIView?
}

private extension UIView {
    /// The view controller whose view this is in.
    var owningController: UIViewController? {
        sequence(first: self as UIResponder, next: \.next).first { $0 is UIViewController } as? UIViewController
    }
}
