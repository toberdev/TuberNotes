import Foundation
import Synchronization
import Testing
@testable import TNAssistant
@testable import TNModel

private let picture = AskImage(png: Data([0x89, 0x50, 0x4E, 0x47]), width: 1400, height: 1800, title: "page 2")

/// A transport that answers every request with one recorded reply and
/// keeps what it was sent. No request leaves the machine.
private final class RecordedTransport: HTTPTransport {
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

private func collect(_ stream: AsyncThrowingStream<AnswerEvent, any Error>) async -> (events: [AnswerEvent], failure: (any Error)?) {
    var events: [AnswerEvent] = []
    do {
        for try await event in stream { events.append(event) }
        return (events, nil)
    } catch {
        return (events, error)
    }
}

/// Events as server-sent lines: each its data line and a blank one.
private func stream(_ events: [String]) -> [String] {
    events.flatMap { ["data: \($0)", ""] }
}

/// A Responses stream as the streaming events reference shows it: a
/// reasoning item, a message whose text arrives in two deltas, and a call
/// to place_note whose arguments arrive in pieces, then the end with usage.
private let recordedStream = stream([
    #"{"type":"response.created","response":{"id":"resp_1","status":"in_progress"},"sequence_number":0}"#,
    #"{"type":"response.output_item.added","output_index":0,"item":{"id":"rs_1","type":"reasoning","summary":[]},"sequence_number":1}"#,
    #"{"type":"response.output_item.done","output_index":0,"item":{"encrypted_content":"opaque","id":"rs_1","summary":[],"type":"reasoning"},"sequence_number":2}"#,
    #"{"type":"response.output_item.added","output_index":1,"item":{"id":"msg_1","status":"in_progress","type":"message","role":"assistant","content":[]},"sequence_number":3}"#,
    #"{"type":"response.output_text.delta","item_id":"msg_1","output_index":1,"content_index":0,"delta":"Problem 2 ","sequence_number":4,"logprobs":[]}"#,
    #"{"type":"response.output_text.delta","item_id":"msg_1","output_index":1,"content_index":0,"delta":"holds up.","sequence_number":5,"logprobs":[]}"#,
    #"{"type":"response.output_item.done","output_index":1,"item":{"content":[{"annotations":[],"text":"Problem 2 holds up.","type":"output_text"}],"id":"msg_1","role":"assistant","status":"completed","type":"message"},"sequence_number":6}"#,
    #"{"type":"response.function_call_arguments.delta","item_id":"fc_1","output_index":2,"delta":"{\"image\":1,","sequence_number":7}"#,
    #"{"type":"response.function_call_arguments.done","item_id":"fc_1","output_index":2,"arguments":"{\"image\":1,\"text\":\"a slip here\",\"box\":[10,20,300,60]}","sequence_number":8}"#,
    #"{"type":"response.output_item.done","output_index":2,"item":{"arguments":"{\"image\":1,\"text\":\"a slip here\",\"box\":[10,20,300,60]}","call_id":"call_1","id":"fc_1","name":"place_note","status":"completed","type":"function_call"},"sequence_number":9}"#,
    #"{"type":"response.completed","response":{"id":"resp_1","status":"completed","usage":{"input_tokens":2100,"input_tokens_details":{"cached_tokens":0},"output_tokens":64,"total_tokens":2164}},"sequence_number":10}"#,
])

/// The recorded answer as it goes back: every item, in output order, as it
/// was done.
private let replayOfRecordedStream = AnswerReplay(provider: .openAI, data: Data(
    #"[{"encrypted_content":"opaque","id":"rs_1","summary":[],"type":"reasoning"},{"content":[{"annotations":[],"text":"Problem 2 holds up.","type":"output_text"}],"id":"msg_1","role":"assistant","status":"completed","type":"message"},{"arguments":"{\"image\":1,\"text\":\"a slip here\",\"box\":[10,20,300,60]}","call_id":"call_1","id":"fc_1","name":"place_note","status":"completed","type":"function_call"}]"#.utf8
))

@Suite("Ask: OpenAI's Responses API")
struct OpenAIProviderTests {
    private let request = AskRequest(model: .gptSol, tools: [AssistantPrompt.placeNote], turns: [
        .question(text: "First?", images: [picture], context: nil),
        .answer(text: "First answer.", replay: nil),
        .question(text: "Check my work", images: [], context: nil),
    ])

