import XCTest

/// Mail setup in the module: it watches the clipboard only while it waits
/// for a password, takes a copied app password by itself, and on Connect
/// either hands the account over or keeps everything typed with a reason.
@MainActor
final class MailSetupFlowTests: XCTestCase {
    private final class FakePasteboard: MailSetupPasteboard {
        private(set) var changeCount = 0
        private(set) var text: String?
        private(set) var readCount = 0

        func copy(_ newText: String) {
            changeCount += 1
            text = newText
        }

        func readText() -> String? {
            readCount += 1
            return text
        }
    }

    private var pasteboard = FakePasteboard()
    private var probeResult: Result<Void, Error> = .success(())
    private var probed: [(EmailAccountConfig, MailCredential)] = []
    private var saved: [(EmailAccountConfig, String)] = []
    private var saveSucceeds = true
    private var claimed: [String] = []
    /// Runs inside the probe, while the flow is connecting.
    private var duringProbe: (() -> Void)?

    /// Providers this build is registered with. None, like the build
    /// without identifiers: the password tests below run as before; the
    /// sign-in tests register Gmail.
    private var signInProviders: Set<EmailProvider> = []
    /// What the fake browser sign-in ends with.
    private var signInOutcome: Result<MailSignInResult, MailSignInError> = .success(MailSetupFlowTests.signedIn)
    private var signInStarts: [(EmailProvider, String?)] = []
    private var signInCancels = 0
    /// Runs while the fake browser is "open", in the waiting phase.
    private var duringSignIn: (() async -> Void)?
    private var signedInSaved: [(EmailAccountConfig, MailSignInResult)] = []

    private static let signedIn = MailSignInResult(
        email: "ann@gmail.com",
        refreshToken: "refresh-key",
        accessToken: MailAccessToken(value: "ya29.access", expiresAt: .distantFuture)
    )

    private func makeFlow() -> MailSetupFlow {
        let signIn = MailSetupSignIn(
            isAvailable: { [unowned self] in signInProviders.contains($0) },
            start: { [unowned self] provider, hint in
                signInStarts.append((provider, hint))
                await duringSignIn?()
                return try signInOutcome.get()
            },
            cancel: { [unowned self] in signInCancels += 1 }
        )
        let flow = MailSetupFlow(pasteboard: pasteboard, pollInterval: nil, signIn: signIn) { [unowned self] config, credential in
            probed.append((config, credential))
            duringProbe?()
            return probeResult
        }
        flow.onConnected = { [unowned self] config, password in
            saved.append((config, password))
            return saveSucceeds
        }
        flow.onSignedIn = { [unowned self] config, result in
            signedInSaved.append((config, result))
            return saveSucceeds
        }
        flow.onPasswordPickedUp = { [unowned self] in claimed.append($0) }
        return flow
    }

    // MARK: - The watch

    func testNothingIsWatchedBeforeSetupStarts() {
        let flow = makeFlow()
        XCTAssertFalse(flow.isActive)
        XCTAssertFalse(flow.isWatching)
        pasteboard.copy("abcd efgh ijkl mnop")
        flow.checkClipboard()
        XCTAssertEqual(flow.draft.password, "")
        XCTAssertEqual(pasteboard.readCount, 0)
    }

    func testStartingSetupStartsTheWatch() {
        let flow = makeFlow()
        flow.begin()
        XCTAssertTrue(flow.isActive)
        XCTAssertEqual(flow.draft.provider, .gmail)
        XCTAssertTrue(flow.isWatching)
    }

    func testProvidersWithoutAnAppPasswordPageAreNotWatched() {
        let flow = makeFlow()
        flow.begin()
        flow.select(.outlook)
        XCTAssertFalse(flow.isWatching)
        flow.select(.custom)
        XCTAssertFalse(flow.isWatching)
        flow.select(.icloud)
        XCTAssertTrue(flow.isWatching)
    }

