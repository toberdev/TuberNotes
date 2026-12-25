import Foundation
import Observation

/// What is remembered about the person: the one list, held here and saved
/// whole when it changes (`Docs/Contract.md`, *The assistant*). A short
/// list of plain sentences, all of it sent with a chat's first question,
/// so nothing has to be searched for and nothing is kept that the person
/// can't see.
@MainActor @Observable
package final class MemoryBook {
    package private(set) var memories: [Memory] = []

    @ObservationIgnored private let archive: any AskArchive
    @ObservationIgnored private let now: @Sendable () -> Date
    @ObservationIgnored private var saving: Task<Void, Never>?

    /// The longest a memory may be, and the most there may be: together
    /// about three thousand tokens, once a chat.
    package static let longest = 240
    package static let most = 60

    package init(archive: any AskArchive, now: @escaping @Sendable () -> Date = { .now }) {
        self.archive = archive
        self.now = now
    }

    /// The kept list, less what has stopped being true.
    package func load() async {
        let kept = await archive.memories()
        memories = kept.filter { !isOver($0) }
        if memories.count != kept.count { save() }
    }

    /// Why a sentence can't be kept, in words a model is told.
    package struct Refusal: Error, Equatable { package let reason: String }

    /// Keeps `text`, or the memory that already says it.
    @discardableResult
    package func remember(_ text: String, topic: Memory.Topic, until: Date? = nil, chat: UUID?) -> Result<Memory, Refusal> {
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let refusal = refusal(for: words) { return .failure(refusal) }
        if let same = memories.first(where: { Self.isSame($0.text, words) }) { return .success(same) }
        guard memories.count < Self.most else {
            return .failure(Refusal(reason: "Memory is full: \(Self.most) are kept. Change or forget one first."))
        }
        let memory = Memory(topic: topic, text: words, created: now(), until: until, chat: chat)
        memories.append(memory)
        save()
        return .success(memory)
    }

    /// The person's own words for a memory, or a model's newer ones.
    @discardableResult
    package func change(_ id: UUID, to text: String, until: Date?? = nil) -> Result<Memory, Refusal> {
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let index = memories.firstIndex(where: { $0.id == id }) else { return .failure(Refusal(reason: "There is no such memory.")) }
        if let refusal = refusal(for: words) { return .failure(refusal) }
        memories[index].text = words
        memories[index].updated = now()
        if let until { memories[index].until = until }
        save()
        return .success(memories[index])
    }

    /// The memory that says `text`, or the one that says most of it.
    package func memory(saying text: String) -> Memory? {
        if let same = memories.first(where: { Self.isSame($0.text, text) }) { return same }
        let words = Set(text.lowercased().split { !$0.isLetter && !$0.isNumber }.filter { $0.count > 3 }.map(String.init))
        guard !words.isEmpty else { return nil }
        let best = memories.map { memory in (memory, words.count { memory.text.localizedStandardContains($0) }) }.max { $0.1 < $1.1 }
        return best.flatMap { $0.1 * 2 > words.count ? $0.0 : nil }
    }

    package func forget(_ id: UUID) {
        guard memories.contains(where: { $0.id == id }) else { return }
        memories.removeAll { $0.id == id }
        save()
    }

    package func forgetAll() {
        guard !memories.isEmpty else { return }
        memories = []
        save()
    }

    /// The memories by topic, as a question carries them, and nil when
    /// there are none.
    package func brief() -> String? {
        let kept = memories.filter { !isOver($0) }
        guard !kept.isEmpty else { return nil }
        let lines = Memory.Topic.allCases.flatMap { topic in
            kept.filter { $0.topic == topic }.map { memory in
                "- \(memory.text)" + (memory.until.map { " (until \(Self.day($0)))" } ?? "")
            }
        }
        return "What you remember about them from earlier chats. Use what helps, without saying you remember it:\n"
            + lines.joined(separator: "\n")
    }

    // MARK: What holds

    private func refusal(for words: String) -> Refusal? {
        guard !words.isEmpty else { return Refusal(reason: "There is nothing to remember.") }
        guard words.count <= Self.longest else { return Refusal(reason: "Keep it to one sentence of at most \(Self.longest) characters.") }
        // A card, an account or an identity number, whatever was meant by it.
        let digits = words.split { !($0.isNumber || $0 == "-" || $0 == " ") }.map { $0.filter(\.isNumber).count }.max() ?? 0
        if digits >= 9 || words.localizedCaseInsensitiveContains("password") {
            return Refusal(reason: "Numbers that identify someone and passwords are never kept.")
        }
        return nil
    }

    /// Over once its last day has passed, wherever the person is.
    private func isOver(_ memory: Memory) -> Bool {
        guard let until = memory.until, let after = Calendar.current.date(byAdding: .day, value: 1, to: until) else { return false }
        return now() >= after
    }

    static func isSame(_ one: String, _ other: String) -> Bool {
        func bare(_ text: String) -> String {
            text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).filter { $0.isLetter || $0.isNumber }
        }
        return bare(one) == bare(other)
    }

    /// A day as a tool names one, `2026-12-25`: the start of it here.
    package static func day(from text: String) -> Date? {
        let parts = text.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        let day = DateComponents(calendar: .current, year: parts[0], month: parts[1], day: parts[2])
        return day.isValidDate ? day.date : nil
    }

    package static func day(_ date: Date) -> String {
        let parts = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// Saved in the order it changed: each save waits for the one before.
    private func save() {
        let list = memories, before = saving, archive = self.archive
        saving = Task {
            await before?.value
            try? await archive.save(list)
        }
    }

    /// Every change is on disk.
    package func settled() async { await saving?.value }
}
