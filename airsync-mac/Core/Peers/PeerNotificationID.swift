//
//  PeerNotificationID.swift
//  airsync-mac
//
//  Fork: a peer's notification ids could collide with the main device's, so the Mac lists them
//  under an id that also names the device, and turns it back when it answers (dismiss, actions).
//

import Foundation

enum PeerNotificationID {
    private static let prefix = "peer|"

    static func compose(deviceKey: String, notificationID: String) -> String {
        "\(prefix)\(deviceKey.replacingOccurrences(of: "|", with: "_"))|\(notificationID)"
    }

    /// The device key and the device's own id, or nil for the main device's notifications.
    static func decompose(_ id: String) -> (deviceKey: String, notificationID: String)? {
        guard id.hasPrefix(prefix) else { return nil }
        let rest = id.dropFirst(prefix.count)
        guard let bar = rest.firstIndex(of: "|") else { return nil }
        let key = String(rest[..<bar])
        let nid = String(rest[rest.index(after: bar)...])
        guard !key.isEmpty, !nid.isEmpty else { return nil }
        return (key, nid)
    }

    /// A stable key for the device: its id, or its name for clients that send none.
    static func deviceKey(for device: DeviceDescriptor) -> String {
        device.deviceId.isEmpty ? "name:\(device.name)" : device.deviceId
    }
}
