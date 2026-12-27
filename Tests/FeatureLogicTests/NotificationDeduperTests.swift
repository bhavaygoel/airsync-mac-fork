import XCTest
@testable import FeatureLogic

final class NotificationDeduperTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_000_000)

    func testTheSameMessageFromASecondDeviceIsSkipped() {
        var d = NotificationDeduper()
        XCTAssertTrue(d.admit(package: "com.chat", title: "Alex", body: "Hi", source: "phone", at: t0))
        XCTAssertFalse(d.admit(package: "com.chat", title: "Alex", body: "Hi", source: "pad", at: t0.addingTimeInterval(3)))
    }

    func testUpdatesFromTheSameDevicePass() {
        var d = NotificationDeduper()
        XCTAssertTrue(d.admit(package: "com.chat", title: "Alex", body: "Hi", source: "phone", at: t0))
        XCTAssertTrue(d.admit(package: "com.chat", title: "Alex", body: "Hi", source: "phone", at: t0.addingTimeInterval(3)))
    }

    func testDifferentMessagesAndOldOnesPass() {
        var d = NotificationDeduper()
        XCTAssertTrue(d.admit(package: "com.chat", title: "Alex", body: "Hi", source: "phone", at: t0))
        XCTAssertTrue(d.admit(package: "com.chat", title: "Alex", body: "Bye", source: "pad", at: t0))
        XCTAssertTrue(d.admit(package: "com.chat", title: "Alex", body: "Hi", source: "pad", at: t0.addingTimeInterval(NotificationDeduper.window + 1)))
    }
}
