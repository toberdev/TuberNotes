import Foundation
import Network
import Synchronization

/// What the loopback door says to a request it knows.
package struct LoopbackReply: Sendable {
    package let type: String
    package let body: Data

    package init(type: String, body: Data) {
        self.type = type
        self.body = body
    }

    package static func page(_ html: String) -> LoopbackReply {
        LoopbackReply(type: "text/html; charset=utf-8", body: Data(html.utf8))
    }
}

/// The one file that names `NWListener` or `NWConnection` (`Docs/Contract.md`,
/// *Structure*): the door in, as `HTTPTransport.swift` is the door out.
///
/// It listens on 127.0.0.1 alone, on a port the system picks, from when it is
/// opened until it is closed, and then not at all. It reads one HTTP request
/// line at a time and answers a GET with what `answer` has for its target;
/// anything else asked of it is a 404. Two things open it: a sign-in
/// (`LoopbackCallback`), and a font on its way to Settings, which takes a
/// profile only from a browser (`FontInstallPage` in the app).
package final class LoopbackServer: Sendable {
    package let port: UInt16
    private let listener: NWListenerBox

    private init(listener: NWListenerBox, port: UInt16) {
        self.listener = listener
        self.port = port
    }

    /// Listening, its port known. Throws when no port would open.
    package static func open(answer: @escaping @Sendable (_ target: String) -> LoopbackReply?) async throws -> LoopbackServer {
        let parameters = NWParameters.tcp
        parameters.requiredInterfaceType = .loopback
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        let queue = DispatchQueue(label: "com.tubernotes.loopback")
        let listener = NWListenerBox(try NWListener(using: parameters))
        listener.value.newConnectionHandler = { connection in
            connection.start(queue: queue)
            read(NWConnectionBox(connection), head: Data(), answer: answer)
        }
        let port: UInt16 = try await withCheckedThrowingContinuation { continuation in
            let pending = Mutex<CheckedContinuation<UInt16, any Error>?>(continuation)
            listener.value.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    guard let port = listener.value.port?.rawValue else { return }
                    pending.withLock { $0.take() }?.resume(returning: port)
                case .failed(let error):
                    pending.withLock { $0.take() }?.resume(throwing: error)
                case .cancelled:
                    pending.withLock { $0.take() }?.resume(throwing: CancellationError())
                default:
                    break
                }
            }
            listener.value.start(queue: queue)
        }
        return LoopbackServer(listener: listener, port: port)
    }

    package func close() { listener.value.cancel() }

    /// Reads one request's head, answers it, and closes the connection.
    private static func read(_ connection: NWConnectionBox, head: Data, answer: @escaping @Sendable (String) -> LoopbackReply?) {
        connection.value.receive(minimumIncompleteLength: 1, maximumLength: 8_192) { data, _, isComplete, error in
            var head = head
            if let data { head.append(data) }
            if let end = head.range(of: Data("\r\n\r\n".utf8)) {
                let line = String(decoding: head[..<end.lowerBound].prefix { $0 != UInt8(ascii: "\r") }, as: UTF8.self)
                let parts = line.split(separator: " ")
                let reply = parts.count == 3 && parts[0] == "GET" ? answer(String(parts[1])) : nil
                connection.value.send(content: response(reply), completion: .contentProcessed { _ in
                    connection.value.cancel()
                })
            } else if error != nil || isComplete || head.count > 16_384 {
                connection.value.cancel()
            } else {
                read(connection, head: head, answer: answer)
            }
        }
    }

    private static func response(_ reply: LoopbackReply?) -> Data {
        let said = reply ?? .page("Not found")
        let head = [
            "HTTP/1.1 \(reply == nil ? "404 Not Found" : "200 OK")",
            "Content-Type: \(said.type)",
            "Content-Length: \(said.body.count)",
            "Cache-Control: no-store",
            "Connection: close",
            "", "",
        ].joined(separator: "\r\n")
        return Data(head.utf8) + said.body
    }
}

/// The door as a sign-in opens it: from before the sign-in page opens until
/// its reply arrives or the page is closed. It answers the redirect with a
/// short page that says the sign-in is finished, and hands the URL it was
/// sent to the sign-in, which trusts nothing in it until its state is the
/// attempt's.
package final class LoopbackCallback: SignInListener {
    package static let path = "/auth/callback"

    package let redirect: URL
    private let server: LoopbackServer
    private let reply: Reply

    private init(server: LoopbackServer, reply: Reply) {
        self.server = server
        self.reply = reply
        redirect = URL(string: "http://127.0.0.1:\(server.port)\(Self.path)")!
    }

    /// Listening, its port known. Throws when no port would open.
    package static func open() async throws -> LoopbackCallback {
        let reply = Reply()
        let server = try await LoopbackServer.open { target in
            guard URLComponents(string: target)?.path == path else { return nil }
            reply.arrived(target)
            return .page(finished)
        }
        return LoopbackCallback(server: server, reply: reply)
    }

    package func callback() async throws -> URL {
        let target = try await withTaskCancellationHandler {
            try await reply.next()
        } onCancel: {
            self.close()
        }
        guard let url = URL(string: "http://127.0.0.1:\(server.port)\(target)") else {
            throw CancellationError()
        }
        return url
    }

    package func close() {
        server.close()
        reply.close()
    }

    /// The requests that reach the listener, and the one that is the reply.
    private final class Reply: Sendable {
        private struct State {
            var target: String?
            var waiter: CheckedContinuation<String, any Error>?
            var closed = false
        }

        private let state = Mutex(State())

        /// The redirect's target, its path and query, once it arrives.
        func next() async throws -> String {
            try await withCheckedThrowingContinuation { continuation in
                let ready: Result<String, any Error>? = state.withLock { state in
                    if let target = state.target { return .success(target) }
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

        func arrived(_ target: String) {
            let waiter: CheckedContinuation<String, any Error>? = state.withLock { state in
                guard state.target == nil, !state.closed else { return nil }
                state.target = target
                return state.waiter.take()
            }
            waiter?.resume(returning: target)
        }
    }

    /// The page the browser shows while the app takes it away.
    private static let finished = """
        <!doctype html><html lang="en"><head><meta charset="utf-8">\
        <meta name="viewport" content="width=device-width, initial-scale=1">\
        <title>TuberNotes</title><style>body{font:17px -apple-system,sans-serif;\
        margin:20vh auto;max-width:28em;padding:0 1.5em;text-align:center;color:#222}\
        @media(prefers-color-scheme:dark){body{background:#111;color:#eee}}</style></head>\
        <body><h1 style="font-size:22px;font-weight:600">Sign-in finished</h1>\
        <p>You can go back to TuberNotes.</p></body></html>
        """
}

/// Network's objects are safe to use from any thread; Swift is told so here.
private struct NWListenerBox: @unchecked Sendable {
    let value: NWListener
    init(_ value: NWListener) { self.value = value }
}

private struct NWConnectionBox: @unchecked Sendable {
    let value: NWConnection
    init(_ value: NWConnection) { self.value = value }
}
