import XCTest
@testable import PeerKit

final class ClipboardTests: XCTestCase {
    func testCodecMatchesTheAndroidFormat() throws {
        let plain = try XCTUnwrap(ClipboardPayload(text: "hello", sensitive: false))
        let json = try XCTUnwrap(ClipboardMessageCodec.encode(plain))
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: json) as? [String: Any])
        XCTAssertEqual(object["type"] as? String, "clipboardUpdate")
        let data = try XCTUnwrap(object["data"] as? [String: Any])
        XCTAssertEqual(data["text"] as? String, "hello")
        XCTAssertNil(data["sensitive"], "Android omits the flag when false")

        let secret = try XCTUnwrap(ClipboardPayload(text: "123456", sensitive: true))
        let secretObject = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(ClipboardMessageCodec.encode(secret))) as? [String: Any])
        XCTAssertEqual((secretObject["data"] as? [String: Any])?["sensitive"] as? Bool, true)
    }

    func testDecodeKeepsTheSensitiveFlag() {
        XCTAssertEqual(ClipboardMessageCodec.decode(fields: ["text": "a", "sensitive": true])?.sensitive, true)
        XCTAssertEqual(ClipboardMessageCodec.decode(fields: ["text": "a"])?.sensitive, false)
        XCTAssertNil(ClipboardMessageCodec.decode(fields: ["sensitive": true]))
    }

    func testEmptyAndOversizedTextIsRejected() {
        XCTAssertNil(ClipboardPayload(text: "", sensitive: false))
        XCTAssertNil(ClipboardPayload(text: String(repeating: "x", count: ClipboardPayload.maxTextBytes + 1), sensitive: false))
    }

    func testLogDescriptionNeverContainsTheText() throws {
        let payload = try XCTUnwrap(ClipboardPayload(text: "hunter2", sensitive: true))
        XCTAssertFalse(payload.logDescription.contains("hunter2"))
    }

    func testEchoGuardDropsTheSameTextInsideTheWindowOnly() throws {
        let guardian = ClipboardEchoGuard(window: 3)
        let t0 = Date(timeIntervalSince1970: 100)
        let x = try XCTUnwrap(ClipboardPayload(text: "x", sensitive: false))
        let y = try XCTUnwrap(ClipboardPayload(text: "y", sensitive: false))
        XCTAssertTrue(guardian.admit(x, at: t0))
        XCTAssertFalse(guardian.admit(x, at: t0.addingTimeInterval(1)))
        XCTAssertTrue(guardian.admit(y, at: t0.addingTimeInterval(1.5)))
        XCTAssertTrue(guardian.admit(x, at: t0.addingTimeInterval(2)), "a different clip came in between")
        XCTAssertTrue(guardian.admit(x, at: t0.addingTimeInterval(10)), "outside the window")
    }

    func testPolicy() {
        XCTAssertTrue(PeerMessagePolicy.accepts("notification", from: .primary))
        XCTAssertTrue(PeerMessagePolicy.accepts("clipboardUpdate", from: .peer))
        XCTAssertTrue(PeerMessagePolicy.accepts("userDisconnected", from: .peer))
        XCTAssertTrue(PeerMessagePolicy.accepts("notification", from: .peer), "peers share notifications (fork)")
        XCTAssertTrue(PeerMessagePolicy.accepts("status", from: .peer))
        XCTAssertFalse(PeerMessagePolicy.accepts("call_event", from: .peer))
        XCTAssertTrue(PeerMessagePolicy.accepts("remoteControl", from: .peer), "Mac controls from the Pad (fork)")
        XCTAssertFalse(PeerMessagePolicy.accepts("callControlResponse", from: .peer))
        XCTAssertTrue(PeerMessagePolicy.accepts("device", from: .unidentified))
        XCTAssertFalse(PeerMessagePolicy.accepts("clipboardUpdate", from: .unidentified))
    }
}
