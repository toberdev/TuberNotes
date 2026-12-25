import Foundation
import Observation

/// Where the sign-in page is shown: the app's, in a browser session that
/// keeps the app in front so the listener keeps running. Closing the page
/// before it returns calls `closed`.
@MainActor package protocol SignInPage: AnyObject {
    func show(_ url: URL, closed: @escaping @MainActor () -> Void)
    /// Takes the page away once it has returned.
    func dismiss()
}

/// Where the page returns to: listening before the page opens, on the one
/// redirect the attempt names.
package protocol SignInListener: Sendable {
    var redirect: URL { get }
    /// The URL the page returned to. Throws `CancellationError` once closed.
    func callback() async throws -> URL
    func close()
}

/// The person's ChatGPT sign-in, and the only holder of its tokens
/// (`Docs/Contract.md`, *Custody* and *The assistant*).
///
/// This install is one host, with a host ID chosen before its first sign-in
/// and kept. Each registration, one per issued client ID, is one record in
/// the keychain, written whole, so a refresh's rotated tokens replace the
/// old ones together. Signing out ends the session at OpenAI first and
/// keeps the registration, so the next sign-in reuses its client ID.
@MainActor @Observable
package final class ChatGPTPlan {
    package struct Account: Sendable, Equatable {
        package let email: String?
        package let name: String?
        /// Whether the granted scopes let it spend the plan.
        package let planUsage: Bool
    }

    package enum Status: Sendable, Equatable {
        case signedOut
        case signingIn
        case signedIn(Account)
        case signingOut
    }

    /// How the next sign-in signs in.
    package enum Choice: Sendable, Equatable {
        /// With the kept registration when there is one, or a new one.
        case continuing
        /// A new registration, for another account or workspace.
        case anotherAccount
        /// The kept registration again, asking once more for plan usage.
        case allowingPlanUsage
    }

    package private(set) var status: Status = .signedOut
    /// What went wrong last, until the next sign-in or `dismissProblem`.
    package private(set) var problem: SignInProblem?
    /// Whether a registration is kept, signed in or not.
    package var isRegistered: Bool { active != nil }
    /// Plan usage was just granted to a registration that never had it:
    /// Settings says once that answers now spend the plan.
    package private(set) var welcomePending = false

    package var usesPlan: Bool {
        if case .signedIn(let account) = status { account.planUsage } else { false }
    }

    @ObservationIgnored private let store: any SecretStore
    @ObservationIgnored private let transport: any HTTPTransport
    @ObservationIgnored private let listen: @Sendable () async throws -> any SignInListener
    @ObservationIgnored private let now: @Sendable () -> Date
    @ObservationIgnored private let pause: @Sendable (Duration) async -> Void
    @ObservationIgnored private var host: Host?
    @ObservationIgnored private var active: Registration?
    @ObservationIgnored private var signingKeys: SigningKeys?
    @ObservationIgnored private var renewing: Task<String, any Error>?

    package init(
        store: any SecretStore,
        transport: any HTTPTransport,
        listen: @escaping @Sendable () async throws -> any SignInListener = { try await LoopbackCallback.open() },
        now: @escaping @Sendable () -> Date = { Date() },
        pause: @escaping @Sendable (Duration) async -> Void = { try? await Task.sleep(for: $0) }
    ) {
        self.store = store
        self.transport = transport
        self.listen = listen
        self.now = now
        self.pause = pause
        host = Self.read(Host.self, store.secret(named: Host.name))
        active = host?.active.flatMap { Self.read(Registration.self, store.secret(named: Registration.name($0))) }
        if let active, active.refreshToken != nil { status = .signedIn(active.account) }
    }

    package func dismissProblem() { problem = nil }

    package func dismissWelcome() {
        guard welcomePending, var host, let active else { return }
        welcomePending = false
        host.welcomed.insert(active.clientID)
        try? save(host)
        self.host = host
    }

    // MARK: Signing in

    /// Signs in on `page`. A sign-in that fails, or that the person closes,
    /// leaves what was kept as it was: a new attempt becomes the active
    /// account only once its identity has been checked.
    package func signIn(on page: any SignInPage, _ choice: Choice = .continuing) async {
        switch status {
        case .signingIn, .signingOut: return
        case .signedIn where choice != .allowingPlanUsage: return
        case .signedOut where choice == .allowingPlanUsage: return
        case .signedIn, .signedOut: break
        }
        let before = status
        status = .signingIn
        problem = nil
        do {
            let host = try keptHost()
            var kept = choice == .anotherAccount ? nil : active
            var restarted = false
            while true {
                let listener: any SignInListener
                do {
                    listener = try await listen()
                } catch {
                    throw SignInProblem.broken("the sign-in couldn't listen for ChatGPT's reply")
                }
                defer { listener.close() }
                let attempt = SignInAttempt(
                    redirect: listener.redirect, clientID: kept?.clientID, hostID: host.id, subject: kept?.subject,
                    idTokenHint: kept?.idToken, loginHint: kept?.email, reconsent: choice == .allowingPlanUsage
                )
                page.show(attempt.url) { listener.close() }
                let returned: URL
                do {
                    returned = try await listener.callback()
                } catch {
                    // Closed by the person: nothing changes.
                    page.dismiss()
                    status = before
                    return
                }
                page.dismiss()
                do {
                    let registration = try await complete(attempt, returnedTo: returned)
                    try keep(registration)
                    return
                } catch Refusal.codeRefused(let clientID) where !restarted {
                    // The code was refused: it is discarded, and a fresh
                    // attempt signs in with the client ID this one was issued.
                    restarted = true
                    kept = kept ?? Registration(clientID: clientID)
                }
            }
        } catch let problem as SignInProblem {
            self.problem = problem
            status = before
        } catch Refusal.codeRefused {
            problem = .refused("invalid_grant")
            status = before
        } catch {
            problem = .broken("the sign-in stopped")
            status = before
        }
    }

    /// The returned page's result, checked, exchanged and verified: the
    /// registration to keep. Nothing is kept here.
    func complete(_ attempt: SignInAttempt, returnedTo url: URL) async throws -> Registration {
        let callback = SignInCallback(url)
        guard callback.state == attempt.state else { throw SignInProblem.stateMismatch }
        if let error = callback.error {
            throw error == "access_denied" ? SignInProblem.declined : SignInProblem.refused(error)
        }
        let clientID: String
        if let kept = attempt.clientID {
            if let named = callback.clientID, named != kept { throw SignInProblem.clientChanged }
            clientID = kept
        } else {
            guard let issued = callback.clientID, issued != ChatGPTAuthority.registration else {
                throw SignInProblem.registrationIncomplete
            }
            clientID = issued
        }
        guard let code = callback.code else { throw SignInProblem.broken("ChatGPT returned no code") }
        let reply = try await exchange(.form(ChatGPTAuthority.token, [
            "grant_type": "authorization_code",
            "client_id": clientID,
            "code": code,
            "code_verifier": attempt.verifier,
            "redirect_uri": attempt.redirect.absoluteString,
            "resource": ChatGPTAuthority.resource,
        ]), codeFor: clientID)
        guard let idToken = reply.id_token else { throw SignInProblem.tokenRejected("ChatGPT sent no ID token") }
        let claims = try await verify(idToken, for: clientID, nonce: attempt.nonce)
        if let subject = attempt.subject, claims.subject != subject { throw SignInProblem.differentAccount }
        let savedAt = now()
        return Registration(
            clientID: clientID, subject: claims.subject, email: claims.email, name: claims.name,
            idToken: idToken, accessToken: reply.access_token, refreshToken: reply.refresh_token,
            expiresAt: reply.expires_in.map { savedAt.addingTimeInterval($0) },
            scopes: Self.scopes(reply.scope ?? callback.scope), savedAt: savedAt
        )
    }

    private func keep(_ registration: Registration) throws {
        guard var host else { throw SignInProblem.broken("this iPad's host ID was lost") }
        try save(registration)
        host.active = registration.clientID
        try save(host)
        self.host = host
        active = registration
        status = .signedIn(registration.account)
        welcomePending = registration.account.planUsage && !host.welcomed.contains(registration.clientID)
    }

    /// The token endpoint's reply, or the problem it is. A refused code is
    /// told apart, since it restarts the sign-in.
    private func exchange(_ request: HTTPRequest, codeFor clientID: String) async throws -> TokenReply {
        let response: HTTPResponse
        do {
            response = try await transport.send(request)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw SignInProblem.offline
        }
        let body = Data(await response.text().utf8)
        switch response.status {
        case 200:
            guard let reply = try? JSONDecoder().decode(TokenReply.self, from: body) else {
                throw SignInProblem.broken("ChatGPT's tokens did not read")
            }
            guard reply.token_type.map({ $0.caseInsensitiveCompare("bearer") == .orderedSame }) ?? true else {
                throw SignInProblem.broken("ChatGPT's token isn't a bearer token")
            }
            return reply
        case 500...599:
            throw SignInProblem.busy
        default:
            let code = (try? JSONDecoder().decode(OAuthError.self, from: body))?.error ?? "status \(response.status)"
            if code == "invalid_grant" { throw Refusal.codeRefused(clientID: clientID) }
            throw SignInProblem.refused(code)
        }
    }

    /// The ID token's claims, checked against OpenAI's keys, which are read
    /// once and again when the token names one not yet read.
    private func verify(_ token: String, for clientID: String, nonce: String) async throws -> IDTokenClaims {
        let kid = try IDToken.keyID(of: token)
        if signingKeys?.key(kid) == nil {
            let response: HTTPResponse
            do {
                response = try await transport.send(HTTPRequest(.get, url: ChatGPTAuthority.keys, headers: ["accept": "application/json"]))
            } catch {
                throw SignInProblem.offline
            }
            let body = Data(await response.text().utf8)
            guard response.status == 200 else { throw SignInProblem.broken("OpenAI's signing keys didn't load") }
            signingKeys = try SigningKeys(jwks: body)
        }
        guard let signingKeys else { throw SignInProblem.broken("OpenAI's signing keys didn't load") }
        return try IDToken.verify(token, keys: signingKeys, audience: clientID, nonce: nonce, now: now())
    }

    // MARK: Asking on the plan

    /// Seconds before expiry at which a token is renewed rather than sent.
    static let renewalMargin: TimeInterval = 120

    /// The access token to ask with, renewed first when it is about to run
    /// out. Throws an `AskFailure`.
    package func accessToken() async throws -> String {
        guard usesPlan, let active, let token = active.accessToken else { throw AskFailure.signInEnded }
        if let expiry = active.expiresAt, expiry.timeIntervalSince(now()) > Self.renewalMargin { return token }
        return try await renew()
    }

    /// The API refused the token: renewing it says whether the session is
    /// still good, and ends it here when it is not.
    package func renewAfterRefusal() async {
        guard case .signedIn = status else { return }
        _ = try? await renew()
    }

    /// One renewal at a time: a refresh token rotates, so a second refresh
    /// with the same one would end the session.
    private func renew() async throws -> String {
        if let renewing { return try await renewing.value }
        let task = Task<String, any Error> { @MainActor in
            defer { self.renewing = nil }
            return try await self.refresh()
        }
        renewing = task
        return try await task.value
    }

    private func refresh() async throws -> String {
        guard var registration = active, let refreshToken = registration.refreshToken else {
            throw AskFailure.signInEnded
        }
        let response: HTTPResponse
        do {
            response = try await transport.send(.form(ChatGPTAuthority.token, [
                "grant_type": "refresh_token",
                "client_id": registration.clientID,
                "refresh_token": refreshToken,
                "resource": ChatGPTAuthority.resource,
            ]))
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            // Offline is no reason to forget anything.
            throw AskFailure.offline
        }
        let body = Data(await response.text().utf8)
        switch response.status {
        case 200:
            guard let reply = try? JSONDecoder().decode(TokenReply.self, from: body) else {
                throw AskFailure.broken("ChatGPT's renewed tokens did not read")
            }
            let savedAt = now()
            // Together, in one write: the access token, its expiry, the
            // scopes and the rotated refresh token.
            registration.accessToken = reply.access_token
            registration.refreshToken = reply.refresh_token ?? refreshToken
            registration.expiresAt = reply.expires_in.map { savedAt.addingTimeInterval($0) }
            if let scope = reply.scope { registration.scopes = Self.scopes(scope) }
            registration.savedAt = savedAt
            do {
                try save(registration)
            } catch {
                throw AskFailure.broken("the renewed sign-in couldn't be kept")
            }
            active = registration
            status = .signedIn(registration.account)
            guard registration.account.planUsage else { throw AskFailure.signInEnded }
            return reply.access_token
        case 500...599:
            throw AskFailure.busy
        default:
            let code = (try? JSONDecoder().decode(OAuthError.self, from: body))?.error
            switch code {
            case "invalid_grant", "invalid_refresh_token", "token_expired", "refresh_token_expired",
                 "refresh_token_invalidated", "refresh_token_reused":
                end(registration, because: .sessionEnded)
                throw AskFailure.signInEnded
            case "invalid_client":
                forget(registration)
                throw AskFailure.signInEnded
            default:
                throw AskFailure.refused("ChatGPT wouldn't renew the sign-in (\(code ?? "status \(response.status)"))")
            }
        }
    }

    /// The session is over: its tokens go, and the registration stays for
    /// the next sign-in.
    private func end(_ registration: Registration, because problem: SignInProblem?) {
        let cleared = registration.signedOut
        try? save(cleared)
        active = cleared
        status = .signedOut
        self.problem = problem
    }

    /// OpenAI no longer knows the client: the record goes, and the next
    /// sign-in registers anew.
    private func forget(_ registration: Registration) {
        store.remove(named: Registration.name(registration.clientID))
        if var host {
            host.active = nil
            try? save(host)
            self.host = host
        }
        active = nil
        status = .signedOut
        problem = .registrationGone
    }

    // MARK: Signing out

    /// Ends the session at OpenAI, then here: requests stop first, a
    /// revocation that fails for the network or the server is tried again a
    /// few times, and the tokens are cleared either way. What was not
    /// confirmed is said.
    package func signOut() async {
        guard case .signedIn = status else { return }
        status = .signingOut
        // A renewal under way finishes first, so the token revoked is the
        // one it left, not the one it replaced.
        if let renewing { _ = try? await renewing.value }
        guard let registration = active else {
            status = .signedOut
            return
        }
        var confirmed = registration.refreshToken == nil
        if let token = registration.refreshToken {
            for attempt in 0..<3 {
                if attempt > 0 { await pause(.milliseconds(500 << attempt)) }
                guard let response = try? await transport.send(.form(ChatGPTAuthority.revoke, [
                    "token": token,
                    "token_type_hint": "refresh_token",
                    "client_id": registration.clientID,
                ])) else { continue }
                _ = await response.text()
                if response.status == 200 {
                    confirmed = true
                    break
                }
                if response.status < 500 { break }
            }
        }
        end(registration, because: confirmed ? nil : .revocationUnconfirmed)
    }

    // MARK: What is kept

    /// This install's host, made and kept before its first sign-in.
    private func keptHost() throws -> Host {
        if let host { return host }
        let made = Host(id: "urn:uuid:" + UUID().uuidString.lowercased(), active: nil, welcomed: [])
        try save(made)
        host = made
        return made
    }

    private func save(_ host: Host) throws {
        try write(host, named: Host.name)
    }

    private func save(_ registration: Registration) throws {
        try write(registration, named: Registration.name(registration.clientID))
    }

    private func write(_ value: some Encodable, named name: String) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        do {
            try store.save(try encoder.encode(value), named: name)
        } catch {
            throw SignInProblem.broken("the keychain wouldn't keep the sign-in")
        }
    }

    private static func read<Value: Decodable>(_ type: Value.Type, _ data: Data?) -> Value? {
        guard let data else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return try? decoder.decode(type, from: data)
    }

    private static func scopes(_ scope: String?) -> [String] {
        (scope ?? "").split(separator: " ").map(String.init).sorted()
    }

    /// A refused code, which restarts the sign-in rather than ending it.
    enum Refusal: Error { case codeRefused(clientID: String) }

    /// This install as ChatGPT knows it: its host ID, the registration in
    /// use, and the registrations already told they spend the plan.
    struct Host: Codable {
        static let name = "host"
        let id: String
        var active: String?
        var welcomed: Set<String>
    }

    /// One issued client ID and what its sign-in holds: who it is, its
    /// tokens and scopes, and when they run out. Signed out, only who it is
    /// stays, for the next sign-in's hints.
    struct Registration: Codable, Equatable {
        static func name(_ clientID: String) -> String { "client.\(clientID)" }

        let clientID: String
        var subject: String?
        var email: String?
        var name: String?
        var idToken: String?
        var accessToken: String?
        var refreshToken: String?
        var expiresAt: Date?
        var scopes: [String] = []
        var savedAt: Date?

        var account: Account {
            Account(email: email, name: name, planUsage: accessToken != nil && scopes.contains(ChatGPTAuthority.planScope))
        }

        var signedOut: Registration {
            Registration(clientID: clientID, subject: subject, email: email, name: name)
        }
    }
}

