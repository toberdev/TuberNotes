import SwiftUI
import TNEditor
import TNLibrary
import TNModel
import UIKit
import VisionKit

/// New's menu, in its popover off the New button: what can be made here. The
/// things made most sit as tiles at the top; what starts from a picture or a
/// page under them; a folder last. Notebook and Whiteboard turn the popover
/// over to their setups, and back.
///
/// Only what this iPad can make is offered: the camera and the scanner are
/// left out where there is none, as the editor's Insert leaves them out.
struct NewMenu: View {
    enum Choice {
        case quickNote, recording, folder
        case source(NewSource)
    }

    enum Page: Hashable {
        case menu, notebook, whiteboard
    }

    let opensOn: NotebookSetup?
    /// The library's, so New's double tap can turn the menu over too.
    @Binding var page: Page
    let choose: (Choice) -> Void
    let createNotebook: (String, PageGeometry, PageTemplate) -> Void
    let createWhiteboard: (String, BoardGround) -> Void

    @Environment(Workspace.self) private var workspace
    @Environment(\.macaron) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// As wide as four tiles want, and the setup's paper row.
    static let width: CGFloat = 392
    /// From the popover's edge to its trays, so a tray's corner runs
    /// parallel to the system's.
    static let padding = MacaronRadius.popover - MacaronRadius.tray

    /// Each page's height as it last laid out, so the popover is the
    /// height of the page it is turning to while both are on screen.
    @State private var heights: [Page: CGFloat] = [:]

    /// The two pages side by side, as a system popover pushes to a second
    /// one: the menu goes out to the leading edge as the setup comes in
    /// from the trailing one, neither fading, both cut at the popover's
    /// edge, and the popover's height going to the new page's on the same
    /// spring (`NewMenuHost` moves the popover itself on it). With a push
    /// that faded the pages through each other, a ZStack as tall as the
    /// taller of the two and the popover resized on UIKit's own timing, the
    /// turn to Notebook looked "wonky" (the maintainer, 2026-12-19).
    var body: some View {
        ZStack(alignment: .top) {
            switch page {
            case .notebook:
                NotebookSetupPage(opensOn: opensOn, back: { page = .menu }, create: createNotebook)
                    .modifier(measured(.notebook, from: .trailing))
            case .whiteboard:
                WhiteboardSetupPage(back: { page = .menu }, create: createWhiteboard)
                    .modifier(measured(.whiteboard, from: .trailing))
            case .menu:
                menu.modifier(measured(.menu, from: .leading))
            }
        }
        .frame(width: Self.width)
        .frame(height: heights[page], alignment: .top)
        .clipped()
        .animation(MacaronCurve.motion(MacaronCurve.pane, reduced: reduceMotion), value: page)
    }

    private func measured(_ page: Page, from edge: Edge) -> some ViewModifier {
        MeasuredPage(transition: slide(from: edge)) { heights[page] = $0 }
    }

    /// A page at its own height, which the popover takes.
    private struct MeasuredPage: ViewModifier {
        let transition: AnyTransition
        let measured: (CGFloat) -> Void

        func body(content: Content) -> some View {
            content
                .fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { measured($0) }
                .transition(transition)
        }
    }

    /// The setup slides in from the side it is reached by, and the menu
    /// slides back from the other; under Reduce Motion they cross-fade.
    private func slide(from edge: Edge) -> AnyTransition {
        reduceMotion ? .opacity : .move(edge: edge)
    }

    private var menu: some View {
        VStack(spacing: Spacing.m) {
            LibraryTray(axis: .horizontal) {
                tile("Notebook", .notebook) { page = .notebook }
                tile("Whiteboard", WhiteboardMark.symbol) { page = .whiteboard }
                tile("Quick note", .newChat) { choose(.quickNote) }
                tile("Import", .importFile) { choose(.source(.file)) }
            }
            LibraryTray {
                LibraryTrayCard {
                    LibraryTrayButton(title: "Record audio", icon: .microphone, isFirst: true) { choose(.recording) }
                        .disabled(workspace.recordings.recorder.session != nil)
                    LibraryTrayButton(title: "Photo", icon: .photo) { choose(.source(.image)) }
                    if UIImagePickerController.isSourceTypeAvailable(.camera) {
                        LibraryTrayButton(title: "Take a photo", icon: .camera) { choose(.source(.camera)) }
                    }
                    if VNDocumentCameraViewController.isSupported {
                        LibraryTrayButton(title: "Scan documents", icon: .scan) { choose(.source(.scan)) }
                    }
                }
            }
            LibraryTray {
                LibraryTrayCard {
                    LibraryTrayButton(title: "Folder", icon: .newFolder, isFirst: true) { choose(.folder) }
                }
            }
        }
        .padding(Self.padding)
    }

