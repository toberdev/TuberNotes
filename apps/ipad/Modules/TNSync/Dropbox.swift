import Foundation

/// The app's own folder in the person's Dropbox, Apps/TuberNotes, which is
/// all an app registered for it can see.
package struct DropboxStorage: CloudStorage {
    private let account: CloudAccount
    /// The most `files/upload` takes, and the size a longer one is sent in:
    /// a multiple of 4 MiB, as every piece but the last must be.
    private static let piece = 128 * 1024 * 1024

    package init(account: CloudAccount) { self.account = account }

    package func list(_ folder: String) async throws -> [CloudFile] {
        var found: [CloudFile] = []
        var response = try await call("list_folder", ["path": "/\(folder)", "limit": 2000])
        while true {
            if isMissing(response) { return [] }
            let json = try good(response).json()
            for entry in json["entries"] as? [[String: Any]] ?? [] where entry[".tag"] as? String == "file" {
                if let name = entry["name"] as? String { found.append(CloudFile(name: name, tag: entry["rev"] as? String)) }
            }
            guard json["has_more"] as? Bool == true, let cursor = json["cursor"] as? String else { return found }
            response = try await call("list_folder/continue", ["cursor": cursor])
        }
    }

    package func read(_ path: String) async throws -> Data {
        let response = try await content("download", ["path": "/\(path)"], nil)
        if isMissing(response) { throw CloudFault.missing(path) }
        return try good(response).body
    }

    package func write(_ data: Data, to path: String) async throws {
        let commit: [String: Any] = ["path": "/\(path)", "mode": "overwrite", "mute": true]
        guard data.count > Self.piece else {
            _ = try good(try await content("upload", commit, data))
            return
        }
        let first = data.prefix(Self.piece)
        let started = try good(try await content("upload_session/start", ["close": false], Data(first))).json()
        guard let session = started["session_id"] as? String else { throw CloudFault.refused("an upload with no session") }
        var at = first.count
        while data.count - at > Self.piece {
            let next = data.dropFirst(at).prefix(Self.piece)
            _ = try good(try await content("upload_session/append_v2", ["cursor": ["session_id": session, "offset": at], "close": false], Data(next)))
            at += next.count
        }
        _ = try good(try await content(
            "upload_session/finish", ["cursor": ["session_id": session, "offset": at], "commit": commit], Data(data.dropFirst(at))
        ))
    }

    package func delete(_ path: String) async throws {
        let response = try await call("delete_v2", ["path": "/\(path)"])
        if !isMissing(response) { _ = try good(response) }
    }

    private func call(_ name: String, _ argument: [String: Any]) async throws -> CloudResponse {
        try await account.send(CloudRequest(
            "POST", URL(string: "https://api.dropboxapi.com/2/files/\(name)")!, headers: ["Content-Type": "application/json"],
            body: try JSONSerialization.data(withJSONObject: argument)
        ))
    }

    private func content(_ name: String, _ argument: [String: Any], _ body: Data?) async throws -> CloudResponse {
        // A header is plain ASCII, and a PDF copy is named by the person.
        let argument = String(decoding: try JSONSerialization.data(withJSONObject: argument, options: [.sortedKeys, .withoutEscapingSlashes]), as: UTF8.self)
            .utf16.map { $0 < 0x7F ? String(UnicodeScalar(UInt8($0))) : String(format: "\\u%04x", $0) }.joined()
        var headers = ["Dropbox-API-Arg": argument]
        if body != nil { headers["Content-Type"] = "application/octet-stream" }
        return try await account.send(CloudRequest("POST", URL(string: "https://content.dropboxapi.com/2/files/\(name)")!, headers: headers, body: body))
    }

    private func says(_ word: String, _ response: CloudResponse) -> Bool {
        response.status == 409 && String(decoding: response.body, as: UTF8.self).contains(word)
    }

    private func isMissing(_ response: CloudResponse) -> Bool { says("not_found", response) }

    private func good(_ response: CloudResponse) throws -> CloudResponse {
        guard !says("insufficient_space", response) else { throw CloudFault.full }
        guard response.isGood else { throw response.refusal }
        return response
    }
}
