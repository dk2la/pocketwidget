import XCTest

/// Where a click or a redirect inside a messenger's page may lead, and which
/// browser identity the page sees.
final class WebClientNavigationTests: XCTestCase {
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
        _ url: String?, _ target: WebClientNavigation.Target, in messenger: Messenger = .whatsapp, server: String? = nil
    ) -> WebClientNavigation.Decision {
        WebClientNavigation.decision(
            for: url.flatMap(URL.init(string:)), target: target, profile: profile(messenger, server: server)
        )
    }

    // MARK: WhatsApp

    func testTheWebClientStaysInThePanel() {
        XCTAssertEqual(decision("https://web.whatsapp.com/", .mainFrame), .allow)
        XCTAssertEqual(decision("https://WEB.WhatsApp.com/send?x=1", .mainFrame), .allow)
    }

    func testOtherHostsLeaveForTheBrowser() {
        XCTAssertEqual(decision("https://example.com/article", .mainFrame), .openInBrowser)
        XCTAssertEqual(decision("https://api.whatsapp.com/send?phone=1", .mainFrame), .openInBrowser)
        XCTAssertEqual(decision("https://wa.me/123", .mainFrame), .openInBrowser)
        XCTAssertEqual(decision("http://web.whatsapp.com/", .mainFrame), .openInBrowser)
    }

    func testLookAlikeHostsAreNotTheWebClient() {
        XCTAssertEqual(decision("https://web.whatsapp.com.evil.test/", .mainFrame), .openInBrowser)
        XCTAssertEqual(decision("https://evilweb.whatsapp.com/", .mainFrame), .openInBrowser)
    }

    func testMailAndPhoneLinksGoToTheSystem() {
        XCTAssertEqual(decision("mailto:anna@example.com", .mainFrame), .openInBrowser)
        XCTAssertEqual(decision("tel:+123", .newWindow), .openInBrowser)
    }

    func testFilesAndAppSchemesNeverOpen() {
        XCTAssertEqual(decision("file:///etc/passwd", .mainFrame), .cancel)
        XCTAssertEqual(decision("file:///etc/passwd", .newWindow), .cancel)
        XCTAssertEqual(decision("pocket://run", .newWindow), .cancel)
        XCTAssertEqual(decision("javascript:alert(1)", .mainFrame), .cancel)
        XCTAssertEqual(decision("data:text/html,hi", .mainFrame), .cancel)
    }

    func testBlankAndBlobPagesAreTheClientsOwn() {
        XCTAssertEqual(decision("about:blank", .mainFrame), .allow)
        XCTAssertEqual(decision("blob:https://web.whatsapp.com/1234", .mainFrame), .allow)
        XCTAssertEqual(decision(nil, .mainFrame), .allow)
    }

    func testNewWindowsAlwaysGoToTheBrowser() {
        XCTAssertEqual(decision("https://web.whatsapp.com/", .newWindow), .openInBrowser)
        XCTAssertEqual(decision("https://example.com", .newWindow), .openInBrowser)
        XCTAssertEqual(decision(nil, .newWindow), .cancel)
    }

    func testFramesInsideThePageLoadFreely() {
        XCTAssertEqual(decision("https://static.whatsapp.net/frame", .subframe), .allow)
        XCTAssertEqual(decision("https://example.com/embed", .subframe), .allow)
    }

    // MARK: Telegram

    func testTelegramStartsOnWebAAndStaysOnItsHost() {
        XCTAssertEqual(profile(.telegram).startURL.absoluteString, "https://web.telegram.org/a/")
        XCTAssertEqual(decision("https://web.telegram.org/k/#@durov", .mainFrame, in: .telegram), .allow)
        XCTAssertEqual(decision("https://web.telegram.org/a/", .mainFrame, in: .telegram), .allow)
        XCTAssertEqual(decision("https://t.me/durov", .mainFrame, in: .telegram), .openInBrowser)
        XCTAssertEqual(decision("https://web.whatsapp.com/", .mainFrame, in: .telegram), .openInBrowser)
    }

    // MARK: Slack

    func testSlackWorkspacesAndSignInStayInThePanel() {
        XCTAssertEqual(decision("https://app.slack.com/client/T1/C1", .mainFrame, in: .slack), .allow)
        XCTAssertEqual(decision("https://slack.com/signin", .mainFrame, in: .slack), .allow)
        XCTAssertEqual(decision("https://acme.slack.com/sso/saml", .mainFrame, in: .slack), .allow)
        XCTAssertEqual(decision("https://accounts.google.com/o/oauth2/auth", .mainFrame, in: .slack), .allow)
        XCTAssertEqual(decision("https://acme.okta.com/app/slack", .mainFrame, in: .slack), .allow)
    }

    func testSlackLinksAndLookAlikesLeave() {
        XCTAssertEqual(decision("https://example.com", .mainFrame, in: .slack), .openInBrowser)
        XCTAssertEqual(decision("https://evilslack.com/", .mainFrame, in: .slack), .openInBrowser)
        XCTAssertEqual(decision("https://slack.com.evil.test/", .mainFrame, in: .slack), .openInBrowser)
        XCTAssertEqual(decision("http://slack.com/signin", .mainFrame, in: .slack), .openInBrowser)
        XCTAssertEqual(decision("slack://open", .mainFrame, in: .slack), .cancel)
        XCTAssertEqual(decision("https://app.slack.com/client", .newWindow, in: .slack), .openInBrowser)
    }

    func testOtherMessengersDoNotSignInThroughIdentityProviders() {
        XCTAssertEqual(decision("https://accounts.google.com/", .mainFrame, in: .whatsapp), .openInBrowser)
        XCTAssertEqual(decision("https://accounts.google.com/", .mainFrame, in: .telegram), .openInBrowser)
    }

    func testSlackSignInHintShowsUntilTheWorkspaceOpens() {
        let slack = profile(.slack)
        XCTAssertTrue(slack.isSigningIn(at: nil))
        XCTAssertTrue(slack.isSigningIn(at: URL(string: "https://slack.com/signin")))
        XCTAssertTrue(slack.isSigningIn(at: URL(string: "https://app.slack.com/client")))
        XCTAssertFalse(slack.isSigningIn(at: URL(string: "https://app.slack.com/client/T1/C1")))
        XCTAssertFalse(profile(.telegram).isSigningIn(at: nil))
    }

    // MARK: Mattermost

    func testMattermostStartsOnItsServerAndStaysThere() {
        let server = "https://chat.example.com/mm"
        XCTAssertEqual(profile(.mattermost, server: server).startURL.absoluteString, server)
        XCTAssertEqual(decision("https://chat.example.com/acme/channels/town-square", .mainFrame, in: .mattermost, server: server), .allow)
        XCTAssertEqual(decision("https://gitlab.com/oauth/authorize", .mainFrame, in: .mattermost, server: server), .allow)
        XCTAssertEqual(decision("https://other.example.com/", .mainFrame, in: .mattermost, server: server), .openInBrowser)
        XCTAssertEqual(decision("http://chat.example.com/", .mainFrame, in: .mattermost, server: server), .openInBrowser)
    }

    func testMattermostOverHTTPIsAllowedOnlyForItsOwnServer() {
        let server = "http://localhost:8065"
        XCTAssertEqual(decision("http://localhost:8065/login", .mainFrame, in: .mattermost, server: server), .allow)
        XCTAssertEqual(decision("http://accounts.google.com/", .mainFrame, in: .mattermost, server: server), .openInBrowser)
    }

    func testMattermostWithoutAServerHasNoPage() {
        XCTAssertNil(WebClientProfile.of(ChatAccount(id: "m", messenger: .mattermost, title: "m")))
    }

    // MARK: User agent

    func testUserAgentNameMatchesTheSafariOfTheSystem() {
        XCTAssertEqual(WebClientUserAgent.applicationName(macOSMajor: 14), "Version/17.6 Safari/605.1.15")
        XCTAssertEqual(WebClientUserAgent.applicationName(macOSMajor: 15), "Version/18.6 Safari/605.1.15")
        XCTAssertEqual(WebClientUserAgent.applicationName(macOSMajor: 26), "Version/26.0 Safari/605.1.15")
        XCTAssertEqual(WebClientUserAgent.applicationName(macOSMajor: 27), "Version/27.0 Safari/605.1.15")
    }

    func testSlackIsToldTheSafariItRequires() {
        XCTAssertEqual(WebClientUserAgent.applicationName(macOSMajor: 14, minimumSafari: 26), "Version/26.0 Safari/605.1.15")
        XCTAssertEqual(WebClientUserAgent.applicationName(macOSMajor: 15, minimumSafari: 26), "Version/26.0 Safari/605.1.15")
        XCTAssertEqual(WebClientUserAgent.applicationName(macOSMajor: 27, minimumSafari: 26), "Version/27.0 Safari/605.1.15")
        XCTAssertEqual(profile(.slack).minimumSafari, 26)
        XCTAssertNil(profile(.whatsapp).minimumSafari)
    }

    func testUserAgentOfOlderSystemsFallsBackToTheOldestKnown() {
        XCTAssertEqual(WebClientUserAgent.applicationName(macOSMajor: 13), "Version/17.6 Safari/605.1.15")
    }

    func testCurrentUserAgentNameIsSafariLike() {
        let name = WebClientUserAgent.applicationName(for: profile(.whatsapp))
        XCTAssertTrue(name.hasPrefix("Version/"))
        XCTAssertTrue(name.hasSuffix("Safari/605.1.15"))
    }
}
