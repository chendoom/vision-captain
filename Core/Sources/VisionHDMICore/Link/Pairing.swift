// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import CryptoKit
import Foundation

/// The Mac's pairing window. `code` is nil until a Vision Pro has joined: the
/// code is worked out from both devices' keys, so there is none before then.
/// The code is not a secret. It is shown on both screens for a person to compare.
public struct PairingWindow: Sendable, Equatable, CustomStringConvertible {
    public let code: String?
    /// The person in the Vision Pro has said the codes match.
    public let matchedInHeadset: Bool
    public let expiresAt: Date

    public init(code: String?, matchedInHeadset: Bool = false, expiresAt: Date) {
        self.code = code
        self.matchedInHeadset = matchedInHeadset
        self.expiresAt = expiresAt
    }

    public var description: String { "PairingWindow(\(code == nil ? "waiting" : "showing a code"), expires \(expiresAt))" }
}

/// Pairing by comparing a short code (a short authenticated string).
///
/// 1. The Vision Pro sends a commitment: a hash of its one-time public key and
///    a random number.
/// 2. The Mac answers with its own one-time public key and random number.
/// 3. The Vision Pro reveals what it committed to, and the Mac checks it.
/// 4. Both work out six digits from all four values and show them. The person
///    says on each device that the two codes are the same.
/// 5. The Mac then sends its long-term key, sealed with a key agreed from the
///    two one-time keys. The Vision Pro keeps it only if its person said yes.
///
/// A device in the middle has to fix its own values before it sees the other
/// side's, so it can't steer the two codes to be equal: it has one chance in
/// a million for each pairing a person starts, and nothing to work on
/// afterwards. A press on each device is needed because the code isn't secret:
/// each press proves the other device to the one pressed on.
enum PairingExchange {
    static let keyBytes = 32
    static let nonceBytes = 32

    /// One side's one-time key and random number.
    struct Share {
        let privateKey = Curve25519.KeyAgreement.PrivateKey()
        let nonce = PairingExchange.randomBytes(nonceBytes)

        var publicKey: Data { privateKey.publicKey.rawRepresentation }
        var commitment: Data { PairingExchange.commitment(publicKey: publicKey, nonce: nonce) }
    }

    static func randomBytes(_ count: Int) -> Data {
        var generator = SystemRandomNumberGenerator()
        return Data((0..<count).map { _ in UInt8.random(in: .min ... .max, using: &generator) })
    }

    static func isWellFormed(publicKey: Data, nonce: Data) -> Bool {
        publicKey.count == keyBytes && nonce.count == nonceBytes
    }

    static func commitment(publicKey: Data, nonce: Data) -> Data {
        Data(SHA256.hash(data: Data("vision-captain-pair-commit-v2".utf8) + publicKey + nonce))
    }

    /// Everything both sides saw, in one fixed order.
    private static func transcript(headsetKey: Data, headsetNonce: Data, macKey: Data, macNonce: Data) -> Data {
        headsetKey + headsetNonce + macKey + macNonce
    }

    /// Six digits from both keys and both random numbers.
    static func code(headsetKey: Data, headsetNonce: Data, macKey: Data, macNonce: Data) -> String {
        let all = transcript(headsetKey: headsetKey, headsetNonce: headsetNonce, macKey: macKey, macNonce: macNonce)
        let digest = SHA256.hash(data: Data("vision-captain-pair-code-v2".utf8) + all)
        let number = digest.prefix(8).reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
        return String(format: "%06d", Int(number % 1_000_000))
    }

    /// The key that seals the long-term key on its way to the Vision Pro.
    /// Nil for a public key that can't be used.
    static func sealingKey(mine: Curve25519.KeyAgreement.PrivateKey, theirs: Data, headsetKey: Data, headsetNonce: Data, macKey: Data, macNonce: Data) -> SymmetricKey? {
        guard let peer = try? Curve25519.KeyAgreement.PublicKey(rawRepresentation: theirs),
              let shared = try? mine.sharedSecretFromKeyAgreement(with: peer) else { return nil }
        return shared.hkdfDerivedSymmetricKey(
            using: SHA256.self,
            salt: transcript(headsetKey: headsetKey, headsetNonce: headsetNonce, macKey: macKey, macNonce: macNonce),
            sharedInfo: Data("vision-captain-pair-seal-v2".utf8),
            outputByteCount: 32
        )
    }

    static func seal(_ longTermKey: Data, with key: SymmetricKey) -> Data? {
        try? ChaChaPoly.seal(longTermKey, using: key).combined
    }

    static func open(_ sealed: Data, with key: SymmetricKey) -> Data? {
        guard let box = try? ChaChaPoly.SealedBox(combined: sealed) else { return nil }
        return try? ChaChaPoly.open(box, using: key)
    }
}

/// Secrets for pairing, and names for keys.
enum PairingSecrets {
    /// The TLS identity while pairing. It isn't secret.
    static let pairingIdentity = "vision-captain-pair-v2"
    static let keyBytes = 32

    /// The key for the pairing connection's TLS. It is the same in every copy
    /// of the app and proves nothing: it only keeps the exchange from someone
    /// who just listens. What proves the two devices to each other is the code
    /// a person compares. See `PairingExchange`.
    static let pairingTransportKey: Data = {
        let derived = HKDF<SHA256>.deriveKey(
            inputKeyMaterial: SymmetricKey(data: Data("vision-captain-pairing-transport".utf8)),
            salt: Data("vision-captain-pair-v2".utf8),
            info: Data(),
            outputByteCount: keyBytes
        )
        return derived.withUnsafeBytes { Data($0) }
    }()

    static func generateLongTermKey() -> Data {
        SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
    }

    /// A public name for a long-term key, used as its TLS identity and Bonjour
    /// service name. It lets a headset find its Mac, and reveals nothing about the key.
    static func keyID(for key: Data) -> String {
        var input = Data("vision-hdmi-key-id".utf8)
        input.append(key)
        return SHA256.hash(data: input).prefix(8).map { String(format: "%02x", $0) }.joined()
    }
}
