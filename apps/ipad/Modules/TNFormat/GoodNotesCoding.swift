import Compression
import Foundation

/// Why a GoodNotes file was refused. A person reads these, after "That
/// notebook couldn't be imported" (`Docs/Writing.md`).
package enum GoodNotesFault: Error, Sendable, Equatable, CustomStringConvertible, CustomDebugStringConvertible {
    /// Not a zip, or a zip with no GoodNotes notebook in it.
    case notGoodNotes
    /// Not a zip, or a zip with no `.goodnotes` file in it.
    case notBackup
    /// The part named does not read.
    case damaged(String)
    /// A part bigger than an asset may be.
    case tooBig(String)
    /// Every page is deleted, or there are none.
    case empty

    package var description: String {
        switch self {
        case .notGoodNotes: "It isn't a GoodNotes notebook."
        case .notBackup: "There are no GoodNotes notebooks in it."
        case .damaged: "The file is damaged. Export it from GoodNotes again."
        case .tooBig: "Something in it is bigger than \(AssetLimit.megabytes) MB."
        case .empty: "It has no pages."
        }
    }

    /// With the part it is about, for the log.
    package var debugDescription: String {
        switch self {
        case .damaged(let part), .tooBig(let part): "\(description) (\(part))"
        case .notGoodNotes, .notBackup, .empty: description
        }
    }

    private enum AssetLimit {
        static let megabytes = GoodNotesArchive.maxEntryBytes / (1024 * 1024)
    }
}

/// The bytes of a GoodNotes file, or of any zip, read from the front. Every read is checked
/// against the end: the file is somebody else's, and a length in it can say
/// anything.
struct GoodNotesBytes {
    private let bytes: Data
    private var at: Data.Index

    init(_ bytes: Data) {
        self.bytes = bytes
        at = bytes.startIndex
    }

    var isAtEnd: Bool { at == bytes.endIndex }
    var left: Int { bytes.endIndex - at }

    mutating func take(_ count: Int) -> Data? {
        guard count >= 0, count <= bytes.endIndex - at else { return nil }
        defer { at += count }
        return bytes[at..<at + count]
    }

    /// Little endian, as everything in the file is.
    mutating func integer<T: FixedWidthInteger & UnsignedInteger>(_ type: T.Type) -> T? {
        guard let taken = take(MemoryLayout<T>.size) else { return nil }
        return taken.withUnsafeBytes { T(littleEndian: $0.loadUnaligned(as: T.self)) }
    }

    mutating func float() -> Float? { integer(UInt32.self).map(Float.init(bitPattern:)) }

    /// Protobuf's: seven bits a byte, the lowest first.
    mutating func varint() -> UInt64? {
        var value: UInt64 = 0
        for shift in stride(from: 0, to: 70, by: 7) {
            guard at < bytes.endIndex else { return nil }
            let byte = bytes[at]
            at += 1
            if shift < 64 { value |= UInt64(byte & 0x7F) << UInt64(shift) }
            if byte & 0x80 == 0 { return value }
        }
        return nil
    }
}

/// A protobuf message read without its schema, which GoodNotes does not
/// publish: its fields by number. What the numbers mean is `GoodNotesFile`'s
/// to say.
struct ProtoMessage {
    enum Value {
        case varint(UInt64)
        case fixed64(UInt64)
        case bytes(Data)
        case fixed32(UInt32)
    }

    let fields: [(number: UInt64, value: Value)]

    init?(_ data: Data) {
        var reader = GoodNotesBytes(data)
        var fields: [(number: UInt64, value: Value)] = []
        while !reader.isAtEnd {
            guard let key = reader.varint(), key >> 3 > 0 else { return nil }
            let value: Value
            switch key & 7 {
            case 0:
                guard let read = reader.varint() else { return nil }
                value = .varint(read)
            case 1:
                guard let read = reader.integer(UInt64.self) else { return nil }
                value = .fixed64(read)
            case 2:
                guard let count = reader.varint(), let length = Int(exactly: count), let read = reader.take(length) else { return nil }
                value = .bytes(read)
            case 5:
                guard let read = reader.integer(UInt32.self) else { return nil }
                value = .fixed32(read)
            default:
                return nil
            }
            fields.append((key >> 3, value))
        }
        self.fields = fields
    }

