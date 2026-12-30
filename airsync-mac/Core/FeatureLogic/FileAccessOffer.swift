//
//  FileAccessOffer.swift
//  airsync-mac
//
//  Fork: how the Mac reaches the phone's files for one connection (DOCUMENTATION.md section 35).
//  The phone sends a new secret inside every sealed handshake and answers only paths that start
//  with it; upstream's file server answered anyone on the network.
//

import Foundation

nonisolated struct FileAccessOffer: Equatable {
    let port: Int
    let secret: String

    /// The offer in a `device` handshake, or nil when there is none or it makes no sense.
    init?(handshake fields: [String: Any]) {
        guard let offer = fields["fileAccess"] as? [String: Any],
              let port = offer["port"] as? Int, (1...65_535).contains(port),
              let secret = offer["secret"] as? String,
              secret.utf8.count == 64, secret.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) })
        else { return nil }
        self.port = port
        self.secret = secret
    }

    /// The address to mount. It holds the secret, so it is never logged.
    func url(host: String) -> String {
        "http://\(host):\(port)/\(secret)/"
    }
}
