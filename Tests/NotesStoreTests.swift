import XCTest

/// Notes on disk in a temporary folder, driven through `NotesStore` with a
/// fake clock, a fake macOS Trash and suite-scoped defaults.
@MainActor
final class NotesStoreTests: XCTestCase {
    private var suiteName = ""
    private var defaults: UserDefaults!
    private var folder: URL!
    private var trashRoot: URL!
    private var clock: FakeClock!
    private var systemTrash: FakeSystemTrash!

    override func setUp() async throws {
        suiteName = "notes-tests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent(suiteName, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        trashRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent(suiteName + "-support", isDirectory: true)
            .appendingPathComponent("pocketNotesTrash", isDirectory: true)
        clock = FakeClock(Date())
        systemTrash = FakeSystemTrash()
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suiteName)
        try? FileManager.default.removeItem(at: folder)
        try? FileManager.default.removeItem(at: trashRoot.deletingLastPathComponent())
    }

    /// Where a note at `relativePath` in the notes folder lies once trashed.
    private func trashed(_ relativePath: String) -> URL {
        NotesTrash(root: trashRoot).location(for: folder.appendingPathComponent(relativePath))
    }

    private func inTrash(_ relativePath: String) -> Bool {
        FileManager.default.fileExists(atPath: trashed(relativePath).path)
    }

    private func makeStore() async -> NotesStore {
        let store = NotesStore(defaults: defaults, now: { [clock] in clock!.now }, systemTrash: systemTrash, trash: NotesTrash(root: trashRoot))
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
        let again = NotesStore(defaults: defaults, systemTrash: systemTrash, trash: NotesTrash(root: trashRoot))
        await again.reload()
        XCTAssertEqual(again.folderURL.standardizedFileURL, folder.standardizedFileURL)
        XCTAssertEqual(titles(again), ["A"])
    }

    // MARK: - Delete to the Pocket trash

    private func makeTrashUnusable() throws {
        try FileManager.default.createDirectory(at: trashRoot.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data().write(to: trashRoot)
    }

    func testTheTrashLivesOutsideTheNotesFolder() async throws {
        try makeNote("A.md")
        let store = await makeStore()
        store.delete(try XCTUnwrap(store.notes.first))
        XCTAssertFalse(exists(".pocketNotesTrash"), "an iCloud-synced notes folder would refuse the macOS Trash")
        XCTAssertTrue(inTrash("A.md"))
    }

    func testEachNotesFolderSeesOnlyItsOwnTrashedNotes() async throws {
        try makeNote("A.md")
        let store = await makeStore()
        store.delete(try XCTUnwrap(store.notes.first))
        let other = folder.appendingPathComponent("Other", isDirectory: true)
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        store.setFolder(other)
        await store.reload()
        XCTAssertTrue(store.trashedNotes.isEmpty)
        store.setFolder(folder)
        await store.reload()
        XCTAssertEqual(store.trashedNotes.map(\.title), ["A"])
    }

    func testTheHiddenTrashNextToItMovesIntoTheVisibleOne() async throws {
        let note = folder.appendingPathComponent("Work/Old.md")
        let hiddenTrash = NotesTrash(root: trashRoot.deletingLastPathComponent()
            .appendingPathComponent(".pocketNotesTrash", isDirectory: true))
        let old = hiddenTrash.location(for: note)
        try FileManager.default.createDirectory(at: old.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "old".write(to: old, atomically: true, encoding: .utf8)
        let store = await makeStore()
        XCTAssertFalse(FileManager.default.fileExists(atPath: hiddenTrash.root.path))
        XCTAssertTrue(inTrash("Work/Old.md"))
        XCTAssertEqual(trashRoot.lastPathComponent, "pocketNotesTrash")
        XCTAssertEqual(NotesTrash.standard.root.lastPathComponent, "pocketNotesTrash", "visible: no leading dot")
        store.restore(try XCTUnwrap(store.trashedNotes.first))
        XCTAssertTrue(exists("Work/Old.md"))
    }

    func testATrashLeftInTheNotesFolderMovesToThePocketTrash() async throws {
        try makeNote(".pocketNotesTrash/Work/Old.md")
        let store = await makeStore()
        XCTAssertFalse(exists(".pocketNotesTrash"))
        XCTAssertTrue(inTrash("Work/Old.md"))
        store.restore(try XCTUnwrap(store.trashedNotes.first))
        XCTAssertTrue(exists("Work/Old.md"))
    }

    func testDeleteMovesTheNoteIntoThePocketTrashKeepingItsPath() async throws {
        try makeNote("Work/Plan.md")
        try makeNote("Keep.md")
        let store = await makeStore()
        let plan = try XCTUnwrap(store.notes.first { $0.title == "Plan" })
        store.delete(plan)
        XCTAssertEqual(titles(store), ["Keep"], "the note leaves the list at once")
        XCTAssertFalse(exists("Work/Plan.md"))
        XCTAssertTrue(inTrash("Work/Plan.md"))
        XCTAssertTrue(systemTrash.trashed.isEmpty, "nothing goes to the macOS Trash yet")
        await store.reload()
        XCTAssertEqual(titles(store), ["Keep"], "trashed notes are not notes")
        XCTAssertNil(store.lastError)
    }

    func testTwoSameTitledDeletesBothSurvive() async throws {
        try makeNote("Plan.md", text: "first")
        let store = await makeStore()
        store.delete(try XCTUnwrap(store.notes.first))
        try makeNote("Plan.md", text: "second")
        await store.reload()
        store.delete(try XCTUnwrap(store.notes.first))
        let texts = try ["Plan.md", "Plan 2.md"].map {
            try String(contentsOf: trashed($0), encoding: .utf8)
        }
        XCTAssertEqual(Set(texts), ["first", "second"])
    }

    func testObsidianTrashIsLeftAlone() async throws {
        try makeNote(".trash/Old.md")
        try makeNote("A.md")
        let store = await makeStore()
        XCTAssertEqual(titles(store), ["A"])
        store.delete(try XCTUnwrap(store.notes.first))
        await store.reload()
        XCTAssertEqual(store.trashedNotes.map(\.title), ["A"])
        XCTAssertTrue(exists(".trash/Old.md"))
    }

    func testUndoPutsTheDeletedNoteBackWhereItWas() async throws {
        try makeNote("Work/Plan.md", text: "plan")
        let store = await makeStore()
        store.delete(try XCTUnwrap(store.notes.first))
        XCTAssertEqual(store.pendingUndo?.count, 1)
        store.undo()
        XCTAssertNil(store.pendingUndo)
        XCTAssertTrue(exists("Work/Plan.md"))
        XCTAssertFalse(inTrash("Work/Plan.md"))
        await store.reload()
        XCTAssertEqual(titles(store), ["Plan"])
        XCTAssertTrue(store.trashedNotes.isEmpty)
    }

    func testANewDeleteReplacesTheUndo() async throws {
        try makeNote("A.md")
        try makeNote("B.md")
        let store = await makeStore()
        store.delete(try XCTUnwrap(store.notes.first { $0.title == "A" }))
        let first = try XCTUnwrap(store.pendingUndo)
        store.delete(try XCTUnwrap(store.notes.first { $0.title == "B" }))
        XCTAssertNotEqual(store.pendingUndo, first)
        store.dismissUndo(first)
        XCTAssertNotNil(store.pendingUndo, "an old toast timing out leaves the new one")
        store.undo()
        XCTAssertTrue(exists("B.md"))
        XCTAssertFalse(exists("A.md"), "undo is for the last delete only")
    }

    func testFailedDeleteKeepsTheNoteAndSaysSo() async throws {
        try makeNote("A.md")
        // A file where the trash folder should be: the move cannot happen.
        try makeTrashUnusable()
        let store = await makeStore()
        store.delete(try XCTUnwrap(store.notes.first))
        XCTAssertNotNil(store.lastError)
        XCTAssertEqual(titles(store), ["A"])
        XCTAssertTrue(exists("A.md"))
        XCTAssertNil(store.pendingUndo)
    }

    // MARK: - Delete from the editor

    func testDeleteFromTheEditorAfterATitleEditDeletesTheRenamedNote() async throws {
        try makeNote("A.md")
        let store = await makeStore()
        store.open(try XCTUnwrap(store.notes.first))
        store.editorTitle = "B"
        store.commitTitle()
        store.deleteOpenNote()
        XCTAssertNil(store.openNote, "the editor closes")
        XCTAssertFalse(exists("A.md"))
        XCTAssertFalse(exists("B.md"))
        XCTAssertTrue(inTrash("B.md"))
        XCTAssertNil(store.lastError)
    }

    func testDeleteFromTheEditorWithAnUncommittedTitleStillDeletes() async throws {
        try makeNote("A.md")
        let store = await makeStore()
        store.open(try XCTUnwrap(store.notes.first))
        store.editorTitle = "B"
        store.deleteOpenNote()
        XCTAssertNil(store.openNote)
        XCTAssertTrue(store.notes.isEmpty)
        XCTAssertFalse(exists("A.md"))
        XCTAssertFalse(exists("B.md"))
        XCTAssertNil(store.lastError)
    }

    func testDeleteRightAfterTypingKeepsTheTypedTextForUndo() async throws {
        try makeNote("A.md", text: "old")
        let store = await makeStore()
        store.open(try XCTUnwrap(store.notes.first))
        store.editorText = "typed"
        store.editorChanged()
        store.deleteOpenNote()
        XCTAssertNil(store.openNote)
        store.undo()
        XCTAssertEqual(try String(contentsOf: folder.appendingPathComponent("A.md"), encoding: .utf8), "typed")
    }

    func testDeletingTheOpenNoteFromTheListClosesTheEditor() async throws {
        try makeNote("A.md")
        let store = await makeStore()
        let note = try XCTUnwrap(store.notes.first)
        store.open(note)
        store.delete(note)
        XCTAssertNil(store.openNote)
    }

    func testFailedDeleteFromTheEditorKeepsItOpen() async throws {
        try makeNote("A.md")
        try makeTrashUnusable()
        let store = await makeStore()
        store.open(try XCTUnwrap(store.notes.first))
        store.deleteOpenNote()
        XCTAssertNotNil(store.openNote, "the error shows where Delete was pressed")
        XCTAssertNotNil(store.lastError)
        XCTAssertTrue(exists("A.md"))
    }
    // MARK: - Trash screen

    func testTrashListsDeletedNotesWithTheirOrigin() async throws {
        try makeNote("Work/Plan.md")
        let store = await makeStore()
        XCTAssertTrue(store.trashedNotes.isEmpty)
        store.delete(try XCTUnwrap(store.notes.first))
        let item = try XCTUnwrap(store.trashedNotes.first)
        XCTAssertEqual(store.trashedNotes.count, 1)
        XCTAssertEqual(item.title, "Plan")
        XCTAssertEqual(item.originPath, "Work/Plan.md")
        XCTAssertLessThan(abs(item.trashedAt.timeIntervalSinceNow), 60)
    }

    func testRestoreRecreatesAMissingSubfolder() async throws {
        try makeNote("Work/Plan.md")
        let store = await makeStore()
        store.delete(try XCTUnwrap(store.notes.first))
        try FileManager.default.removeItem(at: folder.appendingPathComponent("Work"))
        store.restore(try XCTUnwrap(store.trashedNotes.first))
        XCTAssertTrue(exists("Work/Plan.md"))
        XCTAssertTrue(store.trashedNotes.isEmpty)
        XCTAssertNil(store.lastError)
    }

    func testTrashActionsRetireTheUndoToast() async throws {
        try makeNote("A.md")
        let store = await makeStore()
        store.delete(try XCTUnwrap(store.notes.first))
        store.restore(try XCTUnwrap(store.trashedNotes.first))
        XCTAssertNil(store.pendingUndo, "the note it would undo has moved on")
        XCTAssertTrue(exists("A.md"))
    }

    func testARestoredNoteIsNeverHidden() async throws {
        // iCloud marks files inside a hidden folder hidden, and the flag
        // travels with every move: a restored note was invisible to Pocket,
        // Finder and Obsidian alike.
        var inTrashURL = trashed("Work/Plan.md")
        try FileManager.default.createDirectory(at: inTrashURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "plan".write(to: inTrashURL, atomically: true, encoding: .utf8)
        var values = URLResourceValues()
        values.isHidden = true
        try inTrashURL.setResourceValues(values)
        let store = await makeStore()
        store.restore(try XCTUnwrap(store.trashedNotes.first))
        await store.reload()
        XCTAssertEqual(store.notes.map(\.title), ["Plan"])
        var restored = folder.appendingPathComponent("Work/Plan.md")
        restored.removeAllCachedResourceValues()
        XCTAssertEqual(try restored.resourceValues(forKeys: [.isHiddenKey]).isHidden, false)
        inTrashURL.removeAllCachedResourceValues()
    }

    func testRestoreIntoATakenNamePicksAFreeOne() async throws {
        try makeNote("Plan.md", text: "old")
        let store = await makeStore()
        store.delete(try XCTUnwrap(store.notes.first))
        try makeNote("Plan.md", text: "new")
        store.restore(try XCTUnwrap(store.trashedNotes.first))
        XCTAssertEqual(try String(contentsOf: folder.appendingPathComponent("Plan.md"), encoding: .utf8), "new")
        XCTAssertEqual(try String(contentsOf: folder.appendingPathComponent("Plan 2.md"), encoding: .utf8), "old")
    }

    func testDeleteForeverGoesToTheMacOSTrash() async throws {
        try makeNote("A.md")
        try makeNote("B.md")
        let store = await makeStore()
        store.delete(store.notes)
        let a = try XCTUnwrap(store.trashedNotes.first { $0.title == "A" })
        store.deleteForever(a)
        XCTAssertEqual(systemTrash.trashed, ["A.md"])
        XCTAssertEqual(store.trashedNotes.map(\.title), ["B"])
    }

    func testEmptyTrashSendsEverythingToTheMacOSTrash() async throws {
        try makeNote("A.md")
        try makeNote("Work/B.md")
        let store = await makeStore()
        store.delete(store.notes)
        store.emptyTrash()
        XCTAssertEqual(systemTrash.trashed.sorted(), ["A.md", "B.md"])
        XCTAssertTrue(store.trashedNotes.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: trashRoot.path), "nothing is left behind, not even empty folders")
    }

    func testTrashFailuresAreShown() async throws {
        try makeNote("A.md")
        let store = await makeStore()
        store.delete(try XCTUnwrap(store.notes.first))
        systemTrash.failing = true
        store.emptyTrash()
        XCTAssertNotNil(store.lastError)
        XCTAssertEqual(store.trashedNotes.count, 1)
        store.deleteForever(try XCTUnwrap(store.trashedNotes.first))
        XCTAssertNotNil(store.lastError)
    }

    func testTrashScreenOpensAndCloses() async throws {
        try makeNote("A.md")
        let store = await makeStore()
        store.open(try XCTUnwrap(store.notes.first))
        store.showTrash()
        XCTAssertTrue(store.isShowingTrash)
        XCTAssertNil(store.openNote)
        store.closeTrash()
        XCTAssertFalse(store.isShowingTrash)
    }

    // MARK: - Purge

    func testNotesTrashedThirtyDaysAgoMoveToTheMacOSTrash() async throws {
        try makeNote("A.md")
        let store = await makeStore()
        store.delete(try XCTUnwrap(store.notes.first))
        clock.advance(days: 29)
        await store.reload()
        XCTAssertTrue(systemTrash.trashed.isEmpty)
        clock.advance(days: 1.5)
        await store.reload()
        XCTAssertEqual(systemTrash.trashed, ["A.md"])
        XCTAssertTrue(store.trashedNotes.isEmpty)
    }

    func testAnOldNoteDeletedTodayIsNotPurged() async throws {
        let url = try makeNote("Old.md")
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSinceNow: -90 * 86_400)],
            ofItemAtPath: url.path
        )
        let store = await makeStore()
        store.delete(try XCTUnwrap(store.notes.first))
        clock.advance(days: 2)
        await store.reload()
        XCTAssertTrue(systemTrash.trashed.isEmpty, "30 days count from the delete, not the last edit")
        XCTAssertEqual(store.trashedNotes.count, 1)
    }

    func testPurgeRunsAtMostOnceADay() async throws {
        try makeNote("A.md")
        let store = await makeStore()
        store.delete(try XCTUnwrap(store.notes.first))
        clock.advance(days: 29.8)
        await store.reload()
        clock.advance(days: 0.5)
        await store.reload()
        XCTAssertTrue(systemTrash.trashed.isEmpty, "the last purge ran under a day ago")
        clock.advance(days: 0.6)
        await store.reload()
        XCTAssertEqual(systemTrash.trashed, ["A.md"])
    }

    func testPurgeNeverTouchesObsidianTrash() async throws {
        try makeNote(".trash/Old.md")
        let store = await makeStore()
        clock.advance(days: 400)
        await store.reload()
        XCTAssertTrue(systemTrash.trashed.isEmpty)
        XCTAssertTrue(exists(".trash/Old.md"))
    }
}

extension NotesStore {
    /// Scans now and returns once the result is applied.
    func reload() async {
        rescan()
        while let scanTask { await scanTask.value }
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
