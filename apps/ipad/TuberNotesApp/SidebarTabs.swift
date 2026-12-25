import SwiftUI
import TNEditor
import TNModel

/// What the sidebar beside the page holds: the pages, or a whiteboard's
/// boards; the bookmarked ones; the notebook's outline; its recordings.
enum SidebarPane: Hashable, CaseIterable {
    case pages, bookmarks, outline, recordings

    func title(onWhiteboard: Bool) -> String {
        switch self {
        case .pages: onWhiteboard ? "Boards" : "Pages"
        case .bookmarks: "Bookmarks"
        case .outline: "Outline"
        case .recordings: "Recordings"
        }
    }

    func icon(onWhiteboard: Bool) -> Icon {
        switch self {
        case .pages: onWhiteboard ? .whiteboard : .page
        case .bookmarks: .bookmark
        case .outline: .outline
        case .recordings: .microphone
        }
    }
}

/// Which of them there is something in, and which is up. A tab is there
/// when it has something to show: the pages always, bookmarks in any
/// notebook, since that is where a person looks for how to make one, and
/// the outline and the recordings only when there is one.
struct SidebarTabs: Equatable {
    var isWhiteboard = false
    var outline = Presence.absent
    var recordings = Presence.absent

    var all: [SidebarPane] {
        SidebarPane.allCases.filter { presence(of: $0) == .present }
    }

    /// The ones with something to show or that may turn out to have.
    var mayHold: [SidebarPane] { SidebarPane.allCases.filter { presence(of: $0) != .absent } }

    /// The one that is up when `chosen` was asked for, which the window
    /// keeps from one tab to the next: itself while it has something, or may
    /// have, and the pages when it has nothing.
    func up(_ chosen: SidebarPane) -> SidebarPane { presence(of: chosen) == .absent ? .pages : chosen }

    /// What stays chosen as `was` turned into this with `chosen` asked for.
    /// The pages, when what was asked for went from under the person, or
    /// came while the pages stood in for it: a tab that comes back is there
    /// to be chosen, and does not put itself up.
    func settled(_ chosen: SidebarPane, from was: SidebarTabs) -> SidebarPane {
        let before = was.presence(of: chosen), now = presence(of: chosen)
        return (before == .absent) != (now == .absent) ? .pages : chosen
    }

    private func presence(of pane: SidebarPane) -> Presence {
        switch pane {
        case .pages: .present
        case .bookmarks: isWhiteboard ? .absent : .present
        case .outline: isWhiteboard ? .absent : outline
        case .recordings: recordings
        }
    }
}

/// The sidebar's tabs: an icon each on one track, as wide as the pane. The
/// panel's title says which is up, since four names don't fit beside each
/// other; each icon has its own for VoiceOver.
struct SidebarTrack: View {
    let tabs: SidebarTabs
    let up: SidebarPane
    let choose: (SidebarPane) -> Void

    var body: some View {
        GlassTrack {
            ForEach(tabs.all, id: \.self) { pane in
                GlassIconSegment(
                    name: pane.title(onWhiteboard: tabs.isWhiteboard), icon: pane.icon(onWhiteboard: tabs.isWhiteboard), isChosen: pane == up
                ) { choose(pane) }
            }
        }
    }

    /// Whether every tab is at least a fingertip wide in `width`.
    nonisolated static func fits(_ count: Int, in width: CGFloat) -> Bool {
        let track = width - 2 * Spacing.xxs - CGFloat(max(count - 1, 0)) * MacaronGlass.gap
        return track / CGFloat(max(count, 1)) >= 44
    }
}
