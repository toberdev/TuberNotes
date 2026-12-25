import SwiftUI
import TNLibrary
import TNModel

/// The library's own surfaces, in one place: what floats over the covers
/// and what the menus and the inspector set their content on.
///
/// The bars are the system's (`LibraryView`); what floats in the listing —
/// the open-notebooks dock, the inspector, a cover's star — is the shared
/// glass kit's (`MacaronGlass` and its views in `MacaronKit`). The content
/// those float holds sits in Slate's trays (`Docs/Design/Feel.md`, *What
/// stays ours*): a recessed grey tray holding white cards inset four
/// points, its radius the card's plus the inset, so the corners run
/// parallel.
enum LibraryGlass {
    /// A capsule of controls.
    static let capsule = MacaronGlass.capsule
    /// A control inside one.
    static let control = MacaronGlass.control
    /// What separates the capsule's edge from the controls in it.
    static let padding = MacaronGlass.inset
}

/// Slate's tray, in the kit's radii: the tray's corner, the card's inside
/// it, and the inset between them.
enum LibraryTrayMetrics {
    /// From the tray's edge to a card, and between two cards.
    static let inset = MacaronRadius.trayInset
    /// A card's corner.
    static let cardRadius = MacaronRadius.card
    /// The tray's corner: the card's, carried out by the inset.
    static let radius = MacaronRadius.tray
    /// A row inside a card is a finger's height at least.
    static let row: CGFloat = 44
    /// What the system leaves over and under a sidebar row's content.
    static let sidebarRoom: CGFloat = 11
}

extension Theme {
    /// A tray's recess: a step into the chrome by day, and the ground after
    /// dark, where the cards are the lighter chrome.
    var trayFill: RGBA8 { invertsMix ? ground : hover }
    /// A card in a tray: white by day, the chrome after dark.
    var trayCard: RGBA8 { invertsMix ? chrome : paper }
}

extension View {
    /// A place in a sidebar, one finger tall whatever its row holds. The
    /// system adds its own room above and below a sidebar row's content,
    /// whatever insets the row asks for, so a folder with a disclosure, a
    /// whole target tall, stood half as high again as the rows round it.
    func sidebarRow() -> some View {
        frame(height: LibraryTrayMetrics.row - 2 * LibraryTrayMetrics.sidebarRoom)
    }

    /// A sidebar row in the text's color whether it is chosen or not, its count
    /// with it. Left to the list a chosen one was the accent's, and still the
    /// last theme's after another was chosen.
    func sidebarInk() -> some View { modifier(SidebarInk()) }

    /// The list those rows are in, whose own floor is taller than they are.
    func sidebarRows() -> some View {
        environment(\.defaultMinListRowHeight, LibraryTrayMetrics.row)
    }

    /// The kit's capsule, round a row of floating controls.
    func libraryGlassCapsule() -> some View {
        GlassCapsule { self }
    }
}

private struct SidebarInk: ViewModifier {
    @Environment(\.macaron) private var theme
    /// Increased where the row is filled solid, for a keyboard.
    @Environment(\.backgroundProminence) private var prominence

    func body(content: Content) -> some View {
        content.foregroundStyle(prominence == .increased ? .white : theme.text.color)
    }
}

/// The words of a sidebar's row, one weight whether the row is chosen or
/// not: the highlight says where you are. The system makes a chosen row's
/// words bold, and only a weight set on the words themselves stops it; one
/// on the row or its label does not.
struct SidebarName: View {
    let text: String
    @Environment(\.dynamicTypeSize) private var typeSize

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(Macaron.body(.body))
            .fontWeight(.regular)
            .lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
    }
}

/// A recessed tray: its cards, side by side or one over the other, inset
/// four points from its edge and from each other.
struct LibraryTray<Content: View>: View {
    var axis: Axis = .vertical
    @ViewBuilder var content: () -> Content

    @Environment(\.macaron) private var theme

    var body: some View {
        Group {
            switch axis {
            case .vertical: VStack(spacing: LibraryTrayMetrics.inset, content: content)
            case .horizontal: HStack(spacing: LibraryTrayMetrics.inset, content: content)
            }
        }
        .padding(LibraryTrayMetrics.inset)
        .background {
            RoundedRectangle(cornerRadius: LibraryTrayMetrics.radius, style: .continuous)
                .fill(theme.trayFill.color)
        }
    }
}

/// A white card in a tray. Rows inside it are divided by hairlines, which
/// `LibraryTrayRow` draws above every row but the first.
struct LibraryTrayCard<Content: View>: View {
    @ViewBuilder var content: () -> Content

