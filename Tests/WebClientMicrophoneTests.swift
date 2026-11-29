import XCTest

/// Who gets the microphone for a voice message: only the messenger's own
/// page, on screen, with macOS access — and never the camera.
final class WebClientMicrophoneTests: XCTestCase {
    private func profile(_ messenger: Messenger, server: String? = nil) -> WebClientProfile {
        let account: ChatAccount
        if let server, let parsed = MattermostServer(input: server) {
            account = WebClientAccounts.newMattermostAccount(server: parsed, existing: [])
        } else {
            account = WebClientAccounts.newAccount(messenger, existing: [])
        }
        return WebClientProfile.of(account)!
    }

    private func decision(
        _ kind: WebClientMicrophone.Kind = .microphone,
        scheme: String = "https",
        host: String,
        in messenger: Messenger,
        server: String? = nil,
        onScreen: Bool = true,
        access: WebClientMicrophone.SystemAccess = .authorized
    ) -> WebClientMicrophone.Decision {
        WebClientMicrophone.decision(
            kind: kind,
            origin: .init(scheme: scheme, host: host),
            profile: profile(messenger, server: server),
            isOnScreen: onScreen,
            systemAccess: access
        )
    }

    func testTheMessengersOwnPageGetsTheMicrophone() {
        XCTAssertEqual(decision(host: "web.telegram.org", in: .telegram), .grant)
        XCTAssertEqual(decision(host: "web.whatsapp.com", in: .whatsapp), .grant)
        XCTAssertEqual(decision(host: "acme.slack.com", in: .slack), .grant)
        XCTAssertEqual(decision(host: "app.slack.com", in: .slack), .grant)
        XCTAssertEqual(decision(host: "chat.example.com", in: .mattermost, server: "https://chat.example.com"), .grant)
    }

    func testAMattermostServerOverHTTPGetsIt() {
        XCTAssertEqual(
            decision(scheme: "http", host: "chat.local", in: .mattermost, server: "http://chat.local"), .grant
        )
    }

    func testOtherHostsDoNot() {
        XCTAssertEqual(decision(host: "web.whatsapp.com", in: .telegram), .deny)
        XCTAssertEqual(decision(host: "web.telegram.org.evil.test", in: .telegram), .deny)
        XCTAssertEqual(decision(scheme: "http", host: "web.telegram.org", in: .telegram), .deny)
        XCTAssertEqual(decision(host: "other.example.com", in: .mattermost, server: "https://chat.example.com"), .deny)
    }

    func testSignInProvidersDoNot() {
        XCTAssertEqual(decision(host: "accounts.google.com", in: .slack), .deny)
        XCTAssertEqual(decision(host: "acme.okta.com", in: .mattermost, server: "https://chat.example.com"), .deny)
    }

    func testTheCameraIsNeverGranted() {
        XCTAssertEqual(decision(.camera, host: "web.telegram.org", in: .telegram), .deny)
        XCTAssertEqual(decision(.cameraAndMicrophone, host: "web.telegram.org", in: .telegram), .deny)
    }

    func testAPageOffScreenDoesNotGetIt() {
        XCTAssertEqual(decision(host: "web.telegram.org", in: .telegram, onScreen: false), .deny)
    }

    func testMacOSAccessDecides() {
        XCTAssertEqual(decision(host: "web.telegram.org", in: .telegram, access: .notDetermined), .askSystem)
        XCTAssertEqual(decision(host: "web.telegram.org", in: .telegram, access: .denied), .deny)
    }
}
