import Foundation
import Synchronization
@testable import TNEditor
@testable import TNFormat
@testable import TNLibrary
@testable import TNModel
@testable import TNSync

/// A cloud folder in memory, as awkward as a real one is allowed to be: a
/// list may be old, a write may be cut off, a read may fail, and a file may
/// come back as another. Shared by every iPad in a test.
final class FakeCloud: CloudStorage {
    struct State {
        var files: [String: (data: Data, tag: Int)] = [:]
        var clock = 0
        /// How many more writes go through before the network drops.
        var writesLeft: Int?
        var readsLeft: Int?
        var writes: [String] = []
        var reads: [String] = []
        /// Reads of these answer as if the file were not there yet.
        var hidden: Set<String> = []
    }

    let state = Mutex(State())

    func list(_ folder: String) async throws -> [CloudFile] {
        state.withLock { state in
            state.files.compactMap { path, file in
                let prefix = folder + "/"
                guard path.hasPrefix(prefix), !path.dropFirst(prefix.count).contains("/") else { return nil }
                return CloudFile(name: String(path.dropFirst(prefix.count)), tag: "\(file.tag)")
            }.shuffled()
        }
    }

    func read(_ path: String) async throws -> Data {
        try state.withLock { state in
            if let left = state.readsLeft {
                guard left > 0 else { throw CloudFault.offline }
                state.readsLeft = left - 1
            }
            state.reads.append(path)
            guard let file = state.files[path], !state.hidden.contains(path) else { throw CloudFault.missing(path) }
            return file.data
        }
    }

    func write(_ data: Data, to path: String) async throws {
        try state.withLock { state in
            if let left = state.writesLeft {
                guard left > 0 else { throw CloudFault.offline }
                state.writesLeft = left - 1
            }
            state.clock += 1
            state.files[path] = (data, state.clock)
            state.writes.append(path)
        }
    }

    func delete(_ path: String) async throws { state.withLock { $0.files[path] = nil } }

    var paths: [String] { state.withLock { $0.files.keys.sorted() } }
    func bytes(_ path: String) -> Data? { state.withLock { $0.files[path]?.data } }
    func put(_ data: Data?, at path: String) {
        state.withLock { state in
            state.clock += 1
            state.files[path] = data.map { ($0, state.clock) }
        }
    }
    func cut(after writes: Int?) { state.withLock { $0.writesLeft = writes } }
    func forgetTraffic() { state.withLock { $0.writes = []; $0.reads = [] } }
    var writes: [String] { state.withLock { $0.writes } }
    var reads: [String] { state.withLock { $0.reads } }
}

final class FakeSecrets: CloudSecrets {
    private let held = Mutex<[String: Data]>([:])
    let isLocked = Mutex(false)
    func secret(named name: String) -> Data? { held.withLock { $0[name] } }
    func save(_ secret: Data, named name: String) throws {
        if isLocked.withLock({ $0 }) { throw CloudFault.keychain }
        held.withLock { $0[name] = secret }
    }
    func remove(named name: String) { held.withLock { $0[name] = nil } }
    /// Becomes the same keychain as `other`, as it stands.
    func take(from other: FakeSecrets) {
        let theirs = other.held.withLock { $0 }
        held.withLock { $0 = theirs }
    }
}

final class FakeSettings: CloudSettings {
    let values = Mutex<[String: Data]>([:])
    let mine = Mutex<[String: Data]>([:])
    /// Keys whose incoming value this build cannot read.
    let unreadable = Mutex<Set<String>>([])
    func shared(as last: [String: Data]) async -> [String: Data] { values.withLock { $0 } }
    func own(as last: [String: Data]) async -> [String: Data] { mine.withLock { $0 } }
    func take(_ incoming: [String: Data]) async -> Set<String> {
        let refused = unreadable.withLock { $0 }
        let taken = incoming.filter { !refused.contains($0.key) }
        values.withLock { $0.merge(taken) { $1 } }
        return Set(taken.keys)
    }
    subscript(_ key: String) -> String? {
        get { values.withLock { $0[key] }.map { String(decoding: $0, as: UTF8.self) } }
        set { values.withLock { $0[key] = newValue.map { Data($0.utf8) } } }
    }
}

final class FakeGate: DocumentGate {
    let open = Mutex<Set<NotebookID>>([])
    func whileClosed<T: Sendable>(_ document: NotebookID, _ work: @Sendable () async throws -> T) async throws -> T? {
        if open.withLock({ $0.contains(document) }) { return nil }
        return try await work()
    }
}

