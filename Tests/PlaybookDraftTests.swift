import XCTest

/// The editor works on a draft: nothing reaches the store until Save, and
/// Save writes exactly one playbook — a new one or the edited one.
@MainActor
final class PlaybookDraftTests: XCTestCase {
    private var folder: URL!
    private var fileURL: URL!

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("playbook-tests-\(UUID().uuidString)")
        fileURL = folder.appendingPathComponent("playbooks.json")
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: folder)
    }

    /// A store with exactly these playbooks, backed by a file of its own.
    private func makeStore(_ playbooks: [Playbook]) throws -> PlaybookStore {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try JSONEncoder().encode(playbooks).write(to: fileURL)
        return PlaybookStore(fileURL: fileURL)
    }

    private func work() -> Playbook {
        Playbook(
            name: "Work",
            icon: "hammer.fill",
            steps: [
                .openApps(id: UUID(), bundleIDs: ["com.apple.Safari"], layout: .leftRight),
                .startTimer(id: UUID(), minutes: 25),
            ]
        )
    }

    // MARK: - Adding

    func testNewDraftStartsEmptyAndCannotBeSaved() {
        let draft = PlaybookDraft(editing: nil)
        XCTAssertTrue(draft.isNew)
        XCTAssertEqual(draft.playbook.name, "")
        XCTAssertTrue(draft.playbook.steps.isEmpty)
        XCTAssertFalse(draft.canSave)
    }

    func testSavingANewDraftAddsOnePlaybook() throws {
        let existing = work()
        let store = try makeStore([existing])
        var draft = PlaybookDraft(editing: nil)
        draft.playbook.name = "Evening"
        draft.playbook.icon = "moon.zzz.fill"
        draft.playbook.steps = [PlaybookStep(kind: .closeOtherApps)]

        XCTAssertTrue(draft.save(to: store))

        XCTAssertEqual(store.playbooks.count, 2)
        XCTAssertEqual(store.playbooks.first, existing)
        XCTAssertEqual(store.playbooks.last, draft.playbook)
        // And it is on disk: a fresh store reads the same list.
        XCTAssertEqual(PlaybookStore(fileURL: fileURL).playbooks, store.playbooks)
    }

    func testANamelessDraftIsNotSaved() throws {
        let store = try makeStore([])
        var draft = PlaybookDraft(editing: nil)
        draft.playbook.name = "   "
        draft.playbook.steps = [PlaybookStep(kind: .closeOtherApps)]

        XCTAssertFalse(draft.canSave)
        XCTAssertFalse(draft.save(to: store))
        XCTAssertTrue(store.playbooks.isEmpty)
    }

    // MARK: - Editing

    func testDraftOfAnExistingPlaybookIsFilledWithIt() {
        let existing = work()
        let draft = PlaybookDraft(editing: existing)
        XCTAssertFalse(draft.isNew)
        XCTAssertEqual(draft.playbook, existing)
        XCTAssertTrue(draft.canSave)
    }

    func testSavingAnEditReplacesThatPlaybookInPlace() throws {
        let first = work()
        let second = Playbook(name: "Clear", steps: [PlaybookStep(kind: .closeOtherApps)])
        let store = try makeStore([first, second])
        var draft = PlaybookDraft(editing: first)
        draft.playbook.name = "Deep work"
        draft.playbook.steps.append(.openURLs(id: UUID(), urls: ["https://example.com"]))

        XCTAssertNotEqual(draft.playbook, first)
        XCTAssertTrue(draft.save(to: store))

        XCTAssertEqual(store.playbooks.count, 2)
        XCTAssertEqual(store.playbooks[0].id, first.id)
        XCTAssertEqual(store.playbooks[0].name, "Deep work")
        XCTAssertEqual(store.playbooks[0].steps.count, 3)
        XCTAssertEqual(store.playbooks[1], second)
    }

    func testAbandonedDraftLeavesTheStoreUntouched() throws {
        // Cancel, Back, or the panel closed by hand: the draft is dropped.
        let existing = work()
        let store = try makeStore([existing])
        let onDisk = try Data(contentsOf: fileURL)

        var edit = PlaybookDraft(editing: existing)
        edit.playbook.name = "Half-typed"
        edit.playbook.steps.removeAll()
        var new = PlaybookDraft(editing: nil)
        new.playbook.name = "Half-made"

        XCTAssertNotEqual(edit.playbook, existing)
        XCTAssertFalse(new.playbook.name.isEmpty)
        XCTAssertEqual(store.playbooks, [existing])
        XCTAssertEqual(try Data(contentsOf: fileURL), onDisk)
    }

    func testSavingAnEditOfAPlaybookRemovedMeanwhileDoesNotBringItBack() throws {
        let existing = work()
        let store = try makeStore([existing])
        var draft = PlaybookDraft(editing: existing)
        draft.playbook.name = "Renamed"
        store.remove(existing)

        draft.save(to: store)

        XCTAssertTrue(store.playbooks.isEmpty)
    }

    // MARK: - Clean-up on save

    func testSaveTrimsWhatTheUserTyped() throws {
        let store = try makeStore([])
        var draft = PlaybookDraft(editing: nil)
        draft.playbook.name = "  Morning "
        draft.playbook.steps = [
            PlaybookStep(kind: .runShortcut, shortcut: " Lights on "),
            PlaybookStep(kind: .setFocus, shortcut: " Work focus"),
            .openURLs(id: UUID(), urls: [" https://a.example ", "", "   ", "https://b.example"]),
        ]

        draft.save(to: store)

        let saved = try XCTUnwrap(store.playbooks.first)
        XCTAssertEqual(saved.name, "Morning")
        XCTAssertEqual(saved.steps.map(\.kind), [.runShortcut, .setFocus, .openURLs])
        XCTAssertEqual(saved.steps[0].shortcut, "Lights on")
        XCTAssertEqual(saved.steps[1].shortcut, "Work focus")
        XCTAssertEqual(saved.steps[2].urls, ["https://a.example", "https://b.example"])
    }

    func testEveryStepKindSurvivesSaveAndReload() throws {
        let store = try makeStore([])
        var draft = PlaybookDraft(editing: nil)
        draft.playbook.name = "All"
        draft.playbook.steps = PlaybookStep.Kind.allCases.map { $0.makeStep() }

        draft.save(to: store)

        let reloaded = PlaybookStore(fileURL: fileURL).playbooks
        XCTAssertEqual(reloaded.first?.steps.map(\.kind), PlaybookStep.Kind.allCases)
    }

    /// The stored shape: only the kind's own fields, under the keys files
    /// have had since steps exist; missing ones fall back.
    func testStepsKeepTheirStoredShape() throws {
        let id = "11111111-1111-1111-1111-111111111111"
        let stored: [(json: String, keys: Set<String>)] = [
            (#"{"kind":"openApps","id":"\#(id)","bundleIDs":["a.b"],"layout":"grid2x2"}"#, ["bundleIDs", "layout"]),
            (#"{"kind":"closeOtherApps","id":"\#(id)"}"#, []),
            (#"{"kind":"runShortcut","id":"\#(id)","name":"x"}"#, ["name"]),
            (#"{"kind":"setFocus","id":"\#(id)","shortcutName":"y"}"#, ["shortcutName"]),
            (#"{"kind":"startTimer","id":"\#(id)","minutes":7}"#, ["minutes"]),
            (#"{"kind":"openURLs","id":"\#(id)","urls":["z"]}"#, ["urls"]),
        ]
        for (json, keys) in stored {
            let step = try JSONDecoder().decode(PlaybookStep.self, from: Data(json.utf8))
            let written = try JSONSerialization.jsonObject(with: JSONEncoder().encode(step)) as? NSDictionary
            XCTAssertEqual(written, try JSONSerialization.jsonObject(with: Data(json.utf8)) as? NSDictionary)
            XCTAssertEqual(Set(try XCTUnwrap(written?.allKeys as? [String])), keys.union(["kind", "id"]))
        }
        let bare = try JSONDecoder().decode(PlaybookStep.self, from: Data(#"{"kind":"startTimer"}"#.utf8))
        XCTAssertEqual(bare.minutes, 0)
    }

    // MARK: - Steps

    func testStepsMoveWithinBounds() {
        var draft = PlaybookDraft(editing: work())
        let ids = draft.playbook.steps.map(\.id)

        draft.moveStep(ids[0], by: -1)
        XCTAssertEqual(draft.playbook.steps.map(\.id), ids)
        draft.moveStep(ids[0], by: 1)
        XCTAssertEqual(draft.playbook.steps.map(\.id), [ids[1], ids[0]])
        draft.moveStep(ids[0], by: 1)
        XCTAssertEqual(draft.playbook.steps.map(\.id), [ids[1], ids[0]])
    }

    // MARK: - Deleting

    func testDeletingRemovesOnlyThatPlaybook() throws {
        let first = work()
        let second = Playbook(name: "Clear", steps: [PlaybookStep(kind: .closeOtherApps)])
        let store = try makeStore([first, second])

        PlaybookDraft(editing: first).delete(from: store)

        XCTAssertEqual(store.playbooks, [second])
        XCTAssertEqual(PlaybookStore(fileURL: fileURL).playbooks, [second])
    }

    func testDeletingANewDraftDoesNothing() throws {
        let existing = work()
        let store = try makeStore([existing])

        PlaybookDraft(editing: nil).delete(from: store)

        XCTAssertEqual(store.playbooks, [existing])
    }
}
