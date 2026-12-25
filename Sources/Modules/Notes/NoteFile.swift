import Foundation

/// One Markdown note on disk. Title is the filename without the extension —
/// the folder stays fully Obsidian-compatible (plain .md, no frontmatter).
/// Holds the path rather than a URL, which weighs over a kilobyte.
struct NoteFile: Identifiable, Equatable, Sendable {
    /// The path.
    let id: String
    let title: String
    var modifiedAt: Date
    /// Its folder relative to the notes folder ("Work/Q4"); "" is the root.
    let folder: String

    var url: URL { URL(fileURLWithPath: id, isDirectory: false) }

    init(url: URL, modifiedAt: Date, folder: String) {
        self.init(path: url.path, modifiedAt: modifiedAt, folder: folder)
    }

    init(path: String, modifiedAt: Date, folder: String) {
        id = path
        let name = path[Self.nameStart(in: path)...]
        title = String(name[..<(name.utf8.lastIndex(of: UInt8(ascii: ".")) ?? name.endIndex)])
        self.modifiedAt = modifiedAt
        self.folder = folder
    }

    /// Where the filename starts, right after the last slash.
    static func nameStart(in path: String) -> String.Index {
        path.utf8.lastIndex(of: UInt8(ascii: "/")).map(path.utf8.index(after:)) ?? path.startIndex
    }
}

/// Pure filename logic, kept separate for testability.
enum NoteNaming {
    /// A title safe to use as a filename: no path separators, no leading
    /// dots, single-line, capped length.
    static func sanitize(_ title: String) -> String {
        var name = title
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        name = String(name.drop { $0 == "." })
        // Collapse runs of spaces left by the replacements.
        while name.contains("  ") {
            name = name.replacingOccurrences(of: "  ", with: " ")
        }
        if name.count > 80 {
            name = String(name.prefix(80)).trimmingCharacters(in: .whitespaces)
        }
        return name.isEmpty ? "Untitled" : name
    }

    /// First free URL for a title: "Name.md", then "Name 2.md", "Name 3.md"…
    static func uniqueURL(title: String, in folder: URL) -> URL {
        uniqueURL(for: folder.appendingPathComponent(sanitize(title) + ".md"))
    }

    /// First free URL for a file that keeps its own name: `url` itself,
    /// then "Name 2.md", "Name 3.md"… in the same folder. For moves, where
    /// the name came from disk and must not be re-sanitized.
    static func uniqueURL(for url: URL) -> URL {
        let folder = url.deletingLastPathComponent()
        let base = url.deletingPathExtension().lastPathComponent
        let ext = url.pathExtension.isEmpty ? "md" : url.pathExtension
        return firstFree(url) { folder.appendingPathComponent("\(base) \($0).\(ext)") }
    }

    /// First free folder for a name: "Name", then "Name 2", "Name 3"…
    static func uniqueFolderURL(named name: String, in parent: URL) -> URL {
        firstFree(parent.appendingPathComponent(name, isDirectory: true)) {
            parent.appendingPathComponent("\(name) \($0)", isDirectory: true)
        }
    }

    private static func firstFree(_ url: URL, numbered: (Int) -> URL) -> URL {
        var candidate = url
        var counter = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = numbered(counter)
            counter += 1
        }
        return candidate
    }

    /// Quick-capture filename: the first line of the trimmed text, up to
    /// 40 characters of it.
    static func captureName(from text: String) -> String {
        sanitize(String(text.prefix { $0 != "\n" }.prefix(40)))
    }
}
