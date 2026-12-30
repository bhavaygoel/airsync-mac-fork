import XCTest
@testable import FeatureLogic

final class StagedShareFilesTests: XCTestCase {
    private let id = "6F9619FF-8B86-D011-B42D-00C04FC964FF"

    func testFindsTheFolderOfAStagedCopy() {
        let base = "/Users/me/Library/Group Containers/group.x/Library/Caches/AirSyncShares/\(id)"
        XCTAssertEqual(StagedShareFiles.folder(of: URL(fileURLWithPath: base + "/photo.jpg"))?.path, base)
    }

    func testAUsersOwnFolderIsLeftAlone() {
        for path in ["/Users/me/Documents/AirSyncShares/report.pdf",
                     "/Users/me/AirSyncShares/\(id)/report.pdf",
                     "/Users/me/Library/Caches/AirSyncShares/report.pdf",
                     "/Users/me/Library/Caches/AirSyncShares/\(id)/../report.pdf",
                     "/Users/me/Library/Caches/AirSyncShares/\(id)/sub/report.pdf"] {
            XCTAssertNil(StagedShareFiles.folder(of: URL(fileURLWithPath: path)), path)
        }
    }

    func testRemovesOnlyStagedCopies() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let staged = root.appendingPathComponent("Library/Caches/AirSyncShares/\(id)/a.txt")
        let own = root.appendingPathComponent("AirSyncShares/b.txt")
        for file in [staged, own] {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("x".utf8).write(to: file)
        }
        StagedShareFiles.remove(sent: [staged, own])
        XCTAssertFalse(FileManager.default.fileExists(atPath: staged.deletingLastPathComponent().path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: own.path))
    }
}
