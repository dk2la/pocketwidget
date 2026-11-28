import Foundation

/// One Markdown note on disk. Title is the filename without the extension —
/// the folder stays fully Obsidian-compatible (plain .md, no frontmatter).
struct NoteFile: Identifiable, Equatable, Sendable {
    let url: URL
    var title: String
    var modifiedAt: Date

    var id: String { url.path }
}

extension NoteFile {
    /// Titled after the filename.
    init(url: URL, modifiedAt: Date) {
        self.init(url: url, title: url.deletingPathExtension().lastPathComponent, modifiedAt: modifiedAt)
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
        while name.hasPrefix(".") {
            name.removeFirst()
        }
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
        let base = sanitize(title)
        var candidate = folder.appendingPathComponent(base + ".md")
        var counter = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = folder.appendingPathComponent("\(base) \(counter).md")
            counter += 1
        }
        return candidate
    }

    /// First free URL for a file that keeps its own name: `url` itself,
    /// then "Name 2.md", "Name 3.md"… in the same folder. For moves, where
    /// the name came from disk and must not be re-sanitized.
    static func uniqueURL(for url: URL) -> URL {
        let folder = url.deletingLastPathComponent()
        let base = url.deletingPathExtension().lastPathComponent
        let ext = url.pathExtension.isEmpty ? "md" : url.pathExtension
        var candidate = url
        var counter = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = folder.appendingPathComponent("\(base) \(counter).\(ext)")
            counter += 1
        }
        return candidate
    }

    /// First free folder for a name: "Name", then "Name 2", "Name 3"…
    static func uniqueFolderURL(named name: String, in parent: URL) -> URL {
        var candidate = parent.appendingPathComponent(name, isDirectory: true)
        var counter = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = parent.appendingPathComponent("\(name) \(counter)", isDirectory: true)
            counter += 1
        }
        return candidate
    }

    /// Quick-capture filename: the first line of the text (trimmed to 40
    /// chars) or a timestamped fallback.
    static func captureName(from text: String, now: Date = Date()) -> String {
        let firstLine = text
            .split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: true)
            .first
            .map(String.init)?
            .trimmingCharacters(in: .whitespaces) ?? ""
        if !firstLine.isEmpty {
            return sanitize(String(firstLine.prefix(40)))
        }
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        return "Capture " + formatter.string(from: now)
    }
}
