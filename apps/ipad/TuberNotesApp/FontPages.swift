import Observation
import SwiftUI
import TNEditor
import TNModel
import TNRender
import UniformTypeIdentifiers

/// The pages of the Fonts place, pushed in Settings or in the sheet the font
/// menus open.
enum FontRoute: Hashable {
    /// Google's list.
    case google
    /// One family's page, held or Google's.
    case font(String)
    case install(String)
    case license(String)
}

struct FontRoutePage: View {
    let route: FontRoute

    var body: some View {
        switch route {
        case .google: GoogleFontsPage()
        case .font(let name): FontPage(name: name)
        case .install(let name): FontInstallPage(name: name)
        case .license(let name): FontLicensePage(name: name)
        }
    }
}

/// The words the Fonts place was opened for: what they are in, and where a
/// choice goes. Absent in Settings, where there is nothing to choose for.
@MainActor
@Observable
final class FontPick {
    /// The font chosen last, which the words are in now.
    private(set) var held: TextFont
    @ObservationIgnored private let editor: EditorViewModel

    init(_ asked: FontsAsk, of editor: EditorViewModel) {
        held = asked.held
        self.editor = editor
    }

    func choose(_ font: TextFont) {
        held = font
        editor.chooseFont(font)
    }

    func close() { editor.putFontsAway() }
}

/// The Fonts place as the font menus open it, over the page.
struct FontSheet: View {
    @Environment(Workspace.self) private var workspace
    @State private var path: [SettingsRoute] = []
    @State private var pick: FontPick

    /// The width of a row's name and its button within one glance.
    private static let size = CGSize(width: 580, height: 860)

    init(editor: EditorViewModel, asked: FontsAsk) {
        _pick = State(initialValue: FontPick(asked, of: editor))
    }

    var body: some View {
        let theme = workspace.theme
        NavigationStack(path: $path) {
            FontsPage()
                .navigationDestination(for: SettingsRoute.self) { route in
                    if case .fonts(let route) = route { FontRoutePage(route: route) }
                }
        }
        .environment(pick)
        .environment(\.macaron, theme)
        .tint(theme.accent.color)
        .frame(minWidth: 0, idealWidth: Self.size.width, maxWidth: .infinity, idealHeight: Self.size.height)
        .presentationBackground(theme.ground.color)
        .presentationCornerRadius(MacaronRadius.sheet)
        .presentationSizing(.fitted)
    }
}

/// The fonts added to the app, and the ways to add one.
struct FontsPage: View {
    @Environment(Workspace.self) private var workspace
    @Environment(FontPick.self) private var pick: FontPick?
    @Environment(\.macaron) private var theme
    @State private var isAdding = false
    @State private var isPickingSystem = false
    @State private var refusal: String?

    private var shelf: FontShelf { workspace.fonts }

    var body: some View {
        SettingsPageBody(title: "Fonts") {
            if case .family(let name)? = pick?.held, let missing {
                SettingsTrayGroup {
                    switch missing {
                    case .google(let font): GoogleFontRow(font: font, isOffered: true)
                    case .file: SettingsRowFace(title: name, detail: "Not on this iPad. Add its font file to use it.") { EmptyView() }
                    }
                }
            }
            SettingsTrayGroup {
                SettingsLinkRow(title: "Google Fonts", symbol: .web, route: .fonts(.google))
                if pick != nil {
                    SettingsButtonRow(title: "Fonts on this iPad", symbol: .text) { isPickingSystem = true } accessory: { SettingsChevron() }
                        .popover(isPresented: $isPickingSystem) {
                            SystemFontPicker { family in
                                pick?.choose(.family(family))
                                pick?.close()
                            }
                        }
                }
                SettingsButtonRow(title: "Add font file", symbol: .importFile) { isAdding = true } accessory: { EmptyView() }
            }
            if !shelf.held.isEmpty {
                SettingsTrayGroup(title: "Added") {
                    ForEach(shelf.held) { HeldFontRow(font: $0) }
                }
            }
        }
        .fileImporter(isPresented: $isAdding, allowedContentTypes: ImportReader.fonts, allowsMultipleSelection: true) { result in
            Task { refusal = await workspace.addFonts(result) }
        }
        .alert(refusal ?? "", isPresented: Binding(get: { refusal != nil }, set: { if !$0 { refusal = nil } })) {
            Button("OK", role: .cancel) {}
        }
        .task { await shelf.readList() }
        .modifier(WatchesFonts())
    }

