//
//  VerificationCodeClipboard.swift
//  airsync-mac
//
//  Copies a one-time code from a phone notification to the Mac clipboard, as a sensitive clip.
//

import Foundation

enum VerificationCodeClipboard {
    /// Same key as upstream pull request #303, so the setting carries over if upstream adds it.
    static let settingKey = "isOtpAutofillEnabled"

    static var isEnabled: Bool {
        UserDefaults.standard.object(forKey: settingKey) as? Bool ?? true
    }

    /// Call on the main thread when a notification from the primary device is new or changed.
    /// The code is written like any sensitive clip: this Mac only (no Universal Clipboard),
    /// marked concealed so clipboard history apps skip it, never shown in a notification, never
    /// sent to the other devices, and cleared after 90 seconds unless something else was copied.
    static func copyCodeIfPresent(title: String, body: String, into appState: AppState = .shared) {
        guard isEnabled, let code = VerificationCodeExtractor.extract(title: title, body: body) else { return }
        appState.updateClipboardFromAndroid(code, sensitive: true)
        print("[otp] Copied a \(code.count)-digit verification code to the Mac clipboard")
    }
}
