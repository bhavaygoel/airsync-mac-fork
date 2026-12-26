//
//  ClipboardEchoGuard.swift
//  airsync-mac
//
//  Stops a clip from bouncing between devices.
//

import Foundation

/// Remembers the last clip this Mac accepted and drops the same text if it comes back within a
/// short window, from any source. Devices already ignore the text they just received, so this is
/// a cheap second guard against loops and against the same clip arriving twice (for example over
/// the WebSocket and over Bluetooth).
///
/// Only a hash of the text is kept, so a sensitive clip is not held in memory here.
final class ClipboardEchoGuard {
    private let window: TimeInterval
    private let lock = NSLock()
    private var lastHash: Int?
    private var lastSeen: Date = .distantPast

    init(window: TimeInterval = 3) {
        self.window = window
    }

    /// Returns `true` and records the clip when it should be processed, `false` for an echo.
    func admit(_ payload: ClipboardPayload, at now: Date) -> Bool {
        admit(fingerprint: Self.hash(payload.text), at: now)
    }

    /// Same as `admit(_:at:)` for any clip reduced to a fingerprint (for example an image).
    func admit(fingerprint hash: Int, at now: Date) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if hash == lastHash, now.timeIntervalSince(lastSeen) < window, now >= lastSeen {
            return false
        }
        lastHash = hash
        lastSeen = now
        return true
    }

    /// Records a clip the Mac sent on purpose (for example to one chosen device), so the same
    /// text coming straight back is treated as an echo. Never rejects.
    func note(_ payload: ClipboardPayload, at now: Date) {
        note(fingerprint: Self.hash(payload.text), at: now)
    }

    func note(fingerprint hash: Int, at now: Date) {
        lock.lock()
        lastHash = hash
        lastSeen = now
        lock.unlock()
    }

    /// `Hasher` is seeded per process, which is all an in-memory comparison needs.
    private static func hash(_ text: String) -> Int {
        var hasher = Hasher()
        hasher.combine(text)
        return hasher.finalize()
    }
}
