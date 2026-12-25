#if DEBUG
import Foundation
import TNModel

/// One of each card with something real on it, asked for as a model asks and
/// made as a model's are, for the screenshots and the tests.
package enum CardSamples {
    package static let check = call("show_check", [
        "title": .string("Line by line"),
        "lines": .array([
            line("= lim ∫₁ᵇ 1/x² dx", true),
            line("= lim [ −1/x ]₁ᵇ", true),
            line("= lim ( −1/b − 1 )", false, "The lower limit gives −(−1/1), which is +1."),
            line("= −1", false, "Follows from the line above. With the sign fixed it's 1."),
        ]),
    ])

    package static let graph = call("show_graph", [
        "title": .string("When the area is finite"),
        "curves": .array([
            .object(["label": .string("y = 1/xᵖ"), "formula": .string("1/x^p")]),
            .object(["label": .string("y = 1/x"), "formula": .string("1/x")]),
        ]),
        "x_from": .number(0), "x_to": .number(8), "y_from": .number(0), "y_to": .number(2),
        "slider": .object(["letter": .string("p"), "from": .number(0.5), "to": .number(3), "start": .number(2)]),
    ])

    package static let flashcards = call("show_flashcards", [
        "title": .string("Series tests"),
        "cards": .array([
            card("When does Σ 1/nᵖ converge?", "When p > 1", 1),
            card("What does the ratio test say when the limit is 1?", "Nothing. Use another test.", 1),
            card("The terms of a series don't go to 0. What does it do?", "It diverges.", 0),
            card("When does Σ arⁿ from n = 0 converge, and to what?", "When |r| < 1, to a/(1 − r)", 2),
        ]),
    ])

    package static let quiz = call("show_quiz", [
        "title": .string("Series tests"),
        "questions": .array([
            question(
                "Which test settles Σ n!/10ⁿ?", ["Integral test", "Ratio test", "p-test", "Comparison with 1/n²"], 1,
                "Each term is (n + 1)/10 times the one before. Past n = 9 that's more than 1, so it diverges.", 1
            ),
            question(
                "What does Σ (1/2)ⁿ from n = 1 add up to?", ["1/2", "1", "2", "It has no sum"], 1,
                "It is a/(1 − r) with a = 1/2 and r = 1/2, which is 1.", 0
            ),
        ]),
    ])

    package static let table = call("show_table", [
        "title": .string("Picking a test"),
        "columns": strings(["Test", "Use it when", "Converges if"]),
        "rows": .array([
            strings(["Integral", "positive, falling terms", "the area is finite"]),
            strings(["p-test", "terms look like 1/nᵖ", "p > 1"]),
            strings(["Ratio", "factorials, powers", "limit under 1"]),
            strings(["Comparison", "close to one you know", "it stays below a series that does"]),
        ]),
    ])

    package static let timeline = call("show_timeline", [
        "title": .string("The French Revolution"),
        "events": .array([
            event("May 5, 1789", 1789.34, "The Estates-General meets", 3),
            event("July 14, 1789", 1789.53, "The Bastille falls", 3),
            event("September 21, 1792", 1792.72, "The monarchy is abolished", 0),
            event("January 21, 1793", 1793.06, "Louis XVI is executed", 3),
            event("July 28, 1794", 1794.57, "Robespierre is executed", 0),
            event("November 9, 1799", 1799.86, "Napoleon takes power", 3),
        ]),
    ])

    package static let plan = call("show_plan", [
        "title": .string("Until Friday's exam"),
        "items": .array([
            item("Tue", "Signs in improper integrals", "20 min", 2),
            item("Wed", "Picking the right test", "4 cards · 30 min", 1),
            item("Wed", "Ratio test with factorials", "Calculus, p. 756 · 15 min", 0),
            item("Thu", "Practice quiz, timed", "8 questions · 40 min", 0),
        ]),
    ])

    package static let all = [check, graph, flashcards, quiz, table, timeline, plan]

    /// A finished turn that answered with `calls`, for a pane to open on.
    /// Its sources name pages of no notebook.
    package static func turn(_ calls: [ToolCall]) -> AskTurn {
        var turn = AskTurn(
            id: 1, question: "Get me ready for Friday.", attachments: [], modelName: "Claude", provider: .claude, state: .ended(.finished)
        )
        turn.parts = calls.map { call in
            switch AskCard.make(from: call) {
            case .success(let card): .card(card)
            case .failure(let refusal): .words("\(call.name): \(refusal.reason)")
            }
        }
        turn.parts.insert(.words("Here is what to go over, from your notes."), at: 0)
        let pages = [("Lecture", 7), ("Homework 4", 2), ("History", 17)].enumerated().map { index, page in
            AskSource(number: index + 1, notebook: NotebookID(raw: UUID()), name: page.0, page: PageID(raw: UUID()), pageNumber: page.1)
        }
        turn.steps = [AskStep(id: "read", kind: .read, doing: "Reading", did: "Read 3 pages", state: .done, sources: pages)]
        return turn
    }

    private static func call(_ name: String, _ input: [String: JSONValue]) -> ToolCall {
        ToolCall(id: "sample-\(name)", name: name, input: .object(input))
    }

    private static func strings(_ values: [String]) -> JSONValue { .array(values.map(JSONValue.string)) }

    private static func line(_ work: String, _ isRight: Bool, _ note: String = "") -> JSONValue {
        .object(["work": .string(work), "is_right": .bool(isRight), "note": .string(note)])
    }

    private static func card(_ front: String, _ back: String, _ source: Double) -> JSONValue {
        .object(["front": .string(front), "back": .string(back), "source": .number(source)])
    }

    private static func question(_ ask: String, _ choices: [String], _ answer: Double, _ why: String, _ source: Double) -> JSONValue {
        .object(["ask": .string(ask), "choices": strings(choices), "answer": .number(answer), "why": .string(why), "source": .number(source)])
    }

    private static func event(_ date: String, _ year: Double, _ title: String, _ source: Double) -> JSONValue {
        .object(["date": .string(date), "year": .number(year), "title": .string(title), "source": .number(source)])
    }

    private static func item(_ day: String, _ title: String, _ detail: String, _ source: Double) -> JSONValue {
        .object(["day": .string(day), "title": .string(title), "detail": .string(detail), "source": .number(source)])
    }
}
#endif
