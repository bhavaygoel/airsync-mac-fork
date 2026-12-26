//
//  FocusFollower.swift
//  airsync-mac
//
//  Fork: Focus sync on the Mac side (see FocusSync.swift). Runs the user's "AirSync Focus On/Off"
//  shortcut when the phone's Do Not Disturb changes (off by default), and sends the Mac's
//  requests to the phone. Only those two fixed shortcut names are ever run; nothing from the
//  phone reaches the command line.
//

import Foundation

final class FocusFollower {
    static let shared = FocusFollower()
    static let enabledKey = "followPhoneFocus"

    private var echoGuard = FocusSync.EchoGuard()

    var isEnabled: Bool { UserDefaults.standard.bool(forKey: Self.enabledKey) }

    func phoneChanged(on: Bool) {
        guard isEnabled, echoGuard.shouldFollowPhone(on: on, at: Date()) else { return }
        run(shortcut: FocusSync.shortcutName(on: on))
    }

    /// Asks the main device to turn Do Not Disturb on or off. False if no device can.
    @discardableResult
    func setPhone(on: Bool) -> Bool {
        let server = WebSocketServer.shared
        echoGuard.noteSentToPhone(on: on, at: Date())
        if let device = server.connectedDevices.first(where: { $0.role == .primary && $0.descriptor.capabilities.contains(.focusSync) }),
           server.peerHub.send(.focus(on: on), to: device.session) {
            return true
        }
        if let message = MacToDeviceCommand.focus(on: on).message, server.sendOverBluetooth(message) { return true }
        return false
    }

    /// The shortcut names the user still needs to make.
    func missingShortcuts(completion: @escaping ([String]) -> Void) {
        DispatchQueue.global(qos: .utility).async {
            let listed = Self.output(of: ["list"]) ?? ""
            let names = Set(listed.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) })
            let missing = [FocusSync.onShortcut, FocusSync.offShortcut].filter { !names.contains($0) }
            DispatchQueue.main.async { completion(missing) }
        }
    }

    private func run(shortcut: String) {
        DispatchQueue.global(qos: .userInitiated).async {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts")
            process.arguments = ["run", shortcut]
            do {
                try process.run()
                process.waitUntilExit()
                if process.terminationStatus != 0 {
                    print("[focus] Shortcut \"\(shortcut)\" didn't run (missing?)")
                }
            } catch {
                print("[focus] Couldn't start Shortcuts: \(error.localizedDescription)")
            }
        }
    }

    private static func output(of arguments: [String]) -> String? {
        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts")
        process.arguments = arguments
        process.standardOutput = pipe
        process.standardError = Pipe()
        guard (try? process.run()) != nil else { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(data: data, encoding: .utf8)
    }
}
