//
//  SystemNotificationTracker.swift
//  airsync-mac
//
//  Fork: decides which phone notifications the user dismissed in macOS, so AirSync removes
//  them from its list (and, with dismissal sync on, from the phone) only then.
//
//  Upstream removed every listed notification that macOS didn't show as delivered. Many are
//  never posted to macOS: everything while Mute is on, apps set to Silent on the Mac, codes
//  and private apps set to Don't show. Those vanished from the list within 15 s and could be
//  dismissed on the phone too. Turning Mute on, which clears macOS's banners, did the same.
//
//  Here a notification counts as dismissed only if AirSync posted it, macOS was later seen
//  showing it, and it is now gone while still in the list. Pure logic.
//

import Foundation

struct SystemNotificationTracker {
    /// Posted to macOS, not yet seen in its delivered list.
    private(set) var posted: Set<String> = []
    /// Seen in macOS's delivered list since it was posted.
    private(set) var shown: Set<String> = []

    /// AirSync posted this notification to macOS (again, if it was updated).
    mutating func didPost(_ id: String) {
        posted.insert(id)
    }

    /// AirSync removed it itself (from the list or from macOS), so its absence means nothing.
    mutating func forget(_ id: String) {
        posted.remove(id)
        shown.remove(id)
    }

    /// AirSync cleared macOS's notifications itself, for example when Mute turns on.
    mutating func forgetAll() {
        posted.removeAll()
        shown.removeAll()
    }

    /// The notifications the user dismissed in macOS since the last check.
    /// - Parameters:
    ///   - delivered: ids macOS shows as delivered now.
    ///   - listed: ids in AirSync's list now.
    mutating func dismissedByUser(delivered: Set<String>, listed: Set<String>) -> Set<String> {
        // Items no longer listed need no tracking.
        posted.formIntersection(listed)
        shown.formIntersection(listed)

        let nowShown = posted.intersection(delivered)
        shown.formUnion(nowShown)
        posted.subtract(nowShown)

        // One posted again (an update) is missing for a moment until macOS shows the new one.
        let dismissed = shown.subtracting(delivered).subtracting(posted)
        shown.subtract(dismissed)
        return dismissed
    }
}
