import Compression
import Foundation
import TNCore

/// Files as one zip, built in memory: what several exported pictures go out
/// as when a person asks for one file, and what a `.spud` is. Each is stored
/// as it is, because a PNG is compressed already, and so is an asset.
package enum ZipArchive {
    /// `files`, in order, each under its name; nil when they are more than
    /// the format's four gigabytes, which only its 64-bit extension passes.
    ///
    /// The layout is PKWARE's APPNOTE, 4.3: a header and the bytes for each
    /// file, then the directory of them, then where the directory is. Names
    /// are UTF-8 and say so (general purpose bit 11), so an accented name
    /// opens as it was typed.
    package static func stored(_ files: [(name: String, data: Data)], modified: Date = Date()) -> Data? {
        let entries = files.map { Packed(name: $0.name, method: 0, checksum: checksum($0.data), bytes: $0.data, size: $0.data.count) }
        guard let pieces = pieces(entries, modified: modified) else { return nil }
        var archive = Data(capacity: pieces.reduce(0) { $0 + $1.count })
        for piece in pieces { archive.append(piece) }
        return archive
    }

    /// A file as it lies in a zip.
    struct Packed {
        let name: String
        let method: UInt16
        let checksum: UInt32
        let bytes: Data
        /// How long it is unpacked.
        let size: Int
    }

    /// The same zip in pieces to be put one after another, in which each
    /// entry's bytes are its own and not a copy.
    static func pieces(_ entries: [Packed], modified: Date) -> [Data]? {
        let (time, day) = dosTime(modified)
        guard entries.count < UInt16.max else { return nil }
        var pieces: [Data] = [], directory = Data(), length = 0
        for entry in entries {
            let name = Data(entry.name.utf8)
            guard let offset = UInt32(exactly: length), let packed = UInt32(exactly: entry.bytes.count), let size = UInt32(exactly: entry.size) else { return nil }
            let facts = facts(name: name, method: entry.method, time, day, checksum: entry.checksum, packed: packed, size: size)

            var header = Data()
            header.append(0x0403_4B50 as UInt32)
            header.append(facts)
            header.append(name)
            pieces += [header, entry.bytes]
            length += header.count + entry.bytes.count

            directory.append(0x0201_4B50 as UInt32)
            directory.append(20 as UInt16)
            directory.append(facts)
            // No comment, the first disk, no attributes.
            directory.append(Data(count: 10))
            directory.append(offset)
            directory.append(name)
        }
        guard let start = UInt32(exactly: length), let directoryLength = UInt32(exactly: directory.count) else { return nil }
        directory.append(0x0605_4B50 as UInt32)
        directory.append(Data(count: 4))
        directory.append(UInt16(entries.count))
        directory.append(UInt16(entries.count))
        directory.append(directoryLength)
        directory.append(start)
        directory.append(UInt16(0))
        return pieces + [directory]
    }

    /// What a file's header and the directory both say of it: the version that
    /// opens it, that its name is UTF-8, whether it is stored (0) or deflated
    /// (8), when, the checksum, both sizes, and how long its name is and what
    /// comes after that.
    fileprivate static func facts(
        name: Data, method: UInt16, _ time: UInt16, _ day: UInt16, checksum: UInt32, packed: UInt32, size: UInt32, extra: Int = 0
    ) -> Data {
        var facts = Data()
        for field in [20, 1 << 11, method, time, day] as [UInt16] { facts.append(field) }
        for field in [checksum, packed, size] { facts.append(field) }
        facts.append(UInt16(name.count))
        facts.append(UInt16(extra))
        return facts
    }

    /// MS-DOS's clock, in two-second steps from 1980, in local time. An iPad
    /// whose own clock is set before that says 1980.
    fileprivate static func dosTime(_ date: Date) -> (time: UInt16, day: UInt16) {
        let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        let year = min(max(parts.year! - 1980, 0), 127)
        return (
            UInt16(parts.hour! << 11 | parts.minute! << 5 | parts.second! / 2),
            UInt16(year << 9 | parts.month! << 5 | parts.day!)
        )
    }

    /// CRC-32, the one zip uses: of `data`, or of what came before it, whose
    /// own is `before`, and it.
    static func checksum(_ data: Data, after before: UInt32 = 0) -> UInt32 {
        ~data.withUnsafeBytes { bytes in
            table.withUnsafeBufferPointer { table in
                bytes.reduce(~before) { crc, byte in table[Int(UInt8(truncatingIfNeeded: crc) ^ byte)] ^ (crc >> 8) }
            }
        }
    }

    private static let table: [UInt32] = (0..<256).map { byte in
        (0..<8).reduce(UInt32(byte)) { crc, _ in crc & 1 == 1 ? 0xEDB8_8320 ^ (crc >> 1) : crc >> 1 }
    }
}

