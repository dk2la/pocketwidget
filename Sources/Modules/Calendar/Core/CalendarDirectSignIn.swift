/// Pocket's own calendar sign-in (Google, Microsoft, Yandex over OAuth,
/// #233). Off until the providers approve the OAuth apps for calendar
/// scopes: calendars are added in macOS (Internet Accounts) and read
/// through EventKit instead (#242).
///
/// While off, `CalendarAccounts` restores no saved online account, lists
/// none, offers no provider and ignores sign-in calls, so every screen
/// that reads it (module, picker, Settings, onboarding) shows no sign-in.
/// Saved records and Keychain keys are left alone for when it comes back.
///
/// A configured client identifier is not enough to show a sign-in: Mail
/// and Calendar share identifiers, so only this flag decides.
enum CalendarDirectSignIn {
    nonisolated static let isEnabled = false
}
