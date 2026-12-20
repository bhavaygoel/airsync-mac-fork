import XCTest
@testable import FeatureLogic

final class USBTunnelPlannerTests: XCTestCase {
    func testOpensTunnelsForNewlyPluggedDevices() {
        let plan = USBTunnelPlanner.plan(pluggedIn: ["R5CW123", "PAD7XYZ"], tunneled: ["R5CW123"])
        XCTAssertEqual(plan.open, ["PAD7XYZ"])
        XCTAssertEqual(plan.forget, [])
    }

    func testForgetsUnpluggedDevices() {
        let plan = USBTunnelPlanner.plan(pluggedIn: [], tunneled: ["R5CW123"])
        XCTAssertEqual(plan, .init(open: [], forget: ["R5CW123"]))
    }

    func testIgnoresWifiAdbAndJunk() {
        XCTAssertFalse(USBTunnelPlanner.isUSBSerial("192.168.1.5:5555"))
        XCTAssertFalse(USBTunnelPlanner.isUSBSerial("abc; rm -rf ~"))
        XCTAssertFalse(USBTunnelPlanner.isUSBSerial(""))
        XCTAssertFalse(USBTunnelPlanner.isUSBSerial("ünïcode"))
        XCTAssertTrue(USBTunnelPlanner.isUSBSerial("R5CW1234ABC"))
        XCTAssertEqual(USBTunnelPlanner.plan(pluggedIn: ["192.168.1.5:5555"], tunneled: []).open, [])
    }

    func testReverseArguments() {
        XCTAssertEqual(USBTunnelPlanner.reverseArguments(serial: "R5CW", port: 6996),
                       ["-s", "R5CW", "reverse", "tcp:6996", "tcp:6996"])
    }
}