    private enum Missing { case google(GoogleFont), file }

    /// The way to the font the words name, when this iPad lacks it.
    private var missing: Missing? {
        guard let held = pick?.held, case .family(let name) = held, !held.isHere, shelf.list != nil else { return nil }
        return shelf.google(name).map(Missing.google) ?? .file
    }
}

/// Up while a page that shows fonts on their way in is up, so what becomes
/// of them is said there and not in a banner behind it.
struct WatchesFonts: ViewModifier {
    @Environment(Workspace.self) private var workspace

    func body(content: Content) -> some View {
        content
            .onAppear { workspace.fonts.watchers += 1 }
            .onDisappear { workspace.fonts.watchers -= 1 }
    }
}

/// A font the app holds, written in itself. For words that want one it is a
/// choice, with its page behind the button at its end; in Settings the row
/// is its page.
struct HeldFontRow: View {
    let font: HeldFont

    @Environment(FontPick.self) private var pick: FontPick?
    @Environment(\.macaron) private var theme

    var body: some View {
        if let pick {
            let isHeld = pick.held == .family(font.family)
            HStack(spacing: 0) {
                Button {
                    pick.choose(.family(font.family))
                    pick.close()
                } label: {
                    face {
                        IconView(.check)
                            .font(Macaron.title(.subheadline))
                            .foregroundStyle(theme.accent.color)
                            .opacity(isHeld ? 1 : 0)
                            .accessibilityHidden(true)
                    }
                }
                .buttonStyle(SettingsRowStyle())
                .accessibilityAddTraits(isHeld ? .isSelected : [])
                NavigationLink(value: SettingsRoute.fonts(.font(font.name))) {
                    IconView(.info)
                        .font(Macaron.body(.body))
                        .foregroundStyle(theme.muted.color)
                        .frame(width: 44, height: 44)
                        .contentShape(.rect)
                }
                .buttonStyle(PressGive())
                .accessibilityLabel("About \(font.name)")
                .padding(.trailing, Spacing.s)
            }
        } else {
            NavigationLink(value: SettingsRoute.fonts(.font(font.name))) { face { SettingsChevron() } }
                .buttonStyle(SettingsRowStyle())
        }
    }

    private func face(@ViewBuilder accessory: @escaping () -> some View) -> some View {
        FontNameFace(name: font.name, detail: font.detail, face: .held(font.plain), accessory: accessory)
    }
}

extension HeldFont {
    var detail: String {
        let styles = faces.count == 1 ? "1 style" : "\(faces.count) styles"
        return "\(origin == .google ? "Google Fonts" : "Font file") \u{B7} \(styles) \u{B7} \(bytes.formatted(.byteCount(style: .file)))"
    }
}

/// What a font's own words are drawn with: one that is registered, or a
/// preview that is not. Nil until there is one, and the system's stands in;
/// `system` where it is not going to be asked for.
enum ShownFace {
    case system
    case held(FontFace)
    case preview(PreviewFont)

    @MainActor
    func font(size: CGFloat) -> Font {
        switch self {
        case .system: Macaron.body(.title2)
        case .held(let face): .custom(face.postScriptName, fixedSize: size)
        case .preview(let preview): Font(preview.font(size: size))
        }
    }
}

/// A font's row: its name in its own face, and a line about it.
struct FontNameFace<Accessory: View>: View {
    let name: String
    var detail: String?
    /// Words of the script it is for, where the name's letters aren't it.
    var sample: String?
    let face: ShownFace?
    @ViewBuilder var accessory: () -> Accessory

