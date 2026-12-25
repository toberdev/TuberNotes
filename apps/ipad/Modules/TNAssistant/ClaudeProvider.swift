import Foundation
import TNCore

/// Anthropic's Messages API, streamed: one request per question and one
/// more each time an answer calls its tools, everything before it sent
/// again unchanged, and the answer read as server-sent events (Anthropic,
/// "Streaming messages", "Messages", "Handle tool calls" and "Thinking
/// titles", read 2026-12-22).
package struct ClaudeProvider: AssistantProvider {
    package static let endpoint = URL(string: "https://api.anthropic.com/v1/messages")!
    package static let apiVersion = "2026-10-21"
    /// Room for a long answer and the thinking before it, which counts
    /// toward it at every effort. A stream does not time out on it.
    package static let maxTokens = 64_000
    /// What lets thinking come back as titles, a few words at a time while
    /// it goes on.
    package static let betas = "thinking-display-titles-2026-12-01"

    private let transport: any HTTPTransport

    package init(transport: any HTTPTransport) {
        self.transport = transport
    }

    package func answer(_ request: AskRequest, on credential: AskCredential) -> AsyncThrowingStream<AnswerEvent, any Error> {
        let transport = self.transport
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let response = try await transport.send(Self.httpRequest(for: request, on: credential))
                    guard response.status == 200 else {
                        throw await Self.failure(status: response.status, headers: response.headers, body: response.lines)
                    }
                    var parser = ServerSentEventParser()
                    var reader = ClaudeStreamReader()
                    for try await line in response.lines {
                        guard let event = parser.read(line) else { continue }
                        for answer in try reader.read(event) { continuation.yield(answer) }
                        if reader.isEnded { break }
                    }
                    if !reader.isEnded, let last = parser.finish() {
                        for answer in try reader.read(last) { continuation.yield(answer) }
                    }
                    guard reader.isEnded else { throw AskFailure.broken("the answer stopped before its end") }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    // MARK: The request

    /// Claude is asked on a key alone: Anthropic offers other apps no plan
    /// to spend (`Docs/Contract.md`, *The assistant*).
    package static func httpRequest(for request: AskRequest, on credential: AskCredential) throws -> HTTPRequest {
        guard case .key(let key) = credential else {
            TNPrecondition.fail("Claude is asked on a key, never on a ChatGPT plan")
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return HTTPRequest(
            url: endpoint,
            headers: [
                "content-type": "application/json",
                "x-api-key": key,
                "anthropic-version": apiVersion,
                "anthropic-beta": betas,
            ],
            body: try encoder.encode(try Body(request))
        )
    }

    /// The request body, as Anthropic documents it. Every model offered
    /// thinks as much as the question needs, up to the effort the person
    /// set, and says what about in titles.
    struct Body: Encodable {
        let model: String
        let max_tokens: Int
        let stream: Bool
        let system: String
        let thinking: Thinking
        let output_config: OutputConfig
        /// The whole prefix cached as one, so a follow-up pays the page's
        /// picture once.
        let cache_control: CacheControl
        let tools: [Offer]
        /// The machine an earlier answer's code ran on.
        let container: String?
        let messages: [Message]

        init(_ request: AskRequest) throws {
            model = request.model.rawValue
            max_tokens = ClaudeProvider.maxTokens
            stream = true
            system = request.system
            thinking = Thinking(type: "adaptive", display: "titles")
            output_config = OutputConfig(effort: request.effort.rawValue)
            cache_control = CacheControl(type: "ephemeral")
            tools = request.tools.map { .own(Tool($0)) } + HostedTool.allCases.filter(request.hosted.contains).flatMap(Hosted.offered).map(Offer.hosted)
            container = request.turns.reversed().lazy.compactMap { turn in
                if case .answer(_, let replay) = turn, replay?.provider == .claude { replay?.container } else { nil }
            }.first
            messages = try request.turns.map(Message.init)
        }
    }

    struct Thinking: Encodable {
        let type: String
        let display: String
    }

    struct OutputConfig: Encodable { let effort: String }
    struct CacheControl: Encodable { let type: String }

    /// A tool as the API defines one: strict, so a call's input is the
    /// schema's shape, though the tool still checks every value. The choice
    /// is left to the model: a forced choice is refused on these models.
    struct Tool: Encodable {
        let name: String
        let description: String
        let strict: Bool
        let input_schema: JSONValue

        init(_ tool: ToolDefinition) {
            name = tool.name
            description = tool.description
            strict = true
            input_schema = tool.schema
        }
    }

    /// A tool Anthropic runs, by its version and name (Anthropic, "Web
    /// search tool", "Web fetch tool" and "Code execution tool", read
    /// 2026-12-22). The web's own versions sift what they find with code
    /// before the model reads it, so a search costs few tokens, and with one
    /// of them offered code runs at no charge of its own.
    struct Hosted: Encodable {
        let type: String
        let name: String
        let max_uses: Int?

        static func offered(_ tool: HostedTool) -> [Hosted] {
            switch tool {
            case .web: [
                Hosted(type: "web_search_20260318", name: "web_search", max_uses: 8),
                Hosted(type: "web_fetch_20260318", name: "web_fetch", max_uses: 8),
            ]
            case .code: [Hosted(type: "code_execution_20260521", name: "code_execution", max_uses: nil)]
            }
        }
    }

    enum Offer: Encodable {
        case own(Tool)
        case hosted(Hosted)

        func encode(to encoder: any Encoder) throws {
            switch self {
            case .own(let tool): try tool.encode(to: encoder)
            case .hosted(let tool): try tool.encode(to: encoder)
            }
        }
    }

    struct Message: Encodable {
        let role: String
        let content: [Block]

        init(_ turn: RequestTurn) throws {
            switch turn {
            case .question(let text, let images, let context):
                role = "user"
                // What the app says first, then the pictures, each said what
                // it is and how big, and the words, as Anthropic advises.
                content = (context.map { [Block.text($0)] } ?? [])
                    + images.map(Block.image)
                    + (AssistantPrompt.pictures(images).map { [Block.text($0)] } ?? [])
                    + (text.isEmpty ? [] : [Block.text(text)])
            case .results(let results):
                // All of them in one message, which is what the API requires
                // of an answer that called several tools at once.
                role = "user"
                content = results.map(Block.result)
            case .answer(let text, let replay):
                role = "assistant"
                if let replay, replay.provider == .claude {
                    guard case .array(let blocks) = try JSONDecoder().decode(JSONValue.self, from: replay.data) else {
                        throw AskFailure.broken("an earlier answer could not be sent again")
                    }
                    content = blocks.map(Block.raw)
                } else {
                    content = [Block.text(text)]
                }
            }
        }
    }

    enum Block: Encodable {
        case text(String)
        case image(AskImage)
        case result(ToolResult)
        /// A block of an earlier answer, as the API gave it.
        case raw(JSONValue)

        private enum Keys: String, CodingKey { case type, text, source, tool_use_id, content, is_error }
        private enum SourceKeys: String, CodingKey { case type, media_type, data }

        func encode(to encoder: any Encoder) throws {
            if case .raw(let value) = self {
                try value.encode(to: encoder)
                return
            }
            var container = encoder.container(keyedBy: Keys.self)
            switch self {
            case .text(let text):
                try container.encode("text", forKey: .type)
                try container.encode(text, forKey: .text)
            case .image(let image):
                try container.encode("image", forKey: .type)
                var source = container.nestedContainer(keyedBy: SourceKeys.self, forKey: .source)
                try source.encode("base64", forKey: .type)
                try source.encode("image/png", forKey: .media_type)
                try source.encode(image.png.base64EncodedString(), forKey: .data)
            case .result(let result):
                try container.encode("tool_result", forKey: .type)
                try container.encode(result.id, forKey: .tool_use_id)
                if result.images.isEmpty {
                    try container.encode(result.text, forKey: .content)
                } else {
                    try container.encode(result.images.map(Block.image) + [.text(result.text)], forKey: .content)
                }
                if result.isError { try container.encode(true, forKey: .is_error) }
            case .raw:
                break
            }
        }
    }

    // MARK: Failures

    /// A refused request, in the failure it is. The body is Anthropic's
    /// error object; when it cannot be read the status alone decides.
    static func failure(status: Int, headers: [String: String], body: AsyncThrowingStream<String, any Error>) async -> AskFailure {
        var text = ""
        do {
            for try await line in body where text.utf8.count < 16_384 { text += line }
        } catch {}
        let message = (try? JSONDecoder().decode(ErrorEnvelope.self, from: Data(text.utf8)))?.error.message
        switch status {
        case 401, 403: return .keyRefused
        case 429: return .rateLimited(retryAfter: headers["retry-after"].flatMap { Int($0) })
        case 500...599: return .busy
        default: return .refused(message ?? "the request was refused (\(status))")
        }
    }

    struct ErrorEnvelope: Decodable {
        struct Detail: Decodable {
            let type: String
            let message: String
        }
        let error: Detail
    }
}

/// The stream's events, in order, to the answer's. Pure, so a recorded
/// stream is a test. Events and blocks this build does not use, a ping, a
/// thinking block, or a kind added after it, are passed over for the pane,
/// and kept whole for the answer's replay: the API adds them, and reading
/// by field is what Anthropic asks of a client. Each block is assembled
/// from its start and its deltas, as the API streams it, so the answer goes
/// back as it came: its reasoning, its prose, and its calls.
package struct ClaudeStreamReader: Sendable {
    private(set) var isEnded = false
    private var stop: StopReason?
    private var input = 0
    private var output = 0
    /// The answer's blocks by index, as they stand.
    private var blocks: [Int: JSONValue] = [:]
    /// The machine the answer's code ran on, when any did.
    private var container: String?
    /// A tool call's input, as the JSON fragments have arrived.
    private var inputs: [Int: String] = [:]

    package init() {}

    private struct Event: Decodable {
        struct Delta: Decodable {
            let type: String?
            let text: String?
            let thinking: String?
            let signature: String?
            let partial_json: String?
            let stop_reason: String?
            let citation: JSONValue?
            let container: Container?
        }
        struct Usage: Decodable {
            let input_tokens: Int?
            let output_tokens: Int?
            let cache_read_input_tokens: Int?
            let cache_creation_input_tokens: Int?
        }
        struct Container: Decodable { let id: String? }
        struct Start: Decodable {
            let usage: Usage?
            let container: Container?
        }
        let type: String
        let index: Int?
        let content_block: JSONValue?
        let delta: Delta?
        let usage: Usage?
        let message: Start?
        let error: ClaudeProvider.ErrorEnvelope.Detail?
    }

    package mutating func read(_ event: ServerSentEvent) throws -> [AnswerEvent] {
        let decoded: Event
        do {
            decoded = try JSONDecoder().decode(Event.self, from: Data(event.data.utf8))
        } catch {
            throw AskFailure.broken("an event did not read")
        }
        switch decoded.type {
        case "message_start":
            if let id = decoded.message?.container?.id { container = id }
            if let usage = decoded.message?.usage {
                input = (usage.input_tokens ?? 0) + (usage.cache_read_input_tokens ?? 0) + (usage.cache_creation_input_tokens ?? 0)
            }
            return []
        case "content_block_start":
            guard let index = decoded.index, let block = decoded.content_block else { return [] }
            blocks[index] = block
            return hostedEnd(block).map { [.hosted($0)] } ?? []
        case "content_block_delta":
            guard let index = decoded.index, let delta = decoded.delta else { return [] }
            switch delta.type {
            case "text_delta":
                guard let text = delta.text, !text.isEmpty else { return [] }
                append(text, to: "text", at: index)
                return [.text(text)]
            case "thinking_delta":
                guard let thinking = delta.thinking else { return [] }
                append(thinking, to: "thinking", at: index)
                // Each title comes whole; an empty one only says it is
                // still there.
                let title = thinking.trimmingCharacters(in: .whitespacesAndNewlines)
                return title.isEmpty ? [] : [.thought(title)]
            case "signature_delta":
                if let signature = delta.signature, let block = blocks[index] {
                    blocks[index] = block.setting("signature", to: .string(signature))
                }
            case "citations_delta":
                if let citation = delta.citation, let block = blocks[index] {
                    blocks[index] = block.setting("citations", to: .array((block["citations"]?.array ?? []) + [citation]))
                }
            case "input_json_delta":
                inputs[index, default: ""] += delta.partial_json ?? ""
            default:
                break
            }
            return []
        case "content_block_stop":
            guard let index = decoded.index, let block = blocks[index] else { return [] }
            switch block["type"]?.string {
            case "tool_use": return [.call(finishCall(block, at: index))]
            case "server_tool_use": return hostedStart(finishCall(block, at: index)).map { [.hosted($0)] } ?? []
            case "text": return Self.citations(of: block)
            default: return []
            }
        case "message_delta":
            if let id = decoded.delta?.container?.id { container = id }
            if let reason = decoded.delta?.stop_reason { stop = try Self.stopReason(reason) }
            if let tokens = decoded.usage?.output_tokens { output = tokens }
            return []
        case "message_stop":
            isEnded = true
            return [.ended(stop ?? .finished, AskUsage(input: input, output: output), try replay())]
        case "error":
            switch decoded.error?.type {
            case "overloaded_error", "api_error": throw AskFailure.busy
            case "rate_limit_error": throw AskFailure.rateLimited(retryAfter: nil)
            default: throw AskFailure.broken(decoded.error?.message ?? "the provider reported an error")
            }
        default:
            return []
        }
    }

    private mutating func append(_ more: String, to key: String, at index: Int) {
        guard let block = blocks[index] else { return }
        blocks[index] = block.setting(key, to: .string((block[key]?.string ?? "") + more))
    }

    /// A tool call, whole: its input parsed and set on the block. An input
    /// that does not parse is the empty object, so the call still goes back
    /// and is still answered; a tool given nothing refuses it.
    private mutating func finishCall(_ block: JSONValue, at index: Int) -> ToolCall {
        let fragments = inputs[index] ?? ""
        let parsed = fragments.isEmpty ? nil : try? JSONDecoder().decode(JSONValue.self, from: Data(fragments.utf8))
        let input: JSONValue = if case .object = parsed { parsed! } else { .object([:]) }
        blocks[index] = block.setting("input", to: input)
        return ToolCall(id: block["id"]?.string ?? "", name: block["name"]?.string ?? "", input: input)
    }

    /// Anthropic's own tool, starting. Code it writes only to sift a search
    /// goes by another name and isn't shown: the search it makes is.
    private func hostedStart(_ call: ToolCall) -> HostedStep? {
        switch call.name {
        case "web_search": HostedStep(id: call.id, kind: .search, detail: call.input["query"]?.string, state: .running)
        case "web_fetch": HostedStep(id: call.id, kind: .page, detail: call.input["url"]?.string, state: .running)
        case "bash_code_execution": HostedStep(id: call.id, kind: .code, state: .running)
        default: nil
        }
    }

    /// The same tool, done: its result comes whole, and an error is an
    /// object where a search's results are a list.
    private func hostedEnd(_ block: JSONValue) -> HostedStep? {
        guard let id = block["tool_use_id"]?.string else { return nil }
        let failed = block["content"]?["error_code"] != nil
        let kind: HostedStep.Kind
        switch block["type"]?.string {
        case "web_search_tool_result": kind = .search
        case "web_fetch_tool_result": kind = .page
        case "bash_code_execution_tool_result": kind = .code
        default: return nil
        }
        return HostedStep(id: id, kind: kind, state: failed ? .failed : .done)
    }

    /// The web pages a run of the answer rests on, each once, and no more
    /// than can be read after a sentence.
    private static func citations(of block: JSONValue) -> [AnswerEvent] {
        var seen: Set<URL> = []
        return (block["citations"]?.array ?? []).compactMap { citation -> AnswerEvent? in
            guard let url = citation["url"]?.string.flatMap(URL.init(string:)), url.scheme?.hasPrefix("http") == true, seen.insert(url).inserted else { return nil }
            return .cite(title: citation["title"]?.string ?? "", url: url)
        }.prefix(3).map { $0 }
    }

    /// The blocks in order, as the next request sends them back.
    private func replay() throws -> AnswerReplay {
        // An empty text block is refused in a request, and says nothing.
        let ordered = blocks.keys.sorted().compactMap { blocks[$0] }.filter {
            !($0["type"]?.string == "text" && ($0["text"]?.string ?? "").isEmpty)
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return AnswerReplay(provider: .claude, data: try encoder.encode(JSONValue.array(ordered)), container: container)
    }

    /// An answer whose tool input never came out as its schema has nothing
    /// in it to run or keep, and asking again can give one that has, so it
    /// is a broken answer (Anthropic, "Structured outputs").
    private static func stopReason(_ reason: String) throws -> StopReason {
        switch reason {
        case "tool_use": .calls
        case "pause_turn": .paused
        case "max_tokens", "model_context_window_exceeded": .cutOff
        case "refusal": .declined
        case "schema_enforcement_failed": throw AskFailure.broken("the answer didn't come out whole")
        default: .finished
        }
    }
}
