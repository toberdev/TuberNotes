import SwiftUI
import TNAssistant
import TNModel

/// The model the tab's questions go to and how hard it thinks: the
/// composer's and the selection card's. Its name, with the effort drawn
/// beside it, opens both; where there is no room for the name, the effort
/// alone does.
struct AskModelMenu: View {
    let session: AskSession

    @Environment(\.macaron) private var theme
    @State private var isShown = false

    var body: some View {
        Button { isShown.toggle() } label: {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Spacing.s) {
                    Text(session.model.name)
                        .font(Macaron.title(.footnote))
                        .lineLimit(1)
                        .fixedSize()
                    AskEffortGlyph(model: session.model, effort: session.effort)
                }
                .padding(.horizontal, Spacing.xs)
                AskEffortGlyph(model: session.model, effort: session.effort)
                    .frame(width: 44)
            }
            .foregroundStyle(theme.muted.color)
            .frame(height: 44)
            .contentShape(.rect)
        }
        .buttonStyle(PressGive())
        .accessibilityLabel("Model, \(session.model.name), \(session.effort.name) effort")
        .frostedPopover(isPresented: $isShown) { AskModelPanel(session: session) }
        #if DEBUG
        .task {
            guard LaunchScene.current.askMenu == .model else { return }
            try? await Task.sleep(for: .seconds(AskMenuShot.wait))
            isShown = true
        }
        #endif
    }
}

/// How hard the model thinks, as bars rising to its level: one to each level
/// the model has, filled as far as the one chosen.
struct AskEffortGlyph: View {
    let model: AskModel
    let effort: AskEffort

    @Environment(\.macaron) private var theme

    private static let shortest: CGFloat = 4
    private static let tallest: CGFloat = 12

    var body: some View {
        let efforts = model.efforts
        HStack(alignment: .bottom, spacing: Spacing.xxs) {
            ForEach(Array(efforts.enumerated()), id: \.element) { index, level in
                let rise = CGFloat(index) / CGFloat(max(efforts.count - 1, 1))
                Capsule()
                    .fill(level <= effort ? theme.text.color : theme.edge)
                    .frame(width: 2, height: Self.shortest + (Self.tallest - Self.shortest) * rise)
            }
        }
        .frame(height: Self.tallest)
        .accessibilityHidden(true)
    }
}

/// The models, by who makes them, over the effort. It stays open as either
/// is chosen, since the two are chosen together.
private struct AskModelPanel: View {
    let session: AskSession

    @Environment(Workspace.self) private var workspace
    @Environment(\.macaron) private var theme
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(ProviderID.allCases, id: \.self) { provider in
                        MacaronHeading(text: provider.name)
                            .padding(.horizontal, Spacing.s)
                            .padding(.top, provider == ProviderID.allCases.first ? Spacing.xs : Spacing.m)
                            .padding(.bottom, Spacing.xxs)
                        ForEach(AskModel.offered(by: provider)) { row($0) }
                        earlier(by: provider)
                        // Said where the model is chosen, as OpenAI's
                        // guidelines ask, whenever a question would spend
                        // the plan.
                        if provider == session.model.provider, workspace.access.usesPlan(provider) { plan }
                    }
                }
            }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize)
            AskEffortSlider(efforts: session.model.efforts, effort: session.effort) { workspace.app.choose($0, for: session) }
                .padding(Spacing.m)
                .background(theme.track, in: RoundedRectangle(cornerRadius: MacaronRadius.group, style: .continuous))
        }
        .padding(MacaronRadius.groupInset)
        .frame(width: 312)
    }

    private func row(_ model: AskModel) -> some View {
        let isChosen = session.model == model
        return Button { workspace.app.choose(model, for: session) } label: {
            HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
                Text(model.name)
                    .font(Macaron.body(.subheadline))
                    .foregroundStyle(theme.text.color)
                Text(model.blurb)
                    .font(Macaron.body(.footnote))
                    .foregroundStyle(theme.muted.color)
                Spacer(minLength: 0)
                AskCheck().opacity(isChosen ? 1 : 0)
            }
        }
        .buttonStyle(AskRowStyle())
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }

    /// The versions a newer one stands in front of, in a menu of their own.
    /// The one chosen is named on the row.
    @ViewBuilder private func earlier(by provider: ProviderID) -> some View {
        let models = AskModel.offered(by: provider, earlier: true)
        if !models.isEmpty {
            let chosen = models.first { $0 == session.model }
            Menu {
                Picker("Earlier versions", selection: Binding(get: { session.model }, set: { workspace.app.choose($0, for: session) })) {
                    ForEach(models) { Text($0.name).tag($0) }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } label: {
                HStack(spacing: Spacing.s) {
                    Text("Earlier versions")
                        .font(Macaron.body(.subheadline))
                        .foregroundStyle((chosen == nil ? theme.muted : theme.text).color)
                    Spacer(minLength: 0)
                    if let chosen {
                        Text(chosen.name)
                            .font(Macaron.body(.footnote))
                            .foregroundStyle(theme.muted.color)
                        AskCheck()
                    } else {
                        IconView(.choose)
                            .font(Macaron.body(.caption))
                            .foregroundStyle(theme.muted.color)
                    }
                }
                .padding(.horizontal, Spacing.s)
                .frame(minHeight: 44)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
        }
    }

    private var plan: some View {
        HStack(spacing: Spacing.s) {
            Text("Using ChatGPT plan")
                .font(Macaron.body(.footnote))
                .foregroundStyle(theme.muted.color)
            Spacer(minLength: 0)
            AskTextButton(title: "Manage usage") { openURL(ChatGPTAuthority.usage) }
        }
        .padding(.horizontal, Spacing.s)
    }
}

/// The mark of a chosen row.
private struct AskCheck: View {
    @Environment(\.macaron) private var theme

    var body: some View {
        IconView(.check)
            .font(Macaron.title(.footnote))
            .foregroundStyle(theme.text.color)
    }
}

/// A row of a popover: a whole touch tall, the hover gray under the finger.
private struct AskRowStyle: ButtonStyle {
    @Environment(\.macaron) private var theme

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.horizontal, Spacing.s)
            .frame(minHeight: 44)
            .background {
                RoundedRectangle(cornerRadius: MacaronRadius.control, style: .continuous)
                    .fill(theme.track)
                    .opacity(configuration.isPressed ? 1 : 0)
            }
            .contentShape(.rect)
            .animation(MacaronCurve.press, value: configuration.isPressed)
    }
}

