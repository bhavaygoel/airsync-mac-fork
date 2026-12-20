//
//  ClipboardPayload.swift
//  airsync-mac
//

import Foundation

/// Text copied on one device and synced to the others.
struct ClipboardPayload: Equatable {
    let text: String
    /// Set by the source for passwords and one-time codes. Sensitive text goes only over the
    /// encrypted WebSocket, is never logged or shown in a notification, and is wiped on the Mac.
    let sensitive: Bool

    /// Upper bound for synced text. Larger clips are dropped rather than relayed to every device.
    static let maxTextBytes = 1_000_000

    init?(text: String, sensitive: Bool) {
        guard !text.isEmpty, text.utf8.count <= Self.maxTextBytes else { return nil }
        self.text = text
        self.sensitive = sensitive
    }

    /// A description that is safe to log: never the text itself.
    var logDescription: String {
        "\(text.count) chars, sensitive=\(sensitive)"
    }
}

/// Builds and reads `clipboardUpdate` messages. The format matches the Android app:
/// `{"type":"clipboardUpdate","data":{"text":"…","sensitive":true}}`, with `sensitive` left out
/// when false.
enum ClipboardMessageCodec {
    static let messageType = "clipboardUpdate"

    static func encode(_ payload: ClipboardPayload) -> Data? {
        var data: [String: Any] = ["text": payload.text]
        if payload.sensitive { data["sensitive"] = true }
        return try? JSONSerialization.data(withJSONObject: ["type": messageType, "data": data])
    }

    /// Reads the `data` object of a `clipboardUpdate` message.
    static func decode(fields: [String: Any]) -> ClipboardPayload? {
        guard let text = fields["text"] as? String else { return nil }
        return ClipboardPayload(text: text, sensitive: (fields["sensitive"] as? Bool) ?? false)
    }
}