    /// A tile: a white card with the thing's glyph over its name.
    private func tile(_ title: String, _ symbol: Icon, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: Spacing.s) {
                IconView(symbol)
                    .font(Macaron.body(.title2))
                    .foregroundStyle(theme.text.color)
                    .frame(height: 26)
                Text(title)
                    .font(Macaron.title(.footnote))
                    .foregroundStyle(theme.text.color)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            // Four side by side: any larger and the names no longer fit, each
            // by a different amount.
            .dynamicTypeSize(...DynamicTypeSize.xLarge)
            .frame(maxWidth: .infinity, minHeight: 84)
            .contentShape(.rect)
        }
        .buttonStyle(LibraryPressStyle())
        .background {
            RoundedRectangle(cornerRadius: LibraryTrayMetrics.cardRadius, style: .continuous)
                .fill(theme.trayCard.color)
        }
        .clipShape(RoundedRectangle(cornerRadius: LibraryTrayMetrics.cardRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: LibraryTrayMetrics.cardRadius, style: .continuous)
                .strokeBorder(theme.hairline, lineWidth: Macaron.line)
        }
    }
}

/// What says a whiteboard wherever its kind is shown: New's menu, its
/// cover and its row.
enum WhiteboardMark {
    static let symbol = Icon.whiteboard
}

/// A new whiteboard's name and ground, on New's popover, laid out as a new
/// notebook's page is. It has no size to choose.
private struct WhiteboardSetupPage: View {
    let back: () -> Void
    let create: (String, BoardGround) -> Void

    @State private var name = ""
    @State private var ground = BoardGround.blank

    var body: some View {
        VStack(spacing: Spacing.m) {
            NewSetupHeader(title: "New whiteboard", canCreate: true, back: back, create: submit)
            NewNameField(name: $name, prompt: "New whiteboard", submit: submit)
            LibraryTray {
                LibraryTrayCard {
                    HStack(alignment: .top, spacing: 0) {
                        ForEach(BoardGround.allCases, id: \.self) { candidate in
                            PaperCap(paper: PageTemplate(candidate.pattern), name: PageNames.paper(candidate.pattern), isHeld: ground == candidate) { ground = candidate }
                                .frame(maxWidth: .infinity)
                        }
                    }
                    .padding(.vertical, Spacing.m)
                }
            }
        }
        .padding(NewMenu.padding)
    }

    private func submit() { create(name, ground) }
}

/// What a new notebook or whiteboard is called.
private struct NewNameField: View {
    @Binding var name: String
    let prompt: String
    let submit: () -> Void

    @Environment(\.macaron) private var theme

    var body: some View {
        LibraryTray {
            LibraryTrayCard {
                LibraryTrayRow(isFirst: true) {
                    TextField("Name", text: $name, prompt: Text(prompt))
                        .font(Macaron.body(.subheadline))
                        .foregroundStyle(theme.text.color)
                        .submitLabel(.done)
                        .onSubmit(submit)
                }
            }
        }
    }
}

/// Back to the menu on the leading side, the page's name in the middle, and
/// Create, the one ink-black action, on the trailing side.
private struct NewSetupHeader: View {
    let title: String
    let canCreate: Bool
    let back: () -> Void
    let create: () -> Void

    @Environment(\.macaron) private var theme
    /// How wide Create is, which the title keeps clear of on both sides.
    @State private var actionWidth: CGFloat = 0

