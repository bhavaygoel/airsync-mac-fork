//
//  StagedShareFiles.swift
//  airsync-mac
//
//  Fork: the copies the share extension makes before a send
//  (`…/Library/Caches/AirSyncShares/<uuid>/<file>`), which are removed once the send is over.
//

import Foundation

enum StagedShareFiles {
    private static let stagingPath = ["Library", "Caches", "AirSyncShares"]

    /// The folder to delete with a sent file, or nil for a file that isn't one of these copies.
    /// Checks the whole path: a folder of the user's that happens to be called AirSyncShares
    /// must never be deleted.
    static func folder(of file: URL) -> URL? {
        let folder = file.standardizedFileURL.deletingLastPathComponent()
        guard file.isFileURL,
              UUID(uuidString: folder.lastPathComponent) != nil,
              folder.deletingLastPathComponent().pathComponents.suffix(stagingPath.count).elementsEqual(stagingPath)
        else { return nil }
        return folder
    }

    static func remove(sent files: [URL]) {
        for folder in Set(files.compactMap(folder(of:))) {
            try? FileManager.default.removeItem(at: folder)
        }
    }
}
