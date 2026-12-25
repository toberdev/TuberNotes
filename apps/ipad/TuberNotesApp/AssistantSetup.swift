import Foundation
import TNAssistant
import TNCore
import TNEditor
import TNLibrary
import TNModel

/// Who questions go to, and in a screenshot's launch the script that answers.
extension AppDesk {
    static func assistant() -> ([ProviderID: any AssistantProvider], AssistantAccess) {
        // One door out for all three: each names its own host.
        let transport = URLSessionTransport()
        #if DEBUG
        let chatGPT = LaunchScene.current.chatGPT.map { shot in
            let scripted: ChatGPTPlan.Scripted = switch shot {
            case .signedIn: .signedIn
            case .noPlan: .noPlan
            case .signedOut: .signedOut
            case .declined: .declined
            case .ended: .ended
            }
            return ChatGPTPlan.scripted(scripted)
        } ?? ChatGPTPlan(store: Keychain(), transport: transport)
        if let script = LaunchScene.current.askScript {
            let keys = MemoryKeyStore(script == .noKey ? [:] : [.claude: "scripted"])
            let wait: Duration = script == .streaming ? .milliseconds(300) : .milliseconds(20)
            if let steps = AskShots.script(script) {
                return ([.claude: ScriptedProvider(steps)], AssistantAccess(keys: keys, chatGPT: chatGPT))
            }
            return ([.claude: ScriptedProvider { request in
                let selected = Self.isSelection(request)
                // Its notes first, and the answer once they are placed.
                if case .question? = request.turns.last {
                    return ScriptedProvider.calls(selected ? Self.scriptedSelectionNotes(for: request) : Self.scriptedNotes(for: request), after: wait)
                }
                return ScriptedProvider.words(selected ? Self.scriptedSelectionAnswer : Self.scriptedAnswer, every: wait)
            }], AssistantAccess(keys: keys, chatGPT: chatGPT))
        }
        if LaunchScene.current.review != nil {
            return ([.claude: ScriptedProvider { _ in StudyShots.writtenCards }], AssistantAccess(keys: MemoryKeyStore([.claude: "scripted"]), chatGPT: chatGPT))
        }
        if LaunchScene.current.chatGPT != nil {
            return ([.claude: ClaudeProvider(transport: transport), .openAI: OpenAIProvider(transport: transport)],
                    AssistantAccess(keys: MemoryKeyStore(), chatGPT: chatGPT))
        }
        #else
        let chatGPT = ChatGPTPlan(store: Keychain(), transport: transport)
        #endif
        return (
            [.claude: ClaudeProvider(transport: transport), .openAI: OpenAIProvider(transport: transport)],
            AssistantAccess(keys: Keychain(), chatGPT: chatGPT)
        )
    }

    #if DEBUG
    /// `-TNSignInProbe`: the sign-in's page, opened at the listener's own
    /// redirect with a made-up state, stays up a few seconds once the
    /// listener has heard it, so a screenshot shows what the listener
    /// answered, and then the app takes it away and says what came back.
    func probeSignInPage() async {
        try? await Task.sleep(for: .seconds(2))
        do {
            let listener = try await LoopbackCallback.open()
            let page = WebSignInPage()
            page.show(URL(string: listener.redirect.absoluteString + "?state=probe&code=probe")!) { listener.close() }
            let returned = try await listener.callback()
            TNLog.event(.lifecycle, "sign-in probe: the listener heard \(returned.path) on port \(returned.port ?? 0)")
            try? await Task.sleep(for: .seconds(4))
            page.dismiss()
            listener.close()
            say("Sign-in probe: the page reached 127.0.0.1:\(returned.port ?? 0)\(returned.path), and the app took it away.")
        } catch {
            TNLog.event(.lifecycle, "sign-in probe failed: \(error)")
            say("Sign-in probe failed: \(error)")
        }
    }

    static let scriptedQuestion = "Check my work on this page."
    private nonisolated static let scriptedAnswer = """
        Problem 1 asks you to show that the sum converges, and so far the page has the question and a curve. \
        Compare each term with 1/n²: since 1/n² ≤ 1/(n(n−1)) for n ≥ 2, the partial sums telescope and stay below 2. \
        A sum of positive terms whose partial sums are bounded converges, so that is the whole argument.
        """

    private nonisolated static let scriptedSelectionAnswer = """
        This is the problem's statement, and the work for it is still to come. \
        To show the sum converges, bound its partial sums: compare 1/n² with 1/(n(n−1)) = 1/(n−1) − 1/n, \
        whose sum telescopes.
        """

    /// Whether the question's picture is a lasso selection's, by the title
    /// the pane gives it.
    private nonisolated static func isSelection(_ request: AskRequest) -> Bool {
        guard case .question(_, let images, _)? = request.turns.last(where: { if case .question = $0 { true } else { false } }) else { return false }
        return images.first?.title.hasPrefix("the part of") == true
    }

    /// One note on a selection's picture, boxed round the middle of it,
    /// where the selected ink is: the picture reaches a little past the
    /// selection on every side.
    private nonisolated static func scriptedSelectionNotes(for request: AskRequest) -> [ToolCall] {
        guard case .question(_, let images, _)? = request.turns.last, let picture = images.first else { return [] }
        let w = Double(picture.width), h = Double(picture.height)
        return [AssistantPrompt.noteCall(id: "scripted-selection", image: picture.number, text: "bound this sum next", box: [w * 0.1, h * 0.3, w * 0.9, h * 0.7])]
    }

    /// Two notes on the seeded homework page (`seedHomework`), boxed in the
    /// picture's pixels as a model would box them: one on the curve, one on
    /// the problem. The page is US Letter, 612 points wide.
    private nonisolated static func scriptedNotes(for request: AskRequest) -> [ToolCall] {
        guard case .question(_, let images, _)? = request.turns.last, let picture = images.first else { return [] }
        let scale = Double(picture.width) / 612
        func box(_ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double) -> [Double] { [x0, y0, x1, y1].map { $0 * scale } }
        return [
            AssistantPrompt.noteCall(id: "scripted-1", image: picture.number, text: "a picture of the terms, not yet a bound", box: box(66, 112, 354, 166)),
            AssistantPrompt.noteCall(id: "scripted-2", image: picture.number, text: "compare with 1/(n(n−1)) here", box: box(70, 198, 300, 224)),
        ]
    }
    #endif
}
