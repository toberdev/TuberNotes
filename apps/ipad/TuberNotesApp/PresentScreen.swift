import SwiftUI
import TNEditor
import UIKit

/// Another screen, by a cable or over AirPlay, that the system gives the app to
/// show on (`Docs/Contract.md`, *The other screen has the page and nothing
/// else*): nobody can touch it, and it has none of the app's own windows
/// (`WindowScene`).
///
/// From iPadOS 27 the app asks for one while it presents (`OtherScreenAsk`).
/// Before that the system hands one over whenever there is one, and goes on
/// mirroring the iPad until a window is on it.
final class PresentScene: UIResponder, UIWindowSceneDelegate {
    static weak var desk: PresentDesk?
    private(set) static var scenes: [UIWindowScene] = []
    /// The system has said that it has one, before the app has been given it.
    static var isOffered = false { didSet { if isOffered != oldValue { desk?.screensChanged() } } }
    static var isThere: Bool { isOffered || !scenes.isEmpty }

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene else { return }
        Self.scenes.append(scene)
        Self.desk?.screensChanged()
    }

    func sceneDidDisconnect(_ scene: UIScene) {
        Self.scenes.removeAll { $0 === scene }
        Self.desk?.screensChanged()
    }
}

extension UIApplication {
    /// The scenes of the app's own windows, and never another screen's.
    var ownScenes: [UIWindowScene] { connectedScenes.compactMap { $0 as? UIWindowScene }.filter { !($0.delegate is PresentScene) } }
}

/// The page, over all of one of those screens.
@MainActor
final class AudienceWindow {
    let editor: EditorViewModel
    private let window: UIWindow

    /// What a room can see move, which is less than a hand does.
    private static let frames: Float = 60

    init(on scene: UIWindowScene, of editor: EditorViewModel) {
        self.editor = editor
        window = UIWindow(windowScene: scene)
        window.isUserInteractionEnabled = false
        window.rootViewController = AudienceController(page: editor.audienceView(frames: Self.frames))
        window.isHidden = false
    }

    func takeDown() {
        window.isHidden = true
        window.rootViewController = nil
        window.windowScene = nil
    }
}

private final class AudienceController: UIViewController {
    private let page: UIView

    init(page: UIView) {
        self.page = page
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("AudienceController is created in code only") }

    override func loadView() { view = page }
}

/// Asks the system for the other screen, from iPadOS 27, for as long as it is
/// in the window: on while the app has something of its own for it, and off
/// while the iPad is mirrored there.
struct OtherScreenAsk: UIViewControllerRepresentable {
    let isOn: Bool

    func makeUIViewController(context: Context) -> OtherScreenAsker { OtherScreenAsker() }
    func updateUIViewController(_ asker: OtherScreenAsker, context: Context) { asker.show(isOn) }
    static func dismantleUIViewController(_ asker: OtherScreenAsker, coordinator: Void) { asker.giveUp() }
}

final class OtherScreenAsker: UIViewController {
    /// The registration, where there are such.
    private var asked: AnyObject?

    override func loadView() {
        view = UIView()
        view.isUserInteractionEnabled = false
        view.isAccessibilityElement = false
    }

    // Not in the SDK of an Xcode before 27.
    #if compiler(>=6.4)
    func show(_ isOn: Bool) {
        guard #available(iOS 27, *) else { return }
        let registration: UISceneAccessoryRegistration
        if let asked = asked as? UISceneAccessoryRegistration {
            registration = asked
        } else {
            let configuration = UISceneConfiguration()
            configuration.delegateClass = PresentScene.self
            registration = registerSceneAccessory(.externalNonInteractive(sceneConfiguration: configuration))
            asked = registration
        }
        if registration.isEnabled != isOn { registration.isEnabled = isOn }
        setNeedsUpdateProperties()
    }

    /// Run again whenever the system says otherwise about a screen.
    override func updateProperties() {
        super.updateProperties()
        guard #available(iOS 27, *), let asked = asked as? UISceneAccessoryRegistration else { return }
        say(asked.isAvailable)
    }

    func giveUp() {
        guard #available(iOS 27, *), let asked = asked as? UISceneAccessoryRegistration else { return }
        self.asked = nil
        unregisterSceneAccessory(asked)
        say(false)
    }
    #else
    func show(_ isOn: Bool) {}
    func giveUp() {}
    #endif

    /// Both come in the middle of the app's own drawing, which the desk is
    /// read in.
    private func say(_ isOffered: Bool) { Task { PresentScene.isOffered = isOffered } }
}
