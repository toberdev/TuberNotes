import Foundation

/// Why TuberNotes' server turned down what a person typed.
package enum SiteFault: Error, Sendable, Equatable {
    case wrongPassword
    /// It takes ten tries and then none for a quarter of an hour.
    case tooManyTries
    /// The account has as many iPads as it may, which is this many.
    case tooManyiPads(Int)
}

/// TuberNotes' own server: who is on an account, and the mailbox where
/// changes wait for an iPad that is away (`apps/server`). It holds no
/// notebook, and cannot read what waits there.
package struct Site: Sendable {
    /// An iPad on the account, as the server tells of it.
    package struct Device: Decodable, Sendable, Equatable {
        let key: String
        let name: String
        let address: String?
        /// Seconds since it last said it was open.
        let since: Int
    }

    package struct Account: Decodable, Sendable, Equatable {
        package let email: String
        let relay: String
        let devices: [Device]
    }

    enum Posted { case kept, full, tooLarge }

    package let host: String
    private let base: URL
    private let transport: any CloudTransport

    /// `nil` for anything but a host, and a port if it has one.
    package init?(host: String, transport: any CloudTransport) {
        guard !host.isEmpty, let base = URL(string: "https://\(host)"), base.host != nil, base.path.isEmpty, base.user == nil,
              base.query == nil, base.fragment == nil else { return nil }
        self.host = host
        self.base = base
        self.transport = transport
    }

    /// The page where an account is made.
    package var signUpPage: URL { base.appendingPathComponent("sign-up") }

    private func request(_ method: String, _ path: String, _ token: String? = nil, _ body: Data? = nil, type: String = "application/json") -> CloudRequest {
        var headers: [String: String] = [:]
        if let token { headers["Authorization"] = "Bearer \(token)" }
        if body != nil { headers["Content-Type"] = type }
        return CloudRequest(method, URL(string: "\(base.absoluteString)/api/\(path)")!, headers: headers, body: body)
    }

    private func send(_ request: CloudRequest) async throws -> CloudResponse {
        let response = try await transport.sendPatiently(request)
        if response.status == 401 { throw CloudFault.signedOut }
        return response
    }

    private func json(_ fields: [String: String]) throws -> Data { try JSONEncoder().encode(fields) }

    // MARK: The account

    /// Puts this iPad on an account, and brings back what it is known by there.
    func signIn(email: String, password: String, key: LinkKey, name: String) async throws -> String {
        // Not again and again by itself: every try counts.
        let response = try await transport.send(request("POST", "devices", nil, json([
            "email": email, "password": password, "key": key.text, "name": name,
        ])))
        switch response.status {
        case 401: throw SiteFault.wrongPassword
        case 409: throw SiteFault.tooManyiPads((try? response.json()["most"] as? Int) ?? 10)
        case 429: throw SiteFault.tooManyTries
        default: break
        }
        guard response.isGood, let token = try response.json()["token"] as? String else { throw response.refusal }
        return token
    }

    func account(_ token: String) async throws -> Account {
        let response = try await send(request("GET", "account", token))
        guard response.isGood else { throw response.refusal }
        do { return try JSONDecoder().decode(Account.self, from: response.body) } catch { throw CloudFault.refused("an account that does not read") }
    }

    /// Says this iPad is open and where, or, with no address, that it isn't.
    func greet(_ token: String, name: String, address: String) async throws {
        let response = try await send(request("PUT", "device", token, json(["name": name, "address": address])))
        guard response.isGood else { throw response.refusal }
    }

    func remove(_ key: LinkKey, _ token: String) async throws {
        let response = try await send(request("DELETE", "devices/\(key.text)", token))
        guard response.isGood else { throw response.refusal }
    }

    func deleteAccount(_ token: String, password: String) async throws {
        let response = try await transport.send(request("POST", "account/delete", token, json(["password": password])))
        switch response.status {
        case 401: throw CloudFault.signedOut
        case 403: throw SiteFault.wrongPassword
        case 429: throw SiteFault.tooManyTries
        default: guard response.isGood else { throw response.refusal }
        }
    }

    // MARK: The mailbox

    func letters(in folder: String, _ token: String) async throws -> [CloudFile] {
        struct Listed: Decodable { let name: String, tag: String }
        let response = try await send(request("GET", "mailbox?folder=\(CloudRequest.encode(folder))", token))
        guard response.isGood, let listed = try? JSONDecoder().decode([Listed].self, from: response.body) else { throw response.refusal }
        return listed.map { CloudFile(name: $0.name, tag: $0.tag) }
    }

    func letter(_ path: String, _ token: String) async throws -> Data {
        let response = try await send(request("GET", "mailbox/\(path)", token))
        if response.status == 404 { throw CloudFault.missing(path) }
        guard response.isGood else { throw response.refusal }
        return response.body
    }

    func post(_ sealed: Data, to path: String, _ token: String) async throws -> Posted {
        let response = try await send(request("PUT", "mailbox/\(path)", token, sealed, type: "application/octet-stream"))
        switch response.status {
        case 507: return .full
        case 413: return .tooLarge
        default:
            guard response.isGood else { throw response.refusal }
            return .kept
        }
    }

    func takeAway(_ path: String, _ token: String) async throws {
        let response = try await send(request("DELETE", "mailbox/\(path)", token))
        guard response.isGood || response.status == 404 else { throw response.refusal }
    }
}
