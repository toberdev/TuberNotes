import SwiftUI
import TNModel
import TNRender

/// One font: words of the person's own in every weight it has, the way to
/// get it, and once it is here what else can be done with it.
///
/// Until it is here the words are drawn on the iPad with previews that hold
/// a fixed set of letters (`GoogleFontList.letters`), so what is typed is
/// sent nowhere.
struct FontPage: View {
    let name: String

    @Environment(Workspace.self) private var workspace
    @Environment(FontPick.self) private var pick: FontPick?
    @Environment(\.macaron) private var theme
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var words = LaunchScene.current.fontWords ?? ""
    @State private var isRemoving = false
    @State private var refusal: String?
    /// A preview was drawn that lacks a letter of the words.
    @State private var lacksLetters = false

    private var shelf: FontShelf { workspace.fonts }
    private var held: HeldFont? { shelf.font(name) }
    private var google: GoogleFont? { shelf.google(name) }
    /// Google's font, unless the one here is a file of the person's own that
    /// has its name.
    private var described: GoogleFont? { held?.origin == .file ? nil : google }

    var body: some View {
        SettingsPageBody(title: name) {
            header
            SettingsTrayGroup {
                field
                ForEach(styles) { style in
                    FontStyleRow(style: style, words: shownWords, letters: letters, font: name) { lacksLetters = lacksLetters || $0 }
                }
            }
            if held != nil {
                SettingsTrayGroup {
                    SettingsLinkRow(title: "Install on iPad", symbol: .download, route: .fonts(.install(name)))
                    SettingsButtonRow(title: "Remove", symbol: .trash, role: .destructive) { isRemoving = true } accessory: { EmptyView() }
                }
            }
            about
        }
        .animation(MacaronCurve.motion(MacaronCurve.arrive, reduced: reduceMotion), value: held)
        .onChange(of: words) {
            if words.count > FontMetrics.longestSample { words = String(words.prefix(FontMetrics.longestSample)) }
            lacksLetters = false
        }
        .alert("Remove \(name)?", isPresented: $isRemoving) {
            Button("Cancel", role: .cancel) {}
            Button("Remove", role: .destructive, action: remove)
        } message: {
            Text("Text in \(name) switches to the system font. It goes back to \(name) if you add the font again.")
        }
        .alert(refusal ?? "", isPresented: Binding(get: { refusal != nil }, set: { if !$0 { refusal = nil } })) {
            Button("OK", role: .cancel) {}
        }
        .task { await shelf.readList() }
        .modifier(WatchesFonts())
    }

    // MARK: The top

    private var header: some View {
        HStack(spacing: Spacing.m) {
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                if let google = described {
                    Text(([google.kinds.first?.name, google.designer]).compactMap(\.self).joined(separator: " \u{B7} "))
                        .font(Macaron.body(.subheadline))
                        .foregroundStyle(theme.text.color)
                }
                if let line {
                    Text(line)
                        .font(Macaron.body(.footnote))
                        .foregroundStyle(theme.muted.color)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: Spacing.m)
            if let google = described {
                FontGetButton(font: google, isPrimary: true)
            } else if let held, let pick {
                if pick.held == .family(held.family) {
                    IconView(.check).font(Macaron.title(.subheadline)).foregroundStyle(theme.accent.color).frame(width: 44, height: 44)
                        .accessibilityLabel("In use")
                } else {
                    LibraryActionButton(title: "Use") { pick.choose(.family(held.family)) }
                }
            }
        }
        .padding(.horizontal, MacaronRadius.trayInset + SettingsMetrics.rowInset)
    }

    /// What went wrong, or what Get brings when the font has more.
    private var line: String? {
        if case .failed(let fault)? = shelf.getting[name] { return FontShelf.words(fault, name) }
        if let held { return held.detail }
        guard let google, google.typed.count < google.styles.count else { return nil }
        return "Get adds \(google.typed.map(\.name).formatted(.list(type: .and)))"
    }

    // MARK: The words

