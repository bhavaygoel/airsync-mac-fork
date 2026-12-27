import Foundation
import Testing
@testable import FeatureLogic

struct PlaybackClockTests {
    let measured = Date(timeIntervalSince1970: 1_767_261_600)

    @Test func readsBothTimestampForms() {
        #expect(PlaybackClock.date(from: "2026-01-01T10:00:00Z") == measured)
        #expect(PlaybackClock.date(from: "2026-01-01T10:00:00.500Z") == measured.addingTimeInterval(0.5))
        #expect(PlaybackClock.date(from: "soon") == nil)
        #expect(PlaybackClock.date(from: nil) == nil)
    }

    @Test func countsOnWhilePlaying() {
        let now = measured.addingTimeInterval(169)
        #expect(PlaybackClock.elapsed(reported: 0, measuredAt: measured, isPlaying: true, rate: 1, duration: 193, now: now) == 169)
        #expect(PlaybackClock.elapsed(reported: 0, measuredAt: measured, isPlaying: true, rate: 0, duration: 193, now: now) == 169)
        #expect(PlaybackClock.elapsed(reported: 0, measuredAt: measured, isPlaying: true, rate: 1, duration: 193, now: measured.addingTimeInterval(900)) == 193)
    }

    @Test func pausedOrUnknownStays() {
        let now = measured.addingTimeInterval(60)
        #expect(PlaybackClock.elapsed(reported: 5, measuredAt: measured, isPlaying: false, rate: 1, duration: 193, now: now) == 5)
        #expect(PlaybackClock.elapsed(reported: 5, measuredAt: nil, isPlaying: true, rate: 1, duration: nil, now: now) == 5)
        #expect(PlaybackClock.epochMillis(measured) == 1_767_261_600_000)
    }
}
