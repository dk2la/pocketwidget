import Foundation

/// Names of the user's Shortcuts shortcuts, for the editor's pickers.
/// Read through the `shortcuts` CLI (there is no public API) and cached
/// briefly — the list rarely changes while the editor is open, and the CLI
/// takes a noticeable moment.
actor ShortcutsCatalog {
    static let shared = ShortcutsCatalog()

    private var names: [String] = []
    private var fetchedAt = Date.distantPast

    /// Installed shortcut names, one per line of `shortcuts list`, cached
    /// for 60 s. Empty when the CLI is unavailable.
    func installedShortcuts() async -> [String] {
        if Date().timeIntervalSince(fetchedAt) >= 60 {
            names = await Process.outputLines("/usr/bin/shortcuts", ["list"])
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            fetchedAt = Date()
        }
        return names
    }
}

extension Process {
    /// Runs a command-line tool off the main thread and returns its stdout
    /// as non-empty lines; empty when it cannot be launched.
    static func outputLines(_ path: String, _ arguments: [String]) async -> [String] {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: path)
                process.arguments = arguments
                let stdout = Pipe()
                process.standardOutput = stdout
                process.standardError = FileHandle.nullDevice
                do {
                    try process.run()
                } catch {
                    continuation.resume(returning: [])
                    return
                }
                let data = stdout.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                let text = String(data: data, encoding: .utf8) ?? ""
                continuation.resume(returning: text.split(separator: "\n").map(String.init))
            }
        }
    }
}
