//
//  VPNAddresses.swift
//  airsync-mac
//
//  Picks the Mac's VPN addresses (WireGuard, Tailscale or any other tunnel) out of its network
//  adapters, for the QR code. The fork's Android app tries them after the home-network addresses,
//  so the phone reaches the Mac through the tunnel only when they aren't on the same network.
//  Pure logic.
//

import Foundation

enum VPNAddresses {
    /// The phone accepts at most this many; a Mac rarely has more than one or two tunnels.
    static let maxCount = 4

    /// Name of the QR code parameter: `?vpn=10.20.30.5,100.101.102.103`.
    static let qrParameterName = "vpn"

    /// Tunnel interfaces on macOS: WireGuard, Tailscale and most VPN apps use `utun`; IPsec and
    /// PPP VPNs use `ipsec` and `ppp`; some tools create `wg`, `tun` or `tap` interfaces.
    static func isTunnelInterface(_ name: String) -> Bool {
        ["utun", "ipsec", "ppp", "wg", "tun", "tap"].contains { prefix in
            name.hasPrefix(prefix) && name.dropFirst(prefix.count).allSatisfy(\.isNumber)
        }
    }

    /// Private (RFC 1918), shared (100.64.0.0/10, Tailscale) or unique-local IPv6 (fc00::/7).
    /// Never a public address: the sync port must not be offered to the whole internet.
    static func isVPNReachable(_ address: String) -> Bool {
        let ip = address.trimmingCharacters(in: .whitespaces)
        if let octets = ipv4Octets(ip) {
            let (a, b) = (octets[0], octets[1])
            return a == 10
                || (a == 172 && (16...31).contains(b))
                || (a == 192 && b == 168)
                || (a == 100 && (64...127).contains(b))
        }
        return isUniqueLocalIPv6(ip)
    }

    /// The VPN addresses among `adapters`, in adapter order, without duplicates.
    static func addresses(in adapters: [(name: String, address: String)]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for adapter in adapters where isTunnelInterface(adapter.name) && isVPNReachable(adapter.address) {
            let address = adapter.address.trimmingCharacters(in: .whitespaces).lowercased()
            if seen.insert(address).inserted { result.append(address) }
            if result.count == maxCount { break }
        }
        return result
    }

    /// `vpn=a,b` for the QR code, or nil when the Mac has no VPN address.
    static func qrParameter(_ addresses: [String]) -> String? {
        let usable = addresses.filter(isVPNReachable).prefix(maxCount)
        guard !usable.isEmpty else { return nil }
        return "\(qrParameterName)=\(usable.joined(separator: ","))"
    }

    // MARK: - Parsing

    private static func ipv4Octets(_ text: String) -> [Int]? {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return nil }
        var octets: [Int] = []
        for part in parts {
            guard (1...3).contains(part.count), part.allSatisfy(\.isASCII), part.allSatisfy(\.isNumber),
                  !(part.count > 1 && part.first == "0"), let value = Int(part), value <= 255 else { return nil }
            octets.append(value)
        }
        return octets
    }

    /// fc00::/7, decided on the whole first group ("fc::1" is 00fc::1, which is not unique-local).
    private static func isUniqueLocalIPv6(_ text: String) -> Bool {
        let address = text.split(separator: "%", maxSplits: 1).first.map(String.init) ?? text
        guard address.contains(":"), !address.hasPrefix(":") else { return false }
        let first = address.split(separator: ":", omittingEmptySubsequences: false)[0]
        guard first.count == 4, let value = UInt16(first, radix: 16) else { return false }
        return value & 0xFE00 == 0xFC00 && isWellFormedIPv6(address)
    }

    private static func isWellFormedIPv6(_ address: String) -> Bool {
        let gaps = address.components(separatedBy: "::").count - 1
        guard gaps <= 1, !address.contains(":::") else { return false }
        let groups = address.split(separator: ":", omittingEmptySubsequences: true)
        guard groups.allSatisfy({ (1...4).contains($0.count) && UInt16($0, radix: 16) != nil }) else { return false }
        return gaps == 1 ? groups.count <= 7 : groups.count == 8
    }
}
