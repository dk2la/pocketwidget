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
    static func build(_ notes: [NoteFile], in folder: URL) -> [NoteSection] {
        let hero = notes.first?.id
        var order: [String] = []
        var byPath: [String: [NoteFile]] = [:]
        for note in notes {
            let path = folderPath(of: note, in: folder)
            if path.isEmpty, note.id == hero { continue }
            if byPath[path] == nil { order.append(path) }
            byPath[path, default: []].append(note)
        }
        // First-seen order is newest-note order; the root goes on top.
        let folders = order.filter { !$0.isEmpty }
        let paths = (byPath[""] == nil ? [] : [""]) + folders
        return paths.map { NoteSection(path: $0, notes: byPath[$0] ?? []) }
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

    static func folderPath(of note: NoteFile, in folder: URL) -> String {
        guard let relative = NotesTrash.relativePath(of: note.url, in: folder) else { return "" }
        return (relative as NSString).deletingLastPathComponent
    }
}
