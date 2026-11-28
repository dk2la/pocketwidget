import XCTest

/// 0.3.4: subfolders as groups in the list, bulk delete, and grouping
/// selected notes into a new subfolder. Same temp-folder setup as
/// `NotesStoreTests`.
@MainActor
final class NotesGroupsTests: XCTestCase {
    private var suiteName = ""
    private var defaults: UserDefaults!
    private var folder: URL!
    private var trashRoot: URL!
    private var systemTrash: FakeSystemTrash!
    private var age: TimeInterval = 0

    override func setUp() async throws {
        suiteName = "notes-groups-tests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent(suiteName, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        trashRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent(suiteName + "-support", isDirectory: true)
            .appendingPathComponent(".pocketNotesTrash", isDirectory: true)
        systemTrash = FakeSystemTrash()
        age = 0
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
        let store = NotesStore(defaults: defaults, systemTrash: systemTrash, trash: NotesTrash(root: trashRoot))
        store.setFolder(folder)
        await store.reload()
        return store
    }

    /// Each note made is older than the one before: make the newest first.
    @discardableResult
    private func makeNote(_ relativePath: String, text: String = "x") throws -> URL {
        let url = folder.appendingPathComponent(relativePath)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
        age += 60
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -age)], ofItemAtPath: url.path)
        return url
    }

    private func exists(_ relativePath: String) -> Bool {
        FileManager.default.fileExists(atPath: folder.appendingPathComponent(relativePath).path)
    }

    private func notes(_ store: NotesStore, _ titles: String...) throws -> [NoteFile] {
        try titles.map { title in try XCTUnwrap(store.notes.first { $0.title == title }, title) }
    }

    // MARK: - Sections

    func testRootNotesComeFirstThenFoldersByTheirNewestNote() async throws {
        try makeNote("Hero.md")
        try makeNote("Work/Q4/Plan.md")
        try makeNote("Loose.md")
        try makeNote("Home/List.md")
        try makeNote("Work/Old.md")
        let store = await makeStore()
        XCTAssertEqual(store.notes.first?.title, "Hero", "the hero is the newest note anywhere")
        let sections = store.sections
        XCTAssertEqual(sections.map(\.path), ["", "Work/Q4", "Home", "Work"])
        XCTAssertEqual(sections.map(\.title), ["", "Work / Q4", "Home", "Work"])
        XCTAssertEqual(sections[0].notes.map(\.title), ["Loose"], "the hero is not repeated among root notes")
        XCTAssertEqual(sections[1].notes.map(\.title), ["Plan"])
    }

    func testAHeroInAFolderStillCountsInItsGroup() async throws {
        try makeNote("Work/Hero.md")
        try makeNote("Work/Next.md")
        let store = await makeStore()
        XCTAssertEqual(store.sections.map(\.path), ["Work"])
        XCTAssertEqual(store.sections[0].notes.map(\.title), ["Hero", "Next"])
    }

    func testNoRootSectionWithoutRootNotes() async throws {
        try makeNote("Hero.md")
        try makeNote("Work/Plan.md")
        let store = await makeStore()
        XCTAssertEqual(store.sections.map(\.path), ["Work"])
    }

    func testCollapsedGroupsSurviveANewStore() async throws {
        try makeNote("Hero.md")
        try makeNote("Work/Plan.md")
        let store = await makeStore()
        XCTAssertFalse(store.isCollapsed("Work"))
        store.toggleCollapsed("Work")
        XCTAssertTrue(store.isCollapsed("Work"))
        let again = await makeStore()
        XCTAssertTrue(again.isCollapsed("Work"))
        again.toggleCollapsed("Work")
        let third = await makeStore()
        XCTAssertFalse(third.isCollapsed("Work"))
    }

    func testVisibleOrderIsTheDrawnOrderWithoutCollapsedRows() async throws {
        try makeNote("Hero.md")
        try makeNote("Work/Plan.md")
        try makeNote("Loose.md")
        try makeNote("Home/List.md")
        let store = await makeStore()
        let id = { (title: String) in store.notes.first { $0.title == title }!.id }
        let order = { (collapsed: Set<String>) in
            NoteSections.visibleOrder(store.sections, hero: store.notes.first?.id) { collapsed.contains($0) }
        }
        XCTAssertEqual(order([]), ["Hero", "Loose", "Plan", "List"].map(id))
        XCTAssertEqual(order(["Work"]), ["Hero", "Loose", "List"].map(id), "a collapsed group's rows are not on screen")
    }

    func testAHeroInAFolderTakesItsRowPlaceInTheOrder() async throws {
        try makeNote("Work/Hero.md")
        try makeNote("Loose.md")
        let store = await makeStore()
        let order = NoteSections.visibleOrder(store.sections, hero: store.notes.first?.id) { _ in false }
        XCTAssertEqual(order.map { URL(fileURLWithPath: $0).lastPathComponent }, ["Loose.md", "Hero.md"])
    }

    // MARK: - Bulk delete

    func testBulkDeleteTrashesAllAndOneUndoBringsThemBack() async throws {
        try makeNote("A.md")
        try makeNote("Work/B.md")
        try makeNote("C.md")
        let store = await makeStore()
        store.delete(try notes(store, "A", "B"))
        XCTAssertEqual(store.notes.map(\.title), ["C"])
        XCTAssertTrue(inTrash("A.md"))
        XCTAssertTrue(inTrash("Work/B.md"))
        XCTAssertEqual(store.pendingUndo?.count, 2)
        store.undo()
        XCTAssertTrue(exists("A.md"))
        XCTAssertTrue(exists("Work/B.md"))
        await store.reload()
        XCTAssertTrue(store.trashedNotes.isEmpty)
    }

    func testPartialBulkDeleteNamesTheNotesThatFailed() async throws {
        try makeNote("A.md")
        let gone = try makeNote("Gone.md")
        let store = await makeStore()
        let batch = try notes(store, "A", "Gone")
        try FileManager.default.removeItem(at: gone)
        store.delete(batch)
        XCTAssertTrue(inTrash("A.md"))
        XCTAssertEqual(store.pendingUndo?.count, 1)
        let error = try XCTUnwrap(store.lastError)
        XCTAssertTrue(error.contains("Gone"))
        XCTAssertFalse(error.contains("A,"))
    }

    // MARK: - Group

    func testGroupMovesNotesIntoAFreeNamedSubfolder() async throws {
        try makeNote("A.md")
        try makeNote("Work/B.md")
        try makeNote("New group/Old.md")
        let store = await makeStore()
        store.group(try notes(store, "A", "B"), named: "New group")
        XCTAssertTrue(exists("New group 2/A.md"), "never merges into an existing folder")
        XCTAssertTrue(exists("New group 2/B.md"))
        XCTAssertFalse(exists("A.md"))
        XCTAssertFalse(exists("Work/B.md"))
        XCTAssertTrue(store.sections.contains { $0.path == "New group 2" }, "the group shows at once")
        XCTAssertEqual(store.pendingUndo?.kind, .grouped)
    }

    func testGroupKeepsNamesAndPicksFreeOnesOnAClash() async throws {
        try makeNote("Plan.md", text: "root")
        try makeNote("Work/Plan.md", text: "work")
        let store = await makeStore()
        store.group(store.notes, named: "Q4")
        let texts = try ["Plan.md", "Plan 2.md"].map {
            try String(contentsOf: folder.appendingPathComponent("Q4/\($0)"), encoding: .utf8)
        }
        XCTAssertEqual(Set(texts), ["root", "work"])
    }

    func testGroupNameIsSanitizedAndDefaults() async throws {
        try makeNote("A.md")
        try makeNote("B.md")
        let store = await makeStore()
        store.group(try notes(store, "A"), named: "  a/b  ")
        XCTAssertTrue(exists("a-b/A.md"))
        store.group(try notes(store, "B"), named: "   ")
        XCTAssertTrue(exists("New group/B.md"))
    }

    func testUndoGroupMovesNotesBackAndRemovesTheEmptyFolder() async throws {
        try makeNote("A.md")
        try makeNote("Work/B.md")
        let store = await makeStore()
        store.group(try notes(store, "A", "B"), named: "Q4")
        store.undo()
        XCTAssertTrue(exists("A.md"))
        XCTAssertTrue(exists("Work/B.md"))
        XCTAssertFalse(exists("Q4"))
    }

    func testUndoGroupKeepsAFolderThatGotOtherNotes() async throws {
        try makeNote("A.md")
        let store = await makeStore()
        store.group(try notes(store, "A"), named: "Q4")
        try makeNote("Q4/Later.md")
        store.undo()
        XCTAssertTrue(exists("A.md"))
        XCTAssertTrue(exists("Q4/Later.md"))
    }

    func testTheOpenNoteFollowsAGroupMove() async throws {
        try makeNote("A.md", text: "old")
        let store = await makeStore()
        let a = try notes(store, "A")[0]
        store.open(a)
        store.editorText = "typed"
        store.editorChanged()
        store.group([a], named: "Q4")
        XCTAssertEqual(store.openNote?.url.lastPathComponent, "A.md")
        XCTAssertEqual(store.openNote?.url.deletingLastPathComponent().lastPathComponent, "Q4")
        XCTAssertEqual(store.editorTitle, "A")
        XCTAssertEqual(try String(contentsOf: folder.appendingPathComponent("Q4/A.md"), encoding: .utf8), "typed")
        store.editorText = "more"
        store.editorChanged()
        store.flush()
        XCTAssertEqual(try String(contentsOf: folder.appendingPathComponent("Q4/A.md"), encoding: .utf8), "more")
        XCTAssertFalse(exists("A.md"), "editing goes on at the new path")
    }

    func testNewNotesStillLandInTheRootFolder() async throws {
        try makeNote("Work/Plan.md")
        let store = await makeStore()
        store.quickCapture("Idea")
        store.create()
        XCTAssertTrue(exists("Idea.md"))
        XCTAssertTrue(exists("Untitled.md"))
    }
}
