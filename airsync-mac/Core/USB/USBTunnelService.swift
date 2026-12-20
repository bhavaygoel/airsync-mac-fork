//
//  USBTunnelService.swift
//  airsync-mac
//
//  "Sync over USB cable": while a device is plugged in with USB debugging on, keep an
//  `adb reverse` tunnel from the device's localhost to this Mac's sync server, so a device app
//  that tries 127.0.0.1 first stays connected with Wi-Fi off. Off by default.
//

import Foundation

enum USBSyncSettings {
    static let enabledKey = "syncOverUSBCable"

    static var isEnabled: Bool {
        UserDefaults.standard.bool(forKey: enabledKey)
    }
}

final class USBTunnelService {
    static let shared = USBTunnelService()

    static let checkInterval: TimeInterval = 10

    private let queue = DispatchQueue(label: "com.airsync.usb-tunnel", qos: .utility)
    private var timer: DispatchSourceTimer?
    /// Serials that have a tunnel from this app session. Touched on `queue` only.
    private var tunneled: Set<String> = []

    /// Starts checking for plugged-in devices. Safe to call more than once.
    func start() {
        queue.async {
            guard self.timer == nil else { return }
            let timer = DispatchSource.makeTimerSource(queue: self.queue)
            timer.schedule(deadline: .now() + 2, repeating: Self.checkInterval, leeway: .seconds(2))
            timer.setEventHandler { [weak self] in self?.refresh() }
            timer.resume()
            self.timer = timer
        }
    }

    private func refresh() {
        guard USBSyncSettings.isEnabled,
              let adbPath = ADBConnector.findExecutable(named: "adb", fallbackPaths: ADBConnector.possibleADBPaths) else { return }
        let port = DispatchQueue.main.sync { WebSocketServer.shared.localPort } ?? Defaults.serverPort

        ADBConnector.getWiredDevices { [weak self] devices in
            guard let self else { return }
            self.queue.async {
                let plan = USBTunnelPlanner.plan(pluggedIn: devices.map(\.serial), tunneled: self.tunneled)
                plan.forget.forEach { self.tunneled.remove($0) }
                for serial in plan.open {
                    guard self.openTunnel(adbPath: adbPath, serial: serial, port: port) else { continue }
                    self.tunneled.insert(serial)
                    print("[usb] Tunnel open for a USB device on port \(port)")
                }
            }
        }
    }

    private func openTunnel(adbPath: String, serial: String, port: UInt16) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: adbPath)
        process.arguments = USBTunnelPlanner.reverseArguments(serial: serial, port: port)
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            process.waitUntilExit()
            return process.terminationStatus == 0
        } catch {
            print("[usb] adb reverse failed to start: \(error.localizedDescription)")
            return false
        }
    }
}
