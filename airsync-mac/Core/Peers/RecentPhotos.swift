//
//  RecentPhotos.swift
//  airsync-mac
//
//  Fork: the phone's most recent photos, shown on the Mac as thumbnails you can drag out.
//  Wire format (Wi-Fi only, inside the encrypted channel):
//    Mac → phone  {"type":"recentPhotosRequest","data":{"limit":24}}
//    phone → Mac  {"type":"recentPhotos","data":{"photos":[{"id":"123","name":"IMG_1.jpg",
//                  "takenAt":1700000000000,"thumbnail":"<base64 jpeg>"}]}}
//    Mac → phone  {"type":"photoRequest","data":{"id":"123"}}
//    phone → Mac  {"type":"photoData","data":{"id":"123","name":"IMG_1.jpg","mime":"image/jpeg",
//                  "image":"<base64>"}}  (or "error" in place of mime and image)
//  Everything from the phone is checked here: ids are digits only, names can't leave the folder
//  they're saved in, images must really be JPEG or PNG and fit the limits. Pure logic.
//

import Foundation

nonisolated enum RecentPhotos {
    static let listType = "recentPhotos"
    static let photoType = "photoData"

    static let defaultLimit = 24
    static let maxPhotos = 30
    static let maxThumbnailBytes = 96 * 1024
    /// Same cap as clipboard images; the phone shrinks anything bigger.
    static let maxPhotoBytes = 5 * 1024 * 1024

    struct Photo: Equatable, Identifiable {
        let id: String
        let name: String
        let takenAt: Date
        let thumbnail: Data
    }

    struct FullPhoto: Equatable {
        let id: String
        let name: String
        let data: Data
    }

    static func isValidID(_ id: String) -> Bool {
        !id.isEmpty && id.count <= 20 && id.allSatisfy { $0.isASCII && $0.isNumber }
    }

    /// The list, newest first, without entries that fail any check. At most `maxPhotos`.
    static func decodeList(fields: [String: Any]) -> [Photo] {
        guard let items = fields["photos"] as? [[String: Any]] else { return [] }
        var seen = Set<String>()
        var photos: [Photo] = []
        for item in items.prefix(maxPhotos) {
            guard let id = item["id"] as? String, isValidID(id), !seen.contains(id),
                  let base64 = item["thumbnail"] as? String,
                  base64.utf8.count <= maxThumbnailBytes / 3 * 4 + 8,
                  let thumbnail = Data(base64Encoded: base64),
                  thumbnail.count <= maxThumbnailBytes,
                  PhotoImageFormat.detect(thumbnail) != nil else { continue }
            let millis = (item["takenAt"] as? NSNumber)?.doubleValue ?? 0
            seen.insert(id)
            photos.append(Photo(
                id: id,
                name: safeFileName(item["name"] as? String, id: id, format: PhotoImageFormat.detect(thumbnail) ?? .jpeg),
                takenAt: Date(timeIntervalSince1970: millis / 1000),
                thumbnail: thumbnail
            ))
        }
        return photos.sorted { $0.takenAt > $1.takenAt }
    }

    enum PhotoResult: Equatable {
        case photo(FullPhoto)
        case failed(id: String)
    }

    static func decodePhoto(fields: [String: Any]) -> PhotoResult? {
        guard let id = fields["id"] as? String, isValidID(id) else { return nil }
        guard let mime = fields["mime"] as? String,
              let declared = PhotoImageFormat(rawValue: mime),
              let base64 = fields["image"] as? String,
              base64.utf8.count <= maxPhotoBytes / 3 * 4 + 8,
              let data = Data(base64Encoded: base64),
              !data.isEmpty, data.count <= maxPhotoBytes,
              PhotoImageFormat.detect(data) == declared else { return .failed(id: id) }
        return .photo(FullPhoto(id: id, name: safeFileName(fields["name"] as? String, id: id, format: declared), data: data))
    }

    /// A plain file name: no folders, no hidden files, no control characters, at most 100
    /// characters, ending in the extension that matches the data.
    static func safeFileName(_ name: String?, id: String, format: PhotoImageFormat) -> String {
        let ext = format == .png ? "png" : "jpg"
        var base = (name ?? "")
            .split(whereSeparator: { $0 == "/" || $0 == "\\" || $0 == ":" }).last.map(String.init) ?? ""
        base = String(base.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) })
        if let dot = base.lastIndex(of: ".") { base = String(base[..<dot]) }
        base = base.trimmingCharacters(in: CharacterSet(charactersIn: ". ").union(.whitespaces))
        if base.isEmpty { base = "Photo \(id)" }
        return String(base.prefix(100)) + "." + ext
    }
}

/// JPEG or PNG, recognised by the first bytes.
nonisolated enum PhotoImageFormat: String, Equatable {
    case png = "image/png"
    case jpeg = "image/jpeg"

    static func detect(_ data: Data) -> PhotoImageFormat? {
        let bytes = [UInt8](data.prefix(8))
        if bytes == [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A] { return .png }
        if bytes.count >= 3, bytes[0] == 0xFF, bytes[1] == 0xD8, bytes[2] == 0xFF { return .jpeg }
        return nil
    }
}
