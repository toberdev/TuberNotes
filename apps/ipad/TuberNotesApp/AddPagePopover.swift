import SwiftUI
import TNEditor
import TNModel
import VisionKit

/// What the Add page panel asks the editor to open, and where the pages it
/// makes go. Each ask is its own, so the same row tapped twice is two.
struct NewPageRequest: Equatable {
    enum Source {
        case templates, image, scan, camera, pdf
    }

    let id = UUID()
    let source: Source
    let place: EditorViewModel.NewPagePlace
}

extension EnvironmentValues {
    /// The editor's, which presents the pickers. The panel is put up by
    /// whichever button was tapped, and none of them hears of this.
    @Entry var newPageRequest: Binding<NewPageRequest?> = .constant(nil)
}

/// Add page, out of the button that asked for it: where the page goes, a
/// template to tap, which adds the page at once, and everything else a page
/// can be made from. The first template is this page's, so the common case,
/// another page like this one, is one tap.
struct AddPagePopover: View {
    let editor: EditorViewModel
    /// Opens the template picker.
    let onMore: () -> Void

    @Environment(Workspace.self) private var workspace
    @Environment(\.dismiss) private var dismiss
    @Environment(\.macaron) private var theme
    @Environment(\.newPageRequest) private var request
    @State private var place = EditorViewModel.NewPagePlace.after
    @State private var art: TemplateArt?

    /// As wide as New's menu, and laid out as it is.
    private static let width = NewMenu.width
    private static let shown = 3
    private static let tile: CGFloat = 88

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            Text("Add page")
                .font(Macaron.title(.subheadline))
                .foregroundStyle(theme.text.color)
                .frame(maxWidth: .infinity)
                .padding(.top, Spacing.xs)

            GlassTrack {
                ForEach(EditorViewModel.NewPagePlace.allCases, id: \.self) { candidate in
                    GlassSegment(title: PageNames.place(candidate), isChosen: place == candidate) { place = candidate }
                }
            }

            VStack(alignment: .leading, spacing: Spacing.s) {
                MacaronHeading(text: "Recent templates")
                HStack(alignment: .top, spacing: 0) {
                    ForEach(Array(offered.enumerated()), id: \.element) { index, template in
                        if index > 0 { Spacer(minLength: Spacing.s) }
                        TemplateTile(
                            template: template,
                            geometry: geometry(for: template),
                            appearance: editor.appearance,
                            caption: caption(of: template),
                            width: Self.tile,
                            beside: editor.newPageGeometry
                        ) { add(template) }
                    }
                }
            }
            .padding(.horizontal, Spacing.xs)
            .padding(.vertical, Spacing.xs)

            LibraryTray {
                LibraryTrayCard {
                    LibraryTrayButton(title: "More templates", icon: .grid, isFirst: true) { ask(.templates) }
                    LibraryTrayButton(title: "Image", icon: .photo) { ask(.image) }
                    if VNDocumentCameraViewController.isSupported {
                        LibraryTrayButton(title: "Scan documents", icon: .scan) { ask(.scan) }
                    }
                    // The camera raises when there is none, as on the simulator.
                    if UIImagePickerController.isSourceTypeAvailable(.camera) {
                        LibraryTrayButton(title: "Take photo", icon: .camera) { ask(.camera) }
                    }
                    LibraryTrayButton(title: "Import PDF, Word or PowerPoint", icon: .importFile) { ask(.pdf) }
                }
            }
        }
        .padding(NewMenu.padding)
        .frame(width: Self.width)
        .environment(\.templateArt, art)
        .task {
            art = TemplateArt(library: workspace.library.store.templateAssets, notebook: editor.assets)
            await workspace.templates.reload()
        }
    }

    /// A saved template goes by its name, this page's too.
    private func caption(of template: PageTemplate) -> String {
        if let saved = workspace.templates.holding(template) { return saved.name }
        // Its dates, which are too small to read on it.
        if let planner = template.planner { return PlannerWords().title(planner) }
        return template == editor.currentTemplate ? "Current template" : PageNames.template(template)
    }

    /// The page a saved template's artwork was drawn for, and otherwise one
    /// like the page being read.
    private func geometry(for template: PageTemplate) -> PageGeometry {
        guard template.undated != editor.currentTemplate?.undated, let size = workspace.templates.holding(template)?.size else { return editor.newPageGeometry }
        return size
    }

    /// This page's template, then the ones used last, none twice.
    private var offered: [PageTemplate] {
        workspace.app.offeredTemplates(after: editor.currentTemplate, count: Self.shown).map { editor.dated($0, at: place) }
    }

    private func add(_ template: PageTemplate) {
        let place = place, geometry = geometry(for: template), shelf = workspace.templates
        dismiss()
        workspace.app.used(template)
        Task { await editor.addPage(place, template: template, geometry: geometry, artwork: await shelf.asset(of: template)?.data) }
    }

    private func ask(_ source: NewPageRequest.Source) {
        dismiss()
        request.wrappedValue = NewPageRequest(source: source, place: place)
        if source == .templates { onMore() }
    }
}

extension View {
    /// Add page as a popover off this view, on the kit's frosted glass.
    func addPagePopover(isPresented: Binding<Bool>, editor: EditorViewModel, onMore: @escaping () -> Void) -> some View {
        frostedPopover(isPresented: isPresented) {
            AddPagePopover(editor: editor, onMore: onMore)
        }
    }
}
