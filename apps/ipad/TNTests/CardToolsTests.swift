import Foundation
import Testing
@testable import TNAssistant

@Suite("The cards a model asks for")
struct CardToolsTests {
    /// `call`'s input with `change` made to it.
    private func changing(_ call: ToolCall, _ change: (inout [String: JSONValue]) -> Void) -> ToolCall {
        guard case .object(var fields) = call.input else { return call }
        change(&fields)
        return ToolCall(id: call.id, name: call.name, input: .object(fields))
    }

    /// `call` with `change` made to the first thing in its list `key`.
    private func changing(_ call: ToolCall, first key: String, _ change: (inout [String: JSONValue]) -> Void) -> ToolCall {
        changing(call) { fields in
            guard var list = fields[key]?.array, case .object(var one) = list[0] else { return }
            change(&one)
            list[0] = .object(one)
            fields[key] = .array(list)
        }
    }

    private func refusal(_ call: ToolCall) throws -> String {
        guard case .failure(let refusal) = AskCard.make(from: call) else {
            Issue.record("\(call.name) was made")
            return ""
        }
        return refusal.reason
    }

    @Test("Each tool makes its card", arguments: CardSamples.all)
    func good(call: ToolCall) throws {
        let card = try AskCard.make(from: call).get()
        #expect(card.title == call.input["title"]?.string)
        #expect(AskCard.tools.contains { $0.name == call.name })
        // It is saved with its chat, so it comes back as it was.
        #expect(try JSONDecoder().decode(AskCard.self, from: JSONEncoder().encode(card)) == card)
    }

    @Test("A tool to each kind, and no name twice")
    func tools() {
        #expect(AskCard.tools.count == 7 && Set(AskCard.tools.map(\.name)).count == 7)
        #expect(CardSamples.all.map(\.name) == AskCard.tools.map(\.name))
    }

    /// Both providers' strict tools: every property required, no other
    /// allowed, and no constraint either refuses.
    @Test("Every schema is one a strict tool takes", arguments: AskCard.tools)
    func schemas(tool: ToolDefinition) {
        func check(_ schema: JSONValue) {
            guard case .object(let fields) = schema else { return }
            #expect(Set(fields.keys).isSubset(of: ["type", "properties", "required", "additionalProperties", "items", "description", "enum"]))
            if schema["type"]?.string == "object", case .object(let properties)? = schema["properties"] {
                #expect(Set(schema["required"]?.array?.compactMap(\.string) ?? []) == Set(properties.keys))
                #expect(schema["additionalProperties"]?.bool == false)
                properties.values.forEach(check)
            }
            if let items = schema["items"] { check(items) }
        }
        check(tool.schema)
    }

    @Test("What a card holds is what was asked for")
    func contents() throws {
        guard case .graph(let graph) = try AskCard.make(from: CardSamples.graph).get() else { Issue.record("no graph"); return }
        #expect(graph.slider == AskCard.Graph.Slider(letter: "p", from: 0.5, to: 3, start: 2))
        #expect(graph.curves.map(\.formula) == ["1/x^p", "1/x"] && graph.xTo == 8)
        guard case .flashcards(let deck) = try AskCard.make(from: CardSamples.flashcards).get() else { Issue.record("no cards"); return }
        #expect(deck.cards.map(\.source) == [1, 1, nil, 2], "0 is no source")
        guard case .quiz(let quiz) = try AskCard.make(from: CardSamples.quiz).get() else { Issue.record("no quiz"); return }
        #expect(quiz.questions.map(\.answer) == [1, 1])
    }

    @Test("A graph with no slider needs no letter and reads none of its numbers")
    func noSlider() throws {
        let none = JSONValue.object(["letter": .string(""), "from": .number(0), "to": .number(0), "start": .number(0)])
        let plain = changing(CardSamples.graph) {
            $0["slider"] = none
            $0["curves"] = .array([.object(["label": .string("y = x²"), "formula": .string("x^2")])])
        }
        guard case .graph(let graph) = try AskCard.make(from: plain).get() else { Issue.record("no graph"); return }
        #expect(graph.slider == nil)
        // The letter is gone, so the formula that used it can't be read.
        #expect(try refusal(changing(CardSamples.graph) { $0["slider"] = none }).contains("curve 1"))
    }

