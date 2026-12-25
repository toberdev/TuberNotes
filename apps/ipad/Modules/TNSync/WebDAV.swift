import Foundation

/// A folder on a WebDAV server, as Nextcloud, ownCloud and most home
/// storage offers: an address, a name and a password.
package actor WebDAVStorage: CloudStorage {
    package struct Login: Codable, Sendable, Equatable {
        package let address: URL
        package let user: String
        package let password: String

        /// `nil` for anything but an https address: the password goes with
        /// every request.
        package init?(address: String, user: String, password: String) {
            let typed = address.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let url = URL(string: typed.contains("://") ? typed : "https://\(typed)"), url.scheme?.lowercased() == "https",
                  url.host?.isEmpty == false, url.user == nil, url.query == nil, url.fragment == nil else { return nil }
            self.address = url
            self.user = user
            self.password = password
        }
    }

    private let transport: any CloudTransport
    private let base: String
    private let authorization: String
    private var made: Set<String> = []

    package init(_ login: Login, transport: any CloudTransport) {
        self.transport = transport
        var base = login.address.absoluteString
        while base.hasSuffix("/") { base.removeLast() }
        self.base = "\(base)/TuberNotes"
        authorization = "Basic \(Data("\(login.user):\(login.password)".utf8).base64EncodedString())"
    }

    private func address(_ path: String) -> URL {
        let path = path.split(separator: "/").map { CloudRequest.encode(String($0)) }.joined(separator: "/")
        return URL(string: path.isEmpty ? "\(base)/" : "\(base)/\(path)")!
    }

    private func send(_ method: String, _ path: String, _ headers: [String: String] = [:], _ body: Data? = nil) async throws -> CloudResponse {
        var headers = headers
        headers["Authorization"] = authorization
        let response = try await transport.sendPatiently(CloudRequest(method, address(path), headers: headers, body: body))
        if response.status == 401 || response.status == 403 { throw CloudFault.signedOut }
        if response.status == 507 { throw CloudFault.full }
        return response
    }

    package func list(_ folder: String) async throws -> [CloudFile] {
        let ask = Data(#"<?xml version="1.0"?><d:propfind xmlns:d="DAV:"><d:prop><d:getetag/><d:getlastmodified/><d:resourcetype/></d:prop></d:propfind>"#.utf8)
        let response = try await send("PROPFIND", "\(folder)/", ["Depth": "1", "Content-Type": "application/xml"], ask)
        if response.status == 404 { return [] }
        guard response.isGood else { throw response.refusal }
        return try WebDAVListing.read(response.body)
    }

    package func read(_ path: String) async throws -> Data {
        let response = try await send("GET", path)
        if response.status == 404 { throw CloudFault.missing(path) }
        guard response.isGood else { throw response.refusal }
        return response.body
    }

    package func write(_ data: Data, to path: String) async throws {
        try await makeFolders(above: path)
        var response = try await send("PUT", path, ["Content-Type": "application/octet-stream"], data)
        if response.status == 404 || response.status == 409 {
            // Its folder went since it was made.
            made = []
            try await makeFolders(above: path)
            response = try await send("PUT", path, ["Content-Type": "application/octet-stream"], data)
        }
        guard response.isGood else { throw response.refusal }
    }

    package func delete(_ path: String) async throws {
        let response = try await send("DELETE", path)
        guard response.isGood || response.status == 404 else { throw response.refusal }
    }

    private func makeFolders(above path: String) async throws {
        var folder = ""
        for name in [""] + path.split(separator: "/").dropLast().map(String.init) {
            folder += folder.isEmpty ? name : "/\(name)"
            guard !made.contains(folder) else { continue }
            let response = try await send("MKCOL", "\(folder)/")
            // 405 is a folder that is there already.
            guard response.isGood || response.status == 405 else { throw response.refusal }
            made.insert(folder)
        }
    }
}

/// The files in a `PROPFIND` answer; the folder itself and folders in it are
/// left out.
private final class WebDAVListing: NSObject, XMLParserDelegate {
    private var files: [CloudFile] = []
    private var text = ""
    private var href = "", etag = "", modified = "", isFolder = false

    static func read(_ data: Data) throws -> [CloudFile] {
        let listing = WebDAVListing()
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = true
        parser.shouldResolveExternalEntities = false
        parser.delegate = listing
        guard parser.parse() else { throw CloudFault.refused("a list that is not XML") }
        return listing.files
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String]) {
        text = ""
        if name == "response" { (href, etag, modified, isFolder) = ("", "", "", false) }
        if name == "collection" { isFolder = true }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        switch name {
        case "href": href = value
        case "getetag": etag = value
        case "getlastmodified": modified = value
        case "response" where !isFolder && !href.hasSuffix("/"):
            guard let last = href.split(separator: "/").last, let file = String(last).removingPercentEncoding else { break }
            files.append(CloudFile(name: file, tag: etag.isEmpty ? (modified.isEmpty ? nil : modified) : etag))
        default: break
        }
        text = ""
    }
}
