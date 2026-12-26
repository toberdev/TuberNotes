import PhotosUI
import SwiftUI
import TNCore
import TNEditor
import TNLibrary
import TNModel

/// What the catalogue is called. `PageSize` and `DrawnPaper` carry no names
/// on purpose: a display name is the app's, and this is its one home.
enum PageNames {
    static func size(_ size: PageSize) -> String {
        switch size {
        case .standard: "Standard"
        case .letter: "US Letter"
        case .a4: "A4"
        case .a5: "A5"
        case .iPadPro13: "iPad Pro 13\""
        case .square: "Square"
        case .custom: customSize
        }
    }

    /// Its own constant because the picker offers Custom before there are two
    /// numbers to make a `PageSize.custom` out of.
    static let customSize = "Custom"

    static func orientation(_ orientation: PageOrientation) -> String {
        switch orientation {
        case .portrait: "Portrait"
        case .landscape: "Landscape"
        }
    }

    /// A kind of paper goes by the name of its plain template.
    static func paper(_ paper: DrawnPaper) -> String { template(PageTemplate(paper)) }

    static func place(_ place: EditorViewModel.NewPagePlace) -> String {
        switch place {
        case .before: "Before"
        case .after: "After"
        case .last: "Last page"
        }
    }

    /// What creating without the sheet would make. Portrait is left unsaid,
    /// as the sizes are stated portrait; landscape would otherwise be a
    /// caption that disagrees with the page it names.
    static func setup(_ setup: NotebookSetup?) -> String {
        let matched = PageSize.matching(setup?.geometry ?? .letter)
        let turned = matched.orientation == .landscape ? " \(orientation(.landscape))" : ""
        return "\(size(matched.size))\(turned), \(template(setup?.paper ?? .blank))"
    }
}

/// One paper, shown as the page it makes: white paper with the ring, and
/// its rules drawn small in the colour a page rules in, which no theme
/// changes. A saved template is a whole small page of it instead, since what
/// makes it the person's own is where things are. The chosen one takes the
/// accent's ring.
struct PaperCap: View {
    let paper: PageTemplate
    let name: String
    /// The page a saved template is shown as; nil for a plain paper.
    var geometry: PageGeometry?
    let isHeld: Bool
    /// Its column's, so a long name is cut short of its neighbor's; nil
    /// where every name is short.
    var width: CGFloat?
    let select: () -> Void

    @Environment(\.macaron) private var theme

    private static let side: CGFloat = 56

    var body: some View {
        VStack(spacing: Macaron.rowGap) {
            Keycap(
                fill: theme.paper,
                size: CGSize(width: Self.side, height: Self.side),
                radius: Macaron.chipRadius,
                style: .card,
                isHeld: isHeld,
                action: select
            ) {
                if let geometry { page(geometry) } else { marks }
            }
            Text(name)
                .font(Macaron.body(.caption2))
                .foregroundStyle(theme.muted.color)
                .lineLimit(1)
                .padding(.horizontal, Spacing.xxs)
        }
        .frame(width: width)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(PageNames.spoken(paper, called: name))
        .accessibilityAddTraits(isHeld ? [.isButton, .isSelected] : .isButton)
    }

    private func page(_ geometry: PageGeometry) -> some View {
        let shape = RoundedRectangle(cornerRadius: Spacing.xxs, style: .continuous)
        return TemplatePicture(template: paper, geometry: geometry, appearance: .light)
            .clipShape(shape)
            .overlay { shape.strokeBorder(theme.edge, lineWidth: Macaron.line) }
            .frame(width: Self.side - 2 * Spacing.s, height: Self.side - 2 * Spacing.s)
    }

