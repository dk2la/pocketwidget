import AppKit

/// System Settings ▸ Internet Accounts, where macOS adds Google, Microsoft,
/// Yahoo and CalDAV accounts. Pocket reads their calendars through EventKit
/// once they are added; it never opens this pane on its own, only on a click.
enum InternetAccounts {
    static let url = URL(string: "x-apple.systempreferences:com.apple.Internet-Accounts-Settings.extension")!

    @MainActor static func open() {
        NSWorkspace.shared.open(url)
    }
}
