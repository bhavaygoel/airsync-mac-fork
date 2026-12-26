//
//  NotificationPrivacy.swift
//  airsync-mac
//
//  Fork: keeps one-time codes and apps the user marks private off the Mac's screen until they
//  choose to look. Pure logic.
//

import Foundation

enum NotificationPrivacy {
    enum Mode: String, CaseIterable {
        /// Show everything, as upstream did.
        case show
        /// The banner says only which app it's from; the text shows after a click in AirSync.
        case hideUntilClicked
        /// No banner at all; the notification is listed in AirSync, hidden until clicked.
        case dontShow
    }

    enum Visibility: Equatable {
        case normal
        /// Banner without the text; hidden in the list until clicked.
        case hidden
        /// No banner; hidden in the list until clicked.
        case suppressed
    }

    static let modeKey = "sensitiveNotificationMode"
    static let privateAppsKey = "privateNotificationApps"
    static let defaultMode: Mode = .hideUntilClicked
    static let hiddenBannerBody = "Contents hidden. Open AirSync to show them."

    static func visibility(package: String, title: String, body: String,
                           privateApps: Set<String>, mode: Mode) -> Visibility {
        let sensitive = privateApps.contains(package)
            || VerificationCodeExtractor.extract(title: title, body: body) != nil
        guard sensitive else { return .normal }
        switch mode {
        case .show: return .normal
        case .hideUntilClicked: return .hidden
        case .dontShow: return .suppressed
        }
    }

    static func mode(from stored: String?) -> Mode {
        stored.flatMap(Mode.init(rawValue:)) ?? defaultMode
    }
}