    private var marks: some View {
        // One color for all four: a page's own dots are too faint this small.
        let rule = DrawnPaper.markColor.color, pattern = paper.pattern
        return Canvas { context, size in
            let step = size.width / 4
            var path = Path()
            switch pattern {
            case .blank:
                break
            case .lined:
                for row in 1..<4 {
                    path.move(to: CGPoint(x: 0, y: step * CGFloat(row)))
                    path.addLine(to: CGPoint(x: size.width, y: step * CGFloat(row)))
                }
            case .grid:
                for index in 1..<4 {
                    path.move(to: CGPoint(x: 0, y: step * CGFloat(index)))
                    path.addLine(to: CGPoint(x: size.width, y: step * CGFloat(index)))
                    path.move(to: CGPoint(x: step * CGFloat(index), y: 0))
                    path.addLine(to: CGPoint(x: step * CGFloat(index), y: size.height))
                }
            case .dotted:
                for row in 1..<4 {
                    for column in 1..<4 {
                        path.addEllipse(
                            in: CGRect(x: step * CGFloat(column) - 1, y: step * CGFloat(row) - 1, width: 2, height: 2)
                        )
                    }
                }
            }
            if pattern == .dotted {
                context.fill(path, with: .color(rule))
            } else {
                context.stroke(path, with: .color(rule), lineWidth: 1.5)
            }
        }
        .frame(width: Macaron.chip, height: Macaron.chip)
    }
}

/// The template picker: a page of the template as it would be, what can be
/// changed about it beside that, and every template under them. One sheet
/// both adds a page and changes the one being read, and nothing happens to
/// either until its button is tapped.
struct TemplateSheet: View {
    enum Purpose: Equatable {
        case add(EditorViewModel.NewPagePlace)
        /// The page being read, and no other.
        case change
    }

    let editor: EditorViewModel
    let purpose: Purpose
    /// Asks for a photo as this page's paper, once the sheet has gone.
    let pickPhoto: () -> Void

    @Environment(Workspace.self) private var workspace
    @Environment(\.dismiss) private var dismiss
    @Environment(\.macaron) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var template: PageTemplate
    /// The color the templates are shown in, once one has been picked: until
    /// then each is in its own, and a legal pad is yellow among white ones.
    @State private var color: PaperColor?
    @State private var size: PageSize
    @State private var orientation: PageOrientation
    /// The text as typed, not a number: a half-typed edge is not a size,
    /// and parsing it back out of `size` would fight the person typing.
    @State private var customWidth: String
    @State private var customHeight: String
    /// The thumbnails' shape: the page's as the sheet opened. The preview
    /// takes another shape and they don't, so the sheet keeps its height
    /// under the finger.
    @State private var tileShape: PageGeometry
    /// The saved template last tapped, which tells it from its duplicate.
    @State private var chosen: TemplateID?
    @State private var art: TemplateArt?

    /// Which of its pages the sheet is on: the templates, the page's own
    /// paper being changed, or a template being made or edited to be kept.
    @State private var stage = Stage.picker
    @State private var draft: TemplateDraft
    @State private var opened: TemplateDraft
    @State private var renaming: SavedTemplate?
    @State private var newName = ""
    @State private var deleting: SavedTemplate?
    @State private var isPickingImage = false
    @State private var image: PhotosPickerItem?
    @State private var isPickingPDF = false
    @State private var problem: String?
    @State private var isSaving = false

    private enum Stage { case picker, customizing, keeping }

    static let width: CGFloat = 5 * tile + 4 * Spacing.l + 2 * MacaronRadius.sheetInset
    /// One height for every page of the sheet, taller than most have room
    /// for, so nothing moves under the finger as a setting adds a row.
    static let height: CGFloat = 1000
    private static let tile: CGFloat = 100
    /// Short enough that both groups clear the foot of the sheet on an
    /// 11-inch iPad on its side, where the rest scrolls.
    private static let preview = CGSize(width: 178, height: 230)

    @MainActor init(editor: EditorViewModel, purpose: Purpose, pickPhoto: @escaping () -> Void = {}) {
        self.editor = editor
        self.purpose = purpose
        self.pickPhoto = pickPhoto
        let template = editor.dated(editor.currentTemplate ?? .blank, at: Self.place(of: purpose))
        _template = State(initialValue: template)
        _draft = State(initialValue: TemplateDraft(paper: template))
        _opened = State(initialValue: TemplateDraft(paper: template))
        _color = State(initialValue: template.color == TemplateStyle(template)?.template.color ? nil : template.color)
        let edges = purpose == .change ? editor.currentPageGeometry : editor.newPageGeometry
        let opened = PageSize.matching(edges)
        _size = State(initialValue: opened.size)
        _orientation = State(initialValue: opened.orientation)
        _tileShape = State(initialValue: edges)
        _customWidth = State(initialValue: Self.typed(edges.width))
        _customHeight = State(initialValue: Self.typed(edges.height))
    }

