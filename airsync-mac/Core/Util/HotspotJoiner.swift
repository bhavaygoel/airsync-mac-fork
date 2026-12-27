//
//  HotspotJoiner.swift
//  airsync-mac
//
//  Fork: joins the phone's hotspot right away instead of waiting for macOS auto-join, which can
//  take a minute or more. It runs `networksetup -setairportnetwork <interface> <name>` with no
//  password, so macOS uses the password it saved when the user joined the hotspot once. AirSync
//  stores no password, and nothing goes through a shell (the name is a separate argument).
//

import Foundation
import CoreWLAN

nonisolated enum HotspotJoiner {
    /// A hotspot takes a few seconds to start sending its name, so look for it for a while.
    static let attempts = 10
    static let retryDelay: TimeInterval = 3

    static func interfaceName() -> String {
        CWWiFiClient.shared().interface()?.interfaceName ?? "en0"
    }

    /// True when the Mac's Wi-Fi is joined to some network (its link rate is above zero). This
    /// works without Location, which macOS asks for before it shows Wi-Fi names.
    static func isAssociated() -> Bool {
        (CWWiFiClient.shared().interface()?.transmitRate() ?? 0) > 0
    }

    /// The Mac's IPv4 addresses on all interfaces that are up.
    static func macIPv4Addresses() -> [String] {
        var result: [String] = []
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let first = head else { return [] }
        defer { freeifaddrs(head) }
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let entry = cursor {
            let flags = Int32(entry.pointee.ifa_flags)
            if let addr = entry.pointee.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET), flags & IFF_UP != 0 {
                var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                if getnameinfo(addr, socklen_t(addr.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                    result.append(String(cString: host))
                }
            }
            cursor = entry.pointee.ifa_next
        }
        return result
    }

    /// Tries to join until the Mac is on the hotspot, macOS can't find it after all attempts, or
    /// macOS refuses (for example because it has no saved password). Blocks; call off the main thread.
    static func join(ssid: String, phoneAddresses: [String]) {
        guard PhoneHotspot.isValidSSID(ssid) else { return }
        let iface = interfaceName()
        for attempt in 1...attempts {
            if PhoneHotspot.isOnHotspot(macAddresses: macIPv4Addresses(), phoneAddresses: phoneAddresses) {
                print("[hotspot] Mac is on the phone's hotspot")
                return
            }
            print("[hotspot] Joining the phone's hotspot (attempt \(attempt))")
            switch PhoneHotspot.joinResult(output: runNetworkSetup(["-setairportnetwork", iface, ssid])) {
            case .joined:
                print("[hotspot] Joined the phone's hotspot")
                return
            case .notFoundYet:
                Thread.sleep(forTimeInterval: retryDelay)
            case .failed(let message):
                print("[hotspot] macOS didn't join the hotspot: \(message). Join it once from the Wi-Fi menu so macOS saves its password.")
                return
            }
        }
        print("[hotspot] The phone's hotspot didn't show up in time")
    }

    private static func runNetworkSetup(_ arguments: [String]) -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/networksetup")
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        do {
            try process.run()
            process.waitUntilExit()
        } catch {
            return "Couldn't run networksetup: \(error.localizedDescription)"
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        return String(data: data, encoding: .utf8) ?? ""
    }
}
