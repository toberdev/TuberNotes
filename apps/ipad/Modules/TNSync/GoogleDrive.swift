import Foundation

/// A folder named TuberNotes in the person's Drive. The app may open only
/// what it made (`drive.file`), so nothing else there is in its reach.
///
/// Drive finds things by identity, not by path, and lets two share a name,
/// which a request whose reply was lost can make. Of two folders the older
/// is the one, and of two files the one changed last: every iPad picks the
/// same.
package actor GoogleDriveStorage: CloudStorage {
    private let account: CloudAccount
    private var folders: [String: String] = [:]
    /// Each folder's files, listed once and kept up as this iPad writes.
    private var files: [String: [String: (id: String, tag: String?)]] = [:]
    /// The most one request may carry with its description.
    private static let small = 5 * 1024 * 1024
    private static let api = "https://www.googleapis.com/drive/v3/files"
    private static let uploads = "https://www.googleapis.com/upload/drive/v3/files"
    private static let folderType = "application/vnd.google-apps.folder"

    package init(account: CloudAccount) { self.account = account }

    package func list(_ folder: String) async throws -> [CloudFile] {
        try await load(folder).map { CloudFile(name: $0.key, tag: $0.value.tag) }
    }

    package func read(_ path: String) async throws -> Data {
        guard let id = try await file(path)?.id else { throw CloudFault.missing(path) }
        let response = try await account.send(CloudRequest("GET", URL(string: "\(Self.api)/\(id)?alt=media")!))
        if response.status == 404 {
            files[Self.split(path).folder] = nil
            throw CloudFault.missing(path)
        }
        return try good(response).body
    }

    package func write(_ data: Data, to path: String) async throws {
        let (folder, name) = Self.split(path)
        if let id = try await file(path, writing: true)?.id {
            if try await upload(data, method: "PATCH", to: "\(Self.uploads)/\(id)", describedBy: [:], folder, name) { return }
            files[folder] = nil
        }
        let parent = try await identity(of: folder, making: true)!
        _ = try await upload(data, method: "POST", to: Self.uploads, describedBy: ["name": name, "parents": [parent]], folder, name)
    }

    package func delete(_ path: String) async throws {
        guard let id = try await file(path)?.id else { return }
        let response = try await account.send(CloudRequest("DELETE", URL(string: "\(Self.api)/\(id)")!))
        guard response.isGood || response.status == 404 else { throw fault(response) }
        let (folder, name) = Self.split(path)
        files[folder]?[name] = nil
    }

    /// Answers false when the file to replace is no longer there.
    private func upload(
        _ data: Data, method: String, to address: String, describedBy about: [String: Any], _ folder: String, _ name: String
    ) async throws -> Bool {
        let about = try JSONSerialization.data(withJSONObject: about)
        let fields = "fields=id,headRevisionId"
        let response: CloudResponse
        if data.count <= Self.small {
            let edge = "TuberNotes-\(UUID().uuidString)"
            var body = Data("--\(edge)\r\nContent-Type: application/json; charset=UTF-8\r\n\r\n".utf8)
            body += about
            body += Data("\r\n--\(edge)\r\nContent-Type: application/octet-stream\r\n\r\n".utf8)
            body += data
            body += Data("\r\n--\(edge)--\r\n".utf8)
            response = try await account.send(CloudRequest(
                method, URL(string: "\(address)?uploadType=multipart&\(fields)")!,
                headers: ["Content-Type": "multipart/related; boundary=\(edge)"], body: body
            ))
        } else {
            let start = try await account.send(CloudRequest(
                method, URL(string: "\(address)?uploadType=resumable&\(fields)")!,
                headers: [
                    "Content-Type": "application/json; charset=UTF-8", "X-Upload-Content-Type": "application/octet-stream",
                    "X-Upload-Content-Length": "\(data.count)",
                ], body: about
            ))
            if start.status == 404, method == "PATCH" { return false }
            guard let next = try good(start).headers["location"].flatMap(URL.init(string:)) else {
                throw CloudFault.refused("an upload with no address")
            }
            response = try await account.send(CloudRequest("PUT", next, headers: ["Content-Type": "application/octet-stream"], body: data))
        }
        if response.status == 404, method == "PATCH" { return false }
        let json = try good(response).json()
        guard let id = json["id"] as? String else { throw CloudFault.refused("a file with no identity") }
        files[folder]?[name] = (id, json["headRevisionId"] as? String)
        return true
    }

    // MARK: Finding

    private static func split(_ path: String) -> (folder: String, name: String) {
        guard let slash = path.lastIndex(of: "/") else { return ("", path) }
        return (String(path[..<slash]), String(path[path.index(after: slash)...]))
    }

    /// The file, from the list as it is held, and from a fresh one before
    /// answering that there is none. A folder this iPad is writing to is its
    /// own, so there the list it holds is enough.
    private func file(_ path: String, writing: Bool = false) async throws -> (id: String, tag: String?)? {
        let (folder, name) = Self.split(path)
        if let found = files[folder]?[name] { return found }
        if writing, !folder.isEmpty, files[folder] != nil { return nil }
        return try await load(folder)[name]
    }

    @discardableResult
    private func load(_ folder: String) async throws -> [String: (id: String, tag: String?)] {
        guard let id = try await identity(of: folder, making: false) else {
            files[folder] = [:]
            return [:]
        }
        var found: [String: (id: String, tag: String?)] = [:]
        for file in try await query("'\(id)' in parents and mimeType != '\(Self.folderType)' and trashed = false", by: "modifiedTime desc") {
            guard let name = file["name"] as? String, let id = file["id"] as? String, found[name] == nil else { continue }
            found[name] = (id, file["headRevisionId"] as? String)
        }
        files[folder] = found
        return found
    }

    private func identity(of folder: String, making: Bool) async throws -> String? {
        if let id = folders[folder] { return id }
        let parent: String, name: String
        if folder.isEmpty { (parent, name) = ("root", "TuberNotes") } else {
            let (above, last) = Self.split(folder)
            guard let id = try await identity(of: above, making: making) else { return nil }
            (parent, name) = (id, last)
        }
        // A PDF copy's folder is named by the person, so its quotes are not
        // the query's.
        let quoted = name.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "'", with: "\\'")
        let found = try await query("name = '\(quoted)' and '\(parent)' in parents and mimeType = '\(Self.folderType)' and trashed = false", by: "createdTime")
        if let id = found.first?["id"] as? String {
            folders[folder] = id
            return id
        }
        guard making else { return nil }
        let body = try JSONSerialization.data(withJSONObject: ["name": name, "parents": [parent], "mimeType": Self.folderType])
        let made = try good(try await account.send(CloudRequest(
            "POST", URL(string: "\(Self.api)?fields=id")!, headers: ["Content-Type": "application/json; charset=UTF-8"], body: body
        ))).json()
        guard let id = made["id"] as? String else { throw CloudFault.refused("a folder with no identity") }
        folders[folder] = id
        return id
    }

    /// All pages.
    private func query(_ query: String, by order: String) async throws -> [[String: Any]] {
        var found: [[String: Any]] = []
        var page: String?
        repeat {
            var address = "\(Self.api)?q=\(CloudRequest.encode(query))&orderBy=\(CloudRequest.encode(order))&pageSize=1000&fields=nextPageToken,files(id,name,headRevisionId)"
            if let page { address += "&pageToken=\(CloudRequest.encode(page))" }
            let json = try good(try await account.send(CloudRequest("GET", URL(string: address)!))).json()
            found += json["files"] as? [[String: Any]] ?? []
            page = json["nextPageToken"] as? String
        } while page != nil
        return found
    }

    private func good(_ response: CloudResponse) throws -> CloudResponse {
        guard response.isGood else { throw fault(response) }
        return response
    }

    private func fault(_ response: CloudResponse) -> CloudFault {
        String(decoding: response.body, as: UTF8.self).contains("storageQuotaExceeded") ? .full : response.refusal
    }
}
