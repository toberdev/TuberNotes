import CryptoKit
import Foundation

/// How a service signs a person in: OAuth 2 with PKCE, in the system's own
/// browser, with no secret in the app. TuberNotes never sees the password.
package struct CloudSignIn: Sendable, Equatable {
    package let authorize: URL
    package let token: URL
    let revoke: Revoke
    package let clientID: String
    package let redirect: String
    let scope: String?
    let extra: [String: String]

    enum Revoke: Equatable { case google, dropbox, none }

    /// The scheme the browser hands back to the app on.
    package var callbackScheme: String { String(redirect.prefix { $0 != ":" }) }

    /// Files the app made and no others.
    package static func googleDrive(clientID: String) -> CloudSignIn {
        // The client ID back to front is the scheme Google sends an iOS app.
        let reversed = clientID.split(separator: ".").reversed().joined(separator: ".")
        return CloudSignIn(
            authorize: URL(string: "https://accounts.google.com/o/oauth2/v2/auth")!,
            token: URL(string: "https://oauth2.googleapis.com/token")!, revoke: .google,
            clientID: clientID, redirect: "\(reversed):/oauth2redirect",
            scope: "https://www.googleapis.com/auth/drive.file", extra: [:]
        )
    }

    /// An app registered for its own folder reaches nothing else.
    package static func dropbox(appKey: String) -> CloudSignIn {
        CloudSignIn(
            authorize: URL(string: "https://www.dropbox.com/oauth2/authorize")!,
            token: URL(string: "https://api.dropboxapi.com/oauth2/token")!, revoke: .dropbox,
            clientID: appKey, redirect: "db-\(appKey)://2/token", scope: nil, extra: ["token_access_type": "offline"]
        )
    }

    /// Personal accounts, and the app's own folder there.
    package static func oneDrive(clientID: String, redirect: String) -> CloudSignIn {
        CloudSignIn(
            authorize: URL(string: "https://login.microsoftonline.com/consumers/oauth2/v2.0/authorize")!,
            token: URL(string: "https://login.microsoftonline.com/consumers/oauth2/v2.0/token")!, revoke: .none,
            clientID: clientID, redirect: redirect, scope: "Files.ReadWrite.AppFolder offline_access", extra: [:]
        )
    }

    /// One trip to the sign-in page and back.
    package struct Attempt: Sendable {
        let signIn: CloudSignIn
        let verifier: String
        let state: String
        package let page: URL
    }

    package func attempt() -> Attempt {
        let verifier = Self.random(), state = Self.random()
        let challenge = Self.base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
        var fields = [
            ("client_id", clientID), ("redirect_uri", redirect), ("response_type", "code"),
            ("code_challenge", challenge), ("code_challenge_method", "S256"), ("state", state),
        ]
        if let scope { fields.append(("scope", scope)) }
        fields += extra.sorted { $0.key < $1.key }.map { ($0.key, $0.value) }
        let query = fields.map { "\($0.0)=\(CloudRequest.encode($0.1))" }.joined(separator: "&")
        return Attempt(signIn: self, verifier: verifier, state: state, page: URL(string: "\(authorize.absoluteString)?\(query)")!)
    }

    private static func random() -> String {
        base64URL(SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) })
    }

    private static func base64URL(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
}

