import Foundation

/// OpenAI's Responses API, streamed and stateless: one request per
/// question, and one more each time an answer calls its tools, with
/// `store: false`, everything before it sent again as
/// the API gave them, and the answer read as server-sent events (OpenAI,
/// "Streaming API responses", "Function calling", "Conversation state",
/// "Reasoning models" and the Responses reference, read 2026-12-18).
///
/// On a ChatGPT plan the same endpoint is asked with the sign-in's access
/// token, within the preview's limits ("Sign in with ChatGPT", "Models and
/// inference", "Preview limitations" and "Errors and recovery", read
/// 2026-12-18): no output cap, the tools in a namespace, and the
/// plan's own refusals read as what they are.
package struct OpenAIProvider: AssistantProvider {
    package static let endpoint = URL(string: "https://api.openai.com/v1/responses")!
    /// Room for a long answer and the reasoning before it.
    package static let maxOutputTokens = 64_000

    /// The tools as a request carries them: functions, with the names, words
    /// and schemas Claude is given, strict, so a call's arguments are the
    /// schema's shape; or, for a plan, in a namespace, since the plan's
    /// route takes function tools only in one.
    ///
    /// Its own tools go beside them: the web, and code but on a plan, whose
    /// route has none (OpenAI, "Web search", "Code Interpreter" and
    /// "Preview limitations", read 2026-12-22).
    static func tools(_ tools: [ToolDefinition], hosted: Set<HostedTool> = [], onPlan: Bool) -> [Tool] {
        functions(tools, onPlan: onPlan) + (hosted.contains(.web) ? [.web] : []) + (hosted.contains(.code) && !onPlan ? [.code] : [])
    }

    private static func functions(_ tools: [ToolDefinition], onPlan: Bool) -> [Tool] {
        guard !tools.isEmpty else { return [] }
        let functions = tools.map { Tool.function(name: $0.name, description: $0.description, parameters: $0.schema) }
        guard onPlan else { return functions }
        return [.namespace(name: "notebook", description: "Tools for the person's notes.", tools: functions)]
    }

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
                        throw await Self.failure(status: response.status, headers: response.headers, body: response, onPlan: credential.isPlan)
                    }
                    var parser = ServerSentEventParser()
                    var reader = OpenAIStreamReader()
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

    package static func httpRequest(for request: AskRequest, on credential: AskCredential) throws -> HTTPRequest {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return HTTPRequest(
            url: endpoint,
            headers: [
                "content-type": "application/json",
                "authorization": "Bearer \(credential.secret)",
            ],
            body: try encoder.encode(try Body(request, onPlan: credential.isPlan))
        )
    }

    /// The request body, as OpenAI documents it. Nothing is stored on
    /// OpenAI's side, so each answer's reasoning comes back encrypted in
    /// its items and goes back in them; effort is set, as it is for Claude.
    /// A plan's request has no output cap, which its route refuses, and its
    /// tool in a namespace.
    struct Body: Encodable {
        let model: String
        let instructions: String
        let input: [Item]
        let stream: Bool
        let store: Bool
        let reasoning: Reasoning
        let max_output_tokens: Int?
        let tools: [Tool]

        init(_ request: AskRequest, onPlan: Bool) throws {
            model = request.model.rawValue
            instructions = request.system
            input = try request.turns.flatMap(Item.items)
            stream = true
            store = false
            reasoning = Reasoning(effort: request.effort.rawValue, summary: "auto")
            max_output_tokens = onPlan ? nil : OpenAIProvider.maxOutputTokens
            tools = OpenAIProvider.tools(request.tools, hosted: request.hosted, onPlan: onPlan)
        }
    }

    struct Reasoning: Encodable {
        let effort: String
        let summary: String
    }

    /// A tool as the API defines one: a function, strict, or a namespace of
    /// them. The choice is left to the model, as it is for Claude.
    indirect enum Tool: Encodable {
        case function(name: String, description: String, parameters: JSONValue)
        case namespace(name: String, description: String, tools: [Tool])
        case web
        case code

        private enum Keys: String, CodingKey { case type, name, description, parameters, strict, tools, container }

        func encode(to encoder: any Encoder) throws {
            var container = encoder.container(keyedBy: Keys.self)
            switch self {
            case .function(let name, let description, let parameters):
                try container.encode("function", forKey: .type)
                try container.encode(name, forKey: .name)
                try container.encode(description, forKey: .description)
                try container.encode(parameters, forKey: .parameters)
                try container.encode(true, forKey: .strict)
            case .namespace(let name, let description, let tools):
                try container.encode("namespace", forKey: .type)
                try container.encode(name, forKey: .name)
                try container.encode(description, forKey: .description)
                try container.encode(tools, forKey: .tools)
            case .web:
                try container.encode("web_search", forKey: .type)
            case .code:
                try container.encode("code_interpreter", forKey: .type)
                try container.encode(["type": "auto"], forKey: .container)
            }
        }
    }

    /// One input item: a message, the outcome of an earlier call, or an
    /// item of an earlier answer as the API gave it.
    enum Item: Encodable {
        case question(text: String, images: [AskImage], context: String?)
        case answer(String)
        case result(ToolResult)
        case raw(JSONValue)

        /// A turn's items: a question's message, an answer's own items or
        /// its words when another provider wrote it, or what became of each
        /// call that ended the answer before.
        static func items(_ turn: RequestTurn) throws -> [Item] {
            switch turn {
            case .question(let text, let images, let context):
                return [.question(text: text, images: images, context: context)]
            case .results(let results):
                return results.map(Item.result)
            case .answer(let text, let replay):
                if let replay, replay.provider == .openAI {
                    guard case .array(let items) = try JSONDecoder().decode(JSONValue.self, from: replay.data) else {
                        throw AskFailure.broken("an earlier answer could not be sent again")
                    }
                    return items.map(Item.raw)
                }
                return [.answer(text)]
            }
        }

        private enum Keys: String, CodingKey { case type, role, content, call_id, output }

        func encode(to encoder: any Encoder) throws {
            if case .raw(let value) = self {
                try value.encode(to: encoder)
                return
            }
            var container = encoder.container(keyedBy: Keys.self)
            switch self {
            case .question(let text, let images, let context):
                try container.encode("message", forKey: .type)
                try container.encode("user", forKey: .role)
                // What the app says, the pictures, what they are, then the
                // words, as Claude is sent them.
                try container.encode(
                    (context.map { [Part.text($0)] } ?? []) + images.map(Part.image)
                        + [AssistantPrompt.pictures(images), text.isEmpty ? nil : text].compactMap { $0.map(Part.text) },
                    forKey: .content
                )
            case .answer(let text):
                try container.encode("message", forKey: .type)
                try container.encode("assistant", forKey: .role)
                try container.encode(text, forKey: .content)
            case .result(let result):
                try container.encode("function_call_output", forKey: .type)
                try container.encode(result.id, forKey: .call_id)
                if result.images.isEmpty {
                    try container.encode(result.text, forKey: .output)
                } else {
                    try container.encode(result.images.map(Part.image) + [.text(result.text)], forKey: .output)
                }
            case .raw:
                break
            }
        }
    }

    /// A piece of a message, or of what a tool gave.
    enum Part: Encodable {
        case text(String)
        case image(AskImage)

        private enum Keys: String, CodingKey { case type, text, image_url, detail }

        func encode(to encoder: any Encoder) throws {
            var container = encoder.container(keyedBy: Keys.self)
            switch self {
            case .text(let text):
                try container.encode("input_text", forKey: .type)
                try container.encode(text, forKey: .text)
            case .image(let image):
                try container.encode("input_image", forKey: .type)
                try container.encode("data:image/png;base64,\(image.png.base64EncodedString())", forKey: .image_url)
                // Drawn within high's limits, so it is read as it is.
                try container.encode("high", forKey: .detail)
            }
        }
    }

    // MARK: Failures

    /// A refused request, in the failure it is. The body is OpenAI's error
    /// object; when it cannot be read the status alone decides. A quota
    /// spent is a 429 too, but waiting does not help it.
    ///
    /// On a plan, a refusal can come before the Responses API is reached,
    /// as `{"detail": …}`, whose words are shown and never matched; the
    /// plan's own codes are matched exactly, and nothing is retried on
    /// another way to pay.
    static func failure(status: Int, headers: [String: String], body: HTTPResponse, onPlan: Bool) async -> AskFailure {
        let text = await body.text(limit: 16_384)
        let envelope = try? JSONDecoder().decode(ErrorEnvelope.self, from: Data(text.utf8))
        let error = envelope?.error
        let words = error?.message ?? envelope?.detail
        if onPlan {
            if let failure = OpenAIStreamReader.planFailure(code: error?.code) { return failure }
            switch status {
            case 401: return .signInEnded
            case 429: return .rateLimited(retryAfter: headers["retry-after"].flatMap { Int($0) })
            case 500...599: return .busy
            case 400 where error?.code == "subscription_sharing_unsupported_capability":
                return .refused("ChatGPT plan usage doesn't support \(error?.param ?? "part of this request")")
            default: return .refused(words ?? "ChatGPT refused the request (\(status))")
            }
        }
        switch status {
        case 401, 403: return .keyRefused
        case 429 where error?.code == "insufficient_quota" || error?.type == "insufficient_quota":
            return .refused(error?.message ?? "the key's quota is spent")
        case 429: return .rateLimited(retryAfter: headers["retry-after"].flatMap { Int($0) })
        case 500...599: return .busy
        default: return .refused(words ?? "the request was refused (\(status))")
        }
    }

    struct ErrorEnvelope: Decodable {
        struct Detail: Decodable {
            let message: String?
            let type: String?
            let code: String?
            let param: String?
        }
        let error: Detail?
        /// What a plan's admission says when it refuses before the API.
        let detail: String?
    }
}

