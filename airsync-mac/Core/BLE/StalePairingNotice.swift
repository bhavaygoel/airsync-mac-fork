//
//  StalePairingNotice.swift
//  airsync-mac
//
//  Fork: tells the user, at most once an hour, that macOS holds a Bluetooth pairing the phone
//  has forgotten. Only the user can remove it, in System Settings › Bluetooth.
//

import Foundation

enum StalePairingNotice {
    private static let lastShownKey = "stalePairingNoticeShownAt"
    private static let interval: TimeInterval = 60 * 60

    static func report(deviceName: String?) {
        DispatchQueue.main.async {
            let name = deviceName?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false ? deviceName! : "your phone"
            print("[BLE] macOS has an old Bluetooth pairing with \(name) that the phone no longer has; forget it in System Settings › Bluetooth")
            let defaults = UserDefaults.standard
            let last = defaults.object(forKey: lastShownKey) as? Date ?? .distantPast
            guard Date().timeIntervalSince(last) > interval else { return }
            defaults.set(Date(), forKey: lastShownKey)
            AppState.shared.postNativeNotification(
                id: "stale-bluetooth-pairing",
                appName: "AirSync",
                title: "Bluetooth can't reach \(name)",
                body: "Your Mac still has an old Bluetooth pairing with \(name). Open System Settings › Bluetooth, choose Forget This Device for it, and AirSync connects again."
            )
        }
    }
}
