//
//  HotspotSegmentView.swift
//  airsync-mac
//
//  Fork: Hotspot On and Off buttons for the main device. The phone posts a notification with a
//  keyword (airsynchotspot / airsyncstophotspot) that a Samsung Modes and Routines routine
//  turns into the hotspot switch; the app itself never touches the hotspot. Works over Wi-Fi and
//  over the encrypted Bluetooth link, which is when it's most useful.
//

import SwiftUI

struct HotspotSegmentView: View {
    @ObservedObject private var server = WebSocketServer.shared
    @ObservedObject private var bluetooth = BLECentralManager.shared
    @ObservedObject private var appState = AppState.shared

    private var mainDevice: ConnectedDevice? {
        server.connectedDevices.first { $0.role == .primary && $0.descriptor.capabilities.contains(.hotspotTrigger) }
    }

    private var isAvailable: Bool { mainDevice != nil || bluetooth.supportsMessages }

    var body: some View {
        if isAvailable {
            HStack(spacing: 8) {
                Label("Hotspot", systemImage: "personalhotspot")
                    .font(.headline)
                Spacer()
                Button("Turn On") { send(on: true) }
                Button("Turn Off") { send(on: false) }
            }
            .help("Asks \(appState.device?.name ?? "your phone") to switch its hotspot, through a routine on the phone")
            .padding(12)
            .segmentStyle()
            .transition(.opacity)
        }
    }

    private func send(on: Bool) {
        HotspotRequester.request(on: on, to: mainDevice)
    }
}

enum HotspotRequester {
    /// Sends the request over the device's WebSocket session, or over Bluetooth when Wi-Fi is down.
    static func request(on: Bool, to device: ConnectedDevice?) {
        let server = WebSocketServer.shared
        if let device, server.peerHub.send(.hotspot(on: on), to: device.session) { return }
        if let message = MacToDeviceCommand.hotspot(on: on).message, server.sendOverBluetooth(message) { return }
        print("[hotspot] No connected device takes hotspot requests")
    }
}
