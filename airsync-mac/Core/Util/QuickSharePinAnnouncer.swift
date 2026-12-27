//
//  QuickSharePinAnnouncer.swift
//  AirSync fork
//
//  Sends the pairing code of an outgoing Quick Share connection to the paired devices over
//  AirSync's encrypted connection (DOCUMENTATION.md section 28). The device receiving the files
//  sees the same code from its own Quick Share handshake and accepts without asking; a device
//  that isn't the target never sees a matching code.
//

import Foundation

enum QuickSharePinAnnouncer {
    static func announce(_ pin: String) {
        let server = WebSocketServer.shared
        var sent = false
        if let hub = server.peerHub {
            for device in server.connectedDevices where device.descriptor.capabilities.contains(.quickSharePin) {
                if hub.send(.quickSharePin(pin), to: device.session) { sent = true }
            }
        }
        // Over Bluetooth when no Wi-Fi session took it; a phone that doesn't know it ignores it.
        if !sent, let message = MacToDeviceCommand.quickSharePin(pin).message {
            _ = server.sendOverBluetooth(message)
        }
    }
}
