import AuthenticationServices
import TNCore
import UIKit

/// A cloud service's sign-in page, in the system's browser session. It may
/// use Safari's sign-in, which the system asks about first, so someone
/// signed in to Google there does not type a password again. The page comes
/// back on a scheme only this app is given.
@MainActor
final class CloudSignInPage: NSObject, ASWebAuthenticationPresentationContextProviding {
    private var session: ASWebAuthenticationSession?

    /// Where the page came back to, or `nil` when it was closed.
    func open(_ page: URL, scheme: String) async -> URL? {
        await withCheckedContinuation { continuation in
            let session = ASWebAuthenticationSession(url: page, callback: .customScheme(scheme)) { url, _ in
                continuation.resume(returning: url)
            }
            session.presentationContextProvider = self
            self.session = session
            // A session that does not start calls its handler with why.
            session.start()
        }
    }

    nonisolated func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        MainActor.assumeIsolated {
            guard let scene = UIApplication.shared.sceneInFront else { TNPrecondition.fail("a sign-in page was shown with no window scene") }
            return scene.keyWindow ?? scene.windows.first ?? UIWindow(windowScene: scene)
        }
    }
}