    var body: some View {
        // The editor comes in from the trailing side and the templates go out
        // to the leading one, as New's menu turns to its setup.
        ZStack(alignment: .top) {
            switch stage {
            case .picker: picker.transition(page(from: .leading))
            case .customizing, .keeping: editing.transition(page(from: .trailing))
            }
        }
        .clipped()
        .animation(MacaronCurve.motion(MacaronCurve.pane, reduced: reduceMotion), value: stage == .picker)
        .frame(idealWidth: Self.width, maxWidth: .infinity, idealHeight: keepsPaper ? nil : Self.height)
        .background(theme.chrome.color)
        .environment(\.templateArt, art)
        .presentationBackground(theme.chrome.color)
        .presentationCornerRadius(MacaronRadius.sheet)
        .presentationSizing(.fitted)
        // A tap beside the sheet is not a way to lose what was being made.
        .interactiveDismissDisabled(isUnsaved || stage == .customizing)
        .task {
            art = TemplateArt(library: workspace.library.store.templateAssets, notebook: editor.assets)
            await shelf.reload()
            stageForLaunch()
        }
        .photosPicker(isPresented: $isPickingImage, selection: $image, matching: .images)
        .onChange(of: image) { _, item in
            guard let item else { return }
            image = nil
            Task { await importImage(item) }
        }
        .fileImporter(isPresented: $isPickingPDF, allowedContentTypes: [.pdf]) { result in
            Task { await importPDF(result) }
        }
        .alert("Rename", isPresented: Binding { renaming != nil } set: { if !$0 { renaming = nil } }, presenting: renaming) { saved in
            TextField("Name", text: $newName)
            Button("Cancel", role: .cancel) {}
            Button("Rename") { Task { await shelf.rename(saved, to: newName) } }
        }
        .alert(deleting.map { "Delete \($0.name)?" } ?? "", isPresented: Binding { deleting != nil } set: { if !$0 { deleting = nil } }, presenting: deleting) { saved in
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive) { Task { await workspace.app.deleteTemplate(saved) } }
        } message: { _ in
            Text("Pages made with it stay as they are.")
        }
        .modifier(TemplateProblem(shelf: shelf, problem: $problem))
    }

    private var shelf: TemplateShelf { workspace.templates }

    /// The saved template the page would be on, if it is one's to the last
    /// detail.
    private var held: SavedTemplate? {
        shelf.templates.first { $0.id == chosen && $0.paper.undated == template.undated } ?? shelf.holding(template)
    }

    private func page(from edge: Edge) -> AnyTransition { reduceMotion ? .opacity : .move(edge: edge) }

    private var picker: some View {
        VStack(spacing: 0) {
            TemplateBar(title: title, isBack: false, action: keepsPaper ? nil : action, isEnabled: canApply, leave: { dismiss() }, act: apply)
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.xl) {
                    if keepsPaper {
                        Text("Photos and PDF pages keep their paper.")
                            .font(Macaron.body(.body))
                            .foregroundStyle(theme.text.color)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        ViewThatFits(in: .horizontal) {
                            HStack(alignment: .top, spacing: Spacing.xl) {
                                preview
                                settings.frame(minWidth: 280)
                            }
                            VStack(spacing: Spacing.l) {
                                preview
                                settings
                            }
                        }
                        mine
                        group("Essentials", TemplateStyle.essentials)
                        group("Writing papers", TemplateStyle.writing)
                        group("Dated planners", TemplateStyle.dated)
                        group("Planners", TemplateStyle.planning)
                        group("Music", TemplateStyle.musical)
                        elsewhere
                    }
                }
                .padding(MacaronRadius.sheetInset)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollIndicatorsFlash(onAppear: true)
        }
    }

    // MARK: The template editor

    /// The page's own paper keeps the sheet's action, so a page can be made
    /// without going back; a template being kept has Save.
    private var editing: some View {
        let isKeeping = stage == .keeping
        return VStack(spacing: 0) {
            TemplateBar(
                title: !isKeeping ? "Customize" : draft.original == nil ? "New template" : "Edit template", isBack: true,
                action: isKeeping ? "Save" : action,
                isEnabled: isKeeping ? draft.original == nil || draft.differs(from: opened) : canApply,
                isUnsaved: isUnsaved,
                leave: { stage = .picker },
                act: isKeeping ? save : apply
            )
            TemplateEditor(
                draft: isKeeping ? $draft : Binding { TemplateDraft(paper: template) } set: { template = $0.paper },
                isKeeping: isKeeping,
                geometry: isKeeping ? draft.size ?? tileShape : geometry ?? editor.currentPageGeometry,
                appearance: editor.appearance,
                choosePage: choosePage,
                keep: isKeeping ? nil : { Task { await keepCurrent() } }
            )
        }
    }

    /// A template being kept that would be lost with the sheet.
    private var isUnsaved: Bool { stage == .keeping && draft.differs(from: opened) }

    private func edit(_ next: TemplateDraft) {
        draft = next
        opened = next
        stage = .keeping
    }

    /// The paper as it stands, to be named and kept.
    private func keepCurrent() async {
        var next = TemplateDraft(paper: template)
        if let ref = template.artwork?.asset {
            next.size = held?.size ?? geometry ?? editor.newPageGeometry
            if await shelf.asset(of: template) == nil {
                guard let data = try? await editor.assets.readAsset(ref) else {
                    problem = "This template's artwork couldn't be read."
                    return
                }
                next.asset = TemplateAsset(ref: ref, data: data)
            }
        }
        edit(next)
    }

    private func save() {
        guard !isSaving else { return }
        isSaving = true
        let draft = draft
        Task {
            defer { isSaving = false }
            guard let saved = await workspace.app.keep(draft) else { return }
            choose(saved)
            stage = .picker
        }
    }

    private func importImage(_ item: PhotosPickerItem) async {
        guard let data = try? await item.loadTransferable(type: Data.self), let next = await TemplateImport.image(data, named: "") else {
            problem = "That photo couldn't be read."
            return
        }
        await art?.offer(next.asset)
        edit(next)
    }

    private func importPDF(_ result: Result<URL, any Error>) async {
        do {
            let url = try result.get(), data = try ImportReader.read(url: url)
            guard let next = await TemplateImport.pdf(data, named: url.deletingPathExtension().lastPathComponent) else {
                problem = "That PDF couldn't be read."
                return
            }
            await art?.offer(next.asset)
            edit(next)
        } catch {
            problem = "That PDF couldn't be read."
            TNLog.event(.pages, "a template's PDF: \(error)")
        }
    }

    /// Another page of the same PDF, with everything else as it was chosen.
    private func choosePage(_ page: Int) {
        guard let source = draft.source else { return }
        Task {
            guard let next = await TemplateImport.pdf(source.pdf, page: page, named: draft.name), let printed = next.paper.artwork else {
                problem = "That page couldn't be read."
                return
            }
            await art?.offer(next.asset)
            var artwork = printed
            artwork.keepsColors = draft.paper.artwork?.keepsColors ?? false
            draft.paper = draft.paper.with(artwork: artwork)
            draft.size = next.size
            draft.asset = next.asset
            draft.source = next.source
        }
    }

    /// `-TNSheet customize|editTemplate`: on a page of the sheet's, for a
    /// screenshot.
    private func stageForLaunch() {
        switch LaunchScene.current.sheet {
        case .customize: stage = .customizing
        case .editTemplate: if let first = shelf.templates.first { edit(TemplateDraft(original: first, name: first.name, paper: first.paper, size: first.size)) }
        default: break
        }
    }

    // MARK: The bar

    private var title: String { purpose == .change ? "Change template" : "Add page" }

    private var action: String {
        switch purpose {
        case .change: "Change this page"
        case .add(.before): "Add before"
        case .add(.after): "Add after"
        case .add(.last): "Add as last page"
        }
    }

    private var keepsPaper: Bool { purpose == .change && editor.currentTemplate == nil }

    /// Where the page goes; nil for the one being read.
    private static func place(of purpose: Purpose) -> EditorViewModel.NewPagePlace? {
        if case .add(let place) = purpose { place } else { nil }
    }

    /// With the date this page would have, for a template that has one.
    private func dated(_ paper: PageTemplate) -> PageTemplate { editor.dated(paper, at: Self.place(of: purpose)) }

    private var geometry: PageGeometry? { size.geometry(orientation) }

    /// A size out of bounds, and a page that would be left as it is.
    private var canApply: Bool {
        guard let geometry else { return false }
        return purpose != .change || template != editor.currentTemplate || geometry != editor.currentPageGeometry
            || editor.isCurrentPaperRotated
    }

    private func apply() {
        let editor = editor, template = template, size = size, orientation = orientation
        dismiss()
        workspace.app.used(template)
        let shelf = shelf, purpose = purpose, canResize = canResize
        Task {
            // Nil for one the notebook holds already, as this page's own.
            let artwork = await shelf.asset(of: template)?.data
            switch purpose {
            case .add(let place): await editor.addPage(place, size: size, orientation: orientation, template: template, artwork: artwork)
            case .change where canResize: await editor.setTemplate(template, size: size, orientation: orientation, artwork: artwork)
            case .change: await editor.setTemplate(template, artwork: artwork)
            }
        }
    }

    // MARK: The page as it would be

    /// Drawn in the last size that is one while another is being typed.
    @ViewBuilder private var preview: some View {
        let geometry = geometry ?? editor.currentPageGeometry
        let shape = RoundedRectangle(cornerRadius: MacaronRadius.card, style: .continuous)
        TemplatePicture(template: template, geometry: geometry, appearance: editor.appearance)
            .clipShape(shape)
            .macaronSurface(editor.appearance.fill(.color(template.color)), radius: MacaronRadius.card, elevation: .card)
            .overlay { shape.strokeBorder(theme.edge, lineWidth: Macaron.line) }
            .frame(width: Self.preview.width, height: Self.preview.height, alignment: .top)
            .animation(MacaronCurve.motion(MacaronCurve.settle, reduced: reduceMotion), value: geometry)
    }

    // MARK: What can be changed

    private var settings: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            HStack(spacing: Spacing.s) {
                Text(held?.name ?? PageNames.template(template))
                    .font(Macaron.title(.title2))
                    .foregroundStyle(theme.text.color)
                    .lineLimit(1)
                    .contentTransition(reduceMotion ? .identity : .opacity)
                Spacer(minLength: 0)
                if let held {
                    Menu { actions(on: held) } label: {
                        IconView(.more)
                            .font(Macaron.title(.subheadline))
                            .foregroundStyle(theme.text.color)
                            .frame(width: 44, height: 44)
                            .contentShape(.rect)
                    }
                    .accessibilityLabel("\(held.name) options")
                    .transition(.opacity)
                }
            }
            // As tall with the menu as without it.
            .frame(height: 32)
            LibraryTray {
                LibraryTrayCard {
                    if canResize {
                        row("Size", isFirst: true) { sizeMenu }
                        if isCustom {
                            LibraryTrayRow {
                                edge("Width", text: $customWidth)
                                edge("Height", text: $customHeight).padding(.leading, Spacing.l)
                            }
                        } else {
                            row("Orientation") { orientationPicker }
                        }
                    }
                    if let planner = template.planner { row(Self.dating(planner.span), isFirst: !canResize) { date(of: planner) } }
                    row("Color", isFirst: !canResize && template.planner == nil) { colors }
                    if let name = PageNames.spacing(template.pattern), let spacing = template.spacing {
                        spacingRow(name, spacing)
                    }
                    // A planner's page is ruled by its date.
                    if template.planner == nil {
                        Button { stage = .customizing } label: {
                            LibraryTrayRow {
                                Text("Customize")
                                    .font(Macaron.body(.subheadline))
                                    .foregroundStyle(theme.text.color)
                                Spacer(minLength: 0)
                                IconView(.chevronRight)
                                    .font(Macaron.title(.caption2))
                                    .foregroundStyle(theme.muted.color)
                            }
                            .contentShape(.rect)
                        }
                        .buttonStyle(LibraryPressStyle())
                    }
                }
            }
            if isCustom && geometry == nil {
                Text("Each edge is \(PageBounds.description) points.")
                    .font(Macaron.body(.caption))
                    .foregroundStyle(theme.muted.color)
                    .padding(.horizontal, Spacing.xs)
            }
        }
        .animation(MacaronCurve.motion(MacaronCurve.control, reduced: reduceMotion), value: TemplateStyle(template))
        .animation(MacaronCurve.motion(MacaronCurve.control, reduced: reduceMotion), value: isCustom)
    }

    private func row(_ name: String, isFirst: Bool = false, @ViewBuilder control: () -> some View) -> some View {
        let control = control()
        return LibraryTrayRow(isFirst: isFirst) {
            Text(name)
                .font(Macaron.body(.subheadline))
                .foregroundStyle(theme.text.color)
                .fixedSize()
            Spacer(minLength: 0)
            control
        }
    }

    /// A new page is any size. The one being read changes size only while
    /// there is nothing on it to be left off its edge.
    private var canResize: Bool { purpose != .change || editor.isCurrentPageEmpty }

    private var sizeMenu: some View {
        Menu {
            Picker("Size", selection: sizeChoice) {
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

    /// The page's shape, drawn, as New notebook has it.
    private var orientationPicker: some View {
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

    private var sizeChoice: Binding<SizeChoice> {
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

    /// Text that is not a number becomes `.nan`, which fails `PageBounds` and
    /// so is refused, rather than defaulting to a size nobody typed. A custom
    /// size is taken exactly as typed, so it says its own orientation.
    private func pushCustom() {
        size = .custom(width: Double(customWidth) ?? .nan, height: Double(customHeight) ?? .nan)
    }

    private static func typed(_ edge: Double) -> String { String(format: "%g", edge) }

    // MARK: Color and spacing

    private var colors: some View {
        PaperColors(color: template.color, appearance: editor.appearance) { candidate in
            color = candidate
            template = template.with(color: candidate)
        }
    }

    private static func dating(_ span: Planner.Span) -> String {
        switch span {
        case .day: "Date"
        case .week: "Week of"
        case .month: "Month of"
        }
    }

    /// Any day of the week or the month that is wanted. Weeks begin on the day
    /// this one does.
    private func date(of planner: Planner) -> some View {
        DatePicker(
            "Date",
            selection: Binding { planner.days.lowerBound.start().addingTimeInterval(43_200) } set: { day in
                template = template.with(planner: planner.of(PlannerDay(day)))
            },
            in: Planner.dates, displayedComponents: .date
        )
        .labelsHidden()
        .tint(theme.accent.color)
        .frame(minHeight: 44)
    }

    /// Whole points, so a page's spacing is a number that can be had again.
    private func spacingRow(_ name: String, _ spacing: Double) -> some View {
        let reading = PageNames.millimeters(spacing)
        return LibraryTrayRow {
            Text(name)
                .font(Macaron.body(.subheadline))
                .foregroundStyle(theme.text.color)
                .fixedSize()
            Slider(
                value: Binding { spacing } set: { free in
                    let whole = free.rounded()
                    if whole != template.spacing { template = template.with(spacing: whole) }
                },
                in: PageTemplate.spacings
            ) { Text(name) }
                .controlSize(.small)
                .tint(theme.accent.color)
                .accessibilityValue(reading)
            Text(reading)
                .font(Macaron.body(.footnote).monospacedDigit())
                .foregroundStyle(theme.muted.color)
                .frame(minWidth: 52, alignment: .trailing)
                .accessibilityHidden(true)
        }
    }

    // MARK: The templates

    /// Puts a saved template on the page the sheet is about to make. One
    /// that prints something takes the page that was drawn for.
    private func choose(_ saved: SavedTemplate) {
        template = dated(saved.paper)
        chosen = saved.id
        guard let edges = saved.size, canResize else { return }
        let matched = PageSize.matching(edges)
        size = matched.size
        orientation = matched.orientation
        customWidth = Self.typed(edges.width)
        customHeight = Self.typed(edges.height)
    }

    /// The person's own, before any of the app's, with a way to make one
    /// always in the first place.
    private var mine: some View {
        grid("My templates") {
            Menu {
                Button("New template", icon: .newChat) { Task { await keepCurrent() } }
                Button("From an image", icon: .photo) { isPickingImage = true }
                Button("From a PDF", icon: .page) { isPickingPDF = true }
            } label: {
                TemplateAddTile(width: Self.tile, height: TemplateTile.height(of: tileShape, width: Self.tile))
            }
            .accessibilityLabel("New template")
            ForEach(shelf.templates) { saved in
                TemplateTile(
                    template: dated(saved.paper),
                    geometry: saved.size ?? tileShape,
                    appearance: editor.appearance,
                    caption: saved.name,
                    width: Self.tile,
                    beside: tileShape,
                    isChosen: saved.id == held?.id
                ) { choose(saved) }
                .contextMenu { actions(on: saved) }
                .transition(.appear(reduced: reduceMotion))
            }
        }
        .animation(MacaronCurve.motion(MacaronCurve.control, reduced: reduceMotion), value: shelf.templates.map(\.id))
    }

    @ViewBuilder private func actions(on saved: SavedTemplate) -> some View {
        Button("Edit", icon: .customize) {
            edit(TemplateDraft(original: saved, name: saved.name, paper: saved.paper, size: saved.size))
        }
        Button("Rename", icon: .rename) {
            newName = saved.name
            renaming = saved
        }
        Button("Duplicate", icon: .duplicate) { Task { await shelf.duplicate(saved) } }
        Button("Delete", icon: .trash, role: .destructive) { deleting = saved }
    }

    private func grid(_ name: String, @ViewBuilder tiles: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            MacaronHeading(text: name)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: Self.tile), spacing: Spacing.l, alignment: .top)], alignment: .leading, spacing: Spacing.l, content: tiles)
        }
    }

    private func group(_ name: String, _ styles: [TemplateStyle]) -> some View {
        grid(name) {
            ForEach(styles, id: \.self) { style in
                let isChosen = style == TemplateStyle(template) && held == nil
                let offered = isChosen ? template : dated(style.template.with(color: color ?? style.template.color))
                TemplateTile(
                    template: offered,
                    geometry: tileShape,
                    appearance: editor.appearance,
                    caption: style.name,
                    width: Self.tile,
                    isChosen: isChosen
                ) { template = offered }
            }
        }
    }

    /// Paper that is no template: a picture of this page, another page's
    /// photo or PDF page, or a photo. Each acts at once.
    @ViewBuilder private var elsewhere: some View {
        switch purpose {
        case .add(let place):
            let sources = editor.pagesWithAssetPaper
            LibraryTray {
                LibraryTrayCard {
                    LibraryTrayButton(title: "This page, flattened", icon: .copy, isFirst: true) {
                        let editor = editor, size = size, orientation = orientation
                        dismiss()
                        Task { await editor.addPageFlatteningCurrentPage(place, size: size, orientation: orientation) }
                    }
                    if !sources.isEmpty {
                        Menu {
                            ForEach(sources, id: \.page) { source in
                                Button("Page \(source.number)") {
                                    let editor = editor, size = size, orientation = orientation
                                    dismiss()
                                    Task { await editor.addPage(place, size: size, orientation: orientation, paperFrom: source.page) }
                                }
                            }
                        } label: {
                            LibraryTrayRow {
                                IconView(.copy)
                                    .font(Macaron.body(.subheadline))
                                    .foregroundStyle(theme.muted.color)
                                    .frame(width: 24)
                                Text("Paper from another page")
                                    .font(Macaron.body(.subheadline))
                                    .foregroundStyle(theme.text.color)
                                Spacer(minLength: 0)
                                IconView(.choose)
                                    .font(Macaron.title(.caption2))
                                    .foregroundStyle(theme.muted.color)
                            }
                            .contentShape(.rect)
                        }
                    }
                }
            }
            .disabled(geometry == nil)
        case .change where canResize:
            LibraryTray {
                LibraryTrayCard {
                    LibraryTrayButton(title: "Image", icon: .photo, isFirst: true) {
                        pickPhoto()
                        dismiss()
                    }
                }
            }
        case .change:
            EmptyView()
        }
    }
}