/// Where a zip is written as it is made: a file, or some memory. The file is
/// the caller's to open (*File I/O happens in*), as a `ByteSource`'s is.
package struct ByteSink: Sendable {
    package let append: @Sendable (Data) throws -> Void
    /// Puts bytes over the ones already at `offset`.
    fileprivate let overwrite: @Sendable (_ offset: Int, Data) throws -> Void
    /// Takes away everything from `length` on.
    fileprivate let truncate: @Sendable (_ length: Int) throws -> Void

    package init(
        append: @escaping @Sendable (Data) throws -> Void, overwrite: @escaping @Sendable (_ offset: Int, Data) throws -> Void,
        truncate: @escaping @Sendable (_ length: Int) throws -> Void
    ) {
        self.append = append
        self.overwrite = overwrite
        self.truncate = truncate
    }
}

/// A zip written an entry at a time, so one as big as everything a person has
/// written is never in memory. An entry can itself be a zip, written the same
/// way, and one that comes to nothing halfway is taken out again.
///
/// Laid out as `ZipArchive.stored` lays one out, with zip's 64-bit fields
/// (APPNOTE 4.3.14 to 4.5.3) where the whole is past 4 GB. No one entry may
/// be: how long it is goes in front of it, before that is known.
package final class ZipWriter {
    package enum Fault: Error { case entryTooBig }

    private struct Entry {
        let name: Data
        let method: UInt16
        var checksum: UInt32 = 0
        var packed = 0
        var size = 0
        let offset: Int
    }

    private let append: (Data) throws -> Void
    private let sink: ByteSink?
    private let time: UInt16, day: UInt16
    private var entries: [Entry] = []
    /// The entry being written a part at a time.
    private var open: Entry?
    /// How long the zip is so far.
    private(set) var count = 0

    init(_ sink: ByteSink, modified: Date = Date()) {
        self.sink = sink
        append = sink.append
        (time, day) = ZipArchive.dosTime(modified)
    }

    /// A zip that is the entry `outer` has open.
    init(in outer: ZipWriter) {
        sink = nil
        append = outer.write
        (time, day) = (outer.time, outer.day)
    }

    /// `data` under `name`, deflated when `isDeflated` and it comes out
    /// smaller.
    func add(_ data: Data, named name: String, isDeflated: Bool = false) throws {
        guard data.count < UInt32.max else { throw Fault.entryTooBig }
        let deflated = isDeflated ? Packing.pack(data, COMPRESSION_ZLIB, atMost: data.count) : nil
        var entry = Entry(name: Data(name.utf8), method: deflated == nil ? 0 : 8, offset: count)
        entry.checksum = ZipArchive.checksum(data)
        entry.size = data.count
        entry.packed = (deflated ?? data).count
        try put(header(entry))
        try put(deflated ?? data)
        entries.append(entry)
    }

    /// Begins an entry whose bytes `write` brings.
    func begin(_ name: String) throws {
        TNPrecondition.require(open == nil && sink != nil, "an entry of a zip begun in another")
        let entry = Entry(name: Data(name.utf8), method: 0, offset: count)
        try put(header(entry))
        open = entry
    }

    private func write(_ data: Data) throws {
        TNPrecondition.require(open != nil, "bytes for no entry of a zip")
        guard open!.size + data.count < UInt32.max else { throw Fault.entryTooBig }
        try put(data)
        open!.checksum = ZipArchive.checksum(data, after: open!.checksum)
        open!.size += data.count
        open!.packed = open!.size
    }

    /// The entry `begin` began is whole.
    func end() throws {
        guard let entry = open, let sink else { return }
        try sink.overwrite(entry.offset, header(entry))
        entries.append(entry)
        open = nil
    }

    /// The entry `begin` began is no part of the zip after all.
    func abandon() throws {
        guard let entry = open, let sink else { return }
        try sink.truncate(entry.offset)
        count = entry.offset
        open = nil
    }

    /// The directory, and where it is. Nothing is added after it.
    func finish() throws {
        let start = count
        // A library of long names is a few megabytes of directory.
        var directory = Data()
        for entry in entries {
            let isFar = entry.offset >= UInt32.max
            directory.append(0x0201_4B50 as UInt32)
            // Made by a Unix, so that the file mode below is read as one: a
            // file its owner writes and everyone reads.
            directory.append(0x0315 as UInt16)
            directory.append(facts(entry, extra: isFar ? 12 : 0))
            directory.append(Data(count: 6))
            directory.append(0x81A4_0000 as UInt32)
            directory.append(isFar ? .max : UInt32(entry.offset))
            directory.append(entry.name)
            guard isFar else { continue }
            directory.append(1 as UInt16)
            directory.append(8 as UInt16)
            directory.append(UInt64(entry.offset))
        }
        let length = directory.count
        if start >= UInt32.max || entries.count >= UInt16.max {
            let end = start + length
            directory.append(0x0606_4B50 as UInt32)
            directory.append(44 as UInt64)
            directory.append(0x032D as UInt16)
            directory.append(45 as UInt16)
            directory.append(Data(count: 8))
            for number in [entries.count, entries.count, length, start] { directory.append(UInt64(number)) }
            directory.append(0x0706_4B50 as UInt32)
            directory.append(0 as UInt32)
            directory.append(UInt64(end))
            directory.append(1 as UInt32)
        }
        directory.append(0x0605_4B50 as UInt32)
        directory.append(Data(count: 4))
        let shortCount = UInt16(clamping: entries.count)
        directory.append(shortCount)
        directory.append(shortCount)
        directory.append(UInt32(clamping: length))
        directory.append(UInt32(clamping: start))
        directory.append(0 as UInt16)
        try put(directory)
    }

#if DEBUG
    /// Goes on as if `length` more bytes were written, which are more than a
    /// test has room for.
    func skip(_ length: Int) {
        count += length
        open?.size += length
    }
#endif

    private func put(_ data: Data) throws {
        try append(data)
        count += data.count
    }

    private func header(_ entry: Entry) -> Data {
        var header = Data()
        header.append(0x0403_4B50 as UInt32)
        header.append(facts(entry))
        header.append(entry.name)
        return header
    }

    private func facts(_ entry: Entry, extra: Int = 0) -> Data {
        ZipArchive.facts(
            name: entry.name, method: entry.method, time, day, checksum: entry.checksum,
            packed: UInt32(entry.packed), size: UInt32(entry.size), extra: extra
        )
    }
}

