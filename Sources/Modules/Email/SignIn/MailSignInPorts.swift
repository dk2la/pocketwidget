import Foundation

/// Opens the provider's page; false when nothing could open the address.
/// Injected so tests can play the person at the page.
typealias MailSignInBrowser = @Sendable (URL) async -> Bool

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
