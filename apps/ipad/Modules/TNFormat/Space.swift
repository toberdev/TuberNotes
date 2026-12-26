internal import TuberCore
import Foundation
import TNCore
import TNModel

/// The Swift face of the space: one SQLite database per library, holding
/// every patch and their merge (`Docs/Format.md`). The Rust core,
/// `crates/tubercore/src/log`, does the work; this file and `InkEngine.swift`
/// are the only ones that name its C interface.
///
/// Not `Sendable`: a space is used from one thread at a time, so its owner
/// holds it inside an actor.
package final class Space {
    private let handle: OpaquePointer

    /// The space at `url`, made if there is none; `nil` holds one in
    /// memory, for tests.
    package init(at url: URL?) throws(SpaceFault) {
        var fault = LogFaultNone
        let opened: OpaquePointer? = if let url {
            url.withUnsafeFileSystemRepresentation { tn_space_open($0, &fault) }
        } else {
            tn_space_open(nil, &fault)
        }
        guard let opened else { throw SpaceFault(fault) }
        handle = opened
    }

    deinit {
        tn_space_free(handle)
    }

    /// The parent of the library's top folders and entries, and the scope
    /// of the library's own patches.
    package var root: UUID {
        Self.read { tn_space_root(handle, $0) }
    }

    /// This device's writer.
    package var writer: UUID {
        Self.read { tn_space_writer(handle, $0) }
    }

    /// A new identity, from the system's random source.
    package static func mint() -> UUID {
        read { tn_mint($0) }
    }

    /// One save: what `build` gathers, as this writer's next patch in
    /// `scope`, in one transaction. Answers the patch's number, or `nil`
    /// when `build` gathered nothing. A change is always later than the one
    /// before it, whatever the clock says: the iPad's is set back now and
    /// then, and two saves can fall in one millisecond. A patch that is no
    /// change says the time of the last one (`at`).
    @discardableResult
    package func commit(scope: UUID, at given: Date? = nil, _ build: (inout SpaceSets) throws(SpaceFault) -> Void) throws(SpaceFault) -> UInt64? {
        var sets = SpaceSets(space: handle)
        defer { tn_sets_free(sets.handle) }
        try build(&sets)
        let last = given == nil ? try lastSave(in: scope) : nil
        let time = given ?? max(Date(), last?.time.addingTimeInterval(0.001) ?? .distantPast)
        let millis = UInt64(max(0, (time.timeIntervalSince1970 * 1000).rounded()))
        var fault = LogFaultNone
        let number = Self.with(scope) { tn_space_commit(handle, $0, sets.handle, millis, &fault) }
        guard fault == LogFaultNone else { throw SpaceFault(fault) }
        return number == 0 ? nil : number
    }

    /// The page's live ink, as the engine draws it.
    package func ink(of page: PageID) throws(SpaceFault) -> Ink {
        switch InkEngine.decode(try inkBytes(of: page)) {
        case .success(let ink): return ink
        case .failure: throw .ink
        }
    }

    /// The page's live ink as the engine encodes a page
    /// (`InkEngine.encode`), for a reader that decodes it off this thread.
    package func inkBytes(of page: PageID) throws(SpaceFault) -> Data { try inkBytes(under: page.raw) }

    /// The same for a board's tile.
    package func inkBytes(of tile: TileID) throws(SpaceFault) -> Data { try inkBytes(under: tile.raw) }

    /// The same for `root` and for each object under it that has any ink, in
    /// one read: a page, its sticky notes and the cells of its tables, or a
    /// table's cells alone. A stroke's transform is its place on what it is
    /// under. `root` is always there.
    package func inks(under root: UUID) throws(SpaceFault) -> [UUID: Data] {
        var fault = LogFaultNone
        let bytes = Self.with(root) { tn_space_inks(handle, $0, &fault) }
        guard fault == LogFaultNone else { throw SpaceFault(fault) }
        var reader = ByteReader(bytes: [UInt8](Self.take(bytes)))
        guard let count = reader.varint() else { throw .storage }
        var inks: [UUID: Data] = [:]
        for _ in 0..<count {
            guard let id = reader.id(), let ink = reader.run() else { throw .storage }
            inks[id] = Data(ink)
        }
        return inks
    }

    /// The same for any object ink is under.
    package func inkBytes(under parent: UUID) throws(SpaceFault) -> Data {
        var fault = LogFaultNone
        let bytes = Self.with(parent) { tn_space_ink(handle, $0, &fault) }
        guard fault == LogFaultNone else { throw SpaceFault(fault) }
        return Self.take(bytes)
    }

    /// `root` and everything under it, depth first, siblings by position
    /// then birth. Without `dead`, a dead object and all under it are left
    /// out.
    /// `depth` levels below `root` at most: 1 is its children.
    package func tree(_ root: UUID, includingDead dead: Bool = false, depth: UInt32 = 64) throws(SpaceFault) -> [SpaceNode] {
        var fault = LogFaultNone
        let bytes = Self.with(root) { tn_space_tree(handle, $0, dead, depth, &fault) }
        guard fault == LogFaultNone else { throw SpaceFault(fault) }
        guard let nodes = SpaceNode.decode(Self.take(bytes)) else { throw .storage }
        return nodes
    }

    /// Every living object of `kind` that has a place under a living child of
    /// `root`, a page's together and in order: all of a notebook's layers, at
    /// the cost of its layers and not of its ink.
    package func placedBelow(_ root: UUID, _ kind: String) throws(SpaceFault) -> [SpaceNode] {
        var fault = LogFaultNone
        let bytes = Self.with(root) { id in kind.withCString { tn_space_placed_below(handle, id, $0, &fault) } }
        guard fault == LogFaultNone else { throw SpaceFault(fault) }
        guard let nodes = SpaceNode.decode(Self.take(bytes)) else { throw .storage }
        return nodes
    }

    /// Those of `strokes` that are there and were not erased, each under what
    /// it is on, a page, a tile or a sticky note, with its place on that.
    package func living(_ strokes: [StrokeID]) throws(SpaceFault) -> [StrokeID: (under: UUID, transform: StrokeTransform)] {
        guard !strokes.isEmpty else { return [:] }
        let ids = strokes.reduce(into: [UInt8]()) { ids, id in withUnsafeBytes(of: id.raw.uuid) { ids += $0 } }
        var fault = LogFaultNone
        let bytes = "transform".withCString { tn_space_living(handle, ids, strokes.count, $0, &fault) }
        guard fault == LogFaultNone else { throw SpaceFault(fault) }
        guard let nodes = SpaceNode.decode(Self.take(bytes)) else { throw .storage }
        var found: [StrokeID: (under: UUID, transform: StrokeTransform)] = [:]
        for node in nodes {
            guard let under = node.parent, let transform = node.fields["transform"].map(Self.transform) ?? .identity else { continue }
            found[StrokeID(node.id)] = (under, transform)
        }
        return found
    }

    /// `encode_transform` (src/record.rs): six whole numbers, each signed.
    private static func transform(_ bytes: Data) -> StrokeTransform? {
        var reader = ByteReader(bytes: [UInt8](bytes)), numbers: [Int32] = []
        while numbers.count < 6 {
            guard let raw = reader.varint(), let number = Int32(exactly: Int64(bitPattern: raw >> 1) ^ -Int64(bitPattern: raw & 1)) else { return nil }
            numbers.append(number)
        }
        return StrokeTransform(a: numbers[0], b: numbers[1], c: numbers[2], d: numbers[3], tx: numbers[4], ty: numbers[5])
    }

    /// One field's value, or `nil` if it is absent or was never set.
    package func field(_ name: String, of object: UUID) throws(SpaceFault) -> Data? {
        var found = false
        var fault = LogFaultNone
        let bytes = Self.with(object) { id in name.withCString { tn_space_field(handle, id, $0, &found, &fault) } }
        guard fault == LogFaultNone else { throw SpaceFault(fault) }
        return found ? Self.take(bytes) : nil
    }

    /// When the last patch in `scope` was written, or `nil` if none was.
    package func modified(scope: UUID) throws(SpaceFault) -> Date? { try lastSave(in: scope)?.time }

    /// The last save in `scope`, or `nil` if there was none.
    package func lastSave(in scope: UUID) throws(SpaceFault) -> LastSave? {
        var fault = LogFaultNone
        var mark: UInt64 = 0
        let millis = Self.with(scope) { tn_space_last_save(handle, $0, &mark, &fault) }
        guard fault == LogFaultNone else { throw SpaceFault(fault) }
        return millis == 0 ? nil : LastSave(time: Date(timeIntervalSince1970: Double(millis) / 1000), mark: mark)
    }

    /// Every patch in each of `scopes` and all they won, gone from this space
    /// at once: notebooks deleted for good. One costs as long as several, since
    /// each time all the space holds is looked through.
    package func drop(scopes: [UUID]) throws(SpaceFault) {
        guard !scopes.isEmpty else { return }
        let ids = scopes.reduce(into: [UInt8]()) { ids, id in withUnsafeBytes(of: id.uuid) { ids += $0 } }
        let fault = tn_space_drop(handle, ids, scopes.count)
        guard fault == LogFaultNone else { throw SpaceFault(fault) }
    }

    /// One of this device's own values, never in a patch.
    package func local(_ key: String) throws(SpaceFault) -> Data? {
        var found = false
        var fault = LogFaultNone
        let bytes = key.withCString { tn_space_local(handle, $0, &found, &fault) }
        guard fault == LogFaultNone else { throw SpaceFault(fault) }
        return found ? Self.take(bytes) : nil
    }

    package func setLocal(_ key: String, _ value: Data) throws(SpaceFault) {
        let fault = key.withCString { name in
            value.withUnsafeBytes { tn_space_set_local(handle, name, $0.bindMemory(to: UInt8.self).baseAddress, $0.count) }
        }
        guard fault == LogFaultNone else { throw SpaceFault(fault) }
    }

    /// An asset's bytes, written once.
    package func putBlob(_ id: UUID, _ bytes: Data) throws(SpaceFault) {
        let fault = Self.with(id) { id in
            bytes.withUnsafeBytes { tn_space_put_blob(handle, id, $0.bindMemory(to: UInt8.self).baseAddress, $0.count) }
        }
        guard fault == LogFaultNone else { throw SpaceFault(fault) }
    }

    package func blob(_ id: UUID) throws(SpaceFault) -> Data? {
        var found = false
        var fault = LogFaultNone
        let bytes = Self.with(id) { tn_space_blob(handle, $0, &found, &fault) }
        guard fault == LogFaultNone else { throw SpaceFault(fault) }
        return found ? Self.take(bytes) : nil
    }

    /// This writer's patches `first ..< first + count` in `scope`, as a
    /// pack: hashed and signed once.
    package func seal(scope: UUID, first: UInt64, count: UInt64) throws(SpaceFault) -> Data {
        var fault = LogFaultNone
        let bytes = Self.with(scope) { tn_space_seal(handle, $0, first, count, &fault) }
        guard fault == LogFaultNone else { throw SpaceFault(fault) }
        return Self.take(bytes)
    }

    /// A pack from another writer, all of it or none. Answers how many of
    /// its patches were new.
    @discardableResult
    package func ingest(_ pack: Data) throws(SpaceFault) -> Int {
        var fault = LogFaultNone
        let new = pack.withUnsafeBytes { tn_space_ingest(handle, $0.bindMemory(to: UInt8.self).baseAddress, $0.count, &fault) }
        guard fault == LogFaultNone else { throw SpaceFault(fault) }
        return new
    }

    /// Several packs, every patch in all of them or none.
    @discardableResult
    package func ingest(all packs: [Data]) throws(SpaceFault) -> Int {
        let bytes = packs.reduce(into: Data()) { $0.append($1) }
        let lengths = packs.map(\.count)
        var fault = LogFaultNone
        let new = bytes.withUnsafeBytes { bytes in
            lengths.withUnsafeBufferPointer {
                tn_space_ingest_all(handle, bytes.bindMemory(to: UInt8.self).baseAddress, $0.baseAddress, $0.count, &fault)
            }
        }
        guard fault == LogFaultNone else { throw SpaceFault(fault) }
        return new
    }

    /// The packs held of `scope`, this device's and others'.
    package func packs(scope: UUID) throws(SpaceFault) -> [PackID] {
        var fault = LogFaultNone
        let bytes = [UInt8](Self.take(Self.with(scope) { tn_space_packs(handle, $0, &fault) }))
        guard fault == LogFaultNone else { throw SpaceFault(fault) }
        func number(_ at: Int) -> UInt64 { bytes[at..<at + 8].reversed().reduce(0) { $0 << 8 | UInt64($1) } }
        return stride(from: 0, to: bytes.count, by: 32).map {
            PackID(writer: UUID(bytes: bytes[$0..<$0 + 16]), first: number($0 + 16), count: number($0 + 24))
        }
    }

    /// A pack held, as the bytes it travels as.
    package func relay(scope: UUID, writer: UUID, first: UInt64) throws(SpaceFault) -> Data {
        var fault = LogFaultNone
        let bytes = Self.with(scope) { scope in Self.with(writer) { tn_space_relay(handle, scope, $0, first, &fault) } }
        guard fault == LogFaultNone else { throw SpaceFault(fault) }
        return Self.take(bytes)
    }

    package func sealPending(scope: UUID, limit: Int) throws(SpaceFault) {
        try Self.require(Self.with(scope) { tn_space_seal_pending(handle, $0, limit) })
    }

    package func repack(scope: UUID, least: Int, limit: Int) throws(SpaceFault) {
        try Self.require(Self.with(scope) { tn_space_repack(handle, $0, least, limit) })
    }

    /// Gives this device a writer of its own, when another holds a copy of
    /// this file.
    package func renewWriter() throws(SpaceFault) { try Self.require(tn_space_renew_writer(handle)) }

    package func join(root: UUID, at time: Date) throws(SpaceFault) {
        let millis = UInt64(max(0, (time.timeIntervalSince1970 * 1000).rounded()))
        try Self.require(Self.with(root) { tn_space_join(handle, $0, millis) })
    }

    /// The version of the space this build writes, and the newest it reads.
    package static var schema: Int { Int(tn_space_schema()) }

    /// The library's live objects that nothing in its tree leads to.
    package func strays() throws(SpaceFault) -> [UUID] {
        var fault = LogFaultNone
        let bytes = [UInt8](Self.take(tn_space_strays(handle, &fault)))
        guard fault == LogFaultNone else { throw SpaceFault(fault) }
        return stride(from: 0, to: bytes.count, by: 16).map { UUID(bytes: bytes[$0..<$0 + 16]) }
    }

    private static func require(_ fault: LogFault) throws(SpaceFault) {
        guard fault == LogFaultNone else { throw SpaceFault(fault) }
    }

    /// For each writer with patches in `scope`, its last patch number.
    package func version(scope: UUID) throws(SpaceFault) -> [UUID: UInt64] {
        var fault = LogFaultNone
        let bytes = Self.take(Self.with(scope) { tn_space_version(handle, $0, &fault) })
        guard fault == LogFaultNone else { throw SpaceFault(fault) }
        var version: [UUID: UInt64] = [:]
        var at = bytes.startIndex
        while at + 24 <= bytes.endIndex {
            let writer = UUID(bytes: bytes[at..<at + 16])
            let number = bytes[at + 16..<at + 24].reversed().reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
            version[writer] = number
            at += 24
        }
        return version
    }

    // MARK: Bytes across the boundary

    fileprivate static func with<T>(_ id: UUID, _ body: (UnsafePointer<UInt8>) -> T) -> T {
        withUnsafeBytes(of: id.uuid) { body($0.bindMemory(to: UInt8.self).baseAddress!) }
    }

    private static func read(_ body: (UnsafeMutablePointer<UInt8>) -> Void) -> UUID {
        var bytes = [UInt8](repeating: 0, count: 16)
        bytes.withUnsafeMutableBufferPointer { body($0.baseAddress!) }
        return UUID(bytes: bytes)
    }

    private static func take(_ bytes: TNBytes) -> Data {
        defer { tn_bytes_free(bytes) }
        guard let start = bytes.bytes else { return Data() }
        return Data(bytes: start, count: bytes.count)
    }
}