/// A zip somebody else may have made, read from the directory at its end.
/// Nothing is unpacked here, and every number in it is checked against the
/// bytes there are. The bytes are asked for a part at a time, so a zip too big
/// for memory reads as a small one does.
struct ZipReader: Sendable {
    enum Fault: Error { case notZip, damaged }

    struct Entry: Sendable {
        let name: String
        /// 0 is stored, 8 deflated.
        let method: UInt16
        let checksum: UInt32
        let packed: Int
        let size: Int
        fileprivate let header: Int
    }

    /// As the directory lists them, which may name one twice.
    let entries: [Entry]
    private let source: ByteSource

    /// The most a directory may be: a hundred thousand long names.
    private static let maxDirectoryBytes = 64 * 1024 * 1024

    init(_ data: Data) throws(Fault) {
        try self.init(ByteSource(data))
    }

    init(_ source: ByteSource) throws(Fault) {
        // The end record is 22 bytes and a comment of at most 65,535, and a
        // zip over 4 GB says where its 64-bit one is in the 20 before it.
        let tailLength = min(source.count, 20 + 22 + 0xFFFF)
        guard let tail = source.read(source.count - tailLength, tailLength),
              let found = tail.range(of: Data([0x50, 0x4B, 0x05, 0x06]), options: .backwards) else { throw .notZip }
        var record = GoodNotesBytes(tail[found.upperBound...])
        guard record.take(6) != nil, let shortCount = record.integer(UInt16.self),
              let shortLength = record.integer(UInt32.self), let shortOffset = record.integer(UInt32.self)
        else { throw .damaged }
        var (count, length, offset) = (Int(shortCount), Int(shortLength), Int(shortOffset))
        if shortCount == .max || shortLength == .max || shortOffset == .max,
           let wide = Self.wideEnd(before: found.lowerBound, in: tail, of: source) {
            (count, length, offset) = wide
        }
        guard length <= Self.maxDirectoryBytes, let directory = source.read(offset, length) else { throw .damaged }
        var reader = GoodNotesBytes(directory)
        var entries: [Entry] = []
        for _ in 0..<count {
            guard reader.integer(UInt32.self) == 0x0201_4B50, reader.take(4) != nil,
                  let flags = reader.integer(UInt16.self), let method = reader.integer(UInt16.self), reader.take(4) != nil,
                  let checksum = reader.integer(UInt32.self),
                  let packed = reader.integer(UInt32.self), let size = reader.integer(UInt32.self),
                  let nameLength = reader.integer(UInt16.self), let extraLength = reader.integer(UInt16.self),
                  let commentLength = reader.integer(UInt16.self), reader.take(8) != nil,
                  let header = reader.integer(UInt32.self), let name = reader.take(Int(nameLength)),
                  let extra = reader.take(Int(extraLength)), reader.take(Int(commentLength)) != nil,
                  // Not encrypted.
                  flags & 1 == 0,
                  let wide = Self.wide([size, packed, header], extra)
            else { throw .damaged }
            entries.append(Entry(
                name: String(decoding: name, as: UTF8.self), method: method, checksum: checksum,
                packed: wide[1], size: wide[0], header: wide[2]
            ))
        }
        self.source = source
        self.entries = entries
    }

