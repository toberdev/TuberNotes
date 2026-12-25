import AuthenticationServices
import TNAssistant
import TNCore
import UIKit

/// ChatGPT's sign-in page, in the system's browser session: the app stays
/// in front, so the loopback listener keeps running while the person signs
/// in, which the Safari app would not allow (OpenAI, "In your iOS or
/// Android app", read 2026-12-18).
///
/// The session is private, so it shares no cookies with Safari and keeps
/// none. Its callback scheme is never sent: the page returns to the
/// listener on 127.0.0.1, and the app takes the page away itself. So the
/// session ends on its own only when the person closes it.
@MainActor
final class WebSignInPage: NSObject, SignInPage, ASWebAuthenticationPresentationContextProviding {
    /// A scheme nothing redirects to, which the session needs to be made.
    private static let unusedScheme = "tubernotes-signin"

    private var session: ASWebAuthenticationSession?

    func show(_ url: URL, closed: @escaping @MainActor () -> Void) {
        let session = ASWebAuthenticationSession(url: url, callback: .customScheme(Self.unusedScheme)) { _, _ in
            Task { @MainActor in closed() }
        }
        session.prefersEphemeralWebBrowserSession = true
        session.presentationContextProvider = self
        self.session = session
        if !session.start() { closed() }
    }

    func dismiss() {
        session?.cancel()
        session = nil
    }

    nonisolated func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        MainActor.assumeIsolated {
            guard let scene = UIApplication.shared.sceneInFront else { TNPrecondition.fail("a sign-in page was shown with no window scene") }
            return scene.keyWindow ?? scene.windows.first ?? UIWindow(windowScene: scene)
        }
    }
}
