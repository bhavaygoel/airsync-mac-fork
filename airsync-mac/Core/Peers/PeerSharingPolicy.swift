//
//  PeerSharingPolicy.swift
//  airsync-mac
//
//  Fork: what the Pad (or any clipboard peer) gets beyond the clipboard: the Mac's own state so it
//  can show the Mac's music, battery and volume, the Quick Share wake-up so it can receive files,
//  and the Mac controls it may send. Calls, mirroring and the phone's media stay with the main
//  device. Pure logic.
//

import Foundation

enum PeerSharingPolicy {
    /// Messages the Mac sends to the main device that peers get a copy of.
    static let copiedToPeers: Set<String> = ["status", "lockStatus", "macVolume", "startQuickShare"]

    /// Mac controls a peer may send (keys, volume, brightness, lock, Shortcuts, Mac music).
    static let controlsFromPeers: Set<String> = ["remoteControl", "macMediaControl", callControlRequestType]

    /// The main device's call events, copied to peers that declare `callAlerts`.
    static let callEventType = "call_event"

    /// A peer's Answer, Decline or End on a call alert; the Mac passes it to the main device.
    static let callControlRequestType = "callControlRequest"
    static let callActions: Set<String> = ["accept", "decline", "end"]

    /// The call action in a `callControlRequest`, or nil when it isn't one the Mac passes on.
    static func callAction(fields: [String: Any]) -> String? {
        guard let action = (fields["action"] as? String)?.lowercased(), callActions.contains(action) else { return nil }
        return action
    }
}
