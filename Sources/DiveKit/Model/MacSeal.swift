import CryptoKit
import Foundation
import Security

/// Encrypts data so that it opens again only where it was closed.
protocol Sealing: Sendable {
    func seal(_ data: Data) throws -> Data
    /// Throws `SealError.otherMac` for data that this Mac can never open.
    func open(_ data: Data) throws -> Data
}

enum SealError: Error { case otherMac, noAccess }

/// Encryption with a key made by this Mac's Secure Enclave. What is saved beside the data is a reference that only this
/// chip understands, so a copy of the file is useless on another Mac. The Keychain has no part in it: macOS never asks for
/// a password. Another program running as the same user could still ask the chip to open the file.
struct MacSeal: Sealing {
    /// Nil on a Mac without a Secure Enclave, such as a virtual machine.
    static var available: MacSeal? { SecureEnclave.isAvailable ? MacSeal() : nil }

    private struct Envelope: Codable {
        let mac: String?
        let key, sender, box: Data
    }

    func seal(_ data: Data) throws -> Data {
        // Not "when unlocked": a task can go on, or Hover open, behind a locked screen.
        guard let access = SecAccessControlCreateWithFlags(nil, kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly, .privateKeyUsage, nil) else {
            throw SealError.noAccess
        }
        let key = try SecureEnclave.P256.KeyAgreement.PrivateKey(accessControl: access)
        let sender = P256.KeyAgreement.PrivateKey()
        let box = try ChaChaPoly.seal(data, using: Self.shared(sender.sharedSecretFromKeyAgreement(with: key.publicKey)))
        return try JSONEncoder().encode(
            Envelope(mac: Self.mac, key: key.dataRepresentation, sender: sender.publicKey.x963Representation, box: box.combined))
    }

    func open(_ data: Data) throws -> Data {
        let envelope = try JSONDecoder().decode(Envelope.self, from: data)
        if let here = Self.mac, let there = envelope.mac, here != there { throw SealError.otherMac }
        let key = try SecureEnclave.P256.KeyAgreement.PrivateKey(dataRepresentation: envelope.key)
        let sender = try P256.KeyAgreement.PublicKey(x963Representation: envelope.sender)
        return try ChaChaPoly.open(.init(combined: envelope.box), using: Self.shared(key.sharedSecretFromKeyAgreement(with: sender)))
    }

    private static func shared(_ secret: SharedSecret) -> SymmetricKey {
        secret.hkdfDerivedSymmetricKey(using: SHA256.self, salt: Data(), sharedInfo: Data("Hover vault 1".utf8), outputByteCount: 32)
    }

    /// Tells this Mac from another one, without naming it. Nil when macOS does not say: then nothing is concluded.
    private static let mac: String? = {
        var id = [UInt8](repeating: 0, count: 16)
        var wait = timespec(tv_sec: 1, tv_nsec: 0)
        guard gethostuuid(&id, &wait) == 0 else { return nil }
        return SHA256.hash(data: Data("Hover vault".utf8) + Data(id)).map { String(format: "%02x", $0) }.joined()
    }()
}
