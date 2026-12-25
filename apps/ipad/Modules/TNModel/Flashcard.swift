import CoreGraphics
import Foundation
import TNCore

package struct CardID: BrandedID {
    package let raw: UUID
    package init(raw: UUID) { self.raw = raw }
}

package struct ReviewID: BrandedID {
    package let raw: UUID
    package init(raw: UUID) { self.raw = raw }
}

/// A question and its answer, made of what a person wrote (`Docs/Contract.md`,
/// *A flashcard is a copy that remembers its page*).
package struct Flashcard: Sendable, Equatable, Identifiable {
    package let id: CardID
    package let question: ElementDrawing
    /// Under the question; or, on a card made from tape, where it was beneath
    /// the strip, in the question's own points.
    package let answer: ElementDrawing
    /// Whether the question has the strips its answer is beneath.
    package let isTaped: Bool
    /// The page or board it was made from, which may be gone.
    package let page: PageID?
    /// When it was made, in milliseconds since 1970.
    package let made: Int64
    /// Kept, and not asked.
    package var isPaused: Bool
    package var reviews: [CardReview] { didSet { standing = CardStanding(reviews) } }
    /// What the reviews come to.
    package private(set) var standing: CardStanding

    package init(
        id: CardID = CardID(), question: ElementDrawing, answer: ElementDrawing, isTaped: Bool = false, page: PageID?, made: Int64,
        isPaused: Bool = false, reviews: [CardReview] = []
    ) {
        self.id = id
        self.question = question
        self.answer = answer
        self.isTaped = isTaped
        self.page = page
        self.made = made
        self.isPaused = isPaused
        self.reviews = reviews
        standing = CardStanding(reviews)
    }

    /// Why it can't be kept, or nil when it can.
    package var fault: String? {
        if question.isEmpty { return "there is no question" }
        if answer.isEmpty { return "there is no answer" }
        if isTaped, !question.layers.contains(where: { $0.payload.kind == .tape }) { return "there is no tape on it" }
        return nil
    }

    /// What it says, for one who can't see it, and to find it by.
    package var words: (question: String?, answer: String?) { (question.words, answer.words) }
}

extension ElementDrawing {
    package var isEmpty: Bool { ink.isEmpty && layers.isEmpty }
    package static let empty = ElementDrawing(ink: Ink(), layers: [])
}

/// The cards of one notebook or whiteboard.
package struct FlashcardDeck: Sendable, Equatable, Identifiable {
    package let id: NotebookID
    package var name: String
    package var cards: [Flashcard]
    package let isWhiteboard: Bool
    /// The pages or boards there are, for a card to say which it is from.
    package let pages: [PageID]

    package init(id: NotebookID, name: String, cards: [Flashcard], isWhiteboard: Bool = false, pages: [PageID] = []) {
        self.id = id
        self.name = name
        self.cards = cards
        self.isWhiteboard = isWhiteboard
        self.pages = pages
    }

    /// Which page a card is from, counted as a person does. Nil when it is
    /// gone.
    package func place(of card: Flashcard) -> Int? { card.page.flatMap { pages.firstIndex(of: $0) }.map { $0 + 1 } }

    /// What is asked today, in the order it is asked: what was answered Again
    /// and has waited, what is nearest forgotten, what is new, and last what
    /// was answered Again a moment ago, so a sitting never ends on a wait.
    package func queue(at now: Date, in calendar: Calendar = .current) -> [Flashcard] {
        let today = StudyDay(now, in: calendar)
        var waited: [(Date, Flashcard)] = [], old: [(Double, Flashcard)] = [], new: [Flashcard] = [], waiting: [(Date, Flashcard)] = []
        for card in cards where !card.isPaused {
            let standing = card.standing
            switch standing.next {
            case nil: new.append(card)
            case .soon(let time): if time <= now { waited.append((time, card)) } else { waiting.append((time, card)) }
            case .on(let day): if day <= today { old.append((standing.recall(on: today), card)) }
            }
        }
        func inOrder<Key: Comparable>(_ cards: [(Key, Flashcard)]) -> [Flashcard] {
            cards.sorted { ($0.0, $0.1.made, $0.1.id.raw.uuidString) < ($1.0, $1.1.made, $1.1.id.raw.uuidString) }.map(\.1)
        }
        return inOrder(waited) + inOrder(old) + inOrder(new.map { ($0.made, $0) }) + inOrder(waiting)
    }

    /// How many are due on each of the next `days` days, today first. What is
    /// overdue is today's.
    package func forecast(days: Int, from today: StudyDay) -> [Int] {
        cards.lazy.filter { !$0.isPaused }.reduce(into: Array(repeating: 0, count: days)) { counts, card in
            let day = max(card.standing.due(from: today).number - today.number, 0)
            if day < days { counts[day] += 1 }
        }
    }

    /// The first day after today something is due on, and how much.
    package func nextUp(after today: StudyDay) -> (day: StudyDay, count: Int)? {
        let due = cards.lazy.filter { !$0.isPaused }.map { $0.standing.due(from: today) }.filter { $0 > today }
        guard let first = due.min() else { return nil }
        return (first, due.count { $0 == first })
    }
}
