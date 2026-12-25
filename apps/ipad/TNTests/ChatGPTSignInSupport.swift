import Foundation
import Security
import Synchronization
import Testing
@testable import TNAssistant

// A fake of OpenAI's authorization server, its sign-in page and the
// loopback listener, so every check the sign-in makes is a test and no
// request leaves the machine. Nothing here is a real account: the email is
// example.com's, and every token is made up by the fake.

/// A clock the test moves.
final class TestClock: Sendable {
    private let date = Mutex(Date(timeIntervalSince1970: 1_800_000_000))
    var now: Date { date.withLock { $0 } }
    func advance(_ seconds: TimeInterval) { date.withLock { $0 = $0.addingTimeInterval(seconds) } }
}

/// An RSA key that signs ID tokens as OpenAI's would, and publishes its
/// public half as a JWKS.
final class TestSigner: @unchecked Sendable {
    let kid: String
    private let key: SecKey

    init(kid: String = "test-key") throws {
        self.kid = kid
        let attributes: [CFString: Any] = [kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeySizeInBits: 2048]
        var error: Unmanaged<CFError>?
        guard let key = SecKeyCreateRandomKey(attributes as CFDictionary, &error) else {
            throw error!.takeRetainedValue() as any Error
        }
        self.key = key
    }

    /// The public key as a JWKS document: its modulus and exponent read
    /// from the PKCS #1 sequence Security writes.
    var jwks: Data {
        let publicKey = SecKeyCopyPublicKey(key)!
        let der = SecKeyCopyExternalRepresentation(publicKey, nil)! as Data
        var reader = DERReader(der)
        reader.enter()
        let n = reader.integer()
        let e = reader.integer()
        let document: [String: Any] = ["keys": [
            ["kty": "EC", "kid": "not-rsa", "crv": "P-256"],
            ["kty": "RSA", "kid": kid, "use": "sig", "alg": "RS256", "n": Base64URL.encode(n), "e": Base64URL.encode(e)],
        ]]
        return try! JSONSerialization.data(withJSONObject: document)
    }

    func sign(_ claims: [String: Any], header: [String: Any]? = nil) -> String {
        let header = header ?? ["alg": "RS256", "kid": kid, "typ": "JWT"]
        let head = Base64URL.encode(try! JSONSerialization.data(withJSONObject: header, options: [.sortedKeys]))
        let body = Base64URL.encode(try! JSONSerialization.data(withJSONObject: claims, options: [.sortedKeys]))
        let input = Data("\(head).\(body)".utf8)
        let signature = SecKeyCreateSignature(key, .rsaSignatureMessagePKCS1v15SHA256, input as CFData, nil)! as Data
        return "\(head).\(body).\(Base64URL.encode(signature))"
    }
}

/// Just enough of a DER reader for an RSA public key.
private struct DERReader {
    private let bytes: [UInt8]
    private var at = 0

    init(_ data: Data) { bytes = Array(data) }

    private mutating func length() -> Int {
        let first = Int(bytes[at]); at += 1
        guard first & 0x80 != 0 else { return first }
        var value = 0
        for _ in 0..<(first & 0x7F) { value = value << 8 | Int(bytes[at]); at += 1 }
        return value
    }

    mutating func enter() {
        at += 1
        _ = length()
    }

    mutating func integer() -> Data {
        at += 1
        let count = length()
        defer { at += count }
        return Data(bytes[at..<(at + count)])
    }
}

/// The form fields of a request's body.
func formFields(_ request: HTTPRequest) -> [String: String] {
    var fields: [String: String] = [:]
    for pair in String(decoding: request.body, as: UTF8.self).split(separator: "&") {
        let parts = pair.split(separator: "=", maxSplits: 1).map { String($0).removingPercentEncoding ?? String($0) }
        fields[parts[0]] = parts.count > 1 ? parts[1] : ""
    }
    return fields
}

/// A URL's query, by name.
func queryFields(_ url: URL) -> [String: String] {
    var fields: [String: String] = [:]
    for item in URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? [] { fields[item.name] = item.value ?? "" }
    return fields
}

/// OpenAI's authorization server, as its documents describe it: it hands
/// out codes for what the page authorized, checks each exchange against
/// the authorization, signs ID tokens, rotates refresh tokens, and takes
/// revocations. Each knob is a fault a test can set.
final class FakeAuthServer: HTTPTransport, Sendable {
    struct Authorized {
        let clientID: String
        let nonce: String
        let challenge: String
        let redirect: String
    }

