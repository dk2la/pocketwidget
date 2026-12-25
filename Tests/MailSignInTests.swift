import CryptoKit
import XCTest

extension MailSignInProvider {
    /// The same provider under another identifier.
    func withClientID(_ clientID: String, secret: String? = nil) -> MailSignInProvider {
        var provider = self
        provider.clientID = clientID
        provider.clientSecret = secret ?? clientSecret
        return provider
    }
}

/// Sign-in at a mail provider, driven through its two ports: a fake browser
/// that plays the provider's page by calling the real loopback listener, and
/// a fake HTTP transport that plays the token endpoint.
final class MailSignInTests: XCTestCase {
    /// What the browser was asked to open, and what the token endpoint got.
    private actor Recorder {
        private(set) var opened: [URL] = []
        private(set) var requests: [URLRequest] = []

        func open(_ url: URL) { opened.append(url) }
        func record(_ request: URLRequest) { requests.append(request) }
    }

    /// How the fake provider page answers once it is opened.
    private enum PageAnswer: Sendable {
        /// Redirects back with a code and the state it was given.
        case approve(code: String)
        /// Redirects back with a state other than the one it was given.
        case wrongState
        /// Redirects back as when the person pressed "Deny".
        case deny
        /// Never redirects: the person left the tab.
        case ignore
    }

    /// Opens nothing for real: it answers the loopback redirect the way the
    /// provider's page would, with a real HTTP request to 127.0.0.1.
    private struct FakeBrowser: MailSignInBrowser {
        let answer: PageAnswer
        let recorder: Recorder

        func open(_ url: URL) async -> Bool {
            await recorder.open(url)
            let query = Self.query(of: url)
            guard let redirect = query["redirect_uri"], var callback = URLComponents(string: redirect) else {
                return false
            }
            switch answer {
            case let .approve(code):
                callback.queryItems = [.init(name: "code", value: code), .init(name: "state", value: query["state"])]
            case .wrongState:
                callback.queryItems = [.init(name: "code", value: "c"), .init(name: "state", value: "forged")]
            case .deny:
                callback.queryItems = [
                    .init(name: "error", value: "access_denied"), .init(name: "state", value: query["state"]),
                ]
            case .ignore:
                return true
            }
            guard let target = callback.url else { return false }
            // The page is loaded after `open` returns, as in a real browser.
            Task.detached { _ = try? await URLSession.shared.data(from: target) }
            return true
        }

        static func query(of url: URL) -> [String: String] {
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            return Dictionary(items.map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { first, _ in first })
        }
    }

    private static let google = MailSignInProvider.google.withClientID("test-client.apps.googleusercontent.com")

