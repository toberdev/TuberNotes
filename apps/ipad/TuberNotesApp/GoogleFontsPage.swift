import SwiftUI
import TNModel
import TNRender

/// Google's fonts, the most used first, each written in itself: a field that
/// finds one, its kind and the script it covers.
///
/// Only the rows on screen have a preview. One is asked for once its row has
/// stayed a moment, so a list flung past asks for nothing, and is let go
/// when the row leaves; the shelf keeps the last few megabytes of them.
struct GoogleFontsPage: View {
    @Environment(Workspace.self) private var workspace
    @Environment(\.macaron) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var query = LaunchScene.current.fontSearch ?? ""
    @State private var kind: GoogleFont.Kind?
    @State private var script: String?
    @State private var isScrolled = false

    private var shelf: FontShelf { workspace.fonts }
    private static let top = "top"

    var body: some View {
        let found = found
        VStack(spacing: 0) {
            if !typeSize.isAccessibilitySize { controls }
            ScrollViewReader { reader in
                ScrollView {
                    if typeSize.isAccessibilitySize { controls }
                    LazyVStack(spacing: 0) {
                        if shelf.isOffline { offline.transition(.opacity) }
                        ForEach(found) { font in
                            if font.id != found.first?.id {
                                Rectangle().fill(theme.hairline).frame(height: Macaron.line).padding(.leading, SettingsMetrics.rowInset)
                            }
                            GoogleFontRow(font: font)
                        }
                        if shelf.list != nil, found.isEmpty {
                            MacaronNote(text: "No matching fonts").frame(maxWidth: .infinity).padding(.vertical, Spacing.xl)
                        }
                    }
                    .background(theme.chrome.color, in: RoundedRectangle(cornerRadius: MacaronRadius.card, style: .continuous))
                    .padding(MacaronRadius.trayInset)
                    .background(theme.segment.color, in: RoundedRectangle(cornerRadius: MacaronRadius.tray, style: .continuous))
                    .frame(maxWidth: SettingsMetrics.column)
                    .frame(maxWidth: .infinity)
                    .padding(EdgeInsets(top: Spacing.xs, leading: SettingsMetrics.margin, bottom: SettingsMetrics.margin, trailing: SettingsMetrics.margin))
                    .id(Self.top)
                }
                .scrollDismissesKeyboard(.immediately)
                .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top > Spacing.xs } action: { isScrolled = $1 }
                .onChange(of: Asked(query: query, kind: kind, script: script)) { reader.scrollTo(Self.top, anchor: .top) }
            }
            .overlay(alignment: .top) {
                Rectangle().fill(theme.hairline).frame(height: Macaron.line).opacity(isScrolled && !typeSize.isAccessibilitySize ? 1 : 0)
                    .animation(MacaronCurve.fadeIn, value: isScrolled)
            }
        }
        .animation(MacaronCurve.motion(MacaronCurve.arrive, reduced: reduceMotion), value: shelf.isOffline)
        .background(theme.ground.color)
        .navigationTitle("Google Fonts")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { SettingsDone() }
        .task { await shelf.readList() }
        .modifier(WatchesFonts())
    }

    private struct Asked: Equatable {
        let query: String, kind: GoogleFont.Kind?, script: String?
    }

    private var found: [GoogleFont] { shelf.list?.found(for: query, kind: kind, script: script) ?? [] }

    // MARK: The controls

    private var controls: some View {
        VStack(spacing: Spacing.s) {
            MacaronField(prompt: "Find a font", text: $query, symbol: .search, height: 44, clears: true)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Spacing.m) {
                    Picker("Kind", selection: $kind) { kinds }
                        .pickerStyle(.segmented)
                        .fixedSize()
                        .labelsHidden()
                    Spacer(minLength: 0)
                    scriptMenu
                }
                HStack(spacing: Spacing.m) {
                    menu(kind?.name ?? "All kinds") { Picker("Kind", selection: $kind) { kinds }.pickerStyle(.inline) }
                    Spacer(minLength: 0)
                    scriptMenu
                }
            }
        }
        .frame(maxWidth: SettingsMetrics.column)
        .padding(.horizontal, SettingsMetrics.margin)
        .padding(.top, Spacing.xs)
        .padding(.bottom, Spacing.s)
    }

    @ViewBuilder private var kinds: some View {
        Text("All").tag(GoogleFont.Kind?.none)
        ForEach(GoogleFont.Kind.allCases, id: \.self) { Text($0.name).tag(Optional($0)) }
    }

    private var scriptMenu: some View {
        menu(script.flatMap { shelf.list?.scripts[$0]?.name } ?? "Any script") {
            Picker("Script", selection: $script) {
                Text("Any script").tag(String?.none)
                ForEach(shelf.list?.scriptsByName ?? [], id: \.id) { Text($0.name).tag(Optional($0.id)) }
            }
            .pickerStyle(.inline)
        }
    }

    private func menu(_ value: String, @ViewBuilder content: () -> some View) -> some View {
        Menu(content: content) {
            HStack(spacing: Spacing.xs) {
                Text(value).font(Macaron.body(.subheadline)).lineLimit(1)
                IconView(.choose).font(Macaron.title(.caption2))
            }
            .foregroundStyle(theme.text.color)
            .frame(minHeight: 44)
            .contentShape(.rect)
        }
        .menuOrder(.fixed)
    }

    private var offline: some View {
        HStack(spacing: Spacing.m) {
            Text("No internet connection")
                .font(Macaron.body(.subheadline))
                .foregroundStyle(theme.text.color)
                .frame(maxWidth: .infinity, alignment: .leading)
            LibraryActionButton(title: "Try again", isPrimary: false) { shelf.tryAgain() }
        }
        .padding(.horizontal, SettingsMetrics.rowInset)
        .padding(.vertical, Spacing.s)
        .overlay(alignment: .bottom) { Rectangle().fill(theme.hairline).frame(height: Macaron.line) }
    }
}

