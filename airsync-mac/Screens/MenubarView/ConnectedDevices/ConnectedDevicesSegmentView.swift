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
            ConnectedDevicesListView(devices: server.connectedDevices) { session in
                server.disconnectPeer(session)
            }
            .padding(12)
            .segmentStyle()
            .transition(.opacity)
        }
    }
}
