import Foundation
import Synchronization
import Testing
@testable import TNAssistant
@testable import TNModel

private let page = AskImage(png: Data([0x89, 0x50, 0x4E, 0x47]), width: 1700, height: 2200, title: "page 7")

/// A session over a script, with a key or without.
@MainActor
private func session(
    key: String? = "test-key",
    _ script: @escaping @Sendable (AskRequest) -> [ScriptedProvider.Step]
) -> (AskSession, ScriptedProvider) {
    let provider = ScriptedProvider(script)
    let keys = MemoryKeyStore(key.map { [.claude: $0] } ?? [:])
    return (AskSession(model: .claudeOpus, providers: [.claude: provider], keys: keys, publishInterval: .zero), provider)
}

/// Waits, a turn of the main actor at a time, until `done` holds.
@MainActor
private func until(_ done: () -> Bool, _ comment: Comment = "the session never got there") async {
    for _ in 0..<500 where !done() { try? await Task.sleep(for: .milliseconds(5)) }
    #expect(done(), comment)
}

@Suite("Ask: the conversation")
@MainActor
struct AskSessionTests {
    @Test("An answer streams into its turn in order, and the turn ends finished with its usage")
    func anAnswerStreams() async {
        let (ask, _) = session { _ in ScriptedProvider.words("Each bracket adds a half.", every: .milliseconds(1)) }
        ask.send("Why does the grouping work?", attaching: [AskAttachment(title: "Page 7")]) { [page] }
        #expect(ask.isAnswering)
        await until { !ask.isAnswering }
        let turn = ask.turns[0]
        #expect(turn.question == "Why does the grouping work?")
        #expect(turn.attachments == [AskAttachment(title: "Page 7")])
        #expect(turn.answer == "Each bracket adds a half.")
        #expect(turn.state == .ended(.finished))
        #expect(turn.usage == AskUsage(input: 1, output: 1))
    }

    @Test("Nothing is drawn and nothing is asked until send")
    func nothingBeforeSend() async {
        let drawn = Mutex(0)
        let (ask, provider) = session { _ in ScriptedProvider.words("ok") }
        ask.model = .claudeHaiku
        #expect(provider.requests.isEmpty)
        #expect(drawn.withLock { $0 } == 0)
        ask.send("Check my work", attaching: [AskAttachment(title: "Page 1")]) {
            drawn.withLock { $0 += 1 }
            return [page]
        }
        await until { !ask.isAnswering }
        #expect(drawn.withLock { $0 } == 1, "the page is drawn once, at send")
        #expect(provider.requests == [AskRequest(model: .claudeHaiku, turns: [.question(text: "Check my work", images: [page], context: nil)])])
    }

    @Test("Only what the chip names is sent: a question with the chip removed carries no picture")
    func onlyWhatIsAttached() async {
        let (ask, provider) = session { _ in ScriptedProvider.words("ok") }
        ask.send("What is a p-series?", attaching: []) { [] }
        await until { !ask.isAnswering }
        #expect(provider.requests.first?.turns == [.question(text: "What is a p-series?", images: [], context: nil)])
    }

    @Test("A follow-up sends the earlier turns again, images included")
    func aFollowUpCarriesTheConversation() async {
        let (ask, provider) = session { request in
            ScriptedProvider.words(request.turns.count == 1 ? "First answer." : "Second answer.", replay: request.turns.count == 1 ? notesReplay : nil)
        }
        ask.send("First?", attaching: [AskAttachment(title: "Page 2")]) { [page] }
        await until { !ask.isAnswering }
        ask.send("Second?", attaching: []) { [] }
        await until { !ask.isAnswering }
        #expect(provider.requests.count == 2)
        #expect(provider.requests[1].turns == [
            .question(text: "First?", images: [page], context: nil),
            .answer(text: "First answer.", replay: notesReplay),
            .question(text: "Second?", images: [], context: nil),
        ])
        #expect(ask.turns.map(\.answer) == ["First answer.", "Second answer."])
    }

    @Test("Stop keeps what arrived, marks the turn stopped, and lets nothing land after")
    func stopMidAnswer() async {
        let (ask, _) = session { _ in
            [.event(.text("Each bracket "), after: .milliseconds(1)),
             .event(.text("has 2^k terms"), after: .seconds(30)),
             .event(.ended(.finished, nil, nil), after: .milliseconds(1))]
        }
        ask.send("Why?", attaching: []) { [] }
        await until { ask.turns.first?.answer == "Each bracket " }
        ask.stop()
        #expect(!ask.isAnswering)
        #expect(ask.turns[0].state == .stopped)
        try? await Task.sleep(for: .milliseconds(50))
        #expect(ask.turns[0].answer == "Each bracket ", "nothing lands after the stop")
        #expect(ask.turns[0].state == .stopped)
    }

    @Test("Start over ends an answer arriving and empties the conversation")
    func startOver() async {
        let (ask, _) = session { _ in [.event(.text("slow"), after: .seconds(30))] }
        ask.send("Why?", attaching: []) { [] }
        ask.startOver()
        #expect(ask.turns.isEmpty)
        #expect(!ask.isAnswering)
        try? await Task.sleep(for: .milliseconds(20))
        #expect(ask.turns.isEmpty)
    }

    @Test("Without a key the turn fails at once and asks no one")
    func noKey() async {
        let (ask, provider) = session(key: nil) { _ in ScriptedProvider.words("ok") }
        ask.send("Why?", attaching: []) { [] }
        #expect(ask.turns[0].state == .failed(.noKey))
        try? await Task.sleep(for: .milliseconds(20))
        #expect(provider.requests.isEmpty)
    }

    @Test("A failure mid-answer keeps what arrived; retry asks the same question again")
    func failureAndRetry() async {
        let attempts = Mutex(0)
        let (ask, provider) = session { _ in
            let attempt = attempts.withLock { $0 += 1; return $0 }
            return attempt == 1
                ? [.event(.text("Part"), after: .milliseconds(1)), .fail(.busy, after: .milliseconds(1))]
                : ScriptedProvider.words("Whole answer.", every: .milliseconds(1))
        }
        ask.send("Why?", attaching: [AskAttachment(title: "Page 3")]) { [page] }
        await until { !ask.isAnswering }
        #expect(ask.turns[0].state == .failed(.busy))
        #expect(ask.turns[0].answer == "Part")
        ask.retry()
        await until { !ask.isAnswering }
        #expect(ask.turns.count == 1)
        #expect(ask.turns[0].answer == "Whole answer.")
        #expect(provider.requests.count == 2)
        #expect(provider.requests[1] == provider.requests[0], "the retry sends what the first attempt sent")
    }

    @Test("A failed turn is not sent again as history")
    func aFailedTurnIsNotHistory() async {
        let attempts = Mutex(0)
        let (ask, provider) = session { _ in
            attempts.withLock { $0 += 1; return $0 } == 1 ? [.fail(.keyRefused, after: .zero)] : ScriptedProvider.words("ok")
        }
        ask.send("First?", attaching: []) { [] }
        await until { !ask.isAnswering }
        ask.send("Second?", attaching: []) { [] }
        await until { !ask.isAnswering }
        #expect(provider.requests[1].turns == [.question(text: "Second?", images: [], context: nil)])
    }

    @Test("A declined or cut-off answer ends saying so")
    func endings() async {
        let (ask, _) = session { request in
            if case .question(let text, _, _) = request.turns.last, text == "cut" {
                return ScriptedProvider.words("Half", ending: .cutOff)
            }
            return [.event(.ended(.declined, nil, nil), after: .zero)]
        }
        ask.send("cut", attaching: []) { [] }
        await until { !ask.isAnswering }
        ask.send("declined", attaching: []) { [] }
        await until { !ask.isAnswering }
        #expect(ask.turns.map(\.state) == [.ended(.cutOff), .ended(.declined)])
    }

    @Test("A page that cannot be drawn sends nothing")
    func anUndrawablePage() async {
        let (ask, provider) = session { _ in ScriptedProvider.words("ok") }
        ask.send("Why?", attaching: [AskAttachment(title: "Page 9")]) { nil }
        await until { !ask.isAnswering }
        if case .failed = ask.turns[0].state {} else { Issue.record("the turn did not fail: \(ask.turns[0].state)") }
        #expect(provider.requests.isEmpty)
    }

    @Test("A second send while one is answering is ignored, and an empty question with nothing attached asks nothing")
    func sendsThatAskNothing() async {
        let (ask, provider) = session { _ in [.event(.text("slow"), after: .seconds(30))] }
        ask.send("   ", attaching: []) { [] }
        #expect(ask.turns.isEmpty)
        ask.send("First", attaching: []) { [] }
        ask.send("Second", attaching: []) { [] }
        #expect(ask.turns.map(\.question) == ["First"])
        ask.stop()
        #expect(provider.requests.count <= 1)
    }
}

@Suite("Ask: the picture's size")
struct ImageLimitsTests {
    @Test("A size within the limits is its own answer")
    func withinTheLimits() {
        #expect(ImageLimits.claudeHighResolution.fitting(width: 1000, height: 800) == (1000, 800))
    }

    /// Anthropic's own worked examples, on the standard tier.
    @Test("The provider's worked examples size as the provider says")
    func theProvidersExamples() {
        #expect(ImageLimits.claudeStandard.fitting(width: 1920, height: 1080) == (1456, 819))
        #expect(ImageLimits.claudeStandard.fitting(width: 1075, height: 1520) == (924, 1307))
    }

