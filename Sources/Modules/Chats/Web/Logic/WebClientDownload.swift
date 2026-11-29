import Foundation

/// Where a file the page downloads is saved: the Downloads folder, under a
/// name the page cannot use to leave it.
enum WebClientDownload {
    private static let maxNameBytes = 200
    private static let fallbackName = "download"

    /// `suggestedFilename` made safe, in `folder`, with a " (1)", " (2)"…
    /// counter when `exists` says the name is taken.
    static func destination(suggestedFilename: String, in folder: URL, exists: (URL) -> Bool) -> URL {
        let name = safeName(suggestedFilename)
        let base = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        var candidate = folder.appendingPathComponent(name)
        var counter = 1
        while exists(candidate) {
            let numbered = ext.isEmpty ? "\(base) (\(counter))" : "\(base) (\(counter)).\(ext)"
            candidate = folder.appendingPathComponent(numbered)
            counter += 1
        }
        return candidate
    }

    /// One file name: no folders, no colons or control characters, no
    /// leading dots (a hidden file), short enough for the file system.
    static func safeName(_ suggested: String) -> String {
        let last = suggested.split(separator: "/").last.map(String.init) ?? ""
        let cleaned = String(last.unicodeScalars.map { scalar -> Character in
            scalar == ":" || CharacterSet.controlCharacters.contains(scalar) ? "_" : Character(scalar)
        })
        let visible = String(cleaned.drop { $0 == "." })
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !visible.isEmpty else { return fallbackName }
        return shortened(visible)
    }

    /// Cuts the base so the whole name fits, keeping the extension.
    private static func shortened(_ name: String) -> String {
        guard name.utf8.count > maxNameBytes else { return name }
        let ext = (name as NSString).pathExtension
        let suffix = ext.isEmpty || ext.utf8.count > 16 ? "" : "." + ext
        var base = (name as NSString).deletingPathExtension
        while (base + suffix).utf8.count > maxNameBytes { base.removeLast() }
        return base + suffix
    }
}
