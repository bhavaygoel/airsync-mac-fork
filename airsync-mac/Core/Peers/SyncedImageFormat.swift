//
//  SyncedImageFormat.swift
//  airsync-mac
//
//  Fork: the image types devices may send. Pure logic.
//

import Foundation

/// JPEG or PNG, recognised by the first bytes, never by what the sender says.
nonisolated enum SyncedImageFormat: String, Equatable {
    case png = "image/png"
    case jpeg = "image/jpeg"

    static func detect(_ data: Data) -> SyncedImageFormat? {
        let bytes = [UInt8](data.prefix(8))
        if bytes == [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A] { return .png }
        if bytes.count >= 3, bytes[0] == 0xFF, bytes[1] == 0xD8, bytes[2] == 0xFF { return .jpeg }
        return nil
    }
}
