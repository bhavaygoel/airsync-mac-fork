//
//  WakeUpSeal.swift
//  airsync-mac
//
//  Fork: seals the request that wakes a phone (DOCUMENTATION.md section 22e). It is sent outside
//  any connection, so the handshake of SecureChannel can't cover it. Upstream sent it in the
//  clear: anyone on the network could send one, and read the Mac's name and address from it.
//
//  Pure logic; the Mac app uses CryptoKit and the Linux tests use swift-crypto (same API).
//

import Foundation
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif

enum WakeUpSeal {
    private static let label = Data("AirSync wake-up v1".utf8)

    /// The request as it goes on the wire: `{"type":"wakeUpRequest","sealed":"<base64>"}`. The
    /// base64 holds 12 random bytes, then AES-256-GCM over the time in milliseconds (8 bytes,
    /// big-endian) and `details` as JSON. The phone takes each request once, and only while fresh.
    static func message(
        details: [String: Any],
        pairingKey: SymmetricKey,
        now: Date = Date(),
        nonce: AES.GCM.Nonce = AES.GCM.Nonce()
    ) -> Data? {
        guard let json = try? JSONSerialization.data(withJSONObject: details),
              let sealed = seal(json, pairingKey: pairingKey, now: now, nonce: nonce) else { return nil }
        return try? JSONSerialization.data(withJSONObject: ["type": "wakeUpRequest", "sealed": sealed.base64EncodedString()])
    }

    static func seal(_ details: Data, pairingKey: SymmetricKey, now: Date, nonce: AES.GCM.Nonce) -> Data? {
        // A key of its own, so nothing sealed here can be mistaken for a message on another link.
        let key = HKDF<SHA256>.deriveKey(inputKeyMaterial: pairingKey, info: label, outputByteCount: 32)
        var plain = withUnsafeBytes(of: UInt64(now.timeIntervalSince1970 * 1000).bigEndian) { Data($0) }
        plain.append(details)
        return try? AES.GCM.seal(plain, using: key, nonce: nonce, authenticating: label).combined
    }
}
