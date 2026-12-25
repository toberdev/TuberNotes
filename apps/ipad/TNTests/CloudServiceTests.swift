import CryptoKit
import Foundation
import Synchronization
import Testing
@testable import TNSync

/// Each service as its documentation describes it, in memory: enough to
/// answer what TuberNotes asks, and to refuse what the real one would. That
/// these are the services themselves is not proven here.
class FakeService: CloudTransport, @unchecked Sendable {
    let lock = NSLock()
    var files: [String: Data] = [:]
    var revision = 0
    var tokens: Set<String> = []
    var refreshes = 0
    var refuseRefresh = false
    var isFull = false
    /// Requests to answer "busy" first.
    var busy = 0
    var seen: [CloudRequest] = []

    func send(_ request: CloudRequest) async throws -> CloudResponse {
        lock.withLock {
            seen.append(request)
            if busy > 0 {
                busy -= 1
                return CloudResponse(status: 429, headers: ["retry-after": "0"])
            }
            if request.url.path.hasSuffix("/token") { return token(request) }
            if needsSignIn(request) {
                guard let sent = request.headers["Authorization"], sent.hasPrefix("Bearer "), tokens.contains(String(sent.dropFirst(7))) else {
                    return CloudResponse(status: 401)
                }
            }
            return answer(request)
        }
    }

    func needsSignIn(_ request: CloudRequest) -> Bool { true }
    func answer(_ request: CloudRequest) -> CloudResponse { CloudResponse(status: 500) }

