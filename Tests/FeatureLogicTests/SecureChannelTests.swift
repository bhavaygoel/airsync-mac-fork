import XCTest
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif
@testable import FeatureLogic

/// Vectors computed independently with Python's `cryptography` package; the Android app's tests
/// check the same values, so both apps agree on the wire format.
final class SecureChannelTests: XCTestCase {
    private let shared = SymmetricKey(data: Data(0..<32))
    private let macNonce = Data(repeating: 0x11, count: 32)
    private let phoneNonce = Data(repeating: 0x22, count: 32)
    private let channel = "A1520401-7461-4694-8146-2162624A682C"

    private func hex(_ s: String) -> Data {
        var data = Data()
        var index = s.startIndex
        while index < s.endIndex {
            let next = s.index(index, offsetBy: 2)
            data.append(UInt8(s[index..<next], radix: 16)!)
            index = next
        }
        return data
    }

    private let proofHex = "b22222222222222222222222222222222222222222222222222222222222222222e4a9230aeeab42916940d1f8fa3ec29085508c5982a43fdc590bb454c0126b73"
    private let confirmHex = "a33073ed8035564c789620bb3c24833d59794294d8c0e359474a10ca8b885e5bc2"

    private func handshake() -> SecureHandshake {
        SecureHandshake(sharedKey: shared, profile: .bluetooth, randomBytes: { _ in self.macNonce })
    }

    func testHelloCarriesTagVersionAndNonce() {
        XCTAssertEqual(handshake().hello, Data([0xA2, 0x02]) + macNonce)
    }

    func testAcceptsThePhonesProofAndAnswersWithItsOwn() {
        var h = handshake()
        XCTAssertEqual(h.receive(proof: hex(proofHex)), .confirm(hex(confirmHex)))
        XCTAssertNotNil(h.session)
    }

    func testRejectsAProofMadeWithAnotherKey() {
        var proof = hex(proofHex)
        proof[proof.count - 1] ^= 0x01
        var h = handshake()
        XCTAssertEqual(h.receive(proof: proof), .rejected)
        XCTAssertNil(h.session)
    }

    func testRejectsAProofOfTheWrongShape() {
        var h = handshake()
        XCTAssertEqual(h.receive(proof: Data([0x01])), .rejected)
        XCTAssertEqual(h.receive(proof: hex(proofHex).dropLast()), .rejected)
    }

    func testProofForAnotherHelloIsRejected() {
        var other = SecureHandshake(sharedKey: shared, profile: .bluetooth, randomBytes: { _ in Data(repeating: 0x33, count: 32) })
        XCTAssertEqual(other.receive(proof: hex(proofHex)), .rejected, "a recorded proof must not work for a new hello")
    }

    private func session() -> SecureSession {
        var h = handshake()
        _ = h.receive(proof: hex(proofHex))
        return h.session!
    }

    func testSealsTheSameBytesAsTheReference() {
        var s = session()
        XCTAssertEqual(s.seal(Data("hello".utf8), channel: channel),
                       hex("0000000000000000df835f242b4410fe949cf427aa183e155aacd997bb"))
    }

    func testOpensWhatThePhoneSeals() {
        var s = session()
        let frame = hex("00000000000000055582501e4b895bdfc1b7bcbc7b96073717c290e1c22bb62d1fea")
        XCTAssertEqual(s.open(frame, channel: channel), Data("from phone".utf8))
    }

    func testRejectsReplaysAndOldCounters() {
        var s = session()
        let frame = hex("00000000000000055582501e4b895bdfc1b7bcbc7b96073717c290e1c22bb62d1fea")
        XCTAssertNotNil(s.open(frame, channel: channel))
        XCTAssertNil(s.open(frame, channel: channel), "the same message twice is a replay")
    }

    func testRejectsAMessageMovedToAnotherCharacteristic() {
        var s = session()
        let frame = hex("00000000000000055582501e4b895bdfc1b7bcbc7b96073717c290e1c22bb62d1fea")
        XCTAssertNil(s.open(frame, channel: "a1520201-7461-4694-8146-2162624a682c"))
    }

