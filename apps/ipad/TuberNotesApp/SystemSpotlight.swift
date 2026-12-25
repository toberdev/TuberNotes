import CoreSpotlight
import Foundation
import TNCore
import TNModel

/// The index a person searches from the Home Screen, as `SpotlightDesk` uses it.
protocol SpotlightIndex: Sendable {
    /// What it was last marked with; nil for one that is new, was emptied or was
    /// lost.
    func mark() async throws -> String?
    /// Empties it, and marks it.
    func start(over mark: String?) async throws
    func put(_ items: [SpotlightItem]) async throws
    func takeOut(_ items: [String]) async throws
    /// Everything of `notebooks`, whatever was put in.
    func takeOut(_ notebooks: Set<NotebookID>) async throws
}

/// This iPad's own Spotlight. Nothing in it leaves the iPad, and it is read only
/// while the iPad is unlocked.
actor SystemSpotlight: SpotlightIndex {
    /// What the system opens the app with for a result that was tapped.
    static let activity = CSSearchableItemActionType
    static func place(in activity: NSUserActivity) -> SpotlightItem.Place? {
        (activity.userInfo?[CSSearchableItemActivityIdentifier] as? String).flatMap(SpotlightItem.Place.init(identifier:))
    }

    // The class is unmarked in the SDK. It is asked from this actor alone, and
    // its own documentation asks for no more than that.
    private nonisolated(unsafe) let index: CSSearchableIndex
    private let delegate: Delegate

    /// `lost` is told when the system wants items again: those named, or nil for
    /// all of them. Nil where there is no Spotlight.
    init?(named name: String = "library", lost: @escaping @Sendable ([String]?) -> Void) {
        guard CSSearchableIndex.isIndexingAvailable() else { return nil }
        index = CSSearchableIndex(name: name, protectionClass: .complete)
        delegate = Delegate(lost: lost)
        index.indexDelegate = delegate
    }

    func mark() async throws -> String? {
        try await withCheckedThrowingContinuation { answer in
            index.fetchLastClientState { state, error in
                if let error { answer.resume(throwing: error) } else { answer.resume(returning: state.flatMap { String(data: $0, encoding: .utf8) }.flatMap { $0.isEmpty ? nil : $0 }) }
            }
        }
    }

    func start(over mark: String?) async throws {
        try await said { self.index.deleteAllSearchableItems(completionHandler: $0) }
        guard let mark else { return }
        // Only a batch can leave a mark, with something in it or not.
        index.beginBatch()
        try await said { self.index.endBatch(withClientState: Data(mark.utf8), completionHandler: $0) }
    }

    func put(_ items: [SpotlightItem]) async throws {
        let made = items.map { item in
            let attributes = CSSearchableItemAttributeSet(contentType: item.isPage ? .text : .compositeContent)
            attributes.title = item.title
            attributes.displayName = item.title
            attributes.contentDescription = item.detail
            attributes.textContent = item.words.isEmpty ? nil : item.words
            attributes.contentModificationDate = item.modified
            let made = CSSearchableItem(uniqueIdentifier: item.place.identifier, domainIdentifier: Self.domain(item.place.notebook), attributeSet: attributes)
            // It goes when its notebook does, not by itself after a month.
            made.expirationDate = .distantFuture
            return made
        }
        nonisolated(unsafe) let searchable = made
        try await said { self.index.indexSearchableItems(searchable, completionHandler: $0) }
    }

    func takeOut(_ items: [String]) async throws {
        try await said { self.index.deleteSearchableItems(withIdentifiers: items, completionHandler: $0) }
    }

    func takeOut(_ notebooks: Set<NotebookID>) async throws {
        try await said { self.index.deleteSearchableItems(withDomainIdentifiers: notebooks.map(Self.domain), completionHandler: $0) }
    }

    private static func domain(_ notebook: NotebookID) -> String { notebook.raw.uuidString }

    /// Returns once the index has written down what it was told.
    private func said(_ tell: (@escaping @Sendable (Error?) -> Void) -> Void) async throws {
        try await withCheckedThrowingContinuation { (answer: CheckedContinuation<Void, any Error>) in
            tell { error in
                if let error { answer.resume(throwing: error) } else { answer.resume() }
            }
        }
    }

    private final class Delegate: NSObject, CSSearchableIndexDelegate, Sendable {
        private let lost: @Sendable ([String]?) -> Void
        init(lost: @escaping @Sendable ([String]?) -> Void) { self.lost = lost }

        func searchableIndex(_ index: CSSearchableIndex, reindexAllSearchableItemsWithAcknowledgementHandler done: @escaping () -> Void) {
            TNLog.event(.library, "Spotlight lost its index; it is made again")
            lost(nil)
            done()
        }

        func searchableIndex(_ index: CSSearchableIndex, reindexSearchableItemsWithIdentifiers items: [String], acknowledgementHandler done: @escaping () -> Void) {
            lost(items)
            done()
        }
    }
}

private extension SpotlightItem {
    var isPage: Bool { if case .page = place { true } else { false } }
}
