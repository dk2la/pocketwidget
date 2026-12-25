import AppKit
import CryptoKit
import Foundation
import os

/// A short-lived key that opens the mailbox over IMAP and SMTP (XOAUTH2).
/// Printing it never shows the key itself.
struct MailAccessToken: Sendable, Equatable, CustomStringConvertible, CustomDebugStringConvertible {
    let value: String
    let expiresAt: Date

    /// Still good at `date` with `margin` to spare, enough for a login to
    /// finish before it runs out.
    func isValid(at date: Date, margin: TimeInterval = 120) -> Bool {
        expiresAt.timeIntervalSince(date) > margin
    }

    var description: String { "MailAccessToken(expiresAt: \(expiresAt))" }
    var debugDescription: String { description }
}

/// What a finished sign-in hands over: whose mailbox it is, the long-lived
/// key that renews access, and a first access key.
struct MailSignInResult: Sendable, Equatable, CustomStringConvertible, CustomDebugStringConvertible {
    let email: String
    let refreshToken: String
    let accessToken: MailAccessToken

    var description: String { "MailSignInResult(email: \(email), accessToken: \(accessToken))" }
    var debugDescription: String { description }
}

/// A renewed access key. Some providers (Microsoft) also hand out a new
/// refresh key; when they do, it replaces the old one.
struct MailTokenRenewal: Sendable, Equatable, CustomStringConvertible, CustomDebugStringConvertible {
    let accessToken: MailAccessToken
    let refreshToken: String?

    var description: String { "MailTokenRenewal(accessToken: \(accessToken), newRefreshToken: \(refreshToken != nil))" }
    var debugDescription: String { description }
}

enum MailSignInError: Error, Equatable {
    /// Pocket has no identifier for this provider in this build.
    case notSignInCapable
    /// The provider does not tell the address and none was supplied, or
    /// its answer carried none.
    case addressUnknown
    /// Nothing could open the provider's page.
    case browserUnavailable
    /// The loopback port could not be opened (a fixed port already taken).
    case portUnavailable
    /// Pocket stopped waiting: `cancel()`, task cancellation, or a newer
    /// sign-in took over.
    case cancelled
    /// The person pressed "Cancel" or "Deny" on the provider's page.
    case denied
    /// No answer came back from the browser in time.
    case timedOut
    /// No answer from the provider, or one that proves nothing: offline,
    /// a timeout, a 5xx, a body that is not the provider's.
    case unreachable
    /// The redirect did not carry the state this attempt sent; it is not
    /// an answer to it.
    case stateMismatch
    /// The provider says the refresh key is no longer valid: revoked,
    /// expired, password changed. Only signing in again helps.
    case accessRevoked
    /// Any other refusal, with the provider's error code.
    case provider(String)
}

// For log lines; what the person sees is in the app's language
// (`MailSignInError.message`, `MailSetupFailure`).
extension MailSignInError: LocalizedError {
    var errorDescription: String? {
        switch self {
        case .notSignInCapable: "Sign-in is not available in this build"
        case .addressUnknown: "The provider did not tell the mail address"
        case .browserUnavailable: "Could not open the browser"
        case .portUnavailable: "Could not wait for the browser"
        case .cancelled: "Sign-in cancelled"
        case .denied: "Sign-in was denied"
        case .timedOut: "Sign-in timed out"
        case .unreachable: "Could not reach the provider"
        case .stateMismatch: "Sign-in answer did not match"
        case .accessRevoked: "Access to the mailbox has ended"
        case .provider(let code): "The provider refused: \(code)"
        }
    }
}

