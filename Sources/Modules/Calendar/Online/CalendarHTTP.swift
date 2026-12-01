import Foundation

/// Sends a provider request with the account's access key over the shared
/// HTTP port. A 401 renews the key once and sends the same request once
/// more; a second 401 means the access is gone. Every other answer goes
/// back to the client to read, whatever its status.
///
/// Keys never reach a log: this type logs nothing, and callers must not log
/// requests or bodies.
struct CalendarHTTP: Sendable {
    let transport: MailSignInTransport
    let key: CalendarAccessKey

    /// How the key goes into the `Authorization` header: `Bearer` for
    /// Google and Graph, `OAuth` where a provider wants that.
    var scheme = "Bearer"

    init(transport: @escaping MailSignInTransport, key: CalendarAccessKey, scheme: String = "Bearer") {
        self.transport = transport
        self.key = key
        self.scheme = scheme
    }

    /// - Throws: `OnlineCalendarError.unreachable` when no answer came or
    ///   no key could be had for now; `.accessRevoked` when renewal was
    ///   refused for good or the renewed key was refused too.
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let first = try await Self.keyed { try await key.current() }
        let answer = try await send(request, with: first)
        guard answer.1.statusCode == 401 else { return answer }
        let second = try await Self.keyed { try await key.renewed(first) }
        let retried = try await send(request, with: second)
        guard retried.1.statusCode != 401 else { throw OnlineCalendarError.accessRevoked }
        return retried
    }

    private func send(_ request: URLRequest, with accessKey: String) async throws -> (Data, HTTPURLResponse) {
        var request = request
        request.setValue("\(scheme) \(accessKey)", forHTTPHeaderField: "Authorization")
        do {
            return try await transport(request)
        } catch {
            throw OnlineCalendarError.unreachable
        }
    }

    /// Sign-in errors in calendar terms: only a refusal for good is
    /// "revoked"; anything else proves nothing about the access.
    private static func keyed(_ get: () async throws -> String) async throws -> String {
        do {
            return try await get()
        } catch MailSignInError.accessRevoked {
            throw OnlineCalendarError.accessRevoked
        } catch let error as OnlineCalendarError {
            throw error
        } catch {
            throw OnlineCalendarError.unreachable
        }
    }
}
