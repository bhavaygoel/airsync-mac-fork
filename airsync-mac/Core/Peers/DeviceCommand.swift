//
//  DeviceCommand.swift
//  airsync-mac
//
//  Requests a connected device sends to the Mac, other than clipboard and status.
//

import Foundation

enum DeviceCommand: Equatable {
    /// The device is looking for this Mac: ring loudly (`true`) or stop (`false`).
    case findMac(ring: Bool)

    static let findMacType = "findMac"

    /// Parses a command message. Returns nil for unknown types or malformed data.
    init?(type: String, fields: [String: Any]) {
        switch type {
        case Self.findMacType:
            switch fields["action"] as? String {
            case "start": self = .findMac(ring: true)
            case "stop": self = .findMac(ring: false)
            default: return nil
            }
        default:
            return nil
        }
    }

    static let types: Set<String> = [findMacType]
}

/// Carries out device commands on the Mac.
protocol DeviceCommandHandler: AnyObject {
    func handle(_ command: DeviceCommand, from device: ConnectedDevice)
}

/// Messages the Mac sends to ask a device to do something.
enum MacToDeviceCommand {
    /// Ring the device at full volume, even on silent (`true`), or stop (`false`).
    case findDevice(ring: Bool)

    var message: Data? {
        switch self {
        case .findDevice(let ring):
            return try? JSONSerialization.data(withJSONObject: [
                "type": "findDevice",
                "data": ["action": ring ? "start" : "stop"],
            ])
        }
    }

    /// The capability a device must declare for this command.
    var requiredCapability: DeviceCapabilities {
        switch self {
        case .findDevice: return .findDevice
        }
    }
}
