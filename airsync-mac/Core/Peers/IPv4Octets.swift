//
//  IPv4Octets.swift
//  airsync-mac
//
//  Fork: one strict reader for IPv4 addresses and the ranges the app cares about, so every
//  feature agrees on what an address is. Pure logic.
//

import Foundation

nonisolated struct IPv4Octets: Hashable {
    let bytes: [UInt8]

    /// Four decimal numbers from 0 to 255 without leading zeros; nil for anything else.
    init?(_ text: String) {
        let parts = text.trimmingCharacters(in: .whitespaces).split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return nil }
        let values = parts.compactMap { part -> UInt8? in
            guard !part.isEmpty, part.allSatisfy({ $0.isASCII && $0.isNumber }),
                  part.count == 1 || part.first != "0" else { return nil }
            return UInt8(part)
        }
        guard values.count == 4 else { return nil }
        bytes = values
    }

    /// The network part: 3 numbers for a /24, 2 for a /16.
    func network(_ count: Int) -> [UInt8] { Array(bytes.prefix(count)) }

    var isLoopback: Bool { bytes[0] == 127 }

    /// RFC 1918: 10/8, 172.16/12 and 192.168/16.
    var isPrivate: Bool {
        bytes[0] == 10
            || (bytes[0] == 172 && (16...31).contains(bytes[1]))
            || (bytes[0] == 192 && bytes[1] == 168)
    }

    /// 100.64.0.0/10, which Tailscale hands out.
    var isSharedSpace: Bool { bytes[0] == 100 && (64...127).contains(bytes[1]) }
}
