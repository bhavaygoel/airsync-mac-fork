import XCTest
@testable import PeerKit

final class PendingRequestsTests: XCTestCase {
    func testAsksOnceAndAnswersEveryWaiter() {
        var requests = PendingRequests<Int>()
        var answers: [Int] = []
        XCTAssertNotNil(requests.add("1") { answers.append($0) })
        XCTAssertNil(requests.add("1") { answers.append($0 * 10) })
        requests.finish("1").forEach { $0(7) }
        XCTAssertEqual(answers, [7, 70])
        XCTAssertFalse(requests.isWaiting(for: "1"))
    }

    func testAnOldTimeoutDoesNotEndANewerRequest() throws {
        var requests = PendingRequests<Int>()
        let old = try XCTUnwrap(requests.add("1") { _ in })
        _ = requests.finish("1")
        let new = try XCTUnwrap(requests.add("1") { _ in })
        XCTAssertTrue(requests.expire("1", old).isEmpty)
        XCTAssertTrue(requests.isWaiting(for: "1"))
        XCTAssertEqual(requests.expire("1", new).count, 1)
        XCTAssertFalse(requests.isWaiting(for: "1"))
    }
}
