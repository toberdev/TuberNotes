import Foundation

/// One HTTPS request, as a provider or the ChatGPT sign-in builds it.
package struct HTTPRequest: Sendable, Equatable {
    package enum Method: String, Sendable {
        case get = "GET"
        case post = "POST"
    }

    package let method: Method
    package let url: URL
    package let headers: [String: String]
    package let body: Data

    package init(_ method: Method = .post, url: URL, headers: [String: String], body: Data = Data()) {
        self.method = method
        self.url = url
        self.headers = headers
        self.body = body
    }

    /// A form post, as OAuth's token and revocation endpoints read one:
    /// each name and value percent-encoded, in the order given.
    package static func form(_ url: URL, _ fields: KeyValuePairs<String, String>) -> HTTPRequest {
        let body = fields.map { "\(FormEncoding.encode($0.key))=\(FormEncoding.encode($0.value))" }.joined(separator: "&")
        return HTTPRequest(
            url: url,
            headers: ["content-type": "application/x-www-form-urlencoded", "accept": "application/json"],
            body: Data(body.utf8)
        )
    }
}

/// Percent-encoding for a query or a form: everything but RFC 3986's
/// unreserved characters, so a `+`, a `/` or a space in a value is never
/// read as anything else.
package enum FormEncoding {
    private static let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")

    package static func encode(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: unreserved) ?? value
    }
}

/// What came back: the status and headers at once, then the body line by
/// line as it arrives, blank lines kept.
package struct HTTPResponse: Sendable {
    package let status: Int
    /// Lowercased names.
    package let headers: [String: String]
    package let lines: AsyncThrowingStream<String, any Error>

    package init(status: Int, headers: [String: String], lines: AsyncThrowingStream<String, any Error>) {
        self.status = status
        self.headers = headers
        self.lines = lines
    }

    /// The whole body, its lines joined, up to `limit` bytes: a short JSON
    /// reply read at once. A body that breaks off is what came of it.
    package func text(limit: Int = 65_536) async -> String {
        var text = ""
        do {
            for try await line in lines {
                if !text.isEmpty { text += "\n" }
                text += line
                if text.utf8.count >= limit { break }
            }
        } catch {}
        return text
    }
}

/// The door out of the process. A provider is handed one, so a test hands
/// it a script and no request leaves the machine.
package protocol HTTPTransport: Sendable {
    /// Sends `request`. Throws `AskFailure.offline` when it never reached
    /// the host. Cancelling the calling task cancels the request.
    func send(_ request: HTTPRequest) async throws -> HTTPResponse
}

/// The one file that names `URLSession` (`Docs/Contract.md`, *Structure*).
///
/// An ephemeral session: no cookies, no cache, no credential store, so
/// nothing a request carried is kept on disk by the system on the app's
/// behalf. A key or a token rides in a header or a form body, never in a
/// URL.
package struct URLSessionTransport: HTTPTransport {
    private let session: URLSession

    package init() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.waitsForConnectivity = false
        // A long answer streams for minutes; the timeout is between bytes.
        configuration.timeoutIntervalForRequest = 120
        session = URLSession(configuration: configuration)
    }

    package func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        var urlRequest = URLRequest(url: request.url)
        urlRequest.httpMethod = request.method.rawValue
        if request.method == .post { urlRequest.httpBody = request.body }
        for (name, value) in request.headers { urlRequest.setValue(value, forHTTPHeaderField: name) }
        let bytes: URLSession.AsyncBytes, response: URLResponse
        do {
            (bytes, response) = try await session.bytes(for: urlRequest)
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch {
            throw AskFailure.offline
        }
        guard let http = response as? HTTPURLResponse else { throw AskFailure.broken("the reply was not HTTP") }
        var headers: [String: String] = [:]
        for (name, value) in http.allHeaderFields {
            if let name = name as? String, let value = value as? String { headers[name.lowercased()] = value }
        }
        return HTTPResponse(status: http.statusCode, headers: headers, lines: Self.lines(of: bytes))
    }

    /// The body split at line feeds, a carriage return before one dropped,
    /// and blank lines kept: `AsyncBytes.lines` drops them, and a blank
    /// line is what ends a server-sent event.
    private static func lines(of bytes: URLSession.AsyncBytes) -> AsyncThrowingStream<String, any Error> {
        AsyncThrowingStream { continuation in
            let reading = Task {
                var line: [UInt8] = []
                do {
                    for try await byte in bytes {
                        if byte == UInt8(ascii: "\n") {
                            if line.last == UInt8(ascii: "\r") { line.removeLast() }
                            continuation.yield(String(decoding: line, as: UTF8.self))
                            line.removeAll(keepingCapacity: true)
                        } else {
                            line.append(byte)
                        }
                    }
                    if !line.isEmpty { continuation.yield(String(decoding: line, as: UTF8.self)) }
                    continuation.finish()
                } catch let error as URLError where error.code == .cancelled {
                    continuation.finish(throwing: CancellationError())
                } catch is CancellationError {
                    continuation.finish(throwing: CancellationError())
                } catch {
                    continuation.finish(throwing: AskFailure.broken("the connection dropped"))
                }
            }
            continuation.onTermination = { _ in reading.cancel() }
        }
    }
}
