import AppKit
import Foundation

/// Opens the provider's page. The real one is the default browser, so the
/// person signs in with the session, passwords and passkeys they already
/// have there.
protocol MailSignInBrowser: Sendable {
    /// false when nothing could open the address.
    func open(_ url: URL) async -> Bool
}

struct DefaultBrowser: MailSignInBrowser {
    func open(_ url: URL) async -> Bool {
        await MainActor.run { NSWorkspace.shared.open(url) }
    }
}

/// One HTTP round trip to a token endpoint. Injected so tests can answer
/// with canned bodies.
typealias MailSignInTransport = @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)

enum MailSignInHTTP {
    /// An ephemeral session, so no key is cached on disk.
    static let urlSession: MailSignInTransport = { request in
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw URLError(.badServerResponse)
        }
        return (data, http)
    }

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 20
        configuration.timeoutIntervalForResource = 30
        return URLSession(configuration: configuration)
    }()
}
