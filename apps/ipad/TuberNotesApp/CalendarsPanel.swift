import SwiftUI
import TNEditor
import TNModel

/// The iPad's calendars, beside a planner's page: a switch for each, and the
/// way to today. It stays up while the page is turned and written on.
struct CalendarsPanel: View {
    let editor: EditorViewModel
    let desk: CalendarDesk
    let place: ElementsPanel.Place
    let close: () -> Void

    @Environment(\.macaron) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.openURL) private var openURL
    @State private var isAsking = false
    /// The least a switch and its name take: two stand side by side under a wide
    /// page.
    @ScaledMetric(relativeTo: .subheadline) private var column: CGFloat = 240
    /// How tall what is in it is.
    @State private var tall: CGFloat = 0

    /// A little narrower than the elements, whose tiles need it.
    nonisolated static let width: CGFloat = 320
    private static let radius: CGFloat = 28

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    switch desk.access {
                    case .unasked: first
                    case .refused: refused
                    case .allowed: calendars
                    }
                }
                .padding(.horizontal, Spacing.l)
                .padding(.bottom, Spacing.s)
                .onHeight { tall = $0 }
            }
            .scrollBounceBehavior(.basedOnSize)
            // No taller than what is in it, and it scrolls where there is less
            // room than that.
            .frame(maxHeight: tall)
            foot
        }
        .animation(MacaronCurve.motion(MacaronCurve.control, reduced: reduceMotion), value: desk.access)
        .animation(MacaronCurve.motion(MacaronCurve.control, reduced: reduceMotion), value: desk.calendars.map(\.id))
        .glassPanel(radius: Self.radius)
        .macaronDenseText()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Calendars")
        .task { await desk.refresh() }
    }

    private var header: some View {
        HStack(spacing: 0) {
            Text("Calendars")
                .font(Macaron.title(.body))
                .foregroundStyle(theme.text.color)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: Spacing.xs)
            GlassButton(name: "Close", icon: .close, action: close)
                .keyboardShortcut(.cancelAction)
        }
        .environment(\.glassMetrics, .editor)
        // In line with what is under it.
        .padding(.leading, Spacing.l)
        .padding([.trailing, .top], Spacing.s)
    }

    private func words(_ text: String) -> some View {
        Text(text)
            .font(Macaron.body(.footnote))
            .foregroundStyle(theme.muted.color)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.bottom, Spacing.xs)
    }

    // MARK: What there is

    /// Before the iPad has been asked: one switch, and what it asks for.
    @ViewBuilder private var first: some View {
        words("Your events can show on this page, on the right day and hour, for you to write around.")
        Toggle(isOn: Binding { isAsking } set: { isOn in
            guard isOn, !isAsking else { return }
            isAsking = true
            Task {
                await desk.turnOn()
                isAsking = false
            }
        }) { name("Show my calendars") }
            .toggleStyle(RowSwitch())
        words("Your iPad will ask first. TuberNotes only reads your calendars. It never changes them, and your events aren't saved in the notebook or sent anywhere.")
    }

    @ViewBuilder private var refused: some View {
        words("TuberNotes isn't allowed to see your calendars. To show your events here, turn on Calendars for TuberNotes in Settings, with full access.")
        CalendarsRow(title: "Open Settings", icon: .settings) { openSettings() }
    }

    @ViewBuilder private var calendars: some View {
        if desk.calendars.isEmpty {
            words("There are no calendars on this iPad yet. Add an account to see its events here.")
        } else {
            words("Events show on the right day. Write around them.")
            LazyVGrid(columns: [GridItem(.adaptive(minimum: column), spacing: Spacing.xl)], spacing: 0) { switches }
        }
    }

    private var switches: some View {
        ForEach(desk.calendars) { calendar in
            Toggle(isOn: Binding { desk.shown.contains(calendar.id) } set: { desk.show(calendar.id, $0) }) {
                HStack(spacing: Spacing.m) {
                    Circle()
                        .fill(calendar.color.color)
                        .frame(width: 14, height: 14)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 0) {
                        name(calendar.name)
                        // Whose, where the name alone doesn't tell.
                        if desk.calendars.contains(where: { $0.id != calendar.id && $0.name == calendar.name }), !calendar.account.isEmpty {
                            Text(calendar.account)
                                .font(Macaron.body(.caption))
                                .foregroundStyle(theme.muted.color)
                                .lineLimit(1)
                        }
                    }
                }
            }
            .toggleStyle(RowSwitch())
        }
    }

    private func name(_ text: String) -> some View {
        Text(text)
            .font(Macaron.body(.subheadline))
            .foregroundStyle(theme.text.color)
            .lineLimit(2)
    }

    // MARK: The foot

    private var foot: some View {
        VStack(spacing: 0) {
            Rectangle().fill(theme.hairline).frame(height: Macaron.line).padding(.bottom, Spacing.xs)
            if place == .foot {
                // Under the page the two share a line where their names fit.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: Spacing.m) { actions }
                    VStack(spacing: 0) { actions }
                }
            } else {
                actions
            }
        }
        .padding(.horizontal, Spacing.l)
        .padding(.bottom, Spacing.m)
    }

    @ViewBuilder private var actions: some View {
        if let there = editor.plannerPage(of: desk.today) {
            CalendarsRow(title: "Go to today", icon: .calendar) { editor.scroll(to: there) }
        } else if let missing = editor.missingPlanner(of: desk.today) {
            CalendarsRow(title: Self.adding(missing.span), icon: .addPage) { Task { await editor.addPlannerPage(missing) } }
        }
        if desk.access == .allowed {
            CalendarsRow(title: "Add an account", detail: Self.accounts, icon: .link) { openSettings() }
                .accessibilityLabel("Add an account")
                .accessibilityHint("\(Self.accounts). Opens the Settings app.")
        }
    }

    /// iPadOS lets no app open that page of Settings itself.
    static let accounts = "In Settings, under Apps, Calendar"

    private static func adding(_ span: Planner.Span) -> String {
        switch span {
        case .day: "Add a page for today"
        case .week: "Add this week"
        case .month: "Add this month"
        }
    }

    private func openSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
    }
}

