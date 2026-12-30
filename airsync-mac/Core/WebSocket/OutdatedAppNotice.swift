//
//  OutdatedAppNotice.swift
//  airsync-mac
//
//  Fork: tells the user, at most once an hour, that a phone or tablet with an older AirSync tried
//  to connect. It can't be named: the Mac no longer reads messages in the old format.
//

import Foundation

enum OutdatedAppNotice {
    private static let lastShownKey = "outdatedAppNoticeShownAt"
    private static let interval: TimeInterval = 60 * 60

    static func report() {
        DispatchQueue.main.async {
            let defaults = UserDefaults.standard
            let last = defaults.object(forKey: lastShownKey) as? Date ?? .distantPast
            guard Date().timeIntervalSince(last) > interval else { return }
            defaults.set(Date(), forKey: lastShownKey)
            AppState.shared.postNativeNotification(
                id: "outdated-android-app",
                appName: "AirSync",
                title: "Update AirSync on your phone or tablet",
                body: "A device with an older AirSync tried to connect. This Mac now needs the newer version, which protects Wi-Fi messages better. You don't need to pair again."
            )
        }
    }
}
