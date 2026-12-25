import SwiftUI
import TNCore
import TNLibrary
import TNModel
import UIKit

/// The scene of one of the app's own windows (`Docs/Contract.md`, *Windows*). It
/// holds the window's `Workspace` for as long as the scene lasts, tells it as the
/// scene comes and goes, and has it opened with what it was asked for: a notebook,
/// or what it had open before the app was last closed.
///
/// SwiftUI makes it, and puts it in the environment of what it draws there.
final class WindowScene: UIResponder, UIWindowSceneDelegate, ObservableObject {
    /// What asks for a window, with a notebook in it or none
    /// (`NSUserActivityTypes` in `project.yml`).
    static let activity = "com.tubernotes.window"
    private static let notebookKey = "notebook"

    static func activity(with notebook: NotebookID?) -> NSUserActivity {
        let made = NSUserActivity(activityType: activity)
        made.title = "Open in new window"
        if let notebook {
            made.userInfo = [notebookKey: notebook.raw.uuidString]
            made.requiredUserInfoKeys = [notebookKey]
        }
        // It is for this app, here and now.
        (made.isEligibleForHandoff, made.isEligibleForSearch, made.isEligibleForPrediction) = (false, false, false)
        return made
    }

    static func notebook(in activity: NSUserActivity) -> NotebookID? {
        guard activity.activityType == Self.activity else { return nil }
        return (activity.userInfo?[notebookKey] as? String).flatMap(UUID.init(uuidString:)).map(NotebookID.init(raw:))
    }

    private var made: Workspace?
    private var observers: [any NSObjectProtocol] = []

    /// Its window, which is drawn as soon as the scene is there or sooner. Nil
    /// where the library is a newer build's.
    var workspace: Workspace? {
        if made == nil { made = AppDesk.ofTheApp?.windowForScene() }
        return made
    }

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene, let workspace else { return }
        observe(scene)
        workspace.connect(to: scene, asking: options.userActivities.lazy.compactMap(Self.notebook).first)
    }

    /// Told by the scene itself, whichever way SwiftUI passes its delegate on.
    private func observe(_ scene: UIWindowScene) {
        func on(_ name: Notification.Name, _ act: @escaping @MainActor (WindowScene) -> Void) {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: scene, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { if let self { act(self) } }
            })
        }
        on(UIScene.didActivateNotification) { $0.made?.scenePhaseChanged(.active) }
        on(UIScene.willDeactivateNotification) { $0.made?.scenePhaseChanged(.inactive) }
        on(UIScene.willEnterForegroundNotification) { $0.made?.scenePhaseChanged(.inactive) }
        on(UIScene.didEnterBackgroundNotification) { $0.made?.scenePhaseChanged(.background) }
        on(UIScene.didDisconnectNotification) { $0.gone() }
    }

    private func gone() {
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers = []
        guard let made else { return }
        self.made = nil
        made.app.closed(made)
    }

    isolated deinit {
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
    }
}

/// What one scene draws: its window, or where a newer build wrote the library,
/// why there is none.
struct WindowRoot: View {
    @EnvironmentObject private var scene: WindowScene

    var body: some View {
        if let workspace = scene.workspace {
            RootView()
                .environment(workspace)
                #if DEBUG
                .transformEnvironment(\._accessibilityReduceMotion) { if LaunchScene.current.reducesMotion { $0 = true } }
                #endif
        } else {
            NewerLibraryView()
        }
    }
}

extension UIScene.ActivationState {
    var phase: ScenePhase {
        switch self {
        case .foregroundActive: .active
        case .foregroundInactive: .inactive
        default: .background
        }
    }
}

// MARK: The scene the person is in

extension UIApplication {
    /// The scene whose window has the keyboard, found the one public way: an action
    /// sent to no one goes to the first responder and up the chain from there, and
    /// a window's scene is on it.
    var sceneWithKeyboard: UIWindowScene? {
        SceneProbe.found = nil
        defer { SceneProbe.found = nil }
        sendAction(#selector(UIWindowScene.tnProbeScene(_:)), to: nil, from: nil, for: nil)
        return SceneProbe.found.flatMap { $0.delegate is PresentScene ? nil : $0 }
    }

    /// That one, or one that is on the screen.
    var sceneInFront: UIWindowScene? {
        let all = ownScenes
        return sceneWithKeyboard ?? all.first { $0.activationState == .foregroundActive } ?? all.first { $0.activationState == .foregroundInactive } ?? all.first
    }
}

extension UIWindowScene {
    @objc fileprivate func tnProbeScene(_ sender: Any?) { SceneProbe.found = self }
}

/// Where the probe's answer lands, for the length of one `sendAction`.
@MainActor private enum SceneProbe { static weak var found: UIWindowScene? }
