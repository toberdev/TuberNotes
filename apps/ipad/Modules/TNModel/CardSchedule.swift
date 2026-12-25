import Foundation

/// How well a card was known, as the person says it.
package enum CardAnswer: String, Codable, Sendable, CaseIterable {
    case again, hard, good, easy

    fileprivate var grade: Double {
        switch self {
        case .again: 1
        case .hard: 2
        case .good: 3
        case .easy: 4
        }
    }
}

/// A day for the purpose of reviewing: the date where the person is, which
/// goes on until four in the morning, so what is answered late in the evening
/// is that evening's. Kept with each review as a number, so that two iPads in
/// two time zones work out one schedule.
package struct StudyDay: Hashable, Comparable, Sendable, Codable {
    /// Counted from 1 January 1970.
    package let number: Int

    package init(number: Int) { self.number = number }

    /// The day `date` falls in, by the clock of `calendar`.
    package init(_ date: Date, in calendar: Calendar = .current) {
        var local = Calendar(identifier: .gregorian)
        local.timeZone = calendar.timeZone
        let parts = local.dateComponents([.year, .month, .day], from: date.addingTimeInterval(-Self.begins))
        var fixed = Calendar(identifier: .gregorian)
        fixed.timeZone = .gmt
        number = Int(((fixed.date(from: parts) ?? date).timeIntervalSince1970 / 86_400).rounded(.down))
    }

    private static let begins = 4.0 * 3_600

    /// When it starts where `calendar` is.
    package func start(in calendar: Calendar = .current) -> Date {
        var fixed = Calendar(identifier: .gregorian)
        fixed.timeZone = .gmt
        let parts = fixed.dateComponents([.year, .month, .day], from: Date(timeIntervalSince1970: Double(number) * 86_400))
        var local = Calendar(identifier: .gregorian)
        local.timeZone = calendar.timeZone
        return (local.date(from: parts) ?? Date(timeIntervalSince1970: Double(number) * 86_400)).addingTimeInterval(Self.begins)
    }

    package func adding(_ days: Int) -> StudyDay { StudyDay(number: number + days) }

    package static func < (a: StudyDay, b: StudyDay) -> Bool { a.number < b.number }

    package init(from decoder: any Decoder) throws { number = try decoder.singleValueContainer().decode(Int.self) }

    package func encode(to encoder: any Encoder) throws {
        var value = encoder.singleValueContainer()
        try value.encode(number)
    }
}

/// How well a card is remembered, and when it is asked again.
///
/// This is FSRS-6, the Free Spaced Repetition Scheduler, with the weights its
/// authors fitted to the reviews of many thousands of people. Its model is of
/// three things: how hard a card is, from 1 to 10; how long it is remembered
/// for, its stability, the days after which it is still known nine times in
/// ten; and from the two and the days gone by, how likely it is to be known
/// now. Each answer moves the first two, and the card comes back when the third
/// has fallen to nine in ten.
///
/// Written here from the authors' description of it, with none of their code.
/// Theirs is by Open Spaced Repetition, under the MIT license
/// (https://github.com/open-spaced-repetition/py-fsrs), and the numbers it
/// tests itself against are the ones this is tested against. SM-2, the other
/// well-tried way, is older and knows only the last interval, and asks for
/// more reviews for the same remembering.
package struct CardMemory: Equatable, Sendable {
    package let stability: Double
    package let difficulty: Double

    private static let w = [
        0.212, 1.2931, 2.3065, 8.2956, 6.4133, 0.8334, 3.0194, 0.001, 1.8722, 0.1666, 0.796,
        1.4835, 0.0614, 0.2629, 1.6483, 0.6014, 1.8729, 0.5425, 0.0912, 0.0658, 0.1542,
    ]
    private static let decay = -w[20]
    private static let factor = pow(0.9, 1 / decay) - 1
    private static let least = 0.001

    /// After the first answer.
    package init(_ answer: CardAnswer) {
        stability = Self.w[Int(answer.grade) - 1]
        difficulty = Self.clamped(Self.firstDifficulty(answer.grade))
    }

    private init(stability: Double, difficulty: Double) {
        self.stability = max(stability, Self.least)
        self.difficulty = Self.clamped(difficulty)
    }

    private static func firstDifficulty(_ grade: Double) -> Double { w[4] - exp(w[5] * (grade - 1)) + 1 }
    private static func clamped(_ difficulty: Double) -> Double { min(max(difficulty, 1), 10) }

    /// How likely it is to be known `days` after the last answer.
    package func recall(after days: Int) -> Double { pow(1 + Self.factor * Double(max(days, 0)) / stability, Self.decay) }

    /// After one more answer, `days` after the last.
    package func answered(_ answer: CardAnswer, after days: Int) -> CardMemory {
        let w = Self.w, g = answer.grade, s = stability, d = difficulty
        let step = -w[6] * (g - 3) * (10 - d) / 9
        let harder = w[7] * Self.firstDifficulty(4) + (1 - w[7]) * (d + step)
        guard days >= 1 else {
            var grown = exp(w[17] * (g - 3 + w[18])) * pow(s, -w[19])
            if answer != .again { grown = max(grown, 1) }
            return CardMemory(stability: s * grown, difficulty: harder)
        }
        let known = recall(after: days)
        guard answer != .again else {
            let left = w[11] * pow(d, -w[12]) * (pow(s + 1, w[13]) - 1) * exp((1 - known) * w[14])
            return CardMemory(stability: min(left, s / exp(w[17] * w[18])), difficulty: harder)
        }
        let grown = exp(w[8]) * (11 - d) * pow(s, -w[9]) * (exp((1 - known) * w[10]) - 1)
            * (answer == .hard ? w[15] : 1) * (answer == .easy ? w[16] : 1)
        return CardMemory(stability: s * (1 + grown), difficulty: harder)
    }

    /// The days until it is known nine times in ten and no more: at least one,
    /// and ten years at most.
    package var interval: Int { Int(min(max(stability.rounded(), 1), Self.longest)) }
    private static let longest = 3_650.0
}

