import Foundation
import TNFormat

/// Tells an iPad's own library from a copy of another's. An iPad set up from
/// a backup of another holds that one's whole library file, writer and all,
/// and two iPads writing as one would each say something else under one
/// number. The keychain item is for this device only, so a copy arrives
/// without it (`Docs/Cloud.md`).
package enum DeviceMark {
    private static let name = "device"

    /// Marks a library that never was, at every launch: the mark has to be
    /// there before the copy is made.
    package static func make(in store: SpaceStore, _ secrets: any CloudSecrets) async {
        guard await store.deviceMark == nil else { return }
        // A keychain that cannot be written leaves it for another launch.
        let mark = secrets.secret(named: name) ?? Data((0..<16).map { _ in UInt8.random(in: .min ... .max) })
        guard (try? secrets.save(mark, named: name)) != nil else { return }
        try? await store.setDeviceMark(mark)
    }

    /// Before anything goes to the cloud: a copy gets a writer of its own.
    static func claim(_ store: SpaceStore, _ secrets: any CloudSecrets) async throws {
        await make(in: store, secrets)
        guard let mark = await store.deviceMark else { throw CloudFault.keychain }
        if secrets.secret(named: name) == mark { return }
        let fresh = Data((0..<16).map { _ in UInt8.random(in: .min ... .max) })
        // First the keychain: one that refuses, as it does while the iPad is
        // locked, says nothing of whose library this is.
        do { try secrets.save(fresh, named: name) } catch { throw CloudFault.keychain }
        try await store.renewWriter()
        try await store.setDeviceMark(fresh)
    }
}
