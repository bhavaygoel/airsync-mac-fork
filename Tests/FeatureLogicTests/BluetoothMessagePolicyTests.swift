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
}