    @Test("A graph that cannot be drawn is refused, saying what to change")
    func graphs() throws {
        func graph(_ change: (inout [String: JSONValue]) -> Void) throws -> String { try refusal(changing(CardSamples.graph, change)) }
        #expect(try graph { $0["x_to"] = .number(0) }.contains("x_from must be the smaller"))
        #expect(try graph { $0["y_to"] = .number(.infinity) }.contains("y_to is not a number"))
        #expect(try graph { $0["y_from"] = .number(1e300); $0["y_to"] = .number(1.0000000000001e300) }.contains("too close"))
        #expect(try graph { $0["y_from"] = .number(-9); $0["y_to"] = .number(-8) }.contains("inside the window"))
        #expect(try graph { $0["curves"] = .array([]) }.contains("curves has 0; it takes 1 to 4"))
        #expect(try refusal(changing(CardSamples.graph, first: "curves") { $0["formula"] = .string("1/q") }).contains("“q”"))
        func slider(_ letter: String, _ from: Double, _ to: Double, _ start: Double) throws -> String {
            try graph { $0["slider"] = .object(["letter": .string(letter), "from": .number(from), "to": .number(to), "start": .number(start)]) }
        }
        #expect(try slider("p", 0, 3, 4).contains("not between"))
        #expect(try slider("p", 3, 1, 2).contains("the smaller"))
        #expect(try slider("x", 0, 3, 1).contains("not x or e"))
        #expect(try slider("e", 0, 3, 1).contains("not x or e"))
        #expect(try slider("pq", 0, 3, 1).contains("characters long"))
        #expect(try graph { $0["curves"] = .array([.object(["label": .string("y = x"), "formula": .string("x")])]) }.contains("No formula uses"))
    }

    @Test("A quiz's answer is one of its choices, and its choices differ")
    func quizzes() throws {
        func question(_ change: (inout [String: JSONValue]) -> Void) throws -> String { try refusal(changing(CardSamples.quiz, first: "questions", change)) }
        #expect(try question { $0["answer"] = .number(4) }.contains("In question 1, answer is 4"))
        #expect(try question { $0["answer"] = .number(-1) }.contains("count from 0 to 3"))
        #expect(try question { $0["answer"] = .number(1.5) }.contains("not a whole number"))
        #expect(try question { $0["choices"] = .array([.string("a"), .string("a")]) }.contains("the same"))
        #expect(try question { $0["choices"] = .array([.string("a")]) }.contains("choices has 1"))
        #expect(try question { $0["why"] = .string(" ") }.contains("why is empty"))
    }

    @Test("A table's rows are as long as its columns")
    func tables() throws {
        let short = changing(CardSamples.table) { $0["rows"] = .array([.array([.string("a"), .string("b"), .string("c")]), .array([.string("a")])]) }
        #expect(try refusal(short).contains("row 2 has 1 cells and there are 3 columns"))
        #expect(try refusal(changing(CardSamples.table) { $0["columns"] = .array([.string("a"), .string("")]) }).contains("needs a heading"))
        #expect(try refusal(changing(CardSamples.table) { $0["rows"] = .array([.string("a")]) }).contains("not a list"))
        #expect(try refusal(changing(CardSamples.table) { $0["rows"] = .array(Array(repeating: .array([]), count: 21)) }).contains("rows has 21"))
    }

    @Test("A wrong line says what is wrong with it")
    func checks() throws {
        #expect(try refusal(changing(CardSamples.check, first: "lines") { $0["is_right"] = .bool(false) }).contains("In line 1, note is empty"))
        #expect(try refusal(changing(CardSamples.check, first: "lines") { $0["is_right"] = .string("yes") }).contains("not true or false"))
    }

    @Test("A timeline goes oldest first")
    func timelines() throws {
        #expect(try refusal(changing(CardSamples.timeline, first: "events") { $0["year"] = .number(1800) }).contains("oldest first"))
        #expect(try refusal(changing(CardSamples.timeline) { $0["events"] = .array([]) }).contains("events has 0"))
    }

    @Test("A plan's days fit their column")
    func plans() throws {
        #expect(try refusal(changing(CardSamples.plan, first: "items") { $0["day"] = .string("Wednesday, December 3") }).contains("the most is 12"))
    }

    @Test("What is missing, empty, too long, typeset or no card at all is refused")
    func anything() throws {
        #expect(try refusal(changing(CardSamples.plan) { $0["title"] = nil }).contains("title is missing"))
        #expect(try refusal(changing(CardSamples.plan) { $0["title"] = .null }).contains("title is missing"))
        #expect(try refusal(changing(CardSamples.plan) { $0["title"] = .string("\n") }).contains("title is empty"))
        #expect(try refusal(changing(CardSamples.plan) { $0["title"] = .string(String(repeating: "a", count: 61)) }).contains("61 characters"))
        #expect(try refusal(changing(CardSamples.flashcards, first: "cards") { $0["front"] = .string(#"What is \frac{1}{2}?"#) }).contains("LaTeX"))
        #expect(try refusal(changing(CardSamples.flashcards, first: "cards") { $0["front"] = .string("Sum $x_1$?") }).contains("LaTeX"))
        #expect(try refusal(changing(CardSamples.flashcards, first: "cards") { $0["source"] = .number(-1) }).contains("source is -1"))
        #expect(try refusal(ToolCall(id: "1", name: "show_map", input: .object([:]))).contains("show_map"))
        #expect(try refusal(ToolCall(id: "1", name: "show_quiz", input: .null)).contains("missing"))
        let priced = changing(CardSamples.flashcards, first: "cards") { $0["front"] = .string("It cost $5 and then $6. How much more?") }
        #expect(throws: Never.self) { try AskCard.make(from: priced).get() }
    }
}
