import XCTest
@testable import PeerKit

final class PeerNotificationIDTests: XCTestCase {
    func testRoundTrip() {
        let id = PeerNotificationID.compose(deviceKey: "pad7", notificationID: "0|com.chat|12|null|10123")
        let parts = PeerNotificationID.decompose(id)
        XCTAssertEqual(parts?.deviceKey, "pad7")
        XCTAssertEqual(parts?.notificationID, "0|com.chat|12|null|10123")
    }

    func testMainDeviceIdsAreLeftAlone() {
        XCTAssertNil(PeerNotificationID.decompose("0|com.chat|12|null|10123"))
        XCTAssertNil(PeerNotificationID.decompose("peer|"))
        XCTAssertNil(PeerNotificationID.decompose("peer|pad7|"))
    }

    func testABarInTheDeviceKeyCannotShiftTheId() {
        let id = PeerNotificationID.compose(deviceKey: "a|b", notificationID: "n")
        XCTAssertEqual(PeerNotificationID.decompose(id)?.deviceKey, "a_b")
        XCTAssertEqual(PeerNotificationID.decompose(id)?.notificationID, "n")
    }
}
