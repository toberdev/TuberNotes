import Observation
import TNAssistant

/// What the person has done with one card: which flashcard is up, what they
/// answered, what they ticked, where the slider is. Held beside the
/// conversation rather than in the card's view, because the conversation
/// takes a view away once it is scrolled off and the work would go with it.
/// In memory: a chat opened another day shows its cards fresh.
@MainActor @Observable
final class AskCardUse {
    /// The card this is of.
    let card: AskCard

    /// A graph's slider, at the value it opened at until it is moved.
    var letter = 0.0
    var deck = CardDeck(count: 0)
    /// Whether the flashcard on top is showing its back.
    var isTurned = false
    var quiz = QuizRun(answers: [])
    /// The timeline's event whose words are shown.
    var event = 0
    /// The plan's items that are ticked.
    var done: Set<Int> = []

    init(card: AskCard) {
        self.card = card
        switch card {
        case .graph(let graph): letter = graph.slider?.start ?? 0
        case .flashcards(let flashcards): deck = CardDeck(count: flashcards.cards.count)
        case .quiz(let quiz): self.quiz = QuizRun(answers: quiz.questions.map(\.answer))
        case .check, .table, .timeline, .plan: break
        }
    }
}

/// Every card's use in one tab's conversation, by the turn and the part it
/// is. A turn's number can come round again when another chat is opened, so
/// a use is only ever given to the card it was made for.
@MainActor
final class AskCardUses {
    private struct Place: Hashable {
        let turn: UInt64
        let part: Int?
    }

    private var uses: [Place: AskCardUse] = [:]

    func use(of card: AskCard, in turn: AskTurn) -> AskCardUse {
        let place = Place(turn: turn.id, part: turn.parts.firstIndex(of: .card(card)))
        if let use = uses[place], use.card == card { return use }
        let use = AskCardUse(card: card)
        uses[place] = use
        return use
    }
}

/// Flashcards being gone through: once in order, and then the ones put
/// aside for again, until none are.
struct CardDeck: Equatable {
    let count: Int
    /// The cards of this time through, by where they are in the deck.
    private(set) var round: [Int]
    private(set) var position = 0
    /// The ones to bring back when this time through is over.
    private(set) var again: [Int] = []

    init(count: Int) {
        self.count = count
        round = Array(0..<count)
    }

    /// The card on top, or nil when every one has been got.
    var top: Int? { position < round.count ? round[position] : nil }

    mutating func next(again isAgain: Bool) {
        guard let top else { return }
        if isAgain { again.append(top) }
        position += 1
        if position == round.count, !again.isEmpty {
            round = again
            again = []
            position = 0
        }
    }

    mutating func startOver() { self = CardDeck(count: count) }
}

/// A quiz being answered: one choice to each question, the first one made.
struct QuizRun: Equatable {
    /// Which choice is right, question by question.
    let answers: [Int]
    private(set) var chosen: [Int?]
    private(set) var position = 0

    init(answers: [Int]) {
        self.answers = answers
        chosen = Array(repeating: nil, count: answers.count)
    }

    /// The question up, or nil when all have been answered.
    var current: Int? { position < answers.count ? position : nil }
    var right: [Bool] { zip(answers, chosen).map { $0 == $1 } }
    var score: Int { right.count { $0 } }

    mutating func choose(_ choice: Int) {
        guard let current, chosen[current] == nil else { return }
        chosen[current] = choice
    }

    /// On to the next, once this one is answered.
    mutating func next() {
        guard let current, chosen[current] != nil else { return }
        position += 1
    }

    mutating func startOver() { self = QuizRun(answers: answers) }
}
