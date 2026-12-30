import XCTest
@testable import PeerKit

final class ClipboardImageTests: XCTestCase {
    private let pngHeader: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
    private let jpegHeader: [UInt8] = [0xFF, 0xD8, 0xFF, 0xE0]

    private func png(_ size: Int = 64) -> Data { Data(pngHeader + [UInt8](repeating: 7, count: size)) }
    private func jpeg(_ size: Int = 64) -> Data { Data(jpegHeader + [UInt8](repeating: 9, count: size)) }

    private func imageFields(_ data: Data, mime: String = "image/png") -> [String: Any] {
        ["mime": mime, "image": data.base64EncodedString()]
    }

    // MARK: Payload and codec

    func testRecognisesPngAndJpegOnly() {
        XCTAssertEqual(ClipboardImagePayload.detectFormat(png()), .png)
        XCTAssertEqual(ClipboardImagePayload.detectFormat(jpeg()), .jpeg)
        XCTAssertNil(ClipboardImagePayload.detectFormat(Data("GIF89a....".utf8)))
        XCTAssertNil(ClipboardImagePayload.detectFormat(Data("<svg onload=…>".utf8)))
    }

    func testDeclaredFormatMustMatchTheBytes() {
        XCTAssertNotNil(ClipboardImagePayload(format: .png, data: png()))
        XCTAssertNil(ClipboardImagePayload(format: .jpeg, data: png()))
    }

    func testSizeLimit() {
        XCTAssertNotNil(ClipboardImagePayload(format: .png, data: png(ClipboardImagePayload.maxBytes - 8)))
        XCTAssertNil(ClipboardImagePayload(format: .png, data: png(ClipboardImagePayload.maxBytes)))
    }

    func testCodecRoundTrip() throws {
        let payload = try XCTUnwrap(ClipboardImagePayload(format: .jpeg, data: jpeg()))
        let json = try XCTUnwrap(ClipboardImageCodec.encode(payload))
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: json) as? [String: Any])
        XCTAssertEqual(object["type"] as? String, "clipboardImage")
        let decoded = ClipboardImageCodec.decode(fields: try XCTUnwrap(object["data"] as? [String: Any]))
        XCTAssertEqual(decoded, payload)
    }

    func testCodecRejectsBadInput() {
        XCTAssertNil(ClipboardImageCodec.decode(fields: ["mime": "image/gif", "image": png().base64EncodedString()]))
        XCTAssertNil(ClipboardImageCodec.decode(fields: ["mime": "image/png", "image": "not base64!!"]))
        XCTAssertNil(ClipboardImageCodec.decode(fields: ["mime": "image/png"]))
        let huge = String(repeating: "A", count: ClipboardImagePayload.maxBytes * 2)
        XCTAssertNil(ClipboardImageCodec.decode(fields: ["mime": "image/png", "image": huge]))
    }

    // MARK: Hub

    private final class RecordingImageSink: ClipboardImageSink {
        private(set) var images: [(ClipboardImagePayload, String)] = []
        func applyClipboardImage(_ payload: ClipboardImagePayload, from device: DeviceDescriptor) {
            images.append((payload, device.name))
        }
    }

    private var f: HubFixture!
    private let sink = RecordingImageSink()
    private let s24 = FakeSocket("s24"), pad = FakeSocket("pad"), old = FakeSocket("old")

    override func setUp() {
        super.setUp()
        f = HubFixture()
        f.hub.imageSink = sink
        f.connect(s24)
        f.handshake(s24, capable(Handshake.android(id: "s24", name: "Galaxy S24")))
        f.handshake(pad, capable(Handshake.android(id: "pad7", name: "Xiaomi Pad 7")))
        f.handshake(old, Handshake.android(id: "old", name: "Stock app"))
    }

    private func capable(_ fields: [String: Any]) -> [String: Any] {
        var fields = fields
        fields["capabilities"] = ["clipboardText", "clipboardImage", "notifications", "mirroring", "calls", "media"]
        return fields
    }

    private func imagesSent(to socket: FakeSocket) -> Int {
        f.transport.types(to: socket.id).filter { $0 == "clipboardImage" }.count
    }

    func testImageFromPhoneReachesMacAndCapablePeersOnly() {
        XCTAssertEqual(f.hub.route(type: "clipboardImage", fields: imageFields(png()), from: s24.id), .handled)
        XCTAssertEqual(sink.images.count, 1)
        XCTAssertEqual(sink.images.first?.1, "Galaxy S24")
        XCTAssertEqual(imagesSent(to: pad), 1)
        XCTAssertEqual(imagesSent(to: old), 0, "a stock client never gets a message type it doesn't know")
        XCTAssertEqual(imagesSent(to: s24), 0)
    }

    func testImageFromAStockClientIsIgnored() {
        _ = f.hub.route(type: "clipboardImage", fields: imageFields(png()), from: old.id)
        XCTAssertTrue(sink.images.isEmpty)
    }

    func testInvalidImageIsIgnored() {
        _ = f.hub.route(type: "clipboardImage", fields: imageFields(Data("hello".utf8)), from: s24.id)
        XCTAssertTrue(sink.images.isEmpty)
        XCTAssertEqual(imagesSent(to: pad), 0)
    }

    func testRepeatedImageIsDropped() {
        _ = f.hub.route(type: "clipboardImage", fields: imageFields(png()), from: s24.id)
        f.clock.advance(1)
        _ = f.hub.route(type: "clipboardImage", fields: imageFields(png()), from: pad.id)
        XCTAssertEqual(sink.images.count, 1)
        XCTAssertEqual(imagesSent(to: s24), 0)
    }

    func testMacImageGoesToCapableDevices() throws {
        let image = try XCTUnwrap(ClipboardImagePayload(format: .jpeg, data: jpeg()))
        XCTAssertEqual(f.hub.broadcastMacClipboardImage(image), .sent(deviceCount: 2, toMainDevice: true))
        XCTAssertEqual(f.hub.broadcastMacClipboardImage(image), .suppressedAsEcho)
        XCTAssertEqual(imagesSent(to: old), 0)
    }

    func testScreenshotGoesToTheMacOnly() {
        var fields = imageFields(png())
        fields["origin"] = "screenshot"
        _ = f.hub.route(type: "clipboardImage", fields: fields, from: s24.id)
        XCTAssertEqual(sink.images.first?.0.origin, .screenshot)
        XCTAssertEqual(imagesSent(to: pad), 0)
    }

    func testUnknownOriginIsTreatedAsClipboard() {
        var fields = imageFields(png())
        fields["origin"] = "somethingNew"
        XCTAssertEqual(ClipboardImageCodec.decode(fields: fields)?.origin, .clipboard)
    }

    func testOriginRoundTrip() throws {
        let shot = try XCTUnwrap(ClipboardImagePayload(format: .png, data: png(), origin: .screenshot))
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(ClipboardImageCodec.encode(shot))) as? [String: Any])
        XCTAssertEqual(ClipboardImageCodec.decode(fields: try XCTUnwrap(object["data"] as? [String: Any]))?.origin, .screenshot)
    }

    func testImageBytesNeverReachTheLog() {
        _ = f.hub.route(type: "clipboardImage", fields: imageFields(png()), from: s24.id)
        let base64 = png().base64EncodedString()
        XCTAssertFalse(f.logger.lines.contains { $0.contains(base64) })
    }
}
