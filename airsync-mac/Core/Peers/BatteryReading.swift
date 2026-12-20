//
//  BatteryReading.swift
//  airsync-mac
//

import Foundation

/// A device's battery as reported in its `status` message.
struct BatteryReading: Equatable {
    /// 0 to 100.
    let level: Int
    let isCharging: Bool

    init(level: Int, isCharging: Bool) {
        self.level = min(max(level, 0), 100)
        self.isCharging = isCharging
    }

    /// Reads `data.battery` of a `status` message: `{"level": 52, "isCharging": false}`.
    init?(statusFields fields: [String: Any]) {
        guard let battery = fields["battery"] as? [String: Any],
              let level = (battery["level"] as? NSNumber)?.intValue,
              let isCharging = battery["isCharging"] as? Bool else { return nil }
        self.init(level: level, isCharging: isCharging)
    }
}