    @Test("A recorded stream reads as its text, its call whole, and its end with the usage and every item to send back")
    func aRecordedStream() async {
        let result = await collect(OpenAIProvider(transport: RecordedTransport(lines: recordedStream)).answer(request, on: .key("k")))
        #expect(result.failure == nil)
        #expect(result.events == [
            .text("Problem 2 "),
            .text("holds up."),
            .call(AssistantPrompt.noteCall(id: "call_1", image: 1, text: "a slip here", box: [10, 20, 300, 60])),
            .ended(.calls, AskUsage(input: 2100, output: 64), replayOfRecordedStream),
        ])
    }

    @Test("The request is the Responses API's: the endpoint, the key as a bearer, nothing stored, and the turns as items")
    func theRequest() throws {
        let http = try OpenAIProvider.httpRequest(for: request, on: .key("secret-key"))
        #expect(http.url.absoluteString == "https://api.openai.com/v1/responses")
        #expect(http.headers["authorization"] == "Bearer secret-key")
        #expect(!http.url.absoluteString.contains("secret-key"), "the key never rides in the URL")
        let body = try #require(try JSONSerialization.jsonObject(with: http.body) as? [String: Any])
        #expect(body["model"] as? String == "gpt-6.2-sol")
        #expect(body["stream"] as? Bool == true)
        #expect(body["store"] as? Bool == false, "nothing of the conversation is kept on OpenAI's side")
        #expect(body["instructions"] as? String == AssistantPrompt.system)
        #expect((body["reasoning"] as? [String: Any])?["effort"] as? String == "medium")
        #expect(body["previous_response_id"] == nil && body["conversation"] == nil, "the history goes with the request")
        let tools = try #require(body["tools"] as? [[String: Any]])
        #expect(tools.count == 1)
        #expect(tools[0]["type"] as? String == "function")
        #expect(tools[0]["name"] as? String == "place_note")
        #expect(tools[0]["strict"] as? Bool == true)
        #expect((tools[0]["parameters"] as? [String: Any])?["required"] as? [String] == ["image", "text", "box"])
        #expect(body["tool_choice"] == nil, "the model chooses")
        let input = try #require(body["input"] as? [[String: Any]])
        #expect(input.map { $0["role"] as? String } == ["user", "assistant", "user"])
        let first = try #require(input[0]["content"] as? [[String: Any]])
        #expect(first.map { $0["type"] as? String } == ["input_image", "input_text", "input_text"], "the picture goes before the words")
        #expect(first[0]["image_url"] as? String == "data:image/png;base64,\(picture.png.base64EncodedString())")
        #expect(first[0]["detail"] as? String == "high")
        #expect(first[1]["text"] as? String == "Picture 1 is page 2, 1400 by 1800 pixels.")
        #expect(first[2]["text"] as? String == "First?")
        #expect(input[1]["content"] as? String == "First answer.", "an answer with nothing to send back goes as its words")
        let last = try #require(input[2]["content"] as? [[String: Any]])
        #expect(last.count == 1 && last[0]["text"] as? String == "Check my work")
    }

    @Test("An answer goes back as its items, and what became of its calls follows it")
    func theReplay() throws {
        let asked = AskRequest(model: .gptAstra, turns: [
            .question(text: "First?", images: [picture], context: nil),
            .answer(text: "Problem 2 holds up.", replay: replayOfRecordedStream),
            .results([ToolResult(id: "call_1", text: "Not placed: the box covers no writing on page 2.", isError: true)]),
            .answer(text: "", replay: replayOfRecordedStream),
            .results([ToolResult(id: "call_1", text: "Picture 2 is page 3.", images: [picture])]),
        ])
        let body = try #require(try JSONSerialization.jsonObject(with: try OpenAIProvider.httpRequest(for: asked, on: .key("k")).body) as? [String: Any])
        let input = try #require(body["input"] as? [[String: Any]])
        #expect(input.map { $0["type"] as? String } == ["message", "reasoning", "message", "function_call", "function_call_output", "reasoning", "message", "function_call", "function_call_output"])
        #expect(input[1]["encrypted_content"] as? String == "opaque", "the reasoning goes back as it came")
        #expect(input[3]["call_id"] as? String == "call_1")
        #expect(input[4]["call_id"] as? String == "call_1")
        #expect(input[4]["output"] as? String == "Not placed: the box covers no writing on page 2.")
        #expect((input[8]["output"] as? [[String: Any]])?.map { $0["type"] as? String } == ["input_image", "input_text"], "a picture a tool gave goes as one")
    }

    @Test("An answer Claude gave goes to OpenAI as its words alone")
    func anotherProvidersAnswer() throws {
        let claude = AnswerReplay(provider: .claude, data: Data(#"[{"text":"From Claude.","type":"text"}]"#.utf8))
        let asked = AskRequest(model: .gptLuna, turns: [
            .question(text: "First?", images: [], context: nil),
            .answer(text: "From Claude.", replay: claude),
            .question(text: "And you?", images: [], context: nil),
        ])
        let body = try #require(try JSONSerialization.jsonObject(with: try OpenAIProvider.httpRequest(for: asked, on: .key("k")).body) as? [String: Any])
        let input = try #require(body["input"] as? [[String: Any]])
        #expect(input.count == 3)
        #expect(input[1]["role"] as? String == "assistant" && input[1]["content"] as? String == "From Claude.")
    }

    @Test("A refused key, a rate limit with its wait, a spent quota, an outage and a bad request each read as their failure")
    func refusals() async {
        func failure(_ status: Int, headers: [String: String] = [:], body: String = "") async -> AskFailure? {
            let transport = RecordedTransport(status: status, headers: headers, lines: [body])
            return await collect(OpenAIProvider(transport: transport).answer(request, on: .key("k"))).failure as? AskFailure
        }
        #expect(await failure(401) == .keyRefused)
        #expect(await failure(403) == .keyRefused)
        #expect(await failure(429, headers: ["retry-after": "20"]) == .rateLimited(retryAfter: 20))
        let quota = #"{"error":{"message":"You exceeded your current quota.","type":"insufficient_quota","param":null,"code":"insufficient_quota"}}"#
        #expect(await failure(429, body: quota) == .refused("You exceeded your current quota."), "waiting does not help a spent quota")
        #expect(await failure(503) == .busy)
        let bad = #"{"error":{"message":"Invalid image.","type":"invalid_request_error","param":"input","code":null}}"#
        #expect(await failure(400, body: bad) == .refused("Invalid image."))
    }

    @Test("A cut-off, a filtered answer and a refusal end as cut off and declined; a failure and an error event throw")
    func endings() async {
        func ending(_ events: [String]) async -> (events: [AnswerEvent], failure: AskFailure?) {
            let result = await collect(OpenAIProvider(transport: RecordedTransport(lines: stream(events))).answer(request, on: .key("k")))
            return (result.events, result.failure as? AskFailure)
        }
        let cut = await ending([#"{"type":"response.incomplete","response":{"status":"incomplete","incomplete_details":{"reason":"max_output_tokens"},"usage":null}}"#])
        #expect(cut.events == [.ended(.cutOff, nil, AnswerReplay(provider: .openAI, data: Data("[]".utf8)))])
        let filtered = await ending([#"{"type":"response.incomplete","response":{"status":"incomplete","incomplete_details":{"reason":"content_filter"}}}"#])
        #expect(filtered.events.last.map { if case .ended(.declined, _, _) = $0 { true } else { false } } == true)
        let refused = await ending([
            #"{"type":"response.output_item.done","output_index":0,"item":{"content":[{"refusal":"I can't help with that.","type":"refusal"}],"id":"msg_1","role":"assistant","status":"completed","type":"message"}}"#,
            #"{"type":"response.completed","response":{"status":"completed","usage":{"input_tokens":10,"output_tokens":5}}}"#,
        ])
        #expect(refused.events.last.map { if case .ended(.declined, _, _) = $0 { true } else { false } } == true)
        let failed = await ending([#"{"type":"response.failed","response":{"status":"failed","error":{"code":"server_error","message":"The model failed to generate a response."}}}"#])
        #expect(failed.failure == .busy)
        let error = await ending([
            #"{"type":"response.output_text.delta","item_id":"msg_1","output_index":0,"content_index":0,"delta":"Half","sequence_number":1}"#,
            #"{"type":"error","code":"ERR_SOMETHING","message":"Something went wrong","param":null,"sequence_number":2}"#,
        ])
        #expect(error.events == [.text("Half")], "the text before the error is kept")
        #expect(error.failure == .broken("Something went wrong"))
        let stopped = await ending([#"{"type":"response.output_text.delta","item_id":"msg_1","output_index":0,"content_index":0,"delta":"Half","sequence_number":1}"#])
        #expect(stopped.failure == .broken("the answer stopped before its end"))
    }

    @Test("A call whose arguments do not parse, or to a tool that isn't one, is still a call, for the toolbox to refuse")
    func anUnreadableCall() async {
        let lines = stream([
            #"{"type":"response.output_item.done","output_index":0,"item":{"arguments":"{\"image\":","call_id":"call_9","id":"fc_9","name":"place_note","type":"function_call"}}"#,
            #"{"type":"response.output_item.done","output_index":1,"item":{"arguments":"{}","call_id":"call_10","id":"fc_10","name":"draw_ink","type":"function_call"}}"#,
            #"{"type":"response.completed","response":{"status":"completed","usage":{"input_tokens":10,"output_tokens":5}}}"#,
        ])
        let result = await collect(OpenAIProvider(transport: RecordedTransport(lines: lines)).answer(request, on: .key("k")))
        #expect(result.failure == nil)
        #expect(Array(result.events.prefix(2)) == [
            .call(ToolCall(id: "call_9", name: "place_note", input: .object([:]))),
            .call(ToolCall(id: "call_10", name: "draw_ink", input: .object([:]))),
        ])
    }

    @Test("A page for OpenAI is drawn within high detail's limits, so it is read as it is")
    func thePicturesSize() {
        let limits = ProviderID.openAI.imageLimits
        let size = limits.largest(forPageWidth: 612, height: 792)
        let patches = ((size.width + 31) / 32) * ((size.height + 31) / 32)
        #expect(size.width <= 2048 && size.height <= 2048)
        #expect(patches <= 2500)
        #expect(patches > 2400, "and as large as they allow")
        #expect(abs(Double(size.width) / Double(size.height) - 612.0 / 792.0) < 0.01)
    }

    @Test("What the reasoning is about is its heading, or its first sentence")
    func thoughts() throws {
        #expect(OpenAIStreamReader.title(of: "**Comparing the bars**\n\nThe first bar…") == "Comparing the bars")
        #expect(OpenAIStreamReader.title(of: "I need the limits. Then I check.") == "I need the limits")
        #expect(OpenAIStreamReader.title(of: "\n") == nil)
        var reader = OpenAIStreamReader()
        let event = ServerSentEvent(name: nil, data: #"{"type":"response.reasoning_summary_text.done","text":"**Checking the area**\n\nIt is 1."}"#)
        #expect(try reader.read(event) == [.thought("Checking the area")])
    }

    @Test("Each provider offers three models, grouped in the menu's order, and Claude's earlier versions after")
    func theMenu() {
        #expect(AskModel.offered(by: .claude, earlier: true) == [.claudeOpusEarlier, .claudeSonnetEarlier])
        #expect(AskModel.offered(by: .openAI, earlier: true).isEmpty)
        #expect(AskModel.claudeOpus.name == "Opus 5.6" && AskModel.claudeSonnet.rawValue == "claude-sonnet-5-6")
        #expect(AskModel.offered(by: .claude) == [.claudeOpus, .claudeSonnet, .claudeHaiku])
        #expect(AskModel.offered(by: .openAI) == [.gptAstra, .gptSol, .gptLuna])
        #expect(AskModel.allCases.map(\.rawValue).filter { $0.hasPrefix("gpt") } == ["gpt-6.3-astra", "gpt-6.2-sol", "gpt-6-luna"])
    }
}

@Suite("Ask: OpenAI on a ChatGPT plan")
struct OpenAIPlanTests {
    private let request = AskRequest(model: .gptSol, tools: [AssistantPrompt.placeNote], turns: [.question(text: "Check my work", images: [picture], context: nil)])

    @Test("A plan's request carries its token as the bearer, has no output cap, and puts the note tool in a namespace")
    func thePlansRequest() throws {
        let http = try OpenAIProvider.httpRequest(for: request, on: .chatGPTPlan(accessToken: "plan-token"))
        #expect(http.url.absoluteString == "https://api.openai.com/v1/responses")
        #expect(http.headers["authorization"] == "Bearer plan-token")
        let body = try #require(try JSONSerialization.jsonObject(with: http.body) as? [String: Any])
        #expect(body["store"] as? Bool == false)
        #expect(body["stream"] as? Bool == true)
        #expect(body["max_output_tokens"] == nil, "the plan's route refuses an output cap")
        #expect(body["previous_response_id"] == nil)
        let tools = try #require(body["tools"] as? [[String: Any]])
        #expect(tools.count == 1)
        #expect(tools[0]["type"] as? String == "namespace")
        #expect(tools[0]["name"] as? String == "notebook")
        let inner = try #require(tools[0]["tools"] as? [[String: Any]])
        #expect(inner.count == 1)
        #expect(inner[0]["type"] as? String == "function" && inner[0]["name"] as? String == "place_note" && inner[0]["strict"] as? Bool == true)
        let input = try #require(body["input"] as? [[String: Any]])
        #expect(input.allSatisfy { $0["role"] as? String != "system" }, "the instructions go as instructions, never a system item")

        let keyed = try #require(try JSONSerialization.jsonObject(with: try OpenAIProvider.httpRequest(for: request, on: .key("k")).body) as? [String: Any])
        #expect(keyed["max_output_tokens"] as? Int == OpenAIProvider.maxOutputTokens, "a key's request keeps its cap")
        #expect((keyed["tools"] as? [[String: Any]])?.first?["type"] as? String == "function")
    }

    @Test("A namespaced call is a call as any is")
    func aNamespacedCall() async {
        let lines = stream([
            #"{"type":"response.output_item.done","output_index":0,"item":{"arguments":"{\"image\":1,\"text\":\"here\",\"box\":[1,2,3,4]}","call_id":"call_1","id":"fc_1","name":"place_note","namespace":"notebook","type":"function_call"}}"#,
            #"{"type":"response.completed","response":{"status":"completed","usage":{"input_tokens":10,"output_tokens":5}}}"#,
        ])
        let result = await collect(OpenAIProvider(transport: RecordedTransport(lines: lines)).answer(request, on: .chatGPTPlan(accessToken: "t")))
        #expect(result.events.first == .call(AssistantPrompt.noteCall(id: "call_1", image: 1, text: "here", box: [1, 2, 3, 4])))
    }

    @Test("The plan's refusals read as what they are, and a key's 401 is still the key's")
    func thePlansRefusals() async {
        func failure(_ status: Int, _ body: String = "", onPlan: Bool = true) async -> AskFailure? {
            let transport = RecordedTransport(status: status, lines: [body])
            let credential: AskCredential = onPlan ? .chatGPTPlan(accessToken: "t") : .key("k")
            return await collect(OpenAIProvider(transport: transport).answer(request, on: credential)).failure as? AskFailure
        }
        func error(_ code: String, _ param: String? = nil) -> String {
            #"{"error":{"message":"m","type":"invalid_request_error","param":\#(param.map { "\"\($0)\"" } ?? "null"),"code":"\#(code)"}}"#
        }
        #expect(await failure(401) == .signInEnded)
        #expect(await failure(401, error("subscription_sharing_invalid_user")) == .signInEnded)
        #expect(await failure(401, onPlan: false) == .keyRefused)
        #expect(await failure(403, error("subscription_sharing_user_not_eligible")) == .planNotEligible)
        #expect(await failure(403, #"{"detail":"Direct routing isn't permitted in this region."}"#) == .refused("Direct routing isn't permitted in this region."),
                "an admission's words are shown, not matched")
        #expect(await failure(429, error("subscription_sharing_usage_limit_exceeded")) == .planLimitReached)
        #expect(await failure(503, error("subscription_sharing_usage_unavailable")) == .busy)
        #expect(await failure(503, #"{"detail":"unavailable"}"#) == .busy)
        #expect(await failure(400, error("subscription_sharing_unsupported_capability", "tools[0]")) == .refused("ChatGPT plan usage doesn't support tools[0]"))
        #expect(await failure(403, error("chatpass_v2_scope_not_authorized")) == .refused("m"))
    }

    @Test("A usage limit reached once the answer is streaming ends it as the limit")
    func aLimitMidStream() async {
        let lines = stream([
            #"{"type":"response.output_text.delta","item_id":"msg_1","output_index":0,"content_index":0,"delta":"Half","sequence_number":1}"#,
            #"{"type":"response.failed","response":{"status":"failed","error":{"code":"subscription_sharing_usage_limit_exceeded","message":"Usage limit reached."}}}"#,
        ])
        let result = await collect(OpenAIProvider(transport: RecordedTransport(lines: lines)).answer(request, on: .chatGPTPlan(accessToken: "t")))
        #expect(result.events == [.text("Half")])
        #expect(result.failure as? AskFailure == .planLimitReached)
        #expect(AskFailure.planLimitReached.isRetryable == false, "asking again does not help a limit")
    }
}
