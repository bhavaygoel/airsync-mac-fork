import XCTest
@testable import PeerKit

final class VPNAddressesTests: XCTestCase {
    func testRecognisesTunnelInterfaces() {
        for name in ["utun0", "utun12", "ipsec0", "ppp0", "wg0", "tun3", "tap1"] {
            XCTAssertTrue(VPNAddresses.isTunnelInterface(name), name)
        }
        for name in ["en0", "en1", "bridge0", "lo0", "awdl0", "llw0", "utunx", "anpi0"] {
            XCTAssertFalse(VPNAddresses.isTunnelInterface(name), name)
        }
    }

    func testAcceptsOnlyPrivateSharedAndUniqueLocalAddresses() {
        for ok in ["10.20.30.5", "172.16.0.1", "172.31.9.9", "192.168.1.2", "100.64.0.1", "100.101.102.103",
                   "fd7a:115c:a1e0::1", "fc00::1"] {
            XCTAssertTrue(VPNAddresses.isVPNReachable(ok), ok)
        }
        for bad in ["8.8.8.8", "100.63.0.1", "100.128.0.1", "172.32.0.1", "127.0.0.1", "169.254.1.1",
                    "fe80::1", "fc::1", "2001:db8::1", "10.0.0", "10.0.0.256", "010.0.0.1", "", "mac.local",
                    "fd00::1::2"] {
            XCTAssertFalse(VPNAddresses.isVPNReachable(bad), bad)
        }
    }

    func testPicksTunnelAddressesOnly() {
        let adapters: [(name: String, address: String)] = [
            ("en0", "192.168.1.20"),          // home Wi-Fi: already in the QR code's host list
            ("utun4", "10.20.30.5"),          // WireGuard
            ("utun5", "100.101.102.103"),     // Tailscale
            ("utun6", "203.0.113.7"),         // a VPN handing out a public address: never offered
            ("utun4", "10.20.30.5"),          // duplicate
            ("bridge100", "192.168.64.1"),
        ]
        XCTAssertEqual(VPNAddresses.addresses(in: adapters), ["10.20.30.5", "100.101.102.103"])
    }

    func testCapsTheNumberOfAddresses() {
        let adapters = (0..<6).map { (name: "utun\($0)", address: "10.0.0.\($0 + 1)") }
        XCTAssertEqual(VPNAddresses.addresses(in: adapters).count, VPNAddresses.maxCount)
    }

    func testQRParameter() {
        XCTAssertEqual(VPNAddresses.qrParameter(["10.20.30.5", "100.101.102.103"]), "vpn=10.20.30.5,100.101.102.103")
        XCTAssertEqual(VPNAddresses.qrParameter(["8.8.8.8"]), nil)
        XCTAssertEqual(VPNAddresses.qrParameter([]), nil)
    }
}