/// One answer to a card. All of them are kept, and the schedule is worked out
/// from them: nothing says it that two iPads could disagree about.
package struct CardReview: Sendable, Equatable, Identifiable {
    package let id: ReviewID
    /// Milliseconds since 1970.
    package let at: Int64
    package let day: StudyDay
    package let answer: CardAnswer

    package init(id: ReviewID = ReviewID(), at: Int64, day: StudyDay, answer: CardAnswer) {
        self.id = id
        self.at = at
        self.day = day
        self.answer = answer
    }

    package init(_ answer: CardAnswer, at date: Date, in calendar: Calendar = .current) {
        self.init(at: Int64((date.timeIntervalSince1970 * 1_000).rounded()), day: StudyDay(date, in: calendar), answer: answer)
    }
}

/// Where a card stands: what its reviews come to.
package struct CardStanding: Equatable, Sendable {
    /// Nil before its first answer.
    package private(set) var memory: CardMemory?
    package private(set) var last: CardReview?

    /// The reviews in any order: two iPads' meet here.
    package init(_ reviews: [CardReview]) {
        for review in reviews.sorted(by: { ($0.at, $0.id.raw.uuidString) < ($1.at, $1.id.raw.uuidString) }) {
            memory = Self.next(memory, last, review.answer, on: review.day)
            last = review
        }
    }

    private static func next(_ memory: CardMemory?, _ last: CardReview?, _ answer: CardAnswer, on day: StudyDay) -> CardMemory {
        guard let memory, let last else { return CardMemory(answer) }
        return memory.answered(answer, after: day.number - last.day.number)
    }

    /// How soon a card answered Again is asked again.
    package static let soon: TimeInterval = 600

    /// When it is asked next.
    package enum Next: Equatable, Sendable {
        /// Later in the same sitting.
        case soon(Date)
        case on(StudyDay)
    }

    /// Nil for one never answered, which is asked at once.
    package var next: Next? {
        guard let memory, let last else { return nil }
        if last.answer == .again { return .soon(Date(timeIntervalSince1970: Double(last.at) / 1_000 + Self.soon)) }
        return .on(last.day.adding(memory.interval))
    }

    /// The day it is due on. One answered Again is due that day still.
    package func due(from today: StudyDay) -> StudyDay {
        guard let last, let next else { return today }
        return switch next {
        case .soon: last.day
        case .on(let day): day
        }
    }

    /// When `answer`, given now, would bring it back.
    package func next(after answer: CardAnswer, at now: Date, in calendar: Calendar = .current) -> Next {
        guard answer != .again else { return .soon(now.addingTimeInterval(Self.soon)) }
        let today = StudyDay(now, in: calendar)
        return .on(today.adding(Self.next(memory, last, answer, on: today).interval))
    }

    /// How likely it is to be known today: what is nearest forgotten is asked
    /// first.
    package func recall(on today: StudyDay) -> Double {
        guard let memory, let last else { return 1 }
        return memory.recall(after: today.number - last.day.number)
    }
}
