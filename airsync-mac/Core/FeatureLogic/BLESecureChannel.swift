//
//  BLESecureChannel.swift
//  airsync-mac
//
//  Fork: encryption for the Bluetooth LE link (DOCUMENTATION.md section 22b). Upstream sent a
//  fixed token and every message in the clear, so anyone nearby could read the clipboard and
//  notifications, and replay the token to pose as the Mac.
//
//  Both sides already share the 32-byte key from the QR code. A handshake with fresh random
//  values from both sides proves each side holds it (without sending it or anything derived from
//  it that can be replayed) and derives one key per direction for this connection. Every message
//  is then sealed with AES-256-GCM under a counter that must only go up, so a recorded message
//  can't be played back. Nothing is ever sent in the clear once this is in use.
//
//  Pure logic; the Mac app uses CryptoKit and the Linux tests use swift-crypto (same API).
//

import Foundation
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif

enum BLESecureChannel {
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

    static let protocolVersion: UInt8 = 2

    enum Direction: String {
        case macToPhone = "m2p"
        case phoneToMac = "p2m"
    }

    static func authKey(shared: SymmetricKey) -> SymmetricKey {
        HKDF<SHA256>.deriveKey(
            inputKeyMaterial: shared,
            info: Data("AirSync BLE v2 auth".utf8),
            outputByteCount: 32
        )
    }

    static func proofMAC(authKey: SymmetricKey, label: String, macNonce: Data, phoneNonce: Data) -> Data {
        var message = Data(label.utf8)
        message.append(macNonce)
        message.append(phoneNonce)
        return Data(HMAC<SHA256>.authenticationCode(for: message, using: authKey))
    }

    static let phoneLabel = "AirSync BLE v2 phone"
    static let macLabel = "AirSync BLE v2 mac"

