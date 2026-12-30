import XCTest
@testable import FeatureLogic

final class SystemNotificationTrackerTests: XCTestCase {
    func testMutedNotificationIsNeverDismissed() {
        // Mute on: AirSync lists it but never posts it.
        var tracker = SystemNotificationTracker()
        XCTAssertEqual(tracker.dismissedByUser(delivered: [], listed: ["a"]), [])
        XCTAssertEqual(tracker.dismissedByUser(delivered: [], listed: ["a"]), [])
    }

    func testAppSilentOnMacIsNeverDismissed() {
        // Silent app and a delivered banner from another app.
        var tracker = SystemNotificationTracker()
        tracker.didPost("loud")
        XCTAssertEqual(tracker.dismissedByUser(delivered: ["loud"], listed: ["silent", "loud"]), [])
        XCTAssertEqual(tracker.dismissedByUser(delivered: ["loud"], listed: ["silent", "loud"]), [])
    }

    func testPrivateSuppressedIsNeverDismissed() {
        // Codes and private apps on Don't show: listed, never posted.
        var tracker = SystemNotificationTracker()
        XCTAssertEqual(tracker.dismissedByUser(delivered: [], listed: ["code"]), [])
    }

    func testMuteTurnedOnWhileBannersShowDismissesNothing() {
        var tracker = SystemNotificationTracker()
        tracker.didPost("a")
        tracker.didPost("b")
        XCTAssertEqual(tracker.dismissedByUser(delivered: ["a", "b"], listed: ["a", "b"]), [])
        // Mute clears macOS's banners itself.
        tracker.forgetAll()
        XCTAssertEqual(tracker.dismissedByUser(delivered: [], listed: ["a", "b"]), [])
    }

    func testUserDismissalInMacOSIsReportedOnce() {
        var tracker = SystemNotificationTracker()
        tracker.didPost("a")
        XCTAssertEqual(tracker.dismissedByUser(delivered: ["a"], listed: ["a"]), [])
        XCTAssertEqual(tracker.dismissedByUser(delivered: [], listed: ["a"]), ["a"])
        XCTAssertEqual(tracker.dismissedByUser(delivered: [], listed: ["a"]), [])
    }

    func testPostedButNotYetShownIsNotDismissed() {
        // macOS adds a posted notification asynchronously; a check in between must not count it.
        var tracker = SystemNotificationTracker()
        tracker.didPost("a")
        XCTAssertEqual(tracker.dismissedByUser(delivered: [], listed: ["a"]), [])
        XCTAssertEqual(tracker.dismissedByUser(delivered: ["a"], listed: ["a"]), [])
        XCTAssertEqual(tracker.dismissedByUser(delivered: [], listed: ["a"]), ["a"])
    }

    func testAnUpdateThatIsNotShownYetIsNotDismissed() {
        // Posting the same id again replaces the banner; a check in between sees neither.
        var tracker = SystemNotificationTracker()
        tracker.didPost("a")
        _ = tracker.dismissedByUser(delivered: ["a"], listed: ["a"])
        tracker.didPost("a")
        XCTAssertEqual(tracker.dismissedByUser(delivered: [], listed: ["a"]), [])
        XCTAssertEqual(tracker.dismissedByUser(delivered: ["a"], listed: ["a"]), [])
        XCTAssertEqual(tracker.dismissedByUser(delivered: [], listed: ["a"]), ["a"])
    }

    func testRemovedByAirSyncIsNotDismissed() {
        var tracker = SystemNotificationTracker()
        tracker.didPost("a")
        _ = tracker.dismissedByUser(delivered: ["a"], listed: ["a"])
        tracker.forget("a")
        XCTAssertEqual(tracker.dismissedByUser(delivered: [], listed: ["a"]), [])
    }

    func testItemsLeavingTheListAreDropped() {
        var tracker = SystemNotificationTracker()
        tracker.didPost("a")
        _ = tracker.dismissedByUser(delivered: ["a"], listed: ["a"])
        XCTAssertEqual(tracker.dismissedByUser(delivered: [], listed: []), [])
        XCTAssertTrue(tracker.posted.isEmpty)
        XCTAssertTrue(tracker.shown.isEmpty)
    }
}
