import XCTest

/// Where an account's WebKit store lives on disk and how its size is read.
final class WebClientStorageSizeTests: XCTestCase {
    func testFolderFollowsWebKitsLayoutWithALowercasedID() {
        let id = UUID(uuidString: "B4B67BD2-51B5-4D2B-AF85-17920643DD51")!
        let folder = WebClientStorageSize.folder(
            dataStoreID: id, library: URL(fileURLWithPath: "/Users/me/Library"), bundleID: "com.dk2la.pocket"
        )
        XCTAssertEqual(
            folder.path,
            "/Users/me/Library/WebKit/com.dk2la.pocket/WebsiteDataStore/b4b67bd2-51b5-4d2b-af85-17920643dd51"
        )
    }

    func testMissingFolderHasNoSize() {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        XCTAssertNil(WebClientStorageSize.bytes(in: folder))
    }

    func testSizeCountsFilesInNestedFolders() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let nested = folder.appendingPathComponent("NetworkCache/Version 17", isDirectory: true)
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        XCTAssertEqual(WebClientStorageSize.bytes(in: folder), 0)
        try Data(count: 100_000).write(to: nested.appendingPathComponent("blob"))
        try Data(count: 10).write(to: folder.appendingPathComponent("small"))
        let size = try XCTUnwrap(WebClientStorageSize.bytes(in: folder))
        XCTAssertGreaterThanOrEqual(size, 100_010)
    }
}
