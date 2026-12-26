import XCTest
@testable import FeatureLogic

final class MacShortcutAllowlistTests: XCTestCase {
    func testOnlyTickedNamesArePermitted() {
        var list = MacShortcutAllowlist()
        list.setAllowed("Focus Mode On", true)
        XCTAssertTrue(list.permits("Focus Mode On"))
        XCTAssertTrue(list.permits("  Focus Mode On "))
        XCTAssertFalse(list.permits("focus mode on"), "case-sensitive")
        XCTAssertFalse(list.permits("Delete Everything"))
        list.setAllowed("Focus Mode On", false)
        XCTAssertFalse(list.permits("Focus Mode On"))
    }

    func testRejectsControlCharactersAndOverlongNames() {
        XCTAssertNil(MacShortcutAllowlist.sanitized("Run\nrm -rf"))
        XCTAssertNil(MacShortcutAllowlist.sanitized("Tab\there"))
        XCTAssertNil(MacShortcutAllowlist.sanitized(String(repeating: "x", count: 201)))
        XCTAssertNil(MacShortcutAllowlist.sanitized("   "))
        var list = MacShortcutAllowlist()
        list.setAllowed("bad\u{0}name", true)
        XCTAssertTrue(list.names.isEmpty)
        XCTAssertFalse(list.permits("bad\u{0}name"))
    }

    func testDedupesAndCaps() {
        let list = MacShortcutAllowlist(names: ["A", "A", " B ", ""] + (0..<100).map { "S\($0)" })
        XCTAssertEqual(Array(list.names.prefix(2)), ["A", "B"])
        XCTAssertEqual(list.names.count, MacShortcutAllowlist.maxCount)
    }

    func testParsesShortcutsListOutput() {
        XCTAssertEqual(MacShortcutAllowlist.parseShortcutsList("Lock Mac\nDark Mode\n\nLock Mac\r\nMeeting Mode\n"),
                       ["Lock Mac", "Dark Mode", "Meeting Mode"])
    }
}
