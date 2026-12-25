import SwiftUI
import TNLibrary
import UniformTypeIdentifiers

/// Where a thing let go of on Home lands, and what a drag held over that place
/// opens on its way.
struct LibraryDropTarget {
    enum Place: Equatable { case folder(String), trash }

    let place: Place
    var opens: (() -> Void)?

    var takesFiles: Bool { place != .trash }

    /// What of `paths` would change its place here: not what is in the folder
    /// already, and no folder into itself or anything in it.
    func takes(_ paths: Set<String>) -> Set<String> {
        guard case .folder(let folder) = place else { return paths }
        return paths.filter { LibraryPath.parent(of: $0) != folder && $0 != folder && !folder.hasPrefix($0 + "/") }
    }
}

extension View {
    /// Takes what is dragged from Home, which moves, and files of other apps,
    /// which come in. `isTargeted` is on while letting go would do something.
    func libraryDrop(on target: LibraryDropTarget?, isInList: Bool = false, isTargeted: Binding<Bool>) -> some View {
        modifier(LibraryDrop(target: target, isInList: isInList, isTargeted: isTargeted))
    }
}

private struct LibraryDrop: ViewModifier {
    let target: LibraryDropTarget?
    let isInList: Bool
    @Binding var isTargeted: Bool

    @Environment(Workspace.self) private var workspace
    @Environment(\.dragScroll) private var scroll
    @State private var over: LibraryDropDelegate.Dragged?
    @State private var spot = Spot()
    @State private var place = UUID()

    private final class Spot { weak var view: UIView? }

    /// How long a drag is held over a folder before the folder opens under it.
    private static let hold: Duration = .seconds(1)

    /// Asked again as the folder on screen changes under a drag held still. One
    /// that was called off here is not another that is somewhere else.
    private var lands: Bool {
        switch over {
        case .items(let paths): paths == workspace.library.carried && target?.takes(paths).isEmpty == false
        case .files: target?.takesFiles == true
        case .tab, nil: false
        }
    }

    func body(content: Content) -> some View {
        content
            .background { Whereabouts { spot.view = $0 }.accessibilityHidden(true) }
            .onDrop(of: [DraggedLibraryItems.type, DraggedTab.type] + ImportReader.notebooks, delegate: LibraryDropDelegate(target: target, isInList: isInList, workspace: workspace, over: $over) {
                scroll?.follow($0, in: spot.view)
            })
            .onChange(of: lands) { isTargeted = $1 }
            // The window takes it, wherever in it this is.
            .onChange(of: over == .tab) { workspace.tab(isOver: $1, place) }
            // The place it is over is another once Back has gone back.
            .task(id: lands ? target?.place : nil) {
                guard lands, let opens = target?.opens else { return }
                try? await Task.sleep(for: Self.hold)
                if !Task.isCancelled { opens() }
            }
    }
}

/// What is carried off Home is known without reading it: every window is this
/// app's (`Library.carried`).
private struct LibraryDropDelegate: DropDelegate {
    enum Dragged: Equatable { case items(Set<String>), files, tab }

    let target: LibraryDropTarget?
    /// A `List` calls off a drop on its row that says it moves (iOS 26.5), so
    /// there it goes by a copy's name, and has a copy's badge.
    let isInList: Bool
    let workspace: Workspace
    @Binding var over: Dragged?
    /// Where in the view the drag is, or nil once it has left it.
    let follow: (CGPoint?) -> Void

    private func dragged(_ info: DropInfo) -> Dragged? {
        if info.hasItemsConforming(to: [DraggedTab.type]) { return workspace.comingTab == nil ? nil : .tab }
        if info.hasItemsConforming(to: [DraggedLibraryItems.type]) { return .items(workspace.library.carried) }
        return info.hasItemsConforming(to: ImportReader.notebooks) ? .files : nil
    }

    func validateDrop(info: DropInfo) -> Bool {
        guard let dragged = dragged(info) else { return false }
        if dragged == .tab { return true }
        guard let target else { return false }
        return dragged != .files || target.takesFiles
    }

