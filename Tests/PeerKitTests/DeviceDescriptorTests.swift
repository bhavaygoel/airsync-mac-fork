import XCTest
@testable import PeerKit

final class DeviceDescriptorTests: XCTestCase {
    func testStockAndroidHandshakeGetsAndroidDefaults() throws {
        let device = try XCTUnwrap(DeviceDescriptor(handshake: Handshake.android(id: "s24", name: "Galaxy S24")))
        XCTAssertEqual(device.platform, .android)
        XCTAssertEqual(device.capabilities, .stockAndroid)
        XCTAssertEqual(device.deviceId, "s24")
        XCTAssertEqual(device.appVersion, "4.2.1")
        XCTAssertEqual(device.targetAddress, "192.168.1.20")
    }

    func testOtherPlatformsDescribeThemselves() throws {
        var fields = Handshake.android(id: "pc", name: "Desktop")
        fields["platform"] = "Windows"
        fields["capabilities"] = ["clipboardText", "somethingNew"]
        let device = try XCTUnwrap(DeviceDescriptor(handshake: fields))
        XCTAssertEqual(device.platform, .windows)
        XCTAssertEqual(device.capabilities, [.clipboardText])
    }

    func testHandshakeWithoutANameIsRejected() {
        var fields = Handshake.android(id: "x", name: "   ")
        XCTAssertNil(DeviceDescriptor(handshake: fields))
        fields.removeValue(forKey: "name")
        XCTAssertNil(DeviceDescriptor(handshake: fields))
    }

    func testLongNamesAreCapped() throws {
        let device = try XCTUnwrap(DeviceDescriptor(handshake: Handshake.android(id: "x", name: String(repeating: "n", count: 500))))
        XCTAssertEqual(device.name.count, DeviceDescriptor.maxNameLength)
    }

    func testCapabilityWireNamesRoundTrip() {
        let caps: DeviceCapabilities = [.clipboardText, .calls]
        XCTAssertEqual(DeviceCapabilities(wireNames: caps.wireNames), caps)
    }
}