/// A signed-in account: its refresh token in the keychain, and the hour-long
/// one that buys in memory.
package actor CloudAccount {
    private let signIn: CloudSignIn
    private let secrets: any CloudSecrets
    private let name: String
    private let transport: any CloudTransport
    private var access: (token: String, until: Date)?
    private var refreshing: Task<String, any Error>?

    package init(_ signIn: CloudSignIn, secrets: any CloudSecrets, service: String, transport: any CloudTransport) {
        self.signIn = signIn
        self.secrets = secrets
        name = "\(service).refresh"
        self.transport = transport
    }

    package nonisolated var isSignedIn: Bool { secrets.secret(named: name) != nil }

    /// The page came back: its one-time code becomes the sign-in.
    package func finish(_ attempt: CloudSignIn.Attempt, _ callback: URL) async throws {
        let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
        // Another app's idea of a sign-in, or an old page of this one's.
        guard value("state") == attempt.state else { throw CloudFault.refused("the sign-in came back with another's state") }
        guard let code = value("code") else { throw CloudFault.signedOut }
        let answer = try await exchange([
            ("grant_type", "authorization_code"), ("code", code), ("redirect_uri", signIn.redirect),
            ("client_id", signIn.clientID), ("code_verifier", attempt.verifier),
        ])
        guard let refresh = answer.refresh else { throw CloudFault.refused("a sign-in with nothing to renew it by") }
        do { try secrets.save(Data(refresh.utf8), named: name) } catch { throw CloudFault.keychain }
        access = (answer.access, answer.until)
    }

    /// Sends `request` signed in, and once more with a fresh token if the
    /// service has gone off the old one.
    func send(_ request: CloudRequest) async throws -> CloudResponse {
        var signed = request
        signed.headers["Authorization"] = "Bearer \(try await token())"
        let response = try await transport.sendPatiently(signed)
        guard response.status == 401 else { return response }
        access = nil
        signed.headers["Authorization"] = "Bearer \(try await token())"
        let again = try await transport.sendPatiently(signed)
        if again.status == 401 { throw CloudFault.signedOut }
        return again
    }

    /// A request that carries its own leave, as an upload address does.
    func sendUnsigned(_ request: CloudRequest) async throws -> CloudResponse { try await transport.sendPatiently(request) }

    /// Forgets the sign-in here, and asks the service to.
    package func signOut() async {
        let refresh = secrets.secret(named: name).map { String(decoding: $0, as: UTF8.self) }
        switch signIn.revoke {
        case .google:
            if let refresh { _ = try? await transport.send(.form(URL(string: "https://oauth2.googleapis.com/revoke")!, [("token", refresh)])) }
        case .dropbox:
            if let token = try? await token() {
                _ = try? await transport.send(CloudRequest("POST", URL(string: "https://api.dropboxapi.com/2/auth/token/revoke")!, headers: ["Authorization": "Bearer \(token)"]))
            }
        case .none: break
        }
        secrets.remove(named: name)
        access = nil
    }

    private func token() async throws -> String {
        if let access, access.until > Date() { return access.token }
        // Uploads run side by side; one of them asks for all.
        if let refreshing { return try await refreshing.value }
        let task = Task { try await refresh() }
        refreshing = task
        defer { refreshing = nil }
        return try await task.value
    }

    private func refresh() async throws -> String {
        guard let held = secrets.secret(named: name) else { throw CloudFault.signedOut }
        let answer = try await exchange([
            ("grant_type", "refresh_token"), ("refresh_token", String(decoding: held, as: UTF8.self)), ("client_id", signIn.clientID),
        ])
        // Microsoft hands out a new one each time and retires the old.
        if let next = answer.refresh { try? secrets.save(Data(next.utf8), named: name) }
        access = (answer.access, answer.until)
        return answer.access
    }

    private func exchange(_ fields: [(String, String)]) async throws -> (access: String, refresh: String?, until: Date) {
        let response = try await transport.sendPatiently(.form(signIn.token, fields))
        // 400 is "this grant is no good": withdrawn, expired, or used twice.
        if response.status == 400 || response.status == 401 { throw CloudFault.signedOut }
        guard response.isGood else { throw response.refusal }
        let json = try response.json()
        guard let access = json["access_token"] as? String else { throw CloudFault.refused("no token in the reply") }
        let lasts = (json["expires_in"] as? NSNumber)?.doubleValue ?? 3600
        return (access, json["refresh_token"] as? String, Date().addingTimeInterval(max(lasts - 60, 30)))
    }
}
