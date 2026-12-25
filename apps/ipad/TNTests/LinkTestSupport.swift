import Foundation
import Synchronization
@testable import TNLibrary
@testable import TNModel
@testable import TNSync

/// TuberNotes' server in memory: one account, its iPads and its mailbox. It
/// answers as `apps/server` does.
final class FakeSite: CloudTransport {
    struct Device {
        let key: String
        var name: String
        var address = ""
        var since = 0
    }
    struct State {
        /// By token.
        var devices: [String: Device] = [:]
        var made = 0
        var mailbox: [String: (data: Data, owner: String, tag: Int)] = [:]
        var isFull = false
        var isDown = false
        var requests: [String] = []
    }

    static let email = "person@example.com", password = "a test password"
    let state = Mutex(State())

    var site: Site { Site(host: "tubernotes.test", transport: self)! }
    var letters: [String: Data] { state.withLock { $0.mailbox.mapValues(\.data) } }
    func forgetTraffic() { state.withLock { $0.requests = [] } }
    var requests: [String] { state.withLock { $0.requests } }

    func send(_ request: CloudRequest) async throws -> CloudResponse {
        try state.withLock { state in
            if state.isDown { throw CloudFault.offline }
            let path = request.url.path.replacingOccurrences(of: "/api/", with: "")
            state.requests.append("\(request.method) \(path)")
            let fields = request.body.flatMap { try? JSONDecoder().decode([String: String].self, from: $0) } ?? [:]
            if request.method == "POST", path == "devices" {
                guard fields["email"] == Self.email, fields["password"] == Self.password else { return CloudResponse(status: 401) }
                state.devices = state.devices.filter { $0.value.key != fields["key"] }
                state.made += 1
                let token = "token-\(state.made)"
                state.devices[token] = Device(key: fields["key"]!, name: fields["name"]!)
                return Self.json(["token": token])
            }
            let token = request.headers["Authorization"]?.replacingOccurrences(of: "Bearer ", with: "") ?? ""
            guard let device = state.devices[token] else { return CloudResponse(status: 401) }
            switch (request.method, path) {
            case ("GET", "account"):
                return Self.json([
                    "email": Self.email, "relay": "http://127.0.0.1:9",
                    "devices": state.devices.values.map { ["key": $0.key, "name": $0.name, "address": $0.address, "since": $0.since] },
                ])
            case ("PUT", "device"):
                state.devices[token]?.name = fields["name"]!
                state.devices[token]?.address = fields["address"]!
                return CloudResponse(status: 204)
            case ("POST", "account/delete"):
                guard fields["password"] == Self.password else { return CloudResponse(status: 403) }
                state.devices = [:]
                state.mailbox = [:]
                return CloudResponse(status: 204)
            case ("GET", "mailbox"):
                let folder = URLComponents(url: request.url, resolvingAgainstBaseURL: false)!.queryItems![0].value! + "/"
                return Self.json(state.mailbox.filter { $0.key.hasPrefix(folder) }.map {
                    ["name": String($0.key.dropFirst(folder.count)), "tag": "\($0.value.tag)"]
                })
            default: break
            }
            if request.method == "DELETE", path.hasPrefix("devices/") {
                let key = String(path.dropFirst("devices/".count))
                state.devices = state.devices.filter { $0.value.key != key }
                state.mailbox = state.mailbox.filter { $0.value.owner != key }
                return CloudResponse(status: 204)
            }
            guard path.hasPrefix("mailbox/") else { return CloudResponse(status: 404) }
            let file = String(path.dropFirst("mailbox/".count))
            switch request.method {
            case "GET": return state.mailbox[file].map { CloudResponse(status: 200, body: $0.data) } ?? CloudResponse(status: 404)
            case "PUT":
                if state.isFull { return CloudResponse(status: 507) }
                state.made += 1
                state.mailbox[file] = (request.body!, device.key, state.made)
                return CloudResponse(status: 204)
            default:
                state.mailbox[file] = nil
                return CloudResponse(status: 204)
            }
        }
    }

    private static func json(_ object: Any) -> CloudResponse {
        CloudResponse(status: 200, body: try! JSONSerialization.data(withJSONObject: object))
    }
}

/// An iPad on the account, over a real link: a `FakeiPad` whose storage is the
/// others.
final class LinkediPad: Sendable {
    let pad: FakeiPad
    let link: LinkStorage
    let site: FakeSite
    let newcomers: AsyncStream<LinkNewcomer>
    let knocks: AsyncStream<Void>
    private let told: StatusBox

    var status: LinkStorage.Status { told.status }
    var key: LinkKey { LinkKey(of: pad.secrets.secret(named: LinkStorage.Secret.own)!) }
    var library: LibraryStore { pad.library }

    /// `restored` is a library as it was, on the iPad `before` that has gone on
    /// since: the same keychain.
    init(_ name: String, _ site: FakeSite, restored: URL? = nil, onto before: LinkediPad? = nil) async throws {
        let (newcomers, joining) = AsyncStream.makeStream(of: LinkNewcomer.self)
        let (knocks, knocked) = AsyncStream.makeStream(of: Void.self)
        let told = StatusBox()
        nonisolated(unsafe) var made: LinkStorage?
        pad = try await FakeiPad(name, copying: restored) { library, secrets in
            if let before { secrets.take(from: before.pad.secrets) }
            let link = LinkStorage(
                library: library, secrets: secrets, site: site.site, name: name,
                events: .init(status: { told.status = $0 }, joining: { joining.yield($0) }, joined: { _, _ in }, knocked: { knocked.yield() })
            )
            made = link
            return link
        }
        link = made!
        self.site = site
        self.newcomers = newcomers
        self.knocks = knocks
        self.told = told
    }

    func signIn() async throws {
        try await LinkStorage.signIn(site.site, email: FakeSite.email, password: FakeSite.password, name: "iPad", pad.secrets)
    }

    @discardableResult
    func sync() async throws -> CloudReport {
        let report = try await pad.sync()
        try await link.post()
        return report
    }
}

private final class StatusBox: Sendable {
    private let held = Mutex(LinkStorage.Status())
    var status: LinkStorage.Status {
        get { held.withLock { $0 } }
        set { held.withLock { $0 = newValue } }
    }
}
