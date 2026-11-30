import XCTest

/// Access keys by account, for any purpose: a valid one for every request,
/// renewed near its expiry, one renewal shared by everyone asking meanwhile,
/// and the refresh key kept in its own Keychain entry.
@MainActor
final class SignInAccessKeysTests: XCTestCase {
    private final class InMemorySecretStore: SecretStore {
        var items: [String: String] = [:]
        func setPassword(_ value: String, account: String) throws { items[account] = value }
        func password(account: String) throws -> String? { items[account] }
        func deletePassword(account: String) throws { items[account] = nil }
    }

    /// Plays the token endpoint; can hold renewals so callers pile up.
    private actor FakeProvider {
        private(set) var renewals: [String] = []
        var answer: Result<MailTokenRenewal, MailSignInError>
        private var gate: CheckedContinuation<Void, Never>?
        private var holds = false

        init(answer: Result<MailTokenRenewal, MailSignInError>) { self.answer = answer }

        func hold() { holds = true }

        func release() {
            holds = false
            gate?.resume()
            gate = nil
        }

        func renew(_ refreshToken: String) async throws -> MailTokenRenewal {
            renewals.append(refreshToken)
            if holds { await withCheckedContinuation { gate = $0 } }
            return try answer.get()
        }
    }

    private static let account = "calendar-account-1"
    private static let provider = SignInProviderKind.google.provider(for: .calendar).withClientID("test-client")
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private var store = InMemorySecretStore()
    private var provider = FakeProvider(answer: .failure(.unreachable))

    override func setUp() {
        store = InMemorySecretStore()
        provider = FakeProvider(answer: .success(renewal("fake-token.renewed")))
    }

    private func renewal(_ access: String, refresh: String? = nil) -> MailTokenRenewal {
        MailTokenRenewal(accessToken: MailAccessToken(value: access, expiresAt: now.addingTimeInterval(3600)), refreshToken: refresh)
    }

    private func makeKeys() -> SignInAccessKeys {
        let provider = provider
        let now = now
        return SignInAccessKeys(refreshKeys: SecretVault(store: store), now: { now }, renew: { _, refreshToken in
            try await provider.renew(refreshToken)
        })
    }

    private func signedIn(_ keys: SignInAccessKeys, accessExpiresIn: TimeInterval) throws {
        try keys.store(MailSignInResult(
            email: "ann@gmail.com",
            refreshToken: "refresh-key",
            accessToken: MailAccessToken(value: "fake-token.first", expiresAt: now.addingTimeInterval(accessExpiresIn))
        ), for: Self.account)
    }

    func testStoringKeepsTheRefreshKeyUnderTheAccountAndUsesTheFirstAccessKey() async throws {
        let keys = makeKeys()
        try signedIn(keys, accessExpiresIn: 3000)
        XCTAssertEqual(store.items, [Self.account: "refresh-key"])
        XCTAssertTrue(keys.hasRefreshKey(for: Self.account))
        let token = try await keys.accessToken(for: Self.account, provider: Self.provider)
        XCTAssertEqual(token.value, "fake-token.first")
        let renewals = await provider.renewals
        XCTAssertTrue(renewals.isEmpty)
    }

    func testAKeyNearItsExpiryIsRenewedAndARotatedRefreshKeyKept() async throws {
        provider = FakeProvider(answer: .success(renewal("fake-token.renewed", refresh: "refresh-key.2")))
        let keys = makeKeys()
        try signedIn(keys, accessExpiresIn: 60)
        let token = try await keys.accessToken(for: Self.account, provider: Self.provider)
        XCTAssertEqual(token.value, "fake-token.renewed")
        XCTAssertEqual(store.items[Self.account], "refresh-key.2")
        let renewals = await provider.renewals
        XCTAssertEqual(renewals, ["refresh-key"])
    }

    func testCallersAskingDuringARenewalShareIt() async throws {
        let keys = makeKeys()
        try signedIn(keys, accessExpiresIn: 0)
        await provider.hold()
        async let first = keys.accessToken(for: Self.account, provider: Self.provider)
        async let second = keys.accessToken(for: Self.account, provider: Self.provider)
        try await Task.sleep(for: .milliseconds(50))
        await provider.release()
        let values = try await [first.value, second.value]
        XCTAssertEqual(values, ["fake-token.renewed", "fake-token.renewed"])
        let renewals = await provider.renewals
        XCTAssertEqual(renewals.count, 1)
    }

    func testARejectedKeyIsRenewed() async throws {
        let keys = makeKeys()
        try signedIn(keys, accessExpiresIn: 3000)
        let token = try await keys.renewedAccessToken(for: Self.account, provider: Self.provider, rejected: "fake-token.first")
        XCTAssertEqual(token.value, "fake-token.renewed")
    }

    func testWithoutARefreshKeyAccessIsRevoked() async {
        let keys = makeKeys()
        XCTAssertFalse(keys.hasRefreshKey(for: Self.account))
        do {
            _ = try await keys.accessToken(for: Self.account, provider: Self.provider)
            XCTFail("expected accessRevoked")
        } catch {
            XCTAssertEqual(error as? MailSignInError, .accessRevoked)
        }
    }

    func testForgettingRemovesTheKeysEverywhere() async throws {
        let keys = makeKeys()
        try signedIn(keys, accessExpiresIn: 3000)
        keys.forget(Self.account)
        XCTAssertTrue(store.items.isEmpty)
        XCTAssertFalse(keys.hasRefreshKey(for: Self.account))
        do {
            _ = try await keys.accessToken(for: Self.account, provider: Self.provider)
            XCTFail("expected accessRevoked")
        } catch {
            XCTAssertEqual(error as? MailSignInError, .accessRevoked)
        }
    }
}
