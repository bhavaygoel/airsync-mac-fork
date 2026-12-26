import XCTest
@testable import PeerKit

final class NetworkAddressClassifierTests: XCTestCase {
    func testLocalAddresses() {
        for address in ["192.168.1.20", "10.0.0.4", "172.16.0.1", "172.31.255.1", "127.0.0.1", "::1", " 192.168.0.2 "] {
            XCTAssertTrue(NetworkAddressClassifier.isLocal(address), address)
        }
    }

    func testRemoteAddresses() {
        for address in ["100.64.0.9", "172.32.0.1", "8.8.8.8", "", "fe80::1"] {
            XCTAssertFalse(NetworkAddressClassifier.isLocal(address), address)
        }
    }
}