    func dropEntered(info: DropInfo) {
        over = dragged(info)
        follow(info.location)
    }

    func dropExited(info: DropInfo) { leave() }

    private func leave() {
        over = nil
        follow(nil)
    }

    /// What has nowhere to go here goes back to where it came from.
    func dropUpdated(info: DropInfo) -> DropProposal? {
        follow(info.location)
        return switch dragged(info) {
        case .items(let paths) where target?.takes(paths).isEmpty == false: DropProposal(operation: isInList ? .copy : .move)
        case .files where target?.takesFiles == true: DropProposal(operation: .copy)
        case .tab: DropProposal(operation: isInList ? .copy : .move)
        default: DropProposal(operation: .cancel)
        }
    }

    func performDrop(info: DropInfo) -> Bool {
        defer { leave() }
        switch (dragged(info), target?.place) {
        case (.tab, _): return workspace.takeDraggedTab()
        case (.items(let paths), .folder(let folder)):
            workspace.move(LibraryDropTarget(place: .folder(folder)).takes(paths), toFolder: folder)
        case (.items(let paths), .trash): workspace.trash(paths)
        case (.files, .folder(let folder)):
            workspace.importDropped(info.itemProviders(for: ImportReader.notebooks), into: folder)
        default: return false
        }
        return true
    }
}

/// Scrolls the listing while a drag is held by its top or its foot, whatever in
/// it the drag is over.
@MainActor @Observable
final class DragScroll {
    private(set) var isScrolling = false
    /// In points a second. Down is more than nothing.
    @ObservationIgnored private(set) var speed: CGFloat = 0
    @ObservationIgnored weak var listing: UIView?
    @ObservationIgnored private weak var over: UIView?

    /// The drag is at `point` in `view`, or has left it. It may have come to
    /// another before it is told to have left the first.
    func follow(_ point: CGPoint?, in view: UIView?) {
        guard let point else {
            if over === view { (over, speed, isScrolling) = (nil, 0, false) }
            return
        }
        guard let listing, let view else { return }
        over = view
        speed = Self.speed(at: listing.convert(point, from: view).y, of: listing.bounds.height)
        if isScrolling != (speed != 0) { isScrolling.toggle() }
    }

    /// Faster the nearer the edge.
    static func speed(at y: CGFloat, of height: CGFloat) -> CGFloat {
        let edge = min(72, height / 4)
        guard edge > 0 else { return 0 }
        let into = y < edge ? (y - edge) / edge : max(0, (y - (height - edge)) / edge)
        return max(-1, min(1, into)) * 900
    }
}

extension EnvironmentValues {
    @Entry var dragScroll: DragScroll?
}

/// The folder on screen takes what is let go of anywhere in its listing but on
/// another folder: a file from another app, or something carried in here from
/// the folder it was in.
struct LibraryGroundDrop: ViewModifier {
    let browser: LibraryBrowser

    @State private var isTargeted = false
    @State private var scroll = DragScroll()
    @Environment(\.macaron) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// A search's results and the other collections are of many folders.
    private var target: LibraryDropTarget? {
        browser.section == .documents && browser.searchText.isEmpty ? LibraryDropTarget(place: .folder(browser.folder)) : nil
    }

    func body(content: Content) -> some View {
        content
            .overlay {
                // Dashed, as the folder a drag is over is.
                if isTargeted {
                    RoundedRectangle(cornerRadius: Macaron.shellRadius, style: .continuous)
                        .strokeBorder(theme.accent.color, style: StrokeStyle(lineWidth: Macaron.dashLine, dash: Macaron.dash))
                        .padding(Spacing.xs)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                        .transition(.opacity)
                }
            }
            .animation(MacaronCurve.motion(isTargeted ? MacaronCurve.fadeIn : MacaronCurve.fadeOut, reduced: reduceMotion), value: isTargeted)
            .background { Whereabouts { scroll.listing = $0 }.accessibilityHidden(true) }
            .libraryDrop(on: target, isTargeted: $isTargeted)
            .environment(\.dragScroll, scroll)
    }
}
