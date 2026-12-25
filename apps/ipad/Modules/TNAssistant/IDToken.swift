import Foundation
import Security

/// The account an ID token names, once every check has held.
package struct IDTokenClaims: Sendable, Equatable {
    /// Who signed in, as OpenAI identifies them: the account's identity.
    package let subject: String
    package let email: String?
    package let name: String?
}

/// OpenAI's published signing keys, by key ID: RSA keys, as its discovery
/// document says it signs with RS256 alone.
package struct SigningKeys: @unchecked Sendable {
    // `SecKey` is immutable once made, so sharing one is safe.
    private let keys: [String: SecKey]

    /// Reads a JWKS document. A key that is not RSA, or does not make a key,
    /// is passed over.
    package init(jwks data: Data) throws(SignInProblem) {
        struct Document: Decodable {
            struct Key: Decodable {
                let kty: String
                let kid: String?
                let n: String?
                let e: String?
            }
            let keys: [Key]
        }
        guard let document = try? JSONDecoder().decode(Document.self, from: data) else {
            throw .broken("OpenAI's signing keys did not read")
        }
        var keys: [String: SecKey] = [:]
        for key in document.keys where key.kty == "RSA" {
            guard let kid = key.kid, let n = key.n.flatMap({ Base64URL.decode($0) }), let e = key.e.flatMap({ Base64URL.decode($0) }),
                  let made = Self.publicKey(modulus: n, exponent: e) else { continue }
            keys[kid] = made
        }
        self.keys = keys
    }

    package func key(_ id: String) -> SecKey? { keys[id] }

    /// An RSA public key from its modulus and exponent: the PKCS #1
    /// `RSAPublicKey` sequence Security reads.
    static func publicKey(modulus: Data, exponent: Data) -> SecKey? {
        let der = DER.sequence(DER.integer(modulus) + DER.integer(exponent))
        let attributes: [CFString: Any] = [kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeyClass: kSecAttrKeyClassPublic]
        return SecKeyCreateWithData(der as CFData, attributes as CFDictionary, nil)
    }
}

/// The ID token's checks, as "Sign in with ChatGPT" lists them: signed by
/// one of OpenAI's keys with RS256, by its issuer, for the issued client,
/// unexpired, and carrying the attempt's nonce, with a subject. Pure, so
/// each check is a test.
package enum IDToken {
    /// Seconds a clock may be off by.
    static let leeway: TimeInterval = 5

    /// The key ID the token's header names, so the right key can be found
    /// before it is checked. Throws when the header is not RS256's.
    package static func keyID(of token: String) throws(SignInProblem) -> String {
        let parts = token.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3, let data = Base64URL.decode(parts[0]),
              case .object(let header)? = try? JSONDecoder().decode(JSONValue.self, from: data) else {
            throw .tokenRejected("it isn't a signed token")
        }
        guard header["alg"]?.string == "RS256" else { throw .tokenRejected("it isn't signed with RS256") }
        guard let kid = header["kid"]?.string, !kid.trimmingCharacters(in: .whitespaces).isEmpty else {
            throw .tokenRejected("it names no signing key")
        }
        return kid
    }

    /// The token's claims, when every check holds.
    package static func verify(
        _ token: String, keys: SigningKeys, audience: String, nonce: String, now: Date
    ) throws(SignInProblem) -> IDTokenClaims {
        let kid = try keyID(of: token)
        guard let key = keys.key(kid) else { throw .tokenRejected("it names a key OpenAI doesn't publish") }
        let parts = token.split(separator: ".", omittingEmptySubsequences: false)
        guard let signature = Base64URL.decode(parts[2]) else { throw .tokenRejected("its signature doesn't read") }
        let signed = Data("\(parts[0]).\(parts[1])".utf8)
        guard SecKeyVerifySignature(key, .rsaSignatureMessagePKCS1v15SHA256, signed as CFData, signature as CFData, nil) else {
            throw .tokenRejected("its signature doesn't match OpenAI's key")
        }
        guard let data = Base64URL.decode(parts[1]),
              case .object(let claims)? = try? JSONDecoder().decode(JSONValue.self, from: data) else {
            throw .tokenRejected("its claims don't read")
        }
        guard claims["iss"]?.string == ChatGPTAuthority.issuer else { throw .tokenRejected("it isn't OpenAI's") }
        let audiences: [String] = if let one = claims["aud"]?.string { [one] } else {
            claims["aud"]?.array?.compactMap(\.string) ?? []
        }
        guard audiences.contains(audience) else { throw .tokenRejected("it is for another app") }
        guard let expiry = claims["exp"]?.number, now.timeIntervalSince1970 < expiry + leeway else {
            throw .tokenRejected("it has expired")
        }
        guard claims["iat"]?.number != nil else { throw .tokenRejected("it doesn't say when it was issued") }
        guard let said = claims["nonce"]?.string, said == nonce else { throw .tokenRejected("it isn't this sign-in's") }
        guard let subject = claims["sub"]?.string, !subject.trimmingCharacters(in: .whitespaces).isEmpty else {
            throw .tokenRejected("it names no account")
        }
        if let session = claims["sid"], session.string?.trimmingCharacters(in: .whitespaces).isEmpty != false {
            throw .tokenRejected("its session doesn't read")
        }
        return IDTokenClaims(subject: subject, email: claims["email"]?.string, name: claims["name"]?.string)
    }
}

/// Just enough DER for an RSA public key: an unsigned integer and a sequence.
enum DER {
    static func integer(_ bytes: Data) -> Data {
        var value = Data(bytes.drop { $0 == 0 })
        if value.isEmpty || value.first! >= 0x80 { value.insert(0, at: 0) }
        return Data([0x02]) + length(value.count) + value
    }

    static func sequence(_ content: Data) -> Data {
        Data([0x30]) + length(content.count) + content
    }

    static func length(_ count: Int) -> Data {
        guard count >= 0x80 else { return Data([UInt8(count)]) }
        var bytes: [UInt8] = []
        var rest = count
        while rest > 0 {
            bytes.insert(UInt8(rest & 0xFF), at: 0)
            rest >>= 8
        }
        return Data([0x80 | UInt8(bytes.count)] + bytes)
    }
}
