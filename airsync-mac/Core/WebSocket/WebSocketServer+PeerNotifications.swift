//
//  WebSocketServer+PeerNotifications.swift
//  airsync-mac
//
//  Fork: notifications from every connected device, not only the main one. A peer's
//  notifications are listed under an id that names the device (PeerNotificationID), shown with
//  the device's name, and dismissals and actions go back to that device. The same message from
//  two devices is shown once (NotificationDeduper).
//

import Foundation
import UserNotifications

enum PeerNotificationSettings {
    static let enabledKey = "peerNotificationsEnabled"

    static var isEnabled: Bool {
        UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true
    }
}

/// Main-thread state shared by the main device's and the peers' notifications.
final class NotificationDeduplication {
    static let shared = NotificationDeduplication()

    private var deduper = NotificationDeduper()

    func admit(_ notification: Notification, source: String) -> Bool {
        deduper.admit(package: notification.package, title: notification.title, body: notification.body,
                      source: source, at: Date())
    }
}

/// Which session each peer's notifications go back to. Main thread only.
final class PeerNotificationRouter {
    static let shared = PeerNotificationRouter()

    private var sessions: [String: SessionID] = [:]

    func remember(_ session: SessionID, forDeviceKey key: String) {
        sessions[key] = session
    }

    func session(forDeviceKey key: String) -> SessionID? {
        sessions[key]
    }
}

final class PeerNotificationPresenter: PeerNotificationSink {
    private weak var server: WebSocketServer?

    init(server: WebSocketServer) {
        self.server = server
    }

    func applyPeerNotification(type: String, fields: [String: Any], from device: ConnectedDevice) {
        DispatchQueue.main.async { [weak self] in
            guard let server = self?.server, PeerNotificationSettings.isEnabled,
                  let deviceNid = fields["id"] as? String else { return }
            let key = PeerNotificationID.deviceKey(for: device.descriptor)
            let id = PeerNotificationID.compose(deviceKey: key, notificationID: deviceNid)
            PeerNotificationRouter.shared.remember(device.session, forDeviceKey: key)

            switch type {
            case "notification":
                guard let notif = server.makeNotification(from: fields, id: id, sourceDevice: device.descriptor.name),
                      NotificationDeduplication.shared.admit(notif, source: key) else { return }
                AppState.shared.addNotification(notif)
            case "notificationUpdate":
                let dismissed = (fields["action"] as? String)?.lowercased() == "dismiss" || fields["dismissed"] as? Bool == true
                guard dismissed else { return }
                if AppState.shared.notifications.contains(where: { $0.nid == id }) {
                    AppState.shared.removeNotificationById(id)
                }
                UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [id])
            default:
                break
            }
        }
    }
}

extension WebSocketServer {
    /// Sends a dismissal or an action for a peer's notification back to that device. Returns
    /// `false` for the main device's notifications, which take the usual path.
    func sendToNotificationSource(id: String, type: String, data: [String: Any]) -> Bool {
        guard let parts = PeerNotificationID.decompose(id) else { return false }
        guard let session = PeerNotificationRouter.shared.session(forDeviceKey: parts.deviceKey) else {
            print("[peers] The device of that notification is gone")
            return true
        }
        var fields = data
        fields["id"] = parts.notificationID
        guard let json = try? JSONSerialization.data(withJSONObject: ["type": type, "data": fields]) else { return true }
        sendData(json, toSession: session)
        return true
    }
}
