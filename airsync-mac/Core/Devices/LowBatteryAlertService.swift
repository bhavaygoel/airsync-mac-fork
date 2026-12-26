//
//  LowBatteryAlertService.swift
//  airsync-mac
//
//  Warns on the Mac when a clipboard peer (for example a tablet you forget to charge) runs low.
//  The main device is left out: it is usually the phone in your hand, which warns by itself.
//

import Foundation

enum DeviceAlertSettings {
    static let lowBatteryAlertsKey = "lowBatteryAlertsForOtherDevices"

    static var isLowBatteryAlertEnabled: Bool {
        UserDefaults.standard.object(forKey: lowBatteryAlertsKey) as? Bool ?? true
    }
}

final class LowBatteryAlertService {
    static let shared = LowBatteryAlertService()

    private let policy: LowBatteryAlertPolicy
    private let isEnabled: () -> Bool
    private let post: (_ id: String, _ title: String, _ body: String) -> Void

    init(
        policy: LowBatteryAlertPolicy = LowBatteryAlertPolicy(),
        isEnabled: @escaping () -> Bool = { DeviceAlertSettings.isLowBatteryAlertEnabled },
        post: @escaping (String, String, String) -> Void = { id, title, body in
            AppState.shared.postNativeNotification(id: id, appName: "AirSync", title: title, body: body)
        }
    ) {
        self.policy = policy
        self.isEnabled = isEnabled
        self.post = post
    }

    /// Call on the main thread whenever the connected devices change.
    func devicesChanged(_ devices: [ConnectedDevice]) {
        let peers = devices.filter { $0.role == .peer }
        policy.keepOnly(deviceKeys: Set(peers.map(Self.key)))
        guard isEnabled() else { return }

        for device in peers {
            guard let battery = device.battery,
                  policy.shouldWarn(deviceKey: Self.key(device), level: battery.level, isCharging: battery.isCharging)
            else { continue }
            post("low-battery-\(Self.key(device))",
                 "\(device.descriptor.name) battery is low",
                 "\(battery.level)% and not charging.")
        }
    }

    private static func key(_ device: ConnectedDevice) -> String {
        device.descriptor.deviceId.isEmpty ? device.descriptor.name : device.descriptor.deviceId
    }
}
