/// The identifiers Pocket is registered under at each mail provider. The
/// owner registers the app and fills these in; while one is empty, that
/// provider is not sign-in capable and setup offers no button for it.
///
/// They are committed on purpose: there is no Pocket server to hand them out,
/// and none of them is a secret. A client identifier is sent in the clear in
/// every browser sign-in. Google gives desktop apps a "client secret" too,
/// but says it cannot be kept confidential in an installed app and does not
/// treat it as one; sign-in is protected by PKCE instead.
///
/// The repository runs a secret scanner. When the real Google values land,
/// add an allowlist entry for them to `.gitleaks.toml`, the way the Sparkle
/// public key is allowed there.
enum MailSignInIdentifiers {
    /// Google Cloud "Desktop app" OAuth client.
    static let googleClientID = ""
    /// Shown next to the client ID on the same Google page. Not confidential.
    static let googleClientSecret = ""

    /// Microsoft Entra app registration ("Application (client) ID"), public
    /// client, personal and work accounts.
    static let microsoftClientID = ""

    /// Yandex ID app ("ClientID").
    static let yandexClientID = ""
    /// The app's "Client secret". Yandex does not need it with PKCE on the
    /// code exchange and lists it as optional on renewal; fill it in only if
    /// renewal turns out to refuse without it. Not confidential either.
    static let yandexClientSecret = ""
}
