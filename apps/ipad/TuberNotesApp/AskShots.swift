#if DEBUG
import Foundation
import TNAssistant
import TNModel

/// The conversations `-TNAskScript` poses the pane on that need tools: a
/// scripted answer that searches and reads, and a toolbox with made-up
/// pages behind it, so a screenshot needs no library and asks no one.
enum AskShots {
    static let question = "Why does the integral cap the sum, and where is that in the textbook?"

    @MainActor static let toolbox = ShotToolbox()

    /// The provider's script for `shot`, or nil for one that is not ours.
    static func script(_ shot: AskScriptShot) -> (@Sendable (AskRequest) -> [ScriptedProvider.Step])? {
        switch shot {
        case .answered, .streaming, .noKey: return nil
        case .markdown: return { _ in ScriptedProvider.words(markdown, every: .milliseconds(1)) }
        case .markdownStreaming: return { _ in ScriptedProvider.words(markdown, every: .milliseconds(60)) }
        case .working, .thinking, .asking, .cited: break
        }
        return { request in
            let asked = request.turns.lastIndex { if case .question = $0 { true } else { false } } ?? 0
            let rounds = request.turns[asked...].count { if case .results = $0 { true } else { false } }
            switch rounds {
            case 0:
                return calls(["look", "search"], thinking: ["Working out what the area under the curve covers"])
            case 1:
                switch shot {
                case .thinking: return [.event(.thought("Comparing each bar with the curve above it"), after: .milliseconds(300)), .event(.thought("Comparing each bar with the curve above it"), after: .seconds(3600))]
                case .asking: return calls(["write"])
                case .working: return calls(["readSlowly"])
                default: return calls(["read"], thinking: ["The first bar sits left of the curve, so it has to be counted on its own"])
                }
            case 2:
                return calls(["check", "remember"])
            default:
                return ScriptedProvider.words(answer, every: .milliseconds(25)).map { step in
                    guard case .event(.ended(let reason, _, let replay), let wait) = step else { return step }
                    return .event(.ended(reason, AskUsage(input: 40_200, output: 1_100), replay), after: wait)
                }
            }
        }
    }

    private static func calls(_ names: [String], thinking: [String] = []) -> [ScriptedProvider.Step] {
        ScriptedProvider.calls(names.map { ToolCall(id: $0, name: $0, input: .object([:])) }, after: .milliseconds(200), thinking: thinking)
    }

    private static let markdown = #"""
        ## Why the sum stays under 2

        The integral **caps the bars after the first**, because each one sits *under* the curve $y = \frac{1}{x^2}$.

        1. Compare each bar with the curve
           - bar $n$ is `1/n^2` tall
           - the curve over it is **never lower**
        2. Add the areas: \(\int_1^\infty \frac{1}{x^2}\,dx = 1\)
        3. Put the first bar back

        | Bars | Sum | Under 2? |
        |:-----|----:|----------|
        | 1 | 1 | yes |
        | 10 | 1.5498 | yes |
        | 1,000 | 1.6439 | **yes** |

        > A series of positive terms with a ceiling converges.

        ```python
        total = sum(1 / n**2 for n in range(1, 1001))
        ```

        - [x] Write the limits on your integral
        - [ ] Try 1/n³ the same way

        More at [Paul's notes](https://tutorial.math.lamar.edu/Classes/CalcII/IntegralTest.aspx).
        """#

    private static let answer = """
        Every bar past the first fits under the curve, so together they can't cover more than the area, which is 1. \
        Add the first bar and the whole sum stays under 2 [3]. You used the same step for 1/n³ in your lecture notes [2], \
        and it is worked through in the book with a picture very like yours [4].

        Your line is right [9]. It only needs its limits.
        """
}

/// A toolbox whose every call comes to something made up.
@MainActor
final class ShotToolbox: AskToolbox {
    private static let calculus = NotebookID(), lecture = NotebookID(), homework = NotebookID()

    private static func source(_ number: Int, _ notebook: NotebookID, _ name: String, _ page: Int) -> AskSource {
        AskSource(number: number, notebook: notebook, name: name, page: PageID(), pageNumber: page)
    }

    private static let found = [
        source(1, calculus, "Calculus: Early Transcendentals", 738), source(2, lecture, "Lecture 8", 3), source(5, homework, "Homework 4", 2),
    ]
    private static let read = [
        source(3, calculus, "Calculus: Early Transcendentals", 739), source(4, calculus, "Calculus: Early Transcendentals", 740),
        source(6, lecture, "Lecture 8", 4),
    ]

    func tools(standingInFor missing: Set<HostedTool>) -> [ToolDefinition] { Array(repeating: AssistantPrompt.placeNote, count: 6) }

    var hosted: Set<HostedTool> { [] }

    func context(isFirst: Bool) -> String? {
        String(repeating: "Takes Calculus II with Dr. Lane, and likes a hint before the answer. ", count: 8)
    }

    func step(for call: ToolCall) -> AskStep {
        let (kind, doing, did): (AskStep.Kind, String, String) = switch call.name {
        case "look": (.look, "Looking at page 1", "Looked at page 1")
        case "search": (.search, "Searching the library for “integral test”", "Searched the library for “integral test”")
        case "read", "readSlowly": (.read, "Reading Calculus, pages 739 and 740", "Read Calculus, pages 739 and 740")
        case "write": (.write, "Adding text to page 1", "Added text to page 1")
        case "check": (.search, "Searching for a page on limits", "Searched for a page on limits")
        default: (.remember, "Remembering this", "Remembered your course")
        }
        return AskStep(id: call.id, kind: kind, doing: doing, did: did)
    }

    func permission(for call: ToolCall) -> ToolPermission {
        guard call.name == "write" else { return .allowed }
        return .ask(AskProposal(title: "Add text to page 1?", detail: "The integral from 1 to ∞ is 1, so with the first bar the sum is at most 2."))
    }

    func run(_ calls: [ToolCall]) async -> [ToolOutcome] {
        if calls.contains(where: { $0.name == "readSlowly" }) { try? await Task.sleep(for: .seconds(3600)) }
        try? await Task.sleep(for: .milliseconds(400))
        return calls.map { call in
            let text = String(repeating: "The remainder estimate for the integral test follows from the figure. ", count: 40)
            let result = ToolResult(id: call.id, text: text, isError: call.name == "check")
            return switch call.name {
            case "search": ToolOutcome(result, sources: Self.found)
            case "read": ToolOutcome(result, sources: Self.read)
            case "remember": ToolOutcome(result, remembered: UUID())
            default: ToolOutcome(result)
            }
        }
    }
}
#endif