/// A switch whose whole row turns it, where the system's is only the switch at
/// the row's end.
private struct RowSwitch: ToggleStyle {
    @Environment(\.macaron) private var theme

    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            HStack(spacing: Spacing.m) {
                configuration.label
                Spacer(minLength: 0)
                Toggle("", isOn: configuration.$isOn)
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .tint(theme.accent.color)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: 48)
            .contentShape(.rect)
        }
        .buttonStyle(PressGive())
        .accessibilityElement(children: .combine)
        .accessibilityRemoveTraits(.isButton)
        .accessibilityAddTraits(.isToggle)
        .accessibilityValue(configuration.isOn ? "On" : "Off")
    }
}

/// A row of the panel to tap.
private struct CalendarsRow: View {
    let title: String
    var detail: String?
    let icon: Icon
    let action: () -> Void

    @Environment(\.macaron) private var theme
    @ScaledMetric(relativeTo: .subheadline) private var glyph: CGFloat = 24

    var body: some View {
        Button(action: action) {
            HStack(spacing: Spacing.m) {
                IconView(icon)
                    .font(Macaron.body(.body))
                    .frame(width: glyph)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 0) {
                    Text(title).font(Macaron.body(.subheadline))
                    if let detail {
                        Text(detail)
                            .font(Macaron.body(.caption))
                            .foregroundStyle(theme.muted.color)
                    }
                }
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                Spacer(minLength: 0)
            }
            .foregroundStyle(theme.text.color)
            .frame(minHeight: 44)
            .contentShape(.rect)
        }
        .buttonStyle(PressGive())
    }
}

/// The same switches in Settings, once calendars were asked for on a planner's
/// page, and not before.
struct CalendarSettings: View {
    let desk: CalendarDesk

    @Environment(\.openURL) private var openURL

    var body: some View {
        if desk.access != .unasked {
            SettingsTrayGroup(
                title: "Calendars",
                footer: desk.access == .allowed
                    ? "These show on your planner pages. TuberNotes only reads them. Accounts are in Settings, under Apps, Calendar."
                    : "TuberNotes isn't allowed to see your calendars. To show your events on planner pages, turn on Calendars in Settings, with full access."
            ) {
                ForEach(desk.calendars) { calendar in
                    SettingsToggleRow(
                        title: calendar.name, detail: calendar.account.isEmpty ? nil : calendar.account,
                        isOn: Binding { desk.shown.contains(calendar.id) } set: { desk.show(calendar.id, $0) }
                    )
                }
                SettingsButtonRow(title: desk.access == .allowed ? "Add an account" : "Open Settings", symbol: desk.access == .allowed ? .link : .settings) {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                } accessory: { EmptyView() }
            }
        }
    }
}

/// Has the notebook's planner pages show what the calendars have on them, and
/// today. A notebook with no such page near the one being read costs nothing.
struct PlannerCalendars: ViewModifier {
    let editor: EditorViewModel
    let desk: CalendarDesk

    @Environment(\.scenePhase) private var phase

    /// What is read again when any of it changes.
    private struct Wanted: Equatable {
        let planners: Set<Planner>
        let revision: Int
    }

    func body(content: Content) -> some View {
        let planners = editor.plannersNear
        content
            .task(id: Wanted(planners: planners, revision: planners.isEmpty ? 0 : desk.revision)) {
                let marks = await desk.marks(on: planners)
                if !Task.isCancelled { await editor.show(marks) }
            }
            .onChange(of: phase) { _, phase in if phase == .active { turn() } }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in turn() }
            .onReceive(NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange)) { _ in turn() }
            // 12 hours or 24, and what the days are called.
            .onReceive(NotificationCenter.default.publisher(for: NSLocale.currentLocaleDidChangeNotification)) { _ in
                if !editor.plannersNear.isEmpty { editor.drawPagesAgain() }
            }
    }

    private func turn() {
        guard !editor.plannersNear.isEmpty else { return }
        Task { await desk.turn() }
    }
}
