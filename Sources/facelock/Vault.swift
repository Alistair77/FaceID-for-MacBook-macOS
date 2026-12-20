import CryptoKit
import Foundation

/// Seals data with a key that only this Mac's Secure Enclave can use.
// shortcut: the SE key has no user-presence requirement, so any process running as you can unseal or
// replace the template; file security equals account security. Fine for Phase 0, revisit before the lock-screen plugin.
enum Vault {
    private struct Blob: Codable {
        let seKey: Data            // SE-wrapped private key, useless on any other Mac
        let ephemeralPublicKey: Data
        let ciphertext: Data       // AES-GCM: tampering fails to open
    }

    static func seal(_ plaintext: Data) throws -> Data {
        guard SecureEnclave.isAvailable else { throw FaceLockError.noSecureEnclave }
        let se = try SecureEnclave.P256.KeyAgreement.PrivateKey()
        let ephemeral = P256.KeyAgreement.PrivateKey()
        let key = derive(try se.sharedSecretFromKeyAgreement(with: ephemeral.publicKey))
        guard let combined = try AES.GCM.seal(plaintext, using: key).combined else { throw FaceLockError.corruptTemplate }
        return try JSONEncoder().encode(Blob(seKey: se.dataRepresentation,
                                             ephemeralPublicKey: ephemeral.publicKey.rawRepresentation,
                                             ciphertext: combined))
    }

    static func open(_ sealed: Data) throws -> Data {
        let blob = try JSONDecoder().decode(Blob.self, from: sealed)
        let se = try SecureEnclave.P256.KeyAgreement.PrivateKey(dataRepresentation: blob.seKey)
        let ephemeral = try P256.KeyAgreement.PublicKey(rawRepresentation: blob.ephemeralPublicKey)
        let key = derive(try se.sharedSecretFromKeyAgreement(with: ephemeral))
        return try AES.GCM.open(AES.GCM.SealedBox(combined: blob.ciphertext), using: key)
    }

    private static func derive(_ secret: SharedSecret) -> SymmetricKey {
        secret.hkdfDerivedSymmetricKey(using: SHA256.self, salt: Data("facelock-v1".utf8),
                                       sharedInfo: Data(), outputByteCount: 32)
    }
}
