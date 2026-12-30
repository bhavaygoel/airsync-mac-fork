//
//  ConnectedDevicesListView.swift
//  airsync-mac
//
//  Lists every device connected to this Mac with its role. Presentation only: it takes the
//  devices and a disconnect action, so it can be previewed and snapshot-tested without a server.
//

import SwiftUI

/// What the user can do with a device in the list. Grouped so the list stays presentation-only.
struct ConnectedDeviceActions {
    var sendClipboard: (ConnectedDevice) -> Void = { _ in }
    var sendCurrentTab: (ConnectedDevice) -> Void = { _ in }
    var disconnectPeer: (ConnectedDevice) -> Void = { _ in }
    var makeMain: (ConnectedDevice) -> Void = { _ in }
    var ring: (ConnectedDevice, _ on: Bool) -> Void = { _, _ in }
    /// Shows the pairing code again so another device can join.
    var addDevice: () -> Void = {}
}

struct ConnectedDevicesListView: View {
    let devices: [ConnectedDevice]
    let actions: ConnectedDeviceActions

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Connected devices")
                    .font(.headline)
                Spacer()
                Button(action: actions.addDevice) {
                    Image(systemName: "plus.circle")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Connect another device")
                .accessibilityLabel("Connect another device")
            }

            ForEach(devices) { device in
                ConnectedDeviceRow(device: device, actions: actions)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct ConnectedDeviceRow: View {
    let device: ConnectedDevice
    let actions: ConnectedDeviceActions

    private var syncsClipboard: Bool { device.descriptor.capabilities.contains(.clipboardText) }
    private var canRing: Bool { device.descriptor.capabilities.contains(.findDevice) }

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
                HStack(spacing: 4) {
                    Text(DevicePresentation.roleDescription(for: device.role))
                    if let route = device.route {
                        Text("·")
                            .accessibilityHidden(true)
                        Image(systemName: DevicePresentation.symbolName(for: route))
                            .accessibilityHidden(true)
                        Text(DevicePresentation.routeDescription(for: route))
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }

            Spacer(minLength: 8)

            if let battery = device.battery {
                BatteryBadge(reading: battery)
            }

            if canRing {
                Button { actions.ring(device, true) } label: {
                    Image(systemName: "bell.and.waves.left.and.right")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Ring \(device.descriptor.name) at full volume, even on silent")
                .accessibilityLabel("Ring \(device.descriptor.name)")
            }

            if syncsClipboard {
                Button { actions.sendClipboard(device) } label: {
                    Image(systemName: "paperplane")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Send the Mac clipboard to \(device.descriptor.name) only")
                .accessibilityLabel("Send clipboard to \(device.descriptor.name)")
            }

            if device.role == .peer {
                Button { actions.makeMain(device) } label: {
                    Image(systemName: "star.circle")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Make \(device.descriptor.name) the main device: notifications, calls and mirroring come from it")
                .accessibilityLabel("Make \(device.descriptor.name) the main device")

                Button { actions.disconnectPeer(device) } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Disconnect \(device.descriptor.name)")
                .accessibilityLabel("Disconnect \(device.descriptor.name)")
            }
        }
        .contextMenu {
            if syncsClipboard {
                Button("Send Clipboard to \(device.descriptor.name)") { actions.sendClipboard(device) }
                Button("Send Current Tab to \(device.descriptor.name)") { actions.sendCurrentTab(device) }
            }
            if canRing {
                Button("Ring \(device.descriptor.name)") { actions.ring(device, true) }
                Button("Stop Ringing") { actions.ring(device, false) }
            }
            if device.role == .peer {
                Divider()
                Button("Make Main Device") { actions.makeMain(device) }
                Button("Disconnect \(device.descriptor.name)") { actions.disconnectPeer(device) }
            }
        }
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

    static func routeDescription(for route: ConnectionRoute) -> String {
        switch route {
        case .localNetwork: return "Local Wi-Fi"
        case .vpn: return "VPN"
        case .usb: return "USB cable"
        case .bluetooth: return "Bluetooth"
        }
    }

    /// Longer wording for tooltips.
    static func routeHelp(for route: ConnectionRoute) -> String {
        switch route {
        case .localNetwork: return "Connected over your local network"
        case .vpn: return "Connected through a VPN such as WireGuard or Tailscale"
        case .usb: return "Connected over a USB cable"
        case .bluetooth: return "Connected over Bluetooth LE"
        }
    }

    static func symbolName(for route: ConnectionRoute) -> String {
        switch route {
        case .localNetwork: return "wifi"
        case .vpn: return "lock.shield"
        case .usb: return "cable.connector"
        case .bluetooth: return "antenna.radiowaves.left.and.right"
        }
    }

    static func roleDescription(for role: ConnectedDevice.Role) -> String {
        switch role {
        case .primary: return "Main device"
        case .peer: return "Clipboard, files and notifications"
        }
    }
}

#Preview {
    ConnectedDevicesListView(devices: ConnectedDevicesPreviewData.devices, actions: ConnectedDeviceActions())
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
            battery: BatteryReading(level: 76, isCharging: true),
            route: .localNetwork
        ),
        ConnectedDevice(
            session: SessionID(sessions[1]),
            descriptor: DeviceDescriptor(handshake: ["id": "pad7", "name": "Xiaomi Pad 7"])!,
            role: .peer,
            connectedAt: Date(),
            battery: BatteryReading(level: 18, isCharging: false),
            route: .vpn
        ),
    ]
}
