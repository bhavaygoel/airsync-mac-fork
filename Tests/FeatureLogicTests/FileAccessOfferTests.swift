import XCTest
@testable import FeatureLogic

final class FileAccessOfferTests: XCTestCase {
    private let secret = String(repeating: "0a", count: 32)

    private func offer(_ fields: [String: Any]) -> FileAccessOffer? {
        FileAccessOffer(handshake: ["name": "Galaxy S24", "fileAccess": fields])
    }

    func testReadsThePhonesOffer() throws {
        let offer = try XCTUnwrap(offer(["port": 9081, "secret": secret]))
        XCTAssertEqual(offer.url(host: "192.168.1.20"), "http://192.168.1.20:9081/\(secret)/")
    }

    func testAPhoneWithoutAnOfferIsNotMounted() {
        XCTAssertNil(FileAccessOffer(handshake: ["name": "Old phone"]))
        XCTAssertNil(FileAccessOffer(handshake: ["fileAccess": "yes"]))
    }

    func testAnythingButA64DigitSecretAndAPortIsRefused() {
        XCTAssertNil(offer(["port": 9081]))
        XCTAssertNil(offer(["port": 0, "secret": secret]))
        XCTAssertNil(offer(["port": 70_000, "secret": secret]))
        XCTAssertNil(offer(["port": 9081, "secret": ""]))
        XCTAssertNil(offer(["port": 9081, "secret": String(repeating: "/", count: 64)]))
        XCTAssertNil(offer(["port": 9081, "secret": secret + "0"]))
        XCTAssertNil(offer(["port": 9081, "secret": secret.uppercased()]))
    }
}