/// One iPad: a library on disk, its keychain and its settings.
final class FakeiPad: Sendable {
    let scratch: Scratch
    let library: LibraryStore
    let secrets: FakeSecrets
    let settings = FakeSettings()
    let gate = FakeGate()
    let engine: CloudEngine

    convenience init(_ name: String, _ cloud: FakeCloud, copying other: FakeiPad? = nil, now: @escaping @Sendable () -> Date = { Date() }) async throws {
        try await self.init(name, copying: other?.library.base, now: now) { _, _ in cloud }
    }

    /// `other` is the folder of a library to start from a copy of, and
    /// `storage` what it syncs with.
    init(
        _ name: String, copying other: URL?, now: @escaping @Sendable () -> Date = { Date() },
        storage: (LibraryStore, FakeSecrets) throws -> any CloudStorage
    ) async throws {
        scratch = try Scratch(name)
        let base = scratch.root.appendingPathComponent("Library")
        if let other {
            // What a restored iPad gets: the files, and not the keychain.
            try FileManager.default.copyItem(at: other, to: base)
        }
        library = try LibraryStore(base: base)
        secrets = FakeSecrets()
        if other == nil { await DeviceMark.make(in: library.space, secrets) }
        engine = CloudEngine(
            library: library, storage: try storage(library, secrets), secrets: secrets, gate: gate, settings: settings,
            service: "test", deviceName: name, now: now
        )
    }

    var names: [String] { get async throws { try await library.listTree(under: "").map(\.relativePath).sorted() } }

    @discardableResult
    func sync() async throws -> CloudReport { try await engine.run(syncs: true) }
    @discardableResult
    func backUp() async throws -> CloudReport { try await engine.run(syncs: false) }

    private static let pen = InkKind.ball.pen(InkPreset(.ball, color: .black, width: .medium))

    /// A stroke added to the notebook's first page, as a save writes it.
    @discardableResult
    func draw(in path: String) async throws -> StrokeID {
        let store = try await library.notebookStore(at: path)
        let index = try await store.load().index
        let page = index.pageIDs[0]
        let bytes = try await store.loadPage(page)
        var strokes: [InkStroke] = []
        if let held = bytes.inkArchive, case .success(let ink) = InkEngine.decode(held) { strokes = ink.strokes }
        let stroke = InkStroke.drawn(Self.pen, through: [CGPoint(x: 10, y: 10), CGPoint(x: 80, y: 40)])
        strokes.append(stroke)
        let write = PageWrite(
            file: PageFile(pageID: page, hasInk: true, layers: bytes.file.layers),
            ink: .archive(InkEngine.encode(Ink(strokes: strokes))), layerFiles: []
        )
        _ = try await store.save(SaveBatch(index: index, indexChanged: false, pages: [write]))
        return stroke.id
    }

    /// A stroke added to the whiteboard's first board, at `x`.
    @discardableResult
    func drawOnBoard(in path: String, at x: CGFloat) async throws -> StrokeID {
        let package = try await library.package(at: path)
        let index = try await package.load().index
        let bytes = try await package.loadPage(index.pageIDs[0])
        let stroke = InkStroke.drawn(Self.pen, through: [CGPoint(x: x, y: 10), CGPoint(x: x + 60, y: 40)])
        let write = PageWrite(
            file: PageFile(pageID: index.pageIDs[0], hasInk: true, layers: bytes.file.layers),
            ink: .strokes(Ink(strokes: (bytes.ink?.strokes ?? []) + [stroke])), layerFiles: []
        )
        _ = try await package.save(SaveBatch(index: index, indexChanged: false, pages: [write]))
        return stroke.id
    }

    func boardStrokes(in path: String) async throws -> Set<StrokeID> {
        let package = try await library.package(at: path)
        let board = try await package.load().index.pageIDs[0]
        return Set(try await package.loadPage(board).ink?.strokes.map(\.id) ?? [])
    }

    func strokes(in path: String) async throws -> Set<StrokeID> {
        let store = try await library.notebookStore(at: path)
        let page = try await store.load().index.pageIDs[0]
        guard let bytes = try await store.loadPage(page).inkArchive, case .success(let ink) = InkEngine.decode(bytes) else { return [] }
        return Set(ink.strokes.map(\.id))
    }
}
