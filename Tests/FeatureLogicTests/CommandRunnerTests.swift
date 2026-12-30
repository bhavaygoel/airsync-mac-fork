import XCTest
@testable import FeatureLogic

final class CommandRunnerTests: XCTestCase {
    func testReturnsStatusAndOnlyTheOutputAskedFor() throws {
        let script = ["-c", "echo out; echo err >&2; exit 3"]
        XCTAssertEqual(try CommandRunner.run("/bin/sh", script), .init(status: 3, output: ""))
        XCTAssertEqual(try CommandRunner.run("/bin/sh", script, capture: .standardOutput), .init(status: 3, output: "out\n"))
        XCTAssertEqual(try CommandRunner.run("/bin/sh", script, capture: .outputAndErrors), .init(status: 3, output: "out\nerr\n"))
    }

    func testArgumentsAreNotReadByAShell() throws {
        let result = try CommandRunner.run("/bin/echo", ["$(whoami); ls"], capture: .standardOutput)
        XCTAssertEqual(result.output, "$(whoami); ls\n")
        XCTAssertTrue(result.succeeded)
    }

    func testAToolThatPrintsMoreThanThePipeHoldsFinishes() throws {
        let result = try CommandRunner.run("/bin/sh", ["-c", "head -c 300000 /dev/zero | tr '\\0' x"], capture: .standardOutput)
        XCTAssertEqual(result.output.count, 300_000)
    }

    func testAMissingToolThrows() {
        XCTAssertThrowsError(try CommandRunner.run("/nonexistent/tool", []))
    }
}