    @Test("A page is drawn as large as the high-resolution tier reads, and within both its limits")
    func aPageAtTheLimit() {
        let limits = ImageLimits.claudeHighResolution
        for (width, height) in [(612.0, 792.0), (595.0, 842.0), (792.0, 612.0), (1000.0, 1000.0), (4096.0, 200.0)] {
            let size = limits.largest(forPageWidth: width, height: height)
            let tokens = ((size.width + 27) / 28) * ((size.height + 27) / 28)
            #expect(tokens <= limits.maxTokens, "\(width)x\(height) costs \(tokens) tokens")
            #expect(((max(size.width, size.height) + 27) / 28) * 28 <= limits.maxEdge)
            #expect(limits.fitting(width: size.width, height: size.height) == size, "the provider would resize \(size)")
            // A pixel more along the long edge would not fit, so the size
            // is the largest the provider reads as it is.
            let longer = width >= height
                ? (size.width + 1, Int((Double(size.width + 1) * height / width).rounded()))
                : (Int((Double(size.height + 1) * width / height).rounded()), size.height + 1)
            #expect(limits.fitting(width: longer.0, height: longer.1) != longer, "\(width)x\(height) could be drawn at \(longer)")
            let aspect = Double(size.width) / Double(size.height)
            #expect(abs(aspect / (width / height) - 1) < 0.01, "\(size) keeps the page's shape")
        }
        let letter = limits.largest(forPageWidth: 612, height: 792)
        #expect(letter.width > 1600 && letter.height > 2100, "a US Letter page is about 1,700 by 2,200: \(letter)")
    }
}

@Suite("Ask: server-sent events")
struct ServerSentEventTests {
    private func events(_ lines: [String]) -> [ServerSentEvent] {
        var parser = ServerSentEventParser()
        var events = lines.compactMap { parser.read($0) }
        if let last = parser.finish() { events.append(last) }
        return events
    }

    @Test("An event is its name and its data, ended by a blank line")
    func anEvent() {
        #expect(events(["event: ping", "data: {\"type\":\"ping\"}", ""]) == [ServerSentEvent(name: "ping", data: "{\"type\":\"ping\"}")])
    }

    @Test("Data lines join with newlines; a comment and an unknown field are passed over")
    func dataLinesJoin() {
        #expect(events([": keep-alive", "id: 4", "data: one", "data:two", "", ""]) == [ServerSentEvent(name: nil, data: "one\ntwo")])
    }

    @Test("A stream that closes without its last blank line still says its last event")
    func noTrailingBlankLine() {
        #expect(events(["data: a", "", "data: b"]).map(\.data) == ["a", "b"])
    }

    @Test("A blank line with no data dispatches nothing")
    func emptyEvents() {
        #expect(events(["", "event: x", "", ""]).isEmpty)
    }
}

/// A transport that answers with a script and records what it was sent.
private final class ScriptedTransport: HTTPTransport {
    private let status: Int
    private let headers: [String: String]
    private let lines: [String]
    private let sent = Mutex<[HTTPRequest]>([])

    init(status: Int = 200, headers: [String: String] = [:], lines: [String]) {
        self.status = status
        self.headers = headers
        self.lines = lines
    }

    var requests: [HTTPRequest] { sent.withLock { $0 } }

    func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        sent.withLock { $0.append(request) }
        let lines = self.lines
        return HTTPResponse(status: status, headers: headers, lines: AsyncThrowingStream { continuation in
            for line in lines { continuation.yield(line) }
            continuation.finish()
        })
    }
}

/// An Anthropic stream as the streaming guide shows it, a thinking block
/// and a ping included.
private let recordedStream = """
    event: message_start
    data: {"type":"message_start","message":{"id":"msg_1","type":"message","role":"assistant","content":[],"model":"claude-opus-5-5","stop_reason":null,"usage":{"input_tokens":1200,"cache_read_input_tokens":300,"output_tokens":1}}}

    event: content_block_start
    data: {"type":"content_block_start","index":0,"content_block":{"type":"thinking","thinking":""}}

    event: content_block_delta
    data: {"type":"content_block_delta","index":0,"delta":{"type":"thinking_delta","thinking":""}}

    event: content_block_delta
    data: {"type":"content_block_delta","index":0,"delta":{"type":"signature_delta","signature":"abc"}}

    event: content_block_stop
    data: {"type":"content_block_stop","index":0}

    event: ping
    data: {"type": "ping"}

    event: content_block_start
    data: {"type":"content_block_start","index":1,"content_block":{"type":"text","text":""}}

    event: content_block_delta
    data: {"type":"content_block_delta","index":1,"delta":{"type":"text_delta","text":"Problems 2 and 3 "}}

    event: content_block_delta
    data: {"type":"content_block_delta","index":1,"delta":{"type":"text_delta","text":"hold up."}}

    event: content_block_stop
    data: {"type":"content_block_stop","index":1}

    event: message_delta
    data: {"type":"message_delta","delta":{"stop_reason":"end_turn","stop_sequence":null},"usage":{"output_tokens":42}}

    event: message_stop
    data: {"type":"message_stop"}

    """.components(separatedBy: "\n")

/// The recorded stream's answer, as it goes back: the thinking block with
/// its signature, and the text whole.
private let replayOfRecordedStream = AnswerReplay(provider: .claude, data: Data(
    #"[{"signature":"abc","thinking":"","type":"thinking"},{"text":"Problems 2 and 3 hold up.","type":"text"}]"#.utf8
))
private let emptyReplay = AnswerReplay(provider: .claude, data: Data("[]".utf8))

/// Where the recorded stream's second piece of text begins: its event line.
private let beforeSecondDelta = recordedStream.firstIndex { $0.contains("hold up.") }! - 1

private func collect(_ stream: AsyncThrowingStream<AnswerEvent, any Error>) async -> (events: [AnswerEvent], failure: (any Error)?) {
    var events: [AnswerEvent] = []
    do {
        for try await event in stream { events.append(event) }
        return (events, nil)
    } catch {
        return (events, error)
    }
}

@Suite("Ask: Claude's Messages API")
struct ClaudeProviderTests {
    private let request = AskRequest(model: .claudeSonnet, effort: .high, turns: [
        .question(text: "First?", images: [page], context: nil),
        .answer(text: "First answer.", replay: nil),
        .question(text: "Check my work", images: [], context: nil),
    ])

