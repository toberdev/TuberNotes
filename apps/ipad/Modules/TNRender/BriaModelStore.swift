import CoreML
import CryptoKit
import Foundation

/// Stores the optional BRIA download for offline use. The download contains
/// three pinned model files and never receives notebook content.
package actor BriaModelStore {
    package static let shared = BriaModelStore()

    private static let files = [
        ("Manifest.json", 617, "ddba5ce622c8765145f039acb95ec28d92265bc111397b444d109fb01ac6c9dd"),
        ("Data/com.apple.CoreML/model.mlmodel", 3_252_446, "ef6031ea7ef7c8ae91217a74606208db7c82ec5adca112c5224db9ebe021947c"),
        ("Data/com.apple.CoreML/weights/weight.bin", 241_333_920, "d85cd30f732009782edd92614b1f0a740a82af5ca42191fde802dff466925467"),
    ]
    package static let downloadSize = files.reduce(Int64(0)) { $0 + Int64($1.1) }
    private let revision = "0da071b52c402b293c8b13af9148bac21b4a8456"
    private let directory: URL
    private var busy = false

    private enum Fault: Error { case busy, invalidDownload }

    package enum Progress: Sendable {
        case receiving(Int64)
        case preparing
    }

    private final class Downloader: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
        private struct Transfer: Sendable {
            let task: URLSessionDownloadTask
            let target: URL
            let offset: Int64
            let size: Int64
            let completion: CheckedContinuation<Void, any Error>
        }

        private let lock = NSLock()
        // The store starts one file at a time. The lock covers the active
        // task across that caller, the URLSession delegate and cancellation.
        private var active: Transfer?
        private let report: @Sendable (Progress) -> Void

        init(report: @escaping @Sendable (Progress) -> Void) {
            self.report = report
        }

        func receive(_ source: URL, to target: URL, using session: URLSession, offset: Int64, size: Int64) async throws {
            try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { completion in
                    let task = session.downloadTask(with: source)
                    lock.withLock {
                        active = Transfer(task: task, target: target, offset: offset, size: size, completion: completion)
                        if Task.isCancelled { task.cancel() }
                        task.resume()
                    }
                }
            } onCancel: {
                lock.withLock { active?.task.cancel() }
            }
        }

        func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                        didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
            let interval: Int64 = 256 * 1024
            guard totalBytesWritten / interval != (totalBytesWritten - bytesWritten) / interval,
                  let transfer = lock.withLock({ active }), transfer.task === downloadTask else { return }
            report(.receiving(transfer.offset + min(totalBytesWritten, transfer.size)))
        }

        func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
            guard let transfer = take(downloadTask) else { return }
            do {
                guard (downloadTask.response as? HTTPURLResponse)?.statusCode == 200 else { throw Fault.invalidDownload }
                // URLSession owns the temporary file until this callback returns.
                try FileManager.default.moveItem(at: location, to: transfer.target)
                transfer.completion.resume()
            } catch {
                transfer.completion.resume(throwing: error)
            }
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
            take(task)?.completion.resume(throwing: error ?? Fault.invalidDownload)
        }

        private func take(_ task: URLSessionTask) -> Transfer? {
            lock.withLock {
                guard active?.task === task else { return nil }
                defer { active = nil }
                return active
            }
        }
    }

    package init(directory: URL = URL.applicationSupportDirectory.appending(path: "BackgroundModels", directoryHint: .isDirectory)) {
        self.directory = directory
    }

    private var installed: URL {
        directory.appending(path: "BRIA-\(revision).mlmodelc", directoryHint: .isDirectory)
    }

    package func installedURL() -> URL? {
        FileManager.default.fileExists(atPath: installed.path) ? installed : nil
    }

    package func installedSize() -> Int64? {
        guard let root = installedURL(),
              let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey])
        else { return nil }
        var size: Int64 = 0
        for case let file as URL in files {
            guard let values = try? file.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
                  values.isRegularFile == true, let bytes = values.fileSize else { continue }
            size += Int64(bytes)
        }
        return size
    }

    package func download(report: @escaping @Sendable (Progress) -> Void = { _ in }) async throws {
        guard installedURL() == nil else { return }
        guard !busy else { throw Fault.busy }
        busy = true
        defer { busy = false }

        let manager = FileManager.default
        var storage = directory
        try manager.createDirectory(at: storage, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try storage.setResourceValues(values)

        let staging = directory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        let package = staging.appending(path: "BriaRMBG2.mlpackage", directoryHint: .isDirectory)
        defer { try? manager.removeItem(at: staging) }

        let base = URL(string: "https://huggingface.co/VincentGOURBIN/RMBG-2-CoreML/resolve/\(revision)/RMBG-2-native-int8.mlpackage/")!
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        let downloader = Downloader(report: report)
        let session = URLSession(configuration: configuration, delegate: downloader, delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        var received: Int64 = 0
        for (path, size, checksum) in Self.files {
            let target = package.appendingPathComponent(path)
            try manager.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try await downloader.receive(base.appendingPathComponent(path), to: target, using: session,
                                         offset: received, size: Int64(size))
            try Task.checkCancellation()
            guard try target.resourceValues(forKeys: [.fileSizeKey]).fileSize == size,
                  try Self.checksum(target) == checksum else { throw Fault.invalidDownload }
            received += Int64(size)
            report(.receiving(received))
        }
        report(.preparing)
        let compiled = try await MLModel.compileModel(at: package)
        defer { try? manager.removeItem(at: compiled) }
        try Task.checkCancellation()
        try manager.moveItem(at: compiled, to: installed)
    }

    package func remove() throws {
        guard !busy else { throw Fault.busy }
        if let installed = installedURL() { try FileManager.default.removeItem(at: installed) }
    }

    private static func checksum(_ file: URL) throws -> String {
        let reader = try FileHandle(forReadingFrom: file)
        defer { try? reader.close() }
        var digest = SHA256()
        while let data = try reader.read(upToCount: 1_048_576), !data.isEmpty {
            try Task.checkCancellation()
            digest.update(data: data)
        }
        return digest.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