    /// The entry's bytes as the zip holds them, or nil when it does not hold
    /// that many.
    func packed(_ entry: Entry) -> Data? {
        guard let head = source.read(entry.header, 30) else { return nil }
        var reader = GoodNotesBytes(head)
        guard reader.integer(UInt32.self) == 0x0403_4B50, reader.take(22) != nil,
              let nameLength = reader.integer(UInt16.self), let extraLength = reader.integer(UInt16.self)
        else { return nil }
        return source.read(entry.header + 30 + Int(nameLength) + Int(extraLength), entry.packed)
    }

    /// A zip of some of this one's entries, in pieces to be put one after
    /// another. `changes` go in under their names in place of what this zip
    /// has; the rest stay packed as they are and are this zip's own bytes, so
    /// nothing big is copied. Nil when an entry is not there, or the whole
    /// passes four gigabytes.
    func pieces(of names: Set<String>, changing changes: [String: Data]) -> [Data]? {
        var kept: [ZipArchive.Packed] = []
        for entry in entries where names.contains(entry.name) {
            if let new = changes[entry.name] {
                kept.append(.init(name: entry.name, method: 0, checksum: ZipArchive.checksum(new), bytes: new, size: new.count))
            } else {
                guard let packed = packed(entry) else { return nil }
                kept.append(.init(name: entry.name, method: entry.method, checksum: entry.checksum, bytes: packed, size: entry.size))
            }
        }
        return ZipArchive.pieces(kept, modified: Date(timeIntervalSince1970: 0))
    }

    /// What the 64-bit end record says: how many entries, and how long the
    /// directory is and where.
    private static func wideEnd(before end: Data.Index, in tail: Data, of source: ByteSource) -> (Int, Int, Int)? {
        guard end - tail.startIndex >= 20 else { return nil }
        var locator = GoodNotesBytes(tail[(end - 20)..<end])
        guard locator.integer(UInt32.self) == 0x0706_4B50, locator.take(4) != nil,
              let at = locator.integer(UInt64.self).flatMap(Int.init(exactly:)), let bytes = source.read(at, 56) else { return nil }
        var record = GoodNotesBytes(bytes)
        guard record.integer(UInt32.self) == 0x0606_4B50, record.take(28) != nil,
              let count = record.integer(UInt64.self).flatMap(Int.init(exactly:)),
              let length = record.integer(UInt64.self).flatMap(Int.init(exactly:)),
              let offset = record.integer(UInt64.self).flatMap(Int.init(exactly:)) else { return nil }
        return (count, length, offset)
    }

    /// `numbers`, with each that is too big for 32 bits read from the extra
    /// field, which holds those and no others, in this order.
    private static func wide(_ numbers: [UInt32], _ extra: Data) -> [Int]? {
        guard numbers.contains(.max) else { return numbers.map(Int.init) }
        var fields = GoodNotesBytes(extra)
        while let kind = fields.integer(UInt16.self), let length = fields.integer(UInt16.self), let field = fields.take(Int(length)) {
            guard kind == 1 else { continue }
            var values = GoodNotesBytes(field)
            var found: [Int] = []
            for number in numbers {
                guard let value = number == .max ? values.integer(UInt64.self).flatMap(Int.init(exactly:)) : Int(number) else { return nil }
                found.append(value)
            }
            return found
        }
        return nil
    }
}

/// Bytes read a part at a time: a file's, or some already in memory. The
/// file is the caller's to open (*File I/O happens in*), and this never
/// asks for a part that is not there.
package struct ByteSource: Sendable {
    package let count: Int
    private let part: @Sendable (_ offset: Int, _ length: Int) -> Data?

    package init(count: Int, part: @escaping @Sendable (_ offset: Int, _ length: Int) -> Data?) {
        self.count = count
        self.part = part
    }

    package init(_ data: Data) {
        self.init(count: data.count) { offset, length in data[(data.startIndex + offset)...].prefix(length) }
    }

    /// `length` bytes from `offset`, or nil when there are not that many.
    func read(_ offset: Int, _ length: Int) -> Data? {
        guard offset >= 0, length >= 0, offset <= count, length <= count - offset else { return nil }
        guard length > 0 else { return Data() }
        guard let data = part(offset, length), data.count == length else { return nil }
        return data
    }
}

extension Data {
    /// Little-endian, as every number in a zip and in a GoodNotes file is.
    mutating func append(_ number: some FixedWidthInteger) {
        Swift.withUnsafeBytes(of: number.littleEndian) { append(contentsOf: $0) }
    }
}