/// The last save in a scope. `mark` is another one whenever the scope is not
/// as it was, and of two the later save's is the greater: what is kept of a
/// notebook, as its cover and its words are, is kept under it. The time alone
/// does not say, since a patch comes in from another device with the time it
/// was written there. A card's review is no change (`CardStore`), and leaves
/// both.
package struct LastSave: Sendable, Equatable {
    package let time: Date
    package let mark: UInt64
}

/// The sets one commit gathers.
package struct SpaceSets: ~Copyable {
    fileprivate let handle: OpaquePointer
    private let space: OpaquePointer

    fileprivate init(space: OpaquePointer) {
        self.space = space
        handle = tn_sets_new()
    }

    /// `object`'s field `name` takes `value`, or none.
    package mutating func set(_ object: UUID, _ name: String, _ value: Data?) {
        Space.with(object) { id in
            name.withCString { field in
                if let value {
                    value.withUnsafeBytes { tn_sets_add(handle, id, field, $0.bindMemory(to: UInt8.self).baseAddress, $0.count, true) }
                } else {
                    tn_sets_add(handle, id, field, nil, 0, false)
                }
            }
        }
    }

    package mutating func kind(_ object: UUID, _ kind: String) {
        set(object, "kind", Data(kind.utf8))
    }

    /// Under `parent`, at `position`: empty lists by birth.
    package mutating func place(_ object: UUID, under parent: UUID, at position: Data = Data()) {
        var value = Data(UUIDBytes.of(parent))
        value.append(position)
        set(object, "place", value)
    }

    package mutating func alive(_ object: UUID, _ alive: Bool) {
        set(object, "alive", Data([alive ? 1 : 0]))
    }

    /// The sets that make `page`'s ink `ink`, from what the space holds:
    /// only what changed.
    package mutating func putInk(_ ink: Ink, on page: PageID) throws(SpaceFault) {
        try putInk(bytes: InkEngine.encode(ink), on: page)
    }

    /// `putInk`, from the page as the engine encodes it (`InkEngine.encode`).
    package mutating func putInk(bytes: Data, on page: PageID) throws(SpaceFault) {
        let fault = Space.with(page.raw) { id in
            bytes.withUnsafeBytes { tn_sets_put_ink(handle, space, id, $0.bindMemory(to: UInt8.self).baseAddress, $0.count) }
        }
        guard fault == LogFaultNone else { throw SpaceFault(fault) }
    }

    /// The sets that make the ink under each object what is given for it, each
    /// once, in one diff over all of them: a page and its sticky notes, or a
    /// board's tiles and its notes. A stroke that moved from one to another is
    /// not killed by the one it left. Answers the ones nothing was set for and
    /// why, `.moved` for one whose stroke went to or came from another refused.
    /// `root`, a page, is what all of them are under or are, read in one go.
    package mutating func putInk(_ places: [(under: UUID, ink: Data)], within root: UUID? = nil) throws(SpaceFault) -> [UUID: SpaceFault] {
        TNPrecondition.require(Set(places.map { $0.under }).count == places.count, "ink given twice for one object in one save")
        let ids = places.flatMap { UUIDBytes.of($0.under) }
        let ink = places.reduce(into: Data()) { $0.append($1.ink) }
        var refusals = [LogFault](repeating: LogFaultNone, count: places.count)
        func put(_ root: UnsafePointer<UInt8>?) -> LogFault {
            ink.withUnsafeBytes { ink in
                tn_sets_put_board_ink(handle, space, root, ids, ink.bindMemory(to: UInt8.self).baseAddress, places.map { $0.ink.count }, places.count, &refusals)
            }
        }
        let fault = root.map { Space.with($0, put) } ?? put(nil)
        guard fault == LogFaultNone else { throw SpaceFault(fault) }
        return Dictionary(uniqueKeysWithValues: zip(places, refusals).compactMap { $1 == LogFaultNone ? nil : ($0.under, SpaceFault($1)) })
    }

    /// The `place` sets that list `parent`'s children as `order`, new ones
    /// included: as few as the order allows.
    package mutating func reorder(_ order: [UUID], under parent: UUID) throws(SpaceFault) {
        let ids = order.flatMap(UUIDBytes.of)
        let fault = Space.with(parent) { parent in
            ids.withUnsafeBufferPointer { tn_sets_reorder(handle, space, parent, $0.baseAddress, order.count) }
        }
        guard fault == LogFaultNone else { throw SpaceFault(fault) }
    }
}

