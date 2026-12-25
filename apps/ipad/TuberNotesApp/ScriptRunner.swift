import Foundation
import WebKit

/// Runs a small program the assistant wrote, in JavaScript, on this iPad: in
/// the system's web process, in a worker of a page with nothing on it. A
/// worker has no page to reach, so no frame, link or call to get out by, and
/// what it could ask the web for, the page's policy and a rule both refuse.
/// Each run has a page of its own, and one that doesn't end is ended with it
/// (`Docs/Contract.md`, *The assistant*).
@MainActor
final class ScriptRunner: NSObject, WKNavigationDelegate {
    enum Outcome: Equatable {
        case output(String)
        case failed(String)
    }

    /// How long a program may take, and the most it may say.
    static let time: Duration = .seconds(10)
    static let longest = 20_000

    private var view: WKWebView?
    private var opened: CheckedContinuation<Void, Never>?

    static func run(_ code: String, for time: Duration = ScriptRunner.time) async -> Outcome {
        await ScriptRunner().run(code, for: time)
    }

    private func run(_ code: String, for time: Duration) async -> Outcome {
        guard let rules = try? await WKContentRuleListStore.default().compileContentRuleList(
            forIdentifier: "ask-script", encodedContentRuleList: """
                [{"trigger":{"url-filter":"^https?://"},"action":{"type":"block"}},{"trigger":{"url-filter":"^wss?://"},"action":{"type":"block"}}]
                """
        ) else { return .failed("Code can't run on this iPad just now.") }
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.userContentController.add(rules)
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = self
        self.view = view
        defer { self.view = nil }
        await withCheckedContinuation { waiting in
            opened = waiting
            view.loadHTMLString(Self.page, baseURL: nil)
        }
        // Whichever ends first. A program still going is dropped with its
        // page, whose process ends with it.
        return await withCheckedContinuation { (answer: CheckedContinuation<Outcome, Never>) in
            var waiting: CheckedContinuation<Outcome, Never>? = answer
            func settle(_ outcome: Outcome) {
                waiting?.resume(returning: outcome)
                waiting = nil
            }
            let limit = Task {
                try? await Task.sleep(for: time)
                guard !Task.isCancelled else { return }
                settle(.failed("It ran for more than \(time.components.seconds) seconds and was stopped."))
            }
            view.callAsyncJavaScript(Self.program, arguments: ["code": code, "harness": Self.harness], in: nil, in: .page) { result in
                limit.cancel()
                switch result {
                case .success(let said as [String: String]):
                    settle(said["failed"].map { .failed(String($0.prefix(Self.longest))) } ?? .output(String((said["output"] ?? "").prefix(Self.longest))))
                case .success, .failure: settle(.failed("It stopped before it finished."))
                }
            }
        }
    }

    /// Nothing may be loaded; only a worker made here, and a program handed
    /// to it, may run.
    private static let page = """
        <!doctype html><meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'unsafe-eval'; worker-src blob:">
        """

    /// Hands the code to a worker and waits for what it says.
    private static let program = """
        const worker = new Worker(URL.createObjectURL(new Blob([harness], { type: "text/javascript" })))
        return await new Promise((done) => {
            worker.onmessage = (message) => { worker.terminate(); done(message.data) }
            worker.onerror = (event) => { worker.terminate(); done({ failed: event.message || "It couldn't be run." }) }
            worker.postMessage(code)
        })
        """

    /// The worker's own script: runs the code with a console that keeps what
    /// it says, and gives back that and what the code returned.
    private static let harness = """
        onmessage = async ({ data: code }) => {
            const said = []
            const show = (value) => {
                if (typeof value === "string") return value
                if (typeof value === "bigint" || typeof value === "function" || value instanceof Error) return String(value)
                const text = JSON.stringify(value, (key, inner) => typeof inner === "bigint" ? String(inner)
                    : inner instanceof Map ? [...inner] : inner instanceof Set ? [...inner]
                    : typeof inner === "number" && !Number.isFinite(inner) ? String(inner) : inner)
                return text === undefined ? String(value) : text
            }
            const log = (...values) => { said.push(values.map(show).join(" ")) }
            const console = { log, info: log, warn: log, error: log, debug: log, table: log }
            try {
                const Program = Object.getPrototypeOf(async function () {}).constructor
                const result = await new Program("console", code)(console)
                if (result !== undefined) said.push(show(result))
                postMessage({ output: said.join("\\n") })
            } catch (error) {
                postMessage({ failed: [...said, String(error)].join("\\n") })
            }
        }
        """

    // MARK: The page

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { open() }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) { open() }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) { open() }

    /// The empty page, and nowhere else.
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        opened != nil && action.request.url?.absoluteString == "about:blank" ? .allow : .cancel
    }

    private func open() {
        opened?.resume()
        opened = nil
    }
}
