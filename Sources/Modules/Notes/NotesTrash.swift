import Foundation

/// A note in the Pocket trash. Its origin is its path under the trash
/// folder, so restoring needs no side database.
struct TrashedNote: Identifiable, Equatable, Sendable {
    /// Where it lies now, inside the trash folder.
    let url: URL
    /// Path relative to the notes folder it came from ("Work/Plan.md").
    let originPath: String
    /// When it was trashed: the date it was added to its trash folder,
    /// else its modification date.
    let trashedAt: Date

    var id: String { url.path }
    var title: String { url.deletingPathExtension().lastPathComponent }
}

/// One undoable step, offered by the "Moved to trash · Undo" toast.
struct NotesUndo: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        case trashed
        case grouped
    }

    /// A file moved by the step: back to `from` on undo.
    struct Move: Equatable, Sendable {
        let from: URL
        let to: URL
    }

    let kind: Kind
    let moves: [Move]
    /// Tells two steps apart, so a toast timing out only dismisses its own.
    let serial: Int
    /// A folder the step created; undo removes it again once empty.
    var createdFolder: URL?

    var count: Int { moves.count }
}

/// The Pocket trash: a hidden `.pocketNotesTrash` folder inside the notes
/// folder. Not `.trash`: on a case-insensitive volume any spelling of it is
/// Obsidian's own trash, which Pocket must never purge. Trashed notes stay
/// plain Markdown files at their relative path. File work only, no state.
enum NotesTrash {
    static let folderName = ".pocketNotesTrash"
    /// How long a note sits in the Pocket trash before the macOS Trash.
    static let retention: TimeInterval = 30 * 86_400

    static func folder(in notesFolder: URL) -> URL {
        notesFolder.appendingPathComponent(folderName, isDirectory: true)
    }

    /// `url`'s path below `root`, or nil when it is not inside it. Symlinks
    /// are resolved on both sides (`/var` vs `/private/var`).
    static func relativePath(of url: URL, in root: URL) -> String? {
        let rootParts = root.resolvingSymlinksInPath().standardizedFileURL.pathComponents
        let parts = url.resolvingSymlinksInPath().standardizedFileURL.pathComponents
        guard parts.count > rootParts.count, Array(parts.prefix(rootParts.count)) == rootParts else {
            return nil
        }
        return parts.dropFirst(rootParts.count).joined(separator: "/")
    }

    /// Moves a note into the trash at its relative path; a clash there gets
    /// a free name. Returns where it landed.
    static func moveIn(_ note: URL, notesFolder: URL) throws -> URL {
        guard let path = relativePath(of: note, in: notesFolder) else {
            throw CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: note.path])
        }
        return try move(note, to: folder(in: notesFolder).appendingPathComponent(path))
    }

    /// Moves a trashed note back to its origin, recreating its folder; a
    /// taken name gets a free one. Returns where it landed.
    @discardableResult
    static func restore(_ item: TrashedNote, notesFolder: URL) throws -> URL {
        try move(item.url, to: notesFolder.appendingPathComponent(item.originPath))
    }

    /// Moves `source` to `target`, or to the first free name next to it.
    @discardableResult
    static func move(_ source: URL, to target: URL) throws -> URL {
        let fileManager = FileManager.default
        try fileManager.createDirectory(
            at: target.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let free = NoteNaming.uniqueURL(for: target)
        try fileManager.moveItem(at: source, to: free)
        return free
    }

    /// Every note in the trash, newest trashed first.
    static func scan(notesFolder: URL) -> [TrashedNote] {
        let trash = folder(in: notesFolder)
        let keys: [URLResourceKey] = [.isDirectoryKey, .addedToDirectoryDateKey, .contentModificationDateKey]
        // Hidden entries are skipped by hand: `.skipsHiddenFiles` on an
        // enumerator rooted at a hidden folder (the trash is one) returns
        // nothing at all on an iCloud-synced Documents folder.
        guard let enumerator = FileManager.default.enumerator(
            at: trash,
            includingPropertiesForKeys: keys
        ) else { return [] }
        var items: [TrashedNote] = []
        for case let url as URL in enumerator {
            if url.lastPathComponent.hasPrefix(".") {
                enumerator.skipDescendants()
                continue
            }
            guard url.pathExtension.lowercased() == "md",
                  let values = try? url.resourceValues(forKeys: Set(keys)),
                  values.isDirectory != true,
                  let origin = relativePath(of: url, in: trash)
            else { continue }
            let trashedAt = values.addedToDirectoryDate ?? values.contentModificationDate ?? .distantPast
            items.append(TrashedNote(url: url, originPath: origin, trashedAt: trashedAt))
        }
        items.sort { $0.trashedAt > $1.trashedAt }
        return items
    }

    /// Removes folders left empty inside the trash, then the trash itself
    /// once nothing is left in it.
    static func pruneEmptyFolders(notesFolder: URL) {
        removeEmptyFolders(at: folder(in: notesFolder))
    }

    /// Depth first: a folder whose subfolders all went is empty too.
    /// Finder's `.DS_Store` does not count as content.
    @discardableResult
    private static func removeEmptyFolders(at url: URL) -> Bool {
        let fileManager = FileManager.default
        guard let children = try? fileManager.contentsOfDirectory(
            at: url,
            includingPropertiesForKeys: [.isDirectoryKey]
        ) else { return false }
        var remaining = 0
        for child in children where child.lastPathComponent != ".DS_Store" {
            let isDirectory = (try? child.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
            if !(isDirectory && removeEmptyFolders(at: child)) {
                remaining += 1
            }
        }
        guard remaining == 0 else { return false }
        return (try? fileManager.removeItem(at: url)) != nil
    }

    /// Removes a folder a group move created, once nothing is left in it.
    static func removeIfEmpty(_ url: URL) {
        removeEmptyFolders(at: url)
    }
}
