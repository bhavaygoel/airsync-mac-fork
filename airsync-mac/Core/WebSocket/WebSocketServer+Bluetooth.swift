//
//  WebSocketServer+Bluetooth.swift
//  airsync-mac
//
//  Fork: the main device's WebSocket messages over the encrypted Bluetooth link, when Wi-Fi is
//  down (DOCUMENTATION.md section 22c). Same handlers, so features work the same way.
//

import Foundation

extension WebSocketServer {
    /// Sends a message the Mac built over Bluetooth, if the link is up and the message fits.
    func sendOverBluetooth(_ json: Data) -> Bool {
        let bluetooth = BLECentralManager.shared
        guard bluetooth.supportsMessages,
              let fitted = BluetoothMessagePolicy.fittedForBluetooth(json),
              BluetoothMessagePolicy.maySend(fitted) else { return false }
        return bluetooth.sendMessage(fitted)
    }

    /// A message from the phone that arrived over the encrypted Bluetooth link.
    func handleBluetoothMessage(_ json: Data) {
        guard let message = try? JSONDecoder().decode(Message.self, from: json),
              BluetoothMessagePolicy.mayReceive(type: message.type.rawValue) else {
            print("[ble] Ignored a Bluetooth message the Mac doesn't take over Bluetooth")
            return
        }
        // The type alone, never the contents, so the log shows what arrived over Bluetooth.
        print("[ble] Message from the phone: \(message.type.rawValue)")
        // The phone sends over Bluetooth only when its Wi-Fi socket is down, so a quiet Wi-Fi
        // session is gone: end it now rather than after the full timeout.
        expireQuietPrimarySession()
        // Fork: ending that session clears the device on the main queue; handle the message
        // after it, so state it carries (hotspot, lock) isn't wiped by that clear-up.
        DispatchQueue.main.async { self.dispatchBluetoothMessage(message) }
    }

    private func dispatchBluetoothMessage(_ message: Message) {
        let fields = message.data.value as? [String: Any] ?? [:]
        let deviceName = BLECentralManager.shared.connectedDeviceName ?? "Phone"
        switch message.type {
        case .clipboardUpdate:
            guard let payload = ClipboardMessageCodec.decode(fields: fields),
                  peerHub.relayBluetoothClipboard(payload) else { return }
            AppState.shared.updateClipboardFromAndroid(payload.text, sensitive: payload.sensitive, sourceName: deviceName)
        case .findMac:
            guard case .findMac(let ring)? = DeviceCommand(type: message.type.rawValue, fields: fields) else { return }
            FindMyMacService.shared.handleBluetoothRequest(ring: ring, deviceName: deviceName)
        default:
            dispatchFromMainDevice(message)
        }
    }
}
