//
//  ConnectedDevicesSegmentView.swift
//  airsync-mac
//

import SwiftUI

/// Menu bar segment that appears once a second device joins as a clipboard peer.
struct ConnectedDevicesSegmentView: View {
    @ObservedObject private var server = WebSocketServer.shared

    var body: some View {
        if server.connectedDevices.contains(where: { $0.role == .peer }) {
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
            }
        )
    }
}
