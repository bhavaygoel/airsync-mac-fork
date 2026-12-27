//
//  QuickShareTargetName.swift
//  airsync-mac
//
//  Fork: matches the connected phone's AirSync name to the name it advertises for Quick Share,
//  so sending from the Mac can go straight to it. The two can differ in case, spacing or the
//  kind of apostrophe ("Sam’s S24" vs "Sam's S24"). Pure logic.
//

import Foundation

enum QuickShareTargetName {
    static func matches(advertised: String, target: String) -> Bool {
        let a = normalized(advertised)
        return !a.isEmpty && a == normalized(target)
    }

    static func normalized(_ name: String) -> String {
        let apostrophes: Set<Character> = ["\u{2019}", "\u{2018}", "\u{02BC}", "`", "\u{00B4}"]
        let unified = String(name.map { apostrophes.contains($0) ? "'" : $0 })
        return unified
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
            .lowercased()
    }
}
