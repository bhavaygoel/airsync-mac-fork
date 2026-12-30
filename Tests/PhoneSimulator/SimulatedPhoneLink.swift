import Foundation
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif

/// The phone's side of the Wi-Fi handshake and messages, written from DOCUMENTATION.md section 22d
/// rather than from the Mac's code, so a mistake shared by both ends of a test can't hide.
public final class SimulatedPhoneLink {
    private static let name = "AirSync Wi-Fi v1"
    private let key: SymmetricKey
    private let phoneNonce: Data
    private var macNonce = Data()
    private var sendKey: SymmetricKey?
    private var receiveKey: SymmetricKey?
    private var sendCounter: UInt64 = 0
    private var receiveCounter: UInt64 = 0

    public init(key: Data, phoneNonce: Data = Data((0..<32).map { _ in UInt8.random(in: 0...255) })) {
        self.key = SymmetricKey(data: key)
        self.phoneNonce = phoneNonce
    }

    public var isSecured: Bool { sendKey != nil }

    /// Answers the Mac's hello with the phone's proof.
    public func proof(forHello text: String) -> String? {
        guard let hello = Data(base64Encoded: text), hello.count == 34, hello.prefix(2) == Data([0xA2, 0x01]) else { return nil }
        macNonce = Data(hello.dropFirst(2))
        return (Data([0xB2]) + phoneNonce + mac("phone")).base64EncodedString()
    }

    /// Checks the Mac's confirm and answers with the phone's OK, or nil when it's wrong.
    public func ok(forConfirm text: String) -> String? {
        guard Data(base64Encoded: text) == Data([0xA3]) + mac("mac") else { return nil }
        let keys = HKDF<SHA256>.deriveKey(inputKeyMaterial: key, salt: macNonce + phoneNonce,
                                          info: Data("\(Self.name) session".utf8), outputByteCount: 64)
            .withUnsafeBytes { Data($0) }
        receiveKey = SymmetricKey(data: keys.prefix(32))
        sendKey = SymmetricKey(data: keys.suffix(32))
        return Data([0x01]).base64EncodedString()
    }

    public func seal(_ message: Data) -> String? {
        guard let sendKey else { return nil }
        defer { sendCounter += 1 }
        guard let box = try? AES.GCM.seal(message, using: sendKey, nonce: nonce(sendCounter),
                                          authenticating: Data("\(Self.name) p2m websocket".utf8)) else { return nil }
        return (bytes(sendCounter) + box.ciphertext + box.tag).base64EncodedString()
    }

    public func open(_ text: String) -> Data? {
        guard let receiveKey, let frame = Data(base64Encoded: text), frame.count >= 24,
              frame.prefix(8) == bytes(receiveCounter),
              let box = try? AES.GCM.SealedBox(nonce: nonce(receiveCounter),
                                               ciphertext: frame.dropFirst(8).dropLast(16), tag: frame.suffix(16)),
              let message = try? AES.GCM.open(box, using: receiveKey,
                                              authenticating: Data("\(Self.name) m2p websocket".utf8)) else { return nil }
        receiveCounter += 1
        return message
    }

    private func mac(_ side: String) -> Data {
        let auth = HKDF<SHA256>.deriveKey(inputKeyMaterial: key, info: Data("\(Self.name) auth".utf8), outputByteCount: 32)
        return Data(HMAC<SHA256>.authenticationCode(for: Data("\(Self.name) \(side)".utf8) + macNonce + phoneNonce, using: auth))
    }

    private func bytes(_ counter: UInt64) -> Data {
        withUnsafeBytes(of: counter.bigEndian) { Data($0) }
    }

    private func nonce(_ counter: UInt64) -> AES.GCM.Nonce {
        try! AES.GCM.Nonce(data: Data(count: 4) + bytes(counter))
    }
}
