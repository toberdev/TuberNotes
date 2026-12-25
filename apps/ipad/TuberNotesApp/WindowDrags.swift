import SwiftUI
import TNCore
import TNEditor
import TNLibrary
import TNModel
import UIKit
import UniformTypeIdentifiers

/// An open notebook on its way, by its tab, to another window or to the edge of
/// the screen, where the system makes one for it.
struct DraggedTab: Transferable, Codable {
    static let type = UTType(exportedAs: "com.tubernotes.tab")
    let notebook: NotebookID

    static var transferRepresentation: some TransferRepresentation { CodableRepresentation(contentType: type) }
}

extension NSItemProvider {
    /// `carried`, for the app itself, and the way to a window with `notebook` in
    /// it, for the system, where the iPad gives the app more than one.
    @MainActor static func dragging<Carried: Transferable & Sendable>(_ carried: Carried, opening notebook: NotebookID?) -> NSItemProvider {
        let provider = NSItemProvider()
        provider.register(carried)
        if let notebook, UIApplication.shared.supportsMultipleScenes {
            provider.registerObject(WindowScene.activity(with: notebook), visibility: .all)
        }
        return provider
    }
}

extension View {
    /// What a hold on an open notebook's tab brings out, and what the tab carries
    /// when it is dragged. On the editor's own chrome the hold has what it has
    /// everywhere else there, too.
    func tabHold(_ tab: Workspace.Tab, isOnChrome: Bool = true) -> some View { modifier(TabHold(tab: tab, isOnChrome: isOnChrome)) }

    /// Takes a tab dragged here from another window.
    func takesTabs(_ workspace: Workspace) -> some View { modifier(TakesTabs(workspace: workspace)) }
}

private struct TabHold: ViewModifier {
    let tab: Workspace.Tab
    let isOnChrome: Bool

    @Environment(Workspace.self) private var workspace
    @Environment(\.macaron) private var theme

    func body(content: Content) -> some View {
        content
            .contentShape(.contextMenuPreview, Capsule())
            .contextMenu {
                Section {
                    Button("Rename", icon: .rename) { workspace.renaming = tab.id }
                    OpenInNewWindowButton(notebook: tab.id)
                }
                Section {
                    Button("Close", icon: .close) { Task { await workspace.close(tabID: tab.id) } }
                    if workspace.tabs.count > 1 {
                        Button("Close others") { Task { await workspace.closeOthers(than: tab.id) } }
                    }
                }
                if isOnChrome { CustomizeChromeButton() }
            }
            .onDrag {
                workspace.app.draggedTab = tab.id
                return .dragging(DraggedTab(notebook: tab.id), opening: tab.id)
            } preview: {
                Text(tab.name)
                    .font(Macaron.title(.footnote))
                    .foregroundStyle(theme.text.color)
                    .lineLimit(1)
                    .padding(.horizontal, Spacing.l)
                    .frame(height: Macaron.chip)
                    .background(theme.chrome.color, in: .capsule)
                    .contentShape(.dragPreview, Capsule())
            }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { workspace.tabFrames.cells[.init(tab: tab.id, isOnChrome: isOnChrome)] = $0 }
            // What a drag does, for someone who can't drag.
            .accessibilityActions {
                if let at = workspace.tabs.firstIndex(where: { $0.id == tab.id }) {
                    if at > 0 { Button("Move left") { workspace.moveTab(tab.id, to: at - 1) } }
                    if at < workspace.tabs.count - 1 { Button("Move right") { workspace.moveTab(tab.id, to: at + 1) } }
                }
            }
    }
}

/// Where a window's tabs are, and the finger that has one of them, on the screen.
@MainActor
final class TabFrames {
    struct Cell: Hashable {
        let tab: NotebookID
        /// Home is there behind the notebook, with a row of its own.
        let isOnChrome: Bool
    }

    var cells: [Cell: CGRect] = [:]
    var finger: CGPoint?
    /// Until when the tabs are on their way to where they go.
    var settled = ContinuousClock.now

