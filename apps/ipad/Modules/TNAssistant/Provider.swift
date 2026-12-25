import Foundation
import TNModel

/// Who answers: a company whose models the person can ask, each through its
/// own API and its own key.
package enum ProviderID: String, Codable, Sendable, CaseIterable {
    case claude
    case openAI = "openai"

    /// What the model menu heads its group with, and the key's row names.
    package var name: String {
        switch self {
        case .claude: "Claude"
        case .openAI: "OpenAI"
        }
    }

    /// The size its models read a picture at without resizing it, so a
    /// picture is drawn at exactly that size.
    package var imageLimits: ImageLimits {
        switch self {
        case .claude: .claudeHighResolution
        case .openAI: .openAIHigh
        }
    }
}

/// One model the menu offers. A closed set: a saved choice naming a model
/// this build does not offer is a preference it cannot read, and the whole
/// of it falls back to the built-in (`Docs/Contract.md`, *A preference is
/// one value under one key*).
///
/// The identifiers are the provider's own, as its model list gives them,
/// never with a date: Anthropic's are complete as they stand, and OpenAI's
/// are its models table's (OpenAI, "Models", read 2026-12-18), whose
/// flagship, everyday and most efficient models stand in the places
/// Claude's three do.
package enum AskModel: String, Codable, Sendable, CaseIterable, Identifiable {
    case claudeOpus = "claude-opus-5-6"
    case claudeSonnet = "claude-sonnet-5-6"
    case claudeHaiku = "claude-haiku-5-5"
    case claudeOpusEarlier = "claude-opus-5-5"
    case claudeSonnetEarlier = "claude-sonnet-5-5"
    case gptAstra = "gpt-6.3-astra"
    case gptSol = "gpt-6.2-sol"
    case gptLuna = "gpt-6-luna"

    package var id: Self { self }

    package var provider: ProviderID {
        switch self {
        case .claudeOpus, .claudeSonnet, .claudeHaiku, .claudeOpusEarlier, .claudeSonnetEarlier: .claude
        case .gptAstra, .gptSol, .gptLuna: .openAI
        }
    }

    /// What the menu and the composer call it.
    package var name: String {
        switch self {
        case .claudeOpus: "Opus 5.6"
        case .claudeSonnet: "Sonnet 5.6"
        case .claudeHaiku: "Haiku 5.5"
        case .claudeOpusEarlier: "Opus 5.5"
        case .claudeSonnetEarlier: "Sonnet 5.5"
        case .gptAstra: "GPT-6.3 Astra"
        case .gptSol: "GPT-6.2 Sol"
        case .gptLuna: "GPT-6 Luna"
        }
    }

    /// What it costs and gives, in a word, as the menu says it: there is no
    /// caption under a control.
    package var blurb: String {
        switch self {
        case .claudeOpus, .claudeOpusEarlier, .gptAstra: "Most capable"
        case .claudeSonnet, .claudeSonnetEarlier, .gptSol: "Balanced"
        case .claudeHaiku, .gptLuna: "Fastest"
        }
    }

    /// A version a newer one stands in front of. The menu keeps these under
    /// Earlier versions, for a person who wants one.
    package var isEarlier: Bool {
        switch self {
        case .claudeOpusEarlier, .claudeSonnetEarlier: true
        default: false
        }
    }

    /// The models in menu order, each provider's together, the current ones
    /// or the earlier ones.
    package static func offered(by provider: ProviderID, earlier: Bool = false) -> [AskModel] {
        allCases.filter { $0.provider == provider && $0.isEarlier == earlier }
    }

    /// How hard it can be asked to think, least first: what its provider
    /// documents. OpenAI's page for GPT-6.2 Sol names no levels past saying
    /// `none` is refused, so it is offered the three every reasoning model
    /// of theirs takes.
    package var efforts: [AskEffort] {
        switch self {
        case .gptSol: [.low, .medium, .high]
        default: AskEffort.allCases
        }
    }

    /// `effort`, or the most this model offers when that is less.
    package func effort(upTo effort: AskEffort) -> AskEffort {
        efforts.last { $0 <= effort } ?? efforts[0]
    }

    /// How many tokens a conversation with it can hold: what the context
    /// view measures against. OpenAI's is its largest input.
    package var window: Int {
        switch provider {
        case .claude: 1_000_000
        case .openAI: 922_000
        }
    }

    /// The model its provider's small jobs go to: naming a chat, and
    /// keeping what it says about the person.
    package static func helper(of provider: ProviderID) -> AskModel {
        switch provider {
        case .claude: .claudeHaiku
        case .openAI: .gptLuna
        }
    }
}

