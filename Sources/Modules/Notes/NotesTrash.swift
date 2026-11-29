import Foundation

/// A note in the Pocket trash. Its origin is its path under the trash
/// folder, so restoring needs no side database.
struct TrashedNote: Identifiable, Equatable, Sendable {
    /// Where it lies now, inside the trash folder.
    let url: URL
    /// Where it was deleted from, and goes back to on restore.
    let origin: URL
    /// The origin relative to the notes folder it came from ("Work/Plan.md").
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

/// The Pocket trash: one `pocketNotesTrash` folder in Pocket's own
/// Application Support folder, for every notes folder. Not hidden: Library
/// is out of sight already, and iCloud Drive marks files in a hidden
/// folder hidden too. Outside the notes
/// folder, because a Documents folder synced to iCloud Drive refuses the
/// move on to the macOS Trash (Cocoa error 513); a local folder does not.
/// Not `.trash`: that is Obsidian's, which Pocket must never purge.
///
/// A trashed note keeps its full original path below the trash
/// (`pocketNotesTrash/Users/me/Documents/Pocket Notes/Work/Plan.md`), so
/// restore knows where it came from without a side database, whichever
/// notes folder is chosen now. File work only, no state.
struct NotesTrash: Sendable {
    static let folderName = "pocketNotesTrash"
    /// The hidden name earlier development builds used, in the notes folder
    /// and in Application Support.
    static let legacyFolderName = ".pocketNotesTrash"
    /// How long a note sits in the Pocket trash before the macOS Trash.
    static let retention: TimeInterval = 30 * 86_400

    /// `~/Library/Application Support/Pocket/pocketNotesTrash`.
    static var standard: NotesTrash {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return NotesTrash(root: support
            .appendingPathComponent("Pocket", isDirectory: true)
            .appendingPathComponent(folderName, isDirectory: true))
    }

    /// The `.pocketNotesTrash` folder itself.
    let root: URL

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

    /// Where a note from `url` lies in the trash: its full path mirrored
    /// below `root`.
    func location(for url: URL) -> URL {
        let path = url.resolvingSymlinksInPath().standardizedFileURL.pathComponents.dropFirst()
        return root.appendingPathComponent(path.joined(separator: "/"))
    }

    /// Moves a note into the trash at its mirrored path; a clash there gets
    /// a free name. Returns where it landed.
    func moveIn(_ note: URL) throws -> URL {
        try Self.move(note, to: location(for: note))
    }

    /// Moves a trashed note back to its origin, recreating its folder; a
    /// taken name gets a free one. Returns where it landed.
    @discardableResult
    func restore(_ item: TrashedNote) throws -> URL {
        try Self.move(item.url, to: item.origin)
    }

    /// Moves `source` to `target`, or to the first free name next to it.
    /// The moved file is never left hidden: iCloud Drive flags files inside
    /// a hidden folder (a trash in a synced notes folder) as hidden, the
    /// flag travels with the file, and a hidden note is invisible to
    /// Pocket, Finder and Obsidian alike.
    @discardableResult
    static func move(_ source: URL, to target: URL) throws -> URL {
        let fileManager = FileManager.default
        try fileManager.createDirectory(
            at: target.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        var free = NoteNaming.uniqueURL(for: target)
        try fileManager.moveItem(at: source, to: free)
        var visible = URLResourceValues()
        visible.isHidden = false
        try? free.setResourceValues(visible)
        return free
    }

    /// The notes trashed from `notesFolder`, or from every folder when nil,
    /// newest trashed first.
    func scan(notesFolder: URL?) -> [TrashedNote] {
        let keys: [URLResourceKey] = [.isDirectoryKey, .addedToDirectoryDateKey, .contentModificationDateKey]
        // Hidden entries are skipped by hand: `.skipsHiddenFiles` on an
        // enumerator rooted at a hidden folder (the trash is one) returns
        // nothing at all on an iCloud-synced Documents folder.
        guard let enumerator = FileManager.default.enumerator(
            at: root,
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
                  let mirrored = Self.relativePath(of: url, in: root)
            else { continue }
            let origin = URL(fileURLWithPath: "/" + mirrored)
            let originPath: String
            if let notesFolder {
                guard let inFolder = Self.relativePath(of: origin, in: notesFolder) else { continue }
                originPath = inFolder
            } else {
                originPath = origin.path
            }
            let trashedAt = values.addedToDirectoryDate ?? values.contentModificationDate ?? .distantPast
            items.append(TrashedNote(url: url, origin: origin, originPath: originPath, trashedAt: trashedAt))
        }
        items.sort { $0.trashedAt > $1.trashedAt }
        return items
    }

    /// Moves notes from the trashes of development builds into this one:
    /// a hidden `.pocketNotesTrash` inside the notes folder (paths relative
    /// to it) and one next to this trash (full paths mirrored, as here).
    /// What cannot move stays where it is.
    func adoptLegacyTrash(in notesFolder: URL) {
        adopt(from: notesFolder.appendingPathComponent(Self.legacyFolderName, isDirectory: true)) {
            notesFolder.appendingPathComponent($0)
        }
        adopt(from: root.deletingLastPathComponent().appendingPathComponent(Self.legacyFolderName, isDirectory: true)) {
            URL(fileURLWithPath: "/" + $0)
        }
    }

    /// `origin` turns a note's path inside `legacy` into where it came from.
    private func adopt(from legacy: URL, origin: (String) -> URL) {
        guard legacy.standardizedFileURL != root.standardizedFileURL,
              FileManager.default.fileExists(atPath: legacy.path)
        else { return }
        let old = NotesTrash(root: legacy)
        for item in old.scan(notesFolder: nil) {
            guard let inLegacy = Self.relativePath(of: item.url, in: legacy) else { continue }
            _ = try? Self.move(item.url, to: location(for: origin(inLegacy)))
        }
        old.pruneEmptyFolders()
    }

    /// Removes folders left empty inside the trash, then the trash itself
    /// once nothing is left in it.
    func pruneEmptyFolders() {
        Self.removeEmptyFolders(at: root)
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
