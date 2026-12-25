import Foundation

/// Why a card was not made, as the model is told, so it can call again with
/// what was wrong put right.
package struct CardRefusal: Error, Sendable, Equatable {
    package let reason: String

    package init(reason: String) {
        self.reason = reason
    }
}

/// The cards as a model asks for them: a tool to each kind, and the one place
/// a call becomes a card. The call is input, so every field is checked and
/// one that does not hold is refused in words; nothing is trimmed to fit,
/// put in order or left out (`Docs/Contract.md`, *Every way an answer can
/// fail is a state of its turn, never a trap*).
extension AskCard {
    /// How many of each thing a card holds, and how long its words run:
    /// what still reads at the pane's width.
    enum Limit {
        static let title = 60
        static let checkLines = 1...20
        static let curves = 1...4
        static let flashcards = 1...40
        static let questions = 1...12
        static let choices = 2...5
        static let columns = 2...5
        static let rows = 1...20
        static let events = 2...20
        static let items = 1...30
        /// A day's name, in the plan's narrow column.
        static let day = 12
        static let line = 140
        static let paragraph = 400
    }

    package static let tools: [ToolDefinition] = [check, graph, flashcards, quiz, table, timeline, plan]

    /// The card `call` asks for, or why there is none.
    package static func make(from call: ToolCall) -> Result<AskCard, CardRefusal> {
        do throws(CardRefusal) {
            let fields = Fields(call.input)
            switch call.name {
            case check.name: return .success(.check(try makeCheck(fields)))
            case graph.name: return .success(.graph(try makeGraph(fields)))
            case flashcards.name: return .success(.flashcards(try makeFlashcards(fields)))
            case quiz.name: return .success(.quiz(try makeQuiz(fields)))
            case table.name: return .success(.table(try makeTable(fields)))
            case timeline.name: return .success(.timeline(try makeTimeline(fields)))
            case plan.name: return .success(.plan(try makePlan(fields)))
            default: throw CardRefusal(reason: "There is no card called \(call.name).")
            }
        } catch {
            return .failure(error)
        }
    }

    // MARK: The tools

    /// What every card's words are asked to be, since a card sets them as
    /// they come.
    private static let plain = "Write math in plain characters (x², √, ∫, Σ, ≤, 1/n²), never LaTeX or Markdown."

    private static let titleField = ("title", JSONValue.words("What it is, in two to five words, sentence case, no period: “Series tests”."))
    private static let sourceField = ("source", JSONValue.whole("The number of the source it came from, or 0 for none."))

    private static let check = ToolDefinition(
        name: "show_check",
        description: """
            Shows the person's own work line by line, each line marked right or wrong. Use it when they ask you to check \
            work, or where they went wrong. Copy every line of the work in order as they wrote it, up to \(Limit.checkLines.upperBound), \
            and mark a line wrong only if it is wrong itself or follows from one that is. A wrong line says what is wrong and what it \
            should be, in one or two sentences. Say anything about the whole of it in your answer, not here. \(plain)
            """,
        schema: .shape([
            titleField,
            ("lines", .list(of: .shape([
                ("work", .words("The line as they wrote it, without your correction.")),
                ("is_right", .flag("Whether the line is right.")),
                ("note", .words("For a wrong line, what is wrong and what it should be. For a right line, \"\", or a few words if there is something worth saying.")),
            ]), "The work, in order.")),
        ])
    )

