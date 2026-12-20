//
//  MacShortcutAllowlist.swift
//  airsync-mac
//
//  The Shortcuts a connected phone may run on this Mac. Only names the user ticked on the Mac
//  are ever run, so a device (or anyone holding the pairing key) can't run arbitrary shortcuts.
//

import Foundation

struct MacShortcutAllowlist: Equatable {
    static let maxNameLength = 200
    static let maxCount = 50

    private(set) var names: [String]

    init(names: [String] = []) {
        var seen = Set<String>()
        self.names = names.compactMap(Self.sanitized).filter { seen.insert($0).inserted }
            .prefix(Self.maxCount).map { $0 }
    }

    /// A shortcut name as stored and compared: trimmed, non-empty, no control characters
    /// (newlines included), at most 200 characters. Returns nil for anything else.
    static func sanitized(_ name: String) -> String? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= maxNameLength,
              trimmed.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }) else { return nil }
        return trimmed
    }

    /// Exact, case-sensitive match against a ticked name.
    func permits(_ requested: String) -> Bool {
        guard let name = Self.sanitized(requested) else { return false }
        return names.contains(name)
    }

    mutating func setAllowed(_ name: String, _ allowed: Bool) {
        guard let name = Self.sanitized(name) else { return }
        if allowed {
            guard !names.contains(name), names.count < Self.maxCount else { return }
            names.append(name)
        } else {
            names.removeAll { $0 == name }
        }
    }

    /// Reads the output of `shortcuts list`: one name per line.
    static func parseShortcutsList(_ output: String) -> [String] {
        var seen = Set<String>()
        return output.split(whereSeparator: \.isNewline)
            .compactMap { sanitized(String($0)) }
            .filter { seen.insert($0).inserted }
    }
}