    func testCopiedAppPasswordFillsTheField() {
        let flow = makeFlow()
        flow.begin()
        XCTAssertFalse(flow.passwordWasPickedUp)
        pasteboard.copy("abcd efgh ijkl mnop")
        flow.checkClipboard()
        XCTAssertEqual(flow.draft.password, "abcdefghijklmnop")
        XCTAssertTrue(flow.passwordWasPickedUp)
    }

    func testCopiedPasswordIsClaimedFromClipboardHistory() {
        let flow = makeFlow()
        flow.begin()
        pasteboard.copy("abcd efgh ijkl mnop")
        flow.checkClipboard()
        XCTAssertEqual(claimed, ["abcd efgh ijkl mnop"])
    }

    func testOtherCopiedTextIsIgnored() {
        let flow = makeFlow()
        flow.begin()
        flow.draft.password = "typed"
        pasteboard.copy("https://example.com/some/link")
        flow.checkClipboard()
        XCTAssertEqual(flow.draft.password, "typed")
        XCTAssertFalse(flow.passwordWasPickedUp)
        XCTAssertTrue(claimed.isEmpty)
    }

    func testAnotherProvidersFormatIsIgnored() {
        let flow = makeFlow()
        flow.begin()
        flow.select(.icloud)
        pasteboard.copy("abcd efgh ijkl mnop")
        flow.checkClipboard()
        XCTAssertEqual(flow.draft.password, "")
        pasteboard.copy("abcd-efgh-ijkl-mnop")
        flow.checkClipboard()
        XCTAssertEqual(flow.draft.password, "abcd-efgh-ijkl-mnop")
    }

    func testTextCopiedBeforeSetupStartedIsNotTaken() {
        let flow = makeFlow()
        pasteboard.copy("abcd efgh ijkl mnop")
        flow.begin()
        flow.checkClipboard()
        XCTAssertEqual(flow.draft.password, "")
    }

    func testTheWatchStopsOnceThePasswordIsFilled() {
        let flow = makeFlow()
        flow.begin()
        flow.draft.password = "typed by hand"
        XCTAssertFalse(flow.isWatching)
        pasteboard.copy("abcd efgh ijkl mnop")
        flow.checkClipboard()
        XCTAssertEqual(flow.draft.password, "typed by hand")
        flow.draft.password = ""
        XCTAssertTrue(flow.isWatching)
    }

    func testTypingOverAPickedUpPasswordDropsTheNotice() {
        let flow = makeFlow()
        flow.begin()
        pasteboard.copy("abcd efgh ijkl mnop")
        flow.checkClipboard()
        flow.draft.password = "typed by hand"
        XCTAssertFalse(flow.passwordWasPickedUp)
    }

    func testCancellingStopsTheWatchAndForgetsWhatWasTyped() {
        let flow = makeFlow()
        flow.begin()
        flow.draft.email = "ann@gmail.com"
        pasteboard.copy("abcd efgh ijkl mnop")
        flow.checkClipboard()
        flow.cancel()
        XCTAssertFalse(flow.isActive)
        XCTAssertFalse(flow.isWatching)
        XCTAssertEqual(flow.draft, MailSetupDraft())
        XCTAssertFalse(flow.passwordWasPickedUp)

        pasteboard.copy("qrst uvwx yzab cdef")
        flow.checkClipboard()
        XCTAssertEqual(flow.draft.password, "")
    }

    // MARK: - Connect

    func testConnectNeedsAnAddressAndAPassword() async {
        let flow = makeFlow()
        flow.begin()
        XCTAssertFalse(flow.canConnect)
        flow.draft.email = "ann@gmail.com"
        XCTAssertFalse(flow.canConnect)
        flow.draft.password = "abcdefghijklmnop"
        XCTAssertTrue(flow.canConnect)

        flow.draft.email = "  "
        await flow.connect()
        XCTAssertTrue(probed.isEmpty)
    }