    private func signIn(
        answer: PageAnswer = .approve(code: "auth-code"),
        recorder: Recorder,
        timeout: Duration = .seconds(10),
        status: Int = 200,
        body: String = MailSignInTests.tokenJSON,
        userInfo: String? = nil,
        offline: Bool = false
    ) -> MailSignIn {
        MailSignIn(browser: FakeBrowser(answer: answer, recorder: recorder), timeout: timeout, transport: { request in
            await recorder.record(request)
            if offline { throw URLError(.notConnectedToInternet) }
            guard let url = request.url,
                  let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)
            else { throw URLError(.badURL) }
            let answer = request.url?.host == "login.yandex.ru" ? userInfo ?? body : body
            return (Data(answer.utf8), response)
        })
    }

    // MARK: - Authorization address

    func testAuthorizationAddressCarriesClientScopesChallengeStateAndLoopbackRedirect() async throws {
        let recorder = Recorder()
        _ = try await signIn(recorder: recorder).signIn(provider: Self.google)

        let opened = await recorder.opened
        let url = try XCTUnwrap(opened.first)
        XCTAssertEqual(url.scheme, "https")
        XCTAssertEqual(url.host, "accounts.google.com")
        XCTAssertEqual(url.path, "/o/oauth2/v2/auth")
        let query = FakeBrowser.query(of: url)
        XCTAssertEqual(query["client_id"], "test-client.apps.googleusercontent.com")
        XCTAssertEqual(query["response_type"], "code")
        XCTAssertEqual(query["scope"], "https://mail.google.com/ openid email")
        XCTAssertEqual(query["access_type"], "offline")
        XCTAssertEqual(query["prompt"], "consent")
        XCTAssertEqual(query["code_challenge_method"], "S256")
        XCTAssertGreaterThanOrEqual(query["state"]?.count ?? 0, 32)
        XCTAssertGreaterThanOrEqual(query["code_challenge"]?.count ?? 0, 43)
        let redirect = try XCTUnwrap(query["redirect_uri"].flatMap(URL.init(string:)))
        XCTAssertEqual(redirect.scheme, "http")
        XCTAssertEqual(redirect.host, "127.0.0.1")
        XCTAssertNotNil(redirect.port)
    }

    func testLoginHintGoesOnTheAddressWithPlusEncoded() async throws {
        let recorder = Recorder()
        _ = try await signIn(recorder: recorder).signIn(provider: Self.google, loginHint: "name+tag@gmail.com")

        let url = try await firstPage(recorder)
        XCTAssertTrue(url.absoluteString.contains("login_hint=name%2Btag@gmail.com"), url.absoluteString)
        XCTAssertEqual(FakeBrowser.query(of: url)["login_hint"], "name+tag@gmail.com")
    }

    func testMicrosoftAsksForIMAPSMTPAndOfflineAccessAndComesBackToLocalhost() async throws {
        let recorder = Recorder()
        let body = Self.tokenJSON(idClaims: ["preferred_username": "person@contoso.com"])
        let result = try await signIn(recorder: recorder, body: body)
            .signIn(provider: MailSignInProvider.microsoft.withClientID("00000000-test"))

        let url = try await firstPage(recorder)
        XCTAssertEqual(url.host, "login.microsoftonline.com")
        XCTAssertEqual(url.path, "/common/oauth2/v2.0/authorize")
        let query = FakeBrowser.query(of: url)
        XCTAssertEqual(
            query["scope"],
            "https://outlook.office.com/IMAP.AccessAsUser.All https://outlook.office.com/SMTP.Send offline_access openid email profile"
        )
        XCTAssertEqual(URL(string: query["redirect_uri"] ?? "")?.host, "localhost")
        // A work account's id_token may carry only its sign-in name.
        XCTAssertEqual(result.email, "person@contoso.com")
    }

    // MARK: - Outcomes

    func testExchangeYieldsAddressAndKeysAndSendsTheVerifier() async throws {
        let recorder = Recorder()
        let before = Date()
        let result = try await signIn(recorder: recorder)
            .signIn(provider: Self.google.withClientID("test-client.apps.googleusercontent.com", secret: "desktop-secret"))

        XCTAssertEqual(result.email, "person@gmail.com")
        XCTAssertEqual(result.refreshToken, "1//refresh")
        XCTAssertEqual(result.accessToken.value, "fake-token.access")
        XCTAssertEqual(result.accessToken.expiresAt.timeIntervalSince(before), 3599, accuracy: 5)

        let requests = await recorder.requests
        XCTAssertEqual(requests.count, 1)
        let request = try XCTUnwrap(requests.first)
        XCTAssertEqual(request.url?.absoluteString, "https://oauth2.googleapis.com/token")
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/x-www-form-urlencoded")
        let form = Self.form(request)
        let page = FakeBrowser.query(of: try await firstPage(recorder))
        XCTAssertEqual(form["grant_type"], "authorization_code")
        XCTAssertEqual(form["code"], "auth-code")
        XCTAssertEqual(form["client_id"], "test-client.apps.googleusercontent.com")
        XCTAssertEqual(form["client_secret"], "desktop-secret")
        XCTAssertEqual(form["redirect_uri"], page["redirect_uri"])
        // The verifier is the one the challenge on the page was made from.
        let verifier = try XCTUnwrap(form["code_verifier"])
        let digest = Data(SHA256.hash(data: Data(verifier.utf8))).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        XCTAssertEqual(page["code_challenge"], digest)
    }

    func testEachAttemptHasItsOwnStateAndVerifier() async throws {
        let recorder = Recorder()
        let signIn = signIn(recorder: recorder)
        _ = try await signIn.signIn(provider: Self.google)
        _ = try await signIn.signIn(provider: Self.google)

        let pages = await recorder.opened.map(FakeBrowser.query(of:))
        XCTAssertEqual(pages.count, 2)
        XCTAssertNotEqual(pages[0]["state"], pages[1]["state"])
        XCTAssertNotEqual(pages[0]["code_challenge"], pages[1]["code_challenge"])
    }

    func testWrongStateIsRejectedWithoutAnExchange() async {
        let recorder = Recorder()
        await assertThrows(.stateMismatch) {
            try await signIn(answer: .wrongState, recorder: recorder).signIn(provider: Self.google)
        }
        let requests = await recorder.requests
        XCTAssertTrue(requests.isEmpty)
    }

    func testDenialIsReportedAsDenied() async {
        let recorder = Recorder()
        await assertThrows(.denied) {
            try await signIn(answer: .deny, recorder: recorder).signIn(provider: Self.google)
        }
    }

    func testNoAnswerInTimeIsReportedAsTimedOutAndStopsListening() async throws {
        let recorder = Recorder()
        await assertThrows(.timedOut) {
            try await signIn(answer: .ignore, recorder: recorder, timeout: .milliseconds(300)).signIn(provider: Self.google)
        }
        try await assertNothingListens(on: recorder)
    }

    func testCancelStopsTheListener() async throws {
        let recorder = Recorder()
        let session = signIn(answer: .ignore, recorder: recorder)
        let provider = Self.google
        let attempt = Task { [session] in try await session.signIn(provider: provider) }
        while await recorder.opened.isEmpty {
            try await Task.sleep(for: .milliseconds(10))
        }
        await session.cancel()

        await assertThrows(.cancelled) { try await attempt.value }
        try await assertNothingListens(on: recorder)
    }

    func testCancellingTheTaskStopsTheListener() async throws {
        let recorder = Recorder()
        let session = signIn(answer: .ignore, recorder: recorder)
        let provider = Self.google
        let attempt = Task { [session] in try await session.signIn(provider: provider) }
        while await recorder.opened.isEmpty {
            try await Task.sleep(for: .milliseconds(10))
        }
        attempt.cancel()

        await assertThrows(.cancelled) { try await attempt.value }
        try await assertNothingListens(on: recorder)
    }

    func testNothingListensAfterASuccess() async throws {
        let recorder = Recorder()
        _ = try await signIn(recorder: recorder).signIn(provider: Self.google)
        try await assertNothingListens(on: recorder)
    }

    func testListenerServesTheReturnPageAndIgnoresOtherPaths() async throws {
        let listener = LoopbackRedirectListener(
            redirect: .init(host: "127.0.0.1", path: "/"),
            timeout: .seconds(10),
            returnMessage: "Закройте вкладку & вернитесь в <Pocket>."
        )
        let redirect = try await listener.start()
        let port = try XCTUnwrap(redirect.port)

        let favicon = try XCTUnwrap(URL(string: "http://127.0.0.1:\(port)/favicon.ico"))
        let (_, iconResponse) = try await URLSession.shared.data(from: favicon)
        XCTAssertEqual((iconResponse as? HTTPURLResponse)?.statusCode, 404)

        let callback = try XCTUnwrap(URL(string: "http://127.0.0.1:\(port)/?code=abc&state=xyz"))
        let (page, pageResponse) = try await URLSession.shared.data(from: callback)
        XCTAssertEqual((pageResponse as? HTTPURLResponse)?.statusCode, 200)
        // The text it was given, in the app's language, safe inside HTML.
        XCTAssertTrue((String(bytes: page, encoding: .utf8) ?? "").contains("Закройте вкладку &amp; вернитесь в &lt;Pocket&gt;."))

        let answer = try await listener.callback()
        XCTAssertEqual(answer, ["code": "abc", "state": "xyz"])
    }

    func testOfflineExchangeIsUnreachable() async {
        let recorder = Recorder()
        await assertThrows(.unreachable) {
            try await signIn(recorder: recorder, offline: true).signIn(provider: Self.google)
        }
    }

    func testRefusedExchangeCarriesTheProviderCode() async {
        let recorder = Recorder()
        await assertThrows(.provider("invalid_client")) {
            try await signIn(recorder: recorder, status: 401, body: #"{"error": "invalid_client"}"#)
                .signIn(provider: Self.google)
        }
    }

    // MARK: - Capability and address

    func testProviderWithoutIdentifierIsNotSignInCapable() async {
        XCTAssertFalse(MailSignInProvider.google.withClientID("").isSignInCapable)
        XCTAssertTrue(Self.google.isSignInCapable)
        let recorder = Recorder()
        await assertThrows(.notSignInCapable) {
            try await signIn(recorder: recorder).signIn(provider: MailSignInProvider.google.withClientID(""))
        }
        let opened = await recorder.opened
        XCTAssertTrue(opened.isEmpty)
    }

    func testThisBuildHasNoIdentifiersYet() {
        XCTAssertFalse(MailSignInProvider.google.isSignInCapable)
        XCTAssertFalse(MailSignInProvider.microsoft.isSignInCapable)
        XCTAssertFalse(MailSignInProvider.yandex.isSignInCapable)
        XCTAssertEqual(EmailProvider.gmail.signInProvider, .google)
        XCTAssertNil(EmailProvider.icloud.signInProvider)
        XCTAssertNil(EmailProvider.custom.signInProvider)
    }

    private static let yandexTokens = #"{"access_token": "y0_access", "expires_in": 31536000, "refresh_token": "1:refresh", "token_type": "bearer"}"#

    func testYandexTellsTheAddressAfterSignInAndComesBackToItsRegisteredPort() async throws {
        let yandex = MailSignInProvider.yandex.withClientID("yandex-test")
        let recorder = Recorder()
        let info = #"{"id": "1", "login": "person", "default_email": "person@yandex.ru", "emails": ["person@yandex.ru"]}"#
        let result = try await signIn(recorder: recorder, body: Self.yandexTokens, userInfo: info).signIn(provider: yandex)

        XCTAssertEqual(result.email, "person@yandex.ru")
        let page = FakeBrowser.query(of: try await firstPage(recorder))
        XCTAssertEqual(page["redirect_uri"], "http://127.0.0.1:47823/oauth/callback")
        XCTAssertEqual(page["scope"], "mail:imap_full mail:smtp login:email")
        XCTAssertNil(page["login_hint"])
        let requests = await recorder.requests
        XCTAssertEqual(requests.count, 2)
        XCTAssertNil(Self.form(try XCTUnwrap(requests.first))["client_secret"])
        let lookup = try XCTUnwrap(requests.last)
        XCTAssertEqual(lookup.url?.absoluteString, "https://login.yandex.ru/info?format=json")
        XCTAssertEqual(lookup.value(forHTTPHeaderField: "Authorization"), "OAuth y0_access")
    }

    func testYandexAnswerWithoutAnAddressIsAddressUnknown() async {
        let yandex = MailSignInProvider.yandex.withClientID("yandex-test")
        await assertThrows(.addressUnknown) {
            try await signIn(recorder: Recorder(), body: Self.yandexTokens, userInfo: #"{"id": "1", "login": "person"}"#)
                .signIn(provider: yandex)
        }
    }

    func testAnswerWithoutAddressIsAddressUnknown() async {
        let recorder = Recorder()
        await assertThrows(.addressUnknown) {
            try await signIn(recorder: recorder, body: Self.tokenJSON(idClaims: ["sub": "1"])).signIn(provider: Self.google)
        }
    }

    // MARK: - Renewal

    func testRenewalSendsTheRefreshKeyAndReturnsAFreshAccessKey() async throws {
        let recorder = Recorder()
        let body = #"{"access_token": "fake-token.renewed", "expires_in": 3599, "token_type": "Bearer"}"#
        let renewal = try await signIn(recorder: recorder, body: body).refresh(provider: Self.google, refreshToken: "1//refresh")

        XCTAssertEqual(renewal.accessToken.value, "fake-token.renewed")
        XCTAssertTrue(renewal.accessToken.isValid(at: Date()))
        XCTAssertFalse(renewal.accessToken.isValid(at: Date().addingTimeInterval(3599)))
        XCTAssertNil(renewal.refreshToken)
        let form = Self.form(try await firstRequest(recorder))
        XCTAssertEqual(form["grant_type"], "refresh_token")
        XCTAssertEqual(form["refresh_token"], "1//refresh")
        XCTAssertEqual(form["client_id"], "test-client.apps.googleusercontent.com")
    }

    func testRenewalKeepsANewRefreshKey() async throws {
        let recorder = Recorder()
        let body = #"{"access_token": "eu.renewed", "expires_in": 3600, "refresh_token": "M.new"}"#
        let renewal = try await signIn(recorder: recorder, body: body)
            .refresh(provider: MailSignInProvider.microsoft.withClientID("ms"), refreshToken: "M.old")
        XCTAssertEqual(renewal.refreshToken, "M.new")
    }

    func testRefusedRenewalIsAccessRevoked() async {
        let recorder = Recorder()
        let body = #"{"error": "invalid_grant", "error_description": "Token has been expired or revoked."}"#
        await assertThrows(.accessRevoked) {
            try await signIn(recorder: recorder, status: 400, body: body).refresh(provider: Self.google, refreshToken: "r")
        }
    }

    func testNetworkTroubleDuringRenewalIsNotAccessRevoked() async {
        let recorder = Recorder()
        await assertThrows(.unreachable) {
            try await signIn(recorder: recorder, offline: true).refresh(provider: Self.google, refreshToken: "r")
        }
        await assertThrows(.unreachable) {
            try await signIn(recorder: recorder, status: 503, body: "<html>busy</html>").refresh(provider: Self.google, refreshToken: "r")
        }
        // A 400 that is not the provider's own error body proves nothing.
        await assertThrows(.unreachable) {
            try await signIn(recorder: recorder, status: 400, body: "<html>proxy</html>").refresh(provider: Self.google, refreshToken: "r")
        }
    }

    // MARK: - Logs

    func testKeysNeverShowWhenPrinted() async throws {
        let recorder = Recorder()
        let result = try await signIn(recorder: recorder).signIn(provider: Self.google)
        for text in [String(describing: result), String(reflecting: result), "\(result.accessToken)"] {
            XCTAssertFalse(text.contains("fake-token.access"), text)
            XCTAssertFalse(text.contains("1//refresh"), text)
        }
    }

    // MARK: - Helpers

    private func assertThrows<T: Sendable>(
        _ expected: MailSignInError,
        file: StaticString = #filePath,
        line: UInt = #line,
        _ call: () async throws -> T
    ) async {
        do {
            _ = try await call()
            XCTFail("expected \(expected), but the call returned", file: file, line: line)
        } catch {
            XCTAssertEqual(error as? MailSignInError, expected, file: file, line: line)
        }
    }

    /// The redirect address of the last attempt no longer answers.
    private func assertNothingListens(on recorder: Recorder, file: StaticString = #filePath, line: UInt = #line) async throws {
        let opened = await recorder.opened
        let page = try XCTUnwrap(opened.last, file: file, line: line)
        let redirect = try XCTUnwrap(FakeBrowser.query(of: page)["redirect_uri"].flatMap(URL.init(string:)))
        let request = URLRequest(url: redirect, timeoutInterval: 2)
        do {
            _ = try await URLSession.shared.data(for: request)
            XCTFail("something still answers at \(redirect)", file: file, line: line)
        } catch {
            // Refused outright, not accepted and dropped: the port is closed.
            XCTAssertEqual((error as? URLError)?.code, .cannotConnectToHost, "\(error)", file: file, line: line)
        }
    }

    private func firstPage(_ recorder: Recorder) async throws -> URL {
        let opened = await recorder.opened
        return try XCTUnwrap(opened.first)
    }

    private func firstRequest(_ recorder: Recorder) async throws -> URLRequest {
        let requests = await recorder.requests
        return try XCTUnwrap(requests.first)
    }

    private static func form(_ request: URLRequest) -> [String: String] {
        var components = URLComponents()
        components.percentEncodedQuery = String(bytes: request.httpBody ?? Data(), encoding: .utf8)
        let items = components.queryItems ?? []
        return Dictionary(items.map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { first, _ in first })
    }

    // MARK: - Fixtures

    /// An id_token whose payload carries `claims`; the signature is not
    /// checked because the token comes straight from the token endpoint.
    static func idToken(_ claims: [String: String]) -> String {
        let payload = (try? JSONSerialization.data(withJSONObject: claims, options: [.sortedKeys])) ?? Data()
        let encoded = payload.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        return "eyJhbGciOiJub25lIn0.\(encoded).sig"
    }

    static func tokenJSON(idClaims: [String: String]) -> String {
        """
        {"access_token": "fake-token.access", "expires_in": 3599, "refresh_token": "1//refresh",
         "scope": "https://mail.google.com/ openid email", "token_type": "Bearer",
         "id_token": "\(idToken(idClaims))"}
        """
    }

    static let tokenJSON = tokenJSON(idClaims: ["email": "person@gmail.com", "sub": "1"])
}
