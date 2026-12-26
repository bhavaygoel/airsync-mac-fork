//
//  WalkAwayDetector.swift
//  airsync-mac
//
//  Fork: decides when the phone has walked away from the Mac, from Bluetooth signal strength.
//  Bluetooth readings jump around (a hand over the phone can drop 15 dB), so it only says
//  "lock" after the phone has looked far or been unseen for a while, judged on the median of
//  recent readings, and only once per time the user was at the Mac. It never unlocks anything.
//  Pure logic.
//

import Foundation

struct WalkAwayDetector {
    enum Distance: String, CaseIterable {
        /// Lock a few steps away.
        case near
        /// Lock when leaving the room (the default).
        case room
        /// Lock only when well away.
        case far

        /// Median signal below this counts as away (dBm).
        var threshold: Int {
            switch self {
            case .near: return -65
            case .room: return -75
            case .far: return -85
            }
        }
    }

    /// How long the phone must look away before locking.
    static let awayDuration: TimeInterval = 20
    /// Readings older than this are forgotten; no reading for this long counts as away.
    static let window: TimeInterval = 10

    private let distance: Distance
    private var readings: [(rssi: Int, at: Date)] = []
    private var lastSeen: Date?
    private var awaySince: Date?
    /// Armed while the user is at the Mac (unlocked, phone near). Disarmed after locking, so it
    /// locks once per walk away, not again and again while the user is gone.
    private var armed = false

    init(distance: Distance) {
        self.distance = distance
    }

    /// Records a reading. CoreBluetooth reports 127 when it has none; such readings are ignored.
    mutating func record(rssi: Int, at now: Date) {
        guard rssi < 0, rssi > -127 else { return }
        readings.append((rssi, now))
        lastSeen = now
        prune(now)
    }

    /// Call every few seconds. Returns true exactly when the Mac should lock now.
    mutating func evaluate(at now: Date, screenLocked: Bool) -> Bool {
        prune(now)
        if screenLocked {
            awaySince = nil
            armed = false
            return false
        }
        let away = isAway(at: now)
        if !away {
            awaySince = nil
            armed = true
            return false
        }
        guard armed else { return false }
        let since = awaySince ?? now
        awaySince = since
        if now.timeIntervalSince(since) >= Self.awayDuration {
            armed = false
            awaySince = nil
            return true
        }
        return false
    }

    private func isAway(at now: Date) -> Bool {
        guard let lastSeen, now.timeIntervalSince(lastSeen) < Self.window, !readings.isEmpty else { return true }
        let sorted = readings.map(\.rssi).sorted()
        let median = sorted[sorted.count / 2]
        return median < distance.threshold
    }

    private mutating func prune(_ now: Date) {
        readings.removeAll { now.timeIntervalSince($0.at) > Self.window }
    }
}
