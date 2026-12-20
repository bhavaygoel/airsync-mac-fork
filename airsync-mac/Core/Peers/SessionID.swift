//
//  SessionID.swift
//  airsync-mac
//
//  Identifies one open WebSocket session without tying the device layer to a socket library.
//

import Foundation

struct SessionID: Hashable, CustomStringConvertible {
    private let raw: ObjectIdentifier

    /// Wraps the identity of the object that represents a session (a Swifter `WebSocketSession`
    /// in the app, any class instance in tests). The object itself is not retained.
    init(_ sessionObject: AnyObject) {
        raw = ObjectIdentifier(sessionObject)
    }

    init(_ identifier: ObjectIdentifier) {
        raw = identifier
    }

    var objectIdentifier: ObjectIdentifier { raw }

    var description: String { "session-\(UInt(bitPattern: raw.hashValue) % 100_000)" }
}
