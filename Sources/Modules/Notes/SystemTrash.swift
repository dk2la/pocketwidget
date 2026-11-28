import Foundation

/// Where a note goes when it leaves Pocket for good: the macOS Trash, so it
/// is still recoverable from Finder. A port so tests can watch it.
protocol SystemTrash: Sendable {
    func moveToTrash(_ url: URL) throws
}

/// The real macOS Trash.
struct MacTrash: SystemTrash {
    func moveToTrash(_ url: URL) throws {
        try FileManager.default.trashItem(at: url, resultingItemURL: nil)
    }
}