    var body: some View {
        ZStack {
            // Clear of Create on both sides, so it stays in the middle and,
            // under Larger Text, shortens before it reaches the button.
            Text(title)
                .font(Macaron.title(.subheadline))
                .foregroundStyle(theme.text.color)
                .lineLimit(1)
                .padding(.horizontal, actionWidth + Spacing.xs)
            HStack {
                Button(action: back) {
                    IconView(.chevronLeft)
                        .font(Macaron.title(.subheadline))
                        .foregroundStyle(theme.text.color)
                        .frame(width: 44, height: 44)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Back")
                Spacer()
                LibraryActionButton(title: "Create", isEnabled: canCreate, action: create)
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { actionWidth = $0 }
            }
        }
        // Back's touch reaches past the edge, so its chevron lines up with
        // the trays under it.
        .padding(.leading, -Spacing.s)
    }
}

/// A new notebook's name, paper, size and orientation, on New's popover.
/// The page chooses; the library creates, and names a blank field.
///
/// It opens on the last notebook made here, or on Letter, portrait, blank
/// the first time. The size is stored as a geometry, so the catalogue name
/// is recovered from the two numbers rather than kept twice.
private struct NotebookSetupPage: View {
    let back: () -> Void
    let create: (String, PageGeometry, PageTemplate) -> Void

    @Environment(\.macaron) private var theme
    @State private var name = ""
    @State private var size: PageSize
    @State private var orientation: PageOrientation
    @State private var paper: PageTemplate
    /// The text as typed, not a number: a half-typed edge is not a size,
    /// and parsing it back out of `size` would fight the person typing.
    @State private var customWidth: String
    @State private var customHeight: String
    @Environment(Workspace.self) private var workspace
    @State private var art: TemplateArt?
    @State private var rowWidth: CGFloat = 0

    init(opensOn setup: NotebookSetup?, back: @escaping () -> Void, create: @escaping (String, PageGeometry, PageTemplate) -> Void) {
        self.back = back
        self.create = create
        let opened = setup.map { PageSize.matching($0.geometry) } ?? (size: .standard, orientation: .portrait)
        _size = State(initialValue: opened.size)
        _orientation = State(initialValue: opened.orientation)
        _paper = State(initialValue: setup?.paper ?? .blank)
        let edges: PageGeometry
        if case .custom(let width, let height) = opened.size {
            edges = PageGeometry(width: width, height: height)
        } else {
            edges = .letter
        }
        _customWidth = State(initialValue: Self.typed(edges.width))
        _customHeight = State(initialValue: Self.typed(edges.height))
    }

    var body: some View {
        VStack(spacing: Spacing.m) {
            NewSetupHeader(title: "New notebook", canCreate: geometry != nil, back: back, create: submit)
            NewNameField(name: $name, prompt: "New notebook", submit: submit)
            LibraryTray {
                LibraryTrayCard {
                    papers
                }
            }
            LibraryTray {
                LibraryTrayCard {
                    LibraryTrayRow(isFirst: true) {
                        Text("Size")
                            .font(Macaron.body(.subheadline))
                            .foregroundStyle(theme.text.color)
                        Spacer(minLength: 0)
                        sizeMenu
                    }
                    if isCustom {
                        LibraryTrayRow {
                            edge("Width", text: $customWidth)
                            edge("Height", text: $customHeight)
                        }
                    } else {
                        LibraryTrayRow {
                            Text("Orientation")
                                .font(Macaron.body(.subheadline))
                                .foregroundStyle(theme.text.color)
                            Spacer(minLength: 0)
                            // The page's shape, drawn: the words would not fit
                            // beside the row's name.
                            Picker("Orientation", selection: $orientation) {
                                ForEach(PageOrientation.allCases, id: \.self) { candidate in
                                    IconView(candidate == .portrait ? .portrait : .landscape)
                                        .accessibilityLabel(PageNames.orientation(candidate))
                                        .tag(candidate)
                                }
                            }
                            .pickerStyle(.segmented)
                            .frame(width: 112)
                        }
                    }
                }
            }
            // A size out of bounds is refused here, before anything is made.
            if isCustom && geometry == nil {
                Text("Each edge is \(PageBounds.description) points.")
                    .font(Macaron.body(.caption))
                    .foregroundStyle(theme.muted.color)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, Spacing.xs)
            }
        }
        .padding(NewMenu.padding)
    }

