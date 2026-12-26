//
//  FocusSync.swift
//  airsync-mac
//
//  Fork: keeps Focus on the Mac and Do Not Disturb on the phone together. macOS has no public way
//  for an app to read or set Focus, so:
//  - phone → Mac: the phone reports its Do Not Disturb; the Mac runs one of two shortcuts the user
//    makes, "AirSync Focus On" and "AirSync Focus Off" (each a "Set Focus" action).
//  - Mac → phone: the app offers a Shortcuts action, "Set Phone Do Not Disturb", for a Shortcuts
//    automation on the Mac ("When a Focus turns on/off", where macOS offers it) or a button.
//  Each side ignores a change that only echoes what it just asked for. Pure logic.
//

import Foundation

nonisolated enum FocusSync {
    static let stateType = "focusState"
    static let onShortcut = "AirSync Focus On"
    static let offShortcut = "AirSync Focus Off"

    static func shortcutName(on: Bool) -> String { on ? onShortcut : offShortcut }

    /// `{"type":"focusState","data":{"on":true}}` from the phone.
    static func phoneState(fields: [String: Any]) -> Bool? {
        fields["on"] as? Bool
    }

    /// Stops the phone's answer to the Mac's own request from running a shortcut back.
    struct EchoGuard {
        static let window: TimeInterval = 15
        private var lastSent: (on: Bool, at: Date)?

        mutating func noteSentToPhone(on: Bool, at now: Date) {
            lastSent = (on, now)
        }

        func shouldFollowPhone(on: Bool, at now: Date) -> Bool {
            guard let lastSent else { return true }
            return !(lastSent.on == on && now.timeIntervalSince(lastSent.at) < Self.window)
        }
    }
}