/// How hard a model thinks before it answers, in the words both providers
/// take.
package enum AskEffort: String, Codable, Sendable, CaseIterable, Comparable {
    case low, medium, high, xhigh, max

    package var name: String {
        switch self {
        case .low: "Low"
        case .medium: "Medium"
        case .high: "High"
        case .xhigh: "Extra high"
        case .max: "Max"
        }
    }

    package static func < (one: AskEffort, other: AskEffort) -> Bool {
        allCases.firstIndex(of: one)! < allCases.firstIndex(of: other)!
    }
}

/// A picture sent with a question: PNG bytes at exactly the size the
/// provider reads, so a pixel the model names is a pixel this app drew.
package struct AskImage: Sendable, Equatable {
    package let png: Data
    package let width: Int
    package let height: Int
    /// What the picture is, as the model is told: "page 3".
    package let title: String
    /// What the model calls it by. Never used twice in a conversation, so a
    /// box in it is a box in one picture.
    package let number: Int

    package init(png: Data, width: Int, height: Int, title: String, number: Int = 1) {
        self.number = number
        self.png = png
        self.width = width
        self.height = height
        self.title = title
    }
}

/// A note the model asked to place, as it asked: which of the
/// conversation's pictures, by number, what the note says, and the box around the
/// ink it is about, `[x0, y0, x1, y1]` in that picture's pixels. Input, so
/// nothing in it is trusted: `NotePlacement` checks every field and refuses
/// what does not hold. `id` is the provider's own for the call, so what
/// became of the note can be told back.
package struct NoteRequest: Sendable, Equatable {
    package let id: String
    package let image: Int
    package let text: String
    package let box: [Double]

    package init(id: String, image: Int, text: String, box: [Double]) {
        self.id = id
        self.image = image
        self.text = text
        self.box = box
    }
}

/// What became of a note: on a page as a layer, or refused, in words the
/// model is told so it can try again.
package enum NoteOutcome: Sendable, Equatable {
    case placed(page: PageID, layer: LayerID, pageNumber: Int)
    case refused(String)

    /// What the model is told.
    package var result: String {
        switch self {
        case .placed(_, _, let number): "Placed on page \(number)."
        case .refused(let reason): "Not placed: \(reason)."
        }
    }
}

/// An answer as its provider gave it, to send back as it was: its own
/// blocks, the model's reasoning and its calls among them, which the
/// conversation does not read. Only the provider that wrote it reads it.
package struct AnswerReplay: Sendable, Equatable {
    package let provider: ProviderID
    package let data: Data
    /// The machine its code ran on, which the next request asks for again,
    /// so what an answer made is there when it goes on.
    package let container: String?

    package init(provider: ProviderID, data: Data, container: String? = nil) {
        self.provider = provider
        self.data = data
        self.container = container
    }
}

/// One entry of a conversation as a provider is sent it. All of them go
/// again with each request, because the APIs keep no conversation, and none
/// is ever changed once sent: a model's reasoning goes back only behind the
/// very words, pictures and results it came after.
package enum RequestTurn: Sendable, Equatable {
    /// `context` is what the app says before the person's words: where they
    /// are, and what is remembered about them.
    case question(text: String, images: [AskImage], context: String?)
    /// An answer, or as much of one as came before it called its tools.
    case answer(text: String, replay: AnswerReplay?)
    /// What became of every call the answer before it made, in order.
    case results([ToolResult])
}