/// The bar over a page of a template sheet: the way out or back on the
/// leading side, and on the trailing one the action, in the ink, as New
/// notebook has them.
struct TemplateBar: View {
    let title: String
    let isBack: Bool
    /// Nil when there is nothing to do here.
    let action: String?
    let isEnabled: Bool
    /// Asks before leaving what would be lost.
    var isUnsaved = false
    let leave: () -> Void
    let act: () -> Void

    @Environment(\.macaron) private var theme
    @State private var isAsking = false

    var body: some View {
        ZStack {
            Text(title)
                .font(Macaron.title(.body))
                .foregroundStyle(theme.text.color)
                .lineLimit(1)
            HStack {
                Button { if isUnsaved { isAsking = true } else { leave() } } label: {
                    IconView(isBack ? .chevronLeft : .close)
                        .font(Macaron.title(.subheadline))
                        .foregroundStyle(theme.text.color)
                        .frame(width: 44, height: 44)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isBack ? "Back" : "Close")
                .confirmationDialog("Discard changes?", isPresented: $isAsking, titleVisibility: .visible) {
                    Button("Discard", role: .destructive, action: leave)
                }
                Spacer()
                if let action { LibraryActionButton(title: action, isEnabled: isEnabled, action: act) }
            }
        }
        .padding(.leading, Spacing.s)
        .padding(.trailing, MacaronRadius.sheetInset)
        .frame(height: 60)
        .overlay(alignment: .bottom) { Rectangle().fill(theme.hairline).frame(height: Macaron.line) }
    }
}

