import Foundation
import TNAssistant
import TNLibrary
import TNModel

/// What every tab's conversation shares: what is remembered, the chats that
/// are kept, and the way into the library. One per app, held by the
/// workspace.
@MainActor
final class AskServices {
    let preferences: AskPreferences
    let memory: MemoryBook
    let history: ChatHistory
    let keeper: MemoryKeeper
    let reader: LibraryReader
    let web: WebLookup

    init(
        preferences: AskPreferences, archive: any AskArchive, reader: LibraryReader,
        providers: [ProviderID: any AssistantProvider], access: AssistantAccess,
        transport: any HTTPTransport
    ) {
        web = WebLookup(transport: transport, providers: providers, access: access)
        self.preferences = preferences
        self.reader = reader
        let memory = MemoryBook(archive: archive), history = ChatHistory(archive: archive)
        self.memory = memory
        self.history = history
        keeper = MemoryKeeper(providers: providers, access: access, book: memory, history: history)
    }

    func load() async {
        await memory.load()
        await history.load()
    }

    /// A chat the person has left, or let rest, is gone over for its name
    /// and for what to remember.
    func left(_ chat: UUID) {
        let remembers = preferences.remembers
        Task(priority: .utility) { await keeper.review(chat, remembering: remembers) }
    }
}
