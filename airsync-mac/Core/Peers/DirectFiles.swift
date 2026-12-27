//
//  DirectFiles.swift
//  AirSync fork
//
//  Sends files from the Mac to the main phone over AirSync's own encrypted connection, for when
//  Quick Share can't see the phone (for example on the phone's own hotspot, where the phone
//  doesn't announce Quick Share). DOCUMENTATION.md section 27.
//

import Foundation

nonisolated enum DirectFiles {
    static let offerType = "fileOffer"
    static let chunkType = "fileChunk"
    static let doneType = "fileDone"
    static let cancelType = "fileCancel"
    static let replyType = "fileReply"

    /// Raw bytes per chunk; base64 makes each message about 256 KB.
    static let chunkBytes = 192 * 1024
    /// Chunks sent before waiting for the phone to acknowledge the oldest one.
    static let window = 4
    /// The largest file sent this way. Bigger files wait for Quick Share.
    static let maxFileBytes: Int64 = 1024 * 1024 * 1024
    static let maxNameLength = 200

    struct Offer: Equatable {
        let id: String
        let name: String
        let size: Int64
        let mimeType: String
    }

    enum ReplyStatus: String {
        /// The phone is ready for chunks.
        case ready
        /// The phone wrote chunk `index`.
        case ack
        /// The phone checked the file and saved it.
        case saved
        /// The phone gave up; `reason` says why.
        case failed
    }

    struct Reply: Equatable {
        let id: String
        let status: ReplyStatus
        let index: Int?
        let reason: String?
    }

    /// A transfer id: a UUID string.
    static func isValidID(_ id: String) -> Bool {
        UUID(uuidString: id) != nil
    }

    /// A file name the phone can save: no folders, no control characters, not empty or hidden.
    static func safeName(_ name: String) -> String? {
        let last = name.split(separator: "/").last.map(String.init) ?? ""
        let cleaned = String(last.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) && $0 != "\\" })
            .trimmingCharacters(in: .whitespaces)
        guard !cleaned.isEmpty, cleaned != ".", cleaned != "..", !cleaned.hasPrefix(".") else { return nil }
        return String(cleaned.prefix(maxNameLength))
    }

    static func chunkCount(size: Int64) -> Int {
        guard size > 0 else { return 0 }
        return Int((size + Int64(chunkBytes) - 1) / Int64(chunkBytes))
    }

    static func offerFields(_ offer: Offer) -> [String: Any]? {
        guard isValidID(offer.id), let name = safeName(offer.name),
              offer.size >= 0, offer.size <= maxFileBytes else { return nil }
        return ["id": offer.id, "name": name, "size": offer.size, "mime": offer.mimeType,
                "chunks": chunkCount(size: offer.size)]
    }

    static func chunkFields(id: String, index: Int, data: Data) -> [String: Any]? {
        guard isValidID(id), index >= 0, !data.isEmpty, data.count <= chunkBytes else { return nil }
        return ["id": id, "index": index, "data": data.base64EncodedString()]
    }

    static func doneFields(id: String, sha256Hex: String) -> [String: Any]? {
        guard isValidID(id), sha256Hex.count == 64,
              sha256Hex.allSatisfy({ $0.isHexDigit && !$0.isUppercase }) else { return nil }
        return ["id": id, "sha256": sha256Hex]
    }

    static func decodeReply(fields: [String: Any]) -> Reply? {
        guard let id = fields["id"] as? String, isValidID(id),
              let raw = fields["status"] as? String, let status = ReplyStatus(rawValue: raw) else { return nil }
        let index = (fields["index"] as? Int).flatMap { $0 >= 0 ? $0 : nil }
        if status == .ack && index == nil { return nil }
        let reason = (fields["reason"] as? String).map { String($0.prefix(200)) }
        return Reply(id: id, status: status, index: index, reason: reason)
    }
}
