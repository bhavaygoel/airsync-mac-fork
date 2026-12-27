import XCTest
@testable import FeatureLogic

final class FocusSyncTests: XCTestCase {
    func testReadsThePhoneState() {
        XCTAssertEqual(FocusSync.phoneState(fields: ["on": true]), true)
        XCTAssertNil(FocusSync.phoneState(fields: ["on": "yes"]))
        XCTAssertEqual(FocusSync.shortcutName(on: false), "AirSync Focus Off")
    }

    func testIgnoresTheEchoOfItsOwnRequestOnly() {
        let t = Date(timeIntervalSince1970: 100)
        var guardian = FocusSync.EchoGuard()
        XCTAssertTrue(guardian.shouldFollowPhone(on: true, at: t))
        guardian.noteSentToPhone(on: true, at: t)
        XCTAssertFalse(guardian.shouldFollowPhone(on: true, at: t.addingTimeInterval(3)), "the phone just did what the Mac asked")
        XCTAssertTrue(guardian.shouldFollowPhone(on: false, at: t.addingTimeInterval(3)), "a different change on the phone still counts")
        XCTAssertTrue(guardian.shouldFollowPhone(on: true, at: t.addingTimeInterval(30)), "later changes count again")
    }
}
