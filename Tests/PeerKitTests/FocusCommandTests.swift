import XCTest
@testable import PeerKit

final class FocusCommandTests: XCTestCase {
    func testFocusRequestNeedsTheCapability() throws {
        XCTAssertEqual(MacToDeviceCommand.focus(on: true).requiredCapability, .focusSync)
        XCTAssertFalse(DeviceCapabilities.stockAndroid.contains(.focusSync))
        let data = try XCTUnwrap(MacToDeviceCommand.focus(on: false).message)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(json["type"] as? String, "focusRequest")
        XCTAssertEqual((json["data"] as? [String: Any])?["action"] as? String, "off")
        XCTAssertEqual(DeviceCapabilities(wireNames: ["focusSync"]), .focusSync)
    }
}