    func testSuccessfulConnectHandsTheAccountOverAndEndsSetup() async {
        let flow = makeFlow()
        flow.begin()
        flow.draft.email = " ann@gmail.com "
        pasteboard.copy("abcd efgh ijkl mnop")
        flow.checkClipboard()

        await flow.connect()

        XCTAssertEqual(probed.count, 1)
        XCTAssertEqual(saved.count, 1)
        XCTAssertEqual(saved.first?.0.email, "ann@gmail.com")
        XCTAssertEqual(saved.first?.0.imapHost, "imap.gmail.com")
        XCTAssertEqual(saved.first?.0.presetID, "gmail")
        XCTAssertEqual(saved.first?.1, "abcdefghijklmnop")
        XCTAssertFalse(flow.isActive)
        XCTAssertFalse(flow.isWatching)
        XCTAssertEqual(flow.draft, MailSetupDraft())
    }

    func testTheWatchIsOffWhileConnecting() async {
        let flow = makeFlow()
        flow.begin()
        flow.draft.email = "ann@gmail.com"
        flow.draft.password = "abcdefghijklmnop"
        var watchedDuringProbe: Bool?
        var phaseDuringProbe: MailSetupFlow.Phase?
        duringProbe = {
            watchedDuringProbe = flow.isWatching
            phaseDuringProbe = flow.phase
        }
        await flow.connect()
        XCTAssertEqual(watchedDuringProbe, false)
        XCTAssertEqual(phaseDuringProbe, .connecting)
    }

    func testFailedConnectKeepsTheFieldsAndSaysWhy() async {
        let flow = makeFlow()
        flow.begin()
        flow.draft.email = "ann@gmail.com"
        flow.draft.password = "abcdefghijklmnop"
        probeResult = .failure(MailError.authFailed("[AUTHENTICATIONFAILED] Invalid credentials"))

        await flow.connect()

        XCTAssertTrue(saved.isEmpty)
        XCTAssertEqual(flow.phase, .failed(.rejected))
        XCTAssertTrue(flow.isActive)
        XCTAssertEqual(flow.draft.email, "ann@gmail.com")
        XCTAssertEqual(flow.draft.password, "abcdefghijklmnop")
        XCTAssertEqual(flow.draft.provider, .gmail)
        // Waiting for a better password again.
        XCTAssertTrue(flow.isWatching)
    }

    func testEditingAfterAFailureClearsTheReason() async {
        let flow = makeFlow()
        flow.begin()
        flow.draft.email = "ann@gmail.com"
        flow.draft.password = "abcdefghijklmnop"
        probeResult = .failure(MailError.timeout)
        await flow.connect()
        XCTAssertEqual(flow.phase, .failed(.unreachable))

        flow.draft.password = "qrstuvwxyzabcdef"
        XCTAssertEqual(flow.phase, .editing)
    }

    func testAccountThatCannotBeSavedIsAFailure() async {
        let flow = makeFlow()
        flow.begin()
        flow.draft.email = "ann@gmail.com"
        flow.draft.password = "abcdefghijklmnop"
        saveSucceeds = false
        await flow.connect()
        XCTAssertEqual(flow.phase, .failed(.notSaved))
        XCTAssertEqual(flow.draft.password, "abcdefghijklmnop")
    }

    func testCancellingWhileConnectingDropsTheResult() async {
        let flow = makeFlow()
        flow.begin()
        flow.draft.email = "ann@gmail.com"
        flow.draft.password = "abcdefghijklmnop"
        duringProbe = { flow.cancel() }
        await flow.connect()
        XCTAssertTrue(saved.isEmpty)
        XCTAssertFalse(flow.isActive)
    }

    // MARK: - Reasons

    func testFailureReasons() {
        XCTAssertEqual(MailSetupFailure(MailError.authFailed("no")), .rejected)
        XCTAssertEqual(MailSetupFailure(MailError.timeout), .unreachable)
        XCTAssertEqual(MailSetupFailure(MailError.connectionClosed), .unreachable)
        XCTAssertEqual(MailSetupFailure(MailError.tls("handshake")), .unreachable)
        XCTAssertEqual(MailSetupFailure(MailError.badResponse("NO mailbox")), .other("NO mailbox"))
    }

