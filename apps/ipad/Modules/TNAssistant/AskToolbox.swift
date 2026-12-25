import Foundation
import TNModel

/// Whether a call may run.
package enum ToolPermission: Sendable, Equatable {
    case allowed
    /// The person is asked first, in these words.
    case ask(AskProposal)
    /// Not now, in words the model is told.
    case refused(String)
}

/// What a call came to: what the model is told, and what the pane shows.
package struct ToolOutcome: Sendable, Equatable {
    package let result: ToolResult
    /// What the step says it did, when it is more than the call said.
    package var did: String?
    package var sources: [AskSource]
    package var card: AskCard?
    package var note: AskNote?
    package var remembered: UUID?
    /// Pages on the web it gave, by the numbers the model was given.
    package var links: [AskLink] = []

    package init(
        _ result: ToolResult, did: String? = nil, sources: [AskSource] = [], card: AskCard? = nil,
        note: AskNote? = nil, remembered: UUID? = nil, links: [AskLink] = []
    ) {
        self.links = links
        self.result = result
        self.did = did
        self.sources = sources
        self.card = card
        self.note = note
        self.remembered = remembered
    }

    package static func refused(_ call: ToolCall, _ reason: String) -> ToolOutcome {
        ToolOutcome(ToolResult(id: call.id, text: reason, isError: true))
    }
}

/// What a conversation can do besides talk. The app supplies it, since the
/// notebooks are the app's: this module names no notebook, renderer or
/// canvas, so nothing a model asks for reaches one but through here
/// (`Docs/Contract.md`, *Structure*).
@MainActor
package protocol AskToolbox: AnyObject {
    /// The tools a conversation starts with, which it keeps to its end: a
    /// model's reasoning goes back only behind the tools it was given.
    ///
    /// `missing` is what the person allows but the provider asked can't run
    /// itself, for the app to stand in for.
    func tools(standingInFor missing: Set<HostedTool>) -> [ToolDefinition]

    /// The provider's own tools the person allows now. A chat that began
    /// with others starts its log again (`AskSession`).
    var hosted: Set<HostedTool> { get }

    /// What the app says before the person's words: where they are, and, to
    /// a conversation that has not been told, what is remembered of them.
    func context(isFirst: Bool) -> String?

    /// The step a call is, in the pane.
    func step(for call: ToolCall) -> AskStep

    func permission(for call: ToolCall) -> ToolPermission

    /// Runs one answer's calls, together, and answers each in order. A task
    /// that is cancelled part way answers what it can.
    func run(_ calls: [ToolCall]) async -> [ToolOutcome]
}