extension GoogleFont.Kind {
    var name: String {
        switch self {
        case .serif: "Serif"
        case .sans: "Sans"
        case .handwriting: "Handwriting"
        case .display: "Display"
        case .mono: "Mono"
        }
    }
}

extension GoogleFontList {
    struct NamedScript { let id: String, name: String }

    var scriptsByName: [NamedScript] {
        scripts.map { NamedScript(id: $0.key, name: $0.value.name) }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// The families a person is looking for, the most used first: the one of
    /// that name, those that begin with it, then those that have it.
    func found(for query: String, kind: GoogleFont.Kind?, script: String?) -> [GoogleFont] {
        let kept = families.filter { font in
            (kind.map(font.kinds.contains) ?? true) && (script.map(font.scripts.contains) ?? true)
        }
        let words = query.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !words.isEmpty else { return kept }
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        let matches = kept.compactMap { font in
            font.name.range(of: words, options: options).map { found in
                (font: font, rank: found.lowerBound > font.name.startIndex ? 2 : found.upperBound < font.name.endIndex ? 1 : 0)
            }
        }
        return (0...2).flatMap { rank in matches.filter { $0.rank == rank }.map(\.font) }
    }

    /// Words to show a font with where Latin letters aren't what it is for.
    func sample(for font: GoogleFont) -> String? {
        font.scripts.first.flatMap { $0 == "latin" ? nil : scripts[$0]?.sample }
    }

    /// Every letter a font's own page can show before it is here: Latin's,
    /// and those of the script it is for. Never a letter a person typed.
    func letters(for font: GoogleFont) -> String {
        let own = font.scripts.first.flatMap { $0 == "latin" ? nil : scripts[$0]?.letters } ?? ""
        return (scripts["latin"]?.letters ?? "") + own
    }
}

/// One of Google's families: its name in its own face, and the button that
/// gets it.
struct GoogleFontRow: View {
    let font: GoogleFont
    /// Offered for words that name it, outside Google's list, where nothing
    /// is asked of Google until the person does.
    var isOffered = false

    @Environment(Workspace.self) private var workspace
    @State private var face: PreviewFont?

    private var shelf: FontShelf { workspace.fonts }

    var body: some View {
        HStack(spacing: 0) {
            NavigationLink(value: SettingsRoute.fonts(.font(font.name))) {
                FontNameFace(name: font.name, detail: detail, sample: sample, face: shown) { EmptyView() }
            }
            .buttonStyle(SettingsRowStyle())
            FontGetButton(font: font)
                .padding(.trailing, SettingsMetrics.rowInset)
        }
        .task(id: shelf.attempt) { await draw() }
        .onDisappear { face = nil }
    }

