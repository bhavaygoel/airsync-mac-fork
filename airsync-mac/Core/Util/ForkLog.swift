//
//  ForkLog.swift
//  airsync-mac
//
//  Fork: Bluetooth and connection-handover lines go to the macOS system log as well as stdout,
//  so they can be read afterwards without running the app from Terminal:
//    log show --last 30m --predicate 'subsystem == "com.bhavaygoel.airsync-fork"' --info
//  Only states and reasons go here: never keys, message contents or clipboard text.
//

import Foundation
import os

nonisolated enum ForkLog {
    static let subsystem = "com.bhavaygoel.airsync-fork"
    private static let bluetooth = Logger(subsystem: subsystem, category: "bluetooth")
    private static let linkLogger = Logger(subsystem: subsystem, category: "link")

    /// The Mac's Bluetooth link to the phone.
    static func ble(_ message: String) {
        print("[BLE] \(message)")
        bluetooth.notice("\(message, privacy: .public)")
    }

    /// Which link carries the phone (Wi-Fi, Bluetooth) and why it changes.
    static func link(_ message: String) {
        print("[link] \(message)")
        linkLogger.notice("\(message, privacy: .public)")
    }
}
