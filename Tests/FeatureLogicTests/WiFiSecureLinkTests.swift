import XCTest
import PhoneSimulator
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif
@testable import FeatureLogic

/// Reference frames computed independently with Python's `cryptography` package; the Android app's
/// WifiSecureLinkTest checks the same ones, so both apps agree on the wire format.
final class WiFiSecureLinkTests: XCTestCase {
    private let keyBytes = Data(0..<32)
    private var key: SymmetricKey { SymmetricKey(data: keyBytes) }

    private let proof = "b22222222222222222222222222222222222222222222222222222222222222222ef9889faf9c602740f8e9303e4dc00e4a6a06d4643c7343efe7545b5bfb1b0b7"
    private let confirm = "a327354cbc7e5d875c373b7e1040f27626d47e19b5f5df898f864f99f3bf748625"
    private let macSealedHello = "00000000000000000c125973e19a54a34c523827b3b88bb8ae9f6e6a58"
    private let phoneSealed0 = "00000000000000005bb80b85f11ba72bbdad6d20a5596964d5c296581373cec0177d"
    private let phoneSealed5 = "00000000000000053be6d3517baecdc07c5c79bb976f70953abc1bbf3c983475479e"
    private let bluetoothProof = "b22222222222222222222222222222222222222222222222222222222222222222e4a9230aeeab42916940d1f8fa3ec29085508c5982a43fdc590bb454c0126b73"

    private func text(_ hex: String) -> String {
        Data(stride(from: 0, to: hex.count, by: 2).map { i in
            UInt8(hex[hex.index(hex.startIndex, offsetBy: i)..<hex.index(hex.startIndex, offsetBy: i + 2)], radix: 16)!
        }).base64EncodedString()
    }

    private let ok = Data([0x01]).base64EncodedString()

    private func started(nonce: UInt8 = 0x11) -> WiFiSecureLink {
        var link = WiFiSecureLink()
        _ = link.begin(sharedKey: key, randomBytes: { _ in Data(repeating: nonce, count: 32) })
        return link
    }

    private func secured() -> WiFiSecureLink {
        var link = started()
        XCTAssertEqual(link.receive(text(proof)), .reply(text(confirm)))
        XCTAssertEqual(link.receive(ok), .secured)
        return link
    }

    // MARK: Handshake

    func testMatchesTheReferenceFrames() {
        var link = WiFiSecureLink()
        let hello = link.begin(sharedKey: key, randomBytes: { _ in Data(repeating: 0x11, count: 32) })
        XCTAssertEqual(hello, (Data([0xA2, 0x01]) + Data(repeating: 0x11, count: 32)).base64EncodedString())
        var ready = secured()
        XCTAssertEqual(ready.seal(Data("hello".utf8)), text(macSealedHello))
        XCTAssertEqual(ready.receive(text(phoneSealed0)), .message(Data("from phone".utf8)))
    }

    func testWorksWithAnIndependentPhone() throws {
        var mac = WiFiSecureLink()
        let phone = SimulatedPhoneLink(key: keyBytes)
        let proof = try XCTUnwrap(phone.proof(forHello: mac.begin(sharedKey: key)))
        guard case .reply(let confirm) = mac.receive(proof) else { return XCTFail("the Mac refused a good proof") }
        XCTAssertEqual(mac.receive(try XCTUnwrap(phone.ok(forConfirm: confirm))), .secured)
        for i in 0..<5 {
            XCTAssertEqual(mac.receive(phone.seal(Data("up \(i)".utf8))!), .message(Data("up \(i)".utf8)))
            XCTAssertEqual(phone.open(mac.seal(Data("down \(i)".utf8))!), Data("down \(i)".utf8))
        }
    }

    func testNothingIsSealedOrReadBeforeTheDeviceHasProvenItself() {
        var link = started()
        XCTAssertNil(link.seal(Data("x".utf8)))
        XCTAssertEqual(link.receive(text(phoneSealed0)), .refused(.outdatedApp), "a message before the handshake")
        link = started()
        _ = link.receive(text(proof))
        XCTAssertNil(link.seal(Data("x".utf8)), "still waiting for the phone's OK")
    }

    func testAnOKWithoutAProofIsRefused() {
        var link = started()
        XCTAssertEqual(link.receive(ok), .refused(.wrongKey))
        XCTAssertFalse(link.isSecured)
    }

    func testAnotherPairingKeyIsRefused() {
        var mac = WiFiSecureLink()
        let phone = SimulatedPhoneLink(key: Data(repeating: 9, count: 32))
        XCTAssertEqual(mac.receive(phone.proof(forHello: mac.begin(sharedKey: key))!), .refused(.wrongKey))
    }

    func testALongFrameIsRefusedUnreadBeforeTheProof() {
        var link = started()
        XCTAssertEqual(link.receive(text(proof) + "AAAA"), .refused(.outdatedApp))
        XCTAssertEqual(link.receive(String(repeating: "A", count: 1_000_000)), .refused(.outdatedApp))
    }

