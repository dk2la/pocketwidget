import XCTest

/// Access keys of signed-in accounts: a valid one for every connection,
/// renewed quietly near its expiry, one renewal shared by everyone asking
/// meanwhile, and the refresh key in the Keychain kept up to date.
@MainActor
final class MailAccessKeysTests: XCTestCase {
    private final class InMemorySecretStore: SecretStore {
        var items: [String: String] = [:]
        func setPassword(_ value: String, account: String) throws { items[account] = value }
        func password(account: String) throws -> String? { items[account] }
        func deletePassword(account: String) throws { items[account] = nil }
    }

    /// Plays the provider's token endpoint behind `MailSignIn.refresh`.
    private actor FakeProvider {
        private(set) var renewals: [String] = []
        var answer: Result<MailTokenRenewal, MailSignInError>
        /// Holds every renewal until released, so callers pile up behind it.
        private var gate: CheckedContinuation<Void, Never>?
        private var holds = false

        init(answer: Result<MailTokenRenewal, MailSignInError>) {
            self.answer = answer
        }

        func set(_ newAnswer: Result<MailTokenRenewal, MailSignInError>) { answer = newAnswer }
        func hold() { holds = true }

        func release() {
            holds = false
            gate?.resume()
            gate = nil
        }

        func renew(_ refreshToken: String) async throws -> MailTokenRenewal {
            renewals.append(refreshToken)
            if holds {
                await withCheckedContinuation { gate = $0 }
            }
            return try answer.get()
        }
    }

    private static let address = "ann@gmail.com"
    private static let provider = MailSignInProvider.google.withClientID("test-client")
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private var signInKeys = InMemorySecretStore()
    private var keychain: MailKeychain!
    private var provider: FakeProvider!

    override func setUp() {
        signInKeys = InMemorySecretStore()
        keychain = MailKeychain(passwords: SecretVault(store: InMemorySecretStore()), signInKeys: SecretVault(store: signInKeys))
        provider = FakeProvider(answer: .success(renewal("fake-token.renewed")))
    }

    private func renewal(_ access: String, refresh: String? = nil) -> MailTokenRenewal {
        MailTokenRenewal(accessToken: MailAccessToken(value: access, expiresAt: now.addingTimeInterval(3600)), refreshToken: refresh)
    }

    private func makeKeys() -> MailAccessKeys {
        let provider = provider!
        let now = now
        return MailAccessKeys(keychain: keychain, now: { now }, renew: { _, refreshToken in
            try await provider.renew(refreshToken)
        })
    }

    private func signedIn(_ keys: MailAccessKeys, accessExpiresIn: TimeInterval) throws {
        try keys.store(MailSignInResult(
            email: Self.address,
            refreshToken: "refresh-key",
            accessToken: MailAccessToken(value: "fake-token.first", expiresAt: now.addingTimeInterval(accessExpiresIn))
        ), for: Self.address)
    }

    func testAFreshKeyIsUsedAsIs() async throws {
        let keys = makeKeys()
        try signedIn(keys, accessExpiresIn: 3000)
        let token = try await keys.accessToken(for: Self.address, provider: Self.provider)
        XCTAssertEqual(token.value, "fake-token.first")
        let renewals = await provider.renewals
        XCTAssertTrue(renewals.isEmpty)
    }

    func testAKeyNearItsExpiryIsRenewedFirst() async throws {
        let keys = makeKeys()
        try signedIn(keys, accessExpiresIn: 30)
        let token = try await keys.accessToken(for: Self.address, provider: Self.provider)
        XCTAssertEqual(token.value, "fake-token.renewed")
        let renewals = await provider.renewals
        XCTAssertEqual(renewals, ["refresh-key"])
        // The renewed key is the one handed out from now on.
        let again = try await keys.accessToken(for: Self.address, provider: Self.provider)
        XCTAssertEqual(again.value, "fake-token.renewed")
        let total = await provider.renewals.count
        XCTAssertEqual(total, 1)
    }

    /// After a relaunch only the refresh key is left: the first connection
    /// renews.
    func testWithNoKeyInMemoryTheRefreshKeyFromTheKeychainIsUsed() async throws {
        try keychain.setSignInKey("stored-refresh-key", for: Self.address)
        let keys = makeKeys()
        let token = try await keys.accessToken(for: Self.address, provider: Self.provider)
        XCTAssertEqual(token.value, "fake-token.renewed")
        let renewals = await provider.renewals
        XCTAssertEqual(renewals, ["stored-refresh-key"])
    }

