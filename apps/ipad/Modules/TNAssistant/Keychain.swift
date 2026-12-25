import Foundation
import Security

/// Where a provider's key is kept. A test hands the session a dictionary.
package protocol KeyStore: Sendable {
    func key(for provider: ProviderID) -> String?
    /// Throws when the keychain would not take it; the caller says so.
    func save(_ key: String, for provider: ProviderID) throws
    func remove(for provider: ProviderID)
}

/// Where a ChatGPT sign-in is kept: secrets by name, each read and written
/// whole, so a refresh's new tokens replace the old ones in one write. A
/// test hands the plan a dictionary.
package protocol SecretStore: Sendable {
    func secret(named name: String) -> Data?
    /// Throws when the keychain would not take it.
    func save(_ secret: Data, named name: String) throws
    func remove(named name: String)
}

/// Why the keychain would not take a key.
package struct KeychainFailure: Error, Sendable, Equatable {
    package let status: Int32
}

/// The one file that names `SecItem` (`Docs/Contract.md`, *Structure*).
///
/// A key is a generic password under one service, its account the
/// provider, readable only while the iPad is unlocked and only on this
/// device: it is not in a backup another iPad restores, and it is never in
/// a preference, a log or the space. A ChatGPT sign-in's records are kept
/// the same way under a service of their own. Nothing here logs a key, a
/// token, or the length of one.
package struct Keychain: KeyStore, SecretStore {
    private static let keys = "com.tubernotes.assistant"
    private static let signIn = "com.tubernotes.assistant.chatgpt"

    package init() {}

    /// A backup's sign-ins, passwords and keys to encrypted folders, apart
    /// from the assistant's and for this iPad alone, as they are.
    package struct Cloud: SecretStore {
        private static let service = "com.tubernotes.cloud"
        private let keychain = Keychain()

        package init() {}

        package func secret(named name: String) -> Data? { keychain.read(Self.service, name) }
        package func save(_ secret: Data, named name: String) throws { try keychain.write(secret, Self.service, name) }
        package func remove(named name: String) { SecItemDelete(keychain.query(Self.service, name) as CFDictionary) }
    }

    private func query(_ service: String, _ account: String) -> [CFString: Any] {
        [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account,
        ]
    }

    private func read(_ service: String, _ account: String) -> Data? {
        var query = query(service, account)
        query[kSecReturnData] = true
        query[kSecMatchLimit] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return data.isEmpty ? nil : data
    }

    /// Replaces what is kept under the account, or adds it.
    private func write(_ data: Data, _ service: String, _ account: String) throws {
        let query = query(service, account)
        var status = SecItemUpdate(query as CFDictionary, [kSecValueData: data] as CFDictionary)
        if status == errSecItemNotFound {
            var add = query
            add[kSecValueData] = data
            add[kSecAttrAccessible] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            status = SecItemAdd(add as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw KeychainFailure(status: status) }
    }

    // MARK: Keys

    package func key(for provider: ProviderID) -> String? {
        read(Self.keys, provider.rawValue).map { String(decoding: $0, as: UTF8.self) }
    }

    package func save(_ key: String, for provider: ProviderID) throws {
        try write(Data(key.utf8), Self.keys, provider.rawValue)
    }

    package func remove(for provider: ProviderID) {
        SecItemDelete(query(Self.keys, provider.rawValue) as CFDictionary)
    }

    // MARK: The ChatGPT sign-in

    package func secret(named name: String) -> Data? { read(Self.signIn, name) }

    package func save(_ secret: Data, named name: String) throws { try write(secret, Self.signIn, name) }

    package func remove(named name: String) {
        SecItemDelete(query(Self.signIn, name) as CFDictionary)
    }
}
