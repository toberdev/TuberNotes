import Foundation
import TNModel

/// One thing Spotlight can find: a notebook or a board by its name, a page by
/// the words read on it, or a deck of cards by those typed on it.
struct SpotlightItem: Equatable, Sendable {
    /// What it is, and where a tap on it goes.
    enum Place: Hashable, Sendable {
        case notebook(NotebookID)
        case page(PageID, in: NotebookID)
        case cards(NotebookID)

        var notebook: NotebookID {
            switch self {
            case .notebook(let id), .page(_, let id), .cards(let id): id
            }
        }

        var identifier: String {
            switch self {
            case .notebook(let id): "notebook/\(id.raw.uuidString)"
            case .page(let page, let id): "page/\(id.raw.uuidString)/\(page.raw.uuidString)"
            case .cards(let id): "cards/\(id.raw.uuidString)"
            }
        }

        init?(identifier: String) {
            let parts = identifier.split(separator: "/", omittingEmptySubsequences: false)
            let ids = parts.dropFirst().compactMap { UUID(uuidString: String($0)) }
            guard ids.count == parts.count - 1 else { return nil }
            switch (parts.first, ids.count) {
            case ("notebook", 1): self = .notebook(NotebookID(raw: ids[0]))
            case ("page", 2): self = .page(PageID(raw: ids[1]), in: NotebookID(raw: ids[0]))
            case ("cards", 1): self = .cards(NotebookID(raw: ids[0]))
            default: return nil
            }
        }
    }

    let place: Place
    let title: String
    /// The line under the title.
    let detail: String
    /// What it is found by besides.
    let words: String
    let modified: Date

    /// The most words of one page it is given, which is more than a page of a
    /// textbook has, and the most of them that show.
    static let longest = 12_000
    static let shown = 240

    /// What it is as a number, the same in every launch. When it was changed is
    /// not in it, since a save changes that of every page.
    var mark: UInt64 {
        var mark = WordsMark()
        for text in [title, detail, words] { mark.add(text.utf8) }
        return mark.value
    }

    /// Which cards a deck has as a number. What is on one never changes.
    static func mark(of deck: FlashcardDeck) -> UInt64 {
        var mark = WordsMark()
        for card in deck.cards { withUnsafeBytes(of: card.id.raw.uuid) { mark.add($0) } }
        return mark.value
    }

    /// The words typed on a deck's cards. Handwriting on one is only drawn.
    static func words(typedOn deck: FlashcardDeck) -> String {
        deck.cards.flatMap { $0.question.layers + $0.answer.layers }.compactMap { layer in
            if case .text(let text) = layer.payload { text.string } else { nil }
        }.joined(separator: "\n")
    }

    /// A notebook's items: itself, each page with words on it, and its cards.
    static func all(
        of notebook: NotebookID, named name: String, in folder: String, isBoard: Bool, modified: Date,
        pages: [(page: PageID, number: Int, lines: [String])], cards: (count: Int, words: String)?
    ) -> [SpotlightItem] {
        let kind = isBoard ? "Whiteboard" : "Notebook"
        var items = [SpotlightItem(place: .notebook(notebook), title: name, detail: folder.isEmpty ? kind : "\(kind) in \(folder)", words: "", modified: modified)]
        for page in pages {
            let words = page.lines.joined(separator: "\n")
            guard words.contains(where: \.isLetter) else { continue }
            items.append(SpotlightItem(
                place: .page(page.page, in: notebook), title: "\(name), \(isBoard ? "board" : "page") \(page.number.formatted())",
                detail: String(page.lines.joined(separator: " ").prefix(shown)), words: String(words.prefix(longest)), modified: modified
            ))
        }
        if let cards, cards.count > 0 {
            items.append(SpotlightItem(
                place: .cards(notebook), title: name, detail: cards.count == 1 ? "Flashcards, 1 card" : "Flashcards, \(cards.count.formatted()) cards",
                words: String(cards.words.prefix(longest)), modified: modified
            ))
        }
        return items
    }
}