    // MARK: - The draft

    func testCustomProviderNeedsItsServers() {
        var draft = MailSetupDraft()
        draft.select(.custom)
        draft.email = "ann@example.com"
        draft.imapHost = ""
        draft.smtpHost = ""
        XCTAssertFalse(draft.isComplete)
        draft.imapHost = "imap.example.com"
        draft.smtpHost = "smtp.example.com"
        draft.smtpPort = "587"
        XCTAssertTrue(draft.isComplete)
        XCTAssertEqual(draft.config.imapHost, "imap.example.com")
        XCTAssertEqual(draft.config.smtpPort, 587)
        XCTAssertTrue(draft.config.smtpUsesSTARTTLS)
        XCTAssertEqual(draft.config.presetID, "custom")
    }

    func testDraftFromASavedAccountRoundTrips() {
        var draft = MailSetupDraft()
        draft.select(.icloud)
        draft.email = "ann@icloud.com"
        let config = draft.config
        XCTAssertEqual(MailSetupDraft(config: config).config, config)
        XCTAssertEqual(MailSetupDraft(config: config).provider, .icloud)
    }
}

/// The routes per provider and the sign-in route.
extension MailSetupFlowTests {
    // MARK: - Routes

    func testGmailOffersSignInFirstAndAPasswordUnderIt() {
        signInProviders = [.gmail]
        let flow = makeFlow()
        flow.begin()
        XCTAssertEqual(flow.routes, [.signIn, .password])
        XCTAssertEqual(flow.route, .signIn)
    }

    func testWithoutAnIdentifierGmailOffersThePasswordOnly() {
        let flow = makeFlow()
        flow.begin()
        XCTAssertEqual(flow.routes, [.password])
        XCTAssertEqual(flow.route, .password)
        XCTAssertFalse(flow.canSignIn)
    }

    func testICloudAndCustomOfferThePasswordOnly() {
        signInProviders = Set(EmailProvider.allCases)
        let flow = makeFlow()
        flow.begin()
        flow.select(.icloud)
        XCTAssertEqual(flow.routes, [.password])
        XCTAssertEqual(flow.route, .password)
        flow.select(.custom)
        XCTAssertEqual(flow.routes, [.password])
    }

    func testOutlookOffersSignInOnly() async {
        signInProviders = [.outlook]
        let flow = makeFlow()
        flow.begin()
        flow.select(.outlook)
        XCTAssertEqual(flow.routes, [.signIn])
        XCTAssertEqual(flow.route, .signIn)
        XCTAssertTrue(flow.canSignIn)
        flow.choose(.password)
        XCTAssertEqual(flow.route, .signIn)
        flow.draft.email = "ann@outlook.com"
        flow.draft.password = "password"
        XCTAssertFalse(flow.canConnect)
        await flow.connect()
        XCTAssertTrue(probed.isEmpty)
    }

    func testWithoutAnIdentifierOutlookOffersNothingToPress() async {
        let flow = makeFlow()
        flow.begin()
        flow.select(.outlook)
        XCTAssertEqual(flow.routes, [])
        XCTAssertFalse(flow.canSignIn)
        flow.draft.email = "ann@outlook.com"
        flow.draft.password = "password"
        XCTAssertFalse(flow.canConnect)
        await flow.signIn()
        await flow.connect()
        XCTAssertTrue(signInStarts.isEmpty)
        XCTAssertTrue(probed.isEmpty)
    }

    func testChoosingThePasswordLeadsToThePasswordSetup() {
        signInProviders = [.gmail]
        let flow = makeFlow()
        flow.begin()
        flow.choose(.password)
        XCTAssertEqual(flow.route, .password)
        XCTAssertTrue(flow.isWatching)
        pasteboard.copy("abcd efgh ijkl mnop")
        flow.checkClipboard()
        XCTAssertEqual(flow.draft.password, "abcdefghijklmnop")
    }