    /// Where `held` goes with the finger where it is: the place of the tab
    /// under it, as soon as the held one would be under it there. The two
    /// would change places back and forth otherwise, where one is wider.
    func place(of held: NotebookID, among tabs: [NotebookID], isOnChrome: Bool) -> Int? {
        guard let finger, let from = tabs.firstIndex(of: held), let width = cells[Cell(tab: held, isOnChrome: isOnChrome)]?.width else { return nil }
        return tabs.firstIndex { tab in
            guard tab != held, let frame = cells[Cell(tab: tab, isOnChrome: isOnChrome)], frame.contains(finger) else { return false }
            return from < tabs.firstIndex(of: tab)! ? finger.x > frame.maxX - width : finger.x < frame.minX + width
        }
    }
}

extension View {
    /// The name of a notebook that is open, asked for from its tab or its menu.
    func renamesTabs(_ workspace: Workspace) -> some View { modifier(RenamesTabs(workspace: workspace)) }
}

extension View {
    /// The old name is chosen as the field opens, to be typed over.
    func choosesOldName(while isAsking: Bool) -> some View {
        onReceive(NotificationCenter.default.publisher(for: UITextField.textDidBeginEditingNotification)) { note in
            guard isAsking, let field = note.object as? UITextField else { return }
            Task { field.selectAll(nil) }
        }
    }
}

private struct RenamesTabs: ViewModifier {
    @Bindable var workspace: Workspace
    @State private var name = ""

    private var tab: Workspace.Tab? { workspace.tabs.first { $0.id == workspace.renaming } }

    func body(content: Content) -> some View {
        content
            .onChange(of: workspace.renaming) { if let tab { name = tab.name } }
            .alert("Rename", isPresented: Binding { tab != nil } set: { if !$0 { workspace.renaming = nil } }, presenting: tab) { tab in
                TextField("Name", text: $name)
                Button("Cancel", role: .cancel) {}
                Button("Rename") { workspace.rename(tab.id, to: name) }
                    .disabled(LibraryBrowser.name(name).isEmpty)
            }
            .choosesOldName(while: tab != nil)
    }
}

/// *Open in new window*, for a notebook, and nothing where the iPad has no other
/// window for it.
struct OpenInNewWindowButton: View {
    let notebook: NotebookID
    @Environment(Workspace.self) private var workspace

    var body: some View {
        if workspace.app.canOpenWindows {
            Button(MenuAction.openInNewWindow.title(in: MenuAction.Moment()), icon: .openOutside) { workspace.openInNewWindow(notebook) }
        }
    }
}

/// The window's edge is dashed, as a folder's is, while another window's tab is
/// over it: let go of, the notebook comes here. One of its own changes nothing.
private struct TakesTabs: ViewModifier {
    let workspace: Workspace
    @State private var place = UUID()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isOver: Bool { !workspace.tabOver.isEmpty }

    func body(content: Content) -> some View {
        content
            .overlay {
                if isOver {
                    ConcentricRectangle(corners: .concentric(minimum: .fixed(Macaron.shellRadius)))
                        .stroke(workspace.theme.accent.color, style: StrokeStyle(lineWidth: Macaron.dashLine * 2, dash: Macaron.dash))
                        .padding(Spacing.xs)
                        .ignoresSafeArea()
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                        .transition(.opacity)
                }
            }
            .animation(MacaronCurve.motion(MacaronCurve.arrive, reduced: reduceMotion), value: isOver)
            .onDrop(of: [DraggedTab.type], delegate: TabDrop(workspace: workspace, place: place))
    }
}

extension View {
    /// The row a window's tabs are in, where one of them is dragged among the
    /// others. The row hears of it and not each tab: they change places under
    /// the finger.
    func tabRow() -> some View { modifier(TabRow()) }
}

private struct TabRow: ViewModifier {
    @Environment(Workspace.self) private var workspace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var frame = CGRect.zero

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame = $0 }
            .onDrop(of: [DraggedTab.type], delegate: TabOrder(workspace: workspace, origin: frame.origin, animation: MacaronCurve.motion(MacaronCurve.settle, reduced: reduceMotion)))
    }
}

