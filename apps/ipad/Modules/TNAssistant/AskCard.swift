import Foundation

/// An answer that is something to use rather than read: the model fills in
/// what is in it, and the app draws it. Saved with its chat, so what each
/// holds is what is needed to draw it again.
package enum AskCard: Sendable, Equatable, Codable {
    case check(Check)
    case graph(Graph)
    case flashcards(Flashcards)
    case quiz(Quiz)
    case table(Table)
    case timeline(Timeline)
    case plan(Plan)

    /// The person's own work, line by line: right, or not and why.
    package struct Check: Sendable, Equatable, Codable {
        package struct Line: Sendable, Equatable, Codable {
            package let work: String
            package let isRight: Bool
            package let note: String
        }
        package let title: String
        package let lines: [Line]
    }

    /// Curves of `x`, with one letter the person can slide, or none.
    package struct Graph: Sendable, Equatable, Codable {
        package struct Curve: Sendable, Equatable, Codable {
            package let label: String
            /// In the words of `Formula`: `1/x^p`, `2*sin(x)`.
            package let formula: String
        }
        package struct Slider: Sendable, Equatable, Codable {
            package let letter: String
            package let from: Double
            package let to: Double
            package let start: Double
        }
        package let title: String
        package let curves: [Curve]
        package let xFrom: Double
        package let xTo: Double
        package let yFrom: Double
        package let yTo: Double
        package let slider: Slider?
    }

    package struct Flashcards: Sendable, Equatable, Codable {
        package struct Card: Sendable, Equatable, Codable {
            package let front: String
            package let back: String
            /// The number of the source it came from, or nil.
            package let source: Int?
        }
        package let title: String
        package let cards: [Card]
    }

    package struct Quiz: Sendable, Equatable, Codable {
        package struct Question: Sendable, Equatable, Codable {
            package let ask: String
            package let choices: [String]
            /// Which choice is right, from 0.
            package let answer: Int
            package let why: String
            package let source: Int?
        }
        package let title: String
        package let questions: [Question]
    }

    package struct Table: Sendable, Equatable, Codable {
        package let title: String
        package let columns: [String]
        package let rows: [[String]]

        package init(title: String, columns: [String], rows: [[String]]) {
            self.title = title
            self.columns = columns
            self.rows = rows
        }
    }

    package struct Timeline: Sendable, Equatable, Codable {
        package struct Event: Sendable, Equatable, Codable {
            /// The date as it is said: "July 14, 1789".
            package let date: String
            /// Where it goes along the line, in years, a month a twelfth.
            package let year: Double
            package let title: String
            package let source: Int?
        }
        package let title: String
        package let events: [Event]
    }

    package struct Plan: Sendable, Equatable, Codable {
        package struct Item: Sendable, Equatable, Codable {
            package let day: String
            package let title: String
            package let detail: String
            package let source: Int?
        }
        package let title: String
        package let items: [Item]
    }

    package var title: String {
        switch self {
        case .check(let card): card.title
        case .graph(let card): card.title
        case .flashcards(let card): card.title
        case .quiz(let card): card.title
        case .table(let card): card.title
        case .timeline(let card): card.title
        case .plan(let card): card.title
        }
    }
}