    func testSwitchingProviderComesBackToItsFirstRoute() {
        signInProviders = [.gmail]
        let flow = makeFlow()
        flow.begin()
        flow.choose(.password)
        flow.select(.icloud)
        flow.select(.gmail)
        XCTAssertEqual(flow.route, .signIn)
    }

    func testTheClipboardIsNotWatchedOnTheSignInRoute() {
        signInProviders = [.gmail]
        let flow = makeFlow()
        flow.begin()
        XCTAssertFalse(flow.isWatching)
        pasteboard.copy("abcd efgh ijkl mnop")
        flow.checkClipboard()
        XCTAssertEqual(flow.draft.password, "")
        XCTAssertEqual(pasteboard.readCount, 0)
    }

    func testConnectIsNotOfferedOnTheSignInRoute() async {
        signInProviders = [.gmail]
        let flow = makeFlow()
        flow.begin()
        flow.draft.email = "ann@gmail.com"
        flow.draft.password = "abcdefghijklmnop"
        XCTAssertFalse(flow.canConnect)
        XCTAssertTrue(flow.canSignIn)
    }

    // MARK: - Sign-in

    func testSignInWaitsForTheBrowserWithoutWatchingTheClipboard() async {
        signInProviders = [.gmail]
        let flow = makeFlow()
        flow.begin()
        var phaseInBrowser: MailSetupFlow.Phase?
        var watchedInBrowser: Bool?
        duringSignIn = {
            phaseInBrowser = flow.phase
            watchedInBrowser = flow.isWatching
        }
        await flow.signIn()
        XCTAssertEqual(phaseInBrowser, .waitingForBrowser)
        XCTAssertEqual(watchedInBrowser, false)
        XCTAssertEqual(signInStarts.first?.0, .gmail)
        // No address typed: the provider tells it.
        XCTAssertNil(signInStarts.first?.1)
    }

    func testFinishedSignInChecksTheMailboxWithTheNewKeyAndSavesASignedInAccount() async {
        signInProviders = [.gmail]
        let flow = makeFlow()
        flow.begin()
        await flow.signIn()

        XCTAssertEqual(probed.count, 1)
        XCTAssertEqual(probed.first?.0.email, "ann@gmail.com")
        XCTAssertEqual(probed.first?.1, .accessToken("ya29.access"))
        XCTAssertEqual(signedInSaved.count, 1)
        XCTAssertEqual(signedInSaved.first?.0.email, "ann@gmail.com")
        XCTAssertEqual(signedInSaved.first?.0.auth, .signIn)
        XCTAssertEqual(signedInSaved.first?.0.imapHost, "imap.gmail.com")
        XCTAssertEqual(signedInSaved.first?.1.refreshToken, "refresh-key")
        XCTAssertTrue(saved.isEmpty)
        XCTAssertFalse(flow.isActive)
    }

    func testOutlookSignInSavesASignedInOutlookAccount() async {
        signInProviders = [.outlook]
        signInOutcome = .success(MailSignInResult(
            email: "ann@outlook.com",
            refreshToken: "M.refresh",
            accessToken: MailAccessToken(value: "EwB.access", expiresAt: .distantFuture)
        ))
        let flow = makeFlow()
        flow.begin()
        flow.select(.outlook)
        await flow.signIn()

        XCTAssertEqual(signInStarts.first?.0, .outlook)
        XCTAssertEqual(probed.first?.1, .accessToken("EwB.access"))
        XCTAssertEqual(signedInSaved.first?.0.email, "ann@outlook.com")
        XCTAssertEqual(signedInSaved.first?.0.auth, .signIn)
        XCTAssertEqual(signedInSaved.first?.0.presetID, "outlook")
        XCTAssertEqual(signedInSaved.first?.0.imapHost, "outlook.office365.com")
        XCTAssertFalse(flow.isActive)
    }

    func testAMailboxThatDoesNotOpenWithTheKeyIsNotSaved() async {
        signInProviders = [.gmail]
        let flow = makeFlow()
        flow.begin()
        probeResult = .failure(MailError.authFailed("[AUTHENTICATIONFAILED] Invalid credentials"))
        await flow.signIn()
        XCTAssertTrue(signedInSaved.isEmpty)
        XCTAssertEqual(flow.phase, .failed(.signInRefused))
        XCTAssertEqual(flow.route, .signIn)
    }

