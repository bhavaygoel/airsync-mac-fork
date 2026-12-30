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
        if ip == "::1" || ip == "localhost" { return true }
        guard let ipv4 = IPv4Octets(ip) else { return false }
        return ipv4.isLoopback || ipv4.isPrivate
    }
}