    struct State {
        var issued = "oaiapp_test"
        var subject = "user-1"
        var email: String? = "reader@example.com"
        var scope = ChatGPTAuthority.scopes
        /// The client ID the reply names, when a test wants another.
        var callbackClientID: String??
        var codes: [String: Authorized] = [:]
        var serial = 0
        /// How many codes to refuse with `invalid_grant`.
        var refusedCodes = 0
        var nonce: String?
        var audience: String?
        var signer: TestSigner?
        var refreshError: String?
        var refreshOffline = false
        var refreshToken: String?
        /// The revocation's answers, in turn; -1 never arrives.
        var revocations: [Int] = []
        var requests: [HTTPRequest] = []
    }

    let state = Mutex(State())
    let signer: TestSigner
    let clock: TestClock

    init(signer: TestSigner, clock: TestClock) {
        self.signer = signer
        self.clock = clock
    }

    func set(_ change: (inout State) -> Void) { state.withLock { change(&$0) } }
    var requests: [HTTPRequest] { state.withLock { $0.requests } }
    var tokenRequests: [[String: String]] { requests.filter { $0.url == ChatGPTAuthority.token }.map(formFields) }
    var revocationRequests: [[String: String]] { requests.filter { $0.url == ChatGPTAuthority.revoke }.map(formFields) }

    /// The page's work: the person signed in and allowed it. Returns where
    /// the browser is sent back to.
    func authorize(_ url: URL) -> URL {
        let query = queryFields(url)
        return state.withLock { state in
            state.serial += 1
            let code = "code-\(state.serial)"
            let named = query["client_id"]!
            let clientID = named == ChatGPTAuthority.registration ? state.issued : named
            state.codes[code] = Authorized(clientID: clientID, nonce: query["nonce"]!, challenge: query["code_challenge"]!, redirect: query["redirect_uri"]!)
            var reply = URLComponents(string: query["redirect_uri"]!)!
            var items = [URLQueryItem(name: "code", value: code), URLQueryItem(name: "state", value: query["state"])]
            let callbackClientID: String? = state.callbackClientID ?? (named == ChatGPTAuthority.registration ? clientID : nil)
            if let callbackClientID { items.append(URLQueryItem(name: "client_id", value: callbackClientID)) }
            items.append(URLQueryItem(name: "scope", value: state.scope))
            reply.queryItems = items
            return reply.url!
        }
    }

    func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        state.withLock { $0.requests.append(request) }
        switch (request.method, request.url) {
        case (.get, ChatGPTAuthority.keys):
            return Self.reply(200, String(decoding: signer.jwks, as: UTF8.self))
        case (.post, ChatGPTAuthority.token):
            let fields = formFields(request)
            return try fields["grant_type"] == "refresh_token" ? refresh(fields) : exchange(fields)
        case (.post, ChatGPTAuthority.revoke):
            let status = state.withLock { $0.revocations.isEmpty ? 200 : $0.revocations.removeFirst() }
            if status < 0 { throw AskFailure.offline }
            return Self.reply(status, "")
        default:
            return Self.reply(404, #"{"error":"not_found"}"#)
        }
    }