    func testSignedInAccountThatCannotBeSavedIsAFailure() async {
        signInProviders = [.gmail]
        saveSucceeds = false
        let flow = makeFlow()
        flow.begin()
        await flow.signIn()
        XCTAssertEqual(flow.phase, .failed(.notSaved))
    }

    func testEachSignInOutcomeReturnsToTheChoiceWithItsOwnReason() async {
        signInProviders = [.gmail]
        let cases: [(MailSignInError, MailSetupFailure)] = [
            (.denied, .signInDenied),
            (.timedOut, .signInTimedOut),
            (.unreachable, .signInUnreachable),
            (.provider("invalid_scope"), .signInRefused),
            (.stateMismatch, .signInRefused),
            (.browserUnavailable, .signInRefused),
        ]
        for (error, failure) in cases {
            let flow = makeFlow()
            flow.begin()
            signInOutcome = .failure(error)
            await flow.signIn()
            XCTAssertEqual(flow.phase, .failed(failure), "\(error)")
            XCTAssertEqual(flow.route, .signIn, "nothing switches route by itself")
            XCTAssertTrue(flow.canSignIn, "the button is there again")
        }
        XCTAssertTrue(probed.isEmpty)
        XCTAssertTrue(signedInSaved.isEmpty)
    }

    func testCancellingTheWaitReturnsToTheChoiceQuietly() async {
        signInProviders = [.gmail]
        let flow = makeFlow()
        flow.begin()
        duringSignIn = { [unowned self] in
            flow.cancelSignIn()
            signInOutcome = .failure(.cancelled)
        }
        await flow.signIn()
        XCTAssertEqual(signInCancels, 1)
        XCTAssertEqual(flow.phase, .editing)
        XCTAssertEqual(flow.route, .signIn)
        XCTAssertTrue(flow.isActive)
        XCTAssertTrue(probed.isEmpty)
    }

    func testClosingSetupWhileWaitingStopsTheSignIn() async {
        signInProviders = [.gmail]
        let flow = makeFlow()
        flow.begin()
        duringSignIn = { flow.cancel() }
        await flow.signIn()
        XCTAssertEqual(signInCancels, 1)
        XCTAssertFalse(flow.isActive)
        XCTAssertTrue(signedInSaved.isEmpty)
    }

    // MARK: - Signing in again

    private func signedInAccount(_ email: String) -> EmailAccountConfig {
        var draft = MailSetupDraft()
        draft.email = email
        var config = draft.config
        config.auth = .signIn
        return config
    }

    func testSigningInAgainAsksForTheConnectedAddress() async {
        signInProviders = [.gmail]
        let flow = makeFlow()
        flow.begin(from: signedInAccount("ann@gmail.com"))
        XCTAssertEqual(flow.route, .signIn)
        await flow.signIn()
        XCTAssertEqual(signInStarts.first?.1, "ann@gmail.com")
        XCTAssertEqual(signedInSaved.first?.0.email, "ann@gmail.com")
        XCTAssertFalse(flow.isActive)
    }

    func testOutlookSignsInAgainWithMicrosoft() async {
        signInProviders = [.outlook]
        signInOutcome = .success(MailSignInResult(
            email: "ann@outlook.com",
            refreshToken: "M.refresh",
            accessToken: MailAccessToken(value: "EwB.access", expiresAt: .distantFuture)
        ))
        var draft = MailSetupDraft()
        draft.select(.outlook)
        draft.email = "ann@outlook.com"
        var config = draft.config
        config.auth = .signIn
        let flow = makeFlow()
        flow.begin(from: config)
        XCTAssertEqual(flow.route, .signIn)
        await flow.signIn()
        XCTAssertEqual(signInStarts.first?.0, .outlook)
        XCTAssertEqual(signInStarts.first?.1, "ann@outlook.com")
        XCTAssertEqual(signedInSaved.first?.0.presetID, "outlook")
        XCTAssertFalse(flow.isActive)
    }

