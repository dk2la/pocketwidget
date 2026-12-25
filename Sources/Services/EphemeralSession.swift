import Foundation

extension URLSession {
    /// Keeps nothing it fetches, keys included, on disk.
    static func ephemeral(timeout: TimeInterval, total: TimeInterval) -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = timeout
        configuration.timeoutIntervalForResource = total
        return URLSession(configuration: configuration)
    }

    /// One HTTP round trip.
    @Sendable
    func roundTrip(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await data(for: request)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        return (data, http)
    }
}
