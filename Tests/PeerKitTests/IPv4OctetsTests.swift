import XCTest
@testable import PeerKit

final class IPv4OctetsTests: XCTestCase {
    func testReadsOnlyWellFormedAddresses() {
        XCTAssertEqual(IPv4Octets("192.168.1.20")?.bytes, [192, 168, 1, 20])
        XCTAssertEqual(IPv4Octets(" 10.0.0.1 ")?.bytes, [10, 0, 0, 1])
        for bad in ["", "1.2.3", "1.2.3.4.5", "1.2.3.256", "1.2.3.", "01.2.3.4", "+1.2.3.4", "a.b.c.d", "fe80::1", "١.2.3.4"] {
            XCTAssertNil(IPv4Octets(bad), bad)
        }
    }

    func testRanges() {
        for address in ["10.1.2.3", "172.16.0.1", "172.31.255.1", "192.168.0.1"] {
            XCTAssertEqual(IPv4Octets(address)?.isPrivate, true, address)
        }
        for address in ["172.32.0.1", "192.169.0.1", "100.64.0.1", "8.8.8.8"] {
            XCTAssertEqual(IPv4Octets(address)?.isPrivate, false, address)
        }
        XCTAssertEqual(IPv4Octets("100.127.0.1")?.isSharedSpace, true)
        XCTAssertEqual(IPv4Octets("100.128.0.1")?.isSharedSpace, false)
        XCTAssertEqual(IPv4Octets("127.0.0.1")?.isLoopback, true)
    }
}