    /// An Outlook account saved with a password before this release has no
    /// password route to come back to: setup opens on the Microsoft sign-in.
    func testAnOutlookPasswordAccountComesBackOnTheSignIn() {
        signInProviders = [.outlook]
        var draft = MailSetupDraft()
        draft.select(.outlook)
        draft.email = "ann@outlook.com"
        let flow = makeFlow()
        flow.begin(from: draft.config)
        XCTAssertEqual(flow.route, .signIn)
        XCTAssertFalse(flow.canConnect)
    }

    func testSigningInAgainAsAnotherMailboxIsRefusedAndNothingChanges() async {
        signInProviders = [.gmail]
        signInOutcome = .success(MailSignInResult(
            email: "bob@gmail.com",
            refreshToken: "bobs-key",
            accessToken: MailAccessToken(value: "ya29.bob", expiresAt: .distantFuture)
        ))
        let flow = makeFlow()
        flow.begin(from: signedInAccount("Ann@gmail.com"))
        await flow.signIn()
        XCTAssertEqual(flow.phase, .failed(.signInWrongAccount(expected: "Ann@gmail.com")))
        XCTAssertTrue(probed.isEmpty)
        XCTAssertTrue(signedInSaved.isEmpty)
    }

    func testTheSameAddressInAnotherCaseIsTheSameMailbox() async {
        signInProviders = [.gmail]
        let flow = makeFlow()
        flow.begin(from: signedInAccount("Ann@Gmail.com"))
        await flow.signIn()
        XCTAssertEqual(signedInSaved.count, 1)
    }

    /// A password account whose password went missing comes back on the
    /// password route: the password is all there is to enter.
    func testAPasswordAccountComesBackOnThePasswordRoute() {
        signInProviders = [.gmail]
        var draft = MailSetupDraft()
        draft.email = "ann@gmail.com"
        let flow = makeFlow()
        flow.begin(from: draft.config)
        XCTAssertEqual(flow.route, .password)
        XCTAssertEqual(flow.draft.email, "ann@gmail.com")
    }

    /// After a re-sign-in is closed, a new setup is a new mailbox again.
    func testCancellingForgetsTheAddressToSignInAs() async {
        signInProviders = [.gmail]
        let flow = makeFlow()
        flow.begin(from: signedInAccount("zed@gmail.com"))
        flow.cancel()
        flow.begin()
        await flow.signIn()
        XCTAssertEqual(signedInSaved.first?.0.email, "ann@gmail.com")
    }
}

/// Setup opened on a saved account (Settings, or an account that lost its
/// secret) opens on the route the account was made by.
extension MailSetupFlowTests {
    private static func savedGmail(_ auth: EmailAuthKind) -> EmailAccountConfig {
        var draft = MailSetupDraft()
        draft.email = "ann@gmail.com"
        var config = draft.config
        config.auth = auth
        return config
    }

    func testASavedPasswordAccountOpensOnThePasswordRoute() {
        signInProviders = [.gmail]
        let flow = makeFlow()
        flow.begin(from: Self.savedGmail(.password))
        XCTAssertEqual(flow.routes, [.signIn, .password])
        XCTAssertEqual(flow.route, .password)
        XCTAssertEqual(flow.draft.email, "ann@gmail.com")
        XCTAssertTrue(flow.isWatching)
    }

    func testASavedSignedInAccountOpensOnTheSignInRoute() {
        signInProviders = [.gmail]
        let flow = makeFlow()
        flow.begin(from: Self.savedGmail(.signIn))
        XCTAssertEqual(flow.route, .signIn)
        XCTAssertTrue(flow.canSignIn)
    }

    func testAPasswordAccountCanStillChooseSignIn() {
        signInProviders = [.gmail]
        let flow = makeFlow()
        flow.begin(from: Self.savedGmail(.password))
        flow.choose(.signIn)
        XCTAssertEqual(flow.route, .signIn)
        XCTAssertTrue(flow.canSignIn)
    }
}

