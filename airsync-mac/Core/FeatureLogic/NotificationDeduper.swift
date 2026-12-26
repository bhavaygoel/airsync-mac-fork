//
//  NotificationDeduper.swift
//  airsync-mac
//
//  Fork: with notifications from the phone and the Pad, the same message often arrives from
//  both (a chat signed in on each). The first device's copy is shown; an identical one from
//  another device within two minutes is skipped. Updates from the same device always pass.
//  Pure logic.
//

import Foundation

struct NotificationDeduper {
    static let window: TimeInterval = 120

    private struct Seen {
        let source: String
        let at: Date
    }

    private var seen: [String: Seen] = [:]

    /// Whether to show this notification; records it when shown.
    mutating func admit(package: String, title: String, body: String, source: String, at now: Date) -> Bool {
        seen = seen.filter { now.timeIntervalSince($0.value.at) < Self.window }
        let key = "\(package)\u{1F}\(title)\u{1F}\(body)"
        if let previous = seen[key], previous.source != source {
            return false
        }
        seen[key] = Seen(source: source, at: now)
        return true
    }
}
