import Foundation

/// Fork: where the Mac's track is at a given moment. media-control reports the elapsed time
/// together with when it was measured, which can be well before the report reaches AirSync.
nonisolated enum PlaybackClock {
    /// When `timestamp` (ISO 8601, with or without fractional seconds) was, or nil.
    static func date(from timestamp: String?) -> Date? {
        guard let timestamp, !timestamp.isEmpty else { return nil }
        let withFraction = ISO8601DateFormatter()
        withFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = withFraction.date(from: timestamp) { return date }
        return ISO8601DateFormatter().date(from: timestamp)
    }

    /// The elapsed time at `now`, from a value measured at `measuredAt`. A playing track with a
    /// rate of 0 or less counts at normal speed, which is what some players report.
    static func elapsed(
        reported: Double,
        measuredAt: Date?,
        isPlaying: Bool,
        rate: Double?,
        duration: Double?,
        now: Date
    ) -> Double {
        var value = max(reported, 0)
        if isPlaying, let measuredAt, now > measuredAt {
            let speed = (rate ?? 1).isFinite && (rate ?? 1) > 0 ? (rate ?? 1) : 1
            value += now.timeIntervalSince(measuredAt) * speed
        }
        if let duration, duration > 0 { value = min(value, duration) }
        return value
    }

    /// Milliseconds since 1970, sent beside the timestamp so the phone can correct for its own
    /// clock being ahead of or behind the Mac's.
    static func epochMillis(_ date: Date) -> Int64 { Int64((date.timeIntervalSince1970 * 1000).rounded()) }
}