/// Yandex: Pocket cannot learn the address from Yandex, so its sign-in asks
/// for the address first, and a mailbox whose mail-client access is off
/// says which settings to switch on.
extension MailSetupFlowTests {
    private static let yandexSignedIn = MailSignInResult(
        email: "person@yandex.ru",
        refreshToken: "1:refresh",
        accessToken: MailAccessToken(value: "y0_access", expiresAt: .distantFuture)
    )

    func testYandexOffersSignInFirstAndAPasswordUnderIt() {
        signInProviders = [.yandex]
        let flow = makeFlow()
        flow.begin()
        flow.select(.yandex)
        XCTAssertEqual(flow.routes, [.signIn, .password])
        XCTAssertEqual(flow.route, .signIn)
    }

    func testWithoutAnIdentifierYandexOffersThePasswordOnly() {
        let flow = makeFlow()
        flow.begin()
        flow.select(.yandex)
        XCTAssertEqual(flow.routes, [.password])
        XCTAssertFalse(flow.canSignIn)
    }

    func testYandexSignInAsksForTheAddressFirst() async {
        signInProviders = [.yandex]
        signInOutcome = .success(Self.yandexSignedIn)
        let flow = makeFlow()
        flow.begin()
        flow.select(.yandex)
        XCTAssertTrue(flow.signInNeedsAddress)
        XCTAssertFalse(flow.canSignIn)
        await flow.signIn()
        XCTAssertTrue(signInStarts.isEmpty)

        flow.draft.email = "person"
        XCTAssertFalse(flow.canSignIn)
        flow.draft.email = " person@yandex.ru "
        XCTAssertTrue(flow.canSignIn)
        await flow.signIn()
        XCTAssertEqual(signInStarts.first?.0, .yandex)
        XCTAssertEqual(signInStarts.first?.1, "person@yandex.ru")
        XCTAssertEqual(signedInSaved.first?.0.email, "person@yandex.ru")
        XCTAssertEqual(signedInSaved.first?.0.imapHost, "imap.yandex.com")
        XCTAssertEqual(signedInSaved.first?.0.auth, .signIn)
    }

    func testGmailSignInDoesNotAskForTheAddress() {
        signInProviders = [.gmail]
        let flow = makeFlow()
        flow.begin()
        XCTAssertFalse(flow.signInNeedsAddress)
        XCTAssertTrue(flow.canSignIn)
    }

    func testYandexMailboxThatRefusesTheKeySaysWhatToSwitchOn() async {
        signInProviders = [.yandex]
        signInOutcome = .success(Self.yandexSignedIn)
        probeResult = .failure(MailError.authFailed("[AUTHENTICATIONFAILED] AUTHENTICATE Invalid credentials or IMAP is disabled"))
        let flow = makeFlow()
        flow.begin()
        flow.select(.yandex)
        flow.draft.email = "person@yandex.ru"
        await flow.signIn()
        XCTAssertTrue(signedInSaved.isEmpty)
        XCTAssertEqual(flow.phase, .failed(.signInMailClientsOff))
        XCTAssertEqual(flow.route, .signIn)
        XCTAssertEqual(flow.draft.email, "person@yandex.ru")
    }

    func testSigningInAgainAtYandexUsesTheConnectedAddress() async {
        signInProviders = [.yandex]
        signInOutcome = .success(Self.yandexSignedIn)
        var draft = MailSetupDraft()
        draft.select(.yandex)
        draft.email = "person@yandex.ru"
        var config = draft.config
        config.auth = .signIn
        let flow = makeFlow()
        flow.begin(from: config)
        XCTAssertEqual(flow.route, .signIn)
        XCTAssertTrue(flow.canSignIn)
        await flow.signIn()
        XCTAssertEqual(signInStarts.first?.1, "person@yandex.ru")
        XCTAssertEqual(signedInSaved.count, 1)
    }
}
