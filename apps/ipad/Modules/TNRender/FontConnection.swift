import Foundation

/// The door to Google Fonts (`Docs/Contract.md`, *Structure*): the one file
/// that names `URLSession` for it, over https, to its two hosts and nowhere a
/// reply points instead.
///
/// It says nothing of the person or the iPad: no cookies, no address it came
/// from, no version of anything, and no list of the languages they read,
/// which the system would send by itself. Google sees the request and the
/// address it came from on the internet, as any server does.
final class FontConnection: Sendable {
    private let session: URLSession

    init() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.waitsForConnectivity = false
        configuration.timeoutIntervalForRequest = 20
        configuration.timeoutIntervalForResource = 600
        configuration.httpAdditionalHeaders = ["User-Agent": "TuberNotes", "Accept-Language": "en"]
        session = URLSession(configuration: configuration)
    }

    func fetch(_ address: URL, limit: Int, progress: @escaping @Sendable (Double) -> Void) async throws -> Data {
        guard GoogleFonts.isGoogles(address) else { throw FontFault.refused }
        let task = session.dataTask(with: address)
        let reply = Reply(limit: limit, progress: progress)
        task.delegate = reply
        return try await withTaskCancellationHandler {
            try await reply.data(of: task)
        } onCancel: {
            task.cancel()
        }
    }

    /// One reply, gathered in memory and dropped the moment it is too long.
    private final class Reply: NSObject, URLSessionDataDelegate, @unchecked Sendable {
        private let limit: Int
        private let progress: @Sendable (Double) -> Void
        // The session's queue delivers one call at a time; the lock is for
        // the caller that waits.
        private let lock = NSLock()
        private var waiting: CheckedContinuation<Data, any Error>?
        // A request canceled before it was sent can end before it is waited for.
        private var outcome: Result<Data, any Error>?
        private var data = Data()
        private var fault: FontFault?
        private var expected: Int64 = 0

        init(limit: Int, progress: @escaping @Sendable (Double) -> Void) {
            self.limit = limit
            self.progress = progress
        }

        func data(of task: URLSessionDataTask) async throws -> Data {
            try await withCheckedThrowingContinuation { waiting in
                let ended = lock.withLock {
                    if outcome == nil { self.waiting = waiting }
                    return outcome
                }
                if let ended { waiting.resume(with: ended) } else { task.resume() }
            }
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest) async -> URLRequest? {
            request.url.map(GoogleFonts.isGoogles) == true ? request : nil
        }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse) async -> URLSession.ResponseDisposition {
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else { return refuse(.refused) }
            // The length on the wire, which is of the packed bytes, as what
            // the task counts is.
            expected = Int64(http.value(forHTTPHeaderField: "Content-Length") ?? "") ?? 0
            return expected > Int64(limit) ? refuse(.tooBig) : .allow
        }

        private func refuse(_ fault: FontFault) -> URLSession.ResponseDisposition {
            lock.withLock { self.fault = fault }
            return .cancel
        }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
            guard self.data.count + data.count <= limit else {
                lock.withLock { fault = .tooBig }
                dataTask.cancel()
                return
            }
            self.data.append(data)
            if expected > 0 { progress(min(1, Double(dataTask.countOfBytesReceived) / Double(expected))) }
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
            let fault = lock.withLock { self.fault }
            let ended: Result<Data, any Error> = if let fault {
                .failure(fault)
            } else if let error {
                .failure((error as? URLError)?.code == .cancelled ? CancellationError() : FontFault.offline)
            } else {
                .success(data)
            }
            if case .success = ended { progress(1) }
            lock.withLock {
                outcome = ended
                return waiting.take()
            }?.resume(with: ended)
        }
    }

    deinit { session.invalidateAndCancel() }
}
