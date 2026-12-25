import Foundation

/// Opens the provider's page; false when nothing could open the address.
/// Injected so tests can play the person at the page.
typealias MailSignInBrowser = @Sendable (URL) async -> Bool

/// One HTTP round trip to a token endpoint. Injected so tests can answer
/// with canned bodies.
typealias MailSignInTransport = @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)

enum MailSignInHTTP {
    /// An ephemeral session, so no key is cached on disk.
    static let urlSession: MailSignInTransport = URLSession.ephemeral(timeout: 20, total: 30).roundTrip
}
