import XCTest
@testable import FeatureLogic

final class WalkAwayDetectorTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_000_000)

    /// Feeds one reading per second (nil = not seen) and returns the seconds at which it locked.
    private func run(_ detector: inout WalkAwayDetector, _ readings: [Int?], locked: (Int) -> Bool = { _ in false }) -> [Int] {
        var locks: [Int] = []
        for (second, rssi) in readings.enumerated() {
            let now = t0.addingTimeInterval(TimeInterval(second))
            if let rssi { detector.record(rssi: rssi, at: now) }
            if detector.evaluate(at: now, screenLocked: locked(second)) { locks.append(second) }
        }
        return locks
    }

    func testLocksAfterThePhoneStaysFar() {
        var d = WalkAwayDetector(distance: .room)
        let near = Array(repeating: Optional(-55), count: 10)
        let far = Array(repeating: Optional(-90), count: 40)
        let locks = run(&d, near + far)
        XCTAssertEqual(locks.count, 1)
        XCTAssertGreaterThanOrEqual(locks[0], 10 + 20, "at least the away time after leaving")
    }

    func testLocksWhenThePhoneDisappears() {
        var d = WalkAwayDetector(distance: .room)
        let locks = run(&d, Array(repeating: Optional(-55), count: 5) + Array(repeating: nil, count: 45))
        XCTAssertEqual(locks.count, 1)
    }

    func testBriefDropsDoNotLock() {
        var d = WalkAwayDetector(distance: .room)
        // A hand over the phone: a few very weak readings among normal ones
        var readings: [Int?] = []
        for second in 0..<120 { readings.append(second % 7 == 0 ? -95 : -58) }
        XCTAssertTrue(run(&d, readings).isEmpty)
    }

    func testAShortGapDoesNotLock() {
        var d = WalkAwayDetector(distance: .room)
        let readings: [Int?] = Array(repeating: -55, count: 10) + Array(repeating: nil, count: 15) + Array(repeating: -55, count: 30)
        XCTAssertTrue(run(&d, readings).isEmpty)
    }

    func testLocksOncePerWalkAway() {
        var d = WalkAwayDetector(distance: .room)
        let readings: [Int?] = Array(repeating: -55, count: 5) + Array(repeating: nil, count: 120)
        XCTAssertEqual(run(&d, readings).count, 1, "not again and again while the user is gone")
    }

    func testDoesNothingWhileTheScreenIsLockedAndNeedsThePhoneNearToArm() {
        var d = WalkAwayDetector(distance: .room)
        XCTAssertTrue(run(&d, Array(repeating: nil, count: 60)).isEmpty, "never saw the phone near: not armed")
        var e = WalkAwayDetector(distance: .room)
        let readings: [Int?] = Array(repeating: -55, count: 5) + Array(repeating: nil, count: 60)
        XCTAssertTrue(run(&e, readings, locked: { _ in true }).isEmpty)
    }

    func testIgnoresMissingReadings() {
        var d = WalkAwayDetector(distance: .room)
        let readings: [Int?] = Array(repeating: -55, count: 5) + Array(repeating: 127, count: 40)
        XCTAssertEqual(run(&d, readings).count, 1, "127 means no reading, so the phone counts as unseen")
    }

    func testDistanceChangesTheThreshold() {
        var near = WalkAwayDetector(distance: .near)
        var far = WalkAwayDetector(distance: .far)
        let readings: [Int?] = Array(repeating: -55, count: 5) + Array(repeating: -72, count: 40)
        XCTAssertEqual(run(&near, readings).count, 1)
        XCTAssertTrue(run(&far, readings).isEmpty)
    }
}
