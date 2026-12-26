//
//  USBTunnelPlanner.swift
//  airsync-mac
//
//  Decides which USB-connected devices need an `adb reverse` tunnel so the device can reach the
//  Mac's sync server through the cable. Pure logic.
//

import Foundation

enum USBTunnelPlanner {
    struct Plan: Equatable {
        /// Serials to run `adb -s <serial> reverse tcp:<port> tcp:<port>` for.
        let open: [String]
        /// Serials that were unplugged: forget them so they get a fresh tunnel when replugged.
        let forget: [String]
    }

    /// - Parameters:
    ///   - pluggedIn: serials from `adb devices` (USB only; Wi-Fi ADB serials contain ':').
    ///   - tunneled: serials that already have a tunnel from this app session.
    static func plan(pluggedIn: [String], tunneled: Set<String>) -> Plan {
        let usable = Set(pluggedIn.filter(isUSBSerial))
        return Plan(open: usable.subtracting(tunneled).sorted(),
                    forget: tunneled.subtracting(usable).sorted())
    }

    /// USB serials are short and made of letters, digits, '-', '_' and '.'. Anything else (a
    /// Wi-Fi ADB address, a stray line of adb output) is not passed to adb.
    static func isUSBSerial(_ serial: String) -> Bool {
        guard !serial.isEmpty, serial.count <= 64 else { return false }
        return serial.unicodeScalars.allSatisfy { scalar in
            CharacterSet.alphanumerics.contains(scalar) && scalar.isASCII || "-_.".unicodeScalars.contains(scalar)
        }
    }

    static func reverseArguments(serial: String, port: UInt16) -> [String] {
        ["-s", serial, "reverse", "tcp:\(port)", "tcp:\(port)"]
    }
}
