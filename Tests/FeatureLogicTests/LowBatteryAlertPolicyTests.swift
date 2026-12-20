import XCTest
@testable import FeatureLogic

final class LowBatteryAlertPolicyTests: XCTestCase {
    private let policy = LowBatteryAlertPolicy(threshold: 20, rearmMargin: 5)

    func testWarnsOnceWhenDroppingToTheThreshold() {
        XCTAssertFalse(policy.shouldWarn(deviceKey: "pad", level: 40, isCharging: false))
        XCTAssertFalse(policy.shouldWarn(deviceKey: "pad", level: 21, isCharging: false))
        XCTAssertTrue(policy.shouldWarn(deviceKey: "pad", level: 20, isCharging: false))
        XCTAssertFalse(policy.shouldWarn(deviceKey: "pad", level: 15, isCharging: false))
        XCTAssertFalse(policy.shouldWarn(deviceKey: "pad", level: 5, isCharging: false))
    }

    func testNoWarningWhileCharging() {
        XCTAssertFalse(policy.shouldWarn(deviceKey: "pad", level: 10, isCharging: true))
    }

    func testRearmsAfterChargingOrClimbingAboveTheMargin() {
        XCTAssertTrue(policy.shouldWarn(deviceKey: "pad", level: 19, isCharging: false))
        XCTAssertFalse(policy.shouldWarn(deviceKey: "pad", level: 22, isCharging: false), "hovering near the threshold")
        XCTAssertFalse(policy.shouldWarn(deviceKey: "pad", level: 19, isCharging: false))
        _ = policy.shouldWarn(deviceKey: "pad", level: 19, isCharging: true)
        XCTAssertTrue(policy.shouldWarn(deviceKey: "pad", level: 18, isCharging: false))
        _ = policy.shouldWarn(deviceKey: "pad", level: 26, isCharging: false)
        XCTAssertTrue(policy.shouldWarn(deviceKey: "pad", level: 20, isCharging: false))
    }

    func testDevicesAreTrackedSeparately() {
        XCTAssertTrue(policy.shouldWarn(deviceKey: "pad", level: 10, isCharging: false))
        XCTAssertTrue(policy.shouldWarn(deviceKey: "tab", level: 10, isCharging: false))
    }

    func testForgettingADeviceRearmsIt() {
        XCTAssertTrue(policy.shouldWarn(deviceKey: "pad", level: 10, isCharging: false))
        policy.keepOnly(deviceKeys: [])
        XCTAssertTrue(policy.shouldWarn(deviceKey: "pad", level: 10, isCharging: false))
    }
}
