//
//  ConnectedDevice.swift
//  airsync-mac
//

import Foundation

/// A device whose session finished the handshake.
struct ConnectedDevice: Equatable, Identifiable {
    enum Role: String, Equatable {
        /// The device the rest of the app works with: notifications, calls, mirroring, ADB.
        case primary
        /// An extra device: clipboard, its notifications, Mac controls and files, but not calls,
        /// mirroring or ADB.
        case peer
    }

    let session: SessionID
    let descriptor: DeviceDescriptor
    var role: Role
    let connectedAt: Date
    /// Latest battery reading from the device's `status` messages, if any.
    var battery: BatteryReading? = nil
    /// How the device reaches the Mac, when its handshake said which address it dialled.
    var route: ConnectionRoute? = nil

    var id: SessionID { session }
}

nonisolated extension Sequence where Element == ConnectedDevice {
    /// The main device, if it can do `capability`.
    func mainDevice(with capability: DeviceCapabilities) -> ConnectedDevice? {
        first { $0.role == .primary && $0.descriptor.capabilities.contains(capability) }
    }
}
