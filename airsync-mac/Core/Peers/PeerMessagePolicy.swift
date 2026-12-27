//
//  PeerMessagePolicy.swift
//  airsync-mac
//

import Foundation

/// Which incoming message types the Mac accepts from which session.
///
/// The primary device may send anything. A peer takes part in clipboard sync, reports its battery
/// and (fork) shares its notifications; everything else it sends (call events, media) is dropped
/// and cannot change the Mac's single-device state. A session that has not finished its handshake may only send `device`.
enum PeerMessagePolicy {
    static let handshakeType = "device"
    static let statusType = "status"
    /// A peer's `status` is read for its battery only; the rest of it is ignored.
    static let peerTypes: Set<String> = Set([handshakeType, ClipboardMessageCodec.messageType,
                                             ClipboardImageCodec.messageType, "userDisconnected", statusType])
        .union(DeviceCommand.types)

    /// Notifications a peer may send too (fork): shown on the Mac next to the main device's, and
    /// answered back to the device they came from. Only from devices that declare notifications.
    static let peerNotificationTypes: Set<String> = ["notification", "notificationUpdate"]

    enum SenderKind: Equatable {
        case primary
        case peer
        case unidentified
    }

    static func accepts(_ type: String, from sender: SenderKind) -> Bool {
        switch sender {
        case .primary: return true
        case .peer:
            return peerTypes.contains(type) || peerNotificationTypes.contains(type)
                || PeerSharingPolicy.controlsFromPeers.contains(type)
        case .unidentified: return type == handshakeType
        }
    }
}
