import SwiftUI
import TNModel

/// The measurements Settings' pages share.
enum SettingsMetrics {
    /// The shortest a row is: more than a finger's width, so a page of rows
    /// reads as a list and not a form.
    static let row: CGFloat = 52
    /// A row's words, from the card's edge.
    static let rowInset = Spacing.l
    /// From a group's heading and footer to its tray: a label sits close
    /// to what it names.
    static let labelGap = Spacing.s
    /// The column a row's glyph sits in, so every name starts at one line.
    static let glyph: CGFloat = 28
    /// The least a name is broken into lines at, at the largest text sizes.
    static let narrowName: CGFloat = 200
    /// Between one group and the next, on Feel.md's scale.
    static let groupGap = Spacing.xl
    /// A page's margin at its sides and foot.
    static let margin = Spacing.xxl
    /// From the bar to the page's name.
    static let top = Spacing.s
    /// The page's name, one line of `TypeScale.title` at the default text
    /// size, which the bar's title takes over from once it has scrolled
    /// under the bar.
    static let nameHeight: CGFloat = 34
    /// The widest a page's column gets, so a row's name and its value stay
    /// within one glance on a wide sheet.
    static let column: CGFloat = 720
}

/// A group of settings: its title, a recessed tray holding a card, the
/// rows on the card divided by hairlines, and a footer only where a choice
/// has a consequence the rows can't show.
struct SettingsTrayGroup<Content: View>: View {
    var title: String?
    var footer: String?
    @ViewBuilder var content: () -> Content

    @Environment(\.macaron) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: SettingsMetrics.labelGap) {
            if let title {
                Text(title)
                    .font(Macaron.title(.footnote))
                    .foregroundStyle(theme.muted.color)
                    .padding(.leading, MacaronRadius.trayInset + SettingsMetrics.rowInset)
                    .accessibilityAddTraits(.isHeader)
            }
            SettingsTray {
                Group(subviews: content()) { rows in
                    VStack(spacing: 0) {
                        ForEach(rows) { row in
                            if row.id != rows.first?.id {
                                Rectangle()
                                    .fill(theme.hairline)
                                    .frame(height: Macaron.line)
                                    .padding(.leading, SettingsMetrics.rowInset)
                            }
                            row
                        }
                    }
                }
            }
            if let footer {
                Text(footer)
                    .font(Macaron.body(.caption))
                    .foregroundStyle(theme.muted.color)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, MacaronRadius.trayInset + SettingsMetrics.rowInset)
            }
        }
    }
}

/// The recessed tray and the card inside it.
struct SettingsTray<Content: View>: View {
    @ViewBuilder var content: () -> Content

    @Environment(\.macaron) private var theme

    var body: some View {
        let card = RoundedRectangle(cornerRadius: MacaronRadius.card, style: .continuous)
        content()
            .frame(maxWidth: .infinity, alignment: .leading)
            .clipShape(card)
            // One edge to a boundary: the tray's, so the card inside it
            // takes no ring or shadow of its own.
            .background(theme.chrome.color, in: card)
            .padding(MacaronRadius.trayInset)
            .background(
                theme.segment.color,
                in: RoundedRectangle(cornerRadius: MacaronRadius.tray, style: .continuous)
            )
    }
}

/// A row's face: a glyph where the thing has one, its name, a second line
/// where one is needed, and what sits at its end.
struct SettingsRowFace<Accessory: View>: View {
    let title: String
    var detail: String?
    var symbol: Icon?
    var isMuted = false
    @ViewBuilder var accessory: () -> Accessory