/// An object as the merge leaves it, with its own fields.
package struct SpaceNode: Sendable, Equatable {
    package let id: UUID
    package let scope: UUID
    package let parent: UUID?
    package let depth: Int
    package let alive: Bool
    package let kind: String
    package let position: Data
    package let fields: [String: Data]

    /// `tn_space_tree`'s bytes (src/log/ffi.rs), or `nil` if they are not.
    fileprivate static func decode(_ bytes: Data) -> [SpaceNode]? {
        var reader = ByteReader(bytes: [UInt8](bytes))
        guard let count = reader.varint() else { return nil }
        var nodes: [SpaceNode] = []
        for _ in 0..<count {
            guard let id = reader.id(), let scope = reader.id(), let hasParent = reader.byte() else { return nil }
            let parent = hasParent == 1 ? reader.id() : nil
            guard hasParent == 0 || parent != nil,
                  let depth = reader.varint(), let alive = reader.byte(),
                  let kind = reader.run().flatMap({ String(bytes: $0, encoding: .utf8) }),
                  let position = reader.run(), let fieldCount = reader.varint() else { return nil }
            var fields: [String: Data] = [:]
            for _ in 0..<fieldCount {
                guard let name = reader.run().flatMap({ String(bytes: $0, encoding: .utf8) }), let value = reader.run() else { return nil }
                fields[name] = Data(value)
            }
            nodes.append(SpaceNode(id: id, scope: scope, parent: parent, depth: Int(depth), alive: alive == 1, kind: kind, position: Data(position), fields: fields))
        }
        return reader.atEnd ? nodes : nil
    }
}

