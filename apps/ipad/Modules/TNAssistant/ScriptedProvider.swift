#if DEBUG
import Foundation
import Synchronization

/// A provider that plays a script: each step is an event and the wait
/// before it. The tests ask it questions, and so does a screenshot, so no
/// request leaves the machine and no key is needed.
package final class ScriptedProvider: AssistantProvider {
    package enum Step: Sendable {
        case event(AnswerEvent, after: Duration)
        case fail(AskFailure, after: Duration)
    }

    private let steps: @Sendable (AskRequest) -> [Step]
    private let asked: Mutex<[(AskRequest, AskCredential)]>

    /// `steps` is called once per question, with the request, so a script
    /// can answer what was asked.
    package init(_ steps: @escaping @Sendable (AskRequest) -> [Step]) {
        self.steps = steps
        asked = Mutex([])
    }

    /// Every request this provider was sent, oldest first.
    package var requests: [AskRequest] { asked.withLock { $0.map(\.0) } }
    /// What each was sent on, in the same order.
    package var credentials: [AskCredential] { asked.withLock { $0.map(\.1) } }

    package func answer(_ request: AskRequest, on credential: AskCredential) -> AsyncThrowingStream<AnswerEvent, any Error> {
        asked.withLock { $0.append((request, credential)) }
        let script = steps(request)
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    for step in script {
                        switch step {
                        case .event(let event, let wait):
                            try await Task.sleep(for: wait)
                            continuation.yield(event)
                        case .fail(let failure, let wait):
                            try await Task.sleep(for: wait)
                            throw failure
                        }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// An answer that stops to call its tools, `thinking` on the way.
    package static func calls(_ calls: [ToolCall], after wait: Duration = .milliseconds(30), thinking: [String] = []) -> [Step] {
        thinking.map { .event(.thought($0), after: wait) }
            + calls.map { .event(.call($0), after: wait) }
            + [.event(.ended(.calls, AskUsage(input: 1, output: 1), AnswerReplay(provider: .claude, data: Data("[]".utf8))), after: wait)]
    }

    /// An answer as words arriving `every` apart, then its end, with
    /// `replay` as the provider's record of it.
    package static func words(
        _ text: String, every wait: Duration = .milliseconds(30), ending: StopReason = .finished,
        replay: AnswerReplay? = nil
    ) -> [Step] {
        var steps: [Step] = []
        var word = ""
        for character in text {
            word.append(character)
            if character == " " {
                steps.append(.event(.text(word), after: wait))
                word = ""
            }
        }
        if !word.isEmpty { steps.append(.event(.text(word), after: wait)) }
        steps.append(.event(.ended(ending, AskUsage(input: 1, output: 1), replay), after: wait))
        return steps
    }
}

/// Keys in memory, for the tests and the screenshots.
package final class MemoryKeyStore: KeyStore {
    private let keys: Mutex<[ProviderID: String]>

    package init(_ keys: [ProviderID: String] = [:]) {
        self.keys = Mutex(keys)
    }

    package func key(for provider: ProviderID) -> String? { keys.withLock { $0[provider] } }
    package func save(_ key: String, for provider: ProviderID) throws { keys.withLock { $0[provider] = key } }
    package func remove(for provider: ProviderID) { keys.withLock { $0[provider] = nil } }
}

/// A transport that reaches no one, for a screenshot's sign-in.
package struct OfflineTransport: HTTPTransport {
    package init() {}
    package func send(_ request: HTTPRequest) async throws -> HTTPResponse { throw AskFailure.offline }
}

/// A ChatGPT sign-in's records in memory, for the tests and the screenshots.
package final class MemorySecretStore: SecretStore {
    private let secrets: Mutex<[String: Data]>

    package init(_ secrets: [String: Data] = [:]) {
        self.secrets = Mutex(secrets)
    }

    /// Everything kept, by name, so a test can say what was and was not.
    package var all: [String: Data] { secrets.withLock { $0 } }

    package func secret(named name: String) -> Data? { secrets.withLock { $0[name] } }
    package func save(_ secret: Data, named name: String) throws { secrets.withLock { $0[name] = secret } }
    package func remove(named name: String) { secrets.withLock { $0[name] = nil } }
}

extension AssistantPrompt {
    /// A note's call, as a model makes one.
    package static func noteCall(id: String, image: Int, text: String, box: [Double]) -> ToolCall {
        ToolCall(id: id, name: noteTool, input: .object([
            "image": .number(Double(image)), "text": .string(text), "box": .array(box.map(JSONValue.number)),
        ]))
    }
}
#endif
