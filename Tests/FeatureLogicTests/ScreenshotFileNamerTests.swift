import XCTest
@testable import FeatureLogic

final class ScreenshotFileNamerTests: XCTestCase {
    private let date = Date(timeIntervalSince1970: 1_797_808_222) // 2026-12-20 23:10:22 UTC
    private let utc = TimeZone(identifier: "UTC")!

    func testMacStyleName() {
        XCTAssertEqual(ScreenshotFileNamer.fileName(deviceName: "Galaxy S24", date: date, fileExtension: "png", timeZone: utc),
                       "Galaxy S24 Screenshot 2026-12-20 at 23.10.22.png")
    }

    func testAvoidsExistingNames() {
        let first = "Galaxy S24 Screenshot 2026-12-20 at 23.10.22.png"
        XCTAssertEqual(ScreenshotFileNamer.fileName(deviceName: "Galaxy S24", date: date, fileExtension: "png",
                                                    timeZone: utc, existing: [first]),
                       "Galaxy S24 Screenshot 2026-12-20 at 23.10.22 (2).png")
    }

    func testDeviceNameCannotEscapeTheFolder() {
        XCTAssertEqual(ScreenshotFileNamer.safeDeviceName("../../etc/passwd"), "etc passwd")
        XCTAssertEqual(ScreenshotFileNamer.safeDeviceName("a/b:c\nd"), "a b c d")
        XCTAssertEqual(ScreenshotFileNamer.safeDeviceName("///"), "Device")
        XCTAssertFalse(ScreenshotFileNamer.fileName(deviceName: "../x", date: date, fileExtension: "png").contains("/"))
    }

    func testLongNamesAreShortened() {
        XCTAssertEqual(ScreenshotFileNamer.safeDeviceName(String(repeating: "n", count: 100)).count, 40)
    }
}