    private static let graph = ToolDefinition(
        name: "show_graph",
        description: """
            Draws one to \(Limit.curves.upperBound) curves of x that the person can read points off, and slide one letter of. Use it when seeing \
            the shape answers better than words: a comparison, a limit, what a parameter does. Formulas use x, numbers, pi, e, + - * / ^, \
            parentheses, and sin cos tan asin acos atan sinh cosh tanh exp ln log sqrt abs floor ceil, each with its parentheses: \
            1/x^p, 2sin(x)^2, exp(-x^2). log is base 10, angles are in radians, and 1/2x is x/2, so write 1/(2x) for the other. \
            Choose a window that shows what matters and leaves out empty space; a curve breaks by itself where it has no value.
            """,
        schema: .shape([
            titleField,
            ("curves", .list(of: .shape([
                ("label", .words("The curve as the person would write it: “y = 1/xᵖ”.")),
                ("formula", .words("The right-hand side alone: 1/x^p. No “y =”.")),
            ]), "The curves, the main one first.")),
            ("x_from", .amount("The window's left edge.")),
            ("x_to", .amount("The window's right edge.")),
            ("y_from", .amount("The window's bottom edge.")),
            ("y_to", .amount("The window's top edge.")),
            ("slider", .shape([
                ("letter", .words("One lowercase letter the formulas use, not x or e, or \"\" for no slider.")),
                ("from", .amount("Its least value, or 0 with no slider.")),
                ("to", .amount("Its greatest value, or 0 with no slider.")),
                ("start", .amount("The value it opens at, or 0 with no slider.")),
            ])),
        ])
    )

    private static let flashcards = ToolDefinition(
        name: "show_flashcards",
        description: """
            Makes flashcards to turn over and go through. Use it when the person wants to learn or memorize, or asks for cards. \
            One fact to a card: a question or a term on the front, and the shortest whole answer on the back, not a list. Make as many as \
            the material needs, up to \(Limit.flashcards.upperBound), from the person's own notes where you have them, and say which source each came from. \(plain)
            """,
        schema: .shape([
            titleField,
            ("cards", .list(of: .shape([
                ("front", .words("What is asked, at most a line or two: “When does Σ 1/nᵖ converge?”")),
                ("back", .words("The answer, a sentence at most: “When p > 1”.")),
                sourceField,
            ]), "The cards, in an order that makes sense to learn them in.")),
        ])
    )

    private static let quiz = ToolDefinition(
        name: "show_quiz",
        description: """
            Asks the person questions with choices, one at a time, and tells them at once whether they were right and why. Use it when \
            they want to be quizzed or tested. Up to \(Limit.questions.upperBound) questions, each with \(Limit.choices.lowerBound) to \(Limit.choices.upperBound) choices of which one is \
            right. Make the wrong ones the mistakes people make, all of about the same length, and move the right one around. \
            Don't give the answers away in your words. \(plain)
            """,
        schema: .shape([
            titleField,
            ("questions", .list(of: .shape([
                ("ask", .words("The question, in one short sentence.")),
                ("choices", .list(of: .words("A choice, a few words, with no letter or number before it."), "The choices.")),
                ("answer", .whole("Which choice is right, counting from 0.")),
                ("why", .words("Why it is right, in one or two sentences, shown after they answer.")),
                sourceField,
            ]), "The questions, in order.")),
        ])
    )

    private static let table = ToolDefinition(
        name: "show_table",
        description: """
            Sets a few things side by side in a table. Use it to compare, or to lay out what has the same parts each time; for one thing, or \
            for steps, use words. Two or three columns fit best, up to \(Limit.columns.upperBound), and up to \(Limit.rows.upperBound) rows. The first column names each row. Keep every \
            cell to a few words. \(plain)
            """,
        schema: .shape([
            titleField,
            ("columns", .list(of: .words("A column's heading, a word or two."), "The headings, left to right.")),
            ("rows", .list(of: .list(of: .words("A cell."), "One cell for each column, in order; \"\" for an empty one."), "The rows, top to bottom.")),
        ])
    )

    private static let timeline = ToolDefinition(
        name: "show_timeline",
        description: """
            Lays events along a line by their dates. Use it when order and distance in time matter: a period, a life, how one thing led to \
            another. \(Limit.events.lowerBound) to \(Limit.events.upperBound) events, oldest first; keep to the ones that matter.
            """,
        schema: .shape([
            titleField,
            ("events", .list(of: .shape([
                ("date", .words("The date as it is said, as exact as it is known: “July 14, 1789”, “Spring 1794”.")),
                ("year", .amount("Where it goes on the line, in years, a month being a twelfth: 1789.53 for July 14, 1789, and -44 for 44 BC.")),
                ("title", .words("What happened, in a few words: “The Bastille falls”.")),
                sourceField,
            ]), "The events, oldest first.")),
        ])
    )

