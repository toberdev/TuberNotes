import Compression
import Foundation

/// The program that made a file, by the name a person knows it by.
package enum OfficeProgram: String, Sendable, CaseIterable {
    case powerPoint = "PowerPoint"
    case word = "Word"
}

/// Why a file of Office's can't come in, and what to do about it.
package struct OfficeFault: Error, Sendable, Equatable, CustomStringConvertible {
    package enum Reason: Sendable {
        /// Something else, whatever its name says.
        case notOne
        /// It has a password, and is encrypted with it.
        case locked
        case damaged
        case tooBig
        /// There is nothing in it to show.
        case empty
    }

    package let reason: Reason
    package let program: OfficeProgram

    package init(_ reason: Reason, _ program: OfficeProgram) {
        self.reason = reason
        self.program = program
    }

    package var description: String {
        let name = program.rawValue
        return switch reason {
        case .notOne: "It isn't a \(name) file."
        case .locked: "It has a password. Remove the password in \(name), then import it again."
        case .damaged: "The file is damaged. Save it again in \(name), then import it."
        case .tooBig: "It's too big. Split it in \(name), then import each part."
        case .empty: program == .powerPoint ? "It has no slides to show." : "There's nothing in it."
        }
    }
}

/// A file of Office's new kind: a zip of XML (ECMA-376), whose parts are found
/// from one another as a reader of the format does, each by its path from the
/// zip's root.
struct OfficeParts: Sendable {
    /// The part that is the document or the deck itself.
    let main: String
    private let zip: ZipReader
    private let entries: [String: ZipReader.Entry]
    private let program: OfficeProgram

    /// The most a file may be, and the most its parts may come to unpacked. A
    /// deck is mostly pictures and videos, which are packed already, so a real
    /// one unpacks to about its own size.
    static let maxFileBytes = 1024 * 1024 * 1024
    private static let maxUnpackedBytes = 2 * maxFileBytes
    /// The most one part of XML may be.
    private static let mostXML = 64 * 1024 * 1024

    init(_ data: Data, _ program: OfficeProgram) throws(OfficeFault) {
        // An old document can have a zip inside it, so a zip is known by its
        // start as well as by its end.
        guard data.starts(with: [0x50, 0x4B]) else { throw OfficeFault(.notOne, program) }
        do { zip = try ZipReader(data) } catch { throw OfficeFault(.damaged, program) }
        var unpacked = 0
        for entry in zip.entries {
            guard entry.size <= Self.maxUnpackedBytes - unpacked else { throw OfficeFault(.tooBig, program) }
            unpacked += entry.size
        }
        entries = Dictionary(zip.entries.map { ($0.name, $0) }, uniquingKeysWith: { $1 })
        self.program = program
        guard entries["[Content_Types].xml"] != nil, let start = try? Self.relations(of: "", in: entries, zip, program),
              let main = start.values.first(where: { $0.kind == "officeDocument" })?.target
        else { throw OfficeFault(.notOne, program) }
        self.main = main
    }

    /// Whether `data` is a document of the old kind, from before 2007, which
    /// is a small file system: each kind has a stream by a name of its own,
    /// and a file of the new kind that has a password is encrypted whole into
    /// one called `EncryptedPackage`. Its names are UTF-16.
    static func isOld(_ data: Data, with stream: String, _ program: OfficeProgram) throws(OfficeFault) -> Bool {
        guard data.starts(with: [0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1]) else { return false }
        func names(_ stream: String) -> Bool { data.range(of: stream.data(using: .utf16LittleEndian)!) != nil }
        if names("EncryptedPackage") { throw OfficeFault(.locked, program) }
        guard names(stream) else { throw OfficeFault(.notOne, program) }
        return true
    }

    func has(_ part: String) -> Bool { entries[part] != nil }

    func read(_ part: String) throws(OfficeFault) -> Data { try Self.read(part, in: entries, zip, program) }

