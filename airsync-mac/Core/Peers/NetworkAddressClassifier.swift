//
//  NetworkAddressClassifier.swift
//  airsync-mac
//

import Foundation

/// Decides whether the address a device used to reach the Mac is local (home network or a USB
/// cable) rather than remote (VPN, mobile data). Local sessions may replace a device's older
/// session; remote ones may not.
enum NetworkAddressClassifier {
    static func isLocal(_ address: String) -> Bool {
        let ip = address.trimmingCharacters(in: .whitespaces).lowercased()
        // USB: the device connects to its own localhost, forwarded to the Mac by `adb reverse`.
        if ip.hasPrefix("127.") || ip == "::1" || ip == "localhost" { return true }
        if ip.hasPrefix("192.168.") || ip.hasPrefix("10.") { return true }
        if ip.hasPrefix("172.") {
            let parts = ip.split(separator: ".")
            if parts.count > 1, let second = Int(parts[1]), (16...31).contains(second) { return true }
        }
        return false
    }
}
