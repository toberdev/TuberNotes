import Foundation

/// A file in the person's own cloud storage.
package struct CloudFile: Sendable, Equatable {
    package let name: String
    /// Something the service changes whenever the file's bytes do, or `nil`
    /// when it gives nothing of the kind.
    package let tag: String?

    package init(name: String, tag: String?) {
        self.name = name
        self.tag = tag
    }
}

/// One folder in the person's own cloud storage, which is all TuberNotes
/// asks of a service: it lists, reads, replaces and deletes files whole.
/// Nothing in it is trusted to order two writers, so no file ever has two
/// (`Docs/Cloud.md`).
///
/// Paths are relative to the folder and joined by `/`.
package protocol CloudStorage: Sendable {
    /// The files directly in `folder`; none when there is no such folder.
    func list(_ folder: String) async throws -> [CloudFile]
    /// Throws `CloudFault.missing` when there is no such file.
    func read(_ path: String) async throws -> Data
    /// The whole file, made with the folders above it, or replaced.
    func write(_ data: Data, to path: String) async throws
    /// No such file is not an error.
    func delete(_ path: String) async throws
}

/// Why the cloud, or what is kept there, was no use.
package enum CloudFault: Error, Sendable, Equatable {
    /// The service was never reached.
    case offline
    /// It no longer takes this sign-in.
    case signedOut
    case full
    case missing(String)
    /// It answered with something else: its own words, for the log.
    case refused(String)
    /// The folder, or an iPad in it, is written by a later TuberNotes.
    case newerApp
    /// The folder is encrypted, and this iPad has no key to it.
    case locked
    case wrongPassphrase
    /// This iPad encrypts, and the folder says encryption was turned off.
    case encryptionTurnedOff
    /// Bytes that are not what was written.
    case damaged(String)
    /// The keychain would not keep what a backup needs.
    case keychain
    /// This iPad is on the account, and none of the others has let it in.
    case unapproved
}

/// What a backup keeps secret on this iPad: sign-ins, passwords and keys to
/// encrypted folders. The app hands in the keychain.
package protocol CloudSecrets: Sendable {
    func secret(named name: String) -> Data?
    func save(_ secret: Data, named name: String) throws
    func remove(named name: String)
}
