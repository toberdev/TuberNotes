import Foundation

/// One server-sent event: its name, when the server gave one, and its data,
/// the `data:` lines joined by newlines.
package struct ServerSentEvent: Sendable, Equatable {
    package let name: String?
    package let data: String

    package init(name: String?, data: String) {
        self.name = name
        self.data = data
    }
}

/// The text/event-stream format, line by line: `event:` names the event,
/// `data:` adds a line of its data, a blank line dispatches it, and a line
/// starting with a colon is a comment. Pure, so every case is a test.
///
/// The lines come from `HTTPTransport`, which keeps the blank ones: they
/// are what ends an event.
package struct ServerSentEventParser: Sendable {
    private var name: String?
    private var data: [String] = []

    package init() {}

    /// Reads one line, without its line ending, and gives back the event it
    /// completes, if it completes one.
    package mutating func read(_ line: String) -> ServerSentEvent? {
        if line.isEmpty { return dispatch() }
        if line.hasPrefix(":") { return nil }
        let field: Substring, value: Substring
        if let colon = line.firstIndex(of: ":") {
            field = line[..<colon]
            let rest = line[line.index(after: colon)...]
            value = rest.hasPrefix(" ") ? rest.dropFirst() : rest
        } else {
            field = line[...]
            value = ""
        }
        switch field {
        case "event": name = String(value)
        case "data": data.append(String(value))
        default: break
        }
        return nil
    }

    /// The event still open when the stream ends, if it has data. A server
    /// that closes without a last blank line has still said it.
    package mutating func finish() -> ServerSentEvent? { dispatch() }

    private mutating func dispatch() -> ServerSentEvent? {
        defer { name = nil; data = [] }
        guard !data.isEmpty else { return nil }
        return ServerSentEvent(name: name, data: data.joined(separator: "\n"))
    }
}
