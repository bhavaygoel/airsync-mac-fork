import XCTest
@testable import FeatureLogic

final class NotificationPrivacyTests: XCTestCase {
    private func visibility(_ package: String = "com.chat", title: String = "Alex", body: String = "See you at 7",
                            privateApps: Set<String> = [], mode: NotificationPrivacy.Mode = .hideUntilClicked) -> NotificationPrivacy.Visibility {
        NotificationPrivacy.visibility(package: package, title: title, body: body, privateApps: privateApps, mode: mode)
    }

    func testOrdinaryNotificationsShow() {
        XCTAssertEqual(visibility(), .normal)
    }

    func testCodesAreHiddenByDefault() {
        XCTAssertEqual(visibility("com.bank", title: "Bank", body: "Your verification code is 482913"), .hidden)
        XCTAssertEqual(NotificationPrivacy.mode(from: nil), .hideUntilClicked)
    }

    func testPrivateAppsAreHidden() {
        XCTAssertEqual(visibility(privateApps: ["com.chat"]), .hidden)
        XCTAssertEqual(visibility(privateApps: ["com.other"]), .normal)
    }

    func testModesApplyToSensitiveOnes() {
        XCTAssertEqual(visibility(privateApps: ["com.chat"], mode: .dontShow), .suppressed)
        XCTAssertEqual(visibility(privateApps: ["com.chat"], mode: .show), .normal)
        XCTAssertEqual(visibility(mode: .dontShow), .normal, "ordinary notifications aren't affected")
    }

    func testUnknownStoredModeFallsBackToDefault() {
        XCTAssertEqual(NotificationPrivacy.mode(from: "loud"), .hideUntilClicked)
        XCTAssertEqual(NotificationPrivacy.mode(from: "dontShow"), .dontShow)
    }
}
