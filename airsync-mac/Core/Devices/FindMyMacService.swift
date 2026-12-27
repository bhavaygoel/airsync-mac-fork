//
//  FindMyMacService.swift
//  airsync-mac
//
//  "Find my Mac" from a phone or tablet: the Mac rings loudly (even if muted) until someone
//  presses Stop, the device sends stop, or a minute passes. Also lets the Mac ring a device.
//

import AppKit

/// Loops a built-in system sound.
final class SystemAlarmSound: AlarmSoundPlaying {
    private var sound: NSSound?

    func startLooping() {
        let sound = NSSound(named: NSSound.Name("Submarine")) ?? NSSound(named: NSSound.Name("Glass"))
        sound?.loops = true
        sound?.play()
        self.sound = sound
    }

    func stop() {
        sound?.stop()
        sound = nil
    }
}

/// The Mac's output volume through the app's existing CoreAudio helpers; mute through
/// AppleScript's Standard Additions, which runs in-process and controls no other app.
final class MacSystemVolume: SystemVolumeControlling {
    var volume: Int { MacRemoteManager.shared.getVolume() }

    var isMuted: Bool {
        runScript("output muted of (get volume settings)")?.booleanValue ?? false
    }

    func setVolume(_ percent: Int) {
        MacRemoteManager.shared.setVolume(percent)
    }

    func setMuted(_ muted: Bool) {
        runScript("set volume output muted \(muted ? "true" : "false")")
    }

    @discardableResult
    private func runScript(_ source: String) -> NSAppleEventDescriptor? {
        var error: NSDictionary?
        let result = NSAppleScript(source: source)?.executeAndReturnError(&error)
        if error != nil { print("[find-my-mac] Volume script failed") }
        return result
    }
}

final class FindMyMacService: NSObject, DeviceCommandHandler {
    static let shared = FindMyMacService()

    private lazy var alarm: FindMyMacAlarm = {
        let alarm = FindMyMacAlarm(sound: SystemAlarmSound(), volumeControl: MacSystemVolume())
        alarm.onStopped = { [weak self] in self?.alarmDidStop() }
        return alarm
    }()
    private var panel: NSPanel?
    /// Devices that asked for the current ring; each is told when it ends.
    private var requesters: Set<SessionID> = []
    /// Fork: the main device asked over Bluetooth (it has no WebSocket session then).
    private var bluetoothRequested = false

    // MARK: Device -> Mac

    func handle(_ command: DeviceCommand, from device: ConnectedDevice) {
        DispatchQueue.main.async {
            switch command {
            case .findMac(ring: true):
                self.requesters.insert(device.session)
                self.startRinging(requestedBy: device.descriptor.name)
            case .findMac(ring: false):
                self.stopRinging()
            }
        }
    }

    /// "Find my Mac" from the main device over the encrypted Bluetooth link.
    func handleBluetoothRequest(ring: Bool, deviceName: String) {
        DispatchQueue.main.async {
            if ring {
                self.bluetoothRequested = true
                self.startRinging(requestedBy: deviceName)
            } else {
                self.stopRinging()
            }
        }
    }

    private func startRinging(requestedBy deviceName: String) {
        alarm.start()
        showPanel(message: "\(deviceName) is looking for this Mac.")
    }

    @objc private func stopRinging() {
        alarm.stop()
        closePanel()
    }

    /// The ring ended (Stop on the Mac, the device, or the 60-second limit): close the window
    /// and tell the devices that asked, so their Stop button turns back into Find my Mac.
    private func alarmDidStop() {
        closePanel()
        // peerHub is implicitly unwrapped; binding it would make an Optional, so unwrap it here.
        if let hub = WebSocketServer.shared.peerHub {
            for session in requesters {
                _ = hub.send(.findMacStopped, to: session)
            }
        }
        requesters.removeAll()
        if bluetoothRequested, let stopped = MacToDeviceCommand.findMacStopped.message {
            _ = WebSocketServer.shared.sendOverBluetooth(stopped)
        }
        bluetoothRequested = false
    }

    private func closePanel() {
        panel?.orderOut(nil)
        panel = nil
    }

    /// A small floating window with a Stop button. Not modal, so the device can also stop it.
    private func showPanel(message: String) {
        if let panel {
            panel.makeKeyAndOrderFront(nil)
            return
        }
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 120),
            styleMask: [.titled, .hudWindow, .utilityWindow],
            backing: .buffered,
            defer: false
        )
        panel.title = "Find my Mac"
        panel.level = .floating
        panel.isReleasedWhenClosed = false

        let label = NSTextField(labelWithString: message)
        label.alignment = .center
        label.lineBreakMode = .byWordWrapping
        label.maximumNumberOfLines = 2
        let button = NSButton(title: "Stop", target: self, action: #selector(stopRinging))
        button.keyEquivalent = "\r"
        button.bezelStyle = .rounded

        let stack = NSStackView(views: [label, button])
        stack.orientation = .vertical
        stack.spacing = 12
        stack.edgeInsets = NSEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)
        panel.contentView = stack
        panel.center()
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        self.panel = panel
    }

    // MARK: Mac -> device

    /// Rings a device that supports it. Returns `false` when it doesn't or is gone.
    @discardableResult
    func ring(_ device: ConnectedDevice, on: Bool) -> Bool {
        WebSocketServer.shared.peerHub.send(.findDevice(ring: on), to: device.session)
    }
}
