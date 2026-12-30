//
//  SecureChannel.swift
//  airsync-mac
//
//  Fork: encryption for both links between the Mac and a phone or tablet: Bluetooth LE
//  (DOCUMENTATION.md section 22b) and the Wi-Fi WebSocket (section 22d). Upstream sent a fixed
//  token and clear text over Bluetooth, and over Wi-Fi sealed every message with the same key
//  and no counter, so recorded messages could be played back.
//
//  Both sides already share the 32-byte key from the QR code. A handshake with fresh random
//  values from both sides proves each side holds it (without sending it or anything derived from
//  it that can be replayed) and derives one key per direction for this connection. Every message
//  is then sealed with AES-256-GCM under a counter, so a recorded message can't be played back,
//  in this connection or a later one. Nothing is ever sent in the clear once this is in use.
//
//  Pure logic; the Mac app uses CryptoKit and the Linux tests use swift-crypto (same API).
//

import Foundation
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif

/// What differs between the links that use the secure channel. The name goes into every key, proof
/// and message, so nothing recorded on one link means anything on the other.
struct SecureChannelProfile: Equatable {
    let name: String
    let version: UInt8
    /// Bluetooth may lose a message, so a counter may skip ahead there. A WebSocket never does,
    /// so a gap means somebody removed a message.
    let allowsGaps: Bool

    static let bluetooth = SecureChannelProfile(name: "AirSync BLE v2", version: 2, allowsGaps: true)
    static let wifi = SecureChannelProfile(name: "AirSync Wi-Fi v1", version: 1, allowsGaps: false)

    var phoneLabel: String { "\(name) phone" }
    var macLabel: String { "\(name) mac" }
}

enum SecureChannel {
    static let nonceSize = 32
    static let macSize = 32
    static let counterSize = 8

    enum FrameTag {
        static let hello: UInt8 = 0xA2
        static let proof: UInt8 = 0xB2
        static let confirm: UInt8 = 0xA3
        static let resultOK: UInt8 = 0x01
        static let resultFailed: UInt8 = 0x00
    }

    enum Direction: String {
        case macToPhone = "m2p"
        case phoneToMac = "p2m"
    }

    static func authKey(shared: SymmetricKey, profile: SecureChannelProfile) -> SymmetricKey {
        HKDF<SHA256>.deriveKey(
            inputKeyMaterial: shared,
            info: Data("\(profile.name) auth".utf8),
            outputByteCount: 32
        )
    }

    static func proofMAC(authKey: SymmetricKey, label: String, macNonce: Data, phoneNonce: Data) -> Data {
        var message = Data(label.utf8)
        message.append(macNonce)
        message.append(phoneNonce)
        return Data(HMAC<SHA256>.authenticationCode(for: message, using: authKey))
    }

    /// One key per direction for this connection.
    static func sessionKeys(
        shared: SymmetricKey,
        profile: SecureChannelProfile,
        macNonce: Data,
        phoneNonce: Data
    ) -> (macToPhone: SymmetricKey, phoneToMac: SymmetricKey) {
        let okm = HKDF<SHA256>.deriveKey(
            inputKeyMaterial: shared,
            salt: macNonce + phoneNonce,
            info: Data("\(profile.name) session".utf8),
            outputByteCount: 64
        )
        let bytes = okm.withUnsafeBytes { Data($0) }
        return (SymmetricKey(data: bytes.prefix(32)), SymmetricKey(data: bytes.suffix(32)))
    }

    /// Constant-time comparison for MACs.
    static func equal(_ a: Data, _ b: Data) -> Bool {
        guard a.count == b.count else { return false }
        var diff: UInt8 = 0
        for (x, y) in zip(a, b) { diff |= x ^ y }
        return diff == 0
    }
}

/// The Mac's side of the handshake. The Mac speaks first on both links.
struct SecureHandshake {
    enum Outcome: Equatable {
        /// Send `confirm` to the phone; the session is ready once the phone answers resultOK.
        case confirm(Data)
        case rejected
    }

