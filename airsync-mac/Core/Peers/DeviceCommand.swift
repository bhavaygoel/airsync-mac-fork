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
    /// The Mac stopped ringing after the device asked "find my Mac" (Stop on the Mac, or the time
    /// limit), so the device can stop offering Stop. Apps that don't know it ignore it.
    case findMacStopped
    /// Ask the phone to post the notification its hotspot routine waits for (fork).
    case hotspot(on: Bool)
    /// Ask for the newest photos' thumbnails (fork, RecentPhotos.swift).
    case recentPhotos(limit: Int)
    /// Ask for one photo in full, by the id from the list.
    case photo(id: String)
    /// Turn the device's Do Not Disturb on or off (fork, FocusSync.swift).
    case focus(on: Bool)

    static let findMacStoppedType = "findMacStopped"
    static let hotspotType = "hotspotRequest"

    var message: Data? {
        switch self {
        case .findDevice(let ring):
            return try? JSONSerialization.data(withJSONObject: [
                "type": "findDevice",
                "data": ["action": ring ? "start" : "stop"],
            ])
        case .findMacStopped:
            return try? JSONSerialization.data(withJSONObject: [
                "type": Self.findMacStoppedType,
                "data": [String: Any](),
            ])
        case .hotspot(let on):
            return try? JSONSerialization.data(withJSONObject: [
                "type": Self.hotspotType,
                "data": ["action": on ? "on" : "off"],
            ])
        case .recentPhotos(let limit):
            return try? JSONSerialization.data(withJSONObject: [
                "type": "recentPhotosRequest",
                "data": ["limit": min(max(limit, 1), RecentPhotos.maxPhotos)],
            ])
        case .photo(let id):
            guard RecentPhotos.isValidID(id) else { return nil }
            return try? JSONSerialization.data(withJSONObject: ["type": "photoRequest", "data": ["id": id]])
        case .focus(let on):
            return try? JSONSerialization.data(withJSONObject: [
                "type": "focusRequest", "data": ["action": on ? "on" : "off"],
            ])
        }
    }

    /// The capability a device must declare for this command.
    var requiredCapability: DeviceCapabilities {
        switch self {
        case .findDevice: return .findDevice
        // Only the fork's apps send findMac, and they all declare findDevice.
        case .findMacStopped: return .findDevice
        case .hotspot: return .hotspotTrigger
        case .recentPhotos, .photo: return .recentPhotos
        case .focus: return .focusSync
        }
    }
}
