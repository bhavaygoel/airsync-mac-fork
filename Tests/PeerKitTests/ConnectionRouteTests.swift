import XCTest
@testable import PeerKit

final class ConnectionRouteTests: XCTestCase {
    private func route(_ address: String, tunnels: [String] = []) -> ConnectionRoute? {
        ConnectionRoute.classify(targetAddress: address, macTunnelAddresses: tunnels)
    }

    func testHomeNetworkAddressesAreLocalNetwork() {
        XCTAssertEqual(route("192.168.1.20"), .localNetwork)
        XCTAssertEqual(route("172.20.0.4"), .localNetwork)
        XCTAssertEqual(route("10.0.0.7"), .localNetwork)
        XCTAssertEqual(route("fe80::1%en0"), .localNetwork)
    }

    func testLoopbackIsUSB() {
        XCTAssertEqual(route("127.0.0.1"), .usb)
        XCTAssertEqual(route("::1"), .usb)
        XCTAssertEqual(route("[::1]"), .usb)
        XCTAssertEqual(route("localhost"), .usb)
    }

    func testAnAddressOnAMacTunnelIsVPNEvenInAPrivateRange() {
        XCTAssertEqual(route("10.20.30.5", tunnels: ["10.20.30.5"]), .vpn)
        XCTAssertEqual(route(" 10.20.30.5 ", tunnels: ["10.20.30.5"]), .vpn)
        XCTAssertEqual(route("10.20.30.6", tunnels: ["10.20.30.5"]), .localNetwork)
    }

    func testTailscaleRangeIsVPN() {
        XCTAssertEqual(route("100.101.102.103"), .vpn)
        XCTAssertEqual(route("100.64.0.1"), .vpn)
        XCTAssertEqual(route("100.127.255.254"), .vpn)
        XCTAssertEqual(route("100.128.0.1"), .localNetwork)
        XCTAssertEqual(route("100.63.0.1"), .localNetwork)
    }

    func testBluetoothMarker() {
        XCTAssertEqual(route("BLE"), .bluetooth)
    }

    func testMissingAddressGivesNoRoute() {
        XCTAssertNil(route(""))
        XCTAssertNil(route("   "))
    }

    func testOnlyVPNIsRemote() {
        XCTAssertFalse(ConnectionRoute.vpn.isLocal)
        XCTAssertTrue(ConnectionRoute.localNetwork.isLocal)
        XCTAssertTrue(ConnectionRoute.usb.isLocal)
        XCTAssertTrue(ConnectionRoute.bluetooth.isLocal)
    }
}
