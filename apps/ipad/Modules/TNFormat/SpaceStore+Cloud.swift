import Foundation
import TNModel

/// A pack the space holds: whose patches, the first one's number and how
/// many. The same patches are the same pack on every device.
package struct PackID: Hashable, Sendable, Comparable {
    package let writer: UUID
    package let first: UInt64
    package let count: UInt64

    package init(writer: UUID, first: UInt64, count: UInt64) {
        self.writer = writer
        self.first = first
        self.count = count
    }

    package var last: UInt64 { first + count - 1 }

    package static func < (a: PackID, b: PackID) -> Bool {
        (a.writer.uuidString, a.first, a.count) < (b.writer.uuidString, b.first, b.count)
    }
}

/// What a cloud folder is filled from and read back into (`Docs/Cloud.md`).
/// Every call is one turn of the store, so a save is never half seen.
extension SpaceStore {
    private func asking<T>(_ body: () throws(SpaceFault) -> T) throws(FormatFault) -> T {
        do { return try body() } catch { throw .space(error) }
    }

    /// The library version this build writes, and the newest it reads.
    package static var schema: Int { Space.schema }

    package var root: UUID { space.root }
    package var writer: UUID { space.writer }

    package func version(of scope: UUID) throws(FormatFault) -> [UUID: UInt64] {
        try asking { () throws(SpaceFault) in try space.version(scope: scope) }
    }

    package func packs(of scope: UUID) throws(FormatFault) -> [PackID] {
        try asking { () throws(SpaceFault) in try space.packs(scope: scope) }
    }

    /// The pack's bytes as they travel, the same on every device.
    package func pack(_ id: PackID, of scope: UUID) throws(FormatFault) -> Data {
        try asking { () throws(SpaceFault) in try space.relay(scope: scope, writer: id.writer, first: id.first) }
    }

    /// Seals what this device wrote in `scope` since it last did, and makes
    /// one pack of many small ones once there are enough of them.
    package func seal(_ scope: UUID, limit: Int, repackAt least: Int) throws(FormatFault) {
        try asking { () throws(SpaceFault) in
            try space.sealPending(scope: scope, limit: limit)
            try space.repack(scope: scope, least: least, limit: limit)
        }
    }

    /// Several packs of one scope, every patch in them or none.
    @discardableResult
    package func ingest(_ packs: [Data]) throws(FormatFault) -> Int {
        try asking { () throws(SpaceFault) in try space.ingest(all: packs) }
    }

    package func renewWriter() throws(FormatFault) {
        try asking { () throws(SpaceFault) in try space.renewWriter() }
    }

    /// Makes this library part of the one whose root is `root`.
    package func join(_ root: UUID, at time: Date = Date()) throws(FormatFault) {
        try asking { () throws(SpaceFault) in try space.join(root: root, at: time) }
    }

    // MARK: This device's mark

    /// What says this file is the one this iPad made, and not a copy of
    /// another's: it is kept here and in the keychain, which no backup
    /// carries to another iPad.
    package var deviceMark: Data? { (try? space.local(Self.markKey)).flatMap { $0.isEmpty ? nil : $0 } }

    package func setDeviceMark(_ mark: Data) throws(FormatFault) {
        try asking { () throws(SpaceFault) in try space.setLocal(Self.markKey, mark) }
    }

    /// What a backup remembers of itself on this iPad, by name.
    package func cloudNote(_ name: String) -> Data? { (try? space.local("cloud/\(name)")).flatMap { $0.isEmpty ? nil : $0 } }

    package func setCloudNote(_ name: String, _ value: Data?) throws(FormatFault) {
        try asking { () throws(SpaceFault) in try space.setLocal("cloud/\(name)", value ?? Data()) }
    }

    private static var markKey: String { "device" }

    // MARK: Assets

    /// Every asset that goes with `scope`: a document's, or, for the
    /// library's own, what the saved templates print.
    package func assets(of scope: UUID) throws(FormatFault) -> [AssetRef] {
        let directory = assetsDirectory(ofScope: scope)
        do {
            guard try fileSystem.exists(directory) else { return [] }
            return try fileSystem.list(directory).sorted().compactMap(AssetRef.init(fileName:))
        } catch {
            throw Self.ioFault(error)
        }
    }

    package func asset(_ ref: AssetRef, of scope: UUID) throws(FormatFault) -> Data {
        do { return try fileSystem.readMapped(assetsDirectory(ofScope: scope).appendingPathComponent(ref.fileName)) } catch { throw Self.ioFault(error) }
    }

    package func keep(_ data: Data, as ref: AssetRef, of scope: UUID) throws(FormatFault) {
        try writeAsset(data, ref, in: assetsDirectory(ofScope: scope))
    }

    private func assetsDirectory(ofScope scope: UUID) -> URL {
        scope == space.root ? templateAssets : assetsDirectory(of: NotebookID(raw: scope))
    }

    // MARK: Settings

    /// The settings carried between iPads: one object in the library's own
    /// scope, a field a setting, so two iPads that change two of them keep
    /// both. It has no place in the tree, so a library that joins another
    /// leaves its own behind and takes the other's.
    package static var settingsObject: UUID { UUID(uuidString: "53455454-494E-4753-8000-54554245524E")! }
    private static var settingsKind: String { "settings" }

    package func setting(_ key: String) throws(FormatFault) -> Data? {
        try asking { () throws(SpaceFault) in try space.field(key, of: Self.settingsObject) }
    }

    package func setSettings(_ values: [String: Data]) throws(FormatFault) {
        guard !values.isEmpty else { return }
        try asking { () throws(SpaceFault) in
            _ = try space.commit(scope: space.root) { sets throws(SpaceFault) in
                sets.kind(Self.settingsObject, Self.settingsKind)
                for (key, value) in values.sorted(by: { $0.key < $1.key }) { sets.set(Self.settingsObject, key, value) }
            }
        }
    }
}
