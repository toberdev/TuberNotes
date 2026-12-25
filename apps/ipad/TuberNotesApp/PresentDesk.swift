import Foundation
import Observation
import TNEditor
import TNLibrary
import TNModel
import UIKit

/// What an audience is shown.
enum PresentMode: String, Codable, CaseIterable, Sendable {
    /// The iPad's own screen, as the system mirrors it.
    case everything
    /// The part of the page that is seen on the iPad, and nothing round it.
    case page
    /// All of the page, still while it is zoomed on the iPad.
    case wholePage

    var title: String {
        switch self {
        case .everything: "Everything"
        case .page: "Only the page"
        case .wholePage: "Whole page"
        }
    }

    var note: String {
        switch self {
        case .everything: "Show my screen as it is, without My notes"
        case .page: "Hide the toolbar and menus"
        case .wholePage: "Stay put while I zoom in"
        }
    }

    var symbol: Icon {
        switch self {
        case .everything: .landscape
        case .page: .page
        case .wholePage: .fitWidth
        }
    }
}

/// How somebody last presented, as `tn.present` keeps it.
struct PresentOptions: Codable, Equatable, Sendable {
    var mode = PresentMode.page
    /// My notes out or folded away; nil until they have said, and then it is
    /// the window's size that says.
    var showsNotes: Bool?
}

/// What is on the other screen (`Docs/Contract.md`, *The other screen has the
/// page and nothing else*). Every reason not to show a page is here.
enum OtherScreen: Equatable {
    /// The system's own mirror of the iPad: the app gives it nothing.
    case mirror
    case page
    /// Black.
    case blank

    static func shows(_ mode: PresentMode, isInFront: Bool, isAppHere: Bool, mayShow: Bool) -> OtherScreen {
        if mode == .everything { return .mirror }
        return isInFront && isAppHere && mayShow ? .page : .blank
    }
}

/// Presenting, as the app has it: which notebook, since when, how, and the
/// screens it is on. What of the page goes to an audience is the editor's and
/// the canvas's.
@MainActor @Observable
final class PresentDesk {
    struct Session: Equatable {
        let notebook: NotebookID
        /// When the time began.
        fileprivate(set) var began: Date
    }

    private(set) var session: Session?
    private(set) var options: PresentOptions
    /// There is another screen for the app to show on.
    private(set) var hasScreen = false
    /// My notes are up though the iPad's own screen is being recorded or
    /// shown, because their owner said so.
    var showsNotesWhileCaptured = false
    /// What the bar and My notes take at the foot of the page, for what stands
    /// over the open notebook from outside it.
    var footLine: CGFloat = 0
    /// Where it stands round the page now, for the menus to know what of it
    /// there is room for.
    var layout: PresentLayout?

    @ObservationIgnored weak var app: AppDesk? { didSet { PresentScene.desk = self } }
    @ObservationIgnored private let store = PreferenceDefaults<PresentOptions>(key: "tn.present", .standard)
    @ObservationIgnored private var windows: [ObjectIdentifier: AudienceWindow] = [:]

    init() { options = store.load() ?? PresentOptions() }

    nonisolated static func title(isOn: Bool) -> String { isOn ? "Stop presenting" : "Present" }

    var isOn: Bool { session != nil }
    func isPresenting(_ notebook: NotebookID) -> Bool { session?.notebook == notebook }

    // MARK: Asked for

    /// Whether `notebook` can be shown to anybody: one with a lock can't, and
    /// one that is on its way to having one can't either.
    func mayPresent(_ notebook: NotebookID) -> Bool { app?.library.locks.mayShow(notebook) == true }

    func begin(_ notebook: NotebookID) {
        guard mayPresent(notebook), let editor = editor(of: notebook), !isPresenting(notebook) else { return }
        end()
        session = Session(notebook: notebook, began: .now)
        editor.onAsideRestored = { [weak self] in self?.showNotes(true) }
        stayAwake()
        shutLocked()
        update()
        AccessibilityNotification.Announcement("Presenting").post()
    }

    func stop() {
        guard isOn else { return }
        end()
        update()
        AccessibilityNotification.Announcement("Stopped presenting").post()
    }

