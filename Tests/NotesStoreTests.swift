import XCTest

/// Notes on disk in a temporary folder, driven through `NotesStore` with a
/// fake clock, a fake macOS Trash and suite-scoped defaults.
@MainActor
final class NotesStoreTests: XCTestCase {
    private var suiteName = ""
    private var defaults: UserDefaults!
    private var folder: URL!
    private var clock: FakeClock!
    private var systemTrash: FakeSystemTrash!

    override func setUp() async throws {
        suiteName = "notes-tests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent(suiteName, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        clock = FakeClock(Date())
        systemTrash = FakeSystemTrash()
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suiteName)
        try? FileManager.default.removeItem(at: folder)
    }

    private func makeStore() async -> NotesStore {
        let store = NotesStore(defaults: defaults, now: { [clock] in clock!.now }, systemTrash: systemTrash)
        store.setFolder(folder)
        await store.reload()
        return store
    }

    @discardableResult
    private func makeNote(_ relativePath: String, text: String = "x") throws -> URL {
        let url = folder.appendingPathComponent(relativePath)
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try text.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    private func exists(_ relativePath: String) -> Bool {
        FileManager.default.fileExists(atPath: folder.appendingPathComponent(relativePath).path)
    }

    private func titles(_ store: NotesStore) -> [String] {
        store.notes.map(\.title).sorted()
    }

    // MARK: - Dependencies

    func testChosenFolderIsRememberedInTheInjectedDefaults() async throws {
        try makeNote("A.md")
        _ = await makeStore()
        let again = NotesStore(defaults: defaults, systemTrash: systemTrash)
        await again.reload()
        XCTAssertEqual(again.folderURL.standardizedFileURL, folder.standardizedFileURL)
        XCTAssertEqual(titles(again), ["A"])
    }
}

/// Records what would go to the macOS Trash and removes it from disk, or
/// fails on demand.
final class FakeSystemTrash: SystemTrash, @unchecked Sendable {
    private(set) var trashed: [String] = []
    var failing = false

    func moveToTrash(_ url: URL) throws {
        if failing { throw CocoaError(.fileWriteNoPermission) }
        trashed.append(url.lastPathComponent)
        try FileManager.default.removeItem(at: url)
    }
}