    @Environment(\.macaron) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .title2) private var size = FontMetrics.name
    @ScaledMetric(relativeTo: .title2) private var line = FontMetrics.nameLine

    var body: some View {
        HStack(spacing: Spacing.m) {
            VStack(alignment: .leading, spacing: Spacing.xs) {
                written(name, shrinks: true)
                if let sample { written(sample, shrinks: false) }
                if let detail {
                    Text(detail)
                        .font(Macaron.body(.footnote))
                        .foregroundStyle(theme.muted.color)
                        .lineLimit(2)
                }
            }
            .animation(MacaronCurve.motion(MacaronCurve.fadeIn, reduced: reduceMotion), value: face == nil)
            .frame(maxWidth: .infinity, alignment: .leading)
            accessory()
        }
        .padding(.horizontal, SettingsMetrics.rowInset)
        .padding(.vertical, Spacing.m)
        .frame(minHeight: SettingsMetrics.row)
        .contentShape(.rect)
    }

    /// The words on one line of a fixed height, so a face that arrives moves
    /// nothing, whatever its own line is. A name is whole; a sample is cut.
    private func written(_ words: String, shrinks: Bool) -> some View {
        Text(verbatim: words)
            .font(face?.font(size: size) ?? Macaron.body(.title2))
            .foregroundStyle((face == nil ? theme.faint : theme.text).color)
            .lineLimit(1)
            .minimumScaleFactor(shrinks ? 0.5 : 1)
            .contentTransition(.opacity)
            .fixedSize(horizontal: false, vertical: true)
            .frame(height: line)
    }
}

/// The measurements the Fonts pages share.
enum FontMetrics {
    /// A font's name in its row, and the line it stands on.
    static let name: CGFloat = 22
    static let nameLine: CGFloat = 32
    /// The words a font's page shows it with.
    static let sample: CGFloat = 28
    /// The most lines a style's sample runs to before it is cut.
    static let sampleLines = 4
    /// The longest sample taken.
    static let longestSample = 400
    /// The ring a font coming in fills, and its line.
    static let ring: CGFloat = 26
    static let ringLine: CGFloat = 2.5
}

/// The system's font picker, which has the iPad's own fonts and those other
/// apps installed.
private struct SystemFontPicker: UIViewControllerRepresentable {
    let onPick: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIViewController(context: Context) -> UIFontPickerViewController {
        let picker = UIFontPickerViewController()
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ picker: UIFontPickerViewController, context: Context) {
        context.coordinator.onPick = onPick
    }

    final class Coordinator: NSObject, UIFontPickerViewControllerDelegate {
        var onPick: ((String) -> Void)?

        func fontPickerViewControllerDidPickFont(_ picker: UIFontPickerViewController) {
            guard let descriptor = picker.selectedFontDescriptor else { return }
            onPick?(UIFont(descriptor: descriptor, size: 12).familyName)
        }
    }
}

/// The terms a font comes under: its own words about whose it is, and the
/// license, whole.
struct FontLicensePage: View {
    let name: String

    @Environment(Workspace.self) private var workspace
    @Environment(\.macaron) private var theme
    @State private var license = ""

    var body: some View {
        let held = workspace.fonts.font(name)
        SettingsPageBody(title: "License") {
            if let copyright = held?.copyright { words(copyright) }
            if !license.isEmpty { words(license) }
        }
        .task {
            let shelf = workspace.fonts
            if let kind = held == nil ? shelf.google(name)?.license : held?.license { license = shelf.text(of: kind) } else {
                license = [held?.terms, held?.termsAddress].compactMap(\.self).joined(separator: "\n\n")
            }
        }
    }

    private func words(_ text: String) -> some View {
        Text(verbatim: text)
            .font(Macaron.body(.footnote))
            .foregroundStyle(theme.text.color)
            .textSelection(.enabled)
            .padding(.horizontal, MacaronRadius.trayInset + SettingsMetrics.rowInset)
    }
}
