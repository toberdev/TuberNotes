import Foundation

/// The app's own folder in a personal OneDrive, Apps/TuberNotes.
package struct OneDriveStorage: CloudStorage {
    private let account: CloudAccount
    private static let root = "https://graph.microsoft.com/v1.0/me/drive/special/approot"
    /// Above this a file goes up in pieces, each a multiple of 320 KiB.
    private static let small = 10 * 1024 * 1024
    private static let piece = 32 * 320 * 1024

    package init(account: CloudAccount) { self.account = account }

    private func address(_ path: String, _ rest: String = "") -> URL {
        let path = path.split(separator: "/").map { CloudRequest.encode(String($0)) }.joined(separator: "/")
        return URL(string: path.isEmpty ? "\(Self.root)\(rest)" : "\(Self.root):/\(path):\(rest)")!
    }

    package func list(_ folder: String) async throws -> [CloudFile] {
        var found: [CloudFile] = []
        var next: URL? = address(folder, "/children?$select=name,cTag,file&$top=1000")
        while let page = next {
            let response = try await account.send(CloudRequest("GET", page))
            if response.status == 404 { return [] }
            let json = try good(response).json()
            for item in json["value"] as? [[String: Any]] ?? [] where item["file"] != nil {
                if let name = item["name"] as? String { found.append(CloudFile(name: name, tag: item["cTag"] as? String)) }
            }
            next = (json["@odata.nextLink"] as? String).flatMap(URL.init(string:))
            // The sign-in goes to Microsoft and nowhere a page points.
            if let next, next.host != page.host { throw CloudFault.refused("a list that goes on elsewhere") }
        }
        return found
    }

    package func read(_ path: String) async throws -> Data {
        let response = try await account.send(CloudRequest("GET", address(path, "/content")))
        if response.status == 404 { throw CloudFault.missing(path) }
        return try good(response).body
    }

    package func write(_ data: Data, to path: String) async throws {
        guard data.count > Self.small else {
            _ = try good(try await account.send(CloudRequest(
                "PUT", address(path, "/content"), headers: ["Content-Type": "application/octet-stream"], body: data
            )))
            return
        }
        let body = try JSONSerialization.data(withJSONObject: ["item": ["@microsoft.graph.conflictBehavior": "replace"]])
        let session = try good(try await account.send(CloudRequest(
            "POST", address(path, "/createUploadSession"), headers: ["Content-Type": "application/json"], body: body
        ))).json()
        guard let upload = (session["uploadUrl"] as? String).flatMap(URL.init(string:)) else {
            throw CloudFault.refused("an upload with no address")
        }
        var at = 0
        while at < data.count {
            let piece = Data(data.dropFirst(at).prefix(Self.piece))
            // The address is its own leave: Microsoft says to send no other.
            _ = try good(try await account.sendUnsigned(CloudRequest(
                "PUT", upload, headers: ["Content-Range": "bytes \(at)-\(at + piece.count - 1)/\(data.count)"], body: piece
            )))
            at += piece.count
        }
    }

    package func delete(_ path: String) async throws {
        let response = try await account.send(CloudRequest("DELETE", address(path)))
        if response.status != 404 { _ = try good(response) }
    }

    private func good(_ response: CloudResponse) throws -> CloudResponse {
        if response.status == 507 { throw CloudFault.full }
        guard response.isGood else { throw response.refusal }
        return response
    }
}
