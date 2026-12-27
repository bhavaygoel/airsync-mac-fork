import XCTest
@testable import FeatureLogic

final class BluetoothMessagePolicyTests: XCTestCase {
    private func message(_ type: String, _ data: [String: Any] = [:]) -> Data {
        try! JSONSerialization.data(withJSONObject: ["type": type, "data": data])
    }

    func testEverydayMessagesGo() {
        XCTAssertTrue(BluetoothMessagePolicy.maySend(message("clipboardUpdate", ["text": "a", "sensitive": true])))
        XCTAssertTrue(BluetoothMessagePolicy.maySend(message("findDevice", ["action": "start"])))
        XCTAssertTrue(BluetoothMessagePolicy.maySend(message("callControl", ["action": "end"])))
    }

    func testHandshakeImagesAndLargeMessagesStayOnWifi() {
        XCTAssertFalse(BluetoothMessagePolicy.maySend(message("macInfo")))
        XCTAssertFalse(BluetoothMessagePolicy.maySend(message("clipboardImage")))
        let big = message("clipboardUpdate", ["text": String(repeating: "x", count: BluetoothMessagePolicy.maxMessageBytes)])
        XCTAssertFalse(BluetoothMessagePolicy.maySend(big))
        XCTAssertFalse(BluetoothMessagePolicy.maySend(Data("not json".utf8)))
    }

    func testOnlyPhoneMessagesAreAccepted() {
        XCTAssertTrue(BluetoothMessagePolicy.mayReceive(type: "notification"))
        XCTAssertTrue(BluetoothMessagePolicy.mayReceive(type: "findMac"))
        XCTAssertFalse(BluetoothMessagePolicy.mayReceive(type: "device"), "Bluetooth has its own handshake")
        XCTAssertFalse(BluetoothMessagePolicy.mayReceive(type: "clipboardImage"))
        XCTAssertFalse(BluetoothMessagePolicy.mayReceive(type: "macInfo"))
    }

    func testStatusWithBigArtworkSwapsInTheSmallCopy() throws {
        let big = String(repeating: "A", count: 200_000)
        let status = message("status", ["battery": ["level": 80], "music": ["title": "Song", "albumArt": big, "albumArtLite": "small"]])
        let fitted = try XCTUnwrap(BluetoothMessagePolicy.fittedForBluetooth(status))
        XCTAssertTrue(BluetoothMessagePolicy.maySend(fitted))
        let music = try XCTUnwrap(((JSONSerialization.jsonObject(with: fitted) as? [String: Any])?["data"] as? [String: Any])?["music"] as? [String: Any])
        XCTAssertEqual(music["albumArt"] as? String, "small")
        XCTAssertEqual(music["title"] as? String, "Song")
        XCTAssertNil(music["albumArtLite"])
    }

    func testStatusDropsArtworkWhenEvenTheSmallCopyIsTooBig() throws {
        let big = String(repeating: "A", count: 200_000)
        let status = message("status", ["music": ["title": "Song", "albumArt": big, "albumArtLite": big]])
        let fitted = try XCTUnwrap(BluetoothMessagePolicy.fittedForBluetooth(status))
        let music = try XCTUnwrap(((JSONSerialization.jsonObject(with: fitted) as? [String: Any])?["data"] as? [String: Any])?["music"] as? [String: Any])
        XCTAssertNil(music["albumArt"])
        XCTAssertEqual(music["title"] as? String, "Song")
    }

    func testSmallMessagesAreUnchangedAndOtherBigOnesStillFail() {
        let small = message("status", ["music": ["title": "Song"]])
        XCTAssertEqual(BluetoothMessagePolicy.fittedForBluetooth(small), small)
        let bigClip = message("clipboardUpdate", ["text": String(repeating: "x", count: 40_000)])
        XCTAssertNil(BluetoothMessagePolicy.fittedForBluetooth(bigClip))
    }
}
