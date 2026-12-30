import XCTest
@testable import FeatureLogic

final class ReceivedFileNameTests: XCTestCase {
    func testPlainNamesAreKept() {
        XCTAssertEqual(ReceivedFileName.safe("IMG_20261227.jpg"), "IMG_20261227.jpg")
        XCTAssertEqual(ReceivedFileName.safe("Trip notes v2.pdf"), "Trip notes v2.pdf")
    }

    func testPathsCannotLeaveDownloads() {
        XCTAssertEqual(ReceivedFileName.safe("../../Library/LaunchAgents/evil.plist"), "evil.plist")
        XCTAssertEqual(ReceivedFileName.safe("/etc/passwd"), "passwd")
        XCTAssertEqual(ReceivedFileName.safe("..\\..\\x.txt"), "x.txt")
        XCTAssertEqual(ReceivedFileName.safe("a:b"), "b")
        XCTAssertFalse(ReceivedFileName.safe("../x").contains("/"))
    }

    func testDotNamesAndEmptyNames() {
        XCTAssertEqual(ReceivedFileName.safe(".."), ReceivedFileName.fallback)
        XCTAssertEqual(ReceivedFileName.safe("."), ReceivedFileName.fallback)
        XCTAssertEqual(ReceivedFileName.safe(""), ReceivedFileName.fallback)
        XCTAssertEqual(ReceivedFileName.safe("dir/"), "dir")
        XCTAssertEqual(ReceivedFileName.safe(".zshrc"), "zshrc", "hidden files are made visible")
    }

    func testControlCharactersAreRemoved() {
        XCTAssertEqual(ReceivedFileName.safe("a\nb\u{0}.txt"), "ab.txt")
    }

    func testLongNamesKeepTheirExtension() {
        let safe = ReceivedFileName.safe(String(repeating: "é", count: 300) + ".jpeg")
        XCTAssertLessThanOrEqual(safe.utf8.count, ReceivedFileName.maxBytes)
        XCTAssertTrue(safe.hasSuffix(".jpeg"))
    }

    func testAnIdentifierIsTakenAsItIsOrNotAtAll() {
        XCTAssertEqual(ReceivedFileName.identifier("com.whatsapp"), "com.whatsapp")
        XCTAssertEqual(ReceivedFileName.identifier("9f3c-22_a"), "9f3c-22_a")
        for bad in ["", ".", "..", "../../Library/LaunchAgents/x", "a/b", "a\\b", "a:b", "a\0b", "a b", String(repeating: "a", count: 300)] {
            XCTAssertNil(ReceivedFileName.identifier(bad), bad)
        }
    }
}
