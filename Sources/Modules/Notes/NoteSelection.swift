import Foundation

/// Which notes are picked in the notes list's selection mode. Keyed by
/// `NoteFile.id` (the file path), so a rescan after a move must `prune`.
///
/// Clicks map to operations like this:
/// - "Select" button: `begin()`
/// - click in the mode, or Cmd-click anywhere: `toggle(_:)`
/// - Shift-click: `extend(to:visibleOrder:)`
/// - group header checkbox: `toggleAll(in:)`
/// - "Done" or Esc: `clear()`
struct NoteSelection: Equatable {
    /// Selection mode is on: checkboxes show and clicks pick instead of open.
    private(set) var isActive = false
    private(set) var selected: Set<String> = []
    /// The last plain or Cmd pick; Shift ranges start here.
    private(set) var anchor: String?

    var count: Int { selected.count }
    var isEmpty: Bool { selected.isEmpty }

    func contains(_ id: String) -> Bool {
        selected.contains(id)
    }

    /// Whether a group header checkbox shows as checked. An empty group never does.
    func allSelected(in sectionIDs: [String]) -> Bool {
        !sectionIDs.isEmpty && sectionIDs.allSatisfy(selected.contains)
    }

    mutating func begin() {
        isActive = true
    }

    /// Flips one note and makes it the anchor. Turns the mode on, so Cmd-click
    /// works without pressing "Select" first.
    mutating func toggle(_ id: String) {
        isActive = true
        if selected.remove(id) == nil {
            selected.insert(id)
        }
        anchor = id
    }

    /// Shift-click: adds every note from the anchor to `id`, inclusive, in the
    /// on-screen order (which runs across groups). Earlier picks stay. The
    /// anchor does not move, as in Finder, so repeated Shift-clicks pivot
    /// around the same note. With no anchor, or one no longer on screen,
    /// it picks just `id` and makes it the anchor.
    mutating func extend(to id: String, visibleOrder: [String]) {
        isActive = true
        guard let anchor,
              let from = visibleOrder.firstIndex(of: anchor),
              let to = visibleOrder.firstIndex(of: id)
        else {
            selected.insert(id)
            self.anchor = id
            return
        }
        selected.formUnion(visibleOrder[min(from, to)...max(from, to)])
    }

    /// Group header checkbox: picks the whole group, or unpicks it if it is
    /// already fully picked. Leaves the anchor alone.
    mutating func toggleAll(in sectionIDs: [String]) {
        isActive = true
        if allSelected(in: sectionIDs) {
            selected.subtract(sectionIDs)
        } else {
            selected.formUnion(sectionIDs)
        }
    }

    /// "Done" or Esc: leaves the mode and forgets every pick.
    mutating func clear() {
        self = NoteSelection()
    }

    /// Drops picks whose notes are gone after a rescan. The mode stays as is.
    mutating func prune(existing: Set<String>) {
        selected.formIntersection(existing)
        if let anchor, !existing.contains(anchor) {
            self.anchor = nil
        }
    }
}
