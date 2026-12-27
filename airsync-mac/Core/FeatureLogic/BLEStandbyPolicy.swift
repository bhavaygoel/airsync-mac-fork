//
//  BLEStandbyPolicy.swift
//  airsync-mac
//
//  Fork: rules for the Bluetooth standby link. The Mac keeps the encrypted Bluetooth link to the
//  main phone open even while Wi-Fi works, so a lost Wi-Fi connection falls over to Bluetooth at
//  once instead of after a 25-second wait and a fresh scan.
//
//  Every device paired with this Mac (the phone, the Pad) holds the same pairing key, so passing
//  the Bluetooth handshake doesn't say which device it is. After the handshake the phone sends
//  its device id inside the encrypted channel ("bleIdentity"); the Mac keeps the link only when
//  that id is the main device's, as learnt from its Wi-Fi handshake. Pure logic.
//

import Foundation

nonisolated enum BLEStandbyPolicy {
    static let identityType = "bleIdentity"
    /// How long the Mac waits for the phone's id after the handshake.
    static let identityTimeout: TimeInterval = 10
    /// How long a device that turned out not to be the main phone is skipped while scanning.
    static let ignoreDuration: TimeInterval = 10 * 60
    /// How long the Mac waits before trying a device whose macOS pairing the device has
    /// forgotten; it keeps failing until the user removes it in System Settings › Bluetooth.
    static let stalePairingRetry: TimeInterval = 60

    enum Verdict: Equatable {
        case keep
        case drop
    }

    /// `expected` is the main device's id from its last Wi-Fi handshake, nil when none is known yet
    /// (then any paired device is kept). `reported` is the id the device sent over Bluetooth.
    static func verdict(expected: String?, reported: String?) -> Verdict {
        guard let expected, !expected.isEmpty else { return .keep }
        guard let reported, !reported.isEmpty else { return .drop }
        return expected == reported ? .keep : .drop
    }

    static func reportedID(fields: [String: Any]) -> String? {
        guard let id = fields["id"] as? String, !id.isEmpty, id.count <= 128 else { return nil }
        return id
    }

    /// Devices to skip while scanning, each until a time.
    struct IgnoreList {
        private var until: [String: Date] = [:]

        mutating func ignore(_ identifier: String, at now: Date, for duration: TimeInterval = BLEStandbyPolicy.ignoreDuration) {
            until[identifier] = now.addingTimeInterval(duration)
        }

        mutating func isIgnored(_ identifier: String, at now: Date) -> Bool {
            until = until.filter { $0.value > now }
            return until[identifier] != nil
        }
    }
}