    private var preview: FontShelf.Preview {
        FontShelf.Preview(family: font.name, style: font.typed[0], letters: font.name + (sample ?? ""))
    }

    private var sample: String? { isOffered ? nil : shelf.list?.sample(for: font) }

    private var shown: ShownFace? {
        if isOffered { return .system }
        if let held = shelf.font(font.name) { return .held(held.plain) }
        return (face ?? shelf.keptPreview(preview)).map(ShownFace.preview)
    }

    private var detail: String {
        if case .failed(let fault) = shelf.getting[font.name] { return FontShelf.words(fault, font.name) }
        let styles = font.styles.count == 1 ? "1 style" : "\(font.styles.count) styles"
        return (isOffered ? ["Not on this iPad", "Google Fonts"] : [font.kinds.first?.name, styles].compactMap(\.self)).joined(separator: " \u{B7} ")
    }

    /// How long a row stays before its preview is asked for.
    private static let settles = Duration.milliseconds(120)

    private func draw() async {
        guard face == nil, !isOffered, shelf.font(font.name) == nil else { return }
        if let kept = shelf.keptPreview(preview) { return face = kept }
        try? await Task.sleep(for: Self.settles)
        guard !Task.isCancelled else { return }
        let drawn = await shelf.preview(preview)
        if !Task.isCancelled { face = drawn }
    }
}

/// Gets one of Google's fonts, shows how far it has got and stops it, and
/// once it is here puts the words in it.
struct FontGetButton: View {
    let font: GoogleFont
    var isPrimary = false

    @Environment(Workspace.self) private var workspace
    @Environment(FontPick.self) private var pick: FontPick?
    @Environment(\.macaron) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Asked for here, so the words that opened the list are put in it.
    @State private var isWanted = false

    private var shelf: FontShelf { workspace.fonts }

    var body: some View {
        ZStack {
            switch shelf.getting[font.name] {
            case .waiting: ring(0)
            case .coming(let fraction): ring(fraction)
            case .failed:
                LibraryActionButton(title: "Try again", isPrimary: isPrimary) { get() }
            case nil:
                if let family = here {
                    if let pick, pick.held != .family(family) {
                        LibraryActionButton(title: "Use", isPrimary: isPrimary) { pick.choose(.family(family)) }
                            .accessibilityLabel("Use \(font.name)")
                    } else {
                        IconView(.check)
                            .font(Macaron.title(.subheadline))
                            .foregroundStyle((pick == nil ? theme.muted : theme.accent).color)
                            .frame(width: 44, height: 44)
                            .accessibilityLabel(pick == nil ? "Added" : "In use")
                    }
                } else {
                    LibraryActionButton(title: "Get", isPrimary: isPrimary) { get() }
                        .accessibilityLabel("Get \(font.name)")
                }
            }
        }
        .transition(.opacity)
        .animation(MacaronCurve.motion(MacaronCurve.control, reduced: reduceMotion), value: shelf.getting[font.name] == nil)
        .onChange(of: here) { _, family in
            guard isWanted, let family else { return }
            isWanted = false
            pick?.choose(.family(family))
        }
    }

    private func get() {
        isWanted = pick != nil
        shelf.get(font)
    }

    /// The family words name it by once it is here, from the app or from the
    /// iPad, which has a few of Google's own.
    private var here: String? {
        if let held = shelf.font(font.name) { return held.family }
        return TextFont.family(font.name).isHere ? font.name : nil
    }

    private func ring(_ fraction: Double) -> some View {
        Button {
            isWanted = false
            shelf.stop(font.name)
        } label: {
            ZStack {
                Circle().stroke(theme.segment.color, lineWidth: FontMetrics.ringLine)
                Circle()
                    .trim(from: 0, to: max(0.02, fraction))
                    .stroke(theme.accent.color, style: StrokeStyle(lineWidth: FontMetrics.ringLine, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(MacaronCurve.motion(MacaronCurve.settle, reduced: reduceMotion), value: fraction)
                IconView(.stop).font(Macaron.body(.caption)).foregroundStyle(theme.text.color)
            }
            .frame(width: FontMetrics.ring, height: FontMetrics.ring)
            .frame(width: 44, height: 44)
            .contentShape(.rect)
        }
        .buttonStyle(PressGive())
        .accessibilityLabel("Stop getting \(font.name)")
        .accessibilityValue(fraction.formatted(.percent.precision(.fractionLength(0))))
    }
}
