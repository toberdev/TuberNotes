import CryptoKit
import Foundation

/// OpenAI's sign-in, as "Sign in with ChatGPT" documents it for open-source
/// and locally hosted apps that use a person's ChatGPT plan ("Overview",
/// "Registration and sign-in", "Accounts and sessions", "Token reference"
/// and "Errors and recovery", read 2026-12-18), and its discovery document
/// at `/.well-known/openid-configuration`, read the same day.
///
/// The app registers a client of its own the first time, with no secret,
/// and signs in with that client after that. It never borrows another
/// app's client ID (`Docs/Contract.md`, *The assistant*).
package enum ChatGPTAuthority {
    package static let issuer = "https://auth.openai.com"
    package static let authorize = URL(string: "https://auth.openai.com/api/accounts/authorize")!
    package static let token = URL(string: "https://auth.openai.com/api/accounts/oauth/token")!
    package static let keys = URL(string: "https://auth.openai.com/.well-known/jwks.json")!
    package static let revoke = URL(string: "https://auth.openai.com/api/accounts/oauth/revoke")!
    /// The API the tokens are for.
    package static let resource = "https://api.openai.com/v1"
    /// Where a person reviews and limits what apps spend of their plan.
    package static let usage = URL(string: "https://chatgpt.com/settings/usage")!

    /// The first registration's entry point. Never a client ID to keep or
    /// to exchange a code with.
    package static let registration = "dynamic_agent_client"
    /// What the registration is called, the same on every iPad.
    package static let appName = "TuberNotes"
    /// Identity, then the plan: a refresh token, calls to the API, and the
    /// plan's direct use.
    package static let scopes = "openid profile email offline_access resource.invoke chatgpt.tokens.use.direct"
    /// The scope without which a sign-in does not spend the plan.
    package static let planScope = "chatgpt.tokens.use.direct"
}

/// One try at signing in: its own state, nonce and PKCE verifier, never
/// used again, and the exact redirect it listens on.
package struct SignInAttempt: Sendable, Equatable {
    package let state: String
    package let nonce: String
    package let verifier: String
    package let redirect: URL
    /// The issued client ID this attempt signs in with again, or nil for a
    /// first registration.
    package let clientID: String?
    package let hostID: String
    /// The account a sign-in again must come back as, when one was kept.
    package let subject: String?
    let idTokenHint: String?
    let loginHint: String?
    /// Asks for consent again: the person chose to allow plan usage after
    /// declining it.
    let reconsent: Bool

    package init(
        redirect: URL, clientID: String?, hostID: String, subject: String? = nil,
        idTokenHint: String? = nil, loginHint: String? = nil, reconsent: Bool = false
    ) {
        state = Self.random()
        nonce = Self.random()
        verifier = Self.random()
        self.redirect = redirect
        self.clientID = clientID
        self.hostID = hostID
        self.subject = subject
        self.idTokenHint = idTokenHint
        self.loginHint = loginHint
        self.reconsent = reconsent
    }

    /// 32 bytes from the system's secure generator, base64url without
    /// padding: 43 characters, as long as PKCE's shortest verifier.
    static func random() -> String {
        var generator = SystemRandomNumberGenerator()
        let bytes = (0..<32).map { _ in UInt8.random(in: .min ... .max, using: &generator) }
        return Base64URL.encode(Data(bytes))
    }

    /// The S256 challenge: the verifier's SHA-256, base64url, unpadded.
    package var challenge: String { Self.challenge(for: verifier) }

    package static func challenge(for verifier: String) -> String {
        Base64URL.encode(Data(SHA256.hash(data: Data(verifier.utf8))))
    }

    /// The page the person signs in on. The app's name goes only with a
    /// first registration; a sign-in again names its issued client and the
    /// account it was, as hints. An ID token here goes to OpenAI alone, so
    /// this URL is never logged.
    package var url: URL {
        var fields: [(String, String)] = [("client_id", clientID ?? ChatGPTAuthority.registration)]
        if clientID == nil { fields.append(("agent_name_hint", ChatGPTAuthority.appName)) }
        fields.append(("ext_agent_host_id", hostID))
        if let idTokenHint { fields.append(("id_token_hint", idTokenHint)) }
        if let loginHint { fields.append(("login_hint", loginHint)) }
        fields += [
            ("response_type", "code"),
            ("redirect_uri", redirect.absoluteString),
            ("scope", ChatGPTAuthority.scopes),
            ("resource", ChatGPTAuthority.resource),
            ("state", state),
            ("nonce", nonce),
            ("code_challenge_method", "S256"),
            ("code_challenge", challenge),
        ]
        if reconsent { fields.append(("prompt", "consent")) }
        let query = fields.map { "\(FormEncoding.encode($0.0))=\(FormEncoding.encode($0.1))" }.joined(separator: "&")
        return URL(string: ChatGPTAuthority.authorize.absoluteString + "?" + query)!
    }
}

/// What the sign-in page sent back to the loopback redirect. Input, so
/// nothing in it is trusted until its state is the attempt's.
package struct SignInCallback: Sendable, Equatable {
    package let code: String?
    package let state: String?
    package let clientID: String?
    package let scope: String?
    package let error: String?

    package init(_ url: URL) {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? {
            items.first { $0.name == name }?.value.flatMap { $0.isEmpty ? nil : $0 }
        }
        code = value("code")
        state = value("state")
        clientID = value("client_id")
        scope = value("scope")
        error = value("error")
    }
}

/// The token endpoint's reply to a code or a refresh.
struct TokenReply: Decodable {
    let access_token: String
    let refresh_token: String?
    let id_token: String?
    let token_type: String?
    let expires_in: Double?
    let scope: String?
}

/// The token endpoint's refusal, by its code.
struct OAuthError: Decodable {
    let error: String
}

/// Why a sign-in, a renewal or a sign-out did not go as asked. Each is a
/// line in Settings.
package enum SignInProblem: Error, Sendable, Equatable {
    /// The person declined on ChatGPT's page.
    case declined
    /// The page returned with another attempt's state: refused unread.
    case stateMismatch
    /// A sign-in again came back naming another client ID.
    case clientChanged
    /// A first registration came back without its issued client ID.
    case registrationIncomplete
    /// The sign-in came back as another account than the one kept.
    case differentAccount
    /// The ID token failed a check, which one said.
    case tokenRejected(String)
    /// ChatGPT refused the sign-in, by its code.
    case refused(String)
    /// The renewable session is over: revoked, expired or reused. Signing
    /// in again with the kept client ID starts a new one.
    case sessionEnded
    /// OpenAI no longer knows the kept client ID; the next sign-in
    /// registers anew.
    case registrationGone
    /// Signed out here, but OpenAI did not confirm it ended the session.
    case revocationUnconfirmed
    case offline
    case busy
    /// The listener, the keychain, or a reply that did not read.
    case broken(String)
}

/// Base64url without padding, as JWTs and PKCE write it.
package enum Base64URL {
    package static func encode(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    package static func decode(_ text: some StringProtocol) -> Data? {
        var base64 = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        guard !base64.contains("=") else { return nil }
        base64 += String(repeating: "=", count: (4 - base64.count % 4) % 4)
        return Data(base64Encoded: base64)
    }
}