    /// The messages of a file of them, each behind its length.
    static func stream(_ data: Data) -> [ProtoMessage]? {
        var reader = GoodNotesBytes(data)
        var messages: [ProtoMessage] = []
        while !reader.isAtEnd {
            guard let count = reader.varint(), let length = Int(exactly: count),
                  let body = reader.take(length), let message = ProtoMessage(body)
            else { return nil }
            messages.append(message)
        }
        return messages
    }

    /// The last value a field was given, which is the one that holds.
    private func last(_ number: UInt64) -> Value? { fields.last { $0.number == number }?.value }

    func has(_ number: UInt64) -> Bool { last(number) != nil }

    func integer(_ number: UInt64) -> UInt64? {
        if case .varint(let value)? = last(number) { return value }
        return nil
    }

    func float(_ number: UInt64) -> Double? {
        if case .fixed32(let bits)? = last(number) { return Double(Float(bitPattern: bits)) }
        return nil
    }

    func double(_ number: UInt64) -> Double? {
        if case .fixed64(let bits)? = last(number) { return Double(bitPattern: bits) }
        return nil
    }

    func bytes(_ number: UInt64) -> Data? {
        if case .bytes(let value)? = last(number) { return value }
        return nil
    }

    func string(_ number: UInt64) -> String? { bytes(number).flatMap { String(data: $0, encoding: .utf8) } }

    func message(_ number: UInt64) -> ProtoMessage? { bytes(number).flatMap(ProtoMessage.init) }

    /// Every message a repeated field holds; nil when one does not read.
    func messages(_ number: UInt64) -> [ProtoMessage]? {
        var read: [ProtoMessage] = []
        for field in fields where field.number == number {
            guard case .bytes(let data) = field.value, let message = ProtoMessage(data) else { return nil }
            read.append(message)
        }
        return read
    }
}

/// A field of a protobuf message to be written, by its number. A zero is left
/// out, as protobuf leaves it out, and an empty message is not.
indirect enum ProtoField {
    case whole(UInt64, UInt64)
    case float(UInt64, Double)
    case double(UInt64, Double)
    case text(UInt64, String)
    case bytes(UInt64, Data)
    case message(UInt64, [ProtoField])
}

extension [ProtoField] {
    var encoded: Data {
        var data = Data()
        func begin(_ number: UInt64, _ wire: UInt64) { data.append(varint: number << 3 | wire) }
        for field in self {
            switch field {
            case .whole(let number, let value) where value != 0:
                begin(number, 0)
                data.append(varint: value)
            case .float(let number, let value) where Float(value) != 0:
                begin(number, 5)
                data.append(Float(value))
            case .double(let number, let value) where value != 0:
                begin(number, 1)
                Swift.withUnsafeBytes(of: value.bitPattern.littleEndian) { data.append(contentsOf: $0) }
            case .whole, .float, .double: break
            case .text(let number, let value):
                begin(number, 2)
                data.append(varint: UInt64(value.utf8.count))
                data.append(contentsOf: value.utf8)
            case .bytes(let number, let value):
                begin(number, 2)
                data.append(varint: UInt64(value.count))
                data.append(value)
            case .message(let number, let fields):
                let value = fields.encoded
                begin(number, 2)
                data.append(varint: UInt64(value.count))
                data.append(value)
            }
        }
        return data
    }
}

extension Data {
    fileprivate mutating func append(varint value: UInt64) {
        var value = value
        while value >= 0x80 {
            append(UInt8(truncatingIfNeeded: value) | 0x80)
            value >>= 7
        }
        append(UInt8(value))
    }

    mutating func append(_ number: Float) {
        Swift.withUnsafeBytes(of: number.bitPattern.littleEndian) { append(contentsOf: $0) }
    }

    /// One message of a file of them, behind its length.
    mutating func append(message fields: [ProtoField]) {
        let message = fields.encoded
        append(varint: UInt64(message.count))
        append(message)
    }
}