    /// The person's own templates before the plain papers, in a row that
    /// scrolls when they don't all fit. The four plain ones fill it.
    private var papers: some View {
        // With more than fit, the last one showing is cut by the edge, which
        // says there are more.
        let column = rowWidth / (workspace.templates.templates.isEmpty ? 4 : 4.5)
        return ScrollViewReader { row in
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: 0) {
                    ForEach(workspace.templates.templates) { saved in
                        PaperCap(paper: saved.paper.dated(), name: saved.name, geometry: saved.size ?? .letter, isHeld: held == .saved(saved.id), width: column) { choose(saved) }
                            .id(Held.saved(saved.id))
                    }
                    ForEach(DrawnPaper.allCases, id: \.self) { candidate in
                        let template = Self.plain(candidate)
                        PaperCap(paper: template, name: PageNames.paper(candidate), isHeld: held == .plain(candidate), width: column) { paper = template }
                            .id(Held.plain(candidate))
                    }
                }
                .padding(.vertical, Spacing.m)
            }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { rowWidth = $0 }
            .onChange(of: workspace.templates.templates.map(\.id), initial: true) {
                // No farther than the one held needs, so as many of the person's
                // own as fit are what is seen first.
                if let held { row.scrollTo(held) }
            }
        }
        .environment(\.templateArt, art)
        .task {
            art = TemplateArt(library: workspace.library.store.templateAssets)
            await workspace.templates.reload()
        }
    }

    private enum Held: Hashable {
        case saved(TemplateID)
        case plain(DrawnPaper)
    }

    /// The cap that wears the ring. The last notebook's paper may be neither.
    private var held: Held? {
        if let saved = workspace.templates.holding(paper) { return .saved(saved.id) }
        // Dots as far apart as they were before 2026-12-23 are dots still.
        return DrawnPaper.allCases.first { Self.plain($0) == paper || PageTemplate($0) == paper }.map(Held.plain)
    }

    private static func plain(_ pattern: DrawnPaper) -> PageTemplate { pattern == .dotted ? TemplateStyle.dotted.template : PageTemplate(pattern) }

    /// One that prints something takes the page that was drawn for.
    private func choose(_ saved: SavedTemplate) {
        paper = saved.paper
        guard let edges = saved.size else { return }
        let matched = PageSize.matching(edges)
        size = matched.size
        orientation = matched.orientation
        customWidth = Self.typed(edges.width)
        customHeight = Self.typed(edges.height)
    }

    private var sizeMenu: some View {
        Menu {
            Picker("Size", selection: choice) {
                ForEach(PageSize.named, id: \.self) { named in
                    Text(PageNames.size(named)).tag(SizeChoice.named(named))
                }
                Text(PageNames.customSize).tag(SizeChoice.custom)
            }
        } label: {
            HStack(spacing: Spacing.xs) {
                Text(isCustom ? PageNames.customSize : PageNames.size(size))
                IconView(.choose).font(Macaron.title(.caption2))
            }
            .font(Macaron.body(.subheadline))
            .foregroundStyle(theme.muted.color)
            .frame(minHeight: 44)
            .contentShape(.rect)
        }
    }

    private func edge(_ label: String, text: Binding<String>) -> some View {
        HStack(spacing: Spacing.s) {
            Text(label)
                .font(Macaron.body(.subheadline))
                .foregroundStyle(theme.text.color)
            TextField(label, text: text)
                .font(Macaron.body(.subheadline).monospacedDigit())
                .foregroundStyle(theme.muted.color)
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .onChange(of: text.wrappedValue) { _, _ in pushCustom() }
        }
        .frame(maxWidth: .infinity)
    }

    private func submit() {
        guard let geometry else { return }
        create(name, geometry, paper)
    }

    private var geometry: PageGeometry? { size.geometry(orientation) }

    /// What the menu selects. `PageSize.custom` carries the two numbers and
    /// so changes with every keystroke; a selection has to stand still.
    private enum SizeChoice: Hashable {
        case named(PageSize)
        case custom
    }

    private var isCustom: Bool {
        if case .custom = size { return true }
        return false
    }

    private var choice: Binding<SizeChoice> {
        Binding(
            get: { isCustom ? .custom : .named(size) },
            set: { selection in
                switch selection {
                case .named(let named): size = named
                case .custom: pushCustom()
                }
            }
        )
    }

    /// Text that is not a number becomes `.nan`, which fails `PageBounds`
    /// and so is refused, rather than defaulting to a size nobody typed. A
    /// custom size is taken exactly as typed, so it says its own
    /// orientation and the picker for one goes.
    private func pushCustom() {
        size = .custom(width: Double(customWidth) ?? .nan, height: Double(customHeight) ?? .nan)
    }

    private static func typed(_ edge: Double) -> String { String(format: "%g", edge) }
}
