//
//  ReceivedFileName.swift
//  airsync-mac
//
//  Turns a file name chosen by the sending device into a plain name that is safe to save in
//  Downloads. The sender controls the name, so it must never pick the folder.
//

import Foundation

enum ReceivedFileName {
    /// APFS allows 255 UTF-8 bytes per name; stay under it so " (2)" can still be added.
    static let maxBytes = 200
    static let fallback = "Received file"

    static func safe(_ name: String) -> String {
        // Keep only the last path component, whichever separator the sender used.
        let lastComponent = name
            .split(whereSeparator: { $0 == "/" || $0 == "\\" || $0 == ":" })
            .last.map(String.init) ?? ""
        // No control characters (newlines, NUL) in a file name.
        var cleaned = String(String.UnicodeScalarView(lastComponent.unicodeScalars.filter {
            !CharacterSet.controlCharacters.contains($0)
        })).trimmingCharacters(in: .whitespaces)
        // A leading dot would hide the file; "." and ".." name folders.
        while cleaned.hasPrefix(".") { cleaned.removeFirst() }
        cleaned = cleaned.trimmingCharacters(in: .whitespaces)
        guard !cleaned.isEmpty else { return fallback }
        return shortened(cleaned)
    }

    /// An id from a device (its own, an app's package name) that becomes a file name on the Mac, or
    /// nil when it could name another folder. Refused rather than cleaned, so ids stay distinct.
    static func identifier(_ id: String) -> String? {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_."))
        guard !id.isEmpty, id != ".", id != "..", id.utf8.count <= maxBytes,
              id.unicodeScalars.allSatisfy(allowed.contains) else { return nil }
        return id
    }

    /// Cuts the name to `maxBytes` UTF-8 bytes, keeping a short extension.
    private static func shortened(_ name: String) -> String {
        guard name.utf8.count > maxBytes else { return name }
        let dot = name.lastIndex(of: ".")
        let ext = dot.map { String(name[$0...]) } ?? ""
        let keepExtension = !ext.isEmpty && ext.utf8.count <= 16
        let base = keepExtension ? String(name[..<dot!]) : name
        let budget = maxBytes - (keepExtension ? ext.utf8.count : 0)
        var cut = ""
        for character in base {
            if cut.utf8.count + String(character).utf8.count > budget { break }
            cut.append(character)
        }
        return cut + (keepExtension ? ext : "")
    }
}