    func testConcurrentRequestsShareOneRenewal() async throws {
        let keys = makeKeys()
        try signedIn(keys, accessExpiresIn: 0)
        await provider.hold()
        async let first = keys.accessToken(for: Self.address, provider: Self.provider)
        async let second = keys.accessToken(for: Self.address, provider: Self.provider)
        async let third = keys.accessToken(for: Self.address, provider: Self.provider)
        // Let all three reach the renewal before the provider answers.
        for _ in 0..<20 { await Task.yield() }
        await provider.release()
        let tokens = try await [first, second, third].map(\.value)
        XCTAssertEqual(tokens, ["fake-token.renewed", "fake-token.renewed", "fake-token.renewed"])
        let renewals = await provider.renewals
        XCTAssertEqual(renewals.count, 1)
    }

    func testARotatedRefreshKeyReplacesTheOldOne() async throws {
        await provider.set(.success(renewal("fake-token.renewed", refresh: "rotated-key")))
        let keys = makeKeys()
        try signedIn(keys, accessExpiresIn: 0)
        _ = try await keys.accessToken(for: Self.address, provider: Self.provider)
        XCTAssertEqual(signInKeys.items[Self.address], "rotated-key")
    }

    func testARejectedKeyIsRenewedEvenWhenItLooksFresh() async throws {
        let keys = makeKeys()
        try signedIn(keys, accessExpiresIn: 3000)
        let token = try await keys.renewedAccessToken(for: Self.address, provider: Self.provider, rejected: "fake-token.first")
        XCTAssertEqual(token.value, "fake-token.renewed")
        let renewals = await provider.renewals
        XCTAssertEqual(renewals.count, 1)
    }

    /// Two connections refused with the same key: the second one finds the
    /// key already renewed by the first.
    func testAKeyAlreadyReplacedIsNotRenewedAgain() async throws {
        let keys = makeKeys()
        try signedIn(keys, accessExpiresIn: 3000)
        _ = try await keys.renewedAccessToken(for: Self.address, provider: Self.provider, rejected: "fake-token.first")
        let token = try await keys.renewedAccessToken(for: Self.address, provider: Self.provider, rejected: "fake-token.first")
        XCTAssertEqual(token.value, "fake-token.renewed")
        let renewals = await provider.renewals
        XCTAssertEqual(renewals.count, 1)
    }

    func testARefusedRenewalIsTheSignInAgainSignal() async throws {
        await provider.set(.failure(.accessRevoked))
        let keys = makeKeys()
        try signedIn(keys, accessExpiresIn: 0)
        do {
            _ = try await keys.accessToken(for: Self.address, provider: Self.provider)
            XCTFail("expected accessRevoked")
        } catch MailSignInError.accessRevoked {}
        // The account stays as it was: signing in again restores it.
        XCTAssertEqual(signInKeys.items[Self.address], "refresh-key")
    }

    func testANetworkErrorIsNotTheSignInAgainSignal() async throws {
        await provider.set(.failure(.unreachable))
        let keys = makeKeys()
        try signedIn(keys, accessExpiresIn: 0)
        do {
            _ = try await keys.accessToken(for: Self.address, provider: Self.provider)
            XCTFail("expected unreachable")
        } catch MailSignInError.unreachable {}
        // Retried on the next connection.
        await provider.set(.success(renewal("fake-token.renewed")))
        let token = try await keys.accessToken(for: Self.address, provider: Self.provider)
        XCTAssertEqual(token.value, "fake-token.renewed")
    }

    func testNoRefreshKeyMeansSignInAgain() async throws {
        let keys = makeKeys()
        do {
            _ = try await keys.accessToken(for: Self.address, provider: Self.provider)
            XCTFail("expected accessRevoked")
        } catch MailSignInError.accessRevoked {}
        let renewals = await provider.renewals
        XCTAssertTrue(renewals.isEmpty)
    }

    func testForgettingTheAccountLeavesNoKey() async throws {
        let keys = makeKeys()
        try signedIn(keys, accessExpiresIn: 3000)
        keys.forget(Self.address)
        XCTAssertTrue(signInKeys.items.isEmpty)
        do {
            _ = try await keys.accessToken(for: Self.address, provider: Self.provider)
            XCTFail("expected accessRevoked")
        } catch MailSignInError.accessRevoked {}
    }
}