    private var field: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            TextField("Type your own words", text: $words, prompt: Text("Type your own words").foregroundStyle(theme.faint.color), axis: .vertical)
                .font(Macaron.body(.body))
                .foregroundStyle(theme.text.color)
                .tint(theme.accent.color)
                .lineLimit(1...3)
                .accessibilityLabel("Sample")
            if lacksLetters, held == nil {
                MacaronNote(text: "The preview doesn't have all of these letters. The font may.").transition(.opacity)
            }
        }
        .animation(MacaronCurve.motion(MacaronCurve.fadeIn, reduced: reduceMotion), value: lacksLetters)
        .padding(.horizontal, SettingsMetrics.rowInset)
        .padding(.vertical, Spacing.m)
        .frame(minHeight: SettingsMetrics.row)
    }

    private var shownWords: String {
        if words.contains(where: { !$0.isWhitespace }) { return words }
        guard let google, let list = shelf.list else { return Self.sample }
        return list.sample(for: google) ?? Self.sample
    }

    /// Every letter of English, with its digits.
    private static let sample = "The quick brown fox jumps over the lazy dog 0123456789"

    private var letters: String {
        guard let google, let list = shelf.list else { return "" }
        return list.letters(for: google)
    }

    struct Style: Identifiable, Hashable {
        let id: String
        let name: String
        let source: Source

        enum Source: Hashable {
            case held(FontFace)
            case google(FontStyleKey)
        }
    }

    /// The styles it has once it is here, and until then every one Google
    /// has: a font that is here asks Google for nothing.
    private var styles: [Style] {
        if let held {
            return held.faces.map { Style(id: $0.postScriptName, name: $0.style.isEmpty ? $0.postScriptName : $0.style, source: .held($0)) }
        }
        return (google?.styles ?? []).sorted().map { Style(id: $0.name, name: $0.name, source: .google($0)) }
    }

    // MARK: The foot

    @ViewBuilder private var about: some View {
        if let google = described {
            SettingsTrayGroup {
                if let scripts { SettingsRowFace(title: "Scripts", detail: scripts) { EmptyView() } }
                SettingsLinkRow(title: "License", value: google.license.name, route: .fonts(.license(name)))
            }
        } else if let held, held.copyright != nil || held.terms != nil || held.termsAddress != nil {
            SettingsTrayGroup { SettingsLinkRow(title: "License", route: .fonts(.license(name))) }
        }
    }

    private var scripts: String? {
        guard let google = described, let list = shelf.list else { return nil }
        let names = google.scripts.compactMap { list.scripts[$0]?.name }
        return names.isEmpty ? nil : names.formatted(.list(type: .and))
    }

    private func remove() {
        // A file's font has no page once it is gone.
        let isFile = described == nil
        Task {
            do {
                try await shelf.remove(name)
                if isFile { dismiss() }
            } catch { refusal = "\(name) couldn't be removed. Try again." }
        }
    }
}

extension FontLicense {
    var name: String {
        switch self {
        case .ofl: "Open Font License"
        case .apache: "Apache License"
        case .ufl: "Ubuntu Font License"
        }
    }
}

extension FontStyleKey {
    /// The weight's name, as CSS and Google's own pages have it.
    var name: String {
        let weight = switch self.weight {
        case ..<150: "Thin"
        case ..<250: "Extra light"
        case ..<350: "Light"
        case ..<450: "Regular"
        case ..<550: "Medium"
        case ..<650: "Semibold"
        case ..<750: "Bold"
        case ..<850: "Extra bold"
        default: "Black"
        }
        guard isItalic else { return weight }
        return self.weight == 400 ? "Italic" : "\(weight) italic"
    }
}

/// The words in one style of a font, under the style's name.
private struct FontStyleRow: View {
    let style: FontPage.Style
    let words: String
    let letters: String
    let font: String
    let onLacking: (Bool) -> Void

    @Environment(Workspace.self) private var workspace
    @Environment(\.macaron) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .title) private var size = FontMetrics.sample
    @State private var preview: PreviewFont?

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text(style.name)
                .font(Macaron.body(.footnote))
                .foregroundStyle(theme.muted.color)
            Text(verbatim: words)
                .font(face?.font(size: size) ?? Macaron.body(.title))
                .foregroundStyle((face == nil ? theme.faint : theme.text).color)
                .lineLimit(FontMetrics.sampleLines)
                .multilineTextAlignment(isRightToLeft ? .trailing : .leading)
                .frame(maxWidth: .infinity, alignment: isRightToLeft ? .trailing : .leading)
                .contentTransition(.opacity)
        }
        .animation(MacaronCurve.motion(MacaronCurve.fadeIn, reduced: reduceMotion), value: face == nil)
        .padding(.horizontal, SettingsMetrics.rowInset)
        .padding(.vertical, Spacing.m)
        .accessibilityElement(children: .combine)
        .task(id: Ask(letters: letters, attempt: workspace.fonts.attempt)) { await draw() }
        .onChange(of: words) { say() }
        .onChange(of: preview == nil) { say() }
    }

    private struct Ask: Equatable { let letters: String, attempt: Int }

    /// The style as the font held has it, else the preview.
    private var face: ShownFace? {
        switch style.source {
        case .held(let face): .held(face)
        case .google: preview.map(ShownFace.preview)
        }
    }

    private func draw() async {
        guard case .google(let key) = style.source, !letters.isEmpty, preview == nil else { return }
        let asked = FontShelf.Preview(family: font, style: key, letters: letters)
        let drawn: PreviewFont? = if let kept = workspace.fonts.keptPreview(asked) { kept } else { await workspace.fonts.preview(asked) }
        if !Task.isCancelled { preview = drawn }
    }

    private func say() {
        if case .preview(let preview)? = face, !preview.covers(words) { onLacking(true) }
    }

    /// Whether the words' first letter is of a script written from the
    /// right.
    private var isRightToLeft: Bool {
        guard let first = words.unicodeScalars.first(where: \.properties.isAlphabetic) else { return false }
        return [0x0590...0x08FF, 0xFB1D...0xFDFF, 0xFE70...0xFEFF, 0x10800...0x10FFF, 0x1E800...0x1EFFF].contains { $0.contains(first.value) }
    }
}