/// Everything one request carries, and the only thing a provider is given
/// (`Docs/Contract.md`, *The assistant*).
package struct AskRequest: Sendable, Equatable {
    package let model: AskModel
    package let effort: AskEffort
    package let system: String
    package let tools: [ToolDefinition]
    package let hosted: Set<HostedTool>
    package let turns: [RequestTurn]

    package init(
        model: AskModel, effort: AskEffort = .medium, system: String = AssistantPrompt.system,
        tools: [ToolDefinition] = [], hosted: Set<HostedTool> = [], turns: [RequestTurn]
    ) {
        self.hosted = hosted
        self.model = model
        self.effort = effort
        self.system = system
        self.tools = tools
        self.turns = turns
    }
}

/// Why an answer ended, in the provider's own terms, mapped once.
package enum StopReason: String, Sendable, Equatable, Codable {
    /// It said what it had to say.
    case finished
    /// It asked for its tools, and goes on when it has what they gave.
    case calls
    /// Its provider stopped it part way through its own tools, and it goes
    /// on when it is asked again.
    case paused
    /// It ran out of room and was cut off.
    case cutOff
    /// Its safeguards declined the question.
    case declined
}

/// Tokens an answer cost, as the provider counts them.
package struct AskUsage: Sendable, Equatable, Codable {
    package let input: Int
    package let output: Int

    package static func + (one: AskUsage, other: AskUsage) -> AskUsage {
        AskUsage(input: one.input + other.input, output: one.output + other.output)
    }

    package init(input: Int, output: Int) {
        self.input = input
        self.output = output
    }
}

/// What a provider's stream says, in order.
package enum AnswerEvent: Sendable, Equatable {
    /// More of the answer's prose.
    case text(String)
    /// What it is thinking about, in a few words of the provider's own: the
    /// latest replaces the one before.
    case thought(String)
    /// A tool the answer asks for, whole.
    case call(ToolCall)
    /// A tool the provider runs itself, as it starts and as it ends.
    case hosted(HostedStep)
    /// A page on the web that what was just said rests on.
    case cite(title: String, url: URL)
    /// The end: why, what it cost when the provider said, and the answer as
    /// the provider would be sent it again.
    case ended(StopReason, AskUsage?, AnswerReplay?)
}

/// Why a request did not get an answer. Each is one line in the
/// conversation, in the answer's place.
package enum AskFailure: Error, Sendable, Equatable {
    /// No key is saved for the provider.
    case noKey
    /// The provider refused the key: wrong, revoked, or without access.
    case keyRefused
    /// Too many requests; the provider's own wait, in seconds, when it gave one.
    case rateLimited(retryAfter: Int?)
    /// The provider is overloaded, or failed on its side.
    case busy
    /// The request never reached the provider.
    case offline
    /// The provider refused the request itself, in its words.
    case refused(String)
    /// The stream broke, or said something this build cannot read.
    case broken(String)
    /// ChatGPT no longer takes this iPad's sign-in: it was revoked, it
    /// expired, or the app was disconnected in ChatGPT's settings.
    case signInEnded
    /// A ChatGPT usage limit was reached: the plan's, or one set for this
    /// app. Waiting does not say how long; ChatGPT's settings do.
    case planLimitReached
    /// ChatGPT plan usage is not offered to this account or workspace.
    case planNotEligible

    /// Whether asking again can help without changing anything.
    package var isRetryable: Bool {
        switch self {
        case .rateLimited, .busy, .offline, .broken: true
        case .noKey, .keyRefused, .refused, .signInEnded, .planLimitReached, .planNotEligible: false
        }
    }
}

/// What a request is sent on: the person's own key, or the access token of
/// their ChatGPT sign-in, which spends their ChatGPT plan. Only OpenAI's
/// models are asked on a plan.
package enum AskCredential: Sendable, Equatable {
    case key(String)
    case chatGPTPlan(accessToken: String)

    /// What the request's bearer header carries.
    package var secret: String {
        switch self {
        case .key(let key): key
        case .chatGPTPlan(let token): token
        }
    }
}

/// A company's API, behind the one method a conversation needs. The stream
/// ends after `.ended`, or throws an `AskFailure`; cancelling the task
/// that reads it cancels the request.
package protocol AssistantProvider: Sendable {
    func answer(_ request: AskRequest, on credential: AskCredential) -> AsyncThrowingStream<AnswerEvent, any Error>
}
