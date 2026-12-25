/// `-TNWidgets`: the widgets as they are drawn, by day, by night, in one tint,
/// on the Lock Screen, and with nothing to show.
enum WidgetShot: String {
    case home, night, tinted, lock, empty
}

#if DEBUG
import SwiftUI
import TNModel

/// How large a widget is on an iPad, in points, by the screen it is on.
enum WidgetSizes: CaseIterable {
    case mini, eleven, thirteen

    subscript(_ shape: WidgetShape) -> CGSize {
        let (small, wide, across): (CGFloat, CGFloat, CGFloat) = switch self {
        case .mini: (141, 305.5, 634.5)
        case .eleven: (155, 342, 715.5)
        case .thirteen: (170, 378.5, 795)
        }
        return switch shape {
        case .small: CGSize(width: small, height: small)
        case .medium: CGSize(width: wide, height: small)
        case .large: CGSize(width: wide, height: wide)
        case .extraLarge: CGSize(width: across, height: wide)
        case .tall: CGSize(width: wide, height: across)
        case .circular: CGSize(width: 58, height: 58)
        case .rectangular: CGSize(width: 140, height: 62)
        case .inline: CGSize(width: 220, height: 24)
        }
    }
}

/// Every widget on one screen, of what `WidgetDesk` leaves them of the seeded
/// library. The system draws the ground and the corners of a real one.
struct WidgetGallery: View {
    let shot: WidgetShot

    @Environment(Workspace.self) private var workspace
    @State private var glance: Glance?
    @State private var isDrawn = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.xl) {
                if isDrawn {
                    if shot == .lock { accessories } else { widgets }
                }
            }
            .padding(Spacing.xl)
            .frame(maxWidth: .infinity)
        }
        // macaron: one-off a stand-in for somebody's wallpaper, for a screenshot.
        .background(LinearGradient(colors: shot == .home || shot == .empty ? [.mint, .cyan] : [.indigo, .black], startPoint: .top, endPoint: .bottom))
        .environment(\.colorScheme, shot == .home || shot == .empty ? .light : .dark)
        .environment(\.isWidgetTinted, shot == .tinted || shot == .lock)
        .environment(\.glancePictures, GlancePictures { GlanceStore.shared?.picture($0) })
        .task {
            if shot != .empty {
                // Once the seed has settled on Home, with its cards and tasks.
                for _ in 0..<600 where !(workspace.cards.hasCards && workspace.tasks.hasAny) { try? await Task.sleep(for: .milliseconds(100)) }
                await workspace.widgets.refresh()
                glance = GlanceStore.shared?.load()
            } else {
                glance = Glance()
            }
            isDrawn = true
        }
    }

    private var moment: GlanceMoment { GlanceMoment(date: .now, glance: glance) }

    @ViewBuilder private var widgets: some View {
        HStack(alignment: .top, spacing: Spacing.xl) {
            tile(.large) { JumpBackFace(moment: moment, shape: .large) }
            VStack(spacing: Spacing.xl) {
                HStack(spacing: Spacing.xl) {
                    tile(.small) { QuickNoteFace(shape: .small) }
                    tile(.small) { ReviewFace(moment: moment, shape: .small) }
                }
                tile(.medium) { tasks(.medium) }
            }
        }
        HStack(alignment: .top, spacing: Spacing.xl) {
            tile(.large) { tasks(.large) }
            VStack(spacing: Spacing.xl) {
                tile(.medium) { JumpBackFace(moment: moment, shape: .medium) }
                tile(.small) { JumpBackFace(moment: moment, shape: .small) }
            }
        }
        tile(.extraLarge) { JumpBackFace(moment: moment, shape: .extraLarge) }
        tile(.tall) { JumpBackFace(moment: moment, shape: .tall) }
    }

    private var accessories: some View {
        HStack(spacing: Spacing.xl) {
            bare(.circular) { QuickNoteFace(shape: .circular) }
            bare(.circular) { ReviewFace(moment: moment, shape: .circular) }
            bare(.circular) { tasks(.circular) }
            bare(.rectangular) { ReviewFace(moment: moment, shape: .rectangular) }
            bare(.rectangular) { tasks(.rectangular) }
            bare(.inline) { ReviewFace(moment: moment, shape: .inline) }
        }
        // macaron: one-off the Lock Screen draws its widgets in white.
        .foregroundStyle(.white)
    }

    private func tasks(_ shape: WidgetShape) -> some View {
        TasksFace(moment: moment, shape: shape) { _, isDone in WidgetTaskCircle(isDone: isDone) }
    }

    private func tile(_ shape: WidgetShape, @ViewBuilder _ face: () -> some View) -> some View {
        let theme = ThemeChoice.system.resolve(dark: shot != .home && shot != .empty), size = WidgetSizes.eleven[shape]
        return face()
            .frame(width: size.width, height: size.height)
            .background(shot == .tinted ? AnyShapeStyle(.ultraThinMaterial) : AnyShapeStyle(theme.chrome.color))
            .clipShape(.rect(cornerRadius: Self.corner, style: .continuous))
    }

    private func bare(_ shape: WidgetShape, @ViewBuilder _ face: () -> some View) -> some View {
        let size = WidgetSizes.eleven[shape]
        return face().frame(width: size.width, height: size.height)
    }

    /// The system's own, about.
    private static let corner: CGFloat = 22
}
#endif
