//
//  PeerMessagePolicy.swift
//  airsync-mac
//

import Foundation

/// Which incoming message types the Mac accepts from which session.
///
/// The primary device may send anything. A peer only takes part in clipboard sync, so everything
/// else it sends (notifications, call events, status) is dropped and cannot change the Mac's
/// single-device state. A session that has not finished its handshake may only send `device`.
enum PeerMessagePolicy {
    static let handshakeType = "device"
    static let peerTypes: Set<String> = [handshakeType, ClipboardMessageCodec.messageType, "userDisconnected"]

    enum SenderKind: Equatable {
        case primary
        case peer
        case unidentified
    }

    static func accepts(_ type: String, from sender: SenderKind) -> Bool {
        switch sender {
        case .primary: return true
        case .peer: return peerTypes.contains(type)
        case .unidentified: return type == handshakeType
        }
    }
}
