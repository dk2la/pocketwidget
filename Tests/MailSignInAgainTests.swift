import XCTest

/// "Sign in again" for a saved signed-in account, and the reasons a
/// sign-in gives in its own words. Same harness as the setup tests.
extension MailSetupFlowTests {
    private static let bob = MailSignInResult(
        email: "bob@gmail.com",
        refreshToken: "bobs-key",
        accessToken: MailAccessToken(value: "fake-token.bob", expiresAt: .distantFuture)
    )

    func testSigningInAgainChecksTheAddressWhateverSetupWasOpen() async {
        signInProviders = [.gmail]
        signInOutcome = .success(Self.bob)
        let flow = makeFlow()
        // "Add mail" was left open: no address to sign in as.
        flow.begin()
        await flow.signInAgain(as: signedInAccount("ann@gmail.com"))
        XCTAssertEqual(signInStarts.first?.1, "ann@gmail.com")
        XCTAssertEqual(flow.phase, .failed(.signInWrongAccount(expected: "ann@gmail.com")))
        XCTAssertTrue(signedInSaved.isEmpty)
    }

    func testTryingAgainAfterAFailedSignInStillChecksTheAddress() async {
        signInProviders = [.gmail]
        signInOutcome = .failure(.denied)
        let flow = makeFlow()
        let account = signedInAccount("ann@gmail.com")
        await flow.signInAgain(as: account)
        XCTAssertEqual(flow.phase, .failed(.signInDenied))
        signInOutcome = .success(Self.bob)
        await flow.signInAgain(as: account)
        XCTAssertEqual(flow.phase, .failed(.signInWrongAccount(expected: "ann@gmail.com")))
        XCTAssertTrue(signedInSaved.isEmpty)
    }

    func testSigningInAgainAsTheSameMailboxSavesIt() async {
        signInProviders = [.gmail]
        let flow = makeFlow()
        await flow.signInAgain(as: signedInAccount("ann@gmail.com"))
        XCTAssertEqual(signedInSaved.first?.0.email, "ann@gmail.com")
        XCTAssertEqual(signedInSaved.first?.0.auth, .signIn)
        XCTAssertFalse(flow.isActive)
    }

    func testSigningInAgainWhileWaitingForTheBrowserStartsNothingNew() async {
        signInProviders = [.gmail]
        let flow = makeFlow()
        let account = signedInAccount("ann@gmail.com")
        duringSignIn = { await flow.signInAgain(as: account) }
        await flow.signInAgain(as: account)
        XCTAssertEqual(signInStarts.count, 1)
    }

    func testSignInAgainIsOfferedOnlyWhereThisBuildCanSignIn() async {
        let flow = makeFlow()
        XCTAssertFalse(flow.offersSignIn(.gmail))
        await flow.signInAgain(as: signedInAccount("ann@gmail.com"))
        XCTAssertTrue(signInStarts.isEmpty)
        signInProviders = [.gmail]
        XCTAssertTrue(flow.offersSignIn(.gmail))
        XCTAssertFalse(flow.offersSignIn(.icloud), "no sign-in at iCloud at all")
    }

    // MARK: - Reasons in plain words

    func testSignInEndsMapToTheirOwnReasons() {
        XCTAssertEqual(MailSetupFailure(signIn: MailSignInError.portUnavailable), .signInPortInUse)
        XCTAssertEqual(MailSetupFailure(signIn: MailSignInError.browserUnavailable), .signInBrowserUnavailable)
        XCTAssertEqual(MailSetupFailure(signIn: MailSignInError.stateMismatch), .signInRefused)
        XCTAssertEqual(MailSetupFailure(signIn: MailSignInError.provider("invalid_scope")), .signInRefused)
        XCTAssertNil(MailSetupFailure(signIn: MailSignInError.cancelled))
    }

    func testABusyPortAndAMissingBrowserSaySoInTheAppLanguage() {
        let language = L10n.shared.language
        defer { L10n.shared.language = language }
        L10n.shared.language = .en
        let refused = MailSetupFailure.signInRefused.message(passwordOffered: false)
        let port = MailSetupFailure.signInPortInUse.message(passwordOffered: false)
        let browser = MailSetupFailure.signInBrowserUnavailable.message(passwordOffered: false)
        XCTAssertTrue(port.contains("port"), port)
        XCTAssertTrue(browser.contains("browser"), browser)
        XCTAssertNotEqual(port, refused)
        L10n.shared.language = .ru
        XCTAssertNotEqual(MailSetupFailure.signInPortInUse.message(passwordOffered: false), port)
    }

    func testSignInErrorsOutsideSetupAreInTheAppLanguage() {
        let language = L10n.shared.language
        defer { L10n.shared.language = language }
        L10n.shared.language = .ru
        XCTAssertEqual(MailSignInError.unreachable.message, L10n.t(.mailErrorSignInUnreachable))
        XCTAssertEqual(MailSignInError.accessRevoked.message, L10n.t(.mailSignedOut))
        XCTAssertEqual(MailSignInError.notSignInCapable.message, L10n.t(.mailSignInNotAvailable))
        XCTAssertNotEqual(MailSignInError.provider("x").message, MailSignInError.provider("x").localizedDescription)
    }
}
