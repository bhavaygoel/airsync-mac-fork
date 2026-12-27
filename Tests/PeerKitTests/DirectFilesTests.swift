import XCTest
@testable import PeerKit

final class DirectFilesTests: XCTestCase {
    private let id = "6F9619FF-8B86-D011-B42D-00C04FC964FF"

    func testSafeNameDropsFoldersAndControlCharacters() {
        XCTAssertEqual(DirectFiles.safeName("../../etc/passwd"), "passwd")
        XCTAssertEqual(DirectFiles.safeName("report\u{0}.pdf"), "report.pdf")
        XCTAssertEqual(DirectFiles.safeName("a\\b.txt"), "ab.txt")
        XCTAssertNil(DirectFiles.safeName(".hidden"))
        XCTAssertNil(DirectFiles.safeName(".."))
        XCTAssertNil(DirectFiles.safeName("   "))
        XCTAssertEqual(DirectFiles.safeName(String(repeating: "x", count: 500))?.count, DirectFiles.maxNameLength)
    }

    func testChunkCount() {
        XCTAssertEqual(DirectFiles.chunkCount(size: 0), 0)
        XCTAssertEqual(DirectFiles.chunkCount(size: 1), 1)
        XCTAssertEqual(DirectFiles.chunkCount(size: Int64(DirectFiles.chunkBytes)), 1)
        XCTAssertEqual(DirectFiles.chunkCount(size: Int64(DirectFiles.chunkBytes) + 1), 2)
    }

    func testOfferRejectsBadIDsAndOversizeFiles() {
        XCTAssertNil(DirectFiles.offerFields(.init(id: "nope", name: "a.txt", size: 1, mimeType: "text/plain")))
        XCTAssertNil(DirectFiles.offerFields(.init(id: id, name: "a.txt", size: DirectFiles.maxFileBytes + 1, mimeType: "")))
        let fields = DirectFiles.offerFields(.init(id: id, name: "dir/a.txt", size: 10, mimeType: "text/plain"))
        XCTAssertEqual(fields?["name"] as? String, "a.txt")
        XCTAssertEqual(fields?["chunks"] as? Int, 1)
    }

    func testChunkAndDoneValidation() {
        XCTAssertNil(DirectFiles.chunkFields(id: id, index: 0, data: Data()))
        XCTAssertNil(DirectFiles.chunkFields(id: id, index: -1, data: Data([1])))
        XCTAssertNil(DirectFiles.chunkFields(id: id, index: 0, data: Data(count: DirectFiles.chunkBytes + 1)))
        XCTAssertEqual(DirectFiles.chunkFields(id: id, index: 2, data: Data([1, 2]))?["data"] as? String, "AQI=")
        XCTAssertNil(DirectFiles.doneFields(id: id, sha256Hex: "ABC"))
        XCTAssertNotNil(DirectFiles.doneFields(id: id, sha256Hex: String(repeating: "a", count: 64)))
    }

    func testDecodeReply() {
        XCTAssertEqual(DirectFiles.decodeReply(fields: ["id": id, "status": "ack", "index": 3])?.index, 3)
        XCTAssertNil(DirectFiles.decodeReply(fields: ["id": id, "status": "ack"]))
        XCTAssertNil(DirectFiles.decodeReply(fields: ["id": id, "status": "weird"]))
        XCTAssertEqual(DirectFiles.decodeReply(fields: ["id": id, "status": "failed", "reason": "disk full"])?.reason, "disk full")
    }
}

final class DirectFilesCommandTests: XCTestCase {
    func testCommandsNeedTheCapabilityAndCarryTheirType() throws {
        let id = UUID().uuidString
        let command = MacToDeviceCommand.fileChunk(id: id, index: 0, data: Data([7]))
        XCTAssertEqual(command.requiredCapability, .directFiles)
        let data = try XCTUnwrap(command.message)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(object["type"] as? String, "fileChunk")
        XCTAssertNil(MacToDeviceCommand.fileCancel(id: "bad").message)
        XCTAssertTrue(DeviceCapabilities.wireNames.contains { $0.name == "directFiles" })
    }
}

final class QuickSharePinCommandTests: XCTestCase {
    func testPinCommand() throws {
        let data = try XCTUnwrap(MacToDeviceCommand.quickSharePin("0427").message)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(object["type"] as? String, "quickSharePin")
        XCTAssertEqual((object["data"] as? [String: Any])?["pin"] as? String, "0427")
        XCTAssertEqual(MacToDeviceCommand.quickSharePin("0427").requiredCapability, .quickSharePin)
        XCTAssertNil(MacToDeviceCommand.quickSharePin("12").message)
        XCTAssertNil(MacToDeviceCommand.quickSharePin("12a4").message)
        XCTAssertNil(MacToDeviceCommand.quickSharePin("١٢٣٤").message)
    }
}
