import CoreGraphics
import Foundation
import TNFormat
import TNModel

/// The `card` field of a flashcard's object: everything about it that is set
/// at once. Its layers are in order, each in a field of its own.
package struct CardRecord: Codable, Sendable, Equatable {
    package let cardID: CardID
    /// Milliseconds since 1970.
    package let made: Int64
    package let page: PageID?
    package let taped: Bool?
    package let question: [LayerID]
    package let answer: [LayerID]
}

/// The `review` field of an answer's object.
package struct ReviewRecord: Codable, Sendable, Equatable {
    package let at: Int64
    package let day: StudyDay
    package let answer: CardAnswer
}

/// Field names and kinds (`Docs/Format.md`, *What the app's objects are*).
enum CardField {
    static let deck = "deck"
    static let card = "card"
    static let review = "review"
    static let paused = "paused"
    static let question = "question/"
    static let answer = "answer/"
}

/// The flashcards of a notebook or a whiteboard, in its own scope, so that they
/// sync, are backed up and are deleted for good with it. Each change is a patch
/// of its own and none goes through the open notebook, as a recording's don't.
extension LibraryStore {
    package func cards(of notebook: NotebookID) async throws(LibraryError) -> [Flashcard] { try await space.cards(of: notebook) }

    /// `card`, made or changed, with the files it shows that the notebook does
    /// not have. False, with nothing kept, for a notebook deleted for good
    /// meanwhile.
    @discardableResult
    package func keep(_ card: Flashcard, files: [AssetRef: Data] = [:], in notebook: NotebookID) async throws(LibraryError) -> Bool {
        try await space.keep(card, files: files, in: notebook)
    }

    package func pause(_ card: CardID, _ isPaused: Bool, in notebook: NotebookID) async throws(LibraryError) {
        try await space.pause(card, isPaused, in: notebook)
    }

    /// Gone for good, with its reviews.
    package func delete(_ card: CardID, in notebook: NotebookID) async throws(LibraryError) { try await space.delete(card, in: notebook) }

    package func answer(_ card: CardID, _ review: CardReview, in notebook: NotebookID) async throws(LibraryError) {
        try await space.answer(card, review, in: notebook)
    }

    package func takeBack(_ review: ReviewID, in notebook: NotebookID) async throws(LibraryError) { try await space.takeBack(review, in: notebook) }

    /// The pages or the boards of a notebook, in order, for a card to say which
    /// it is from. None when they can't be read, which costs a card nothing
    /// else.
    package func pages(of notebook: NotebookID, _ kind: DocumentKind) async -> [PageID] {
        switch kind {
        case .notebook: (try? await space.load(notebook))?.index.pageIDs ?? []
        case .whiteboard: (try? await space.loadWhiteboard(notebook))?.boards.map(\.id.page) ?? []
        }
    }
}

extension SpaceStore {
    /// The object a notebook's cards are under, the same on every iPad: its own
    /// identity with these sixteen bytes laid over it, so that two that make
    /// their first cards apart make one deck. There is none until a card is.
    static func deck(of notebook: NotebookID) -> UUID { identity(of: notebook.raw, over: "flashcards of it") }

    /// The deck, its cards and their answers, or nothing where there is no deck.
    private func deckNodes(of notebook: NotebookID) throws(LibraryError) -> [SpaceNode] {
        do { return try space.tree(Self.deck(of: notebook), depth: 2) } catch { throw .format(.space(error)) }
    }

    private func cardNodes(of notebook: NotebookID) throws(LibraryError) -> [SpaceNode] { Array(try deckNodes(of: notebook).dropFirst()) }

    /// In the order they were made. One that does not read, for its record, a
    /// layer or its ink, is passed over: it is refused alone, and stays where
    /// it is for a build that reads it. So is an answer.
    package func cards(of notebook: NotebookID) throws(LibraryError) -> [Flashcard] {
        let nodes = try cardNodes(of: notebook)
        let reviews = Dictionary(grouping: nodes.filter { $0.kind == CardField.review }) { $0.parent }
        return nodes.filter { $0.kind == CardField.card }.compactMap { node in
            guard var card = try? Self.card(node) else { return nil }
            card.reviews = (reviews[node.id] ?? []).compactMap(Self.review)
            return card
        }.sorted { ($0.made, $0.id.raw.uuidString) < ($1.made, $1.id.raw.uuidString) }
    }

    private static func card(_ node: SpaceNode) throws(FormatFault) -> Flashcard {
        guard let bytes = node.fields[CardField.card] else { throw .missingKey(CardField.card) }
        let record = try Codecs.decodeStrict(CardRecord.self, from: bytes)
        guard record.cardID.raw == node.id else { throw .corruptJSON("card \(node.id) holds the record of \(record.cardID)") }
        guard record.taped != false else { throw .corruptJSON("card \(node.id) says it is not taped, which is said by leaving it out") }
        let card = Flashcard(
            id: record.cardID, question: try drawing(record.question, in: node, at: CardField.question),
            answer: try drawing(record.answer, in: node, at: CardField.answer), isTaped: record.taped ?? false, page: record.page, made: record.made,
            isPaused: node.fields[CardField.paused] != nil
        )
        if let fault = card.fault { throw .corruptJSON("card \(node.id): \(fault)") }
        return card
    }

