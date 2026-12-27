//
//  ConnectedDevicesSegmentView.swift
//  airsync-mac
//

import SwiftUI

/// Menu bar segment that appears once a second device joins as a clipboard peer, or when a
/// connected device can be rung.
struct ConnectedDevicesSegmentView: View {
    @ObservedObject private var server = WebSocketServer.shared

    private var isUseful: Bool {
        server.connectedDevices.contains { $0.role == .peer || $0.descriptor.capabilities.contains(.findDevice) }
    }

    var body: some View {
        if isUseful {
            ConnectedDevicesListView(devices: server.connectedDevices, actions: actions)
                .padding(12)
                .segmentStyle()
                .transition(.opacity)
        }
    }

    private var actions: ConnectedDeviceActions {
        ConnectedDeviceActions(
            sendClipboard: { device in
                MacClipboardSender.sendCurrentClipboard(to: device.session, name: device.descriptor.name)
            },
            sendCurrentTab: { device in
                CurrentTabSender.sendCurrentTab(to: .device(device.session, name: device.descriptor.name))
            },
            disconnectPeer: { device in
                server.disconnectPeer(device.session)
            },
            makeMain: { device in
                server.makeMainDevice(device.session)
            },
            ring: { device, on in
                _ = FindMyMacService.shared.ring(device, on: on)
            },
            addDevice: {
                AddDeviceWindow.shared.show()
            }
        )
    }
}
