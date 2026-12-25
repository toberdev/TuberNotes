import Foundation
import Synchronization
import TNCore

/// The file primitives the space store keeps assets with. The space's own
/// database is SQLite's to write; an asset is a file beside it, written
/// once by stage, publish and sync, and never rewritten in place.
///
/// A seam rather than a concrete type so a test can fail call N or a
/// stat, the faults an asset write and an asset check have to survive.
package protocol PackageFileSystem: Sendable {
    /// `mkdir`, idempotent: an existing directory is not an error.
    func createDirectory(_ url: URL) throws
    /// Write `data` to a new file at `temp` (`O_CREAT | O_EXCL`), issue the
    /// barrier on its descriptor, close. The bytes are ordered before any
    /// rename that follows on this file system.
    func stage(_ data: Data, at temp: URL) throws
    /// `rename(temp, final)`: atomic replacement.
    func publish(_ temp: URL, to final: URL) throws
    /// `fsync` on the directory so the renames it holds are durable.
    func syncDirectory(_ url: URL) throws
    /// The file's bytes mapped read-only, never copied into memory; the
    /// mapping lives as long as the bytes. Only for a file written once and
    /// never rewritten in place: an asset.
    func readMapped(_ url: URL) throws -> Data
    /// False only for `ENOENT`: any other failed stat throws, because a
    /// file that could not be looked at is not an absent one.
    func exists(_ url: URL) throws -> Bool
    /// File names directly inside `directory`, no recursion, no hidden files.
    func list(_ directory: URL) throws -> [String]
    /// `unlink`; a missing file is not an error.
    func remove(_ url: URL) throws
}

extension PackageFileSystem {
    /// What a temp file a write staged is called, beside its final name, so
    /// one a crash left is known for what it is.
    package static var tempPrefix: String { "tmp-" }

    package func tempURL(beside final: URL) -> URL {
        final.deletingLastPathComponent()
            .appendingPathComponent("\(Self.tempPrefix)\(UUID().uuidString)-\(final.lastPathComponent)")
    }

    /// Stage, publish, sync: the commit sequence for a single file.
    /// `syncing: nil` skips the directory sync.
    package func writeAtomically(_ data: Data, to final: URL, syncing directory: URL?) throws {
        let temp = tempURL(beside: final)
        do {
            try stage(data, at: temp)
            try publish(temp, to: final)
            if let directory { try syncDirectory(directory) }
        } catch {
            try? remove(temp)
            throw error
        }
    }
}

package struct FileSystemError: Error, Sendable, Equatable, CustomStringConvertible {
    package enum Operation: String, Sendable { case mkdir, open, write, barrier, close, rename, fsync, read, stat, list, unlink, statfs }
    package let operation: Operation
    package let path: String
    package let code: Int32

    package init(_ operation: Operation, _ path: String, code: Int32) {
        self.operation = operation
        self.path = path
        self.code = code
    }

    package var description: String {
        "\(operation.rawValue) \(path): \(String(cString: strerror(code))) (\(code))"
    }
}

