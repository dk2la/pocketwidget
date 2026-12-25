import Foundation

/// One block of the notes list: the notes lying directly in one folder.
struct NoteSection: Identifiable, Equatable, Sendable {
    /// Folder path relative to the notes folder ("Work/Q4"); "" is the root.
    let path: String
    /// Newest first.
    var notes: [NoteFile]

    var id: String { path }
    var isRoot: Bool { path.isEmpty }
    /// "Work / Q4": nested folders read as a path, not a tree.
    var title: String { path.replacingOccurrences(of: "/", with: " / ") }
}

/// The list's grouping, derived from the scan alone: root notes first,
/// then every folder that directly holds notes, by its newest note. Empty
/// folders never show; the scan lists notes, not folders.
enum NoteSections {
    /// `notes` newest first, as the scan sorts them. The hero (the newest
    /// note) has its own card, so it is left out of the root notes; in a
    /// folder it still counts, or a group would look one note short.
    static func build(_ notes: [NoteFile]) -> [NoteSection] {
        var root = NoteSection(path: "", notes: [])
        var folders: [NoteSection] = []
        var indices: [String: Int] = [:]
        for (position, note) in notes.enumerated() {
            if note.folder.isEmpty {
                if position > 0 { root.notes.append(note) }
            } else if let index = indices[note.folder] {
                folders[index].notes.append(note)
            } else {
                // First-seen order is newest-note order.
                indices[note.folder] = folders.count
                folders.append(NoteSection(path: note.folder, notes: [note]))
            }
        }
        return (root.notes.isEmpty ? [] : [root]) + folders
    }

    /// Note ids in the order the list draws them, for Shift ranges: the
    /// hero on top, then the rows of the root and every expanded group. A
    /// hero inside a folder also shows as a row there; that row is its
    /// place, so a range across that group includes it.
    static func visibleOrder(
        _ sections: [NoteSection],
        hero: String?,
        isCollapsed: (String) -> Bool
    ) -> [String] {
        let rows = sections
            .filter { $0.isRoot || !isCollapsed($0.path) }
            .flatMap { $0.notes.map(\.id) }
        guard let hero, !rows.contains(hero) else { return rows }
        return [hero] + rows
    }
}
