import XCTest

/// Which notes are picked in the notes list's selection mode: plain toggles,
/// Cmd-click, Shift ranges over the on-screen order, group checkboxes, and
/// pruning after notes vanish on disk.
final class NoteSelectionTests: XCTestCase {
    /// On-screen order: root notes a, b, c, then group "Work" with d, e.
    private let visible = ["a", "b", "c", "d", "e"]

    // MARK: - Mode and toggle

    func testFreshSelectionIsOffAndEmpty() {
        let selection = NoteSelection()
        XCTAssertFalse(selection.isActive)
        XCTAssertTrue(selection.isEmpty)
        XCTAssertEqual(selection.count, 0)
    }

    func testBeginTurnsTheModeOnWithNothingPicked() {
        var selection = NoteSelection()
        selection.begin()
        XCTAssertTrue(selection.isActive)
        XCTAssertEqual(selection.selected, [])
    }

    func testToggleAddsThenRemovesANote() {
        var selection = NoteSelection()
        selection.begin()
        selection.toggle("b")
        XCTAssertEqual(selection.selected, ["b"])
        XCTAssertTrue(selection.contains("b"))
        selection.toggle("b")
        XCTAssertEqual(selection.selected, [])
        XCTAssertTrue(selection.isActive, "unpicking the last note keeps the mode on")
    }

    func testCmdToggleWithoutTheModeTurnsItOn() {
        var selection = NoteSelection()
        selection.toggle("c")
        XCTAssertTrue(selection.isActive)
        XCTAssertEqual(selection.selected, ["c"])
        XCTAssertEqual(selection.count, 1)
    }

    // MARK: - Shift ranges

    func testShiftRangeDownwardSelectsEverythingBetween() {
        var selection = NoteSelection()
        selection.toggle("a")
        selection.extend(to: "c", visibleOrder: visible)
        XCTAssertEqual(selection.selected, ["a", "b", "c"])
    }

    func testShiftRangeUpwardSelectsEverythingBetween() {
        var selection = NoteSelection()
        selection.toggle("d")
        selection.extend(to: "b", visibleOrder: visible)
        XCTAssertEqual(selection.selected, ["b", "c", "d"])
    }

    func testShiftRangeSpansGroups() {
        var selection = NoteSelection()
        selection.toggle("b")
        selection.extend(to: "e", visibleOrder: visible)
        XCTAssertEqual(selection.selected, ["b", "c", "d", "e"])
    }

    func testShiftRangeKeepsTheAnchorAndAddsToThePicks() {
        var selection = NoteSelection()
        selection.toggle("b")
        selection.extend(to: "d", visibleOrder: visible)
        selection.extend(to: "a", visibleOrder: visible)
        XCTAssertEqual(selection.anchor, "b")
        XCTAssertEqual(selection.selected, ["a", "b", "c", "d"])
    }

    func testShiftRangeKeepsEarlierPicksOutsideTheRange() {
        var selection = NoteSelection()
        selection.toggle("e")
        selection.toggle("a")
        selection.extend(to: "b", visibleOrder: visible)
        XCTAssertEqual(selection.selected, ["a", "b", "e"])
    }

    func testShiftClickWithoutAnchorPicksJustThatNote() {
        var selection = NoteSelection()
        selection.extend(to: "c", visibleOrder: visible)
        XCTAssertTrue(selection.isActive)
        XCTAssertEqual(selection.selected, ["c"])
        XCTAssertEqual(selection.anchor, "c")
    }

    func testShiftClickWithAHiddenAnchorPicksJustThatNote() {
        var selection = NoteSelection()
        selection.toggle("x")
        selection.extend(to: "c", visibleOrder: visible)
        XCTAssertEqual(selection.selected, ["x", "c"])
        XCTAssertEqual(selection.anchor, "c")
    }

    // MARK: - Group checkbox

    func testGroupCheckboxSelectsTheWholeGroup() {
        var selection = NoteSelection()
        selection.toggle("a")
        selection.toggleAll(in: ["d", "e"])
        XCTAssertEqual(selection.selected, ["a", "d", "e"])
        XCTAssertTrue(selection.isActive)
    }

    func testGroupCheckboxFillsAPartlyPickedGroup() {
        var selection = NoteSelection()
        selection.toggle("d")
        selection.toggleAll(in: ["d", "e"])
        XCTAssertEqual(selection.selected, ["d", "e"])
    }

    func testGroupCheckboxOnAFullGroupClearsIt() {
        var selection = NoteSelection()
        selection.toggle("a")
        selection.toggleAll(in: ["d", "e"])
        selection.toggleAll(in: ["d", "e"])
        XCTAssertEqual(selection.selected, ["a"])
    }

    func testAllSelectedReportsTheGroupCheckboxState() {
        var selection = NoteSelection()
        selection.toggle("d")
        XCTAssertFalse(selection.allSelected(in: ["d", "e"]))
        selection.toggle("e")
        XCTAssertTrue(selection.allSelected(in: ["d", "e"]))
        XCTAssertFalse(selection.allSelected(in: []), "an empty group is never checked")
    }

    // MARK: - Clear and prune

    func testClearLeavesTheModeAndEmptiesEverything() {
        var selection = NoteSelection()
        selection.toggle("a")
        selection.extend(to: "c", visibleOrder: visible)
        selection.clear()
        XCTAssertEqual(selection, NoteSelection())
        XCTAssertFalse(selection.isActive)
        XCTAssertNil(selection.anchor)
    }

    func testPruneDropsNotesThatVanished() {
        var selection = NoteSelection()
        selection.toggle("a")
        selection.toggle("c")
        selection.prune(existing: ["a", "b"])
        XCTAssertEqual(selection.selected, ["a"])
        XCTAssertNil(selection.anchor, "the anchor c is gone")
        XCTAssertTrue(selection.isActive, "pruning does not leave the mode")
    }

    func testPruneKeepsAnAnchorThatStillExists() {
        var selection = NoteSelection()
        selection.toggle("c")
        selection.toggle("a")
        selection.prune(existing: ["a", "b"])
        XCTAssertEqual(selection.anchor, "a")
    }
}
