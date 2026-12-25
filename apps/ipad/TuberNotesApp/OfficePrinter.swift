import Foundation
import TNCore
import TNFormat
import TNModel
import TNRender
import UIKit
import WebKit

/// Has the system draw a PowerPoint deck or a Word document, and keeps what it
/// draws as a PDF, of a page a slide or of the document's pages: the drawing
/// is iPadOS's own, the one Files shows, and its words are words.
///
/// The file is somebody else's. It is opened in the system's web process and
/// never in this one, in a page of its own that is gone when this is, with its
/// scripts off and everything it could ask for refused: it is handed the file
/// and what the system makes of the file, and nothing else, so a picture kept
/// on a website is not fetched (`Docs/Contract.md`, *Structure*).
@MainActor
final class OfficePrinter: NSObject, WKNavigationDelegate, WKURLSchemeHandler {
    enum Fault: Error, Equatable, CustomStringConvertible {
        /// The system can't read it, or gave up on it.
        case unreadable(OfficeProgram)
        /// The one slide of it the system gave nothing for, by its number.
        case slide(Int)
        /// Its slides or its pages are too small for a page here, or too large.
        case size(OfficeProgram)

        var description: String {
            switch self {
            case .unreadable(let program): "This iPad can't draw it. Save it as a PDF in \(program.rawValue), then import that."
            case .slide(let number): "This iPad can't draw slide \(number). Save it as a PDF in PowerPoint, then import that."
            case .size(.powerPoint): "Its slides are too small or too big for a page. Change the slide size in PowerPoint, then import it again."
            case .size(.word): "Its pages are too small or too big. Change the paper size in Word, then import it again."
            }
        }
    }

    /// The longest the system may take over a page, and over a file it opens
    /// whole, in seconds the app is running for: one that never ends must not
    /// hold the next import up.
    private static let pageTime = 60, fileTime = 180

    private let file: OfficeFile
    private var view: WKWebView?
    /// Ends the wait there is, if there is one, with a fault.
    private var giveUp: ((any Error) -> Void)?
    private var opened: (() -> Void)?
    /// What is being handed over, and where it is asked for.
    private var pieces: [Data] = []
    private var address = URL(string: "\(scheme)://file/0")!
    private var openedCount = 0
    private var serving: Task<Void, Never>?

    /// Writes `file` into `sink` as a PDF. `progress` is told how many pages
    /// are in it and of how many. Throws `CancellationError` when its task is
    /// cancelled.
    static func print(_ file: OfficeFile, to sink: ByteSink, progress: (Int, Int) -> Void) async throws {
        let printer = OfficePrinter(file)
        defer { printer.close() }
        try await printer.print(to: sink, progress: progress)
    }

    private init(_ file: OfficeFile) { self.file = file }

    private var unreadable: Fault { .unreadable(file.program) }

    private func print(to sink: ByteSink, progress: (Int, Int) -> Void) async throws {
        // Nothing is made of paper no page can be.
        if case .document(let document) = file, !document.facts.sections.allSatisfy({ PageGeometry(width: $0.width, height: $0.height).isWithinBounds }) { throw Fault.size(.word) }
        guard let binder = PDFBinder(to: sink, pageCount: file.pageCount ?? .max) else { throw unreadable }
        for index in 0..<file.drawingCount {
            pieces = try await Self.drawing(index, of: file)
            var done = 0, hasFailed = false, isDone = false
            while !isDone {
                do {
                    let sheets = try await open()
                    guard file.pageCount == nil || sheets.count == 1 else { throw unreadable }
                    guard !sheets.isEmpty else { throw OfficeFault(.empty, file.program) }
                    while done < sheets.count {
                        let area = sheets[done].area
                        guard PageGeometry(width: area.width, height: area.height).isWithinBounds else { throw Fault.size(file.program) }
                        progress(index + done, max(file.drawingCount, sheets.count))
                        guard try await binder.add(draw(sheets[done]), page: file.page(at:)) else { throw unreadable }
                        done += 1
                    }
                    isDone = true
                } catch Fault.unreadable where !hasFailed {
                    // The web process can be ended under this, as it is when
                    // the app has been away and another needed the room. A new
                    // one goes on from here.
                    hasFailed = true
                    close()
                } catch Fault.unreadable {
                    if case .deck(let deck) = file, let slides = deck.slides { throw Fault.slide(slides[index].number) }
                    throw unreadable
                }
            }
        }
        try await binder.finish()
    }

    /// A page to be, on the web page.
    private struct Sheet {
        /// Where it is there.
        let area: CGRect
        let pictureCount: Int
    }

    /// Now and then the system draws a page before a picture on it has
    /// reached what does the drawing, and leaves the picture out: about one
    /// slide in fifty (iPadOS 27.0). It is there a moment later, so a page
    /// short of a picture is drawn again. One that stays short is kept: the
    /// same picture under two names is drawn as one.
    private func draw(_ sheet: Sheet) async throws -> Data {
        guard let view else { throw unreadable }
        let configuration = WKPDFConfiguration()
        configuration.rect = sheet.area
        var page = Data()
        for turn in 0..<5 {
            if turn > 0 { try await Task.sleep(for: .milliseconds(20 * turn)) }
            page = try await answer(within: Self.pageTime) { done in
                view.createPDF(configuration: configuration) { [unreadable] in done($0.mapError { _ in unreadable }) }
            }
            if PDFBinder.pictureCount(in: page) >= sheet.pictureCount { break }
        }
        return page
    }

    @concurrent
    private nonisolated static func drawing(_ index: Int, of file: OfficeFile) async throws(OfficeFault) -> [Data] { try file.drawing(index) }

    private func close() {
        serving?.cancel()
        view?.stopLoading()
        view?.removeFromSuperview()
        view = nil
    }