    private static func review(_ node: SpaceNode) -> CardReview? {
        guard let bytes = node.fields[CardField.review], let record = try? Codecs.decodeStrict(ReviewRecord.self, from: bytes) else { return nil }
        return CardReview(id: ReviewID(raw: node.id), at: record.at, day: record.day, answer: record.answer)
    }

    package func keep(_ card: Flashcard, files: [AssetRef: Data], in notebook: NotebookID) throws(LibraryError) -> Bool {
        if let fault = card.fault { throw .format(.invalidWrite("a card that can't be asked: \(fault)")) }
        var fields: [String: Data]
        do throws(FormatFault) {
            guard try document(notebook) != nil else { return false }
            fields = try Self.fields(of: card.question, at: CardField.question).merging(try Self.fields(of: card.answer, at: CardField.answer)) { one, _ in one }
            fields[CardField.card] = try Codecs.encode(CardRecord(
                cardID: card.id, made: card.made, page: card.page, taped: card.isTaped ? true : nil,
                question: card.question.layers.map(\.id), answer: card.answer.layers.map(\.id)
            ))
            // It shows the notebook's own photos, which stay for as long as it
            // does.
            let shown = Set((card.question.layers + card.answer.layers).compactMap(\.payload.asset))
            for (asset, data) in files where shown.contains(asset) { try writeAsset(data, asset, of: notebook) }
            for asset in shown { _ = try readAsset(asset, of: notebook) }
        } catch {
            throw .format(error)
        }
        guard fields.values.reduce(0, { $0 + $1.count }) <= Self.largestElement else { throw .cardTooLarge }
        let id = card.id.raw, deck = Self.deck(of: notebook), nodes = try deckNodes(of: notebook), held = nodes.dropFirst().first { $0.id == id }
        try commitCards(of: notebook) { sets in
            if nodes.isEmpty {
                sets.kind(deck, CardField.deck)
                sets.place(deck, under: notebook.raw)
            }
            if held == nil {
                sets.kind(id, CardField.card)
                sets.place(id, under: deck)
            }
            for (field, value) in fields.sorted(by: { $0.key < $1.key }) where held?.fields[field] != value { sets.set(id, field, value) }
            // What it no longer shows goes with the change that stopped it.
            for field in (held?.fields.keys.sorted() ?? []) where fields[field] == nil && field != CardField.paused { sets.set(id, field, nil) }
        }
        return true
    }

    package func pause(_ card: CardID, _ isPaused: Bool, in notebook: NotebookID) throws(LibraryError) {
        guard let held = try cardNodes(of: notebook).first(where: { $0.id == card.raw }), (held.fields[CardField.paused] != nil) != isPaused else { return }
        try commitCards(of: notebook) { sets in sets.set(card.raw, CardField.paused, isPaused ? Data([1]) : nil) }
    }

    package func delete(_ card: CardID, in notebook: NotebookID) throws(LibraryError) {
        guard try cardNodes(of: notebook).contains(where: { $0.id == card.raw }) else { return }
        try commitCards(of: notebook) { sets in sets.alive(card.raw, false) }
    }

    package func answer(_ card: CardID, _ review: CardReview, in notebook: NotebookID) throws(LibraryError) {
        guard try cardNodes(of: notebook).contains(where: { $0.id == card.raw }) else { return }
        let record: Data
        do { record = try Codecs.encode(ReviewRecord(at: review.at, day: review.day, answer: review.answer)) } catch { throw .format(error) }
        try commitCards(of: notebook) { sets in
            sets.kind(review.id.raw, CardField.review)
            sets.place(review.id.raw, under: card.raw)
            sets.set(review.id.raw, CardField.review, record)
        }
    }

    package func takeBack(_ review: ReviewID, in notebook: NotebookID) throws(LibraryError) {
        guard try cardNodes(of: notebook).contains(where: { $0.id == review.raw }) else { return }
        try commitCards(of: notebook) { sets in sets.alive(review.raw, false) }
    }

    /// A patch about a notebook's cards says the time of the notebook's last
    /// change, not its own: a review is no edit, and a library sorted by date
    /// would turn over with every sitting.
    private func commitCards(of notebook: NotebookID, _ build: (inout SpaceSets) -> Void) throws(LibraryError) {
        do {
            let time = try space.modified(scope: notebook.raw) ?? Date()
            try space.commit(scope: notebook.raw, at: time) { sets in build(&sets) }
        } catch {
            throw .format(.space(error))
        }
    }
}
