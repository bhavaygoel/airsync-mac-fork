//
//  PhoneHotspot.swift
//  airsync-mac
//
//  Fork: the phone's hotspot state (DOCUMENTATION.md section 30). The phone reports whether its
//  hotspot is on, and its own IPv4 addresses on it; the Mac shows a real switch and joins the
//  hotspot as soon as it starts. Joining uses the password macOS saved when the user joined the
//  hotspot once; AirSync stores none. Pure logic.
//

import Foundation

nonisolated enum PhoneHotspot {
    static let stateType = "hotspotState"
    /// How long after the Mac asked for the hotspot it joins it even while on other Wi-Fi.
    static let requestWindow: TimeInterval = 120
    static let maxSSIDBytes = 32

    struct Report: Equatable {
        let on: Bool
        let addresses: [String]
    }

    /// `{"type":"hotspotState","data":{"on":true,"addresses":["10.1.2.1"]}}` from the phone.
    static func report(fields: [String: Any]) -> Report? {
        guard let on = fields["on"] as? Bool else { return nil }
        let addresses = (fields["addresses"] as? [Any] ?? []).compactMap { $0 as? String }.filter(isIPv4).prefix(4)
        return Report(on: on, addresses: Array(addresses))
    }

    /// True when one of the Mac's IPv4 addresses is on the same /24 as one of the phone's
    /// hotspot addresses, so the Mac is already on the hotspot. Hotspots use a /24 or smaller.
    static func isOnHotspot(macAddresses: [String], phoneAddresses: [String]) -> Bool {
        let phoneNets = Set(phoneAddresses.compactMap(network24))
        guard !phoneNets.isEmpty else { return false }
        return macAddresses.contains { address in
            guard let net = network24(address) else { return false }
            return phoneNets.contains(net) && !phoneAddresses.contains(address)
        }
    }

    /// Whether the Mac should join now: the hotspot is on, the Mac isn't on it, a name is set,
    /// and either the Mac asked for it lately or (with auto-join on) the Mac has no Wi-Fi.
    static func shouldJoin(
        report: Report,
        macOnHotspot: Bool,
        macHasWiFi: Bool,
        requestedAt: Date?,
        now: Date,
        autoJoin: Bool,
        ssid: String
    ) -> Bool {
        guard report.on, !macOnHotspot, isValidSSID(ssid) else { return false }
        if let requestedAt, now.timeIntervalSince(requestedAt) >= 0, now.timeIntervalSince(requestedAt) < requestWindow {
            return true
        }
        return autoJoin && !macHasWiFi
    }

    /// A Wi-Fi name: 1 to 32 bytes, no control characters.
    static func isValidSSID(_ ssid: String) -> Bool {
        let bytes = ssid.utf8.count
        guard bytes > 0, bytes <= maxSSIDBytes else { return false }
        return !ssid.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) }
    }

    enum JoinResult: Equatable {
        case joined
        case notFoundYet
        case failed(String)
    }

    /// Reads what `networksetup -setairportnetwork` printed: nothing on success.
    static func joinResult(output: String) -> JoinResult {
        let text = output.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { return .joined }
        if text.localizedCaseInsensitiveContains("could not find network") { return .notFoundYet }
        return .failed(String(text.prefix(200)))
    }

    private static func network24(_ address: String) -> String? {
        guard isIPv4(address) else { return nil }
        return address.split(separator: ".").prefix(3).joined(separator: ".")
    }

    static func isIPv4(_ address: String) -> Bool {
        let parts = address.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return false }
        return parts.allSatisfy { part in
            guard !part.isEmpty, part.count <= 3, part.allSatisfy(\.isNumber), let value = Int(part) else { return false }
            return value <= 255
        }
    }
}
