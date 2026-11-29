import Foundation

/// A Mattermost server address, cleaned up from whatever the user typed:
/// "chat.example.com", "https://chat.example.com/" and the API address
/// itself all name the same server. Its web app is the account's page.
struct MattermostServer: Hashable, Sendable {
    /// The server's root, with no trailing slash and no "/api/v4":
    /// "https://chat.example.com", or "https://example.com/mattermost" when
    /// the server lives under a sub-path.
    let baseURL: URL

    /// Parses one address. Without a scheme it is "https://": Mattermost over
    /// plain http is for local development, and the system refuses it anyway.
    /// Nil when it cannot be a server address.
    init?(input: String) {
        guard var components = Self.components(from: input), let host = components.host, !host.isEmpty else { return nil }
        components.host = host.lowercased()
        components.user = nil
        components.password = nil
        components.query = nil
        components.fragment = nil
        components.path = Self.serverPath(components.path)
        guard let url = components.url else { return nil }
        self.baseURL = url
    }

    private static func components(from input: String) -> URLComponents? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains(where: \.isWhitespace) else { return nil }
        let text = trimmed.contains("://") ? trimmed : "https://" + trimmed
        guard let components = URLComponents(string: text),
              let scheme = components.scheme?.lowercased(), scheme == "https" || scheme == "http"
        else { return nil }
        var result = components
        result.scheme = scheme
        return result
    }

    /// The path of the server itself: what comes before "/api/v4", with no
    /// trailing slashes.
    private static func serverPath(_ path: String) -> String {
        var path = path
        if let range = path.range(of: "/api/v4") { path = String(path[..<range.lowerBound]) }
        while path.hasSuffix("/") { path.removeLast() }
        return path
    }

    /// "chat.example.com" — what the account dropdown shows.
    var host: String { baseURL.host ?? baseURL.absoluteString }
}