private struct ByteReader {
    let bytes: [UInt8]
    var at = 0

    var atEnd: Bool { at == bytes.count }

    mutating func byte() -> UInt8? {
        guard at < bytes.count else { return nil }
        defer { at += 1 }
        return bytes[at]
    }

    mutating func varint() -> UInt64? {
        var value: UInt64 = 0
        for shift in stride(from: 0, to: 64, by: 7) {
            guard let byte = byte() else { return nil }
            value |= UInt64(byte & 0x7F) << UInt64(shift)
            if byte < 0x80 { return value }
        }
        return nil
    }

    mutating func run() -> ArraySlice<UInt8>? {
        guard let count = varint(), count <= UInt64(bytes.count - at) else { return nil }
        defer { at += Int(count) }
        return bytes[at..<at + Int(count)]
    }

    mutating func id() -> UUID? {
        guard bytes.count - at >= 16 else { return nil }
        defer { at += 16 }
        return UUID(bytes: bytes[at..<at + 16])
    }
}

private enum UUIDBytes {
    static func of(_ id: UUID) -> [UInt8] {
        withUnsafeBytes(of: id.uuid) { Array($0) }
    }
}

extension UUID {
    /// Its sixteen bytes, as a field that names an object holds them.
    package var sixteen: Data { Data(UUIDBytes.of(self)) }

