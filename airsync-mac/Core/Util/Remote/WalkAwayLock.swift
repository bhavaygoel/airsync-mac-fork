//
//  WalkAwayLock.swift
//  airsync-mac
//
//  Fork: locks the Mac when the phone walks away (off by default). It reads the Bluetooth signal of
//  the authenticated phone every few seconds and lets WalkAwayDetector decide. It only ever locks;
//  it never unlocks the Mac, because unlocking by proximity would let anyone holding the phone in.
//

import Foundation

final class WalkAwayLock {
    static let shared = WalkAwayLock()

    static let enabledKey = "walkAwayLockEnabled"
    static let distanceKey = "walkAwayLockDistance"
    private static let pollInterval: TimeInterval = 3

    private var detector = WalkAwayDetector(distance: .room)
    private var timer: Timer?

    var isEnabled: Bool { UserDefaults.standard.bool(forKey: Self.enabledKey) }

    var distance: WalkAwayDetector.Distance {
        WalkAwayDetector.Distance(rawValue: UserDefaults.standard.string(forKey: Self.distanceKey) ?? "") ?? .room
    }

    /// Starts or stops polling to match the setting. Call at launch and when the setting changes.
    func refresh() {
        timer?.invalidate()
        timer = nil
        detector = WalkAwayDetector(distance: distance)
        guard isEnabled else { return }
        timer = Timer.scheduledTimer(withTimeInterval: Self.pollInterval, repeats: true) { [weak self] _ in
            self?.tick()
        }
    }

    func record(rssi: Int) {
        guard isEnabled else { return }
        detector.record(rssi: rssi, at: Date())
    }

    private func tick() {
        BLECentralManager.shared.readSignalStrength()
        if detector.evaluate(at: Date(), screenLocked: ScreenLockMonitor.shared.isLocked) {
            print("[walk-away] Phone out of range; locking the Mac")
            MacRemoteManager.shared.lockScreen()
        }
    }
}
