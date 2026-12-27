//
//  WebSocketServer+VPN.swift
//  airsync-mac
//
//  Fork: the Mac's VPN addresses for the QR code (DOCUMENTATION.md section 21). The sync server
//  already listens on every interface, so nothing else changes on the Mac.
//

import Foundation

extension WebSocketServer {
    /// Addresses on tunnel interfaces (WireGuard, Tailscale...) that the phone may use away from home.
    func currentVPNAddresses() -> [String] {
        VPNAddresses.addresses(in: getAvailableNetworkAdapters())
    }

    /// How a device reaches the Mac, from the Mac address it dialled.
    func connectionRoute(forTargetAddress address: String) -> ConnectionRoute? {
        ConnectionRoute.classify(targetAddress: address, macTunnelAddresses: currentVPNAddresses())
    }
}
