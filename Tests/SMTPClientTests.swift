import XCTest

/// Login lines of `SMTPClient` against the scripted transport.
final class SMTPClientTests: XCTestCase {
    /// Greeting and EHLO on implicit TLS, advertising `auth`.
    private func connectedClient(_ transport: FakeMailTransport, auth: String) async throws -> SMTPClient {
        await transport.enqueueLine("220 smtp.example.com ESMTP ready")
        await transport.enqueueLine("250-smtp.example.com at your service")
        await transport.enqueueLine("250-AUTH \(auth)")
        await transport.enqueueLine("250 8BITMIME")
        let client = SMTPClient(transport: transport, usesSTARTTLS: false)
        try await client.connect()
        return client
    }

    private func authLines(_ transport: FakeMailTransport) async -> [String] {
        Array(await transport.written.dropFirst())
    }

    func testAccessTokenLogsInWithXOAUTH2() async throws {
        let transport = FakeMailTransport()
        let client = try await connectedClient(transport, auth: "LOGIN PLAIN XOAUTH2")
        await transport.enqueueLine("235 2.7.0 Accepted")

        try await client.login(user: "d@example.com", credential: .accessToken("fake-token.token"))

        let lines = await authLines(transport)
        XCTAssertEqual(lines, ["AUTH XOAUTH2 \(IMAPXOAuth2Tests.xoauth2Initial)"])
    }

    /// A rejected key gets a 334 with the base64 JSON error; the empty
    /// answer line lets the server finish with 535 instead of waiting.
    func testRejectedAccessTokenAnswersTheChallengeAndIsAuthFailure() async throws {
        let transport = FakeMailTransport()
        let client = try await connectedClient(transport, auth: "LOGIN PLAIN XOAUTH2")
        await transport.enqueueLine("334 \(IMAPXOAuth2Tests.xoauth2ErrorChallenge)")
        await transport.enqueueLine("535-5.7.8 Username and Password not accepted.")
        await transport.enqueueLine("535 5.7.8 https://support.google.com/mail/?p=BadCredentials")

        do {
            try await client.login(user: "d@example.com", credential: .accessToken("fake-token.token"))
            XCTFail("expected authFailed")
        } catch let MailError.authFailed(message) {
            XCTAssertTrue(message.hasPrefix("535-5.7.8 Username and Password not accepted."), message)
        }
        let lines = await authLines(transport)
        XCTAssertEqual(lines, ["AUTH XOAUTH2 \(IMAPXOAuth2Tests.xoauth2Initial)", ""])
    }

    func testPasswordStillUsesAuthPlain() async throws {
        let transport = FakeMailTransport()
        let client = try await connectedClient(transport, auth: "LOGIN PLAIN XOAUTH2")
        await transport.enqueueLine("235 2.7.0 Accepted")

        try await client.login(user: "u", credential: .password("p"))

        // base64("\0u\0p")
        let lines = await authLines(transport)
        XCTAssertEqual(lines, ["AUTH PLAIN AHUAcA=="])
    }

    func testPasswordFallsBackToAuthLoginWithoutPlain() async throws {
        let transport = FakeMailTransport()
        let client = try await connectedClient(transport, auth: "LOGIN")
        await transport.enqueueLine("334 VXNlcm5hbWU6")
        await transport.enqueueLine("334 UGFzc3dvcmQ6")
        await transport.enqueueLine("235 2.7.0 Accepted")

        try await client.login(user: "u", credential: .password("p"))

        let lines = await authLines(transport)
        XCTAssertEqual(lines, ["AUTH LOGIN", "dQ==", "cA=="])
    }
}