private struct TabOrder: DropDelegate {
    let workspace: Workspace
    let origin: CGPoint
    let animation: Animation

    private var held: NotebookID? { workspace.app.draggedTab.flatMap { id in workspace.tabs.contains { $0.id == id } ? id : nil } }

    func validateDrop(info: DropInfo) -> Bool { workspace.app.draggedTab != nil }
    func dropExited(info: DropInfo) { workspace.tabFrames.finger = nil }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        workspace.tabFrames.finger = CGPoint(x: origin.x + info.location.x, y: origin.y + info.location.y)
        follow()
        return DropProposal(operation: .move)
    }

    private func follow() {
        let frames = workspace.tabFrames
        guard let held, frames.settled <= .now, let place = frames.place(of: held, among: workspace.tabs.map(\.id), isOnChrome: workspace.activeTabID != nil) else { return }
        frames.settled = .now + .milliseconds(250)
        withAnimation(animation) { workspace.moveTab(held, to: place) }
        // A finger that rests is told of no more, and can be over the next.
        Task {
            try? await Task.sleep(until: frames.settled)
            follow()
        }
    }

    func performDrop(info: DropInfo) -> Bool {
        workspace.tabFrames.finger = nil
        guard let tab = workspace.app.draggedTab else { return false }
        if held == nil { Task { await workspace.take(tab) } }
        workspace.app.draggedTab = nil
        return true
    }
}

/// Every window is this app's, so what is dragged is known without reading it.
private struct TabDrop: DropDelegate {
    let workspace: Workspace
    let place: UUID

    func validateDrop(info: DropInfo) -> Bool { workspace.comingTab != nil }
    func dropEntered(info: DropInfo) { workspace.tab(isOver: true, place) }
    func dropExited(info: DropInfo) { workspace.tab(isOver: false, place) }
    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: workspace.comingTab == nil ? .cancel : .move) }
    func performDrop(info: DropInfo) -> Bool { workspace.takeDraggedTab() }
}

/// A tab dragged here from another window. What takes something else in the
/// window hears of it before the window does and passes it on: the innermost
/// place under a drag is the only one that is told.
extension Workspace {
    /// The notebook, while another window has it.
    var comingTab: NotebookID? {
        app.draggedTab.flatMap { id in app.window(holding: id).flatMap { $0 === self ? nil : id } }
    }

    /// It is over `place`, or has left it: it may be told of the next one first.
    func tab(isOver: Bool, _ place: UUID) {
        if isOver, comingTab != nil { tabOver.insert(place) } else { tabOver.remove(place) }
    }

    func takeDraggedTab() -> Bool {
        tabOver = []
        guard let notebook = comingTab else { return false }
        app.draggedTab = nil
        Task { await take(notebook) }
        return true
    }
}

extension Workspace {
    /// The pages in the hand, where `editor`'s notebook can take them: its own, or
    /// those of the notebook open in another window. A whiteboard and a notebook
    /// take none of each other's.
    func pagesInHand(for editor: EditorViewModel) -> DraggedPages? {
        guard let held = app.draggedPages, held.notebook != editor.notebookID else { return app.draggedPages }
        guard !editor.isWhiteboard, let source = app.editor(of: held.notebook), !source.isWhiteboard, library.locks.isOpen(held.notebook) else { return nil }
        return held
    }

    /// `dragged` let go of among `editor`'s pages, before `target` or last: moved,
    /// when they are its own, and copied when they come from the notebook in another
    /// window, which keeps them. The copies are there once what this gives is done.
    @discardableResult
    func drop(_ dragged: DraggedPages, in editor: EditorViewModel, before target: PageID?) -> Task<Void, Never>? {
        guard dragged.notebook != editor.notebookID else {
            editor.movePages(dragged.all, before: target)
            return nil
        }
        guard let source = app.editor(of: dragged.notebook), library.locks.isOpen(dragged.notebook) else { return nil }
        return Task { await editor.takePages(dragged.all, from: source, before: target) }
    }
}
