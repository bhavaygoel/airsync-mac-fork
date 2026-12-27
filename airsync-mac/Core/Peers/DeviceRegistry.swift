//
//  DeviceRegistry.swift
//  airsync-mac
//
//  Thread-safe list of sessions that finished their handshake.
//

import Foundation

final class DeviceRegistry {
    private let lock = NSLock()
    private var devices: [SessionID: ConnectedDevice] = [:]

    /// Adds or replaces the entry for `device.session`. Returns the sessions of older entries for
    /// the same device id, which are stale (the device reconnected) and should be closed.
    @discardableResult
    func register(_ device: ConnectedDevice) -> [SessionID] {
        lock.lock()
        defer { lock.unlock() }
        var stale: [SessionID] = []
        if !device.descriptor.deviceId.isEmpty {
            stale = devices.values
                .filter { $0.session != device.session && $0.descriptor.deviceId == device.descriptor.deviceId }
                .map(\.session)
            stale.forEach { devices.removeValue(forKey: $0) }
        }
        if device.role == .primary {
            // Only one primary at a time.
            for (key, existing) in devices where existing.role == .primary && key != device.session {
                devices[key]?.role = .peer
            }
        }
        devices[device.session] = device
        return stale
    }

    /// Makes `session` the only primary; the old primary becomes a peer. Returns `false` when the
    /// session is unknown.
    @discardableResult
    func promote(_ session: SessionID) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard devices[session] != nil else { return false }
        for key in devices.keys where key != session {
            devices[key]?.role = .peer
        }
        devices[session]?.role = .primary
        return true
    }

    /// Stores a battery reading. Returns `false` when the session is unknown or nothing changed.
    @discardableResult
    func updateBattery(_ reading: BatteryReading, for session: SessionID) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard devices[session] != nil, devices[session]?.battery != reading else { return false }
        devices[session]?.battery = reading
        return true
    }

    @discardableResult
    func remove(_ session: SessionID) -> ConnectedDevice? {
        lock.lock()
        defer { lock.unlock() }
        return devices.removeValue(forKey: session)
    }

    func device(for session: SessionID) -> ConnectedDevice? {
        lock.lock()
        defer { lock.unlock() }
        return devices[session]
    }

    /// Every connected device, primary first, then by connection time.
    var all: [ConnectedDevice] {
        lock.lock()
        defer { lock.unlock() }
        return devices.values.sorted { lhs, rhs in
            if lhs.role != rhs.role { return lhs.role == .primary }
            if lhs.connectedAt != rhs.connectedAt { return lhs.connectedAt < rhs.connectedAt }
            return lhs.descriptor.name < rhs.descriptor.name
        }
    }

    /// Sessions of devices with `capability`, excluding `excluded`.
    func sessions(with capability: DeviceCapabilities, excluding excluded: SessionID? = nil) -> [SessionID] {
        all.filter { $0.session != excluded && $0.descriptor.capabilities.contains(capability) }
            .map(\.session)
    }

    func removeAll() {
        lock.lock()
        devices.removeAll()
        lock.unlock()
    }
}