    /// *Present* and *Stop presenting*, wherever they are asked for: while
    /// anything is presented it ends, whichever notebook is in front.
    func toggle(_ notebook: NotebookID) { if isOn { stop() } else { begin(notebook) } }

    private func end() {
        guard let session else { return }
        self.session = nil
        layout = nil
        footLine = 0
        showsNotesWhileCaptured = false
        if let editor = editor(of: session.notebook) {
            editor.present(nil)
            editor.onAsideRestored = nil
        }
        stayAwake()
    }

    func choose(_ mode: PresentMode) {
        guard mode != options.mode else { return }
        options.mode = mode
        store.save(options)
        // Put away before the system can have them on its mirror.
        if mode == .everything, let session { editor(of: session.notebook)?.putAsideAway() }
        shutLocked()
        update()
    }

    func showNotes(_ isShown: Bool) {
        guard isShown != options.showsNotes else { return }
        options.showsNotes = isShown
        store.save(options)
    }

    /// From nothing again, after going through it once beforehand.
    func restartTime() { session?.began = .now }

    // MARK: Told

    /// Another notebook is in front, or none, its window came or went, or a lock
    /// did. Before anything of the new one is on the iPad, the other screen is
    /// black.
    func check() {
        guard let session else { return }
        guard mayPresent(session.notebook) else { return stop() }
        update()
    }

    /// The notebook closed.
    func closed(_ notebook: NotebookID) { if isPresenting(notebook) { stop() } }

    /// The notebook is closed and opened again by the app, to take in another
    /// iPad's changes: what it was doing goes on over that.
    func pause(_ notebook: NotebookID) -> Session? {
        guard let session, session.notebook == notebook else { return nil }
        end()
        update()
        return session
    }

    func resume(_ paused: Session?) {
        guard let paused, session == nil, editor(of: paused.notebook) != nil else { return }
        begin(paused.notebook)
        if isOn { session?.began = paused.began }
    }

    // MARK: What is shown

    var shows: OtherScreen {
        guard let session else { return .mirror }
        return OtherScreen.shows(
            options.mode, isInFront: holder?.activeTabID == session.notebook, isAppHere: holder.map { $0.phase != .background } ?? false, mayShow: mayPresent(session.notebook)
        )
    }

    /// The window that has what is presented. What it does in the others the
    /// audience doesn't see.
    var holder: Workspace? { session.flatMap { app?.window(holding: $0.notebook) } }

    /// While the other screen has everything the iPad has, no notebook with a
    /// lock is opened, and the ones that are open lock.
    var keepsLockedShut: Bool { isOn && options.mode == .everything }

    private func shutLocked() {
        guard keepsLockedShut, let app else { return }
        let locks = app.library.locks
        for tab in app.tabs where locks.isLocked(tab.id) && locks.isOpen(tab.id) { Task { await app.lockDesk.lockNow(tab.id) } }
    }

    private func editor(of notebook: NotebookID) -> EditorViewModel? { app?.editor(of: notebook) }

    private func update() {
        if let session, let editor = editor(of: session.notebook) {
            editor.present(AudienceSetup(showsWholePage: options.mode == .wholePage, isBlank: shows != .page))
        }
        placeWindows()
    }

    /// Asked again by an import that ends, which had it awake for itself.
    func stayAwake() { UIApplication.shared.isIdleTimerDisabled = isOn }

    // MARK: Screens

    /// The system has another screen for the app, or has taken it away.
    func screensChanged() {
        let has = PresentScene.isThere
        if has != hasScreen { hasScreen = has }
        placeWindows()
    }

    /// A window on every other screen while there is something for it, and none
    /// otherwise, which has the system mirror the iPad there again.
    private func placeWindows() {
        let scenes = isOn && options.mode != .everything ? PresentScene.scenes : []
        let wanted = Set(scenes.map(ObjectIdentifier.init))
        for (id, window) in windows where !wanted.contains(id) {
            window.takeDown()
            windows[id] = nil
        }
        guard let session, let editor = editor(of: session.notebook) else { return }
        for scene in scenes {
            let id = ObjectIdentifier(scene)
            if windows[id]?.editor === editor { continue }
            windows[id]?.takeDown()
            windows[id] = AudienceWindow(on: scene, of: editor)
        }
    }
}
