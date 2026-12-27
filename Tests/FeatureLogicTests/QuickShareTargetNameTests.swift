import XCTest
@testable import FeatureLogic

final class QuickShareTargetNameTests: XCTestCase {
    func testSameNameMatches() {
        XCTAssertTrue(QuickShareTargetName.matches(advertised: "Galaxy S24", target: "Galaxy S24"))
    }

    func testCaseSpacingAndApostrophesDoNotMatter() {
        XCTAssertTrue(QuickShareTargetName.matches(advertised: "sam’s  galaxy s24 ", target: "Sam's Galaxy S24"))
        XCTAssertTrue(QuickShareTargetName.matches(advertised: "SAM`S PHONE", target: "Sam’s phone"))
    }

    func testDifferentNamesDoNotMatch() {
        XCTAssertFalse(QuickShareTargetName.matches(advertised: "Galaxy S24", target: "Xiaomi Pad 7"))
        XCTAssertFalse(QuickShareTargetName.matches(advertised: "", target: ""))
        XCTAssertFalse(QuickShareTargetName.matches(advertised: "Galaxy S24 Ultra", target: "Galaxy S24"))
    }
}