extension AskCredential {
    var isPlan: Bool { if case .chatGPTPlan = self { true } else { false } }
}

/// The stream's events, in order, to the answer's. Pure, so a recorded
/// stream is a test. The prose comes from the text deltas; every output
/// item is kept whole from its done event, reasoning, message and call
/// alike, so the answer goes back as it came, and a call is made once its
/// item is done. Events this build does not use are passed over.
package struct OpenAIStreamReader: Sendable {
    private(set) var isEnded = false
    private var declined = false
    private var called = false
    /// The answer's items by output index, as each was finished.
    private var items: [Int: JSONValue] = [:]

    package init() {}

    private struct Event: Decodable {
        struct Usage: Decodable {
            let input_tokens: Int?
            let output_tokens: Int?
        }
        struct Incomplete: Decodable { let reason: String? }
        struct Response: Decodable {
            let status: String?
            let usage: Usage?
            let incomplete_details: Incomplete?
            let error: OpenAIProvider.ErrorEnvelope.Detail?
        }
        let type: String
        let delta: String?
        let text: String?
        let output_index: Int?
        let item: JSONValue?
        let response: Response?
        let code: String?
        let message: String?
    }

    package mutating func read(_ event: ServerSentEvent) throws -> [AnswerEvent] {
        let decoded: Event
        do {
            decoded = try JSONDecoder().decode(Event.self, from: Data(event.data.utf8))
        } catch {
            throw AskFailure.broken("an event did not read")
        }
        switch decoded.type {
        case "response.output_text.delta":
            guard let text = decoded.delta, !text.isEmpty else { return [] }
            return [.text(text)]
        case "response.reasoning_summary_text.done":
            guard let title = decoded.text.flatMap(Self.title) else { return [] }
            return [.thought(title)]
        case "response.refusal.delta":
            declined = true
            return []
        case "response.output_item.added":
            return decoded.item.flatMap { Self.hosted($0, isDone: false) }.map { [.hosted($0)] } ?? []
        case "response.output_item.done":
            guard let index = decoded.output_index, let item = decoded.item else { return [] }
            items[index] = item
            if item["type"]?.string == "message",
               item["content"]?.array?.contains(where: { $0["type"]?.string == "refusal" }) == true {
                declined = true
            }
            if let use = Self.hosted(item, isDone: true) { return [.hosted(use)] }
            if item["type"]?.string == "message" { return Self.citations(of: item) }
            guard item["type"]?.string == "function_call" else { return [] }
            called = true
            return [.call(Self.call(item))]
        case "response.completed":
            isEnded = true
            return [.ended(declined ? .declined : called ? .calls : .finished, usage(decoded.response), try replay())]
        case "response.incomplete":
            isEnded = true
            let stop: StopReason = decoded.response?.incomplete_details?.reason == "content_filter" || declined ? .declined : .cutOff
            return [.ended(stop, usage(decoded.response), try replay())]
        case "response.failed":
            throw Self.failure(code: decoded.response?.error?.code, message: decoded.response?.error?.message)
        case "error":
            throw Self.failure(code: decoded.code, message: decoded.message)
        default:
            return []
        }
    }

    private func usage(_ response: Event.Response?) -> AskUsage? {
        guard let usage = response?.usage else { return nil }
        return AskUsage(input: usage.input_tokens ?? 0, output: usage.output_tokens ?? 0)
    }

    /// OpenAI's own tool, from its item as it starts and as it ends.
    private static func hosted(_ item: JSONValue, isDone: Bool) -> HostedStep? {
        guard let id = item["id"]?.string else { return nil }
        let state: HostedStep.State = !isDone ? .running : item["status"]?.string == "failed" ? .failed : .done
        switch item["type"]?.string {
        case "web_search_call":
            let action = item["action"]
            if let url = action?["url"]?.string { return HostedStep(id: id, kind: .page, detail: url, state: state) }
            return HostedStep(id: id, kind: .search, detail: action?["query"]?.string ?? action?["queries"]?.array?.first?.string, state: state)
        case "code_interpreter_call":
            return HostedStep(id: id, kind: .code, state: state)
        default:
            return nil
        }
    }

    /// The web pages an answer rests on, each once, in order.
    private static func citations(of message: JSONValue) -> [AnswerEvent] {
        var seen: Set<URL> = []
        return (message["content"]?.array ?? []).flatMap { $0["annotations"]?.array ?? [] }.compactMap { note -> AnswerEvent? in
            guard note["type"]?.string == "url_citation", let url = note["url"]?.string.flatMap(URL.init(string:)),
                  url.scheme?.hasPrefix("http") == true, seen.insert(url).inserted
            else { return nil }
            return .cite(title: note["title"]?.string ?? "", url: url)
        }
    }

    /// A call, whole. Arguments that do not parse are the empty object, so
    /// the call is still answered, with the reason it was refused.
    private static func call(_ item: JSONValue) -> ToolCall {
        let arguments = item["arguments"]?.string ?? ""
        let parsed = arguments.isEmpty ? nil : try? JSONDecoder().decode(JSONValue.self, from: Data(arguments.utf8))
        let input: JSONValue = if case .object = parsed { parsed! } else { .object([:]) }
        return ToolCall(id: item["call_id"]?.string ?? "", name: item["name"]?.string ?? "", input: input)
    }

    /// What a part of the reasoning is about: its heading, which OpenAI sets
    /// in bold on a line of its own at its start, or its first sentence.
    static func title(of summary: String) -> String? {
        let line = summary.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        let words = line.replacingOccurrences(of: "**", with: "").trimmingCharacters(in: .whitespaces)
        let sentence = words.split(separator: ".", maxSplits: 1).first.map(String.init) ?? ""
        return sentence.isEmpty ? nil : sentence
    }

    /// The items in output order, as the next request sends them back.
    private func replay() throws -> AnswerReplay {
        let ordered = items.keys.sorted().compactMap { items[$0] }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return AnswerReplay(provider: .openAI, data: try encoder.encode(JSONValue.array(ordered)))
    }

    private static func failure(code: String?, message: String?) -> AskFailure {
        if let failure = planFailure(code: code) { return failure }
        switch code {
        case "server_error": return .busy
        case "rate_limit_exceeded": return .rateLimited(retryAfter: nil)
        default: return .broken(message ?? "the provider reported an error")
        }
    }

    /// The plan's codes with a failure of their own, before a stream opens
    /// or after: a limit, an account the plan is not offered to, a sign-in
    /// ChatGPT no longer takes, and a check it could not make just then.
    static func planFailure(code: String?) -> AskFailure? {
        switch code {
        case "subscription_sharing_usage_limit_exceeded": .planLimitReached
        case "subscription_sharing_user_not_eligible": .planNotEligible
        case "subscription_sharing_invalid_user": .signInEnded
        case "subscription_sharing_usage_unavailable", "subscription_sharing_user_unavailable": .busy
        default: nil
        }
    }
}
