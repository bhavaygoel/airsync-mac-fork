import XCTest
@testable import FeatureLogic

final class HelperRestartPolicyTests: XCTestCase {
    func testQuickRetriesGrowAndAreCapped() {
        XCTAssertEqual(HelperRestartPolicy.delay(forAttempt: 1), 0.5)
        XCTAssertEqual(HelperRestartPolicy.delay(forAttempt: 4), 2.0)
        XCTAssertEqual(HelperRestartPolicy.delay(forAttempt: 10), 3.0)
    }

    func testNeverGivesUp() {
        XCTAssertEqual(HelperRestartPolicy.delay(forAttempt: 11), HelperRestartPolicy.slowRetryDelay)
        XCTAssertEqual(HelperRestartPolicy.delay(forAttempt: 500), HelperRestartPolicy.slowRetryDelay)
    }

    func testOddInputIsSafe() {
        XCTAssertEqual(HelperRestartPolicy.delay(forAttempt: 0), 0.5)
        XCTAssertEqual(HelperRestartPolicy.delay(forAttempt: -3), 0.5)
    }
}
