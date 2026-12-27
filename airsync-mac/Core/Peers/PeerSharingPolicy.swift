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
    static let controlsFromPeers: Set<String> = ["remoteControl", "macMediaControl"]
}