    private static let plan = ToolDefinition(
        name: "show_plan",
        description: """
            Lays out what to do on which day, as a list to tick off. Use it when the person asks for a plan or a schedule, once you know the \
            dates and how much time they have. Up to \(Limit.items.upperBound) things, each one a sitting, in order, the days that come first first. \(plain)
            """,
        schema: .shape([
            titleField,
            ("items", .list(of: .shape([
                ("day", .words("The day, short: “Tue” or “Dec 3”. The same words for everything on the same day.")),
                ("title", .words("What to do, as a few words: “Ratio test with factorials”.")),
                ("detail", .words("What with and how long: “8 questions · 40 min”, or \"\".")),
                sourceField,
            ]), "What to do, in order.")),
        ])
    )

    // MARK: What each holds to

    private static func makeCheck(_ fields: Fields) throws(CardRefusal) -> Check {
        Check(title: try fields.title(), lines: try fields.list("lines", count: Limit.checkLines, called: "line") { line throws(CardRefusal) in
            let isRight = try line.flag("is_right")
            let note = try line.words("note", upTo: Limit.paragraph, mayBeEmpty: true)
            guard isRight || !note.isEmpty else { throw line.refusal("note is empty; say what is wrong with the line") }
            return Check.Line(work: try line.words("work", upTo: Limit.line), isRight: isRight, note: note)
        })
    }

    private static func makeGraph(_ fields: Fields) throws(CardRefusal) -> Graph {
        let xs = try fields.window("x_from", "x_to"), ys = try fields.window("y_from", "y_to")
        let slider = try makeSlider(try fields.object("slider"))
        let letter = slider?.letter.first
        var isSliding = false
        let curves = try fields.list("curves", count: Limit.curves, called: "curve") { curve throws(CardRefusal) in
            let source = try curve.words("formula", upTo: Formula.longest)
            let formula: Formula
            do throws(Formula.Fault) { formula = try Formula(source, letter: letter) } catch {
                throw curve.refusal("the formula “\(source)” can't be read: \(error.reason)")
            }
            guard !formula.lines(x: xs, y: ys, size: (200, 200), letter: slider?.start ?? 0).isEmpty else {
                throw curve.refusal("nothing of “\(source)” is inside the window; change x_from, x_to, y_from and y_to")
            }
            isSliding = isSliding || formula.usesLetter
            return Graph.Curve(label: try curve.words("label", upTo: Limit.title), formula: source)
        }
        if let slider, !isSliding { throw CardRefusal(reason: "No formula uses the slider's letter, \(slider.letter). Use it in one, or make the letter \"\".") }
        return Graph(
            title: try fields.title(), curves: curves,
            xFrom: xs.lowerBound, xTo: xs.upperBound, yFrom: ys.lowerBound, yTo: ys.upperBound, slider: slider
        )
    }

    private static func makeSlider(_ fields: Fields) throws(CardRefusal) -> Graph.Slider? {
        let letter = try fields.words("letter", upTo: 1, mayBeEmpty: true)
        guard let first = letter.first else { return nil }
        guard ("a"..."z").contains(first), first != "x", first != "e" else {
            throw fields.refusal("letter is “\(letter)”; it is one lowercase letter that is not x or e, or \"\" for no slider")
        }
        let values = try fields.window("from", "to"), start = try fields.number("start")
        guard values.contains(start) else { throw fields.refusal("start is \(start), which is not between from and to") }
        return Graph.Slider(letter: letter, from: values.lowerBound, to: values.upperBound, start: start)
    }

    private static func makeFlashcards(_ fields: Fields) throws(CardRefusal) -> Flashcards {
        Flashcards(title: try fields.title(), cards: try fields.list("cards", count: Limit.flashcards, called: "card") { card throws(CardRefusal) in
            Flashcards.Card(
                front: try card.words("front", upTo: Limit.line), back: try card.words("back", upTo: Limit.paragraph / 2),
                source: try card.source()
            )
        })
    }

