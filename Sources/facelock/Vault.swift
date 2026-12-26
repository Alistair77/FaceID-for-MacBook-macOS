import CryptoKit
import Foundation
import LocalAuthentication

/// Seals data with a key that only this Mac's Secure Enclave can use, and only after Touch ID or your password.
/// Sealing needs no approval; opening does.
enum Vault {
    private struct Blob: Codable {
        let seKey: Data            // SE-wrapped private key, useless on any other Mac
        let ephemeralPublicKey: Data
        let ciphertext: Data       // AES-GCM: tampering fails to open
    }

    static let access = SecAccessControlCreateWithFlags(nil, kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
                                                        [.privateKeyUsage, .userPresence], nil)!

    /// `access: nil` makes a key any program running as you can use: only for the self-test.
    static func seal(_ plaintext: Data, access: SecAccessControl? = Vault.access) throws -> Data {
        guard SecureEnclave.isAvailable else { throw FaceLockError.noSecureEnclave }
        let se = try access.map { try SecureEnclave.P256.KeyAgreement.PrivateKey(accessControl: $0) }
            ?? SecureEnclave.P256.KeyAgreement.PrivateKey()
        let ephemeral = P256.KeyAgreement.PrivateKey()
        let key = derive(try ephemeral.sharedSecretFromKeyAgreement(with: se.publicKey))
        guard let combined = try AES.GCM.seal(plaintext, using: key).combined else { throw FaceLockError.corruptTemplate }
        return try JSONEncoder().encode(Blob(seKey: se.dataRepresentation,
                                             ephemeralPublicKey: ephemeral.publicKey.rawRepresentation,
                                             ciphertext: combined))
    }

    static func open(_ sealed: Data, with context: LAContext) throws -> Data {
        context.interactionNotAllowed = true   // already approved, or fail: never a surprise prompt from here
        let blob = try JSONDecoder().decode(Blob.self, from: sealed)
        let se = try SecureEnclave.P256.KeyAgreement.PrivateKey(dataRepresentation: blob.seKey, authenticationContext: context)
        let ephemeral = try P256.KeyAgreement.PublicKey(rawRepresentation: blob.ephemeralPublicKey)
        let key = derive(try se.sharedSecretFromKeyAgreement(with: ephemeral))
        return try AES.GCM.open(AES.GCM.SealedBox(combined: blob.ciphertext), using: key)
    }

    private static func derive(_ secret: SharedSecret) -> SymmetricKey {
        secret.hkdfDerivedSymmetricKey(using: SHA256.self, salt: Data("facelock-v1".utf8),
                                       sharedInfo: Data(), outputByteCount: 32)
    }
}

/// Your registered face and Mac password. Main thread only.
/// They're sealed in one file, and a face is never saved without the password. Another program could write a file with
/// a different face in it, but without knowing your password that file can't unlock anything.
/// Once approved they stay in FaceLock's memory until it quits, so the lock screen never needs the key.
final class FaceStore {
    static let shared = FaceStore(folder: FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/facelock"))

    private struct Secrets: Codable { let enrollment: Enrollment, password: String }

    private(set) var enrollment: Enrollment?
    private(set) var password: String?
    private let folder: URL
    private let file: URL
    private let oldFace: URL, oldPassword: URL   // before 26 Dec 2026: two files, key usable by any program

    init(folder: URL) {
        self.folder = folder
        file = folder.appendingPathComponent("vault.sealed")
        oldFace = folder.appendingPathComponent("template.sealed")
        oldPassword = folder.appendingPathComponent("password.sealed")
    }

    /// Something is saved, but you haven't approved opening it since FaceLock started.
    var needsApproval: Bool {
        enrollment == nil && password == nil && FileManager.default.fileExists(atPath: file.path)
    }

    func open(with context: LAContext) throws {
        let secrets = try JSONDecoder().decode(Secrets.self, from: Vault.open(Data(contentsOf: file), with: context))
        password = secrets.password
        enrollment = secrets.enrollment.model == embeddingModel ? secrets.enrollment : nil   // other model: register again
    }

    /// Before the password is known the face is only kept in memory.
    func setFace(_ new: Enrollment) throws {
        if let password { try save(new, password) }
        enrollment = new
    }

    func setPassword(_ new: String) throws {
        guard let enrollment else { throw FaceLockError.notEnrolled }
        try save(enrollment, new)
        password = new
    }

    /// Deletes everything saved. The face stays in memory until FaceLock quits, so you can turn it back on.
    func turnOff() throws {
        for url in [file, oldFace, oldPassword] where FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
        (password, enrollment) = (nil, nil)
    }

    /// Moves the two old files into the protected one, so updating doesn't mean registering again.
    func migrate() {
        func old(_ url: URL) -> Data? { (try? Data(contentsOf: url)).flatMap { try? Vault.open($0, with: LAContext()) } }
        guard !FileManager.default.fileExists(atPath: file.path),
              let face = old(oldFace).flatMap({ try? JSONDecoder().decode(Enrollment.self, from: $0) }), face.model == embeddingModel,
              let saved = old(oldPassword).flatMap({ String(data: $0, encoding: .utf8) }), passwordIsCorrect(saved)
        else { return }
        do {
            try save(face, saved)
            enrollment = face
            password = saved
            logEvent("saved face and password moved into the Touch ID-protected file")
        } catch { logEvent("could not move the saved face and password: \(error)") }
    }

    /// Owner-only (0600) in a 0700 folder. The old, less protected files go once the new one is written.
    private func save(_ enrollment: Enrollment, _ password: String) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try Vault.seal(JSONEncoder().encode(Secrets(enrollment: enrollment, password: password))).write(to: file, options: .atomic)
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        for url in [oldFace, oldPassword] where fm.fileExists(atPath: url.path) { try fm.removeItem(at: url) }
    }
}
