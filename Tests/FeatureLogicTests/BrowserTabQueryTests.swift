import XCTest
@testable import FeatureLogic

final class BrowserTabQueryTests: XCTestCase {
    func testFrontmostBrowserWins() {
        let browser = BrowserTabQuery.pickBrowser(frontmostBundleIdentifier: "com.brave.Browser",
                                                  runningBundleIdentifiers: ["com.apple.Safari", "com.brave.Browser"])
        XCTAssertEqual(browser?.displayName, "Brave")
    }

    func testFallsBackToARunningBrowserWhenTheMenuBarIsFrontmost() {
        let browser = BrowserTabQuery.pickBrowser(frontmostBundleIdentifier: "com.bhavaygoel.airsync-fork",
                                                  runningBundleIdentifiers: ["com.google.Chrome", "com.apple.Finder"])
        XCTAssertEqual(browser?.displayName, "Google Chrome")
    }

    func testNoBrowserRunning() {
        XCTAssertNil(BrowserTabQuery.pickBrowser(frontmostBundleIdentifier: nil, runningBundleIdentifiers: ["com.apple.Finder"]))
    }

    func testScriptsUseTheirOwnBundleIdOnly() {
        for browser in BrowserTabQuery.browsers {
            XCTAssertTrue(browser.script.hasPrefix("tell application id \"\(browser.bundleIdentifier)\""))
        }
    }

    func testValidatesURLs() {
        XCTAssertEqual(BrowserTabQuery.validatedURL(from: " https://example.com/a?b=c \n")?.absoluteString, "https://example.com/a?b=c")
        XCTAssertNotNil(BrowserTabQuery.validatedURL(from: "http://192.168.1.4:8080/"))
        XCTAssertNil(BrowserTabQuery.validatedURL(from: "file:///etc/passwd"))
        XCTAssertNil(BrowserTabQuery.validatedURL(from: "javascript:alert(1)"))
        XCTAssertNil(BrowserTabQuery.validatedURL(from: "chrome://settings"))
        XCTAssertNil(BrowserTabQuery.validatedURL(from: "https://a.com https://b.com"))
        XCTAssertNil(BrowserTabQuery.validatedURL(from: "missing value"))
        XCTAssertNil(BrowserTabQuery.validatedURL(from: nil))
        XCTAssertNil(BrowserTabQuery.validatedURL(from: "https://" + String(repeating: "a", count: 9000) + ".com"))
    }
}
