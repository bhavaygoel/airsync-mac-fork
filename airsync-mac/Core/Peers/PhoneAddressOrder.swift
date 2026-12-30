//
//  PhoneAddressOrder.swift
//  airsync-mac
//
//  Fork: orders the addresses a phone announced (mDNS, UDP) so the Mac tries the one on its own
//  network first. The phone announces its VPN address too (WireGuard), and the Mac took the first
//  address of an unordered set: on a shared hotspot it kept trying the tunnel address, found it
//  unreachable and stayed on Bluetooth. VPN addresses stay in the list, last, so syncing through
//  the tunnel still works away from home. Pure logic.
//

import Foundation

enum PhoneAddressOrder {
    /// `candidates` best first: same /24 as one of the Mac's ordinary interfaces, then same /16,
    /// then other addresses, then those that share a /24 with one of the Mac's tunnel interfaces.
    static func ordered(_ candidates: [String], macAdapters: [(name: String, address: String)]) -> [String] {
        let ordinary = macAdapters.filter { !VPNAddresses.isTunnelInterface($0.name) }.compactMap { octets($0.address) }
        let tunnel = macAdapters.filter { VPNAddresses.isTunnelInterface($0.name) }.compactMap { octets($0.address) }

        func rank(_ address: String) -> Int {
            guard let ip = octets(address) else { return 3 }
            if ordinary.contains(where: { $0.prefix(3) == ip.prefix(3) }) { return 0 }
            if tunnel.contains(where: { $0.prefix(3) == ip.prefix(3) }) { return 4 }
            if ordinary.contains(where: { $0.prefix(2) == ip.prefix(2) }) { return 1 }
            return 2
        }

        var seen = Set<String>()
        let unique = candidates.filter { seen.insert($0).inserted }
        return unique.enumerated()
            .sorted { lhs, rhs in
                let (a, b) = (rank(lhs.element), rank(rhs.element))
                return a != b ? a < b : lhs.offset < rhs.offset
            }
            .map(\.element)
    }

    private static func octets(_ text: String) -> [Int]? {
        let parts = text.trimmingCharacters(in: .whitespaces).split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return nil }
        let values = parts.compactMap { Int($0) }
        guard values.count == 4, values.allSatisfy({ (0...255).contains($0) }) else { return nil }
        return values
    }
}
