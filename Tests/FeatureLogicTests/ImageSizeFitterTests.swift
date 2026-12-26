import XCTest
@testable import FeatureLogic

final class ImageSizeFitterTests: XCTestCase {
    func testSmallImageFitsOnTheFirstTry() {
        var tried: [ImageSizeFitter.Attempt] = []
        let data = ImageSizeFitter.fit(maxBytes: 1_000) { attempt in
            tried.append(attempt)
            return Data(count: 500)
        }
        XCTAssertEqual(data?.count, 500)
        XCTAssertEqual(tried, [ImageSizeFitter.Attempt(scale: 1, quality: 0.85)])
    }

    func testLowersQualityBeforeShrinking() {
        var tried: [ImageSizeFitter.Attempt] = []
        _ = ImageSizeFitter.fit(maxBytes: 600) { attempt in
            tried.append(attempt)
            return Data(count: Int(1_000 * attempt.scale * attempt.scale * attempt.quality))
        }
        XCTAssertEqual(tried.last, ImageSizeFitter.Attempt(scale: 1, quality: 0.55))
    }

    func testShrinksWhenQualityIsNotEnough() {
        let data = ImageSizeFitter.fit(maxBytes: 200) { attempt in
            Data(count: Int(1_000 * attempt.scale * attempt.scale * attempt.quality))
        }
        XCTAssertNotNil(data)
        XCTAssertLessThanOrEqual(data!.count, 200)
    }

    func testGivesUpWhenNothingFits() {
        XCTAssertNil(ImageSizeFitter.fit(maxBytes: 10) { _ in Data(count: 100) })
        XCTAssertNil(ImageSizeFitter.fit(maxBytes: 10) { _ in nil })
    }
}
