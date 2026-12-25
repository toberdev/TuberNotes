import SwiftUI
import TNCore
import TNModel
import UIKit

/// Lies over a window that a locked notebook is open in from the moment that
/// window is left, so the app switcher shows a lock and no page. It is a window
/// of its own, over every sheet and menu, and there in one frame: the system
/// takes its picture as the app goes.
@MainActor
final class SwitcherShield {
    private var shields: [ObjectIdentifier: UIWindow] = [:]
    private var observers: [any NSObjectProtocol] = []
    /// Whether what is on a scene must not be in its picture.
    private let hides: (UIScene) -> Bool
    /// The system's own question takes the app from the front as well, and the
    /// page is no secret from who is being asked.
    private let isAsking: () -> Bool
    private let theme: () -> Theme

    init(hides: @escaping (UIScene) -> Bool, isAsking: @escaping () -> Bool, theme: @escaping () -> Theme) {
        self.hides = hides
        self.isAsking = isAsking
        self.theme = theme
        observe(UIScene.willDeactivateNotification) { [weak self] in
            guard let self, !self.isAsking() else { return }
            raise(over: $0)
        }
        observe(UIScene.didEnterBackgroundNotification) { [weak self] in self?.raise(over: $0) }
        observe(UIScene.didActivateNotification) { [weak self] in self?.lower(from: $0) }
        observe(UIScene.didDisconnectNotification) { [weak self] in self?.shields[ObjectIdentifier($0)] = nil }
    }

    isolated deinit {
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
    }

    private func observe(_ name: Notification.Name, _ act: @escaping @MainActor (UIScene) -> Void) {
        observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { note in
            // Told on the main queue, as it was asked to be.
            let scene = note.object as? UIScene
            MainActor.assumeIsolated { if let scene { act(scene) } }
        })
    }

    func isUp(over scene: UIScene) -> Bool { shields[ObjectIdentifier(scene)] != nil }

    func raise(over scene: UIScene) {
        guard hides(scene), let scene = scene as? UIWindowScene, !isUp(over: scene) else { return }
        let window = UIWindow(windowScene: scene)
        window.windowLevel = .alert + 2
        window.rootViewController = UIHostingController(rootView: ShieldFace().environment(\.macaron, theme()))
        window.isUserInteractionEnabled = false
        window.isHidden = false
        window.layoutIfNeeded()
        shields[ObjectIdentifier(scene)] = window
    }

    /// Goes once whatever locked meanwhile has its cover, so the page is not
    /// on the screen between the two.
    func lower(from scene: UIScene) {
        guard let window = shields.removeValue(forKey: ObjectIdentifier(scene)) else { return }
        // macaron: one-off a window is UIKit's, and fades as everything of the app's that goes does
        UIView.animate(withDuration: Motion.fadeOut, delay: 0.05, options: [.curveEaseOut, .beginFromCurrentState]) {
            window.alpha = 0
        } completion: { _ in
            window.isHidden = true
        }
    }
}

/// The cover of a notebook that locked with a sheet up over it: the same one
/// that lies over a page, in a window over the sheet, so nothing half made in
/// it is lost. It has the keyboard and VoiceOver, and what is under it has
/// neither.
@MainActor
final class LockVeil {
    private weak var workspace: Workspace?
    private var window: UIWindow?
    private weak var under: UIWindow?
    private(set) var notebook: NotebookID?

    init(workspace: Workspace) { self.workspace = workspace }

    var isUp: Bool { window != nil }

    func raise(over notebook: NotebookID, named name: String) {
        guard window == nil, let workspace, let scene = workspace.scene else { return }
        let under = scene.keyWindow
        under?.endEditing(true)
        let made = UIWindow(windowScene: scene)
        made.windowLevel = .alert + 1
        made.rootViewController = UIHostingController(rootView: VeilFace(notebook: notebook, name: name).environment(workspace))
        made.makeKeyAndVisible()
        under?.accessibilityElementsHidden = true
        window = made
        self.notebook = notebook
        self.under = under
    }

    func lower() {
        guard let window else { return }
        self.window = nil
        notebook = nil
        under?.accessibilityElementsHidden = false
        under?.makeKey()
        window.isUserInteractionEnabled = false
        // macaron: one-off a window is UIKit's, and fades as everything of the app's that goes does
        UIView.animate(withDuration: Motion.fadeOut, delay: 0, options: [.curveEaseOut, .beginFromCurrentState]) {
            window.alpha = 0
        } completion: { _ in
            window.isHidden = true
        }
    }
}

private struct VeilFace: View {
    let notebook: NotebookID
    let name: String

    @Environment(Workspace.self) private var workspace

    var body: some View {
        GeometryReader { proxy in
            LockScreen(notebook: notebook, name: name, safeArea: proxy.safeAreaInsets, safeTop: proxy.safeAreaInsets.top, isOut: true) {
                workspace.leaveVeiled()
            }
            .ignoresSafeArea()
        }
        .environment(\.macaron, workspace.theme)
    }
}

private struct ShieldFace: View {
    @Environment(\.macaron) private var theme

    var body: some View {
        theme.ground.color
            .overlay { LockedCover().frame(width: 176, height: 176).clipShape(RoundedRectangle(cornerRadius: MacaronRadius.sheet, style: .continuous)) }
            .ignoresSafeArea()
            .accessibilityHidden(true)
    }
}