    @Environment(\.macaron) private var theme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: LibraryTrayMetrics.cardRadius, style: .continuous)
        VStack(spacing: 0, content: content)
            .frame(maxWidth: .infinity)
            .background { shape.fill(theme.trayCard.color) }
            .clipShape(shape)
            .overlay { shape.strokeBorder(theme.hairline, lineWidth: Macaron.line) }
    }
}

/// One row of a card: at least a finger tall, with a hairline above it when
/// it follows another.
struct LibraryTrayRow<Content: View>: View {
    var isFirst = false
    @ViewBuilder var content: () -> Content

    @Environment(\.macaron) private var theme

    var body: some View {
        HStack(spacing: Spacing.m, content: content)
            .padding(.horizontal, Spacing.m)
            .frame(maxWidth: .infinity, minHeight: LibraryTrayMetrics.row, alignment: .leading)
            .overlay(alignment: .top) {
                if !isFirst {
                    Rectangle().fill(theme.hairline).frame(height: Macaron.line).padding(.leading, Spacing.m)
                }
            }
    }
}

/// A row of a card that does one thing: its glyph and its name. The whole
/// row is the target.
struct LibraryTrayButton: View {
    let title: String
    let icon: Icon
    var isFirst = false
    let action: () -> Void

    @Environment(\.macaron) private var theme

    var body: some View {
        Button(action: action) {
            LibraryTrayRow(isFirst: isFirst) {
                IconView(icon)
                    .font(Macaron.body(.subheadline))
                    .foregroundStyle(theme.muted.color)
                    .frame(width: 24)
                Text(title)
                    .font(Macaron.body(.subheadline))
                    .foregroundStyle(theme.text.color)
                Spacer(minLength: 0)
            }
            .contentShape(.rect)
        }
        .buttonStyle(LibraryPressStyle())
    }
}

/// A press on a tray's row or tile: the card dims under the finger.
struct LibraryPressStyle: ButtonStyle {
    @Environment(\.macaron) private var theme

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(configuration.isPressed ? theme.hover.color : .clear)
            .animation(MacaronCurve.press, value: configuration.isPressed)
    }
}

/// A capsule button, drawn 36 tall with a target of 44. The screen's one
/// primary action is in the ink: a solid capsule with its words in whatever
/// reads on it. Any other is quiet, on the chrome. Both carry Slate's ring
/// and its tight drop, as every raised surface does.
struct LibraryActionButton: View {
    let title: String
    var icon: Icon?
    var isPrimary = true
    var isEnabled = true
    var fillsWidth = false
    let action: () -> Void

    @Environment(\.macaron) private var theme

    private static let height: CGFloat = 36

    var body: some View {
        Button(action: action) {
            HStack(spacing: Macaron.rowGap) {
                if let icon { IconView(icon).font(Macaron.title(.footnote)) }
                Text(title).font(Macaron.title(.subheadline))
            }
            .foregroundStyle(isPrimary ? theme.label(on: theme.ink).color : theme.text.color)
            .environment(\.iconMarker, isPrimary ? .line : .accent)
            .padding(.horizontal, Spacing.l)
            .frame(maxWidth: fillsWidth ? .infinity : nil)
            .frame(height: Self.height)
            .macaronSurface(isPrimary ? theme.ink : theme.chrome, radius: MacaronRadius.capsule(Self.height))
            .padding(.vertical, Spacing.xs)
            .contentShape(.rect)
        }
        .buttonStyle(LibraryInkPress())
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1 : 0.4)
        .fixedSize(horizontal: !fillsWidth, vertical: true)
    }
}

/// A capsule button gives a little under the finger.
private struct LibraryInkPress: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(MacaronCurve.press, value: configuration.isPressed)
    }
}

/// A round button on glass: one symbol in a capsule of its own.
struct LibraryGlassButton: View {
    let name: String
    let icon: Icon
    var isHeld = false
    let action: () -> Void

    var body: some View {
        GlassCapsule {
            GlassButton(name: name, icon: icon, isHeld: isHeld, action: action)
        }
    }
}

extension LibrarySection {
    /// The collections, in the order every arrangement lists them. Tasks and
    /// Review are among them once there is something in them, and while they
    /// are the one shown.
    @MainActor static func shown(in workspace: Workspace) -> [LibrarySection] {
        let shown = workspace.browser.section
        return [.documents, .favorites] + (workspace.tasks.hasAny || shown == .tasks ? [.tasks] : [])
            + (workspace.cards.hasCards || shown == .review ? [.review] : []) + [.trash]
    }

    var title: String {
        switch self {
        case .documents: "Documents"
        case .favorites: "Favorites"
        case .review: "Review"
        case .trash: "Trash"
        case .tasks: "Tasks"
        }
    }

    var symbol: Icon {
        switch self {
        case .documents: .folder
        case .favorites: .favorite
        case .review: .cards
        case .trash: .trash
        case .tasks: .checklist
        }
    }
}
