//
//  ConnectionRoute.swift
//  airsync-mac
//
//  How a device reaches this Mac: the home network, a VPN tunnel (WireGuard, Tailscale), a USB
//  cable or Bluetooth LE. Shown next to each device so the user knows which path a sync takes.
//  Pure logic.
//

import Foundation

enum ConnectionRoute: String, Equatable, CaseIterable {
    case localNetwork
    case vpn
    case usb
    case bluetooth

    /// What `Device.ipAddress` holds for a session that runs over Bluetooth LE.
    static let bluetoothAddressMarker = "BLE"

    /// Classifies the Mac address a device used to connect (`targetIpAddress` in its handshake).
    ///
    /// - Parameters:
    ///   - targetAddress: the Mac address the device dialled.
    ///   - macTunnelAddresses: the Mac's own addresses on tunnel interfaces (see `VPNAddresses`).
    ///     A device that dialled one of them came through the tunnel, even when the tunnel uses
    ///     a private range such as 10.x that looks like a home network.
    /// - Returns: nil when the device sent no address, so the app shows nothing rather than guess.
    static func classify(targetAddress: String, macTunnelAddresses: [String]) -> ConnectionRoute? {
        let address = normalized(targetAddress)
        guard !address.isEmpty else { return nil }

        if address == bluetoothAddressMarker.lowercased() { return .bluetooth }
        // USB: the device dials its own localhost, which `adb reverse` forwards to the Mac.
        if address.hasPrefix("127.") || address == "::1" || address == "localhost" { return .usb }
        if macTunnelAddresses.contains(where: { normalized($0) == address }) { return .vpn }
        // Tailscale hands out 100.64.0.0/10 addresses; nothing else on a home network does.
        if isSharedAddressSpace(address) { return .vpn }
        return .localNetwork
    }

    /// Whether a session over this route may replace a device's older session (see
    /// `HandshakeResolver`): only routes that need the device to be near the Mac.
    var isLocal: Bool {
        switch self {
        case .localNetwork, .usb, .bluetooth: return true
        case .vpn: return false
        }
    }

    /// Lowercased, without brackets or an IPv6 zone (`[fe80::1%en0]` becomes `fe80::1`).
    private static func normalized(_ address: String) -> String {
        var value = address.trimmingCharacters(in: .whitespaces).lowercased()
        if value.hasPrefix("[") && value.hasSuffix("]") {
            value = String(value.dropFirst().dropLast())
        }
        if let zone = value.firstIndex(of: "%") {
            value = String(value[..<zone])
        }
        return value
    }

    private static func isSharedAddressSpace(_ address: String) -> Bool {
        let parts = address.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4, parts.allSatisfy({ UInt8($0) != nil }),
              let first = UInt8(parts[0]), let second = UInt8(parts[1]) else { return false }
        return first == 100 && (64...127).contains(second)
    }
}
