//
//  ScreenshotInbox.swift
//  airsync-mac
//
//  Screenshots a device shares with the Mac: saved to Pictures › AirSync and, unless turned off,
//  put on the Mac clipboard.
//

import AppKit

enum ScreenshotSettings {
    static let saveKey = "saveDeviceScreenshots"
    static let copyKey = "copyDeviceScreenshotsToClipboard"

    static var isSaveEnabled: Bool { UserDefaults.standard.object(forKey: saveKey) as? Bool ?? true }
    static var isCopyEnabled: Bool { UserDefaults.standard.object(forKey: copyKey) as? Bool ?? true }
}

enum ScreenshotInbox {
    static var folder: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Pictures", isDirectory: true)
            .appendingPathComponent("AirSync", isDirectory: true)
    }

    /// Call on the main thread.
    static func receive(_ payload: ClipboardImagePayload, from deviceName: String) {
        if ScreenshotSettings.isCopyEnabled {
            AppState.shared.updateClipboardImageFromDevice(payload, sourceName: deviceName)
        }
        guard ScreenshotSettings.isSaveEnabled else { return }
        DispatchQueue.global(qos: .utility).async {
            let saved = save(payload, deviceName: deviceName)
            DispatchQueue.main.async {
                let body = saved.map { "Saved to Pictures › AirSync as \($0.lastPathComponent)" }
                    ?? "Couldn't save it to Pictures › AirSync."
                AppState.shared.postNativeNotification(id: "device-screenshot", appName: "AirSync",
                                                       title: "Screenshot from \(deviceName)", body: body)
            }
        }
    }

    private static func save(_ payload: ClipboardImagePayload, deviceName: String) -> URL? {
        let fileManager = FileManager.default
        do {
            try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
            let existing = Set((try? fileManager.contentsOfDirectory(atPath: folder.path)) ?? [])
            let name = ScreenshotFileNamer.fileName(
                deviceName: deviceName,
                date: Date(),
                fileExtension: payload.format == .png ? "png" : "jpg",
                existing: existing
            )
            let url = folder.appendingPathComponent(name, isDirectory: false)
            // Data.write can't combine `.atomic` with `.withoutOverwriting`: Foundation asserts
            // and the app crashes. So write the whole file under a hidden name first, then move it
            // into place. The move fails rather than replace a file that appeared in the meantime.
            let partial = folder.appendingPathComponent(".\(UUID().uuidString).partial", isDirectory: false)
            try payload.data.write(to: partial, options: .withoutOverwriting)
            do {
                try fileManager.moveItem(at: partial, to: url)
            } catch {
                try? fileManager.removeItem(at: partial)
                throw error
            }
            return url
        } catch {
            print("[screenshots] Could not save a device screenshot: \(error.localizedDescription)")
            return nil
        }
    }
}
