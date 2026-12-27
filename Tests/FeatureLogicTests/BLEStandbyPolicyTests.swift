import XCTest
@testable import FeatureLogic

final class BLEStandbyPolicyTests: XCTestCase {
    func testKeepsOnlyTheMainDevice() {
        XCTAssertEqual(BLEStandbyPolicy.verdict(expected: "phone-1", reported: "phone-1"), .keep)
        XCTAssertEqual(BLEStandbyPolicy.verdict(expected: "phone-1", reported: "pad-1"), .drop)
        XCTAssertEqual(BLEStandbyPolicy.verdict(expected: "phone-1", reported: nil), .drop, "no id in time: not proven to be the phone")
    }

    func testKeepsAnyPairedDeviceBeforeAMainDeviceIsKnown() {
        XCTAssertEqual(BLEStandbyPolicy.verdict(expected: nil, reported: "pad-1"), .keep)
        XCTAssertEqual(BLEStandbyPolicy.verdict(expected: "", reported: nil), .keep)
    }

    func testReadsTheReportedID() {
        XCTAssertEqual(BLEStandbyPolicy.reportedID(fields: ["id": "abc"]), "abc")
        XCTAssertNil(BLEStandbyPolicy.reportedID(fields: ["id": ""]))
        XCTAssertNil(BLEStandbyPolicy.reportedID(fields: ["id": String(repeating: "x", count: 200)]))
        XCTAssertNil(BLEStandbyPolicy.reportedID(fields: ["id": 5]))
    }

    func testIgnoresADeviceForTenMinutes() {
        var list = BLEStandbyPolicy.IgnoreList()
        let t = Date(timeIntervalSince1970: 1000)
        list.ignore("pad", at: t)
        XCTAssertTrue(list.isIgnored("pad", at: t.addingTimeInterval(60)))
        XCTAssertFalse(list.isIgnored("phone", at: t.addingTimeInterval(60)))
        XCTAssertFalse(list.isIgnored("pad", at: t.addingTimeInterval(11 * 60)))
    }

    func testStalePairingIsRetriedAfterAMinute() {
        var list = BLEStandbyPolicy.IgnoreList()
        let t = Date(timeIntervalSince1970: 1000)
        list.ignore("phone", at: t, for: BLEStandbyPolicy.stalePairingRetry)
        XCTAssertTrue(list.isIgnored("phone", at: t.addingTimeInterval(30)))
        XCTAssertFalse(list.isIgnored("phone", at: t.addingTimeInterval(61)))
    }
}