    /// One key per direction for this connection.
    static func sessionKeys(shared: SymmetricKey, macNonce: Data, phoneNonce: Data) -> (macToPhone: SymmetricKey, phoneToMac: SymmetricKey) {
        let okm = HKDF<SHA256>.deriveKey(
            inputKeyMaterial: shared,
            salt: macNonce + phoneNonce,
            info: Data("AirSync BLE v2 session".utf8),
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

/// The Mac's side of the handshake. The Mac is the Bluetooth central, so it speaks first.
struct BLESecureHandshake {
    enum Outcome: Equatable {
        /// Send `confirm` to the phone; the session is ready once the phone answers resultOK.
        case confirm(Data)
        case rejected
    }

    private let shared: SymmetricKey
    private let macNonce: Data
    private(set) var session: BLESecureSession?

    /// - Parameter randomBytes: source of the Mac's random value (injectable for tests).
    init(sharedKey: SymmetricKey, randomBytes: (Int) -> Data = BLESecureHandshake.systemRandom) {
        self.shared = sharedKey
        self.macNonce = randomBytes(BLESecureChannel.nonceSize)
    }

    /// The first frame: tag, protocol version, the Mac's random value.
    var hello: Data {
        Data([BLESecureChannel.FrameTag.hello, BLESecureChannel.protocolVersion]) + macNonce
    }

    /// Checks the phone's proof. On success derives the session and returns the Mac's proof.
    mutating func receive(proof frame: Data) -> Outcome {
        let bytes = [UInt8](frame)
        let expectedLength = 1 + BLESecureChannel.nonceSize + BLESecureChannel.macSize
        guard bytes.count == expectedLength, bytes[0] == BLESecureChannel.FrameTag.proof else { return .rejected }
        let phoneNonce = Data(bytes[1...BLESecureChannel.nonceSize])
        let theirMAC = Data(bytes[(1 + BLESecureChannel.nonceSize)...])
        let authKey = BLESecureChannel.authKey(shared: shared)
        let expected = BLESecureChannel.proofMAC(authKey: authKey, label: BLESecureChannel.phoneLabel, macNonce: macNonce, phoneNonce: phoneNonce)
        guard BLESecureChannel.equal(expected, theirMAC) else { return .rejected }

        let keys = BLESecureChannel.sessionKeys(shared: shared, macNonce: macNonce, phoneNonce: phoneNonce)
        session = BLESecureSession(sendKey: keys.macToPhone, sendDirection: .macToPhone,
                                   receiveKey: keys.phoneToMac, receiveDirection: .phoneToMac)
        let ours = BLESecureChannel.proofMAC(authKey: authKey, label: BLESecureChannel.macLabel, macNonce: macNonce, phoneNonce: phoneNonce)
        return .confirm(Data([BLESecureChannel.FrameTag.confirm]) + ours)
    }

    static func systemRandom(_ count: Int) -> Data {
        let key = SymmetricKey(size: SymmetricKeySize(bitCount: count * 8))
        return key.withUnsafeBytes { Data($0) }
    }
}

/// Seals and opens the messages of one connection.
struct BLESecureSession {
    private let sendKey: SymmetricKey
    private let sendDirection: BLESecureChannel.Direction
    private let receiveKey: SymmetricKey
    private let receiveDirection: BLESecureChannel.Direction
    private var nextSendCounter: UInt64 = 0
    private var lastReceivedCounter: UInt64?

    init(sendKey: SymmetricKey, sendDirection: BLESecureChannel.Direction,
         receiveKey: SymmetricKey, receiveDirection: BLESecureChannel.Direction) {
        self.sendKey = sendKey
        self.sendDirection = sendDirection
        self.receiveKey = receiveKey
        self.receiveDirection = receiveDirection
    }

    /// `channel` is the characteristic the message travels on: a message can't be moved to
    /// another characteristic. Returns nil only if the counter is exhausted (reconnect).
    mutating func seal(_ plaintext: Data, channel: String) -> Data? {
        guard nextSendCounter < UInt64.max else { return nil }
        let counter = nextSendCounter
        guard let sealed = try? AES.GCM.seal(plaintext, using: sendKey,
                                             nonce: Self.nonce(counter),
                                             authenticating: Self.aad(sendDirection, channel)) else { return nil }
        nextSendCounter += 1
        return Self.counterBytes(counter) + sealed.ciphertext + sealed.tag
    }

    /// Nil when the frame is malformed, forged, for another characteristic, or a replay.
    mutating func open(_ frame: Data, channel: String) -> Data? {
        let bytes = [UInt8](frame)
        guard bytes.count >= BLESecureChannel.counterSize + 16 else { return nil }
        let counter = bytes.prefix(BLESecureChannel.counterSize).reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
        if let last = lastReceivedCounter, counter <= last { return nil }
        let body = Data(bytes[BLESecureChannel.counterSize...])
        guard let box = try? AES.GCM.SealedBox(nonce: Self.nonce(counter),
                                                ciphertext: body.dropLast(16),
                                                tag: body.suffix(16)),
              let plaintext = try? AES.GCM.open(box, using: receiveKey,
                                                authenticating: Self.aad(receiveDirection, channel)) else { return nil }
        lastReceivedCounter = counter
        return plaintext
    }

    private static func nonce(_ counter: UInt64) -> AES.GCM.Nonce {
        try! AES.GCM.Nonce(data: Data([0, 0, 0, 0]) + counterBytes(counter))
    }

    private static func counterBytes(_ counter: UInt64) -> Data {
        Data((0..<8).reversed().map { UInt8(truncatingIfNeeded: counter >> (UInt64($0) * 8)) })
    }

    private static func aad(_ direction: BLESecureChannel.Direction, _ channel: String) -> Data {
        Data("AirSync BLE v2 \(direction.rawValue) \(channel.lowercased())".utf8)
    }
}

/// The Mac's encryption state for one Bluetooth connection: the handshake while it runs, then
/// the session. Reset on every disconnect.
struct BLESecureLink {
    enum AuthStep: Equatable {
        /// Send this frame to the phone on the auth characteristic.
        case sendConfirm(Data)
        /// The phone accepted the Mac's proof; messages may flow.
        case authenticated
        /// Wrong key, a phone without Bluetooth encryption, or frames out of order: disconnect.
        case failed
        /// Not a handshake frame.
        case ignored
    }

    private var handshake: BLESecureHandshake?
    private var pending: BLESecureSession?
    private var session: BLESecureSession?

    var isEncrypted: Bool { session != nil }

    mutating func reset() {
        handshake = nil
        pending = nil
        session = nil
    }

    /// Starts a handshake and returns the hello frame. Any earlier state is dropped.
    mutating func begin(sharedKey: SymmetricKey, randomBytes: (Int) -> Data = BLESecureHandshake.systemRandom) -> Data {
        reset()
        let started = BLESecureHandshake(sharedKey: sharedKey, randomBytes: randomBytes)
        handshake = started
        return started.hello
    }

    mutating func receiveAuth(_ frame: Data) -> AuthStep {
        guard let tag = frame.first else { return .ignored }
        switch tag {
        case BLESecureChannel.FrameTag.proof:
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
        case BLESecureChannel.FrameTag.resultOK where frame.count == 1:
            guard let ready = pending else {
                reset()
                return .failed
            }
            session = ready
            pending = nil
            return .authenticated
        case BLESecureChannel.FrameTag.resultFailed where frame.count == 1:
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
