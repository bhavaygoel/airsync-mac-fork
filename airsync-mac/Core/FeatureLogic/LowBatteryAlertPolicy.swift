//
//  LowBatteryAlertPolicy.swift
//  airsync-mac
//
//  Decides when to warn that a connected device's battery is low: once per discharge, when it
//  drops to the threshold while not charging. Pure logic.
//

import Foundation

final class LowBatteryAlertPolicy {
    let threshold: Int
    /// The warning re-arms once the device charges or climbs this far above the threshold, so a
    /// level hovering around the threshold doesn't warn again and again.
    let rearmMargin: Int
    private var warned: Set<String> = []

    init(threshold: Int = 20, rearmMargin: Int = 5) {
        self.threshold = threshold
        self.rearmMargin = rearmMargin
    }

    /// - Parameter deviceKey: a stable key for the device (its id, or its name for old clients).
    /// - Returns: `true` when a warning should be shown now.
    func shouldWarn(deviceKey: String, level: Int, isCharging: Bool) -> Bool {
        if isCharging || level >= threshold + rearmMargin {
            warned.remove(deviceKey)
            return false
        }
        guard level <= threshold, !warned.contains(deviceKey) else { return false }
        warned.insert(deviceKey)
        return true
    }

    /// Forget devices that are no longer connected, so a reconnect at low battery warns again.
    func keepOnly(deviceKeys: Set<String>) {
        warned.formIntersection(deviceKeys)
    }
}
