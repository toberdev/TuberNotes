import CommonCrypto
import CryptoKit
import Foundation

/// The key to one encrypted folder. Everything TuberNotes puts there is
/// sealed with it on the iPad, so the service holds bytes it cannot read.
/// It still sees how many files there are, how large, and when they change.
///
/// The key is random. What the person types, a passphrase or the recovery
/// key, only opens the copy of it in the folder, so changing the passphrase
/// touches one small file.
package struct CloudKey: Sendable, Equatable {
    package let id: UUID
    private let master: SymmetricKey

    package init() {
        id = UUID()
        master = SymmetricKey(size: .bits256)
    }

    fileprivate init(id: UUID, master: Data) {
        self.id = id
        self.master = SymmetricKey(data: master)
    }

    fileprivate var bytes: Data { master.withUnsafeBytes { Data($0) } }

    // MARK: Files

    private static let magic = Data("TNSE\u{1}".utf8)

    /// Whether bytes are a sealed file, by how they start.
    package static func isSealed(_ data: Data) -> Bool { data.starts(with: magic) }

    /// `data` sealed for `path`. The path is part of the seal, so a service
    /// that hands back one file for another is found out.
    package func seal(_ data: Data, for path: String) throws -> Data {
        let box = try ChaChaPoly.seal(data, using: files, authenticating: Data(path.utf8))
        return Self.magic + box.combined
    }

    package func open(_ sealed: Data, for path: String) throws -> Data {
        guard Self.isSealed(sealed),
              let box = try? ChaChaPoly.SealedBox(combined: sealed.dropFirst(Self.magic.count)),
              let data = try? ChaChaPoly.open(box, using: files, authenticating: Data(path.utf8))
        else { throw CloudFault.damaged(path) }
        return data
    }

    private var files: SymmetricKey {
        HKDF<SHA256>.deriveKey(inputKeyMaterial: master, info: Data("TuberNotes files".utf8), outputByteCount: 32)
    }

    // MARK: The keychain

    package var stored: Data { withUnsafeBytes(of: id.uuid) { Data($0) } + bytes }

    package init?(stored: Data) {
        guard stored.count == 48 else { return nil }
        let id = stored.prefix(16).withUnsafeBytes { $0.loadUnaligned(as: uuid_t.self) }
        self.init(id: UUID(uuid: id), master: Data(stored.suffix(32)))
    }
}