    // MARK: Replays

    func testARecordedProofDoesNotOpenALaterConnection() {
        var link = started(nonce: 0x33)
        XCTAssertEqual(link.receive(text(proof)), .refused(.wrongKey))
    }

    func testAWholeRecordedConnectionCanNotBePlayedBack() {
        // Record everything a phone sent in one connection…
        var mac = WiFiSecureLink()
        let phone = SimulatedPhoneLink(key: keyBytes)
        var recorded = [phone.proof(forHello: mac.begin(sharedKey: key))!]
        guard case .reply(let confirm) = mac.receive(recorded[0]) else { return XCTFail("refused") }
        recorded.append(phone.ok(forConfirm: confirm)!)
        XCTAssertEqual(mac.receive(recorded[1]), .secured)
        recorded.append(phone.seal(Data(#"{"type":"remoteControl"}"#.utf8))!)
        guard case .message = mac.receive(recorded[2]) else { return XCTFail("the original must work") }

        // …and play it into a new one.
        var later = WiFiSecureLink()
        _ = later.begin(sharedKey: key)
        for frame in recorded {
            guard case .refused = later.receive(frame) else { return XCTFail("took a recorded frame") }
        }
        XCTAssertFalse(later.isSecured)
    }

    func testAMessageFromAnEarlierConnectionIsRefused() {
        var mac = WiFiSecureLink()
        let phone = SimulatedPhoneLink(key: keyBytes)
        guard case .reply(let confirm) = mac.receive(phone.proof(forHello: mac.begin(sharedKey: key))!) else { return XCTFail("refused") }
        _ = mac.receive(phone.ok(forConfirm: confirm)!)
        XCTAssertEqual(mac.receive(text(phoneSealed0)), .refused(.brokenMessage), "same counter, other session keys")
    }

    func testTheSameMessageTwiceIsRefused() {
        var link = secured()
        XCTAssertEqual(link.receive(text(phoneSealed0)), .message(Data("from phone".utf8)))
        XCTAssertEqual(link.receive(text(phoneSealed0)), .refused(.brokenMessage))
    }

    func testARemovedMessageIsNoticed() {
        var link = secured()
        XCTAssertEqual(link.receive(text(phoneSealed5)), .refused(.brokenMessage), "messages 0 to 4 never came")
    }

    // MARK: Wrong direction, tampering, other links

    func testTheMacsOwnMessageSentBackIsRefused() {
        var link = secured()
        let own = link.seal(Data("lock".utf8))!
        XCTAssertEqual(link.receive(own), .refused(.brokenMessage))
    }

    func testTheMacsOwnProofIsNotAPhonesProof() {
        var link = started()
        XCTAssertEqual(link.receive(text(confirm)), .refused(.outdatedApp))
    }

    func testAnAlteredMessageIsRefused() {
        for index in [0, 7, 8, 20, 33] {
            var link = secured()
            var frame = Data(base64Encoded: text(phoneSealed0))!
            frame[index] ^= 0x01
            XCTAssertEqual(link.receive(frame.base64EncodedString()), .refused(.brokenMessage), "byte \(index)")
        }
    }

    func testABluetoothProofIsNotAcceptedOverWiFi() {
        var link = started()
        XCTAssertEqual(link.receive(text(bluetoothProof)), .refused(.wrongKey))
    }

    func testClearTextIsNeverRead() {
        var link = started()
        XCTAssertEqual(link.receive(#"{"type":"device","data":{}}"#), .refused(.outdatedApp))
        link = secured()
        XCTAssertEqual(link.receive(#"{"type":"remoteControl"}"#), .refused(.brokenMessage))
        XCTAssertEqual(link.receive(""), .refused(.brokenMessage))
    }

    // MARK: Old apps

    func testAnAppWithoutTheHandshakeIsToldToUpdate() throws {
        // The old format: base64(nonce[12] || ciphertext || tag[16]) with the pairing key itself.
        let old = try XCTUnwrap(AES.GCM.seal(Data(#"{"type":"device","data":{"name":"Galaxy S24"}}"#.utf8), using: key).combined)
        for first in [UInt8](0...255) {
            var frame = old
            frame[0] = first
            var link = started()
            XCTAssertEqual(link.receive(frame.base64EncodedString()), .refused(.outdatedApp), "first byte \(first)")
        }
    }

    func testCloseReasonsFitAWebSocketCloseFrame() {
        for refusal in [WiFiSecureLink.Refusal.outdatedApp, .wrongKey, .brokenMessage, .handshakeTimeout] {
            XCTAssertLessThanOrEqual(refusal.closePayload.count, 125)
            XCTAssertEqual(UInt16(refusal.closePayload[0]) << 8 | UInt16(refusal.closePayload[1]), refusal.rawValue)
        }
    }
}
