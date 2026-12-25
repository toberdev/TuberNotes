import SwiftUI
import TNLibrary
import UIKit

/// What Home has just done with something, where it can't be seen: which folder
/// took it, or that it went to the trash.
struct HomeNotice: Identifiable, Equatable {
    let id = UUID()
    let words: String
    /// Takes it back, where that can be done.
    var undo: (@MainActor () async -> Void)?

    static func == (a: HomeNotice, b: HomeNotice) -> Bool { a.id == b.id }

    /// "Moved to Biology", or "Moved 3 items to Biology".
    static func moved(_ count: Int, to place: String) -> String {
        count == 1 ? "Moved to \(place)" : "Moved \(count) items to \(place)"
    }

    /// "Restored to Biology", or "Restored 3 items" when they are not all in
    /// one place.
    static func restored(_ items: [LibraryItem]) -> String { said("Restored", items, "items") }

    static func imported(_ items: [LibraryItem]) -> String { said("Imported", items, "notebooks") }

    private static func said(_ act: String, _ items: [LibraryItem], _ things: String) -> String {
        let what = items.count == 1 ? act : "\(act) \(items.count) \(things)", places = Set(items.map(\.parentPath))
        return places.count == 1 ? "\(what) to \(LibraryMovePicker.name(of: places.first ?? ""))" : what
    }
}

/// The notice, in a capsule of glass at the foot of the window, gone again by
/// itself. Command Z is its Undo while it is up.
struct HomeNoticeCapsule: View {
    let notice: HomeNotice

    @Environment(Workspace.self) private var workspace
    @Environment(\.macaron) private var theme

    /// Long enough to read it and to think again, and longer for somebody who
    /// has to be told that it is there.
    private static var stays: Duration { UIAccessibility.isVoiceOverRunning ? .seconds(20) : .seconds(6) }

    var body: some View {
        GlassCapsule {
            Text(notice.words)
                .font(Macaron.body(.subheadline))
                .lineLimit(1)
                .truncationMode(.middle)
                .padding(.horizontal, Spacing.l)
            if notice.undo != nil {
                GlassDivider()
                Button { workspace.undoNotice() } label: {
                    Text("Undo")
                        .font(Macaron.title(.subheadline))
                        .padding(.leading, Spacing.s)
                        .padding(.trailing, Spacing.l)
                        .frame(minHeight: GlassMetrics.editor.control)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .keyboardShortcut("z")
            }
        }
        .foregroundStyle(theme.text.color)
        .environment(\.glassMetrics, .editor)
        .task(id: notice.id) {
            AccessibilityNotification.Announcement(notice.words).post()
            try? await Task.sleep(for: Self.stays)
            guard !Task.isCancelled else { return }
            workspace.dismissNotice(notice)
        }
    }
}
