import Foundation
#if canImport(CryptoKit)
import CryptoKit
#endif

/// How messages are protected on the simulated wire.
protocol WireCipher {
    func seal(_ plaintext: Data) -> String?
    func open(_ wire: String) -> Data?
}

#if canImport(CryptoKit)
/// AES-256-GCM in the same layout as both apps: base64(nonce[12] || ciphertext || tag[16]).
/// Mirrors the Android app's CryptoUtil, which builds the layout by hand, rather than relying on
/// CryptoKit's `combined` helper, so a layout change on either side would fail these tests.
struct AESGCMCipher: WireCipher {
    let key: SymmetricKey

    init(base64Key: String) {
        key = SymmetricKey(data: Data(base64Encoded: base64Key)!)
    }

    static func randomKeyBase64() -> String {
        SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }.base64EncodedString()
    }

    func seal(_ plaintext: Data) -> String? {
        guard let box = try? AES.GCM.seal(plaintext, using: key, nonce: AES.GCM.Nonce()) else { return nil }
        var combined = Data(box.nonce)
        combined.append(box.ciphertext)
        combined.append(box.tag)
        return combined.base64EncodedString()
    }

    func open(_ wire: String) -> Data? {
        guard let combined = Data(base64Encoded: wire), combined.count >= 12 + 16 else { return nil }
        guard let nonce = try? AES.GCM.Nonce(data: combined.prefix(12)),
              let box = try? AES.GCM.SealedBox(nonce: nonce,
                                               ciphertext: combined.dropFirst(12).dropLast(16),
                                               tag: combined.suffix(16)) else { return nil }
        return try? AES.GCM.open(box, using: key)
    }
}
#endif

/// Used on Linux, where CryptoKit is not available. The crypto itself is covered by the
/// macOS run of the same tests.
struct PlainCipher: WireCipher {
    func seal(_ plaintext: Data) -> String? { String(data: plaintext, encoding: .utf8) }
    func open(_ wire: String) -> Data? { Data(wire.utf8) }
}

enum TestCiphers {
    /// The cipher both ends share in an integration test.
    static func shared() -> WireCipher {
        #if canImport(CryptoKit)
        return AESGCMCipher(base64Key: AESGCMCipher.randomKeyBase64())
        #else
        return PlainCipher()
        #endif
    }
}