    @Test("A recorded stream reads as its text, in order, and its end with the usage")
    func aRecordedStream() async {
        let transport = ScriptedTransport(lines: recordedStream)
        let result = await collect(ClaudeProvider(transport: transport).answer(request, on: .key("k")))
        #expect(result.failure == nil)
        #expect(result.events == [
            .text("Problems 2 and 3 "),
            .text("hold up."),
            .ended(.finished, AskUsage(input: 1500, output: 42), replayOfRecordedStream),
        ])
    }

    @Test("The request is the Messages API's: the endpoint, the version, the key in its header, and the turns")
    func theRequest() async throws {
        let http = try ClaudeProvider.httpRequest(for: request, on: .key("secret-key"))
        #expect(http.url.absoluteString == "https://api.anthropic.com/v1/messages")
        #expect(http.headers["x-api-key"] == "secret-key")
        #expect(http.headers["anthropic-version"] == "2026-10-21")
        #expect(!http.url.absoluteString.contains("secret-key"), "the key never rides in the URL")
        let body = try #require(try JSONSerialization.jsonObject(with: http.body) as? [String: Any])
        #expect(body["model"] as? String == "claude-sonnet-5-6")
        #expect(body["stream"] as? Bool == true)
        #expect(body["temperature"] == nil, "the API version refuses sampling parameters")
        #expect(body["thinking"] as? [String: String] == ["type": "adaptive", "display": "titles"], "it says what it thinks about while it does")
        #expect(http.headers["anthropic-beta"] == "thinking-display-titles-2026-12-01")
        #expect((body["output_config"] as? [String: Any])?["effort"] as? String == "high")
        let messages = try #require(body["messages"] as? [[String: Any]])
        #expect(messages.map { $0["role"] as? String } == ["user", "assistant", "user"])
        let first = try #require(messages[0]["content"] as? [[String: Any]])
        #expect(first.map { $0["type"] as? String } == ["image", "text", "text"], "the picture goes before the words")
        #expect(first[1]["text"] as? String == "Picture 1 is page 7, 1700 by 2200 pixels.", "and is said what it is")
        let source = try #require(first[0]["source"] as? [String: Any])
        #expect(source["type"] as? String == "base64")
        #expect(source["media_type"] as? String == "image/png")
        #expect(source["data"] as? String == page.png.base64EncodedString())
        let last = try #require(messages[2]["content"] as? [[String: Any]])
        #expect(last.count == 1 && last[0]["text"] as? String == "Check my work")
    }

    @Test("A refused key, a rate limit with its wait, an overload and a bad request each read as their failure")
    func refusals() async {
        func failure(_ status: Int, headers: [String: String] = [:], body: String = "") async -> AskFailure? {
            let transport = ScriptedTransport(status: status, headers: headers, lines: [body])
            return await collect(ClaudeProvider(transport: transport).answer(request, on: .key("k"))).failure as? AskFailure
        }
        #expect(await failure(401) == .keyRefused)
        #expect(await failure(403) == .keyRefused)
        #expect(await failure(429, headers: ["retry-after": "20"]) == .rateLimited(retryAfter: 20))
        #expect(await failure(429) == .rateLimited(retryAfter: nil))
        #expect(await failure(529) == .busy)
        #expect(await failure(500) == .busy)
        #expect(await failure(400, body: #"{"type":"error","error":{"type":"invalid_request_error","message":"messages: an image is too large"},"request_id":"req_1"}"#)
            == .refused("messages: an image is too large"))
    }

    @Test("An error event mid-stream keeps the text before it and ends in its failure")
    func anErrorMidStream() async {
        let lines = Array(recordedStream.prefix(upTo: beforeSecondDelta)) + [
            "event: error",
            #"data: {"type":"error","error":{"type":"overloaded_error","message":"Overloaded"}}"#,
            "",
        ]
        let result = await collect(ClaudeProvider(transport: ScriptedTransport(lines: lines)).answer(request, on: .key("k")))
        #expect(result.events == [.text("Problems 2 and 3 ")])
        #expect(result.failure as? AskFailure == .busy)
    }

    @Test("A stream that stops before message_stop is a broken answer, not a finished one")
    func aTruncatedStream() async {
        let lines = Array(recordedStream.prefix(upTo: beforeSecondDelta))
        let result = await collect(ClaudeProvider(transport: ScriptedTransport(lines: lines)).answer(request, on: .key("k")))
        #expect(result.events == [.text("Problems 2 and 3 ")])
        if case .broken = result.failure as? AskFailure {} else { Issue.record("expected a broken answer, got \(String(describing: result.failure))") }
    }

    @Test("A refusal and a cut-off end as declined and cut off")
    func stopReasons() throws {
        func ending(_ reason: String) throws -> [AnswerEvent] {
            var reader = ClaudeStreamReader()
            _ = try reader.read(ServerSentEvent(name: nil, data: #"{"type":"message_delta","delta":{"stop_reason":"\#(reason)"},"usage":{"output_tokens":3}}"#))
            return try reader.read(ServerSentEvent(name: nil, data: #"{"type":"message_stop"}"#))
        }
        #expect(try ending("refusal") == [.ended(.declined, AskUsage(input: 0, output: 3), emptyReplay)])
        #expect(try ending("max_tokens") == [.ended(.cutOff, AskUsage(input: 0, output: 3), emptyReplay)])
        #expect(try ending("model_context_window_exceeded") == [.ended(.cutOff, AskUsage(input: 0, output: 3), emptyReplay)])
        #expect(try ending("end_turn") == [.ended(.finished, AskUsage(input: 0, output: 3), emptyReplay)])
    }

    @Test("A tool call streams whole, the answer ends for it, and goes back with the call and its input")
    func aToolCall() async throws {
        let lines = """
            event: message_start
            data: {"type":"message_start","message":{"usage":{"input_tokens":10,"output_tokens":1}}}

            event: content_block_start
            data: {"type":"content_block_start","index":0,"content_block":{"type":"text","text":""}}

            event: content_block_delta
            data: {"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"The limits are missing."}}

            event: content_block_stop
            data: {"type":"content_block_stop","index":0}

            event: content_block_start
            data: {"type":"content_block_start","index":1,"content_block":{"type":"tool_use","id":"toolu_1","name":"place_note","input":{}}}

            event: content_block_delta
            data: {"type":"content_block_delta","index":1,"delta":{"type":"input_json_delta","partial_json":"{\\"image\\": 1, \\"text\\": \\"add the lim"}}

            event: content_block_delta
            data: {"type":"content_block_delta","index":1,"delta":{"type":"input_json_delta","partial_json":"its\\", \\"box\\": [10, 20.5, 300, 64]}"}}

            event: content_block_stop
            data: {"type":"content_block_stop","index":1}

            event: message_delta
            data: {"type":"message_delta","delta":{"stop_reason":"tool_use"},"usage":{"output_tokens":30}}

            event: message_stop
            data: {"type":"message_stop"}

            """.components(separatedBy: "\n")
        let result = await collect(ClaudeProvider(transport: ScriptedTransport(lines: lines)).answer(request, on: .key("k")))
        #expect(result.failure == nil)
        let call = AssistantPrompt.noteCall(id: "toolu_1", image: 1, text: "add the limits", box: [10, 20.5, 300, 64])
        #expect(result.events.prefix(2) == [.text("The limits are missing."), .call(call)])
        #expect(AssistantPrompt.note(call) == NoteRequest(id: "toolu_1", image: 1, text: "add the limits", box: [10, 20.5, 300, 64]))
        guard case .ended(let reason, _, let replay)? = result.events.last else {
            Issue.record("the answer did not end")
            return
        }
        #expect(reason == .calls, "it goes on when it has what the tool gave")
        let data = try #require(replay).data
        let blocks = try #require(try JSONSerialization.jsonObject(with: data) as? [[String: Any]])
        #expect(blocks.map { $0["type"] as? String } == ["text", "tool_use"])
        #expect(blocks[0]["text"] as? String == "The limits are missing.")
        let input = try #require(blocks[1]["input"] as? [String: Any])
        #expect(input["text"] as? String == "add the limits")
        #expect(input["box"] as? [Double] == [10, 20.5, 300, 64])
    }

    @Test("A call whose input does not parse is still a call: it goes back, empty, for its tool to refuse")
    func anUnreadableCall() throws {
        var reader = ClaudeStreamReader()
        _ = try reader.read(ServerSentEvent(name: nil, data: #"{"type":"content_block_start","index":0,"content_block":{"type":"tool_use","id":"toolu_9","name":"place_note","input":{}}}"#))
        _ = try reader.read(ServerSentEvent(name: nil, data: #"{"type":"content_block_delta","index":0,"delta":{"type":"input_json_delta","partial_json":"{\"image\": 1, \"te"}}"#))
        let stopped = try reader.read(ServerSentEvent(name: nil, data: #"{"type":"content_block_stop","index":0}"#))
        #expect(stopped == [.call(ToolCall(id: "toolu_9", name: "place_note", input: .object([:])))])
        #expect(AssistantPrompt.note(ToolCall(id: "toolu_9", name: "place_note", input: .object([:]))) == NoteRequest(id: "toolu_9", image: 0, text: "", box: []))
        guard case .ended(_, _, let replay)? = try reader.read(ServerSentEvent(name: nil, data: #"{"type":"message_stop"}"#)).first else {
            Issue.record("the answer did not end")
            return
        }
        let data = try #require(replay).data
        #expect(String(decoding: data, as: UTF8.self) == #"[{"id":"toolu_9","input":{},"name":"place_note","type":"tool_use"}]"#)
    }

    @Test("The request offers its tools, strict; an answer goes back as it came; and what its calls gave follows it, pictures and all")
    func theToolInTheRequest() throws {
        let replay = AnswerReplay(provider: .claude, data: Data(
            #"[{"signature":"sig","thinking":"","type":"thinking"},{"text":"See the notes.","type":"text"},{"id":"toolu_1","input":{"box":[1,2,3,4],"image":1,"text":"here"},"name":"place_note","type":"tool_use"},{"id":"toolu_2","input":{"box":[5,5,5,5],"image":1,"text":"empty"},"name":"place_note","type":"tool_use"}]"#.utf8
        ))
        let asked = AskRequest(model: .claudeOpus, tools: [AssistantPrompt.placeNote], turns: [
            .question(text: "First?", images: [page], context: nil),
            .answer(text: "See the notes.", replay: replay),
            .results([
                ToolResult(id: "toolu_1", text: "Picture 2 is page 3.", images: [page]),
                ToolResult(id: "toolu_2", text: "Not placed: the box is empty.", isError: true),
            ]),
        ])
        let body = try #require(try JSONSerialization.jsonObject(with: try ClaudeProvider.httpRequest(for: asked, on: .key("k")).body) as? [String: Any])
        let tools = try #require(body["tools"] as? [[String: Any]])
        #expect(tools.count == 1)
        #expect(tools[0]["name"] as? String == "place_note")
        #expect(tools[0]["strict"] as? Bool == true)
        let schema = try #require(tools[0]["input_schema"] as? [String: Any])
        #expect(schema["required"] as? [String] == ["image", "text", "box"])
        #expect(schema["additionalProperties"] as? Bool == false)
        #expect(body["tool_choice"] == nil, "the model chooses: a forced choice is refused on these models")
        let messages = try #require(body["messages"] as? [[String: Any]])
        let first = try #require(messages[0]["content"] as? [[String: Any]])
        #expect(first.map { $0["type"] as? String } == ["image", "text", "text"])
        #expect(first[1]["text"] as? String == "Picture 1 is page 7, 1700 by 2200 pixels.")
        let answer = try #require(messages[1]["content"] as? [[String: Any]])
        #expect(answer.map { $0["type"] as? String } == ["thinking", "text", "tool_use", "tool_use"], "the answer goes back as it came")
        #expect(answer[0]["signature"] as? String == "sig")
        let last = try #require(messages[2]["content"] as? [[String: Any]])
        #expect(last.map { $0["type"] as? String } == ["tool_result", "tool_result"], "every call is answered in one message")
        #expect(last[0]["tool_use_id"] as? String == "toolu_1")
        let given = try #require(last[0]["content"] as? [[String: Any]])
        #expect(given.map { $0["type"] as? String } == ["image", "text"])
        #expect(last[0]["is_error"] == nil)
        #expect(last[1]["tool_use_id"] as? String == "toolu_2")
        #expect(last[1]["content"] as? String == "Not placed: the box is empty.")
        #expect(last[1]["is_error"] as? Bool == true)
    }

    @Test("An empty text block is left out of the answer that goes back")
    func anEmptyTextBlockStaysOut() throws {
        var reader = ClaudeStreamReader()
        _ = try reader.read(ServerSentEvent(name: nil, data: #"{"type":"content_block_start","index":0,"content_block":{"type":"text","text":""}}"#))
        guard case .ended(_, _, let replay)? = try reader.read(ServerSentEvent(name: nil, data: #"{"type":"message_stop"}"#)).first else {
            Issue.record("the answer did not end")
            return
        }
        #expect(replay == emptyReplay)
    }

    @Test("A thinking title is a thought, its trailing line break gone, and an empty one says nothing")
    func titles() throws {
        var reader = ClaudeStreamReader()
        _ = try reader.read(ServerSentEvent(name: nil, data: #"{"type":"content_block_start","index":0,"content_block":{"type":"thinking","thinking":""}}"#))
        func delta(_ words: String) throws -> [AnswerEvent] {
            try reader.read(ServerSentEvent(name: nil, data: #"{"type":"content_block_delta","index":0,"delta":{"type":"thinking_delta","thinking":"\#(words)"}}"#))
        }
        #expect(try delta("Comparing the bars with the curve\\n") == [.thought("Comparing the bars with the curve")])
        #expect(try delta("").isEmpty)
    }

    @Test("An answer whose tool input never matched its schema is a broken answer: nothing in it is run")
    func anUnenforcedSchema() throws {
        var reader = ClaudeStreamReader()
        #expect(throws: AskFailure.self) {
            _ = try reader.read(ServerSentEvent(name: nil, data: #"{"type":"message_delta","delta":{"stop_reason":"schema_enforcement_failed"}}"#))
        }
    }

    @Test("An event kind this build does not know is passed over")
    func unknownEvents() throws {
        var reader = ClaudeStreamReader()
        #expect(try reader.read(ServerSentEvent(name: "novel", data: #"{"type":"something_new","x":1}"#)).isEmpty)
        #expect(try reader.read(ServerSentEvent(name: nil, data: #"{"type":"content_block_start","index":0,"content_block":{"type":"fallback"}}"#)).isEmpty)
    }
}

@Suite("Ask: the preference")
@MainActor
struct AskPreferencesTests {
    private final class Store: AskPreferencesStore {
        let saved = Mutex<[AskPreferencesRecord]>([])
        let initial: AskPreferencesRecord?
        init(_ initial: AskPreferencesRecord?) { self.initial = initial }
        func load() -> AskPreferencesRecord? { initial }
        func save(_ record: AskPreferencesRecord) { saved.withLock { $0.append(record) } }
    }

    @Test("A fresh install asks Opus, docked; a change is one whole write, and no change writes nothing")
    func theRecord() {
        let store = Store(nil)
        let preferences = AskPreferences(store: store)
        #expect(preferences.record == .builtIn)
        #expect(preferences.model == .claudeOpus && preferences.placement == .docked)
        preferences.model = .claudeSonnet
        preferences.model = .claudeSonnet
        preferences.placement = .floating
        #expect(store.saved.withLock { $0 } == [
            AskPreferencesRecord(model: .claudeSonnet, placement: .docked),
            AskPreferencesRecord(model: .claudeSonnet, placement: .floating),
        ])
    }

    @Test("An effort a model doesn't offer becomes the most it does, and stays there")
    func effortFollowsTheModel() {
        let preferences = AskPreferences(store: Store(nil))
        preferences.effort = .max
        #expect(preferences.effort == .max)
        preferences.model = .gptSol
        #expect(preferences.effort == .high)
        preferences.model = .claudeOpus
        #expect(preferences.effort == .high)
    }

    @Test("Notes start allowed, and what changes a page starts by asking")
    func permissions() {
        let preferences = AskPreferences(store: Store(nil))
        #expect(preferences.permission(.notes) == .always)
        #expect(preferences.permission(.text) == .ask && preferences.permission(.pages) == .ask)
        preferences.set(.text, to: .off)
        #expect(preferences.permission(.text) == .off)
    }

    @Test("A saved model this build does not offer does not decode, so the built-in stands")
    func anUnknownModel() throws {
        let encoded = try PropertyListEncoder().encode(AskPreferencesRecord(model: .claudeOpus, placement: .docked))
        var plist = try #require(try PropertyListSerialization.propertyList(from: encoded, format: nil) as? [String: Any])
        plist["model"] = "claude-opus-9"
        let edited = try PropertyListSerialization.data(fromPropertyList: plist, format: .binary, options: 0)
        #expect((try? PropertyListDecoder().decode(AskPreferencesRecord.self, from: edited)) == nil)
    }
}

// MARK: - Tools

private let notesReplay = AnswerReplay(provider: .claude, data: Data(#"[{"text":"Two notes.","type":"text"}]"#.utf8))

/// A toolbox that answers as it is told, and keeps what it was asked.
@MainActor
private final class Toolbox: AskToolbox {
    var tools = [AssistantPrompt.placeNote]
    var hosted: Set<HostedTool> = []
    var missing: [Set<HostedTool>] = []
    func tools(standingInFor missing: Set<HostedTool>) -> [ToolDefinition] {
        self.missing.append(missing)
        return tools
    }
    var permission: ToolPermission = .allowed
    var calls: [[ToolCall]] = []
    var contexts: [Bool] = []
    var answer: (ToolCall) -> ToolOutcome = { ToolOutcome(ToolResult(id: $0.id, text: "Done.")) }
    var wait: Duration = .zero

    func context(isFirst: Bool) -> String? {
        contexts.append(isFirst)
        return isFirst ? "On page 7. Takes calculus." : "On page 8."
    }
    func step(for call: ToolCall) -> AskStep { AskStep(id: call.id, kind: .note, doing: "Writing", did: "Wrote") }
    func permission(for call: ToolCall) -> ToolPermission { permission }
    func run(_ calls: [ToolCall]) async -> [ToolOutcome] {
        self.calls.append(calls)
        try? await Task.sleep(for: wait)
        return calls.map(answer)
    }
}

@Suite("Ask: an answer's tools")
@MainActor
struct AskToolTests {
    private let one = AssistantPrompt.noteCall(id: "n1", image: 1, text: "add the limits", box: [10, 10, 100, 40])
    private let two = AssistantPrompt.noteCall(id: "n2", image: 1, text: "", box: [])

    /// A session whose first answer calls for `calls` and whose next says it
    /// is done.
    private func asking(_ calls: [ToolCall], toolbox: Toolbox) -> (AskSession, ScriptedProvider) {
        let made = session { request in
            if case .results = request.turns.last { return ScriptedProvider.words("Fixed.", every: .zero, replay: notesReplay) }
            return ScriptedProvider.calls(calls, after: .zero, thinking: ["Reading the page"])
        }
        made.0.toolbox = toolbox
        return made
    }

    @Test("An answer's calls run together, and it goes on with what they gave")
    func theLoop() async {
        let toolbox = Toolbox()
        let (ask, provider) = asking([one, two], toolbox: toolbox)
        ask.send("Check it", attaching: []) { [page] }
        await until { !ask.isAnswering }
        #expect(toolbox.calls == [[one, two]])
        #expect(provider.requests.count == 2)
        let sent = provider.requests[1].turns
        #expect(Array(sent.prefix(1)) == provider.requests[0].turns, "what was sent goes again as it was")
        #expect(sent.last == .results([ToolResult(id: "n1", text: "Done."), ToolResult(id: "n2", text: "Done.")]))
        #expect(provider.requests.allSatisfy { $0.tools == toolbox.tools })
        let turn = ask.turns[0]
        #expect(turn.state == .ended(.finished) && turn.answer == "Fixed.")
        #expect(turn.steps.map(\.kind) == [.thought, .note, .note])
        #expect(turn.actions.allSatisfy { $0.state == .done })
        #expect(turn.usage == AskUsage(input: 2, output: 2), "every request of the turn is counted")
        #expect((ask.contextUse?.used ?? 0) > 0)
    }

    @Test("What the app says goes with each question, and a chat is told who the person is once")
    func theContext() async {
        let toolbox = Toolbox()
        let (ask, provider) = asking([], toolbox: toolbox)
        ask.send("First", attaching: []) { [] }
        await until { !ask.isAnswering }
        ask.send("Second", attaching: []) { [] }
        await until { !ask.isAnswering }
        #expect(toolbox.contexts == [true, false])
        guard case .question(_, _, let context)? = provider.requests.last?.turns.first else {
            Issue.record("no question went")
            return
        }
        #expect(context == "On page 7. Takes calculus.", "and the first goes again unchanged")
    }

    @Test("The tools a chat starts with are its tools to the end")
    func theToolsAreKept() async {
        let toolbox = Toolbox()
        let (ask, provider) = asking([one], toolbox: toolbox)
        ask.send("First", attaching: []) { [] }
        await until { !ask.isAnswering }
        toolbox.tools = []
        ask.send("Second", attaching: []) { [] }
        await until { !ask.isAnswering }
        #expect(provider.requests.last?.tools == [AssistantPrompt.placeNote])
        ask.startOver()
        ask.send("Third", attaching: []) { [] }
        await until { !ask.isAnswering }
        #expect(provider.requests.last?.tools == [])
    }

    @Test("A change that asks first waits for the person; no is told as no, and yes runs it", arguments: [true, false])
    func asking(goAhead: Bool) async {
        let toolbox = Toolbox()
        let proposal = AskProposal(title: "Add a page?")
        toolbox.permission = .ask(proposal)
        let (ask, provider) = asking([one], toolbox: toolbox)
        ask.send("Add it", attaching: []) { [] }
        await until { ask.turns[0].actions.first?.state == .asking(proposal) }
        #expect(toolbox.calls.isEmpty)
        ask.answerProposal(goAhead)
        await until { !ask.isAnswering }
        #expect(toolbox.calls.count == (goAhead ? 1 : 0))
        #expect(ask.turns[0].actions[0].state == (goAhead ? .done : .skipped))
        guard case .results(let results)? = provider.requests[1].turns.last else {
            Issue.record("no result went")
            return
        }
        #expect(results[0].isError == !goAhead)
    }

    @Test("Stopped while it asks or while its tools run, an answer's calls are still answered before the next question", arguments: [true, false])
    func aStop(whileAsking: Bool) async {
        let toolbox = Toolbox()
        if whileAsking { toolbox.permission = .ask(AskProposal(title: "Add a page?")) } else { toolbox.wait = .milliseconds(60) }
        let (ask, provider) = asking([one], toolbox: toolbox)
        ask.send("Add it", attaching: []) { [] }
        await until {
            guard let state = ask.turns[0].actions.first?.state else { return false }
            return whileAsking ? state != .running : !toolbox.calls.isEmpty
        }
        ask.stop()
        #expect(ask.turns[0].state == .stopped)
        toolbox.permission = .allowed
        ask.send("Again", attaching: []) { [] }
        await until { !ask.isAnswering }
        let kinds = provider.requests[1].turns.map { turn in
            switch turn {
            case .question: "question"
            case .answer: "answer"
            case .results: "results"
            }
        }
        #expect(kinds == ["question", "answer", "results", "question"])
    }

    @Test("A stopped answer runs nothing, and goes back as its words alone")
    func aStoppedAnswer() async {
        let toolbox = Toolbox()
        let (ask, provider) = session { [one] request in
            request.turns.count == 1
                ? [.event(.text("Partly "), after: .zero), .event(.call(one), after: .zero),
                   .event(.ended(.calls, nil, notesReplay), after: .seconds(5))]
                : ScriptedProvider.words("ok", every: .milliseconds(1))
        }
        ask.toolbox = toolbox
        ask.send("Check it", attaching: []) { [page] }
        await until { ask.turns.first?.answer == "Partly " }
        ask.stop()
        try? await Task.sleep(for: .milliseconds(30))
        #expect(toolbox.calls.isEmpty)
        ask.send("Again", attaching: []) { [] }
        await until { !ask.isAnswering }
        #expect(provider.requests[1].turns[1] == .answer(text: "Partly", replay: nil))
    }

    @Test("A declined answer runs nothing, and neither it nor its question is sent again")
    func aDeclinedAnswer() async {
        let toolbox = Toolbox()
        let (ask, provider) = session { [one] request in
            if case .question(text: "Check it", _, _)? = request.turns.last {
                return [.event(.text("No."), after: .zero), .event(.call(one), after: .zero), .event(.ended(.declined, nil, notesReplay), after: .zero)]
            }
            return ScriptedProvider.words("ok", every: .milliseconds(1))
        }
        ask.toolbox = toolbox
        ask.send("Check it", attaching: []) { [page] }
        await until { !ask.isAnswering }
        #expect(toolbox.calls.isEmpty)
        #expect(ask.turns[0].state == .ended(.declined))
        ask.send("Again", attaching: []) { [] }
        await until { !ask.isAnswering }
        #expect(provider.requests[1].turns.count == 1)
    }

    @Test("A break after the tools ran retries from there, and runs nothing twice")
    func aRetryPartWay() async {
        let toolbox = Toolbox()
        let attempts = Mutex(0)
        let (ask, provider) = session { [one] request in
            guard case .results = request.turns.last else { return ScriptedProvider.calls([one], after: .zero) }
            return attempts.withLock { $0 += 1; return $0 } == 1
                ? [.event(.text("Fix"), after: .zero), .fail(.busy, after: .zero)]
                : ScriptedProvider.words("Fixed.", every: .zero)
        }
        ask.toolbox = toolbox
        ask.send("Check it", attaching: []) { [page] }
        await until { !ask.isAnswering }
        #expect(ask.turns[0].state == .failed(.busy))
        ask.retry()
        await until { !ask.isAnswering }
        #expect(ask.turns[0].answer == "Fixed.")
        #expect(toolbox.calls.count == 1)
        #expect(provider.requests[2] == provider.requests[1])
    }

    @Test("Another provider's answer goes as its words, without its calls or what they gave")
    func aChangeOfProvider() {
        let sent: [RequestTurn] = [
            .question(text: "First?", images: [], context: nil),
            .answer(text: "Looking.", replay: notesReplay),
            .results([ToolResult(id: "n1", text: "Done.")]),
            .answer(text: "Fixed.", replay: notesReplay),
        ]
        #expect(AskSession.history(sent, for: .claude) == sent)
        #expect(AskSession.history(sent, for: .openAI) == [
            .question(text: "First?", images: [], context: nil),
            .answer(text: "Looking.", replay: nil),
            .answer(text: "Fixed.", replay: nil),
        ])
    }

    @Test("An answer that never stops looking is told to say what it has")
    func theLastLook() async {
        let toolbox = Toolbox()
        let (ask, provider) = session { [one] request in
            if case .results(let results)? = request.turns.last, results[0].isError { return ScriptedProvider.words("What I have.", every: .zero) }
            return ScriptedProvider.calls([one], after: .zero)
        }
        ask.toolbox = toolbox
        ask.send("Look", attaching: []) { [] }
        await until { !ask.isAnswering }
        #expect(ask.turns[0].answer == "What I have.")
        #expect(toolbox.calls.count == AskSession.maxRounds - 1)
        #expect(provider.requests.count == AskSession.maxRounds + 1)
    }
}

// MARK: - The provider's own tools

@Suite("Ask: the web and code")
@MainActor
struct AskHostedTests {
    private let page1 = URL(string: "https://www.nasa.gov/moon")!

    @Test("Claude is offered the web and code by version, and asked for the machine its code ran on again")
    func theRequest() throws {
        let asked = AskRequest(model: .claudeOpus, tools: [AssistantPrompt.placeNote], hosted: [.web, .code], turns: [
            .question(text: "One", images: [], context: nil),
            .answer(text: "", replay: AnswerReplay(provider: .claude, data: Data(#"[{"text":"a","type":"text"}]"#.utf8), container: "c_1")),
        ])
        let body = try #require(try JSONSerialization.jsonObject(with: try ClaudeProvider.httpRequest(for: asked, on: .key("k")).body) as? [String: Any])
        let tools = try #require(body["tools"] as? [[String: Any]])
        #expect(tools.map { $0["name"] as? String } == ["place_note", "web_search", "web_fetch", "code_execution"])
        #expect(tools.dropFirst().map { $0["type"] as? String } == ["web_search_20260318", "web_fetch_20260318", "code_execution_20260521"])
        #expect(body["container"] as? String == "c_1")
        let plain = AskRequest(model: .claudeOpus, turns: [.question(text: "One", images: [], context: nil)])
        let bare = try #require(try JSONSerialization.jsonObject(with: try ClaudeProvider.httpRequest(for: plain, on: .key("k")).body) as? [String: Any])
        #expect(bare["container"] == nil && (bare["tools"] as? [Any])?.isEmpty == true)
    }

    @Test("Claude's searches and code read as steps, its citations as links, and all of it goes back as it came")
    func claudesStream() throws {
        var reader = ClaudeStreamReader()
        func read(_ data: String) throws -> [AnswerEvent] { try reader.read(ServerSentEvent(name: nil, data: data)) }
        _ = try read(#"{"type":"content_block_start","index":0,"content_block":{"type":"server_tool_use","id":"s1","name":"web_search","input":{}}}"#)
        _ = try read(#"{"type":"content_block_delta","index":0,"delta":{"type":"input_json_delta","partial_json":"{\"query\":\"moon\"}"}}"#)
        #expect(try read(#"{"type":"content_block_stop","index":0}"#) == [.hosted(HostedStep(id: "s1", kind: .search, detail: "moon", state: .running))])
        #expect(try read(#"{"type":"content_block_start","index":1,"content_block":{"type":"web_search_tool_result","tool_use_id":"s1","content":[{"type":"web_search_result","url":"https://www.nasa.gov/moon","title":"Moon","encrypted_content":"x"}]}}"#)
            == [.hosted(HostedStep(id: "s1", kind: .search, state: .done))])
        #expect(try read(#"{"type":"content_block_start","index":2,"content_block":{"type":"bash_code_execution_tool_result","tool_use_id":"s2","content":{"type":"bash_code_execution_tool_result_error","error_code":"unavailable"}}}"#)
            == [.hosted(HostedStep(id: "s2", kind: .code, state: .failed))])
        _ = try read(#"{"type":"content_block_start","index":3,"content_block":{"type":"text","text":""}}"#)
        for _ in 0..<2 {
            _ = try read(#"{"type":"content_block_delta","index":3,"delta":{"type":"citations_delta","citation":{"type":"web_search_result_location","url":"https://www.nasa.gov/moon","title":"Moon","encrypted_index":"e","cited_text":"c"}}}"#)
        }
        _ = try read(#"{"type":"content_block_delta","index":3,"delta":{"type":"text_delta","text":"It is far."}}"#)
        #expect(try read(#"{"type":"content_block_stop","index":3}"#) == [.cite(title: "Moon", url: page1)])
        _ = try read(#"{"type":"message_delta","delta":{"stop_reason":"pause_turn","container":{"id":"c_9","expires_at":"x"}}}"#)
        guard case .ended(let reason, _, let replay)? = try read(#"{"type":"message_stop"}"#).first else {
            Issue.record("the answer did not end")
            return
        }
        #expect(reason == .paused && replay?.container == "c_9")
        let data = try #require(replay).data
        let blocks = try #require(try JSONSerialization.jsonObject(with: data) as? [[String: Any]])
        #expect((blocks[0]["input"] as? [String: Any])?["query"] as? String == "moon")
        #expect((blocks[3]["citations"] as? [Any])?.count == 2)
    }

    @Test("OpenAI is offered the same, but no code on a plan, and its items read as the same steps and links")
    func openAIs() throws {
        func types(onPlan: Bool) throws -> [String] {
            let data = try JSONEncoder().encode(OpenAIProvider.tools([AssistantPrompt.placeNote], hosted: [.web, .code], onPlan: onPlan))
            return try #require(try JSONSerialization.jsonObject(with: data) as? [[String: Any]]).compactMap { $0["type"] as? String }
        }
        #expect(try types(onPlan: false) == ["function", "web_search", "code_interpreter"])
        #expect(try types(onPlan: true) == ["namespace", "web_search"])
        var reader = OpenAIStreamReader()
        func read(_ data: String) throws -> [AnswerEvent] { try reader.read(ServerSentEvent(name: nil, data: data)) }
        #expect(try read(#"{"type":"response.output_item.added","output_index":0,"item":{"type":"web_search_call","id":"w","status":"in_progress"}}"#)
            == [.hosted(HostedStep(id: "w", kind: .search, state: .running))])
        #expect(try read(#"{"type":"response.output_item.done","output_index":0,"item":{"type":"web_search_call","id":"w","status":"completed","action":{"type":"search","query":"moon"}}}"#)
            == [.hosted(HostedStep(id: "w", kind: .search, detail: "moon", state: .done))])
        #expect(try read(#"{"type":"response.output_item.done","output_index":1,"item":{"type":"message","id":"m","content":[{"type":"output_text","text":"Far.","annotations":[{"type":"url_citation","url":"https://www.nasa.gov/moon","title":"Moon","start_index":0,"end_index":4}]}]}}"#)
            == [.cite(title: "Moon", url: page1)])
    }

    @Test("A paused answer is asked to go on, its steps settle in place, and a page cited twice is one link")
    func theSession() async {
        let url = page1
        let (ask, provider) = session { request in
            if case .question = request.turns.last {
                return [.event(.hosted(HostedStep(id: "s1", kind: .search, detail: "moon", state: .running)), after: .zero),
                        .event(.hosted(HostedStep(id: "s1", kind: .search, state: .done)), after: .zero),
                        .event(.ended(.paused, nil, notesReplay), after: .zero)]
            }
            return [.event(.text("It is far."), after: .zero), .event(.cite(title: "Moon", url: url), after: .zero),
                    .event(.text(" It moves."), after: .zero), .event(.cite(title: "Moon", url: url), after: .zero),
                    .event(.ended(.finished, nil, notesReplay), after: .zero)]
        }
        let toolbox = Toolbox()
        toolbox.hosted = [.web]
        ask.toolbox = toolbox
        ask.send("How far is the moon?", attaching: []) { [] }
        await until { !ask.isAnswering }
        let turn = ask.turns[0]
        #expect(provider.requests.count == 2 && provider.requests[1].turns.count == 2)
        #expect(provider.requests.allSatisfy { $0.hosted == [.web] })
        #expect(turn.steps.map(\.did) == ["Searched the web for “moon”"] && turn.steps[0].state == .done)
        #expect(turn.links == [AskLink(number: 1_001, title: "Moon", url: url)] && turn.links[0].site == "nasa.gov")
        #expect(turn.answer == "It is far. [1001] It moves. [1001]")
        #expect(turn.said == "It is far. (https://www.nasa.gov/moon) It moves. (https://www.nasa.gov/moon)")
        // Turned off, it is gone from the very next question.
        toolbox.hosted = []
        ask.send("And now?", attaching: []) { [] }
        await until { !ask.isAnswering }
        let next = provider.requests[2]
        #expect(next.hosted.isEmpty)
        #expect(next.turns.first == .question(text: "How far is the moon?", images: [], context: nil) && next.turns[1] == .answer(text: turn.said, replay: nil))
    }
}

extension AskHostedTests {
    @Test("A question refused for a tool its account hasn't got is asked again without it, and the app stands in from then on")
    func aRefusedTool() async {
        let (ask, provider) = session { request in
            request.hosted.contains(.web)
                ? [.fail(.refused("Web search is not enabled for this organization."), after: .zero)]
                : ScriptedProvider.words("Yes.", every: .zero, replay: notesReplay)
        }
        let toolbox = Toolbox()
        toolbox.hosted = [.web, .code]
        ask.toolbox = toolbox
        ask.send("One", attaching: []) { [page] }
        await until { !ask.isAnswering }
        #expect(ask.turns.map(\.answer) == ["Yes."] && ask.turns[0].state == .ended(.finished))
        #expect(provider.requests.map(\.hosted) == [[.web, .code], [.code]])
        #expect(toolbox.missing == [[], [.web]], "the app offers its own search instead")
        guard case .question(text: "One", let images, let context)? = provider.requests[1].turns.first else {
            Issue.record("the question did not go again")
            return
        }
        #expect(provider.requests[1].turns.count == 1 && images.count == 1 && context?.contains("Takes calculus") == true)
        ask.send("Two", attaching: []) { [] }
        await until { !ask.isAnswering }
        #expect(provider.requests.count == 3 && provider.requests[2].hosted == [.code])
        #expect(provider.requests[2].turns[1] == .answer(text: "Yes.", replay: notesReplay), "and the log goes on")
    }

    @Test("Any other refusal is the question's, and is said")
    func anotherRefusal() async {
        let (ask, provider) = session { _ in [.fail(.refused("Invalid image."), after: .zero)] }
        let toolbox = Toolbox()
        toolbox.hosted = [.web]
        ask.toolbox = toolbox
        ask.send("One", attaching: []) { [] }
        await until { !ask.isAnswering }
        #expect(ask.turns[0].state == .failed(.refused("Invalid image.")) && provider.requests.count == 1)
        #expect(HostedTool.refused(in: "ChatGPT plan usage doesn't support tools[1]") == [.web, .code])
    }
}

// MARK: - Compacting

@Suite("Ask: compacting a long chat")
@MainActor
struct AskCompactingTests {
    /// Answers "Answer n.", with `tokens` said to be used, and "The gist."
    /// when asked to sum up, or a failure when `fails`.
    private func chat(tokens: Int = 1_000, fails: Bool = false, wait: Duration = .zero) -> (AskSession, ScriptedProvider, Toolbox) {
        let toolbox = Toolbox()
        let made = session { request in
            let last = request.turns.last
            if case .question(text: AssistantPrompt.compact, _, _)? = last {
                return fails ? [.fail(.busy, after: wait)] : ScriptedProvider.words("The gist.", every: wait)
            }
            guard case .question(let text, _, _)? = last else { return [] }
            return [.event(.text("Answer to \(text)"), after: .zero), .event(.ended(.finished, AskUsage(input: tokens, output: 0), notesReplay), after: .zero)]
        }
        made.0.toolbox = toolbox
        return (made.0, made.1, toolbox)
    }

    private func ask(_ session: AskSession, _ questions: String...) async {
        for question in questions {
            session.send(question, attaching: []) { [page] }
            await until { !session.isAnswering }
        }
    }

    @Test("Compact asks with the log as it was, then goes on from the summary and the last two exchanges")
    func byHand() async {
        let (chat, provider, toolbox) = chat()
        #expect(!chat.canCompact, "there is nothing to compact")
        await ask(chat, "one", "two", "three")
        #expect(chat.holds(picture: 1))
        chat.compact()
        await until { !chat.isCompacting }
        #expect(provider.requests[3].turns.dropLast() == provider.requests[2].turns + [.answer(text: "Answer to three", replay: notesReplay)], "the asking is added, and nothing is edited")
        #expect(chat.summary?.text == "The gist." && chat.summary?.turns == 3)
        #expect(chat.turns.count == 3, "the person still has all of it")
        #expect(!chat.canCompact && !chat.holds(picture: 1), "its pictures are gone, so the page goes again")
        await ask(chat, "four")
        let sent = provider.requests[4].turns
        #expect(sent.dropLast() == [
            .question(text: "", images: [], context: AssistantPrompt.resuming("The gist.")),
            .question(text: "two", images: [], context: nil), .answer(text: "Answer to two", replay: nil),
            .question(text: "three", images: [], context: nil), .answer(text: "Answer to three", replay: nil),
        ])
        #expect(toolbox.contexts == [true, false, false, true], "and it is told again who the person is")
    }

    @Test("An answer that ends past the size chosen compacts the chat by itself; one short of it, or Never, doesn't", arguments: [
        (100_000, AskCompaction.at100K, true), (99_999, .at100K, false), (990_000, .never, false),
    ])
    func byItself(tokens: Int, picked: AskCompaction, compacts: Bool) async {
        let (chat, _, _) = chat(tokens: tokens)
        chat.compactionLimit = { AskCompaction.limit(picked, window: $0) }
        await ask(chat, "one")
        await until { !chat.isCompacting }
        #expect((chat.summary != nil) == compacts)
        #expect(AskCompaction.limit(nil, window: 1_000_000) == 800_000)
    }

    @Test("A question put while it compacts waits, and goes on from the summary")
    func aQuestionWaits() async {
        let (chat, provider, _) = chat(wait: .milliseconds(20))
        await ask(chat, "one")
        chat.compact()
        await ask(chat, "two")
        #expect(chat.turns.map(\.answer) == ["Answer to one", "Answer to two"])
        #expect(provider.requests.last?.turns.first == .question(text: "", images: [], context: AssistantPrompt.resuming("The gist.")))
    }

    @Test("One that fails says so and leaves the log as it was; a new chat leaves it behind")
    func failing() async {
        let (chat, provider, _) = chat(fails: true)
        await ask(chat, "one")
        chat.compact()
        await until { !chat.isCompacting }
        #expect(chat.compactingFailed && chat.summary == nil && chat.canCompact)
        await ask(chat, "two")
        #expect(provider.requests.last?.turns.first == provider.requests[0].turns.first)
        chat.compact()
        chat.startOver()
        try? await Task.sleep(for: .milliseconds(20))
        #expect(!chat.isCompacting && !chat.compactingFailed && chat.turns.isEmpty)
    }

    @Test("A chat opened again goes on from its summary, and every exchange since")
    func openedAgain() async {
        let (chat, _, _) = chat()
        await ask(chat, "one", "two", "three", "four", "five")
        let summary = ChatSummary(text: "The gist.", turns: 3, made: .now)
        let words = AskSession.log(of: chat.turns, after: summary).compactMap { if case .question(let text, _, _) = $0 { text } else { nil } }
        #expect(words == ["", "two", "three", "four", "five"])
    }
}

// MARK: - Chats and memory

/// Chats and memories in memory.
private actor Archive: AskArchive {
    var kept: [UUID: AskChat] = [:]
    var remembered: [Memory]
    init(_ memories: [Memory] = []) { remembered = memories }
    func chats() -> [AskChatEntry] { kept.values.map { AskChatEntry(id: $0.id, title: $0.title, updated: $0.updated, preview: "") } }
    func chat(_ id: UUID) -> AskChat? { kept[id] }
    func save(_ chat: AskChat) { kept[chat.id] = chat }
    func removeChat(_ id: UUID) { kept[id] = nil }
    func memories() -> [Memory] { remembered }
    func save(_ memories: [Memory]) { remembered = memories }
}

@Suite("Ask: chats and memory")
@MainActor
struct AskMemoryTests {
    private func chat(_ questions: [String], remembered: Int = 0) -> AskChat {
        let turns = questions.map { question in
            var turn = AskTurn(id: 1, question: question, attachments: [], modelName: "Opus 5.6", provider: .claude, state: .ended(.finished))
            turn.say("Compare it with 1/n².")
            return AskChat.Turn(turn)
        }
        return AskChat(id: UUID(), title: questions[0], created: .now, updated: .now, turns: turns, remembered: remembered)
    }

    @Test("A chat is kept as its words, and goes on from them")
    func resuming() async throws {
        let (ask, provider) = session { _ in ScriptedProvider.words("Yes.", every: .zero, replay: notesReplay) }
        ask.send("Does it converge?", attaching: [AskAttachment(title: "Page 7")]) { [page] }
        await until { !ask.isAnswering }
        let kept = AskChat(id: UUID(), title: "Series", created: .now, updated: .now, turns: ask.turns.map(AskChat.Turn.init))
        let data = try JSONEncoder().encode(kept)
        #expect(data.range(of: page.png) == nil && data.count < 2_000, "no picture and no provider's record is in it")
        let read = try JSONDecoder().decode(AskChat.self, from: data)
        #expect(read == kept)
        ask.resume(read.turns.enumerated().map { AskTurn($0.element, id: UInt64($0.offset + 1)) })
        #expect(ask.turns.map(\.answer) == ["Yes."] && !ask.isAnswering)
        ask.send("Why?", attaching: []) { [] }
        await until { !ask.isAnswering }
        #expect(provider.requests[1].turns == [
            .question(text: "Does it converge?", images: [], context: nil),
            .answer(text: "Yes.", replay: nil),
            .question(text: "Why?", images: [], context: nil),
        ])
    }

    @Test("The same thing is remembered once; a number that identifies someone, a password and an essay never are")
    func remembering() async throws {
        let archive = Archive()
        let book = MemoryBook(archive: archive)
        let first = try book.remember("Takes Calculus II.", topic: .courses, chat: nil).get()
        #expect(try book.remember("takes calculus ii", topic: .courses, chat: nil).get() == first)
        for text in ["", "My card is 4111 1111 1111 1111", "The password is swordfish", String(repeating: "a", count: 241)] {
            #expect(throws: MemoryBook.Refusal.self) { try book.remember(text, topic: .person, chat: nil).get() }
        }
        #expect(book.memories == [first])
        await book.settled()
        #expect(await archive.remembered == [first])
        #expect(book.brief()?.hasSuffix("- Takes Calculus II.") == true)
        book.forget(first.id)
        #expect(book.brief() == nil)
    }

    @Test("A memory with a last day is gone the day after it")
    func theLastDay() async throws {
        let friday = try #require(MemoryBook.day(from: "2026-12-25"))
        #expect(MemoryBook.day(from: "2026-13-40") == nil && MemoryBook.day(from: "soon") == nil)
        let exam = Memory(topic: .courses, text: "Has a calculus exam.", created: friday, until: friday, chat: nil)
        let during = MemoryBook(archive: Archive([exam]), now: { friday.addingTimeInterval(20 * 3600) })
        await during.load()
        #expect(during.brief()?.contains("(until 2026-12-25)") == true)
        let after = MemoryBook(archive: Archive([exam]), now: { friday.addingTimeInterval(26 * 3600) })
        await after.load()
        #expect(after.memories.isEmpty)
    }

    @Test("A chat that is left is named and gone over once, and what the person changed since is theirs")
    func theReview() async throws {
        let archive = Archive()
        let book = MemoryBook(archive: archive), history = ChatHistory(archive: archive)
        let hint = try book.remember("Wants full solutions.", topic: .preferences, chat: nil).get()
        let old = try book.remember("Finds series hard.", topic: .progress, chat: nil).get()
        let provider = ScriptedProvider { _ in
            ScriptedProvider.calls([ToolCall(id: "k", name: "keep", input: .object([
                "title": .string("Convergence tests"),
                "changes": .array([
                    .object(["do": .string("add"), "memory": .number(0), "topic": .string("courses"), "text": .string("Has a calculus exam on Friday."), "until": .string("2099-12-25")]),
                    .object(["do": .string("change"), "memory": .number(1), "topic": .string("preferences"), "text": .string("Wants a hint first."), "until": .string("")]),
                    .object(["do": .string("drop"), "memory": .number(2), "topic": .string("progress"), "text": .string(""), "until": .string("")]),
                    .object(["do": .string("drop"), "memory": .number(9), "topic": .string("progress"), "text": .string(""), "until": .string("")]),
                ]),
            ]))], after: .milliseconds(20))
        }
        let keeper = MemoryKeeper(
            providers: [.claude: provider], access: AssistantAccess(keys: MemoryKeyStore([.claude: "k"])), book: book, history: history
        )
        let left = chat(["Does the sum converge?"])
        history.save(left)
        let review = Task { await keeper.review(left.id, remembering: true) }
        try await Task.sleep(for: .milliseconds(5))
        book.change(old.id, to: "Series are fine now.")
        await review.value
        #expect(provider.requests.first?.model == .claudeHaiku)
        #expect(history.entries.map(\.title) == ["Convergence tests"])
        #expect(book.memories.map(\.text) == ["Wants a hint first.", "Series are fine now.", "Has a calculus exam on Friday."])
        #expect(book.memories[0].id == hint.id && book.memories[2].chat == left.id)
        await keeper.review(left.id, remembering: true)
        #expect(provider.requests.count == 1, "there is nothing new in it")
    }

    @Test("A deleted chat can be put back where it was until the list is put away, and then it is gone from the disk too")
    func deletingAChat() async throws {
        let archive = Archive(), history = ChatHistory(archive: archive)
        let chats = ["First", "Second", "Third"].enumerated().map { index, title in
            var chat = chat([title])
            chat.updated = Date(timeIntervalSince1970: Double(index))
            return chat
        }
        for chat in chats { history.save(chat) }
        history.remove(chats[1].id)
        #expect(history.shown.map(\.title) == ["Third", "First"] && history.deleted?.id == chats[1].id)
        #expect(await history.chat(chats[1].id) == nil, "nothing reads it meanwhile")
        history.putBack()
        #expect(history.shown.map(\.title) == ["Third", "Second", "First"] && history.deleted == nil)
        #expect(await history.chat(chats[1].id) == chats[1])

        history.remove(chats[0].id)
        history.remove(chats[2].id)
        await history.settled()
        #expect(await archive.kept.keys.sorted { $0.uuidString < $1.uuidString } == [chats[1].id, chats[2].id].sorted { $0.uuidString < $1.uuidString }, "the one before is gone for good")
        history.finishDeleting()
        await history.settled()
        #expect(await Array(archive.kept.keys) == [chats[1].id])
        history.putBack()
        #expect(history.shown.map(\.id) == [chats[1].id])

        // Gone on with after it was deleted, it is kept.
        history.remove(chats[1].id)
        history.save(chats[1])
        history.finishDeleting()
        await history.settled()
        #expect(await archive.kept[chats[1].id] == chats[1] && history.shown.count == 1)
    }

    @Test("A name the person gave a chat stays, through what is said after it and a helper that has another")
    func renamingAChat() async throws {
        let archive = Archive(), history = ChatHistory(archive: archive)
        var kept = chat(["Does the sum converge?"])
        history.save(kept)
        history.retitle(kept.id, to: "  Exam 2 ")
        history.retitle(kept.id, to: "   ")
        #expect(history.shown.map(\.title) == ["Exam 2"])
        let provider = ScriptedProvider { _ in
            ScriptedProvider.calls([ToolCall(id: "k", name: "keep", input: .object(["title": .string("Convergence tests"), "changes": .array([])]))], after: .zero)
        }
        let keeper = MemoryKeeper(
            providers: [.claude: provider], access: AssistantAccess(keys: MemoryKeyStore([.claude: "k"])), book: MemoryBook(archive: archive), history: history
        )
        await keeper.review(kept.id, remembering: true)
        #expect(provider.requests.count == 1 && history.shown.map(\.title) == ["Exam 2"])
        kept.turns += chat(["And this one?"]).turns
        history.save(kept)
        await history.settled()
        #expect(await archive.kept[kept.id]?.title == "Exam 2" && history.shown.map(\.title) == ["Exam 2"])
    }

    @Test("Looking back finds the chats that say it, best first")
    func lookingBack() async {
        let history = ChatHistory(archive: Archive())
        history.save(chat(["What is mitosis?"]))
        history.save(chat(["Does the harmonic series converge?"]))
        let found = await history.search("harmonic series")
        #expect(found.map(\.entry.title) == ["Does the harmonic series converge?"])
        #expect(await history.search("of it").isEmpty)
        #expect(history.matching("MITOSIS").count == 1)
        #expect(ChatHistory.title(for: String(repeating: "word ", count: 20)).count <= 49)
    }
}

@Suite("Ask: where a note goes")
struct NotePlacementTests {
    private let pageID = PageID()
    /// US Letter drawn at 2.5 pixels a point: 1530 by 1980.
    private var frame: NoteFrame {
        NoteFrame(page: pageID, pageNumber: 3, pageSize: (612, 792), origin: PagePoint(x: 0, y: 0), scale: 2.5, pixels: (1530, 1980))
    }
    /// A line of writing from (72, 100) to (300, 130).
    private var ground: [PageID: NoteGround] {
        [pageID: NoteGround(content: [PageRect(x: 72, y: 100, width: 228, height: 30)], labels: [])]
    }

    private func note(_ box: [Double], text: String = "add the limits", image: Int = 1) -> NoteRequest {
        NoteRequest(id: "n", image: image, text: text, box: box)
    }

    private func refusal(_ request: NoteRequest) -> String? {
        if case .failure(let refusal) = NotePlacement.place([request], frames: [frame], ground: ground)[0] { return refusal.reason }
        return nil
    }

    @Test("A box maps from the picture's pixels to the page exactly, and the label sits to its right")
    func aBoxMapsToThePage() throws {
        let result = NotePlacement.place([note([180, 250, 750, 325])], frames: [frame], ground: ground)
        guard case .success(let placed) = result[0] else {
            Issue.record("refused: \(result[0])")
            return
        }
        #expect(placed.page == pageID && placed.pageNumber == 3)
        #expect(placed.note.anchor == PageRect(x: 72, y: 100, width: 228, height: 30))
        #expect(placed.note.text == "add the limits")
        #expect(placed.note.rect.x == 72 + 228 + NotePlacement.gap, "to the right of the anchor")
        #expect(abs((placed.note.rect.y + placed.note.rect.height / 2) - 115) < 1, "centred on it")
        #expect(placed.note.rect.x + placed.note.rect.width <= 612 - NotePlacement.margin)
        #expect(placed.note.isValid)
    }

    @Test("On a board a label goes to the first side of its anchor that is clear, left of the middle and above it too, and nothing keeps it in")
    func aBoardHasNoEdges() throws {
        let board = NoteFrame(page: pageID, pageNumber: 2, pageSize: nil, origin: PagePoint(x: -1_000, y: -500), scale: 1, pixels: (1_000, 600))
        let ink = PageRect(x: -900, y: -400, width: 100, height: 30)
        func rect(beside content: [PageRect], labels: [PageRect] = []) throws -> PageRect {
            let placed = NotePlacement.place([note([100, 100, 200, 130])], frames: [board], ground: [pageID: NoteGround(content: [ink] + content, labels: labels)])[0]
            guard case .success(let made) = placed else { throw Refused() }
            #expect(made.note.anchor == ink)
            return made.note.rect
        }
        let right = PageRect(x: -795, y: -420, width: 400, height: 60), below = PageRect(x: -900, y: -368, width: 60, height: 60)
        let left = PageRect(x: -1_300, y: -420, width: 395, height: 60), above = PageRect(x: -900, y: -460, width: 60, height: 57)
        #expect(try rect(beside: []).x == -800 + NotePlacement.gap)
        #expect(try rect(beside: [right]).y > -370 && rect(beside: [right]).x == -900)
        #expect(try rect(beside: [right, below]).x < -900)
        #expect(try rect(beside: [right, below, left]).y < -400)
        let crowded = try rect(beside: [right, below, left, above])
        #expect(crowded.x == -800 + NotePlacement.gap, "with no side clear it goes to the right")
        #expect(board.place == "board 2")
        let bare = NotePlacement.place([note([600, 400, 700, 450])], frames: [board], ground: [pageID: NoteGround(content: [ink], labels: [])])[0]
        #expect(bare == .failure(NotePlacement.Refusal(reason: "the box covers no writing on board 2")))
    }

    private struct Refused: Error {}

    @Test("A box that does not hold is refused, in words that say why, and nothing is clamped")
    func refusals() {
        #expect(refusal(note([-5, 250, 750, 325]))?.contains("outside picture 1") == true)
        #expect(refusal(note([180, 250, 1600, 325]))?.contains("1530 by 1980") == true)
        #expect(refusal(note([750, 250, 180, 325]))?.contains("empty") == true)
        #expect(refusal(note([180, 250, 180, 325]))?.contains("empty") == true)
        #expect(refusal(note([180, 250, 750]))?.contains("four numbers") == true)
        #expect(refusal(note([180, .nan, 750, 325]))?.contains("four numbers") == true)
        #expect(refusal(note([180, 250, 750, 325], image: 2))?.contains("no picture 2") == true)
        #expect(refusal(note([180, 250, 750, 325], image: 0))?.contains("no picture 0") == true)
        #expect(refusal(note([180, 250, 750, 325], text: "  ")) == "the note has no text")
    }

    @Test("A box over blank paper is refused: a note is about something written")
    func aBoxOverBlankPaper() {
        #expect(refusal(note([100, 1500, 400, 1600])) == "the box covers no writing on page 3")
    }

    @Test("Near the page's right edge the label goes below its anchor, inside the page")
    func belowAtTheEdge() {
        let wide = [pageID: NoteGround(content: [PageRect(x: 400, y: 100, width: 150, height: 30)], labels: [])]
        guard case .success(let placed) = NotePlacement.place([note([1000, 250, 1375, 325])], frames: [frame], ground: wide)[0] else {
            Issue.record("refused")
            return
        }
        #expect(placed.note.rect.y >= 130, "below the anchor")
        #expect(placed.note.rect.x + placed.note.rect.width <= 612 - NotePlacement.margin, "inside the page")
    }

    @Test("Two notes whose labels would meet are stacked, the second below the first, and a label already on the page is kept clear of")
    func labelsDoNotCollide() {
        let two = [note([180, 250, 750, 325]), note([180, 260, 750, 320], text: "and here")]
        let results = NotePlacement.place(two, frames: [frame], ground: ground)
        guard case .success(let first) = results[0], case .success(let second) = results[1] else {
            Issue.record("refused: \(results)")
            return
        }
        #expect(!first.note.rect.intersects(second.note.rect) || second.note.rect.y >= first.note.rect.y + first.note.rect.height)
        #expect(second.note.rect.y > first.note.rect.y)
        let taken = [pageID: NoteGround(content: ground[pageID]!.content, labels: [first.note.rect])]
        guard case .success(let third) = NotePlacement.place([note([180, 250, 750, 325])], frames: [frame], ground: taken)[0] else {
            Issue.record("refused")
            return
        }
        #expect(third.note.rect.y >= first.note.rect.y + first.note.rect.height)
    }

    @Test("A label with no room before the page's foot is refused")
    func noRoomAtTheFoot() {
        let low = [pageID: NoteGround(content: [PageRect(x: 72, y: 760, width: 500, height: 25)], labels: [])]
        guard case .failure(let refusal) = NotePlacement.place([note([180, 1900, 1430, 1962])], frames: [frame], ground: low)[0] else {
            Issue.record("placed")
            return
        }
        #expect(refusal.reason == "there is no room for the note on page 3")
    }

    @Test("A picture of part of a page maps through its origin")
    func aRegionMapsThroughItsOrigin() {
        let region = NoteFrame(page: pageID, pageNumber: 3, pageSize: (612, 792), origin: PagePoint(x: 50, y: 80), scale: 4, pixels: (1200, 800))
        guard case .success(let placed) = NotePlacement.place([note([88, 80, 1000, 200])], frames: [region], ground: ground)[0] else {
            Issue.record("refused")
            return
        }
        #expect(placed.note.anchor == PageRect(x: 72, y: 100, width: 228, height: 30))
    }
}