    // MARK: The page

    private static let scheme = "tn-file"

    /// Nothing may be loaded but the file, and what the system makes of it as
    /// it reads it.
    static let rules = """
        [{"trigger":{"url-filter":".*"},"action":{"type":"block"}},
         {"trigger":{"url-filter":"^\(scheme):"},"action":{"type":"ignore-previous-rules"}},
         {"trigger":{"url-filter":"^x-apple-ql-id:"},"action":{"type":"ignore-previous-rules"}}]
        """

    private func makeView() async throws -> WKWebView {
        guard let rules = try await WKContentRuleListStore.default().compileContentRuleList(forIdentifier: "office", encodedContentRuleList: Self.rules)
        else { throw unreadable }
        try Task.checkCancellation()
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.userContentController.add(rules)
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        configuration.setURLSchemeHandler(self, forURLScheme: Self.scheme)
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 1024, height: 768), configuration: configuration)
        view.navigationDelegate = self
        // Behind everything in the window: the system puts the process of a
        // page that is in none to sleep.
        view.isUserInteractionEnabled = false
        view.accessibilityElementsHidden = true
        let window = UIApplication.shared.sceneInFront?.keyWindow
        window?.insertSubview(view, at: 0)
        return view
    }

    /// How long the system may take over all it has been given.
    private var patience: Int { file.pageCount == nil ? Self.fileTime : Self.pageTime }

    /// Opens `pieces`, puts right what comes of them, and gives back the
    /// slides or the pages on the web page.
    private func open() async throws -> [Sheet] {
        let view: WKWebView
        if let made = self.view { view = made } else { view = try await makeView() }
        self.view = view
        openedCount += 1
        // Rich text is only told by the end of its name.
        address = URL(string: "\(Self.scheme)://file/\(openedCount)\(file.mimeType == "application/rtf" ? ".rtf" : "")")!
        try await answer(within: patience) { (done: @escaping Answer<Void>) in
            opened = { done(.success(())) }
            view.load(URLRequest(url: address))
        }
        let missing = try await run(SlidePage.missingFonts, in: view, [:]) as [String]
        let areas: [[Double]] = switch file {
        case .deck: try await run(SlidePage.layOut, in: view, ["fonts": StandInFonts.rules(for: missing)])
        case .document(let document): try await run(WordPage.layOut, in: view, WordPage.arguments(for: document, missing: missing))
        }
        return areas.map { Sheet(area: CGRect(x: $0[0], y: $0[1], width: $0[2], height: $0[3]), pictureCount: Int($0[4])) }
    }

    private func run<Value: Sendable>(_ script: String, in view: WKWebView, _ arguments: [String: Any]) async throws -> Value {
        try await answer(within: patience) { done in
            view.callAsyncJavaScript(script, arguments: arguments, in: nil, in: .defaultClient) { [unreadable] result in
                if case .failure(let error) = result { TNLog.event(.lifecycle, "a script of \(script.count) letters stopped. \((error as NSError).userInfo)") }
                done(result.flatMap { ($0 as? Value).map(Result.success) ?? .failure(unreadable) }.mapError { _ in unreadable })
            }
        }
    }

    // MARK: Waiting

    private typealias Answer<Value> = @MainActor @Sendable (Result<Value, any Error>) -> Void

    /// What `start` comes back with. It doesn't wait for it past `seconds`,
    /// a cancellation, or the end of the web process, which may never answer.
    private func answer<Value: Sendable>(within seconds: Int, _ start: (@escaping Answer<Value>) -> Void) async throws -> Value {
        try Task.checkCancellation()
        // Counted a second at a time, so the time the app is put to sleep for
        // is not part of it.
        let limit = Task {
            for _ in 0..<seconds {
                try? await Task.sleep(for: .seconds(1))
                if Task.isCancelled { return }
            }
            giveUp?(unreadable)
        }
        defer {
            limit.cancel()
            giveUp = nil
        }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (waiting: CheckedContinuation<Value, any Error>) in
                var waiting: CheckedContinuation<Value, any Error>? = waiting
                let settle: Answer<Value> = { result in
                    waiting?.resume(with: result)
                    waiting = nil
                }
                giveUp = { settle(.failure($0)) }
                start(settle)
            }
        } onCancel: {
            Task { @MainActor in self.giveUp?(CancellationError()) }
        }
    }

    // MARK: The file, handed over

    func webView(_ webView: WKWebView, start task: any WKURLSchemeTask) {
        guard task.request.url == address else { return task.didFailWithError(URLError(.unsupportedURL)) }
        let length = pieces.reduce(0) { $0 + $1.count }
        task.didReceive(URLResponse(url: address, mimeType: file.mimeType, expectedContentLength: length, textEncodingName: nil))
        serving = Task { [pieces] in
            for piece in pieces {
                var at = piece.startIndex
                while at < piece.endIndex {
                    let end = min(at + 4 * 1024 * 1024, piece.endIndex)
                    task.didReceive(piece[at..<end])
                    // Gives a big piece time to leave, so that an old deck of
                    // a few hundred megabytes doesn't pile up on its way.
                    if end < piece.endIndex { try? await Task.sleep(for: .milliseconds(5)) }
                    if Task.isCancelled { return }
                    at = end
                }
            }
            task.didFinish()
        }
    }

    func webView(_ webView: WKWebView, stop task: any WKURLSchemeTask) { serving?.cancel() }

    // MARK: How it went

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { opened?() }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) { giveUp?(unreadable) }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) { giveUp?(unreadable) }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { giveUp?(unreadable) }

    /// The file, and nowhere it says to go.
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        action.request.url == address && action.targetFrame?.isMainFrame == true ? .allow : .cancel
    }
}
