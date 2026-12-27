//
//  BluetoothMessagePolicy.swift
//  airsync-mac
//
//  Fork: which WebSocket-protocol messages travel over the encrypted Bluetooth link when Wi-Fi
//  is down (DOCUMENTATION.md section 22c). Pure logic.
//

import Foundation

enum BluetoothMessagePolicy {
    /// Largest message sent over Bluetooth LE, which moves a few kilobytes a second.
    static let maxMessageBytes = 32 * 1024

    /// What the Mac accepts from the main device over Bluetooth: everything a phone sends that
    /// fits, except the handshake (Bluetooth has its own) and images, icons and media browsing.
    static let receivable: Set<String> = [
        "notification", "notificationUpdate", "notificationActionResponse", "dismissalResponse",
        "call_event", "call_progress", "callControlResponse",
        "status", "lockStatus", "mediaControlResponse", "macMediaControl",
        "remoteControl", "userDisconnected", "clipboardUpdate", "findMac", "focusState",
    ]

    /// What the Mac never sends over Bluetooth: the Wi-Fi handshake reply, images, file lists.
    static let neverSent: Set<String> = [
        "macInfo", "clipboardImage", "appIcons", "browseLs", "recentPhotosRequest", "photoRequest",
        "fileOffer", "fileChunk", "fileDone", "fileCancel",
    ]

    static func mayReceive(type: String) -> Bool {
        receivable.contains(type)
    }

    /// Whether a message the Mac built may go over Bluetooth.
    static func maySend(_ message: Data) -> Bool {
        guard message.count <= maxMessageBytes, let type = type(of: message) else { return false }
        return !neverSent.contains(type)
    }

    static func type(of message: Data) -> String? {
        guard let object = try? JSONSerialization.jsonObject(with: message) as? [String: Any] else { return nil }
        return object["type"] as? String
    }
}
