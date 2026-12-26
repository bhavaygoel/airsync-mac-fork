import XCTest
@testable import PeerKit

final class RecentPhotosTests: XCTestCase {
    private let jpeg = Data([0xFF, 0xD8, 0xFF, 0xE0, 1, 2, 3, 4])
    private let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 9])

    private func item(_ id: String, _ name: String? = "IMG.jpg", at: Double = 1, thumb: Data? = nil) -> [String: Any] {
        var d: [String: Any] = ["id": id, "takenAt": NSNumber(value: at), "thumbnail": (thumb ?? jpeg).base64EncodedString()]
        if let name { d["name"] = name }
        return d
    }

    func testDecodesTheListNewestFirstAndDropsBadEntries() {
        let photos = RecentPhotos.decodeList(fields: ["photos": [
            item("1", at: 1000), item("2", at: 3000), item("2", at: 4000),
            item("../3"), item("4", thumb: Data("not an image".utf8)),
            ["id": "5", "thumbnail": "%%%"],
        ]])
        XCTAssertEqual(photos.map(\.id), ["2", "1"], "duplicates, bad ids, non-images and bad base64 dropped")
        XCTAssertEqual(photos[0].takenAt, Date(timeIntervalSince1970: 3))
    }

    func testCapsTheListAndThumbnailSize() {
        let many = (0..<50).map { item(String($0)) }
        XCTAssertEqual(RecentPhotos.decodeList(fields: ["photos": many]).count, RecentPhotos.maxPhotos)
        let huge = jpeg + Data(count: RecentPhotos.maxThumbnailBytes)
        XCTAssertTrue(RecentPhotos.decodeList(fields: ["photos": [item("1", thumb: huge)]]).isEmpty)
    }

    func testFileNamesCannotEscapeTheFolder() {
        XCTAssertEqual(RecentPhotos.safeFileName("../../etc/passwd", id: "7", format: .jpeg), "passwd.jpg")
        XCTAssertEqual(RecentPhotos.safeFileName(".hidden.png", id: "7", format: .png), "hidden.png")
        XCTAssertEqual(RecentPhotos.safeFileName("IMG_1.HEIC", id: "7", format: .jpeg), "IMG_1.jpg")
        XCTAssertEqual(RecentPhotos.safeFileName(nil, id: "7", format: .jpeg), "Photo 7.jpg")
        XCTAssertEqual(RecentPhotos.safeFileName("a\u{0}b\nc.jpg", id: "7", format: .jpeg), "abc.jpg")
        XCTAssertEqual(RecentPhotos.safeFileName(String(repeating: "x", count: 300), id: "7", format: .jpeg).count, 104)
    }

    func testDecodesAPhotoOnlyWhenTheDataMatches() {
        let ok = RecentPhotos.decodePhoto(fields: ["id": "9", "name": "a.jpg", "mime": "image/jpeg", "image": jpeg.base64EncodedString()])
        XCTAssertEqual(ok, .photo(.init(id: "9", name: "a.jpg", data: jpeg)))
        let lying = RecentPhotos.decodePhoto(fields: ["id": "9", "mime": "image/jpeg", "image": png.base64EncodedString()])
        XCTAssertEqual(lying, .failed(id: "9"))
        XCTAssertEqual(RecentPhotos.decodePhoto(fields: ["id": "9", "error": "gone"]), .failed(id: "9"))
        XCTAssertNil(RecentPhotos.decodePhoto(fields: ["id": "x"]))
    }

    func testRequestsOnlyValidIdsAndClampsTheLimit() throws {
        XCTAssertNil(MacToDeviceCommand.photo(id: "1; rm").message)
        XCTAssertEqual(MacToDeviceCommand.photo(id: "12").requiredCapability, .recentPhotos)
        let data = try XCTUnwrap(MacToDeviceCommand.recentPhotos(limit: 500).message)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual((json["data"] as? [String: Any])?["limit"] as? Int, RecentPhotos.maxPhotos)
    }
}
