import XCTest
@testable import PeerKit

final class DeviceCommandTests: XCTestCase {
    private final class RecordingHandler: DeviceCommandHandler {
        private(set) var received: [(DeviceCommand, String)] = []
        func handle(_ command: DeviceCommand, from device: ConnectedDevice) {
            received.append((command, device.descriptor.name))
        }
    }

    private var f: HubFixture!
    private let handler = RecordingHandler()
    private let s24 = FakeSocket("s24"), pad = FakeSocket("pad")

    override func setUp() {
        super.setUp()
        f = HubFixture()
        f.hub.commandHandler = handler
        f.connect(s24)
        f.handshake(s24, Handshake.android(id: "s24", name: "Galaxy S24"))
        var padFields = Handshake.android(id: "pad7", name: "Xiaomi Pad 7")
        padFields["capabilities"] = ["clipboardText", "findDevice"]
        f.handshake(pad, padFields)
    }

    func testParsesFindMac() {
        XCTAssertEqual(DeviceCommand(type: "findMac", fields: ["action": "start"]), .findMac(ring: true))
        XCTAssertEqual(DeviceCommand(type: "findMac", fields: ["action": "stop"]), .findMac(ring: false))
        XCTAssertNil(DeviceCommand(type: "findMac", fields: ["action": "explode"]))
        XCTAssertNil(DeviceCommand(type: "somethingElse", fields: [:]))
    }

    func testPrimaryAndPeerCanFindTheMac() {
        XCTAssertEqual(f.hub.route(type: "findMac", fields: ["action": "start"], from: pad.id), .handled)
        XCTAssertEqual(f.hub.route(type: "findMac", fields: ["action": "stop"], from: s24.id), .handled)
        XCTAssertEqual(handler.received.map(\.0), [.findMac(ring: true), .findMac(ring: false)])
        XCTAssertEqual(handler.received.map(\.1), ["Xiaomi Pad 7", "Galaxy S24"])
    }

    func testUnidentifiedSessionCannotSendCommands() {
        XCTAssertEqual(f.hub.route(type: "findMac", fields: ["action": "start"], from: FakeSocket("x").id), .dropped)
        XCTAssertTrue(handler.received.isEmpty)
    }

    func testMalformedCommandIsIgnored() {
        _ = f.hub.route(type: "findMac", fields: [:], from: pad.id)
        XCTAssertTrue(handler.received.isEmpty)
    }

    func testRingDeviceNeedsTheCapability() {
        XCTAssertTrue(f.hub.send(.findDevice(ring: true), to: pad.id))
        XCTAssertEqual(f.transport.messages(to: pad.id).last?["type"] as? String, "findDevice")
        XCTAssertEqual((f.transport.messages(to: pad.id).last?["data"] as? [String: Any])?["action"] as? String, "start")
        XCTAssertFalse(f.hub.send(.findDevice(ring: true), to: s24.id), "stock Android doesn't declare findDevice")
    }

    func testStockAndroidDoesNotClaimForkCapabilities() {
        XCTAssertFalse(DeviceCapabilities.stockAndroid.contains(.findDevice))
        XCTAssertFalse(DeviceCapabilities.stockAndroid.contains(.hotspotTrigger))
    }

    func testHotspotRequestNeedsTheCapability() {
        XCTAssertFalse(f.hub.send(.hotspot(on: true), to: pad.id), "the Pad doesn't declare hotspotTrigger")
        let phone = FakeSocket("phone")
        var fields = Handshake.android(id: "phone", name: "Phone")
        fields["capabilities"] = ["clipboardText", "hotspotTrigger"]
        f.handshake(phone, fields)
        XCTAssertTrue(f.hub.send(.hotspot(on: false), to: phone.id))
        let last = f.transport.messages(to: phone.id).last
        XCTAssertEqual(last?["type"] as? String, "hotspotRequest")
        XCTAssertEqual((last?["data"] as? [String: Any])?["action"] as? String, "off")
    }
}
