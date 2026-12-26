import XCTest
@testable import FeatureLogic

final class ReceivedFilesNoticeTests: XCTestCase {
    func testOneFile() {
        let notice = ReceivedFilesNotice(deviceName: "Galaxy S24", fileNames: ["IMG_1.jpg"], singleFileIsSafeToOpen: true)
        XCTAssertEqual(notice?.title, "File received")
        XCTAssertEqual(notice?.body, "IMG_1.jpg from Galaxy S24, saved in Downloads.")
        XCTAssertEqual(notice?.offersOpen, true)
    }

    func testOneFileNotSafeToOpenOffersOnlyFinder() {
        let notice = ReceivedFilesNotice(deviceName: "Galaxy S24", fileNames: ["setup.command"], singleFileIsSafeToOpen: false)
        XCTAssertEqual(notice?.offersOpen, false)
    }

    func testTwoFiles() {
        let notice = ReceivedFilesNotice(deviceName: "Galaxy S24", fileNames: ["a.jpg", "b.jpg"], singleFileIsSafeToOpen: true)
        XCTAssertEqual(notice?.title, "2 files received")
        XCTAssertEqual(notice?.body, "a.jpg and b.jpg from Galaxy S24, saved in Downloads.")
        XCTAssertEqual(notice?.offersOpen, false, "Open is only for a single file")
    }

    func testManyFilesAreCounted() {
        let notice = ReceivedFilesNotice(deviceName: "Pad", fileNames: ["a", "b", "c", "d"], singleFileIsSafeToOpen: true)
        XCTAssertEqual(notice?.title, "4 files received")
        XCTAssertEqual(notice?.body, "a, b and 2 more from Pad, saved in Downloads.")
    }

    func testUnknownSender() {
        let notice = ReceivedFilesNotice(deviceName: "  ", fileNames: ["a.pdf"], singleFileIsSafeToOpen: true)
        XCTAssertEqual(notice?.body, "a.pdf, saved in Downloads.")
    }

    func testNoFiles() {
        XCTAssertNil(ReceivedFilesNotice(deviceName: "Pad", fileNames: [], singleFileIsSafeToOpen: true))
        XCTAssertNil(ReceivedFilesNotice(deviceName: "Pad", fileNames: [" ", "\n"], singleFileIsSafeToOpen: true))
    }

    func testNamesFromTheNetworkStayOnOneShortLine() {
        XCTAssertEqual(ReceivedFilesNotice.shownName("a\nb\tc"), "a b c")
        let long = ReceivedFilesNotice.shownName(String(repeating: "x", count: 200) + ".jpg")
        XCTAssertEqual(long.count, ReceivedFilesNotice.maxShownNameLength)
        XCTAssertTrue(long.hasSuffix("…"))
    }
}
