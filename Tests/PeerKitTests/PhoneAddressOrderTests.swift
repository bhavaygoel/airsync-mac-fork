import XCTest
@testable import PeerKit

final class PhoneAddressOrderTests: XCTestCase {
    // Example addresses only: a hotspot network and a VPN on another range.
    let adapters: [(name: String, address: String)] = [("en0", "10.20.30.15"), ("utun4", "10.99.99.2")]

    func testPrefersTheMacsOwnNetworkOverTheVPN() {
        let order = PhoneAddressOrder.ordered(["10.99.99.3", "10.20.30.177"], macAdapters: adapters)
        XCTAssertEqual(order, ["10.20.30.177", "10.99.99.3"])
    }

    func testKeepsVPNAddressesLastNotDropped() {
        let order = PhoneAddressOrder.ordered(["10.99.99.3"], macAdapters: adapters)
        XCTAssertEqual(order, ["10.99.99.3"])
    }

    func testOtherAddressesSitBetweenAndOrderIsStable() {
        let order = PhoneAddressOrder.ordered(["10.99.99.3", "192.168.1.4", "10.20.31.8", "10.20.30.9", "192.168.1.4"], macAdapters: adapters)
        XCTAssertEqual(order, ["10.20.30.9", "10.20.31.8", "192.168.1.4", "10.99.99.3"])
    }

    func testUnreadableAddressesDontBreakTheOrder() {
        let order = PhoneAddressOrder.ordered(["fe80::1", "10.20.30.9"], macAdapters: adapters)
        XCTAssertEqual(order, ["10.20.30.9", "fe80::1"])
    }
}
