import Foundation
import Observation
import TNModel

/// The chats that are kept, newest first (`Docs/Contract.md`, *The
/// assistant*). The list is held here; a chat is read when it is opened.
@MainActor @Observable
package final class ChatHistory {
    package private(set) var entries: [AskChatEntry] = []
    /// Whether what was said in a notebook may be shown: not while it is
    /// locked.
    @ObservationIgnored package var mayShow: @MainActor (NotebookID) -> Bool = { _ in true }
    /// The ones there are to see.
    package var shown: [AskChatEntry] { entries.filter { $0.notebook.map(mayShow) ?? true } }

    @ObservationIgnored private let archive: any AskArchive
    @ObservationIgnored private var writing: Task<Void, Never>?

    package init(archive: any AskArchive) {
        self.archive = archive
    }

    package func load() async {
        entries = await archive.chats().sorted { $0.updated > $1.updated }
    }

    /// How far each chat has been gone over, for a save that comes after.
    @ObservationIgnored private var covered: [UUID: Int] = [:]

    /// Keeps `chat` as it stands, at the top of the list, under the name it
    /// has been given.
    package func save(_ chat: AskChat) {
        var chat = chat
        if let named = entries.first(where: { $0.id == chat.id }) { chat.title = named.title }
        chat.remembered = max(chat.remembered, covered[chat.id] ?? 0)
        // One that goes on after it was deleted is wanted.
        if deleted?.id == chat.id { deleted = nil }
        entries.removeAll { $0.id == chat.id }
        entries.insert(AskChatEntry(id: chat.id, title: chat.title, updated: chat.updated, preview: Self.preview(of: chat), notebook: chat.notebook), at: 0)
        write { [chat] in try await $0.save(chat) }
    }

    /// The same, without moving it: a title it was given, or how far it has
    /// been gone over.
    package func amend(_ chat: AskChat) {
        guard let index = entries.firstIndex(where: { $0.id == chat.id }) else { return }
        entries[index].title = chat.title
        covered[chat.id] = chat.remembered
        write { try await $0.save(chat) }
    }

    /// The name a person gives it. The helper that names chats leaves it be.
    package func retitle(_ id: UUID, to name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let index = entries.firstIndex(where: { $0.id == id }) else { return }
        entries[index].title = name
        write { archive in
            guard var chat = await archive.chat(id) else { return }
            chat.title = name
            try await archive.save(chat)
        }
    }

    /// The last one deleted, which can be put back until the list is put
    /// away or another is deleted. Its words are on disk until then.
    package private(set) var deleted: AskChatEntry?

    package func remove(_ id: UUID) {
        finishDeleting()
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        deleted = entries.remove(at: index)
    }

    package func putBack() {
        guard let entry = deleted else { return }
        deleted = nil
        entries.insert(entry, at: entries.firstIndex { $0.updated < entry.updated } ?? entries.endIndex)
    }

    package func finishDeleting() {
        guard let id = deleted?.id else { return }
        deleted = nil
        write { try await $0.removeChat(id) }
    }

    /// A chat, once everything written before is on disk.
    package func chat(_ id: UUID) async -> AskChat? {
        await writing?.value
        guard entries.contains(where: { $0.id == id }), var chat = await archive.chat(id) else { return nil }
        // It may have been renamed while it was read.
        chat.title = entries.first { $0.id == id }?.title ?? chat.title
        covered[id] = max(chat.remembered, covered[id] ?? 0)
        return chat
    }

    /// The chats whose title or questions have every word of `query`.
    package func matching(_ query: String) -> [AskChatEntry] {
        let words = query.split(whereSeparator: \.isWhitespace)
        guard !words.isEmpty else { return shown }
        return shown.filter { entry in
            words.allSatisfy { entry.title.localizedStandardContains($0) || entry.preview.localizedStandardContains($0) }
        }
    }

    /// The newest chats that say any of `query`'s longer words, and the
    /// passage that says the most of them: what the model is told when it
    /// looks back.
    package func search(_ query: String, atMost most: Int = 6) async -> [(entry: AskChatEntry, passage: String)] {
        await writing?.value
        let words = Set(query.split { !$0.isLetter && !$0.isNumber }.filter { $0.count > 2 }.map(String.init))
        guard !words.isEmpty else { return [] }
        var found: [(entry: AskChatEntry, passage: String, score: Int)] = []
        for entry in shown.prefix(200) {
            guard !Task.isCancelled, let chat = await archive.chat(entry.id) else { continue }
            let passages = chat.turns.flatMap { [$0.question, Self.words(of: $0)] }.filter { !$0.isEmpty }
            let best = passages.map { passage in (passage, words.count { passage.localizedStandardContains($0) }) }.max { $0.1 < $1.1 }
            guard let best, best.1 > 0 else { continue }
            found.append((entry, String(best.0.prefix(400)), best.1))
        }
        // The entries are newest first, and the sort keeps that among equals.
        return found.sorted { $0.score > $1.score }.prefix(most).map { ($0.entry, $0.passage) }
    }

    /// What a chat is called until it is given a name: its first question.
    package static func title(for question: String) -> String {
        let line = question.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        guard line.count > 48 else { return line.isEmpty ? "New chat" : line }
        let cut = line.prefix(48)
        return (cut.lastIndex(of: " ").map { String(cut[..<$0]) } ?? String(cut)) + "…"
    }

    package static func words(of turn: AskChat.Turn) -> String {
        turn.parts.map { part in
            switch part {
            case .words(let words): words
            case .card(let card): "[\(card.title)]"
            }
        }.joined(separator: "\n")
    }

    private static func preview(of chat: AskChat) -> String {
        String(chat.turns.map(\.question).joined(separator: " ").prefix(400))
    }

    /// Written in order, one after another.
    private func write(_ change: @escaping @Sendable (any AskArchive) async throws -> Void) {
        let before = writing, archive = self.archive
        writing = Task {
            await before?.value
            try? await change(archive)
        }
    }

    package func settled() async { await writing?.value }
}
