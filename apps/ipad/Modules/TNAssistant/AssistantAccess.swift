import Foundation
import Observation

/// What the assistant's questions go out on: each provider's key, and the
/// person's ChatGPT sign-in when there is one. One per window, held by the
/// workspace; every conversation asks it (`Docs/Contract.md`, *Custody*).
///
/// When ChatGPT is signed in with plan usage, OpenAI's models are asked on
/// the plan and a pasted key waits as the fallback for when it is not. A
/// failure on the plan is never asked again on the key: the person did not
/// choose to pay that way for that question.
@MainActor @Observable
package final class AssistantAccess {
    /// Which providers have a key, read once and kept in step with every
    /// save and removal here, so drawing the composer never reads the
    /// keychain.
    package private(set) var keyed: Set<ProviderID>
    /// The ChatGPT sign-in, where this build offers one.
    package let chatGPT: ChatGPTPlan?

    @ObservationIgnored private let keys: any KeyStore

    /// A way to a provider: on its key, or on a plan.
    private struct Route: Hashable {
        let provider: ProviderID
        let onPlan: Bool
    }

    /// The provider's own tools each way turned out not to have, until the
    /// app is opened again or its key changes.
    @ObservationIgnored private var withheld: [Route: Set<HostedTool>] = [:]

    private func route(to provider: ProviderID) -> Route { Route(provider: provider, onPlan: usesPlan(provider)) }

    /// Whether `provider` runs `tool` itself for a question sent now.
    package func offers(_ tool: HostedTool, by provider: ProviderID) -> Bool {
        guard canAsk(provider) else { return false }
        let route = route(to: provider)
        return !(route.onPlan && tool == .code) && withheld[route]?.contains(tool) != true
    }

    package func withhold(_ tools: Set<HostedTool>, by provider: ProviderID) {
        withheld[route(to: provider), default: []].formUnion(tools)
    }

    package init(keys: any KeyStore, chatGPT: ChatGPTPlan? = nil) {
        self.keys = keys
        self.chatGPT = chatGPT
        keyed = Set(ProviderID.allCases.filter { keys.key(for: $0) != nil })
    }

    package func hasKey(for provider: ProviderID) -> Bool { keyed.contains(provider) }

    /// Keeps `key` for `provider`; throws when the keychain would not take it.
    package func save(_ key: String, for provider: ProviderID) throws {
        try keys.save(key, for: provider)
        keyed.insert(provider)
        withheld[Route(provider: provider, onPlan: false)] = nil
    }

    package func removeKey(for provider: ProviderID) {
        keys.remove(for: provider)
        keyed.remove(provider)
    }

    /// Whether `provider`'s models are asked on the ChatGPT plan.
    package func usesPlan(_ provider: ProviderID) -> Bool {
        provider == .openAI && chatGPT?.usesPlan == true
    }

    /// Whether a question to `provider` has anything to go out on.
    package func canAsk(_ provider: ProviderID) -> Bool {
        usesPlan(provider) || keyed.contains(provider)
    }

    /// What a question to `provider` goes out on now. A plan's token is
    /// renewed first when it is about to run out. Throws an `AskFailure`.
    package func credential(for provider: ProviderID) async throws -> AskCredential {
        if usesPlan(provider), let chatGPT {
            return .chatGPTPlan(accessToken: try await chatGPT.accessToken())
        }
        guard let key = keys.key(for: provider) else { throw AskFailure.noKey }
        return .key(key)
    }

    /// A provider said the sign-in `credential` carried is no longer taken:
    /// the plan renews it, and ends the sign-in when renewing is refused.
    package func refused(_ credential: AskCredential) async {
        guard case .chatGPTPlan = credential else { return }
        await chatGPT?.renewAfterRefusal()
    }
}