    private static func makeQuiz(_ fields: Fields) throws(CardRefusal) -> Quiz {
        Quiz(title: try fields.title(), questions: try fields.list("questions", count: Limit.questions, called: "question") { question throws(CardRefusal) in
            let choices = try question.strings("choices", count: Limit.choices, upTo: Limit.line)
            guard Set(choices).count == choices.count else { throw question.refusal("two of its choices are the same") }
            let answer = try question.whole("answer")
            guard choices.indices.contains(answer) else {
                throw question.refusal("answer is \(answer), and its \(choices.count) choices count from 0 to \(choices.count - 1)")
            }
            return Quiz.Question(
                ask: try question.words("ask", upTo: Limit.line), choices: choices, answer: answer,
                why: try question.words("why", upTo: Limit.paragraph), source: try question.source()
            )
        })
    }

    private static func makeTable(_ fields: Fields) throws(CardRefusal) -> Table {
        // The first column names the rows, and often needs no heading.
        let columns = try fields.strings("columns", count: Limit.columns, upTo: Limit.title, mayBeEmpty: true)
        guard columns.dropFirst().allSatisfy({ !$0.isEmpty }) else { throw CardRefusal(reason: "Every column after the first needs a heading.") }
        let rows = try fields.rows("rows", count: Limit.rows, columns: columns.count, upTo: Limit.line)
        return Table(title: try fields.title(), columns: columns, rows: rows)
    }

    private static func makeTimeline(_ fields: Fields) throws(CardRefusal) -> Timeline {
        let events = try fields.list("events", count: Limit.events, called: "event") { event throws(CardRefusal) in
            Timeline.Event(
                date: try event.words("date", upTo: Limit.title), year: try event.number("year"),
                title: try event.words("title", upTo: Limit.line), source: try event.source()
            )
        }
        if let late = zip(events, events.dropFirst()).first(where: { $0.year > $1.year }) {
            throw CardRefusal(reason: "The events go oldest first, and “\(late.0.title)” (\(late.0.year)) is before “\(late.1.title)” (\(late.1.year)).")
        }
        return Timeline(title: try fields.title(), events: events)
    }

    private static func makePlan(_ fields: Fields) throws(CardRefusal) -> Plan {
        Plan(title: try fields.title(), items: try fields.list("items", count: Limit.items, called: "item") { item throws(CardRefusal) in
            Plan.Item(
                day: try item.words("day", upTo: Limit.day), title: try item.words("title", upTo: Limit.line),
                detail: try item.words("detail", upTo: Limit.line, mayBeEmpty: true), source: try item.source()
            )
        })
    }
}

// MARK: - Reading a call

/// One object of a call's input, and what it is called in a refusal, so the
/// model is told which of twelve questions was wrong.
private struct Fields {
    let input: JSONValue
    let name: String?

    init(_ input: JSONValue, name: String? = nil) {
        self.input = input
        self.name = name
    }

    func refusal(_ what: String) -> CardRefusal {
        CardRefusal(reason: (name.map { "In \($0), " } ?? "") + what + ".")
    }

    private func value(_ key: String) throws(CardRefusal) -> JSONValue {
        guard let value = input[key], value != .null else { throw refusal("\(key) is missing") }
        return value
    }

    private func words(_ value: JSONValue, called key: String, upTo longest: Int, mayBeEmpty: Bool) throws(CardRefusal) -> String {
        guard let raw = value.string else { throw refusal("\(key) is not a string") }
        let words = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard mayBeEmpty || !words.isEmpty else { throw refusal("\(key) is empty") }
        guard words.count <= longest else { throw refusal("\(key) is \(words.count) characters long; the most is \(longest)") }
        guard !Self.isTypeset(words) else { throw refusal("\(key) has LaTeX in it, “\(words)”; write it in plain characters, like x², √ and ∫") }
        return words
    }

