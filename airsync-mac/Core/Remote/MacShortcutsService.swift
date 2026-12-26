//
//  MacShortcutsService.swift
//  airsync-mac
//
//  Lets the main device run Shortcuts on the Mac, but only the ones ticked in Settings, and
//  sleep the display. Commands run through fixed executables with arguments, never a shell.
//

import Combine
import Foundation

final class MacShortcutsService: ObservableObject {
    static let shared = MacShortcutsService()

    static let allowlistKey = "remoteShortcutAllowlist"
    private static let shortcutsTool = URL(fileURLWithPath: "/usr/bin/shortcuts")
    private static let pmsetTool = URL(fileURLWithPath: "/usr/bin/pmset")

    @Published private(set) var allowlist: MacShortcutAllowlist
    @Published private(set) var installedShortcuts: [String] = []
    @Published private(set) var isLoadingInstalled = false

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        allowlist = MacShortcutAllowlist(names: defaults.stringArray(forKey: Self.allowlistKey) ?? [])
    }

    // MARK: Settings

    func isAllowed(_ name: String) -> Bool {
        allowlist.permits(name)
    }

    func setAllowed(_ name: String, _ allowed: Bool) {
        allowlist.setAllowed(name, allowed)
        defaults.set(allowlist.names, forKey: Self.allowlistKey)
    }

    /// Reads the user's shortcuts with `shortcuts list`, off the main thread.
    func refreshInstalledShortcuts() {
        guard !isLoadingInstalled else { return }
        isLoadingInstalled = true
        DispatchQueue.global(qos: .userInitiated).async {
            let output = Self.run(Self.shortcutsTool, ["list"], captureOutput: true)
            let names = MacShortcutAllowlist.parseShortcutsList(output ?? "")
            DispatchQueue.main.async {
                self.installedShortcuts = names
                self.isLoadingInstalled = false
            }
        }
    }

    // MARK: Actions from the phone

    /// Runs a ticked shortcut. Anything else is refused and logged without running.
    func runShortcut(named requested: String) {
        guard let name = MacShortcutAllowlist.sanitized(requested), allowlist.permits(name) else {
            print("[shortcuts] Refused a shortcut that isn't allowed in Settings")
            return
        }
        DispatchQueue.global(qos: .userInitiated).async {
            _ = Self.run(Self.shortcutsTool, ["run", name], captureOutput: false)
        }
    }

    func sleepDisplay() {
        DispatchQueue.global(qos: .userInitiated).async {
            _ = Self.run(Self.pmsetTool, ["displaysleepnow"], captureOutput: false)
        }
    }

    /// The names sent to devices in `macInfo`, so they can offer them as buttons.
    var namesForDevices: [String] { allowlist.names }

    // MARK: Process

    @discardableResult
    private static func run(_ tool: URL, _ arguments: [String], captureOutput: Bool) -> String? {
        let process = Process()
        process.executableURL = tool
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = captureOutput ? pipe : FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            print("[shortcuts] Could not start \(tool.lastPathComponent): \(error.localizedDescription)")
            return nil
        }
        let data = captureOutput ? pipe.fileHandleForReading.readDataToEndOfFile() : Data()
        process.waitUntilExit()
        return captureOutput ? String(data: data, encoding: .utf8) : nil
    }
}