    private static func read(
        _ part: String, in entries: [String: ZipReader.Entry], _ zip: ZipReader, _ program: OfficeProgram
    ) throws(OfficeFault) -> Data {
        guard let entry = entries[part] else { throw OfficeFault(.damaged, program) }
        guard entry.size <= mostXML else { throw OfficeFault(.tooBig, program) }
        guard let packed = zip.packed(entry) else { throw OfficeFault(.damaged, program) }
        switch entry.method {
        case 0 where entry.packed == entry.size: return packed
        case 8:
            guard let unpacked = Unpacking.unpack(packed, to: entry.size, COMPRESSION_ZLIB) else { throw OfficeFault(.damaged, program) }
            return unpacked
        default: throw OfficeFault(.damaged, program)
        }
    }

    /// The file with only the parts in `names`, those in `changes` as they
    /// are there, in pieces to be put one after another.
    func pieces(of names: Set<String>, changing changes: [String: Data]) throws(OfficeFault) -> [Data] {
        guard let pieces = zip.pieces(of: names, changing: changes) else { throw OfficeFault(.damaged, program) }
        return pieces
    }

    /// Every part there is.
    var names: Set<String> { Set(entries.keys) }

    // MARK: What refers to what

    struct Relation: Sendable {
        /// The last word of its type, whose start differs by edition.
        let kind: String
        let target: String
    }

    /// `part`, and everything it can't be drawn without that the file has.
    /// What is of a kind in `notDrawn` it can be.
    func needed(by part: String, but notDrawn: Set<String>) throws(OfficeFault) -> Set<String> {
        var needed: Set<String> = [], waiting = [part]
        while let part = waiting.popLast() {
            guard has(part), needed.insert(part).inserted else { continue }
            let own = Self.relationsPart(of: part)
            guard has(own) else { continue }
            needed.insert(own)
            waiting += try relations(of: part).values.filter { !notDrawn.contains($0.kind) }.map(\.target)
        }
        return needed
    }

    /// What `part` refers to, by the names it gives them. What is outside the
    /// file is left out.
    func relations(of part: String) throws(OfficeFault) -> [String: Relation] { try Self.relations(of: part, in: entries, zip, program) }

    private static func relations(
        of part: String, in entries: [String: ZipReader.Entry], _ zip: ZipReader, _ program: OfficeProgram
    ) throws(OfficeFault) -> [String: Relation] {
        let folder = folder(of: part), reader = RelationReader()
        guard reader.read(try read(relationsPart(of: part), in: entries, zip, program)) else { throw OfficeFault(.damaged, program) }
        return Dictionary(reader.found.compactMap { entry in
            guard let id = entry["Id"], let target = entry["Target"], let type = entry["Type"], entry["TargetMode"] != "External" else { return nil }
            return (id, Relation(kind: type.split(separator: "/").last.map(String.init) ?? "", target: place(target[...], from: folder)))
        }, uniquingKeysWith: { $1 })
    }

    static func relationsPart(of part: String) -> String {
        let steps = part.split(separator: "/", omittingEmptySubsequences: false)
        return (steps.dropLast() + ["_rels", "\(steps.last ?? "").rels"]).joined(separator: "/")
    }

    static func folder(of part: String) -> [String] { part.split(separator: "/").dropLast().map(String.init) }

    /// The path from the root of what a part in `folder` calls `target`.
    static func place(_ target: Substring, from folder: [String]) -> String {
        var place = target.hasPrefix("/") ? [] : folder
        for step in target.split(separator: "/") {
            if step == ".." { _ = place.popLast() } else if step != "." { place.append(String(step)) }
        }
        return place.joined(separator: "/")
    }
}

private final class RelationReader: NSObject, XMLParserDelegate {
    private(set) var found: [[String: String]] = []

    func read(_ xml: Data) -> Bool {
        let parser = XMLParser(data: xml)
        parser.shouldProcessNamespaces = true
        parser.delegate = self
        return parser.parse()
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String]) {
        if name == "Relationship" { found.append(attributes) }
    }
}