    /// A command, `\frac`, or a formula between its own fences.
    private static func isTypeset(_ words: String) -> Bool {
        words.contains(#/\\[A-Za-z(\[]|\$\$|\$[^$]*[\\^_][^$]*\$/#)
    }

    func words(_ key: String, upTo longest: Int, mayBeEmpty: Bool = false) throws(CardRefusal) -> String {
        try words(try value(key), called: key, upTo: longest, mayBeEmpty: mayBeEmpty)
    }

    func title() throws(CardRefusal) -> String { try words("title", upTo: AskCard.Limit.title) }

    func flag(_ key: String) throws(CardRefusal) -> Bool {
        guard let flag = try value(key).bool else { throw refusal("\(key) is not true or false") }
        return flag
    }

    func number(_ key: String) throws(CardRefusal) -> Double {
        guard let number = try value(key).number, number.isFinite else { throw refusal("\(key) is not a number") }
        return number
    }

    func whole(_ key: String) throws(CardRefusal) -> Int {
        guard let whole = try value(key).int else { throw refusal("\(key) is not a whole number") }
        return whole
    }

    /// A source's number, from 1, with 0 for none. Whether the conversation
    /// has it is the card's to look up, when it draws.
    func source() throws(CardRefusal) -> Int? {
        let number = try whole("source")
        guard number >= 0 else { throw refusal("source is \(number); it is a source's number, or 0 for none") }
        return number == 0 ? nil : number
    }

    /// Two numbers, the first the smaller, and far enough apart to tell.
    func window(_ from: String, _ to: String) throws(CardRefusal) -> ClosedRange<Double> {
        let low = try number(from), high = try number(to)
        guard low < high else { throw refusal("\(from) is \(low) and \(to) is \(high); \(from) must be the smaller") }
        guard high - low > max(abs(low), abs(high)) * 1e-9, (high - low).isFinite else {
            throw refusal("\(from) and \(to) are too close or too far apart to draw")
        }
        return low...high
    }

    func object(_ key: String) throws(CardRefusal) -> Fields {
        let object = try value(key)
        guard case .object = object else { throw refusal("\(key) is not an object") }
        return Fields(object, name: name.map { "\($0), \(key)" } ?? key)
    }

    private func array(_ key: String, count: ClosedRange<Int>) throws(CardRefusal) -> [JSONValue] {
        guard let array = try value(key).array else { throw refusal("\(key) is not a list") }
        guard count.contains(array.count) else {
            throw refusal("\(key) has \(array.count); it takes \(count.lowerBound) to \(count.upperBound)")
        }
        return array
    }

    func list<Made>(
        _ key: String, count: ClosedRange<Int>, called one: String, _ make: (Fields) throws(CardRefusal) -> Made
    ) throws(CardRefusal) -> [Made] {
        var made: [Made] = []
        for (index, input) in try array(key, count: count).enumerated() {
            made.append(try make(Fields(input, name: "\(one) \(index + 1)")))
        }
        return made
    }

    func strings(_ key: String, count: ClosedRange<Int>, upTo longest: Int, mayBeEmpty: Bool = false) throws(CardRefusal) -> [String] {
        var strings: [String] = []
        for (index, input) in try array(key, count: count).enumerated() {
            strings.append(try words(input, called: "\(key) \(index + 1)", upTo: longest, mayBeEmpty: mayBeEmpty))
        }
        return strings
    }

    func rows(_ key: String, count: ClosedRange<Int>, columns: Int, upTo longest: Int) throws(CardRefusal) -> [[String]] {
        var rows: [[String]] = []
        for (index, input) in try array(key, count: count).enumerated() {
            guard let cells = input.array else { throw refusal("row \(index + 1) is not a list") }
            guard cells.count == columns else { throw refusal("row \(index + 1) has \(cells.count) cells and there are \(columns) columns") }
            var row: [String] = []
            for (column, cell) in cells.enumerated() {
                row.append(try words(cell, called: "row \(index + 1), cell \(column + 1)", upTo: longest, mayBeEmpty: true))
            }
            rows.append(row)
        }
        return rows
    }
}
