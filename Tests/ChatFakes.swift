import Foundation

/// A scripted page for `ChatsService` tests: records what the service asked
/// of it and lets the test push what the page would report.
@MainActor
final class FakeChatConnection: ChatConnection {
    let account: ChatAccount
    var onEvent: ((ChatEvent) -> Void)?

    private(set) var connectCount = 0
    private(set) var disconnectCount = 0
    private(set) var signedOut = false

    var disconnected: Bool { disconnectCount > 0 }

    init(account: ChatAccount) {
        self.account = account
    }

    func connect() async {
        connectCount += 1
        onEvent?(.stateChanged(.online))
    }

    func disconnect() { disconnectCount += 1 }
    func signOut() async { signedOut = true }

    /// What the page reports, as the real one would deliver it.
    func push(_ event: ChatEvent) {
        onEvent?(event)
    }
}
