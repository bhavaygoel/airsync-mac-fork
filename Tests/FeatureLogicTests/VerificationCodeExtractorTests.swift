import XCTest
@testable import FeatureLogic

final class VerificationCodeExtractorTests: XCTestCase {
    private func code(_ body: String, title: String = "") -> String? {
        VerificationCodeExtractor.extract(title: title, body: body)
    }

    func testCommonFormats() {
        XCTAssertEqual(code("Your verification code is 482913"), "482913")
        XCTAssertEqual(code("G-728391 is your Google verification code."), "728391")
        XCTAssertEqual(code("Your login code: 123-456"), "123456")
        XCTAssertEqual(code("Use 123 456 to sign in"), "123456")
        XCTAssertEqual(code("Code 12 34 56"), "123456")
        XCTAssertEqual(code("Your PIN is 4821"), "4821")
        XCTAssertEqual(code("2FA code 1234 5678"), "12345678")
        XCTAssertEqual(code("482913", title: "WhatsApp code"), "482913")
        XCTAssertEqual(code("Your code is 123456, valid for 5 minutes."), "123456")
        XCTAssertEqual(code("Your code is 654321."), "654321")
    }

    func testIndianBankMessagePicksTheOtpNotTheAmount() {
        XCTAssertEqual(code("Rs.1500 spent on HDFC Bank Card xx8603 at AMAZON. OTP 482913 valid for 10 min"), "482913")
        XCTAssertEqual(code("₹ 25000 debited. Use OTP 739104 to confirm."), "739104")
        XCTAssertEqual(code("OTP for txn of INR 2,499.00 is 551208. Do not share."), "551208")
    }

    func testNoKeywordMeansNoCode() {
        XCTAssertNil(code("Your order 482913 has shipped"))
        XCTAssertNil(code("Meeting moved to 1530"))
    }

    func testIgnoresYearsDatesTimesAndPhoneNumbers() {
        XCTAssertNil(code("Security update installed on 20-12-2026"))
        XCTAssertNil(code("Login from a new device at 21:30 in 2026"))
        XCTAssertNil(code("Call 9876543210 to verify"), "10 digits is a phone number, not a code")
        XCTAssertNil(code("Confirm your booking for 2027"))
    }

    func testPrefersTheNumberNextToTheKeyword() {
        XCTAssertEqual(code("Order 778899 confirmed. Your delivery code is 4521"), "4521")
    }

    func testKeywordsMatchWholeWordsOnly() {
        XCTAssertNil(code("Barcode scanned: 123456"), "'code' inside 'barcode'")
        XCTAssertNil(code("Spinning class 123456"), "'pin' inside 'spinning'")
    }
}