/// The production file system.
package struct PosixFileSystem: PackageFileSystem {
    package init() {}

    package func createDirectory(_ url: URL) throws {
        let path = url.path
        if Darwin.mkdir(path, 0o755) == 0 { return }
        if errno == EEXIST { return }
        throw FileSystemError(.mkdir, path, code: errno)
    }

    package func stage(_ data: Data, at temp: URL) throws {
        let path = temp.path
        let fd = Darwin.open(path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o644)
        guard fd >= 0 else { throw FileSystemError(.open, path, code: errno) }
        var closed = false
        defer { if !closed { _ = Darwin.close(fd) } }

        try data.withUnsafeBytes { (buffer: UnsafeRawBufferPointer) in
            var offset = 0
            while offset < buffer.count {
                let written = Darwin.write(fd, buffer.baseAddress! + offset, buffer.count - offset)
                if written < 0 {
                    if errno == EINTR { continue }
                    throw FileSystemError(.write, path, code: errno)
                }
                offset += written
            }
        }

        // F_BARRIERFSYNC: everything written to this descriptor reaches media
        // before anything issued after the barrier. That ordering, not a full
        // device flush, is what the commit protocol needs, and it is what
        // makes a published name never precede its bytes. A file system that
        // does not support the barrier gets the stronger F_FULLFSYNC.
        if fcntl(fd, F_BARRIERFSYNC) != 0 {
            if errno == ENOTSUP || errno == EINVAL {
                if fcntl(fd, F_FULLFSYNC) != 0, fsync(fd) != 0 {
                    throw FileSystemError(.barrier, path, code: errno)
                }
            } else {
                throw FileSystemError(.barrier, path, code: errno)
            }
        }

        closed = true
        if Darwin.close(fd) != 0 { throw FileSystemError(.close, path, code: errno) }
    }

    package func publish(_ temp: URL, to final: URL) throws {
        if Darwin.rename(temp.path, final.path) != 0 {
            throw FileSystemError(.rename, final.path, code: errno)
        }
    }

    package func syncDirectory(_ url: URL) throws {
        let path = url.path
        let fd = Darwin.open(path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard fd >= 0 else { throw FileSystemError(.open, path, code: errno) }
        defer { _ = Darwin.close(fd) }
        if fsync(fd) != 0 { throw FileSystemError(.fsync, path, code: errno) }
    }

    package func readMapped(_ url: URL) throws -> Data {
        let path = url.path
        let fd = Darwin.open(path, O_RDONLY | O_CLOEXEC)
        guard fd >= 0 else { throw FileSystemError(.read, path, code: errno) }
        defer { _ = Darwin.close(fd) }
        var info = Darwin.stat()
        guard fstat(fd, &info) == 0 else { throw FileSystemError(.stat, path, code: errno) }
        let size = Int(info.st_size)
        // mmap refuses a zero length.
        guard size > 0 else { return Data() }
        guard let bytes = mmap(nil, size, PROT_READ, MAP_PRIVATE, fd, 0), bytes != UnsafeMutableRawPointer(bitPattern: -1) else {
            throw FileSystemError(.read, path, code: errno)
        }
        return Data(bytesNoCopy: bytes, count: size, deallocator: .custom { bytes, size in _ = munmap(bytes, size) })
    }

    package func exists(_ url: URL) throws -> Bool {
        do {
            _ = try Self.fileInfo(of: url)
            return true
        } catch let error as FileSystemError where error.code == ENOENT {
            return false
        }
    }

    /// The file's status, or a throw if it does not exist.
    private static func fileInfo(of url: URL) throws -> timespec {
        var info = Darwin.stat()
        guard stat(url.path, &info) == 0 else { throw FileSystemError(.stat, url.path, code: errno) }
        return info.st_mtimespec
    }

    package func list(_ directory: URL) throws -> [String] {
        do {
            return try FileManager.default.contentsOfDirectory(atPath: directory.path)
                .filter { !$0.hasPrefix(".") }
        } catch let error as NSError {
            throw FileSystemError(.list, directory.path, code: Int32(truncatingIfNeeded: error.code))
        }
    }

    package func remove(_ url: URL) throws {
        if Darwin.unlink(url.path) == 0 { return }
        if errno == ENOENT { return }
        throw FileSystemError(.unlink, url.path, code: errno)
    }

}

/// Files that are in memory and nowhere else, for a store that is
/// (`SpaceStore.init()`). A file's bytes are the ones it was given, so one
/// mapped from an asset stays mapped.
final class MemoryFiles: PackageFileSystem {
    private let files = Mutex<[String: Data]>([:])

    /// A directory is there when a file is in it.
    func createDirectory(_ url: URL) throws {}
    func syncDirectory(_ url: URL) throws {}
    func stage(_ data: Data, at temp: URL) throws { files.withLock { $0[temp.path] = data } }

    func publish(_ temp: URL, to final: URL) throws {
        try files.withLock { files in
            guard let data = files.removeValue(forKey: temp.path) else { throw FileSystemError(.rename, final.path, code: ENOENT) }
            files[final.path] = data
        }
    }

    func readMapped(_ url: URL) throws -> Data {
        guard let data = files.withLock({ $0[url.path] }) else { throw FileSystemError(.read, url.path, code: ENOENT) }
        return data
    }

    func exists(_ url: URL) throws -> Bool { files.withLock { $0[url.path] != nil } || !names(in: url).isEmpty }
    func list(_ directory: URL) throws -> [String] { names(in: directory) }
    func remove(_ url: URL) throws { files.withLock { $0[url.path] = nil } }

    private func names(in directory: URL) -> [String] {
        let prefix = directory.path.hasSuffix("/") ? directory.path : directory.path + "/"
        return files.withLock { $0.keys.filter { $0.hasPrefix(prefix) } }.map { String($0.dropFirst(prefix.count)) }.filter { !$0.contains("/") }
    }
}

#if DEBUG
/// A file system that fails on cue. Debug only; the tests are its only user.
///
/// Counters are per operation kind, so "fail the third stage" and "discard
/// the second publish" mean what they say regardless of interleaving.
package final class FaultingFileSystem: PackageFileSystem {
    package enum Fault: Sendable, Equatable {
        /// The Nth `stage` throws before writing anything.
        case failStage(nth: Int)
        /// The Nth `publish` throws.
        case failPublish(nth: Int)
        /// The Nth `syncDirectory` throws.
        case failSync(nth: Int)
        /// Every `exists` throws `EIO`, a stat that failed other than by
        /// absence.
        case failStat
        /// Every `list` throws `EIO`.
        case failList
    }

    package struct Counts: Sendable, Equatable {
        package var stages = 0
        package var publishes = 0
        package var syncs = 0
    }

    private let base: any PackageFileSystem
    private let state: Mutex<(faults: [Fault], counts: Counts)>

    package init(base: any PackageFileSystem = PosixFileSystem(), faults: [Fault]) {
        self.base = base
        self.state = Mutex((faults: faults, counts: Counts()))
    }

    package var counts: Counts { state.withLock { $0.counts } }

    package struct InjectedFault: Error, Sendable, Equatable {
        package let fault: Fault
    }

    package func createDirectory(_ url: URL) throws { try base.createDirectory(url) }

    package func stage(_ data: Data, at temp: URL) throws {
        let (nth, faults) = state.withLock { s -> (Int, [Fault]) in
            s.counts.stages += 1
            return (s.counts.stages, s.faults)
        }
        if faults.contains(.failStage(nth: nth)) { throw InjectedFault(fault: .failStage(nth: nth)) }
        try base.stage(data, at: temp)
    }

    package func publish(_ temp: URL, to final: URL) throws {
        let (nth, faults) = state.withLock { s -> (Int, [Fault]) in
            s.counts.publishes += 1
            return (s.counts.publishes, s.faults)
        }
        if faults.contains(.failPublish(nth: nth)) { throw InjectedFault(fault: .failPublish(nth: nth)) }
        try base.publish(temp, to: final)
    }

    package func syncDirectory(_ url: URL) throws {
        let (nth, faults) = state.withLock { s -> (Int, [Fault]) in
            s.counts.syncs += 1
            return (s.counts.syncs, s.faults)
        }
        if faults.contains(.failSync(nth: nth)) { throw InjectedFault(fault: .failSync(nth: nth)) }
        try base.syncDirectory(url)
    }

    package func readMapped(_ url: URL) throws -> Data { try base.readMapped(url) }
    package func exists(_ url: URL) throws -> Bool {
        if state.withLock({ $0.faults.contains(.failStat) }) { throw FileSystemError(.stat, url.path, code: EIO) }
        return try base.exists(url)
    }
    package func list(_ directory: URL) throws -> [String] {
        if state.withLock({ $0.faults.contains(.failList) }) { throw FileSystemError(.list, directory.path, code: EIO) }
        return try base.list(directory)
    }
    package func remove(_ url: URL) throws { try base.remove(url) }
}
#endif