/// How hard the model thinks, on a track as thick as a finger, with a dot at
/// each level it has. The thumb follows the finger between them, with a
/// tick as it passes one, and settles on the nearest when it is let go.
struct AskEffortSlider: View {
    let efforts: [AskEffort]
    let effort: AskEffort
    let onChoose: (AskEffort) -> Void

    @Environment(\.macaron) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// How far along the finger holds the thumb, from 0 to 1.
    @State private var held: Double?

    private static let height: CGFloat = 32
    /// The track showing round the thumb.
    private static let rim = Spacing.xxs
    private static let thumb = height - 2 * rim

    private var chosen: Int { efforts.firstIndex(of: effort) ?? 0 }
    /// The level under the thumb.
    private var nearest: Int { held.map { Int(($0 * last).rounded()) } ?? chosen }
    private var last: Double { Double(max(efforts.count - 1, 1)) }
    private var along: Double { held ?? Double(chosen) / last }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            HStack {
                Text("Effort").foregroundStyle(theme.muted.color)
                Spacer(minLength: Spacing.s)
                Text(efforts[nearest].name)
                    .foregroundStyle(theme.text.color)
                    .contentTransition(.opacity)
                    .animation(MacaronCurve.motion(MacaronCurve.control, reduced: reduceMotion), value: nearest)
            }
            .font(Macaron.title(.footnote))
            GeometryReader { proxy in track(proxy.size.width) }
                .frame(height: Self.height)
                // The touch is a whole one, past the track above and below.
                .contentShape(Rectangle().inset(by: (Self.height - 44) / 2))
        }
        .sensoryFeedback(.selection, trigger: nearest) { _, _ in held != nil }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Effort")
        .accessibilityValue(efforts[nearest].name)
        .accessibilityAdjustableAction { step($0 == .increment ? 1 : -1) }
        .focusable()
        .onKeyPress(keys: [.leftArrow, .rightArrow]) { press in
            step(press.key == .rightArrow ? 1 : -1)
            return .handled
        }
    }

    private func track(_ width: CGFloat) -> some View {
        // The thumb's middle runs from one end's curve to the other's.
        let start = Self.height / 2, run = max(width - Self.height, 1)
        let middle = start + run * along
        return ZStack(alignment: .leading) {
            Capsule().fill(theme.track)
            Capsule()
                .fill(theme.accent.color)
                .frame(width: middle + Self.height / 2)
            ForEach(efforts.indices, id: \.self) { index in
                let place = start + run * Double(index) / last
                Circle()
                    .fill(place <= middle ? theme.paper.color.opacity(0.7) : theme.faint.color)
                    .frame(width: 4, height: 4)
                    .offset(x: place - 2)
            }
            Circle()
                .fill(theme.paper.color)
                // macaron: one-off a slider's thumb stands off its track, as the system's does
                .shadow(color: .black.opacity(0.22), radius: 2, x: 0, y: 1)
                .frame(width: Self.thumb, height: Self.thumb)
                .offset(x: middle - Self.thumb / 2)
        }
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    let place = min(1, max(0, (value.location.x - start) / run))
                    // Taken up somewhere else on the track, it goes there.
                    withAnimation(held == nil ? MacaronCurve.control : nil) { held = place }
                }
                .onEnded { _ in
                    let level = efforts[nearest]
                    withAnimation(MacaronCurve.motion(MacaronCurve.settle, reduced: reduceMotion)) {
                        held = nil
                        onChoose(level)
                    }
                }
        )
    }

    private func step(_ by: Int) {
        let next = min(max(chosen + by, 0), efforts.count - 1)
        guard next != chosen else { return }
        withAnimation(MacaronCurve.motion(MacaronCurve.control, reduced: reduceMotion)) { onChoose(efforts[next]) }
    }
}