    @Environment(\.macaron) private var theme
    /// The glyph's column, as wide as the glyph grows with Larger Text.
    @ScaledMetric(relativeTo: .body) private var glyph = SettingsMetrics.glyph
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Group {
            if typeSize.isAccessibilitySize {
                // At the largest sizes what doesn't fit beside the name goes
                // under it, as in iPadOS's Settings.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: Spacing.m) {
                        words.fixedSize()
                        Spacer(minLength: Macaron.inset)
                        accessory()
                    }
                    // A chevron or a switch stays at the end.
                    HStack(spacing: Spacing.m) {
                        words.frame(minWidth: 0, idealWidth: SettingsMetrics.narrowName, maxWidth: .infinity, alignment: .leading)
                        accessory()
                    }
                    VStack(alignment: .leading, spacing: Spacing.s) {
                        words
                        accessory()
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                HStack(spacing: Spacing.m) {
                    words
                    Spacer(minLength: Macaron.inset)
                    accessory()
                }
            }
        }
        .padding(.horizontal, SettingsMetrics.rowInset)
        .padding(.vertical, Spacing.m)
        .frame(minHeight: SettingsMetrics.row)
        .contentShape(.rect)
    }

    private var words: some View {
        HStack(spacing: Spacing.m) {
            if let symbol {
                // A glyph beside words takes their colour.
                IconView(symbol)
                    .font(Macaron.body(.body))
                    .foregroundStyle((isMuted ? theme.muted : theme.text).color)
                    .frame(width: glyph)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(title)
                    .font(Macaron.body(.body))
                    .foregroundStyle((isMuted ? theme.muted : theme.text).color)
                if let detail {
                    Text(detail)
                        .font(Macaron.body(.footnote))
                        .foregroundStyle(theme.muted.color)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

/// A value at a row's end, in the muted words.
struct SettingsValue: View {
    let text: String
    @Environment(\.macaron) private var theme

    var body: some View {
        Text(text)
            .font(Macaron.body(.body))
            .foregroundStyle(theme.muted.color)
            .lineLimit(1)
    }
}

/// The chevron a row that opens a page ends with.
struct SettingsChevron: View {
    @Environment(\.macaron) private var theme

    var body: some View {
        IconView(.chevronRight)
            .font(Macaron.title(.footnote))
            .foregroundStyle(theme.faint.color)
            .accessibilityHidden(true)
    }
}

/// One of a group's choices: tapped, it's the one, and the check moves to it.
struct SettingsChoiceRow: View {
    let title: String
    var detail: String?
    /// What the choice comes to, at the row's end before the check.
    var value: String?
    let isChosen: Bool
    let action: () -> Void

    @Environment(\.macaron) private var theme

    var body: some View {
        Button(action: action) {
            SettingsRowFace(title: title, detail: detail) {
                if let value {
                    SettingsValue(text: value)
                }
                IconView(.check)
                    .font(Macaron.title(.subheadline))
                    .foregroundStyle(theme.accent.color)
                    .opacity(isChosen ? 1 : 0)
                    .accessibilityHidden(true)
            }
        }
        .buttonStyle(SettingsRowStyle())
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}

/// A row that pushes a page: its name, the value on that page, and the
/// chevron.
struct SettingsLinkRow: View {
    let title: String
    var symbol: Icon?
    var value: String?
    let route: SettingsRoute

    var body: some View {
        NavigationLink(value: route) {
            SettingsRowFace(title: title, symbol: symbol) {
                HStack(spacing: Spacing.s) {
                    if let value { SettingsValue(text: value) }
                    SettingsChevron()
                }
            }
        }
        .buttonStyle(SettingsRowStyle())
    }
}

/// A row that does something when tapped: opens a sheet, a link, or acts.
struct SettingsButtonRow<Accessory: View>: View {
    let title: String
    var detail: String?
    var symbol: Icon?
    var role: ButtonRole?
    let action: () -> Void
    @ViewBuilder var accessory: () -> Accessory

    @Environment(\.macaron) private var theme

    var body: some View {
        Button(role: role, action: action) {
            SettingsRowFace(title: title, detail: detail, symbol: symbol) {
                accessory()
            }
        }
        .buttonStyle(SettingsRowStyle())
    }
}

/// A switch.
struct SettingsToggleRow: View {
    let title: String
    var detail: String?
    var symbol: Icon?
    @Binding var isOn: Bool

    @Environment(\.macaron) private var theme
    /// The glyph's column, as wide as the glyph grows with Larger Text.
    @ScaledMetric(relativeTo: .body) private var glyph = SettingsMetrics.glyph

    var body: some View {
        Toggle(isOn: $isOn) {
            HStack(spacing: Spacing.m) {
                if let symbol {
                    IconView(symbol)
                        .font(Macaron.body(.body))
                        .foregroundStyle(theme.text.color)
                        .frame(width: glyph)
                        .accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text(title)
                        .font(Macaron.body(.body))
                        .foregroundStyle(theme.text.color)
                    if let detail {
                        Text(detail)
                            .font(Macaron.body(.footnote))
                            .foregroundStyle(theme.muted.color)
                    }
                }
            }
        }
        .tint(theme.accent.color)
        .padding(.horizontal, SettingsMetrics.rowInset)
        .padding(.vertical, Spacing.s)
        .frame(minHeight: SettingsMetrics.row)
    }
}

/// A row whose value is chosen from a menu at its end, as iPadOS draws a
/// picker in a list.
struct SettingsMenuRow<Menu: View>: View {
    let title: String
    let value: String
    var symbol: Icon?
    @ViewBuilder var menu: () -> Menu

    @Environment(\.macaron) private var theme

    var body: some View {
        SwiftUI.Menu {
            menu()
        } label: {
            SettingsRowFace(title: title, symbol: symbol) {
                HStack(spacing: Spacing.xs) {
                    SettingsValue(text: value)
                    IconView(.choose)
                        .font(Macaron.title(.caption2))
                        .foregroundStyle(theme.muted.color)
                }
            }
        }
        .menuOrder(.fixed)
        .buttonStyle(SettingsRowStyle())
        .accessibilityLabel(title)
        .accessibilityValue(value)
    }
}

/// A row pressed: the hover wash under it while the finger is down.
struct SettingsRowStyle: ButtonStyle {
    @Environment(\.macaron) private var theme

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(configuration.isPressed ? theme.hover.color : .clear)
            .animation(MacaronCurve.press, value: configuration.isPressed)
    }
}