    private let shared: SymmetricKey
    private let profile: SecureChannelProfile
    private let macNonce: Data
    private(set) var session: SecureSession?

    /// - Parameter randomBytes: source of the Mac's random value (injectable for tests).
    init(sharedKey: SymmetricKey, profile: SecureChannelProfile, randomBytes: (Int) -> Data = SecureHandshake.systemRandom) {
        self.shared = sharedKey
        self.profile = profile
        self.macNonce = randomBytes(SecureChannel.nonceSize)
    }

    /// The first frame: tag, protocol version, the Mac's random value.
    var hello: Data {
        Data([SecureChannel.FrameTag.hello, profile.version]) + macNonce
    }

    /// Checks the phone's proof. On success derives the session and returns the Mac's proof.
    mutating func receive(proof frame: Data) -> Outcome {
        let bytes = [UInt8](frame)
        let expectedLength = 1 + SecureChannel.nonceSize + SecureChannel.macSize
        guard bytes.count == expectedLength, bytes[0] == SecureChannel.FrameTag.proof else { return .rejected }
        let phoneNonce = Data(bytes[1...SecureChannel.nonceSize])
        let theirMAC = Data(bytes[(1 + SecureChannel.nonceSize)...])
        let authKey = SecureChannel.authKey(shared: shared, profile: profile)
        let expected = SecureChannel.proofMAC(authKey: authKey, label: profile.phoneLabel, macNonce: macNonce, phoneNonce: phoneNonce)
        guard SecureChannel.equal(expected, theirMAC) else { return .rejected }

        let keys = SecureChannel.sessionKeys(shared: shared, profile: profile, macNonce: macNonce, phoneNonce: phoneNonce)
        session = SecureSession(profile: profile,
                                sendKey: keys.macToPhone, sendDirection: .macToPhone,
                                receiveKey: keys.phoneToMac, receiveDirection: .phoneToMac)
        let ours = SecureChannel.proofMAC(authKey: authKey, label: profile.macLabel, macNonce: macNonce, phoneNonce: phoneNonce)
        return .confirm(Data([SecureChannel.FrameTag.confirm]) + ours)
    }

    static func systemRandom(_ count: Int) -> Data {
        let key = SymmetricKey(size: SymmetricKeySize(bitCount: count * 8))
        return key.withUnsafeBytes { Data($0) }
    }
}

/// Seals and opens the messages of one connection.
struct SecureSession {
    private let profile: SecureChannelProfile
    private let sendKey: SymmetricKey
    private let sendDirection: SecureChannel.Direction
    private let receiveKey: SymmetricKey
    private let receiveDirection: SecureChannel.Direction
    private var nextSendCounter: UInt64 = 0
    private var lastReceivedCounter: UInt64?

    init(profile: SecureChannelProfile,
         sendKey: SymmetricKey, sendDirection: SecureChannel.Direction,
         receiveKey: SymmetricKey, receiveDirection: SecureChannel.Direction) {
        self.profile = profile
        self.sendKey = sendKey
        self.sendDirection = sendDirection
        self.receiveKey = receiveKey
        self.receiveDirection = receiveDirection
    }

    /// `channel` is where the message travels (the Bluetooth characteristic, or the WebSocket): a
    /// message can't be moved to another one. Returns nil only if the counter is exhausted (reconnect).
    mutating func seal(_ plaintext: Data, channel: String) -> Data? {
        guard nextSendCounter < UInt64.max else { return nil }
        let counter = nextSendCounter
        guard let sealed = try? AES.GCM.seal(plaintext, using: sendKey,
                                             nonce: Self.nonce(counter),
                                             authenticating: aad(sendDirection, channel)) else { return nil }
        nextSendCounter += 1
        return Self.counterBytes(counter) + sealed.ciphertext + sealed.tag
    }

