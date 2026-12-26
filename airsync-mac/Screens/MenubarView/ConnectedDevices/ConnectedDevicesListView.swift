//
//  ConnectedDevicesListView.swift
//  airsync-mac
//
//  Lists every device connected to this Mac with its role. Presentation only: it takes the
//  devices and a disconnect action, so it can be previewed and snapshot-tested without a server.
//

import SwiftUI

struct ConnectedDevicesListView: View {
    let devices: [ConnectedDevice]
    let onDisconnectPeer: (SessionID) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Connected devices")
                .font(.headline)

            ForEach(devices) { device in
                ConnectedDeviceRow(device: device) {
                    onDisconnectPeer(device.session)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct ConnectedDeviceRow: View {
    let device: ConnectedDevice
    let onDisconnect: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: DevicePresentation.symbolName(for: device.descriptor.platform))
                .font(.title3)
                .frame(width: 24)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(device.descriptor.name)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Text(DevicePresentation.roleDescription(for: device.role))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 8)

            if let battery = device.battery {
                BatteryBadge(reading: battery)
            }

            if device.role == .peer {
                Button(action: onDisconnect) {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Disconnect \(device.descriptor.name)")
                .accessibilityLabel("Disconnect \(device.descriptor.name)")
            }
        }
        .accessibilityElement(children: .combine)
    }
}

struct BatteryBadge: View {
    let reading: BatteryReading

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: DevicePresentation.batterySymbolName(for: reading))
                .foregroundStyle(DevicePresentation.isLow(reading) ? Color.red : Color.secondary)
            Text("\(reading.level)%")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Battery \(reading.level) percent\(reading.isCharging ? ", charging" : "")")
    }
}

/// Text and icons for devices, kept apart from the views so they stay consistent.
enum DevicePresentation {
    static func symbolName(for platform: DevicePlatform) -> String {
        switch platform {
        case .android: return "smartphone"
        case .windows, .linux: return "desktopcomputer"
        default: return "display"
        }
    }

    static func batterySymbolName(for reading: BatteryReading) -> String {
        if reading.isCharging { return "battery.100percent.bolt" }
        switch reading.level {
        case ..<13: return "battery.0percent"
        case ..<38: return "battery.25percent"
        case ..<63: return "battery.50percent"
        case ..<88: return "battery.75percent"
        default: return "battery.100percent"
        }
    }

    static func isLow(_ reading: BatteryReading) -> Bool {
        !reading.isCharging && reading.level <= 20
    }

    static func roleDescription(for role: ConnectedDevice.Role) -> String {
        switch role {
        case .primary: return "Main device"
        case .peer: return "Clipboard sync only"
        }
    }
}

#Preview {
    ConnectedDevicesListView(devices: ConnectedDevicesPreviewData.devices, onDisconnectPeer: { _ in })
        .padding()
        .frame(width: 360)
}

enum ConnectedDevicesPreviewData {
    private final class PreviewSession {}
    private static let sessions = [PreviewSession(), PreviewSession()]

    static let devices: [ConnectedDevice] = [
        ConnectedDevice(
            session: SessionID(sessions[0]),
            descriptor: DeviceDescriptor(handshake: ["id": "s24", "name": "Galaxy S24"])!,
            role: .primary,
            connectedAt: Date(),
            battery: BatteryReading(level: 76, isCharging: true)
        ),
        ConnectedDevice(
            session: SessionID(sessions[1]),
            descriptor: DeviceDescriptor(handshake: ["id": "pad7", "name": "Xiaomi Pad 7"])!,
            role: .peer,
            connectedAt: Date(),
            battery: BatteryReading(level: 18, isCharging: false)
        ),
    ]
}