/// The folder's own copies of its key, locked: one by the passphrase, one
/// by the recovery key. Safe to keep beside the files, which is where a new
/// iPad finds it.
package struct LockedKey: Codable, Sendable, Equatable {
    package let id: UUID
    let salt: Data
    let rounds: Int
    let byPassphrase: Data
    let byRecovery: Data

    /// OWASP's figure for PBKDF2 with HMAC-SHA256: about a third of a second
    /// on an iPad, and as long for every guess someone else makes.
    package static let rounds = 600_000
    /// What a hostile folder may make this iPad spend on one try.
    private static let mostRounds = 10_000_000
    package static let shortestPassphrase = 10

    /// Locks `key`, and answers the recovery key, which is shown once.
    package static func lock(_ key: CloudKey, passphrase: String, rounds: Int = rounds) throws -> (LockedKey, RecoveryKey) {
        let recovery = RecoveryKey()
        let salt = CloudKey().bytes
        let locked = LockedKey(
            id: key.id, salt: salt, rounds: rounds,
            byPassphrase: try wrap(key, with: stretch(passphrase, salt, rounds)),
            byRecovery: try wrap(key, with: recovery.key(salt))
        )
        return (locked, recovery)
    }

    /// The same key under another passphrase. The recovery key stays good,
    /// so the salt it was mixed with stays too.
    package func changing(_ key: CloudKey, passphrase: String) throws -> LockedKey {
        LockedKey(
            id: id, salt: salt, rounds: rounds,
            byPassphrase: try Self.wrap(key, with: Self.stretch(passphrase, salt, rounds)), byRecovery: byRecovery
        )
    }

    package func open(passphrase: String) throws -> CloudKey {
        guard (1...Self.mostRounds).contains(rounds) else { throw CloudFault.damaged("the folder's key") }
        return try unwrap(byPassphrase, with: Self.stretch(passphrase, salt, rounds))
    }

    package func open(recovery: RecoveryKey) throws -> CloudKey { try unwrap(byRecovery, with: recovery.key(salt)) }

    private static func wrap(_ key: CloudKey, with wrapping: SymmetricKey) throws -> Data {
        try ChaChaPoly.seal(key.bytes, using: wrapping, authenticating: Data(key.id.uuidString.utf8)).combined
    }

    private func unwrap(_ wrapped: Data, with wrapping: SymmetricKey) throws -> CloudKey {
        guard let box = try? ChaChaPoly.SealedBox(combined: wrapped),
              let master = try? ChaChaPoly.open(box, using: wrapping, authenticating: Data(id.uuidString.utf8)), master.count == 32
        else { throw CloudFault.wrongPassphrase }
        return CloudKey(id: id, master: master)
    }

    private static func stretch(_ passphrase: String, _ salt: Data, _ rounds: Int) throws -> SymmetricKey {
        // One spelling of each letter, whichever keyboard typed it.
        let typed = Array(passphrase.precomposedStringWithCompatibilityMapping.utf8)
        var out = [UInt8](repeating: 0, count: 32)
        let status = typed.withUnsafeBufferPointer { typed in
            typed.withMemoryRebound(to: CChar.self) { password in
                salt.withUnsafeBytes { salt in
                    CCKeyDerivationPBKDF(
                        CCPBKDFAlgorithm(kCCPBKDF2), password.baseAddress, password.count,
                        salt.bindMemory(to: UInt8.self).baseAddress, salt.count,
                        CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), UInt32(rounds), &out, out.count
                    )
                }
            }
        }
        guard status == kCCSuccess else { throw CloudFault.wrongPassphrase }
        return SymmetricKey(data: out)
    }
}

/// 160 random bits the person writes down, as eight groups of four letters
/// and digits, none of them easy to mistake for another.
package struct RecoveryKey: Sendable, Equatable {
    private let bytes: [UInt8]
    private static let alphabet = Array("0123456789ABCDEFGHJKMNPQRSTVWXYZ")

    fileprivate init() {
        bytes = SymmetricKey(size: .init(bitCount: 160)).withUnsafeBytes { Array($0) }
    }

    /// Read back as typed: any case, any spacing, O for 0 and I or L for 1.
    package init?(_ typed: String) {
        var value: [UInt8] = []
        var held = 0, bits = 0
        for letter in typed.uppercased() where letter.isLetter || letter.isNumber {
            let read: Character = letter == "O" ? "0" : letter == "I" || letter == "L" ? "1" : letter
            guard let digit = Self.alphabet.firstIndex(of: read) else { return nil }
            held = held << 5 | digit
            bits += 5
            if bits >= 8 {
                bits -= 8
                value.append(UInt8(held >> bits & 0xFF))
                held &= 1 << bits - 1
            }
        }
        guard value.count == 20, bits == 0 else { return nil }
        bytes = value
    }

    package var text: String {
        var letters: [Character] = []
        var held = 0, bits = 0
        for byte in bytes {
            held = held << 8 | Int(byte)
            bits += 8
            while bits >= 5 {
                bits -= 5
                letters.append(Self.alphabet[held >> bits & 31])
            }
            held &= 1 << bits - 1
        }
        return stride(from: 0, to: letters.count, by: 4).map { String(letters[$0..<min($0 + 4, letters.count)]) }.joined(separator: "-")
    }

    fileprivate func key(_ salt: Data) -> SymmetricKey {
        HKDF<SHA256>.deriveKey(
            inputKeyMaterial: SymmetricKey(data: bytes), salt: salt, info: Data("TuberNotes recovery".utf8), outputByteCount: 32
        )
    }
}
