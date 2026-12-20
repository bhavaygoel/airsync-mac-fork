//
//  ScreenshotFileNamer.swift
//  airsync-mac
//
//  Names files for screenshots that devices send to the Mac, in the style of macOS screenshots:
//  "Galaxy S24 Screenshot 2026-12-21 at 03.10.22.png". Pure logic.
//

import Foundation

enum ScreenshotFileNamer {
    static func fileName(deviceName: String, date: Date, fileExtension: String,
                         timeZone: TimeZone = .current, existing: Set<String> = []) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        let base = "\(safeDeviceName(deviceName)) Screenshot \(formatter.string(from: date))"

        var candidate = "\(base).\(fileExtension)"
        var counter = 2
        while existing.contains(candidate) {
            candidate = "\(base) (\(counter)).\(fileExtension)"
            counter += 1
        }
        return candidate
    }

    /// The device name comes from the network: keep it to characters that are safe in a file
    /// name and can't climb out of the folder ("../", "/", ":", control characters).
    static func safeDeviceName(_ name: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: " -_()"))
        let cleaned = String(name.unicodeScalars.map { allowed.contains($0) ? Character($0) : " " })
            .split(separator: " ").joined(separator: " ")
        let trimmed = String(cleaned.prefix(40)).trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? "Device" : trimmed
    }
}