#if DEBUG
extension ChatGPTPlan {
    /// The states a screenshot shows the sign-in in.
    package enum Scripted: Sendable {
        case signedIn, noPlan, signedOut, declined, ended
    }

    /// A sign-in in memory, for a screenshot: no account details, no token
    /// that works, and a transport that sends nothing.
    package static func scripted(_ shot: Scripted) -> ChatGPTPlan {
        let store = MemorySecretStore()
        let clientID = "oaiapp_scripted"
        let scopes = ChatGPTAuthority.scopes.split(separator: " ").map(String.init).sorted()
        var registration = Registration(clientID: clientID, subject: "scripted")
        switch shot {
        case .signedIn, .noPlan:
            registration.accessToken = "scripted"
            registration.refreshToken = "scripted"
            registration.expiresAt = .distantFuture
            registration.scopes = shot == .signedIn ? scopes : scopes.filter { $0 != ChatGPTAuthority.planScope }
        case .signedOut, .declined, .ended:
            break
        }
        let host = Host(id: "urn:uuid:00000000-0000-4000-8000-000000000000", active: shot == .signedOut || shot == .declined ? nil : clientID, welcomed: [clientID])
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        try? store.save(try encoder.encode(host), named: Host.name)
        try? store.save(try encoder.encode(registration), named: Registration.name(clientID))
        let plan = ChatGPTPlan(store: store, transport: OfflineTransport())
        plan.problem = switch shot {
        case .declined: .declined
        case .ended: .sessionEnded
        case .signedIn, .noPlan, .signedOut: nil
        }
        return plan
    }
}
#endif