    /// Nil when the frame is malformed, forged, for another channel or a replay, or when one before
    /// it is missing on a link that doesn't lose messages.
    mutating func open(_ frame: Data, channel: String) -> Data? {
        let bytes = [UInt8](frame)
        guard bytes.count >= SecureChannel.counterSize + 16 else { return nil }
        let counter = bytes.prefix(SecureChannel.counterSize).reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
        guard isAcceptable(counter) else { return nil }
        let body = Data(bytes[SecureChannel.counterSize...])
        guard let box = try? AES.GCM.SealedBox(nonce: Self.nonce(counter),
                                                ciphertext: body.dropLast(16),
                                                tag: body.suffix(16)),
              let plaintext = try? AES.GCM.open(box, using: receiveKey,
                                                authenticating: aad(receiveDirection, channel)) else { return nil }
        lastReceivedCounter = counter
        return plaintext
    }

    private func isAcceptable(_ counter: UInt64) -> Bool {
        guard let last = lastReceivedCounter else { return profile.allowsGaps || counter == 0 }
        return profile.allowsGaps ? counter > last : counter == last &+ 1
    }

    private static func nonce(_ counter: UInt64) -> AES.GCM.Nonce {
        try! AES.GCM.Nonce(data: Data([0, 0, 0, 0]) + counterBytes(counter))
    }

    private static func counterBytes(_ counter: UInt64) -> Data {
        Data((0..<8).reversed().map { UInt8(truncatingIfNeeded: counter >> (UInt64($0) * 8)) })
    }

    private func aad(_ direction: SecureChannel.Direction, _ channel: String) -> Data {
        Data("\(profile.name) \(direction.rawValue) \(channel.lowercased())".utf8)
    }
}

/// The Mac's encryption state for one connection: the handshake while it runs, then the session.
/// Reset on every disconnect.
struct SecureLink {
    enum AuthStep: Equatable {
        /// Send this frame to the phone.
        case sendConfirm(Data)
        /// The phone accepted the Mac's proof; messages may flow.
        case authenticated
        /// Wrong key, a phone without this encryption, or frames out of order: disconnect.
        case failed
        /// Not a handshake frame.
        case ignored
    }

    private let profile: SecureChannelProfile
    private var handshake: SecureHandshake?
    private var pending: SecureSession?
    private var session: SecureSession?

    init(profile: SecureChannelProfile) {
        self.profile = profile
    }

    var isEncrypted: Bool { session != nil }

    mutating func reset() {
        handshake = nil
        pending = nil
        session = nil
    }

    /// Starts a handshake and returns the hello frame. Any earlier state is dropped.
    mutating func begin(sharedKey: SymmetricKey, randomBytes: (Int) -> Data = SecureHandshake.systemRandom) -> Data {
        reset()
        let started = SecureHandshake(sharedKey: sharedKey, profile: profile, randomBytes: randomBytes)
        handshake = started
        return started.hello
    }

    mutating func receiveAuth(_ frame: Data) -> AuthStep {
        guard let tag = frame.first else { return .ignored }
        switch tag {
        case SecureChannel.FrameTag.proof:
            guard var running = handshake, pending == nil, session == nil else {
                reset()
                return .failed
            }
            switch running.receive(proof: frame) {
            case .confirm(let confirm):
                pending = running.session
                handshake = nil
                return .sendConfirm(confirm)
            case .rejected:
                reset()
                return .failed
            }
        case SecureChannel.FrameTag.resultOK where frame.count == 1:
            guard let ready = pending else {
                reset()
                return .failed
            }
            session = ready
            pending = nil
            return .authenticated
        case SecureChannel.FrameTag.resultFailed where frame.count == 1:
            reset()
            return .failed
        default:
            return .ignored
        }
    }

    mutating func seal(_ message: Data, channel: String) -> Data? {
        guard var current = session else { return nil }
        let sealed = current.seal(message, channel: channel)
        session = current
        return sealed
    }

    mutating func open(_ frame: Data, channel: String) -> Data? {
        guard var current = session else { return nil }
        let opened = current.open(frame, channel: channel)
        session = current
        return opened
    }
}