    private func token(_ request: CloudRequest) -> CloudResponse {
        if refuseRefresh { return CloudResponse(status: 400, body: Data(#"{"error":"invalid_grant"}"#.utf8)) }
        refreshes += 1
        tokens = ["access-\(refreshes)"]
        return json(["access_token": "access-\(refreshes)", "refresh_token": "refresh-\(refreshes)", "expires_in": 3600])
    }

    func json(_ value: Any, status: Int = 200, headers: [String: String] = [:]) -> CloudResponse {
        CloudResponse(status: status, headers: headers, body: try! JSONSerialization.data(withJSONObject: value))
    }

    func object(_ data: Data?) -> [String: Any] { (data.flatMap { try? JSONSerialization.jsonObject(with: $0) }) as? [String: Any] ?? [:] }

    func query(_ request: CloudRequest) -> [String: String] {
        (URLComponents(url: request.url, resolvingAgainstBaseURL: false)?.queryItems ?? []).reduce(into: [:]) { $0[$1.name] = $1.value }
    }
}

/// Drive: files by identity, names that may repeat, a folder a file is in.
private final class FakeDrive: FakeService, @unchecked Sendable {
    struct File { var name: String, parent: String, isFolder: Bool, data: Data, revision: Int, made: Int }
    var held: [String: File] = [:]
    var pending: [String: (id: String?, about: [String: Any])] = [:]

    override func answer(_ request: CloudRequest) -> CloudResponse {
        let path = request.url.path, query = query(request)
        revision += 1
        if path == "/drive/v3/files", request.method == "GET" { return list(query) }
        if path == "/drive/v3/files", request.method == "POST" {
            let about = object(request.body)
            return save(nil, about, Data(), isFolder: about["mimeType"] as? String == "application/vnd.google-apps.folder")
        }
        if path.hasPrefix("/upload/") {
            let id = path == "/upload/drive/v3/files" ? nil : request.url.lastPathComponent
            if let id, held[id] == nil { return CloudResponse(status: 404) }
            if isFull { return CloudResponse(status: 403, body: Data(#"{"error":{"errors":[{"reason":"storageQuotaExceeded"}]}}"#.utf8)) }
            if query["uploadType"] == "resumable" {
                if let session = query["session"] {
                    let (id, about) = pending[session]!
                    return save(id, about, request.body!, isFolder: false)
                }
                pending["\(revision)"] = (id, object(request.body))
                return CloudResponse(status: 200, headers: ["location": "https://www.googleapis.com\(path)?uploadType=resumable&session=\(revision)"])
            }
            guard query["uploadType"] == "multipart", request.body!.count < 5 * 1024 * 1024 + 2048 else { return CloudResponse(status: 413) }
            let edge = request.headers["Content-Type"]!.components(separatedBy: "boundary=")[1]
            let parts = split(request.body!, by: Data("--\(edge)".utf8)).map { split($0, by: Data("\r\n\r\n".utf8), once: true) }
            return save(id, object(parts[1][1].dropLast(2)), Data(parts[2][1].dropLast(2)), isFolder: false)
        }
        let id = request.url.lastPathComponent
        guard let file = held[id] else { return CloudResponse(status: 404) }
        if request.method == "DELETE" {
            held[id] = nil
            return CloudResponse(status: 204)
        }
        return CloudResponse(status: 200, body: file.data)
    }

    private func split(_ data: Data, by mark: Data, once: Bool = false) -> [Data] {
        var parts: [Data] = [], rest = data
        while let found = rest.range(of: mark) {
            parts.append(Data(rest[rest.startIndex..<found.lowerBound]))
            rest = Data(rest[found.upperBound...])
            if once { break }
        }
        return parts + [rest]
    }

    private func save(_ id: String?, _ about: [String: Any], _ data: Data, isFolder: Bool) -> CloudResponse {
        let id = id ?? "id\(revision)"
        var file = held[id] ?? File(name: about["name"] as! String, parent: (about["parents"] as! [String])[0], isFolder: isFolder, data: data, revision: 0, made: revision)
        file.data = data
        file.revision = revision
        held[id] = file
        return json(["id": id, "headRevisionId": "r\(revision)"])
    }

    /// The two questions asked of it, as Drive's query language puts them.
    private func list(_ query: [String: String]) -> CloudResponse {
        let q = query["q"]!
        let quoted = q.matches(of: #/'((?:\\.|[^'\\])*)'/#).map { String($0.output.1).replacingOccurrences(of: "\\'", with: "'").replacingOccurrences(of: "\\\\", with: "\\") }
        let found = held.filter { _, file in
            q.hasPrefix("name =") ? file.name == quoted[0] && file.parent == quoted[1] && file.isFolder : file.parent == quoted[0] && !file.isFolder
        }.sorted { query["orderBy"] == "createdTime" ? $0.value.made < $1.value.made : $0.value.revision > $1.value.revision }
        let from = query["pageToken"].flatMap(Int.init) ?? 0
        var answer: [String: Any] = ["files": found.dropFirst(from).prefix(2).map { ["id": $0.key, "name": $0.value.name, "headRevisionId": "r\($0.value.revision)"] }]
        if found.count > from + 2 { answer["nextPageToken"] = "\(from + 2)" }
        return json(answer)
    }
}

private final class FakeDropbox: FakeService, @unchecked Sendable {
    var tags: [String: Int] = [:]
    var sessions: [String: Data] = [:]

    override func answer(_ request: CloudRequest) -> CloudResponse {
        let name = request.url.path.replacingOccurrences(of: "/2/files/", with: "")
        let isContent = request.url.host == "content.dropboxapi.com"
        let argument = isContent ? object(request.headers["Dropbox-API-Arg"].map { Data($0.utf8) }) : object(request.body)
        let path = (argument["path"] as? String ?? "").dropFirst()
        let body = request.body ?? Data()
        let missing = json(["error_summary": "path/not_found/", "error": [".tag": "path", "path": [".tag": "not_found"]]], status: 409)
        if isContent, body.count > 150 * 1024 * 1024 { return CloudResponse(status: 413) }
        func save(_ data: Data, at path: String) -> CloudResponse {
            if isFull { return json(["error_summary": "path/insufficient_space/"], status: 409) }
            revision += 1
            files[path] = data
            tags[path] = revision
            return json(["name": path])
        }
        switch name {
        case "list_folder", "list_folder/continue":
            let from: Int, folder: String
            if let cursor = argument["cursor"] as? String {
                let parts = cursor.split(separator: "|", omittingEmptySubsequences: false)
                (from, folder) = (Int(parts[0])!, String(parts[1]))
            } else { (from, folder) = (0, String(path)) }
            let inside = files.keys.filter { $0.hasPrefix(folder + "/") && !$0.dropFirst(folder.count + 1).contains("/") }.sorted()
            if inside.isEmpty { return missing }
            let page = inside.dropFirst(from).prefix(2).map { [".tag": "file", "name": $0.split(separator: "/").last!, "rev": "\(tags[$0]!)"] }
            return json(["entries": page, "cursor": "\(from + 2)|\(folder)", "has_more": inside.count > from + 2])
        case "download": return files[String(path)].map { CloudResponse(status: 200, body: $0) } ?? missing
        case "upload": return save(body, at: String(path))
        case "upload_session/start":
            sessions["s"] = body
            return json(["session_id": "s"])
        case "upload_session/append_v2", "upload_session/finish":
            let cursor = argument["cursor"] as! [String: Any]
            guard cursor["offset"] as! Int == sessions["s"]!.count, sessions["s"]!.count.isMultiple(of: 4 * 1024 * 1024) else { return json([:], status: 409) }
            sessions["s"]! += body
            guard name.hasSuffix("finish") else { return json([:]) }
            return save(sessions["s"]!, at: String(((argument["commit"] as! [String: Any])["path"] as! String).dropFirst()))
        case "delete_v2":
            guard files.removeValue(forKey: String(path)) != nil else { return json(["error_summary": "path_lookup/not_found/"], status: 409) }
            return json([:])
        default: return CloudResponse(status: 400)
        }
    }
}

private final class FakeOneDrive: FakeService, @unchecked Sendable {
    var tags: [String: Int] = [:]
    var sessions: [String: (path: String, data: Data)] = [:]

    override func needsSignIn(_ request: CloudRequest) -> Bool { request.url.host == "graph.microsoft.com" }

    override func answer(_ request: CloudRequest) -> CloudResponse {
        if request.url.host == "upload.example" {
            guard request.headers["Authorization"] == nil else { return CloudResponse(status: 400) }
            let id = request.url.lastPathComponent
            let range = request.headers["Content-Range"]!.dropFirst(6).split(whereSeparator: { "-/".contains($0) }).compactMap { Int($0) }
            guard range[0] == sessions[id]!.data.count, range[1] + 1 == range[2] || request.body!.count.isMultiple(of: 320 * 1024) else { return CloudResponse(status: 416) }
            sessions[id]!.data += request.body!
            if range[1] + 1 == range[2] { save(sessions[id]!.data, at: sessions[id]!.path) }
            return CloudResponse(status: range[1] + 1 == range[2] ? 201 : 202)
        }
        let path = request.url.path.replacingOccurrences(of: "/v1.0/me/drive/special/approot", with: "")
        let parts = path.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        let file = parts.count > 1 ? String(parts[1].dropFirst()) : ""
        switch (request.method, parts.last ?? "") {
        case ("GET", "/children"):
            let inside = files.keys.filter { $0.hasPrefix(file + "/") }.sorted()
            if inside.isEmpty { return CloudResponse(status: 404) }
            let from = query(request)["skip"].flatMap(Int.init) ?? 0
            var answer: [String: Any] = ["value": inside.dropFirst(from).prefix(2).map { ["name": $0.split(separator: "/").last!, "cTag": "\(tags[$0]!)", "file": [:]] }]
            if inside.count > from + 2 { answer["@odata.nextLink"] = "https://graph.microsoft.com\(request.url.path)?skip=\(from + 2)" }
            return json(answer)
        case ("GET", "/content"): return files[file].map { CloudResponse(status: 200, body: $0) } ?? CloudResponse(status: 404)
        case ("PUT", "/content"):
            if isFull { return CloudResponse(status: 507) }
            save(request.body!, at: file)
            return json(["name": file], status: 201)
        case ("POST", "/createUploadSession"):
            if isFull { return CloudResponse(status: 507) }
            sessions["1"] = (file, Data())
            return json(["uploadUrl": "https://upload.example/1"])
        case ("DELETE", ""): return CloudResponse(status: files.removeValue(forKey: file) == nil ? 404 : 204)
        default: return CloudResponse(status: 400)
        }
    }

    private func save(_ data: Data, at path: String) {
        revision += 1
        files[path] = data
        tags[path] = revision
    }
}

/// As Nextcloud answers: folders must be there first, names come escaped,
/// and a folder lists itself.
private final class FakeWebDAV: FakeService, @unchecked Sendable {
    var folders: Set<String> = ["/dav"]
    var tags: [String: Int] = [:]
    override func needsSignIn(_ request: CloudRequest) -> Bool { false }

    override func answer(_ request: CloudRequest) -> CloudResponse {
        guard request.headers["Authorization"] == "Basic \(Data("ann:secret".utf8).base64EncodedString())" else { return CloudResponse(status: 401) }
        var path = request.url.path
        while path.count > 1, path.hasSuffix("/") { path.removeLast() }
        let parent = String(path[..<path.lastIndex(of: "/")!])
        switch request.method {
        case "MKCOL":
            if folders.contains(path) { return CloudResponse(status: 405) }
            guard folders.contains(parent) else { return CloudResponse(status: 409) }
            folders.insert(path)
            return CloudResponse(status: 201)
        case "PUT":
            guard folders.contains(parent) else { return CloudResponse(status: 409) }
            if isFull { return CloudResponse(status: 507) }
            revision += 1
            files[path] = request.body!
            tags[path] = revision
            return CloudResponse(status: 201)
        case "GET": return files[path].map { CloudResponse(status: 200, body: $0) } ?? CloudResponse(status: 404)
        case "DELETE": return CloudResponse(status: files.removeValue(forKey: path) == nil ? 404 : 204)
        case "PROPFIND":
            guard folders.contains(path), request.headers["Depth"] == "1" else { return CloudResponse(status: 404) }
            // Every byte that is not a letter, a digit or a slash, as strict
            // servers do.
            func escaped(_ path: String) -> String { path.addingPercentEncoding(withAllowedCharacters: CharacterSet(charactersIn: "/").union(.alphanumerics.intersection(CharacterSet(charactersIn: "\0"..."~"))))! }
            var xml = "<?xml version=\"1.0\"?><d:multistatus xmlns:d=\"DAV:\" xmlns:oc=\"http://owncloud.org/ns\">"
            for folder in folders where folder == path || folder.hasPrefix(path + "/") {
                xml += "<d:response><d:href>\(escaped(folder))/</d:href><d:propstat><d:prop><d:resourcetype><d:collection/></d:resourcetype></d:prop></d:propstat></d:response>"
            }
            for file in files.keys where file.hasPrefix(path + "/") && !file.dropFirst(path.count + 1).contains("/") {
                xml += "<d:response><d:href>\(escaped(file))</d:href><d:propstat><d:prop><d:getetag>&quot;\(tags[file]!)&quot;</d:getetag><d:resourcetype/></d:prop></d:propstat></d:response>"
            }
            return CloudResponse(status: 207, body: Data((xml + "</d:multistatus>").utf8))
        default: return CloudResponse(status: 400)
        }
    }
}

@Suite("Cloud services")
struct CloudServiceTests {
    enum Service: String, CaseIterable, CustomTestStringConvertible {
        case googleDrive, dropbox, oneDrive, webDAV
        var testDescription: String { rawValue }
    }

    private func signedIn(_ service: Service) throws -> (FakeService, () -> any CloudStorage, FakeSecrets) {
        let secrets = FakeSecrets()
        try secrets.save(Data("refresh-0".utf8), named: "s.refresh")
        func account(_ signIn: CloudSignIn, _ fake: FakeService) -> CloudAccount {
            CloudAccount(signIn, secrets: secrets, service: "s", transport: fake)
        }
        switch service {
        case .googleDrive:
            let fake = FakeDrive()
            return (fake, { GoogleDriveStorage(account: account(.googleDrive(clientID: "1.apps.googleusercontent.com"), fake)) }, secrets)
        case .dropbox:
            let fake = FakeDropbox()
            return (fake, { DropboxStorage(account: account(.dropbox(appKey: "key"), fake)) }, secrets)
        case .oneDrive:
            let fake = FakeOneDrive()
            return (fake, { OneDriveStorage(account: account(.oneDrive(clientID: "c", redirect: "msauth.app://auth"), fake)) }, secrets)
        case .webDAV:
            let fake = FakeWebDAV()
            let login = try #require(WebDAVStorage.Login(address: "cloud.example/dav/", user: "ann", password: "secret"))
            return (fake, { WebDAVStorage(login, transport: fake) }, secrets)
        }
    }

    @Test("Each service lists, reads, replaces and deletes, and another iPad sees it", arguments: Service.allCases)
    func keepsFiles(_ service: Service) async throws {
        let (_, make, _) = try signedIn(service)
        try await Self.exercise(make(), make())
    }

    @Test("A picked folder does the same")
    func pickedFolder() async throws {
        let scratch = try Scratch("cloud-folder")
        try await Self.exercise(FolderStorage(folder: scratch.root), FolderStorage(folder: scratch.root))
        #expect(FileManager.default.fileExists(atPath: scratch.root.appendingPathComponent("TuberNotes/TuberNotes.json").path))
        // Picked again one level down, it is the same folder.
        let inside = FolderStorage(folder: scratch.root.appendingPathComponent("TuberNotes"))
        #expect(try await inside.read("TuberNotes.json") == Data("about".utf8))
    }

    private static func exercise(_ one: any CloudStorage, _ other: any CloudStorage) async throws {
        #expect(try await one.list("Devices").isEmpty)
        await #expect(throws: CloudFault.missing("TuberNotes.json")) { try await one.read("TuberNotes.json") }
        try await one.write(Data("about".utf8), to: "TuberNotes.json")
        let names = (0..<5).map { "Notes-\($0).1.2" }
        for name in names { try await one.write(Data(name.utf8), to: "Notes/device/\(name)") }
        #expect(try await Set(other.list("Notes/device").map(\.name)) == Set(names))
        #expect(try await other.read("TuberNotes.json") == Data("about".utf8))
        let before = try await other.list("Notes/device").first { $0.name == names[2] }?.tag
        try await one.write(Data("changed".utf8), to: "Notes/device/\(names[2])")
        #expect(try await other.list("Notes/device").count == 5, "a replaced file is one file")
        #expect(try await other.list("Notes/device").first { $0.name == names[2] }?.tag != before)
        #expect(try await other.read("Notes/device/\(names[2])") == Data("changed".utf8))
        try await one.delete("Notes/device/\(names[0])")
        try await one.delete("Notes/device/\(names[0])")
        await #expect(throws: CloudFault.missing("Notes/device/\(names[0])")) { try await other.read("Notes/device/\(names[0])") }
        try await one.write(Data("again".utf8), to: "Notes/device/\(names[0])")
        #expect(try await other.read("Notes/device/\(names[0])") == Data("again".utf8))
        // A PDF copy is named by the person.
        for name in ["PDF/L'été à \u{65E5}\u{672C}/Ann's notes & 50+ more \u{1F4D3}.pdf", "PDF/L'été à \u{65E5}\u{672C}/Plain.pdf"] {
            try await one.write(Data(name.utf8), to: name)
            #expect(try await other.read(name) == Data(name.utf8))
        }
        #expect(try await other.list("PDF/L'été à \u{65E5}\u{672C}").count == 2, "one folder, found again by its name")
        // A PDF past every service's limit for one plain request but Dropbox's.
        var large = Data(count: 11 * 1024 * 1024 + 7)
        large[large.count - 1] = 9
        try await one.write(large, to: "Files/device/large")
        #expect(try await other.read("Files/device/large") == large)
    }

    @Test("A file too long for one Dropbox request goes up in pieces it takes")
    func dropboxPieces() async throws {
        let (fake, make, _) = try signedIn(.dropbox)
        var large = Data(count: 257 * 1024 * 1024)
        large[large.count - 1] = 9
        try await make().write(large, to: "Files/device/large")
        #expect(fake.files["Files/device/large"]?.count == large.count && fake.files["Files/device/large"]?.last == 9)
    }

    @Test("An hour-old token is renewed once, and a withdrawn sign-in says so", arguments: [Service.googleDrive, .dropbox, .oneDrive])
    func signInEnds(_ service: Service) async throws {
        let (fake, make, secrets) = try signedIn(service)
        let storage = make()
        try await storage.write(Data("a".utf8), to: "TuberNotes.json")
        #expect(fake.refreshes == 1)
        fake.lock.withLock { fake.tokens = [] }
        #expect(try await storage.read("TuberNotes.json") == Data("a".utf8))
        #expect(fake.refreshes == 2)
        #expect(secrets.secret(named: "s.refresh") == Data("refresh-2".utf8), "the newest one is the good one")
        fake.lock.withLock { (fake.tokens, fake.refuseRefresh) = ([], true) }
        await #expect(throws: CloudFault.signedOut) { try await storage.read("TuberNotes.json") }
    }

    @Test("Full storage says it is full, and a busy service is asked again", arguments: Service.allCases)
    func fullAndBusy(_ service: Service) async throws {
        let (fake, make, _) = try signedIn(service)
        let storage = make()
        fake.lock.withLock { fake.busy = 1 }
        try await storage.write(Data("a".utf8), to: "TuberNotes.json")
        fake.lock.withLock { fake.isFull = true }
        await #expect(throws: CloudFault.full) { try await storage.write(Data("b".utf8), to: "TuberNotes.json") }
    }

    @Test("A sign-in sends a hashed secret of its own and takes back only its own reply")
    func signInIsBound() async throws {
        let fake = FakeDropbox()
        let secrets = FakeSecrets()
        let signIn = CloudSignIn.googleDrive(clientID: "1.apps.googleusercontent.com")
        #expect(signIn.redirect == "com.googleusercontent.apps.1:/oauth2redirect" && signIn.callbackScheme == "com.googleusercontent.apps.1")
        let account = CloudAccount(signIn, secrets: secrets, service: "s", transport: fake)
        let attempt = signIn.attempt()
        let sent = fake.query(CloudRequest("GET", attempt.page))
        let hashed = Data(SHA256.hash(data: Data(attempt.verifier.utf8))).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        #expect(sent["code_challenge"] == hashed && sent["code_challenge_method"] == "S256")
        #expect(sent["scope"] == "https://www.googleapis.com/auth/drive.file")
        #expect(!attempt.page.absoluteString.contains(attempt.verifier))
        await #expect(throws: CloudFault.self) { try await account.finish(attempt, URL(string: "x:/r?code=1&state=other")!) }
        await #expect(throws: CloudFault.signedOut) { try await account.finish(attempt, URL(string: "x:/r?error=denied&state=\(attempt.state)")!) }
        #expect(!account.isSignedIn && fake.seen.isEmpty)
        try await account.finish(attempt, URL(string: "x:/r?code=1&state=\(attempt.state)")!)
        #expect(account.isSignedIn)
        await account.signOut()
        #expect(!account.isSignedIn)
    }

    @Test("A WebDAV password goes to an https address or nowhere")
    func webDAVIsEncrypted() {
        for address in ["http://cloud.example/dav", "ftp://cloud.example", "", "https://", "https://a:b@cloud.example/"] {
            #expect(WebDAVStorage.Login(address: address, user: "a", password: "b") == nil, "\(address)")
        }
    }
}
