import XCTest
@testable import FeatureLogic

final class PhoneHotspotTests: XCTestCase {
    private let on = PhoneHotspot.Report(on: true, addresses: ["10.198.138.1"])
    private let now = Date(timeIntervalSince1970: 1_000_000)

    func testReportReadsStateAndKeepsOnlyIPv4() {
        let report = PhoneHotspot.report(fields: ["on": true, "addresses": ["10.1.2.1", "fe80::1", 5, "999.1.1.1", "10.1.2.1"]])
        XCTAssertEqual(report?.on, true)
        XCTAssertEqual(report?.addresses, ["10.1.2.1", "10.1.2.1"])
        XCTAssertNil(PhoneHotspot.report(fields: ["addresses": []]))
        XCTAssertEqual(PhoneHotspot.report(fields: ["on": false])?.addresses, [])
    }

    func testMacOnTheSameSubnetIsOnTheHotspot() {
        XCTAssertTrue(PhoneHotspot.isOnHotspot(macAddresses: ["127.0.0.1", "10.198.138.15"], phoneAddresses: ["10.198.138.1"]))
        XCTAssertFalse(PhoneHotspot.isOnHotspot(macAddresses: ["192.168.1.20"], phoneAddresses: ["10.198.138.1"]))
        XCTAssertFalse(PhoneHotspot.isOnHotspot(macAddresses: ["10.198.138.15"], phoneAddresses: []))
    }

    func testJoinsAfterTheMacAskedEvenOnOtherWiFi() {
        let asked = now.addingTimeInterval(-30)
        XCTAssertTrue(PhoneHotspot.shouldJoin(report: on, macOnHotspot: false, macHasWiFi: true, requestedAt: asked, now: now, autoJoin: false, ssid: "Bhavay's S24"))
        let longAgo = now.addingTimeInterval(-600)
        XCTAssertFalse(PhoneHotspot.shouldJoin(report: on, macOnHotspot: false, macHasWiFi: true, requestedAt: longAgo, now: now, autoJoin: true, ssid: "S24"))
    }

    func testAutoJoinOnlyWhenTheMacHasNoWiFi() {
        XCTAssertTrue(PhoneHotspot.shouldJoin(report: on, macOnHotspot: false, macHasWiFi: false, requestedAt: nil, now: now, autoJoin: true, ssid: "S24"))
        XCTAssertFalse(PhoneHotspot.shouldJoin(report: on, macOnHotspot: false, macHasWiFi: false, requestedAt: nil, now: now, autoJoin: false, ssid: "S24"))
        XCTAssertFalse(PhoneHotspot.shouldJoin(report: on, macOnHotspot: false, macHasWiFi: true, requestedAt: nil, now: now, autoJoin: true, ssid: "S24"))
    }

    func testNoJoinWhenOffAlreadyOnOrNoName() {
        let off = PhoneHotspot.Report(on: false, addresses: [])
        XCTAssertFalse(PhoneHotspot.shouldJoin(report: off, macOnHotspot: false, macHasWiFi: false, requestedAt: now, now: now, autoJoin: true, ssid: "S24"))
        XCTAssertFalse(PhoneHotspot.shouldJoin(report: on, macOnHotspot: true, macHasWiFi: false, requestedAt: now, now: now, autoJoin: true, ssid: "S24"))
        XCTAssertFalse(PhoneHotspot.shouldJoin(report: on, macOnHotspot: false, macHasWiFi: false, requestedAt: now, now: now, autoJoin: true, ssid: ""))
    }

    func testWiFiNames() {
        XCTAssertTrue(PhoneHotspot.isValidSSID("Bhavay's S24"))
        XCTAssertFalse(PhoneHotspot.isValidSSID(""))
        XCTAssertFalse(PhoneHotspot.isValidSSID(String(repeating: "a", count: 33)))
        XCTAssertFalse(PhoneHotspot.isValidSSID("bad\nname"))
    }

    func testJoinOutput() {
        XCTAssertEqual(PhoneHotspot.joinResult(output: "\n"), .joined)
        XCTAssertEqual(PhoneHotspot.joinResult(output: "Could not find network S24."), .notFoundYet)
        if case .failed = PhoneHotspot.joinResult(output: "Failed to join network S24.\nError: -3900") {} else { XCTFail() }
    }
}
