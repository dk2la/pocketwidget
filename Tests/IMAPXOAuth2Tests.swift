import XCTest

/// XOAUTH2 login of `IMAPClient` against the scripted transport. The
/// expected lines below are shared with the SMTP and session tests.
final class IMAPXOAuth2Tests: XCTestCase {
    /// base64("user=d@example.com\x01auth=Bearer fake-token.token\x01\x01"),
    /// worked out by hand with `printf … | base64`.
    static let xoauth2Initial = "dXNlcj1kQGV4YW1wbGUuY29tAWF1dGg9QmVhcmVyIGZha2UtdG9rZW4udG9rZW4BAQ=="
    /// Gmail's error continuation for a rejected key, base64 of
    /// {"status":"401","schemes":"Bearer","scope":"https://mail.google.com/"}.
    static let xoauth2ErrorChallenge = "eyJzdGF0dXMiOiI0MDEiLCJzY2hlbWVzIjoiQmVhcmVyIiwic2NvcGUiOiJodHRwczovL21haWwuZ29vZ2xlLmNvbS8ifQ=="

    private func connectedClient(_ transport: FakeMailTransport) async throws -> IMAPClient {
        await transport.enqueueGreeting()
        let client = IMAPClient(transport: transport)
        try await client.connect()
        return client
    }

    func testAccessTokenLogsInWithXOAUTH2() async throws {
        let transport = FakeMailTransport()
        let client = try await connectedClient(transport)
        await transport.enqueueResponse(
            tag: "A1",
            untagged: ["* CAPABILITY IMAP4rev1 IDLE X-GM-EXT-1"],
            status: "OK d@example.com authenticated (Success)"
        )

        try await client.login(user: "d@example.com", credential: .accessToken("fake-token.token"))

        let written = await transport.written
        XCTAssertEqual(written, ["A1 AUTHENTICATE XOAUTH2 \(Self.xoauth2Initial)"])
        let idle = await client.supportsIdle
        XCTAssertTrue(idle, "capabilities pushed after AUTHENTICATE are noted like after LOGIN")
    }

    /// A rejected key comes back as a `+` continuation carrying a JSON
    /// error; the client answers it with an empty line, and only then does
    /// the server send the tagged NO. Not answering would hang the login.
    func testRejectedAccessTokenAnswersTheChallengeAndIsAuthFailure() async throws {
        let transport = FakeMailTransport()
        let client = try await connectedClient(transport)
        await transport.enqueueLine("+ \(Self.xoauth2ErrorChallenge)")
        await transport.enqueueResponse(tag: "A1", status: "NO [AUTHENTICATIONFAILED] Invalid credentials (Failure)")

        do {
            try await client.login(user: "d@example.com", credential: .accessToken("fake-token.token"))
            XCTFail("expected authFailed")
        } catch let MailError.authFailed(message) {
            XCTAssertEqual(message, "NO [AUTHENTICATIONFAILED] Invalid credentials (Failure)")
        }
        let written = await transport.written
        XCTAssertEqual(written, ["A1 AUTHENTICATE XOAUTH2 \(Self.xoauth2Initial)", ""])
    }
}
