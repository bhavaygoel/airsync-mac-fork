//
//  ClipboardImage.swift
//  airsync-mac
//
//  An image copied on one device and synced to the others (screenshots, photos).
//

import Foundation

nonisolated struct ClipboardImagePayload: Equatable {
    enum Format: String, Equatable {
        case png = "image/png"
        case jpeg = "image/jpeg"
    }

    let format: Format
    let data: Data

    /// Images are sent inline, so they are capped. Larger images go by Quick Share instead.
    static let maxBytes = 5 * 1024 * 1024

    /// Accepts only PNG or JPEG data, recognised by its first bytes, up to `maxBytes`. The
    /// declared format must match the data.
    init?(format: Format, data: Data) {
        guard !data.isEmpty, data.count <= Self.maxBytes, Self.detectFormat(data) == format else { return nil }
        self.format = format
        self.data = data
    }

    static func detectFormat(_ data: Data) -> Format? {
        let bytes = [UInt8](data.prefix(8))
        if bytes == [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A] { return .png }
        if bytes.count >= 3, bytes[0] == 0xFF, bytes[1] == 0xD8, bytes[2] == 0xFF { return .jpeg }
        return nil
    }

    var fingerprint: Int {
        var hasher = Hasher()
        hasher.combine(format.rawValue)
        hasher.combine(data)
        return hasher.finalize()
    }

    var logDescription: String { "\(format.rawValue), \(data.count) bytes" }
}

/// `{"type":"clipboardImage","data":{"mime":"image/png","image":"<base64>"}}`
enum ClipboardImageCodec {
    static let messageType = "clipboardImage"

    static func encode(_ payload: ClipboardImagePayload) -> Data? {
        try? JSONSerialization.data(withJSONObject: [
            "type": messageType,
            "data": ["mime": payload.format.rawValue, "image": payload.data.base64EncodedString()],
        ])
    }

    static func decode(fields: [String: Any]) -> ClipboardImagePayload? {
        guard let mime = fields["mime"] as? String,
              let format = ClipboardImagePayload.Format(rawValue: mime),
              let base64 = fields["image"] as? String,
              // Reject before decoding anything far over the limit (base64 is 4/3 the size).
              base64.utf8.count <= ClipboardImagePayload.maxBytes / 3 * 4 + 8,
              let data = Data(base64Encoded: base64) else { return nil }
        return ClipboardImagePayload(format: format, data: data)
    }
}

/// Writes images that arrive from devices to the Mac's clipboard.
protocol ClipboardImageSink: AnyObject {
    func applyClipboardImage(_ payload: ClipboardImagePayload, from device: DeviceDescriptor)
}
