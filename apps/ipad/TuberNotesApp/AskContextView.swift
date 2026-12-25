import SwiftUI
import TNAssistant
import TNModel

/// How full the conversation is, as a ring on the composer that fills with
/// what each question sends. It opens what fills it.
struct AskContextRing: View {
    let session: AskSession

    @Environment(\.macaron) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isShown = false

    private static let line: CGFloat = 2.5

    var body: some View {
        let use = session.contextOfModel
        Button { isShown.toggle() } label: {
            ZStack {
                Circle().stroke(theme.edge, lineWidth: Self.line)
                Circle()
                    .trim(from: 0, to: use.map { Self.drawn($0.share) } ?? 0)
                    .stroke(theme.text.color, style: StrokeStyle(lineWidth: Self.line, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .opacity(use == nil ? 0 : 1)
            }
            .frame(width: 15, height: 15)
            .animation(MacaronCurve.motion(MacaronCurve.pane, reduced: reduceMotion), value: use?.share)
            .frame(width: 32, height: 44)
            // A whole touch, reaching over the gap to its neighbors.
            .contentShape(Rectangle().inset(by: -Spacing.s))
        }
        .buttonStyle(PressGive())
        .accessibilityLabel("Context")
        .accessibilityValue(use.map { AskContextPanel.used($0) } ?? "Empty")
        .frostedPopover(isPresented: $isShown) { AskContextPanel(session: session, use: use) }
        #if DEBUG
        .task {
            guard LaunchScene.current.askMenu == .context else { return }
            try? await Task.sleep(for: .seconds(AskMenuShot.wait))
            isShown = true
        }
        #endif
    }

    /// The part of the ring drawn for `share`: never so little that a
    /// conversation under way looks like none.
    static func drawn(_ share: Double) -> Double { share > 0 ? max(share, 0.03) : 0 }
}

extension AskSession {
    /// What fills the conversation, against the room the model now chosen
    /// has, which may not be the one that last answered.
    var contextOfModel: ContextUse? {
        contextUse.map { ContextUse(window: model.window, parts: $0.parts) }
    }
}

/// What fills the conversation, as Claude's own context panel shows it:
/// how much is used, a slim bar in the colors of what takes it, and what
/// each comes to, the most first.
struct AskContextPanel: View {
    let session: AskSession
    /// Nil until the first answer has said what the question came to.
    let use: ContextUse?

    @Environment(Workspace.self) private var workspace
    @Environment(\.macaron) private var theme

    private static let bar: CGFloat = 4
    private static let swatch: CGFloat = 10
    /// Between two parts of the bar.
    private static let seam: CGFloat = 1

    private var window: Int { use?.window ?? session.model.window }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.m) {
                Text("Context")
                    .font(Macaron.title(.subheadline))
                    .foregroundStyle(theme.text.color)
                VStack(spacing: Spacing.s) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(use.map(Self.used) ?? "Nothing sent yet").foregroundStyle(theme.text.color)
                        Spacer(minLength: Spacing.s)
                        Text("\(AskCount.tokens(use?.used ?? 0)) / \(AskCount.tokens(window))").foregroundStyle(theme.muted.color)
                    }
                    .font(Macaron.body(.subheadline).monospacedDigit())
                    filling
                    compactsAt
                }
                VStack(spacing: Spacing.s) {
                    ForEach(use?.largest ?? [], id: \.kind) { part in
                        row(part.kind.name, tokens: part.tokens, color: color(of: part.kind))
                    }
                    row("Free space", tokens: use?.free ?? window, color: theme.track)
                        .padding(.top, use == nil ? 0 : Spacing.s)
                }
                foot
            }
            .padding(Spacing.l)
        }
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.basedOnSize)
        .frame(width: 320)
    }

    /// When the chat is compacted by itself, for every chat.
    private var compactsAt: some View {
        let preferences = workspace.askPreferences
        return HStack {
            Text("Auto-compact at").foregroundStyle(theme.text.color)
            Spacer(minLength: Spacing.s)
            Menu {
                Picker("Auto-compact at", selection: Binding(get: { preferences.compaction }, set: { preferences.compaction = $0 })) {
                    Text("Auto").tag(AskCompaction?.none)
                    ForEach(AskCompaction.allCases, id: \.self) { Text($0.name).tag(AskCompaction?.some($0)) }
                }
                .pickerStyle(.inline)
            } label: {
                HStack(spacing: Spacing.xs) {
                    Text(preferences.compaction?.name ?? "Auto")
                    IconView(.chevronDown).font(Macaron.title(.caption2))
                }
                .foregroundStyle(theme.text.color)
                .frame(minHeight: 44)
                .contentShape(.rect)
            }
            .accessibilityLabel("Auto-compact at")
            .accessibilityValue(preferences.compaction?.name ?? "Auto")
        }
        .font(Macaron.body(.subheadline))
    }

    /// How much is left before it compacts, the way to do it now, and when
    /// it last was.
    private var foot: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(Self.left(use, limit: AskCompaction.limit(workspace.askPreferences.compaction, window: window), window: window))
                    .foregroundStyle(theme.muted.color)
                Spacer(minLength: Spacing.s)
                Button { session.compact() } label: {
                    Text(session.isCompacting ? "Compacting" : "Compact chat")
                        .font(Macaron.title(.footnote))
                        .foregroundStyle((session.canCompact ? theme.text : theme.faint).color)
                        .padding(.horizontal, Spacing.m)
                        .frame(height: 30)
                        .background(theme.track, in: RoundedRectangle(cornerRadius: MacaronRadius.control, style: .continuous))
                        .frame(minHeight: 44)
                        .contentShape(.rect)
                }
                .buttonStyle(PressGive())
                .disabled(!session.canCompact)
            }
            if session.compactingFailed {
                Text("Couldn't compact the chat. Try again.").foregroundStyle(theme.muted.color)
            } else if let made = session.summary?.made {
                Text("Compacted \(made.formatted(.relative(presentation: .named)))").foregroundStyle(theme.muted.color)
            }
        }
        .font(Macaron.body(.footnote).monospacedDigit())
    }

    /// The bar: each kind as wide as its share, and the rest of the window
    /// empty after them.
    private var filling: some View {
        Canvas { canvas, size in
            var x: CGFloat = 0
            for (part, width) in zip(use?.largest ?? [], use.map { Self.widths(of: $0, across: size.width) } ?? []) {
                canvas.fill(Path(CGRect(x: x, y: 0, width: width, height: size.height)), with: .color(color(of: part.kind)))
                x += width + Self.seam
            }
        }
        .frame(height: Self.bar)
        .background(theme.track)
        .clipShape(Capsule())
        .accessibilityHidden(true)
    }

    private func row(_ name: String, tokens: Int, color: Color) -> some View {
        HStack(spacing: Spacing.m) {
            RoundedRectangle(cornerRadius: 3, style: .continuous)
                .fill(color)
                .frame(width: Self.swatch, height: Self.swatch)
            Text(name).foregroundStyle(theme.muted.color)
            Spacer(minLength: Spacing.s)
            Text(AskCount.tokens(tokens)).foregroundStyle(theme.muted.color)
            Text(AskCount.percent(tokens, of: window))
                .foregroundStyle(theme.text.color)
                .frame(minWidth: 52, alignment: .trailing)
        }
        .font(Macaron.body(.subheadline).monospacedDigit())
        .accessibilityElement(children: .combine)
    }

    /// Each kind in one of the theme's own colors, far enough apart in hue
    /// to tell in the bar; the instructions, which never change, in gray.
    private func color(of kind: ContextUse.Kind) -> Color {
        switch kind {
        case .instructions: theme.muted.color
        case .tools: theme.palette[3].color
        case .memory: NoteLayer.color.color
        case .pages: theme.secondary.color
        case .messages: theme.accent.color
        }
    }

    /// "4% used".
    static func used(_ use: ContextUse) -> String {
        let percent = use.share * 100
        return percent > 0 && percent < 1 ? "<1% used" : "\(Int(percent.rounded()))% used"
    }

    /// "758.7K until auto-compact", or what is left of the window when it
    /// never is.
    static func left(_ use: ContextUse?, limit: Int?, window: Int) -> String {
        let used = use?.used ?? 0
        guard let limit else { return "\(AskCount.tokens(max(window - used, 0))) left" }
        return "\(AskCount.tokens(max(limit - used, 0))) until auto-compact"
    }

    /// How wide each kind is in a bar `width` across, the most first: its
    /// share, but never so little that what is there can't be seen.
    static func widths(of use: ContextUse, across width: CGFloat) -> [CGFloat] {
        use.largest.map { max(2, width * CGFloat($0.tokens) / CGFloat(use.window)) }
    }
}

