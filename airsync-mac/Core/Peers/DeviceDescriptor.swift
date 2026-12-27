//
//  DeviceDescriptor.swift
//  airsync-mac
//
//  A platform-neutral description of a device that connects to this Mac. Nothing here assumes
//  Android, so another client (for example a Windows app) can join by sending the same handshake.
//

import Foundation

/// The operating system a connected device runs, as reported in its handshake.
struct DevicePlatform: RawRepresentable, Hashable {
    let rawValue: String

    init(rawValue: String) {
        self.rawValue = rawValue.lowercased()
    }

    static let android = DevicePlatform(rawValue: "android")
    static let windows = DevicePlatform(rawValue: "windows")
    static let linux = DevicePlatform(rawValue: "linux")
}

/// What a connected device can do. Features check a capability instead of a platform.
struct DeviceCapabilities: OptionSet, Hashable {
    let rawValue: Int

    static let clipboardText = DeviceCapabilities(rawValue: 1 << 0)
    static let notifications = DeviceCapabilities(rawValue: 1 << 1)
    static let mirroring = DeviceCapabilities(rawValue: 1 << 2)
    static let calls = DeviceCapabilities(rawValue: 1 << 3)
    static let media = DeviceCapabilities(rawValue: 1 << 4)
    /// Can ring loudly, even on silent, when the Mac sends `findDevice`.
    static let findDevice = DeviceCapabilities(rawValue: 1 << 5)
    /// Sends and accepts `clipboardImage`.
    static let clipboardImage = DeviceCapabilities(rawValue: 1 << 6)
    /// Posts a notification with a keyword when the Mac asks, so a phone routine (Samsung Modes
    /// and Routines) can turn the hotspot on or off (fork).
    static let hotspotTrigger = DeviceCapabilities(rawValue: 1 << 7)
    /// Shows the main device's incoming calls with Answer and Decline (a tablet, say) (fork).
    static let callAlerts = DeviceCapabilities(rawValue: 1 << 8)
    /// Lists its newest photos and sends one in full when asked (fork).
    static let recentPhotos = DeviceCapabilities(rawValue: 1 << 9)
    /// Reports its Do Not Disturb and sets it when the Mac asks (fork).
    static let focusSync = DeviceCapabilities(rawValue: 1 << 10)
    /// Takes files sent over the AirSync connection (fork, DirectFiles.swift).
    static let directFiles = DeviceCapabilities(rawValue: 1 << 11)
    /// Accepts the Mac's Quick Share transfers by the pairing code the Mac announces (fork).
    static let quickSharePin = DeviceCapabilities(rawValue: 1 << 12)
    /// Carries a call's audio to the Mac (fork, CallAudio.swift).
    static let callAudio = DeviceCapabilities(rawValue: 1 << 13)
    /// Reports whether its hotspot is on (fork, PhoneHotspot.swift).
    static let hotspotState = DeviceCapabilities(rawValue: 1 << 14)

    /// Wire names used in the handshake's optional `capabilities` array.
    static let wireNames: [(name: String, capability: DeviceCapabilities)] = [
        ("clipboardText", .clipboardText),
        ("notifications", .notifications),
        ("mirroring", .mirroring),
        ("calls", .calls),
        ("media", .media),
        ("findDevice", .findDevice),
        ("clipboardImage", .clipboardImage),
        ("hotspotTrigger", .hotspotTrigger),
        ("callAlerts", .callAlerts),
        ("recentPhotos", .recentPhotos),
        ("focusSync", .focusSync),
        ("directFiles", .directFiles),
        ("quickSharePin", .quickSharePin),
        ("callAudio", .callAudio),
        ("hotspotState", .hotspotState),
    ]

    /// What a stock AirSync Android app supports. Used when a handshake lists no capabilities,
    /// which is every Android app released so far. Capabilities added by this fork (such as
    /// `findDevice`) are only assumed when a client lists them.
    static let stockAndroid: DeviceCapabilities = [.clipboardText, .notifications, .mirroring, .calls, .media]

    init(rawValue: Int) {
        self.rawValue = rawValue
    }

    init(wireNames names: [String]) {
        var result: DeviceCapabilities = []
        for name in names {
            if let match = Self.wireNames.first(where: { $0.name == name }) {
                result.insert(match.capability)
            }
        }
        self = result
    }

    var wireNames: [String] {
        Self.wireNames.filter { contains($0.capability) }.map(\.name)
    }
}

struct DeviceDescriptor: Equatable {
    /// Stable id the device sends in every handshake. Empty for very old clients.
    let deviceId: String
    let name: String
    let platform: DevicePlatform
    let appVersion: String
    let capabilities: DeviceCapabilities

    /// The address the device used to reach this Mac, used to prefer local-network sessions.
    let targetAddress: String
}

extension DeviceDescriptor {
    /// Reads the `data` object of a `device` handshake message.
    ///
    /// `platform` and `capabilities` are optional fields added by this fork. When they are
    /// missing the sender is a stock AirSync Android app, so Android defaults apply.
    init?(handshake fields: [String: Any]) {
        guard let name = fields["name"] as? String else { return nil }
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else { return nil }

        self.name = String(trimmedName.prefix(Self.maxNameLength))
        self.deviceId = (fields["id"] as? String) ?? ""
        self.appVersion = (fields["version"] as? String) ?? "unknown"
        self.targetAddress = ((fields["targetIpAddress"] as? String) ?? "")
            .trimmingCharacters(in: .whitespaces)

        if let platformName = fields["platform"] as? String, !platformName.isEmpty {
            self.platform = DevicePlatform(rawValue: platformName)
        } else {
            self.platform = .android
        }

        if let names = fields["capabilities"] as? [String] {
            self.capabilities = DeviceCapabilities(wireNames: names)
        } else {
            self.capabilities = .stockAndroid
        }
    }

    /// Device names come from the network, so cap their length before they reach the UI.
    static let maxNameLength = 64
}