    func testRejectsItsOwnMessagesSentBack() {
        var s = session()
        let mine = s.seal(Data("hello".utf8), channel: channel)!
        XCTAssertNil(s.open(mine, channel: channel), "the other direction uses another key")
    }

    func testRejectsTamperedAndShortFrames() {
        var s = session()
        var frame = hex("00000000000000055582501e4b895bdfc1b7bcbc7b96073717c290e1c22bb62d1fea")
        frame[10] ^= 0x01
        XCTAssertNil(s.open(frame, channel: channel))
        XCTAssertNil(s.open(Data(repeating: 0, count: 10), channel: channel))
    }

    func testCountersGoUp() {
        var s = session()
        let a = s.seal(Data("a".utf8), channel: channel)!
        let b = s.seal(Data("a".utf8), channel: channel)!
        XCTAssertEqual(a.prefix(8), Data(repeating: 0, count: 8))
        XCTAssertEqual(b.prefix(8), Data([0, 0, 0, 0, 0, 0, 0, 1]))
        XCTAssertNotEqual(a, b)
    }

    func testRandomHellosDiffer() {
        let a = SecureHandshake(sharedKey: shared, profile: .bluetooth).hello
        let b = SecureHandshake(sharedKey: shared, profile: .bluetooth).hello
        XCTAssertNotEqual(a, b)
        XCTAssertEqual(a.count, 34)
    }
}

final class SecureLinkTests: XCTestCase {
    private let shared = SymmetricKey(data: Data(0..<32))
    private let proof = "b22222222222222222222222222222222222222222222222222222222222222222e4a9230aeeab42916940d1f8fa3ec29085508c5982a43fdc590bb454c0126b73"
    private let channel = "a1520401-7461-4694-8146-2162624a682c"

    private func hex(_ s: String) -> Data {
        Data(stride(from: 0, to: s.count, by: 2).map { i in
            UInt8(s[s.index(s.startIndex, offsetBy: i)..<s.index(s.startIndex, offsetBy: i + 2)], radix: 16)!
        })
    }

    private func started() -> SecureLink {
        var link = SecureLink(profile: .bluetooth)
        _ = link.begin(sharedKey: shared, randomBytes: { _ in Data(repeating: 0x11, count: 32) })
        return link
    }

    func testNothingIsSealedBeforeThePhoneConfirms() {
        var link = started()
        XCTAssertNil(link.seal(Data("x".utf8), channel: channel))
        guard case .sendConfirm = link.receiveAuth(hex(proof)) else { return XCTFail("expected confirm") }
        XCTAssertNil(link.seal(Data("x".utf8), channel: channel), "still waiting for the phone's OK")
        XCTAssertEqual(link.receiveAuth(Data([0x01])), .authenticated)
        XCTAssertNotNil(link.seal(Data("x".utf8), channel: channel))
        XCTAssertTrue(link.isEncrypted)
    }

    func testAnOKWithoutAHandshakeFails() {
        var link = started()
        XCTAssertEqual(link.receiveAuth(Data([0x01])), .failed, "an old phone app answers OK to anything")
        XCTAssertFalse(link.isEncrypted)
    }

    func testAPhoneRefusalFails() {
        var link = started()
        _ = link.receiveAuth(hex(proof))
        XCTAssertEqual(link.receiveAuth(Data([0x00])), .failed)
        XCTAssertNil(link.seal(Data("x".utf8), channel: channel))
    }

    func testASecondProofFails() {
        var link = started()
        _ = link.receiveAuth(hex(proof))
        XCTAssertEqual(link.receiveAuth(hex(proof)), .failed)
    }

    func testResetDropsTheSession() {
        var link = started()
        _ = link.receiveAuth(hex(proof))
        _ = link.receiveAuth(Data([0x01]))
        link.reset()
        XCTAssertNil(link.seal(Data("x".utf8), channel: channel))
    }
}
