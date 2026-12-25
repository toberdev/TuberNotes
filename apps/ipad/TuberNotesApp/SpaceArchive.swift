import Foundation
import TNAssistant
import TNCore
import TNFormat

/// Chats and memories in the space's own values for this device, so they are
/// on this iPad and in no notebook, patch or export (`Docs/Contract.md`,
/// *The assistant*; the keys are in `Docs/Format.md`). A value that does not
/// read is none.
struct SpaceArchive: AskArchive {
    let store: SpaceStore

    /// Newest first.
    func chats() async -> [AskChatEntry] {
        await value([AskChatEntry].self, SpaceStore.AskKey.chats) ?? []
    }

    func chat(_ id: UUID) async -> AskChat? {
        await value(AskChat.self, SpaceStore.AskKey.chat(id))
    }

    /// The chat, then its entry: one cut short between them is a chat no
    /// list names, and never an entry with no chat.
    func save(_ chat: AskChat) async throws {
        try await store.setLocalValue(try Codecs.encode(chat), for: SpaceStore.AskKey.chat(chat.id))
        let entry = AskChatEntry(id: chat.id, title: chat.title, updated: chat.updated, preview: Self.preview(of: chat), notebook: chat.notebook)
        try await store.changeLocalValue(of: SpaceStore.AskKey.chats) { (entries: [AskChatEntry]?) in
            ((entries ?? []).filter { $0.id != entry.id } + [entry]).sorted { $0.updated > $1.updated }
        }
    }

    /// The words first, since they are what the person asked to be rid of.
    /// One cut short after them is an entry that opens nothing, which can be
    /// deleted again.
    func removeChat(_ id: UUID) async throws {
        try await store.setLocalValue(nil, for: SpaceStore.AskKey.chat(id))
        try await store.changeLocalValue(of: SpaceStore.AskKey.chats) { (entries: [AskChatEntry]?) in
            (entries ?? []).filter { $0.id != id }
        }
    }

    func memories() async -> [Memory] {
        await value([Memory].self, SpaceStore.AskKey.memories) ?? []
    }

    func save(_ memories: [Memory]) async throws {
        try await store.setLocalValue(try Codecs.encode(memories), for: SpaceStore.AskKey.memories)
    }

    private func value<Value: Codable>(_ type: Value.Type, _ key: String) async -> Value? {
        guard let data = await store.localValue(key) else { return nil }
        do {
            return try Codecs.decodeStrict(type, from: data)
        } catch {
            TNLog.event(.library, "\(key) doesn't read: \(error)")
            return nil
        }
    }

    /// The first words of each question, as far as a list needs them.
    static func preview(of chat: AskChat) -> String {
        let questions = chat.turns.lazy.map { turn in
            String(turn.question.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(80))
        }
        return String(questions.filter { !$0.isEmpty }.joined(separator: " \u{00B7} ").prefix(400))
    }
}
