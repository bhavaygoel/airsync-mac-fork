//
//  ReceivedFilesNotice.swift
//  airsync-mac
//
//  The wording of the notification the Mac shows after a device sends it files over Quick Share,
//  and whether it may offer to open the file. Pure logic: file types are judged by the caller.
//

import Foundation

struct ReceivedFilesNotice: Equatable {
    /// File names come from the sending device, so each is cut to this length before it is shown.
    static let maxShownNameLength = 60
    /// Names listed in the body before the rest are counted.
    static let maxListedNames = 2

    let title: String
    let body: String
    /// True only for a single file the caller judged safe to open with its default app.
    let offersOpen: Bool

    /// - Parameters:
    ///   - deviceName: the sending device's name, or empty when it is not known.
    ///   - fileNames: the names of the files as saved on the Mac, in the order received.
    ///   - singleFileIsSafeToOpen: whether the only file is a document, picture or media file
    ///     (never an app, script or installer). Ignored when more than one file arrived.
    init?(deviceName: String, fileNames: [String], singleFileIsSafeToOpen: Bool) {
        let names = fileNames.map(Self.shownName).filter { !$0.isEmpty }
        guard !names.isEmpty else { return nil }

        title = names.count == 1 ? "File received" : "\(names.count) files received"

        let listed = names.prefix(Self.maxListedNames)
        let remaining = names.count - listed.count
        let what: String
        if remaining > 0 {
            what = listed.joined(separator: ", ") + " and \(remaining) more"
        } else if listed.count == 2 {
            what = listed.joined(separator: " and ")
        } else {
            what = listed[listed.startIndex]
        }

        let sender = Self.shownName(deviceName)
        body = sender.isEmpty
            ? "\(what), saved in Downloads."
            : "\(what) from \(sender), saved in Downloads."
        offersOpen = names.count == 1 && singleFileIsSafeToOpen
    }

    /// One line, no control characters, and short enough for a notification.
    static func shownName(_ name: String) -> String {
        let oneLine = name.unicodeScalars
            .map { CharacterSet.controlCharacters.contains($0) ? " " : String($0) }
            .joined()
            .trimmingCharacters(in: .whitespaces)
        guard oneLine.count > maxShownNameLength else { return oneLine }
        return String(oneLine.prefix(maxShownNameLength - 1)) + "…"
    }
}