/// Signs a person in at their mail provider from the Mac and renews access
/// afterwards. Authorization code flow with PKCE as a public client: the
/// provider's page opens in the browser, the answer comes back to a
/// one-shot loopback listener, and the code is exchanged at the token
/// endpoint. It reaches the outside only through the browser and HTTP
/// ports, and never logs a key or a code.
actor MailSignIn {
    private let browser: MailSignInBrowser
    private let timeout: Duration
    private let now: @Sendable () -> Date
    private let transport: MailSignInTransport
    private let log = Logger(subsystem: "com.dk2la.pocket", category: "mail-signin")
    /// The attempt waiting for the browser, if any.
    private var listener: LoopbackRedirectListener?

    /// - Parameter browser: the default browser, so the person signs in with
    ///   the session, passwords and passkeys they already have there.
    /// - Parameter timeout: how long to wait for the person to finish in
    ///   the browser.
    init(
        browser: @escaping MailSignInBrowser = { url in await MainActor.run { NSWorkspace.shared.open(url) } },
        timeout: Duration = .seconds(300),
        now: @escaping @Sendable () -> Date = { Date() },
        transport: @escaping MailSignInTransport = MailSignInHTTP.urlSession
    ) {
        self.browser = browser
        self.timeout = timeout
        self.now = now
        self.transport = transport
    }

    /// Opens the provider's page and waits for the person to finish there.
    /// One attempt at a time: starting another cancels the one waiting.
    ///
    /// - Parameter loginHint: the address, if known. Pre-fills the
    ///   provider's page.
    /// - Parameter returnMessage: the line the browser shows once it is
    ///   done, in the app's language.
    func signIn(
        provider: MailSignInProvider,
        loginHint: String? = nil,
        returnMessage: String = "You can close this tab and return to Pocket."
    ) async throws -> MailSignInResult {
        guard provider.isSignInCapable else { throw MailSignInError.notSignInCapable }
        let hint = loginHint?.trimmingCharacters(in: .whitespaces) ?? ""
        listener?.stop()
        let listener = LoopbackRedirectListener(redirect: provider.redirect, timeout: timeout, returnMessage: returnMessage)
        self.listener = listener
        defer {
            listener.stop()
            if self.listener === listener { self.listener = nil }
        }

        let verifier = Self.randomToken()
        let state = Self.randomToken()
        let redirectURI: URL
        do {
            redirectURI = try await listener.start()
        } catch LoopbackRedirectListener.Failure.stopped {
            throw MailSignInError.cancelled
        } catch {
            log.error("\(provider.name, privacy: .public) sign-in: loopback port unavailable")
            throw MailSignInError.portUnavailable
        }
        let page = Self.authorizationURL(
            provider: provider, redirectURI: redirectURI, state: state,
            challenge: Self.challenge(for: verifier), loginHint: hint
        )
        guard await browser(page) else { throw MailSignInError.browserUnavailable }
        log.info("\(provider.name, privacy: .public) sign-in: waiting for the browser")

        let answer = try await callback(from: listener)
        guard answer["state"] == state else {
            log.error("\(provider.name, privacy: .public) sign-in: state mismatch")
            throw MailSignInError.stateMismatch
        }
        if let error = answer["error"] {
            log.info("\(provider.name, privacy: .public) sign-in: refused at the provider (\(error, privacy: .public))")
            throw error == "access_denied" ? MailSignInError.denied : MailSignInError.provider(error)
        }
        guard let code = answer["code"], !code.isEmpty else { throw MailSignInError.provider("no_code") }

        let fields = [
            "grant_type": "authorization_code",
            "code": code,
            "redirect_uri": redirectURI.absoluteString,
            "code_verifier": verifier,
        ]
        let tokens = try await requestTokens(provider: provider, fields: fields, isRenewal: false)
        guard let refreshToken = tokens.refreshToken, !refreshToken.isEmpty else {
            throw MailSignInError.provider("no_refresh_token")
        }
        let email: String
        switch provider.addressSource {
        case let .userInfo(url):
            email = try await address(at: url, provider: provider, accessKey: tokens.accessToken.value)
        case .idToken:
            guard let address = tokens.idToken.flatMap(Self.address(inIDToken:)) else {
                throw MailSignInError.addressUnknown
            }
            email = address
        }
        log.info("\(provider.name, privacy: .public) sign-in: signed in")
        return MailSignInResult(email: email, refreshToken: refreshToken, accessToken: tokens.accessToken)
    }

    /// Stops the attempt waiting for the browser; its `signIn` throws
    /// `.cancelled`.
    func cancel() {
        listener?.stop()
        listener = nil
    }

    /// Trades a refresh key for a new access key. `.accessRevoked` only when
    /// the provider says so; anything that proves nothing is `.unreachable`.
    func refresh(provider: MailSignInProvider, refreshToken: String) async throws -> MailTokenRenewal {
        guard provider.isSignInCapable else { throw MailSignInError.notSignInCapable }
        let fields = ["grant_type": "refresh_token", "refresh_token": refreshToken]
        let tokens = try await requestTokens(provider: provider, fields: fields, isRenewal: true)
        let rotated = tokens.refreshToken.flatMap { $0.isEmpty || $0 == refreshToken ? nil : $0 }
        return MailTokenRenewal(accessToken: tokens.accessToken, refreshToken: rotated)
    }

    // MARK: - Browser

    private func callback(from listener: LoopbackRedirectListener) async throws -> [String: String] {
        do {
            return try await listener.callback()
        } catch LoopbackRedirectListener.Failure.timedOut {
            log.info("sign-in: timed out waiting for the browser")
            throw MailSignInError.timedOut
        } catch {
            throw MailSignInError.cancelled
        }
    }

    static func authorizationURL(
        provider: MailSignInProvider, redirectURI: URL, state: String, challenge: String, loginHint: String
    ) -> URL {
        var components = URLComponents(url: provider.authorizationURL, resolvingAgainstBaseURL: false)
        var items: [URLQueryItem] = [
            .init(name: "client_id", value: provider.clientID),
            .init(name: "response_type", value: "code"),
            .init(name: "redirect_uri", value: redirectURI.absoluteString),
            .init(name: "scope", value: provider.scopes.joined(separator: " ")),
            .init(name: "state", value: state),
            .init(name: "code_challenge", value: challenge),
            .init(name: "code_challenge_method", value: "S256"),
        ]
        if !loginHint.isEmpty {
            items.append(.init(name: "login_hint", value: loginHint))
        }
        items += provider.authorizationParameters.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        components?.queryItems = items
        // URLComponents leaves `+` as is, and a provider reads it as a space:
        // an address like `name+tag@gmail.com` in the login hint needs it
        // encoded.
        let query = components?.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        components?.percentEncodedQuery = query
        return components?.url ?? provider.authorizationURL
    }

    // MARK: - Account endpoint

    private struct UserInfoAnswer: Decodable {
        var defaultEmail: String?
        var emails: [String]?
    }

    /// The address an account endpoint gives for the fresh access key.
    private func address(at url: URL, provider: MailSignInProvider, accessKey: String) async throws -> String {
        var request = URLRequest(url: url)
        request.setValue("OAuth \(accessKey)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await send(request, to: "account", of: provider)
        guard response.statusCode == 200, let answer = Self.decode(UserInfoAnswer.self, from: data) else {
            log.error("\(provider.name, privacy: .public) account endpoint answered \(response.statusCode)")
            throw MailSignInError.addressUnknown
        }
        let candidates = [answer.defaultEmail].compactMap { $0 } + (answer.emails ?? [])
        guard let address = candidates.first(where: { $0.contains("@") }) else { throw MailSignInError.addressUnknown }
        return address.trimmingCharacters(in: .whitespaces)
    }

    // MARK: - HTTP

    /// One round trip to the provider; one that fails on the way says
    /// nothing about the keys.
    private func send(
        _ request: URLRequest, to endpoint: String, of provider: MailSignInProvider
    ) async throws -> (Data, HTTPURLResponse) {
        var request = request
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        do {
            return try await transport(request)
        } catch {
            log.error("\(provider.name, privacy: .public) \(endpoint, privacy: .public) endpoint unreachable")
            throw MailSignInError.unreachable
        }
    }

    private static func decode<Answer: Decodable>(_ type: Answer.Type, from data: Data) -> Answer? {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try? decoder.decode(type, from: data)
    }

    // MARK: - Token endpoint

    private struct TokenAnswer: Decodable {
        var accessToken: String
        var expiresIn: Double?
        var refreshToken: String?
        var idToken: String?
    }

    private struct ErrorAnswer: Decodable {
        var error: String
    }

    /// Error codes that mean the refresh key itself is dead.
    private static let revokedCodes: Set<String> = ["invalid_grant", "interaction_required"]

    private func requestTokens(
        provider: MailSignInProvider, fields: [String: String], isRenewal: Bool
    ) async throws -> (accessToken: MailAccessToken, refreshToken: String?, idToken: String?) {
        var fields = fields
        fields["client_id"] = provider.clientID
        if !provider.clientSecret.isEmpty {
            fields["client_secret"] = provider.clientSecret
        }
        var request = URLRequest(url: provider.tokenURL)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(Self.formEncoded(fields).utf8)
        let (data, response) = try await send(request, to: "token", of: provider)
        if response.statusCode == 200 {
            guard let answer = Self.decode(TokenAnswer.self, from: data), !answer.accessToken.isEmpty else {
                throw MailSignInError.unreachable
            }
            let expiresAt = now().addingTimeInterval(answer.expiresIn ?? 3600)
            return (MailAccessToken(value: answer.accessToken, expiresAt: expiresAt), answer.refreshToken, answer.idToken)
        }
        // OAuth refusals are 400 or 401 with an error code; anything else
        // (a 5xx, a 429, a proxy page) says nothing about the keys.
        guard [400, 401].contains(response.statusCode),
              let refusal = Self.decode(ErrorAnswer.self, from: data)
        else {
            log.error("\(provider.name, privacy: .public) token endpoint answered \(response.statusCode)")
            throw MailSignInError.unreachable
        }
        log.error("\(provider.name, privacy: .public) token endpoint refused: \(refusal.error, privacy: .public)")
        if isRenewal, Self.revokedCodes.contains(refusal.error) {
            throw MailSignInError.accessRevoked
        }
        throw MailSignInError.provider(refusal.error)
    }

    private static func formEncoded(_ fields: [String: String]) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return fields.sorted { $0.key < $1.key }.map { key, value in
            let name = key.addingPercentEncoding(withAllowedCharacters: allowed) ?? key
            let encoded = value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
            return "\(name)=\(encoded)"
        }.joined(separator: "&")
    }

    /// The address in an id_token's payload. The signature is not checked:
    /// the token came straight from the provider's token endpoint over TLS,
    /// which OpenID Connect accepts in place of the signature.
    static func address(inIDToken token: String) -> String? {
        let parts = token.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count >= 2, let payload = base64URLDecoded(String(parts[1])),
              let claims = try? JSONSerialization.jsonObject(with: payload) as? [String: Any]
        else { return nil }
        for claim in ["email", "preferred_username"] {
            if let value = claims[claim] as? String, value.contains("@") {
                return value
            }
        }
        return nil
    }

    // MARK: - PKCE

    /// 32 random bytes, base64url: 43 characters, as PKCE asks of a
    /// verifier and plenty for a state.
    static func randomToken() -> String {
        var generator = SystemRandomNumberGenerator()
        let bytes = (0..<32).map { _ in UInt8.random(in: .min ... .max, using: &generator) }
        return base64URLEncoded(Data(bytes))
    }

    static func challenge(for verifier: String) -> String {
        base64URLEncoded(Data(SHA256.hash(data: Data(verifier.utf8))))
    }

    static func base64URLEncoded(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    private static func base64URLDecoded(_ text: String) -> Data? {
        var base64 = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        base64 += String(repeating: "=", count: (4 - base64.count % 4) % 4)
        return Data(base64Encoded: base64)
    }
}
