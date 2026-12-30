import XCTest
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif
@testable import FeatureLogic

final class WakeUpSealTests: XCTestCase {
    private let key = SymmetricKey(data: Data(0..<32))
    private let sentAt = Date(timeIntervalSince1970: 1_800_000_000)

    /// Computed with Python's `cryptography`; the phone's WakeupSealTest opens the same value.
    func testMatchesTheReferenceValue() throws {
        let nonce = try AES.GCM.Nonce(data: Data(repeating: 0x33, count: 12))
        let sealed = WakeUpSeal.seal(Data(#"{"macPort":6996}"#.utf8), pairingKey: key, now: sentAt, nonce: nonce)
        XCTAssertEqual(sealed?.base64EncodedString(),
                       "MzMzMzMzMzMzMzMzG5iiVLbN0+xd/uMn2TSuvZHbz+iAzCJvh8Lx8ycLN3xQFTe1ta9dIg==")
    }

    func testTheMessageShowsNothingAboutTheMac() throws {
        let details: [String: Any] = ["macIP": "192.168.1.20", "macName": "My \"Mac\""]
        let first = try XCTUnwrap(WakeUpSeal.message(details: details, pairingKey: key))
        let second = try XCTUnwrap(WakeUpSeal.message(details: details, pairingKey: key))
        XCTAssertNotEqual(first, second, "a new random value every time")
        let fields = try XCTUnwrap(try JSONSerialization.jsonObject(with: first) as? [String: String])
        XCTAssertEqual(Set(fields.keys), ["type", "sealed"])
        XCTAssertEqual(fields["type"], "wakeUpRequest")
        XCTAssertFalse(String(decoding: first, as: UTF8.self).contains("192.168"))
    }
}