    /// Nil for bytes that are not sixteen.
    package init?(sixteen bytes: Data) {
        guard bytes.count == 16 else { return nil }
        self.init(bytes: bytes)
    }
}

private extension UUID {
    init<C: Collection>(bytes: C) where C.Element == UInt8 {
        let b = Array(bytes)
        precondition(b.count == 16, "an identity is sixteen bytes")
        self.init(uuid: (b[0], b[1], b[2], b[3], b[4], b[5], b[6], b[7], b[8], b[9], b[10], b[11], b[12], b[13], b[14], b[15]))
    }
}

/// Why the space refused: `LogFault`, src/log/codec.rs.
package enum SpaceFault: String, Error, Sendable, Equatable {
    case truncated, varint, version, table, field, trailing, magic, hash, signature
    case writer, scope, numbering, encrypted, ink, storage, changed, missing, moved

    fileprivate init(_ fault: LogFault) {
        self = switch fault {
        case LogFaultTruncated: .truncated
        case LogFaultVarint: .varint
        case LogFaultVersion: .version
        case LogFaultTable: .table
        case LogFaultField: .field
        case LogFaultTrailing: .trailing
        case LogFaultMagic: .magic
        case LogFaultHash: .hash
        case LogFaultSignature: .signature
        case LogFaultWriter: .writer
        case LogFaultScope: .scope
        case LogFaultNumbering: .numbering
        case LogFaultEncrypted: .encrypted
        case LogFaultInk: .ink
        case LogFaultChanged: .changed
        case LogFaultMissing: .missing
        case LogFaultMoved: .moved
        default: .storage
        }
    }
}
