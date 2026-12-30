//
//  PeerHubDependencies.swift
//  airsync-mac
//
//  The narrow interfaces PeerHub needs from the rest of the app. Each one is small so the hub can
//  be tested with fakes and so a non-WebSocket transport could be added later.
//

import Foundation

/// Sends plaintext messages to one session. The implementation encrypts them.
protocol PeerTransport: AnyObject {
    @discardableResult
    func send(_ message: Data, to session: SessionID) -> Bool
    /// Closes a session from the Mac's side.
    func close(_ session: SessionID)
}

/// Owns the primary session and the single-device state the rest of the app uses.
protocol PrimarySessionController: AnyObject {
    var primarySession: SessionID? { get }
    /// Makes `session` the primary and runs the app's existing single-device handshake handling
    /// (device state, ADB, wallpaper and so on) with the raw handshake fields.
    func adoptPrimary(_ session: SessionID, handshake fields: [String: Any])
    /// Another connected device is about to become the primary, while the old one stays connected
    /// as a peer. Called before `adoptPrimary`, to end what belonged to the old one.
    func primaryWillChange()
}

/// Remembers which device the user made the main one, across reconnects and restarts.
protocol MainDevicePreference: AnyObject {
    /// The device's handshake id, or nil when there is none to prefer.
    var preferredDeviceID: String? { get set }
}

/// Builds the `macInfo` message every device waits for before it treats the link as connected.
protocol HandshakeReplyProvider: AnyObject {
    func handshakeReply() -> Data?
}

/// Writes clips that arrive from devices to the Mac's own clipboard.
protocol ClipboardSink: AnyObject {
    func applyClipboard(_ payload: ClipboardPayload, from device: DeviceDescriptor)
}

/// Logging that never receives clipboard text.
protocol PeerLogger: AnyObject {
    func log(_ message: String)
}

/// Notified when the set of connected devices changes, for the UI.
protocol ConnectedDevicesObserver: AnyObject {
    func connectedDevicesDidChange(_ devices: [ConnectedDevice])
}

/// Shows a peer's notifications on the Mac (fork). Without one, a peer's notifications are dropped.
protocol PeerNotificationSink: AnyObject {
    func applyPeerNotification(type: String, fields: [String: Any], from device: ConnectedDevice)
}