/// The first place among a person's templates: an empty page with a plus.
private struct TemplateAddTile: View {
    let width: CGFloat
    let height: CGFloat

    @Environment(\.macaron) private var theme

    var body: some View {
        VStack(spacing: Spacing.s) {
            RoundedRectangle(cornerRadius: MacaronRadius.tile, style: .continuous)
                .strokeBorder(theme.edge, style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                .overlay {
                    IconView(.plus)
                        .font(Macaron.body(.title2))
                        .foregroundStyle(theme.muted.color)
                }
                .frame(width: width, height: height)
            Text("New template")
                .font(Macaron.body(.caption))
                .foregroundStyle(theme.muted.color)
                .lineLimit(1)
        }
        .frame(width: width)
        .contentShape(.rect)
    }
}

/// Says over a template sheet what could not be done, since the app's own
/// banner is behind it.
struct TemplateProblem: ViewModifier {
    let shelf: TemplateShelf
    @Binding var problem: String?

    private var said: String? { problem ?? shelf.refusal }

    func body(content: Content) -> some View {
        content.alert(said ?? "", isPresented: Binding { said != nil } set: { if !$0 { clear() } }) {
            Button("OK", action: clear)
        }
    }

    private func clear() {
        problem = nil
        shelf.refusal = nil
    }
}

/// Save as template: what the page holds, to be named and changed before it
/// is kept.
struct SaveTemplateSheet: View {
    let editor: EditorViewModel