extension AskCompaction {
    var name: String {
        switch self {
        case .at100K: "100K"
        case .at200K: "200K"
        case .at400K: "400K"
        case .at600K: "600K"
        case .never: "Never"
        }
    }
}

extension ContextUse {
    /// The kinds that take any room, the most first.
    var largest: [(kind: Kind, tokens: Int)] {
        Kind.allCases.compactMap { kind in parts[kind].flatMap { $0 > 0 ? (kind, $0) : nil } }.sorted { $0.tokens > $1.tokens }
    }
}

/// Counts of tokens, as the context view says them.
enum AskCount {
    /// "840", "4.1K", "41.3K", "1M".
    static func tokens(_ count: Int) -> String {
        func short(_ value: Double, _ unit: String) -> String {
            value.formatted(.number.precision(.fractionLength(0...1)).grouping(.never)) + unit
        }
        // What would round up to a thousand of one unit is one of the next.
        if count >= 999_950 { return short(Double(count) / 1_000_000, "M") }
        if count >= 1_000 { return short(Double(count) / 1_000, "K") }
        return "\(count)"
    }

    /// "73.5%", and "<0.1%" for what is there but would round to none.
    static func percent(_ count: Int, of whole: Int) -> String {
        guard count > 0, whole > 0 else { return "0%" }
        let percent = Double(count) / Double(whole) * 100
        if percent < 0.05 { return "<0.1%" }
        return percent.formatted(.number.precision(.fractionLength(1))) + "%"
    }
}
