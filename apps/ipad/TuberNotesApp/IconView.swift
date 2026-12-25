import SwiftUI
import TNCore
import TNLibrary
import TNModel
import UIKit

/// One of TuberNotes' own icons (`Docs/Design/Feel.md`, *Icons*): its line in
/// the color of the words round it, its working part in highlighter. It
/// takes its size and weight from the font, as a system symbol does.
struct IconView: View {
    let icon: Icon

    @Environment(\.macaron) private var theme
    @Environment(\.iconMarker) private var marker
    @Environment(\.isEnabled) private var isEnabled
    /// Increased in a list's chosen row, which iOS 27 fills with the tint:
    /// ink here, that an accent would sink into.
    @Environment(\.backgroundProminence) private var prominence

    init(_ icon: Icon) { self.icon = icon }

    var body: some View {
        switch marker == .accent && prominence == .increased ? .line : marker {
        case .accent:
            Image(icon: icon)
                .symbolRenderingMode(.palette)
                // macaron: one-off the line is the color of the words round the icon, whatever that is.
                .foregroundStyle(.primary, theme.marker.color.opacity(isEnabled ? 1 : 0.5))
        case .line:
            Image(icon: icon).symbolRenderingMode(.hierarchical)
        case .folder(let color):
            Image(icon: icon)
                .symbolRenderingMode(.palette)
                // macaron: one-off the line is the color of the words round the icon, whatever that is.
                .foregroundStyle(.primary, LibraryStyle.marker(color, in: theme).color)
        }
    }
}

/// What the highlighter in an icon is colored with.
enum IconMarker: Equatable {
    /// The theme's accent, thinned: every icon at rest.
    case accent
    /// The line's own color, thinned, where an accent would clash: a red
    /// Delete, an icon on a filled button.
    case line
    /// The color a folder was given, whole. Its yellow or its beige drawn as
    /// a line could not be seen on white.
    case folder(FolderColor)
}

extension EnvironmentValues {
    @Entry var iconMarker: IconMarker = .accent
}

/// Whether a thing is picked: a check on a solid disc of the accent, or an
/// empty ring in the color of the words round it.
struct IconCheck: View {
    var isOn = true

    @Environment(\.macaron) private var theme

    var body: some View {
        Image(icon: isOn ? .selected : .unselected)
            .symbolRenderingMode(.palette)
            .foregroundStyle(isOn ? AnyShapeStyle(theme.label(on: theme.accent).color) : AnyShapeStyle(.primary), theme.accent.color)
            .contentTransition(.symbolEffect(.replace))
    }
}

extension Image {
    /// The icon of a menu's row that deletes, in the red the system gives the
    /// row's words. It leaves the icon out of it.
    init(deleting icon: Icon) {
        guard let image = UIImage(named: icon.rawValue, in: Icon.bundle, compatibleWith: nil) else {
            TNPrecondition.fail("the catalog has no icon named \(icon.rawValue)")
        }
        // macaron: one-off UIKit's destructive color, to match the words beside it.
        self.init(uiImage: image.withTintColor(.systemRed, renderingMode: .alwaysOriginal))
    }
}

extension Label where Title == Text, Icon == Image {
    init(_ title: String, icon: TNModel.Icon) {
        self.init { Text(title) } icon: { Image(icon: icon) }
    }
}

/// An icon and its name for a bar, which shows the icon alone. A menu's row
/// takes `Label(_:icon:)`: a menu draws an image and no other view.
struct IconLabel: View {
    let title: String
    let icon: Icon

    init(_ title: String, _ icon: Icon) {
        self.title = title
        self.icon = icon
    }

    var body: some View {
        Label { Text(title) } icon: { IconView(icon) }
    }
}

extension Button where Label == SwiftUI.Label<Text, Image> {
    @MainActor init(_ title: String, icon: Icon, role: ButtonRole? = nil, action: @escaping () -> Void) {
        self.init(role: role, action: action) {
            SwiftUI.Label { Text(title) } icon: { role == .destructive ? Image(deleting: icon) : Image(icon: icon) }
        }
    }
}