    @Environment(Workspace.self) private var workspace
    @Environment(\.dismiss) private var dismiss
    @Environment(\.macaron) private var theme
    @State private var draft: TemplateDraft
    @State private var art: TemplateArt?
    @State private var problem: String?
    @State private var isSaving = false
    private let opened: TemplateDraft

    init(editor: EditorViewModel, draft: TemplateDraft) {
        self.editor = editor
        opened = draft
        _draft = State(initialValue: draft)
    }

    var body: some View {
        VStack(spacing: 0) {
            TemplateBar(
                title: "New template", isBack: false, action: "Save", isEnabled: true,
                isUnsaved: draft.differs(from: opened),
                leave: { dismiss() },
                act: save
            )
            TemplateEditor(
                draft: $draft, isKeeping: true, geometry: draft.size ?? editor.newPageGeometry, appearance: editor.appearance
            )
        }
        .frame(idealWidth: TemplateSheet.width, maxWidth: .infinity, idealHeight: TemplateSheet.height)
        .background(theme.chrome.color)
        .environment(\.templateArt, art)
        .presentationBackground(theme.chrome.color)
        .presentationCornerRadius(MacaronRadius.sheet)
        .presentationSizing(.fitted)
        .interactiveDismissDisabled(draft.differs(from: opened))
        .task {
            let art = TemplateArt(library: workspace.library.store.templateAssets, notebook: editor.assets)
            await art.offer(opened.asset)
            self.art = art
        }
        .modifier(TemplateProblem(shelf: workspace.templates, problem: $problem))
    }

    private func save() {
        guard !isSaving else { return }
        isSaving = true
        let draft = draft
        Task {
            defer { isSaving = false }
            guard await workspace.app.keep(draft) != nil else { return }
            dismiss()
        }
    }
}
