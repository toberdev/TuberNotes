import Foundation
import TNModel

/// One thing kept about the person: a sentence, in words they can read,
/// change and take out.
package struct Memory: Sendable, Equatable, Codable, Identifiable {
    package enum Topic: String, Sendable, Codable, CaseIterable {
        /// Who they are and what they study.
        case person
        /// Their courses, and what each is on.
        case courses
        /// How they like to be helped.
        case preferences
        /// What they find hard and what they have got the hang of.
        case progress

        package var name: String {
            switch self {
            case .person: "About you"
            case .courses: "Courses"
            case .preferences: "How you like help"
            case .progress: "Progress"
            }
        }
    }

    package let id: UUID
    package var topic: Topic
    package var text: String
    package let created: Date
    package var updated: Date
    /// When it stops being true, for one that does: an exam on Friday.
    package var until: Date?
    /// The chat it came from, or nil when the person wrote it.
    package let chat: UUID?

    package init(id: UUID = UUID(), topic: Topic, text: String, created: Date, updated: Date? = nil, until: Date? = nil, chat: UUID?) {
        self.id = id
        self.topic = topic
        self.text = text
        self.created = created
        self.updated = updated ?? created
        self.until = until
        self.chat = chat
    }
}

/// A chat as it is kept: its words, its cards and where they came from,
/// and none of the pictures it sent.
package struct AskChat: Sendable, Equatable, Codable, Identifiable {
    package struct Turn: Sendable, Equatable, Codable {
        package let question: String
        package let attachments: [AskAttachment]
        package let model: String
        package let provider: ProviderID
        package let parts: [AskPart]
        package let steps: [AskStep]
        package let seconds: Double?
        /// Whether the answer reached its end.
        package let isWhole: Bool
        /// Absent when there are none, as in a chat from before there were.
        package let links: [AskLink]?
    }

    package let id: UUID
    package var title: String
    package let created: Date
    package var updated: Date
    package var turns: [Turn]
    /// How many of its turns have been gone over for things to remember.
    package var remembered: Int
    /// What the chat was compacted to, when it was.
    package var summary: ChatSummary?
    /// The notebook it was had in; nil in a chat from before that was kept.
    package var notebook: NotebookID?

    package init(
        id: UUID, title: String, created: Date, updated: Date, turns: [Turn], remembered: Int = 0, summary: ChatSummary? = nil, notebook: NotebookID? = nil
    ) {
        self.summary = summary
        self.notebook = notebook
        self.id = id
        self.title = title
        self.created = created
        self.updated = updated
        self.turns = turns
        self.remembered = remembered
    }
}

/// What the model has of a chat's earlier turns once it is compacted.
package struct ChatSummary: Sendable, Equatable, Codable {
    package let text: String
    /// How many of the chat's turns it stands for.
    package let turns: Int
    package let made: Date

    package init(text: String, turns: Int, made: Date) {
        self.text = text
        self.turns = turns
        self.made = made
    }
}

/// A chat as the history lists it.
package struct AskChatEntry: Sendable, Equatable, Codable, Identifiable {
    package let id: UUID
    package var title: String
    package var updated: Date
    /// Its questions' first words, for the list to search with its title.
    package var preview: String
    package var notebook: NotebookID?

    package init(id: UUID, title: String, updated: Date, preview: String, notebook: NotebookID? = nil) {
        self.notebook = notebook
        self.id = id
        self.title = title
        self.updated = updated
        self.preview = preview
    }
}

extension AskChat.Turn {
    package init(_ turn: AskTurn) {
        self.init(
            question: turn.question, attachments: turn.attachments, model: turn.modelName, provider: turn.provider,
            parts: turn.parts, steps: turn.steps, seconds: turn.seconds, isWhole: turn.state == .ended(.finished),
            links: turn.links.isEmpty ? nil : turn.links
        )
    }
}

extension AskTurn {
    /// A kept turn, to show and to go on from.
    package init(_ turn: AskChat.Turn, id: UInt64) {
        self.init(
            id: id, question: turn.question, attachments: turn.attachments, modelName: turn.model, provider: turn.provider,
            state: turn.isWhole ? .ended(.finished) : .stopped
        )
        parts = turn.parts
        steps = turn.steps
        seconds = turn.seconds
        links = turn.links ?? []
    }
}

/// Where chats and memories are kept. The app supplies it over the space's
/// device-only values, so they are on this iPad and in no notebook.
package protocol AskArchive: Sendable {
    func chats() async -> [AskChatEntry]
    func chat(_ id: UUID) async -> AskChat?
    func save(_ chat: AskChat) async throws
    func removeChat(_ id: UUID) async throws
    func memories() async -> [Memory]
    func save(_ memories: [Memory]) async throws
}
