//
//  WiFiSecureLink.swift
//  airsync-mac
//
//  Fork: the Mac's encryption for one WebSocket connection (DOCUMENTATION.md section 22d). Every
//  text frame is base64: first the handshake of SecureChannel, then sealed messages. There is no
//  fallback to upstream's format, so an app without this handshake is refused with a reason.
//
//  Pure logic, no socket. Not thread-safe: the owner synchronizes.
//

import Foundation
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif

struct WiFiSecureLink {
    /// Why the Mac ends a connection. The code and reason go into the WebSocket close frame, which
    /// older phone apps also show ("Disconnected: …").
    enum Refusal: UInt16, Equatable {
        case outdatedApp = 4003
        case wrongKey = 4004
        case brokenMessage = 4005
        case handshakeTimeout = 4006

        var reason: String {
            switch self {
            case .outdatedApp: return "Update AirSync on this device"
            case .wrongKey: return "The pairing key doesn't match. Scan the Mac's QR code again"
            case .brokenMessage: return "A message was altered or repeated"
            case .handshakeTimeout: return "The secure handshake didn't finish"
            }
        }

        /// The payload of a WebSocket close frame: the code, then the reason.
        var closePayload: [UInt8] {
            [UInt8(rawValue >> 8), UInt8(rawValue & 0xFF)] + Array(reason.utf8)
        }
    }

    enum Event: Equatable {
        /// Send this frame to the device.
        case reply(String)
        /// The device proved it holds the key; from now on messages flow.
        case secured
        case message(Data)
        /// End the connection.
        case refused(Refusal)
    }

    /// Bound to every message, like the characteristic on Bluetooth.
    static let channel = "websocket"
    /// The longest handshake frame, a proof, in base64.
    private static let longestHandshakeText = (proofSize + 2) / 3 * 4
    private static let proofSize = 1 + SecureChannel.nonceSize + SecureChannel.macSize

    private var link = SecureLink(profile: .wifi)

    var isSecured: Bool { link.isEncrypted }

    /// Starts the handshake and returns the first frame to send.
    mutating func begin(sharedKey: SymmetricKey, randomBytes: (Int) -> Data = SecureHandshake.systemRandom) -> String {
        link.begin(sharedKey: sharedKey, randomBytes: randomBytes).base64EncodedString()
    }

    mutating func receive(_ text: String) -> Event {
        // Don't decode megabytes for a device that hasn't proven anything
        guard link.isEncrypted || text.utf8.count <= Self.longestHandshakeText else { return .refused(.outdatedApp) }
        let frame = Data(base64Encoded: text)
        if link.isEncrypted {
            guard let frame, let message = link.open(frame, channel: Self.channel) else { return .refused(.brokenMessage) }
            return .message(message)
        }
        guard let frame, Self.isHandshakeFrame(frame) else { return .refused(.outdatedApp) }
        switch link.receiveAuth(frame) {
        case .sendConfirm(let confirm): return .reply(confirm.base64EncodedString())
        case .authenticated: return .secured
        case .failed, .ignored: return .refused(.wrongKey)
        }
    }

    /// Nil until the connection is secured.
    mutating func seal(_ message: Data) -> String? {
        link.seal(message, channel: Self.channel)?.base64EncodedString()
    }

    /// Only the two shapes a device answers with. Anything else comes from an app without the
    /// handshake, whose messages start with 12 random bytes and are longer than these.
    private static func isHandshakeFrame(_ frame: Data) -> Bool {
        switch frame.first {
        case SecureChannel.FrameTag.proof:
            return frame.count == proofSize
        case SecureChannel.FrameTag.resultOK, SecureChannel.FrameTag.resultFailed:
            return frame.count == 1
        default:
            return false
        }
    }
}
