import XCTest
@testable import FeatureLogic

final class BLEPacketingTests: XCTestCase {
    private func bytes(_ count: Int) -> Data { Data((0..<count).map { UInt8($0 % 251) }) }

    func testPacketsFitTheWriteLength() {
        for length in [20, 182, 244, 509, 512] {
            let packets = BLEPacketing.split(bytes(5_000), maxPacketLength: length)
            XCTAssertTrue(packets.allSatisfy { $0.count <= length }, "\(length)")
        }
    }

    func testHeaderMatchesTheAndroidFormat() {
        let packets = BLEPacketing.split(bytes(16 * 300), maxPacketLength: 20)
        XCTAssertEqual(packets.count, 300)
        XCTAssertEqual([UInt8](packets[299].prefix(4)), [0x01, 0x2B, 0x01, 0x2C]) // 299 of 300
    }

    func testEmptyOversizedOrTooShortGivesNoPackets() {
        XCTAssertTrue(BLEPacketing.split(Data(), maxPacketLength: 182).isEmpty)
        XCTAssertTrue(BLEPacketing.split(bytes(BLEPacketing.maxMessageBytes + 1), maxPacketLength: 509).isEmpty)
        XCTAssertTrue(BLEPacketing.split(bytes(10), maxPacketLength: 4).isEmpty)
        XCTAssertFalse(BLEPacketing.split(bytes(BLEPacketing.maxMessageBytes), maxPacketLength: 509).isEmpty)
    }

    func testRoundTripsMultiByteText() {
        let text = String(repeating: "Café ☕ नमस्ते 🙂 ", count: 200)
        var assembler = BLEMessageAssembler()
        let packets = BLEPacketing.split(Data(text.utf8), maxPacketLength: 20)
        let results = packets.map { assembler.accept($0) }
        XCTAssertTrue(results.dropLast().allSatisfy { $0 == nil })
        XCTAssertEqual(String(data: results.last!!, encoding: .utf8), text)
    }

    func testALostPacketCostsOneMessageNotTheCharacteristic() {
        var assembler = BLEMessageAssembler()
        BLEPacketing.split(bytes(100), maxPacketLength: 20).dropLast().forEach { XCTAssertNil(assembler.accept($0)) }
        let next = Data("next".utf8)
        XCTAssertEqual(assembler.accept(BLEPacketing.split(next, maxPacketLength: 20)[0]), next)
    }

    func testRejectsMalformedAndOversizedInput() {
        var assembler = BLEMessageAssembler(maxBytes: 50)
        XCTAssertNil(assembler.accept(Data([0, 0, 0])))
        XCTAssertNil(assembler.accept(Data([0, 0, 0, 0, 1])))
        XCTAssertNil(assembler.accept(Data([0, 5, 0, 2, 1])))
        BLEPacketing.split(bytes(100), maxPacketLength: 20).forEach { XCTAssertNil(assembler.accept($0)) }
        let ok = Data("ok".utf8)
        XCTAssertEqual(assembler.accept(BLEPacketing.split(ok, maxPacketLength: 20)[0]), ok)
    }
}