/// The zip a `.goodnotes` file is. Read from its directory at the end; an
/// entry is unpacked when it is asked for, so a notebook of big pictures is
/// never all in memory.
package struct GoodNotesArchive: Sendable {
    /// What one entry may unpack to: an asset's own limit, so nothing a
    /// notebook could keep is refused here.
    static let maxEntryBytes = 256 * 1024 * 1024

    private let zip: ZipReader
    private let entries: [String: ZipReader.Entry]

    init(_ data: Data) throws(GoodNotesFault) {
        do { zip = try ZipReader(data) } catch {
            switch error {
            case .notZip: throw .notGoodNotes
            case .damaged: throw .damaged("directory")
            }
        }
        entries = Dictionary(zip.entries.map { ($0.name, $0) }, uniquingKeysWith: { $1 })
    }

    func has(_ name: String) -> Bool { entries[name] != nil }

    func read(_ name: String) throws(GoodNotesFault) -> Data {
        guard let entry = entries[name] else { throw .damaged(name) }
        return try Self.read(entry, of: zip, atMost: Self.maxEntryBytes)
    }

    static func read(_ entry: ZipReader.Entry, of zip: ZipReader, atMost limit: Int) throws(GoodNotesFault) -> Data {
        guard entry.size <= limit else { throw .tooBig(entry.name) }
        guard let packed = zip.packed(entry) else { throw .damaged(entry.name) }
        switch entry.method {
        case 0 where entry.packed == entry.size: return packed
        case 8:
            guard let unpacked = Unpacking.unpack(packed, to: entry.size, COMPRESSION_ZLIB) else { throw .damaged(entry.name) }
            return unpacked
        default: throw .damaged(entry.name)
        }
    }
}

enum Packing {
    /// `data` packed, or nil when that takes more than `limit` bytes.
    static func pack(_ data: Data, _ algorithm: compression_algorithm, atMost limit: Int) -> Data? {
        guard !data.isEmpty, limit > 0 else { return nil }
        var packed = Data(count: limit)
        let written = packed.withUnsafeMutableBytes { out in
            data.withUnsafeBytes { source in
                guard let to = out.bindMemory(to: UInt8.self).baseAddress, let from = source.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                return compression_encode_buffer(to, out.count, from, source.count, nil, algorithm)
            }
        }
        return written > 0 ? packed.prefix(written) : nil
    }

    /// Bytes packed with Apple's LZ4, which are never much more than they
    /// were: what does not pack is kept as it is, behind a few bytes.
    static func lz4(_ data: Data) -> Data {
        pack(data, COMPRESSION_LZ4, atMost: data.count + data.count / 100 + 256) ?? Data()
    }
}

enum Unpacking {
    /// `packed` unpacked to exactly `size` bytes, or nil. The size is known
    /// first, so a file cannot make this ask for more memory than it says.
    static func unpack(_ packed: Data, to size: Int, _ algorithm: compression_algorithm) -> Data? {
        guard size > 0 else { return Data() }
        // One byte over, so more than was promised is noticed.
        var unpacked = Data(count: size + 1)
        let written = unpacked.withUnsafeMutableBytes { out in
            packed.withUnsafeBytes { source in
                guard let to = out.bindMemory(to: UInt8.self).baseAddress, let from = source.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                return compression_decode_buffer(to, out.count, from, source.count, nil, algorithm)
            }
        }
        guard written == size else { return nil }
        unpacked.removeLast()
        return unpacked
    }

    /// Bytes packed with Apple's LZ4: blocks that each say how long they
    /// are unpacked, which is added up before any is.
    static func lz4(_ packed: Data) -> Data? {
        var reader = GoodNotesBytes(packed)
        var size = 0
        while let mark = reader.integer(UInt32.self) {
            switch mark {
            case 0x3134_7662: // "bv41", packed
                guard let raw = reader.integer(UInt32.self), let length = reader.integer(UInt32.self),
                      reader.take(Int(length)) != nil else { return nil }
                size += Int(raw)
            case 0x2D34_7662: // "bv4-", as it is
                guard let raw = reader.integer(UInt32.self), reader.take(Int(raw)) != nil else { return nil }
                size += Int(raw)
            case 0x2434_7662: // "bv4$", the end
                guard size <= GoodNotesArchive.maxEntryBytes else { return nil }
                return unpack(packed, to: size, COMPRESSION_LZ4)
            default: return nil
            }
        }
        return nil
    }
}