    private func exchange(_ fields: [String: String]) -> HTTPResponse {
        state.withLock { state in
            guard let code = fields["code"], let authorized = state.codes.removeValue(forKey: code) else {
                return Self.reply(400, #"{"error":"invalid_grant"}"#)
            }
            if state.refusedCodes > 0 {
                state.refusedCodes -= 1
                return Self.reply(400, #"{"error":"invalid_grant"}"#)
            }
            guard fields["client_id"] == authorized.clientID,
                  SignInAttempt.challenge(for: fields["code_verifier"] ?? "") == authorized.challenge,
                  fields["redirect_uri"] == authorized.redirect,
                  fields["resource"] == ChatGPTAuthority.resource else {
                return Self.reply(400, #"{"error":"invalid_grant"}"#)
            }
            let now = clock.now.timeIntervalSince1970
            var claims: [String: Any] = [
                "iss": ChatGPTAuthority.issuer, "aud": state.audience ?? authorized.clientID, "sub": state.subject,
                "exp": now + 3600, "iat": now, "nonce": state.nonce ?? authorized.nonce,
            ]
            if let email = state.email { claims["email"] = email }
            state.serial += 1
            let refresh = "refresh-\(state.serial)"
            state.refreshToken = refresh
            return Self.tokens(
                access: "access-\(state.serial)", refresh: refresh,
                id: (state.signer ?? signer).sign(claims), scope: state.scope
            )
        }
    }

    private func refresh(_ fields: [String: String]) throws -> HTTPResponse {
        try state.withLock { state in
            if state.refreshOffline { throw AskFailure.offline }
            if let error = state.refreshError { return Self.reply(400, #"{"error":"\#(error)"}"#) }
            guard fields["client_id"] == state.issued, fields["resource"] == ChatGPTAuthority.resource else {
                return Self.reply(401, #"{"error":"invalid_client"}"#)
            }
            guard let token = fields["refresh_token"], token == state.refreshToken else {
                return Self.reply(400, #"{"error":"refresh_token_reused"}"#)
            }
            state.serial += 1
            let refresh = "refresh-\(state.serial)"
            state.refreshToken = refresh
            return Self.tokens(access: "access-\(state.serial)", refresh: refresh, id: nil, scope: state.scope)
        }
    }

    private static func tokens(access: String, refresh: String, id: String?, scope: String) -> HTTPResponse {
        var body: [String: Any] = [
            "access_token": access, "refresh_token": refresh, "token_type": "Bearer", "expires_in": 3600, "scope": scope,
        ]
        if let id { body["id_token"] = id }
        return reply(200, String(decoding: try! JSONSerialization.data(withJSONObject: body), as: UTF8.self))
    }

    static func reply(_ status: Int, _ body: String) -> HTTPResponse {
        HTTPResponse(status: status, headers: [:], lines: AsyncThrowingStream { continuation in
            if !body.isEmpty { continuation.yield(body) }
            continuation.finish()
        })
    }
}

/// A listener the page hands its reply to directly.
final class FakeListener: SignInListener {
    let redirect: URL
    private let state = Mutex<(url: URL?, waiter: CheckedContinuation<URL, any Error>?, closed: Bool)>((nil, nil, false))

    init(port: Int) {
        redirect = URL(string: "http://127.0.0.1:\(port)/auth/callback")!
    }

    var isClosed: Bool { state.withLock { $0.closed } }

    func deliver(_ url: URL) {
        let waiter = state.withLock { state -> CheckedContinuation<URL, any Error>? in
            guard state.url == nil, !state.closed else { return nil }
            state.url = url
            return state.waiter.take()
        }
        waiter?.resume(returning: url)
    }

    func callback() async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            let ready: Result<URL, any Error>? = state.withLock { state in
                if let url = state.url { return .success(url) }
                if state.closed { return .failure(CancellationError()) }
                state.waiter = continuation
                return nil
            }
            if let ready { continuation.resume(with: ready) }
        }
    }

    func close() {
        let waiter = state.withLock { state in
            state.closed = true
            return state.waiter.take()
        }
        waiter?.resume(throwing: CancellationError())
    }
}

/// The listeners made, newest last: each attempt makes one, on a new port.
final class FakeListeners: Sendable {
    private let made = Mutex<[FakeListener]>([])

    func make() -> FakeListener {
        made.withLock { made in
            let listener = FakeListener(port: 50_000 + made.count)
            made.append(listener)
            return listener
        }
    }

    var all: [FakeListener] { made.withLock { $0 } }
}

/// ChatGPT's sign-in page, as each test has the person use it.
@MainActor
final class FakePage: SignInPage {
    enum Visit {
        /// Signs in and allows everything asked.
        case allow
        /// Closes the page.
        case close
        /// Sends the browser back to a reply the test makes from the
        /// authorize URL.
        case reply((URL) -> URL)
    }

    var visits: [Visit] = []
    private(set) var shown: [URL] = []
    private(set) var dismissed = 0
    private let server: FakeAuthServer
    private let listeners: FakeListeners

    init(server: FakeAuthServer, listeners: FakeListeners) {
        self.server = server
        self.listeners = listeners
    }

    func show(_ url: URL, closed: @escaping @MainActor () -> Void) {
        shown.append(url)
        let visit = visits.isEmpty ? .allow : visits.removeFirst()
        switch visit {
        case .allow: listeners.all.last?.deliver(server.authorize(url))
        case .close: closed()
        case .reply(let make): listeners.all.last?.deliver(make(url))
        }
    }

    func dismiss() { dismissed += 1 }
}

/// A plan over the fakes, with its store in memory.
@MainActor
struct SignInHarness {
    let clock = TestClock()
    let server: FakeAuthServer
    let store = MemorySecretStore()
    let listeners = FakeListeners()
    let page: FakePage
    let plan: ChatGPTPlan

    init() throws {
        server = FakeAuthServer(signer: try TestSigner(), clock: clock)
        page = FakePage(server: server, listeners: listeners)
        plan = Self.plan(store: store, server: server, listeners: listeners, clock: clock)
    }

    /// Another plan over the same store, as the next launch reads it.
    func makePlan() -> ChatGPTPlan {
        Self.plan(store: store, server: server, listeners: listeners, clock: clock)
    }

    private static func plan(store: MemorySecretStore, server: FakeAuthServer, listeners: FakeListeners, clock: TestClock) -> ChatGPTPlan {
        ChatGPTPlan(
            store: store, transport: server,
            listen: { listeners.make() }, now: { clock.now }, pause: { _ in }
        )
    }

    /// The record kept for `clientID`, read as the plan wrote it.
    func record(_ clientID: String = "oaiapp_test") -> [String: Any]? {
        store.secret(named: "client.\(clientID)").flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
    }

    var host: [String: Any]? {
        store.secret(named: "host").flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
    }
}
