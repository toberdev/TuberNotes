import Foundation

package struct CloudRequest: Sendable, Equatable {
    package var method: String
    package var url: URL
    package var headers: [String: String]
    package var body: Data?

    package init(_ method: String, _ url: URL, headers: [String: String] = [:], body: Data? = nil) {
        self.method = method
        self.url = url
        self.headers = headers
        self.body = body
    }

    static func form(_ url: URL, _ fields: [(String, String)]) -> CloudRequest {
        let body = fields.map { "\(encode($0.0))=\(encode($0.1))" }.joined(separator: "&")
        return CloudRequest("POST", url, headers: ["Content-Type": "application/x-www-form-urlencoded"], body: Data(body.utf8))
    }

    /// Everything but RFC 3986's unreserved characters, so nothing in a
    /// value is read as part of the address around it.
    static func encode(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: unreserved) ?? value
    }

    private static let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
}

package struct CloudResponse: Sendable {
    package let status: Int
    /// Lowercased names.
    package let headers: [String: String]
    package let body: Data

    package init(status: Int, headers: [String: String] = [:], body: Data = Data()) {
        self.status = status
        self.headers = headers
        self.body = body
    }

    var isGood: Bool { (200..<300).contains(status) }

    func json() throws -> [String: Any] {
        guard let object = try? JSONSerialization.jsonObject(with: body) as? [String: Any] else {
            throw CloudFault.refused("HTTP \(status), and not JSON")
        }
        return object
    }

    /// What to say in the log: the service's words, cut short. Never a
    /// request's, which carries the sign-in.
    var refusal: CloudFault { .refused("HTTP \(status): \(String(decoding: body.prefix(300), as: UTF8.self))") }
}

/// The cloud's door out of the process, so a test hands a service a script.
package protocol CloudTransport: Sendable {
    /// Throws `CloudFault.offline` when the host was never reached.
    func send(_ request: CloudRequest) async throws -> CloudResponse
}

extension CloudTransport {
    /// Sends, and again after a wait when the service is busy or the network
    /// blinks. Every request TuberNotes makes may be made twice.
    func sendPatiently(_ request: CloudRequest, wait: @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }) async throws -> CloudResponse {
        var pause = 1.0
        for _ in 0..<4 {
            let response: CloudResponse
            do { response = try await send(request) } catch CloudFault.offline {
                try await wait(.seconds(pause))
                pause *= 2
                continue
            }
            let isBusy = response.status == 429 || response.status == 408 || (500...504).contains(response.status)
                || (response.status == 403 && String(decoding: response.body, as: UTF8.self).contains("ateLimitExceeded"))
            guard isBusy else { return response }
            let asked = response.headers["retry-after"].flatMap(Double.init) ?? pause
            try await wait(.seconds(min(max(asked, pause), 30)))
            pause *= 2
        }
        return try await send(request)
    }
}

/// The one file here that names `URLSession` (`Docs/Contract.md`,
/// *Structure*). An ephemeral session: nothing a request carried is kept on
/// disk by the system.
package final class URLSessionCloudTransport: NSObject, CloudTransport, URLSessionTaskDelegate {
    private let session: URLSession

    /// `allowsCellular` false keeps a backup to Wi-Fi and wired networks.
    package init(allowsCellular: Bool = true) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.waitsForConnectivity = false
        configuration.allowsCellularAccess = allowsCellular
        configuration.timeoutIntervalForRequest = 60
        session = URLSession(configuration: configuration)
    }

    package func send(_ request: CloudRequest) async throws -> CloudResponse {
        guard request.url.scheme == "https" else { throw CloudFault.refused("the address is not https") }
        var made = URLRequest(url: request.url)
        made.httpMethod = request.method
        for (name, value) in request.headers { made.setValue(value, forHTTPHeaderField: name) }
        let data: Data, response: URLResponse
        do {
            if let body = request.body {
                (data, response) = try await session.upload(for: made, from: body, delegate: self)
            } else {
                (data, response) = try await session.data(for: made, delegate: self)
            }
        } catch let error as URLError where error.code == .cancelled { throw CancellationError() } catch { throw CloudFault.offline }
        guard let http = response as? HTTPURLResponse else { throw CloudFault.refused("the reply was not HTTP") }
        var headers: [String: String] = [:]
        for (name, value) in http.allHeaderFields {
            if let name = name as? String, let value = value as? String { headers[name.lowercased()] = value }
        }
        return CloudResponse(status: http.statusCode, headers: headers, body: data)
    }

    /// A download may be handed on to another host. The sign-in is not.
    package func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest
    ) async -> URLRequest? {
        guard request.url?.scheme == "https" else { return nil }
        guard request.url?.host != task.originalRequest?.url?.host else { return request }
        var onward = request
        onward.setValue(nil, forHTTPHeaderField: "Authorization")
        return onward
    }
}
