import Foundation

/// One calendar of an online account, as the provider describes it.
struct RemoteCalendar: Equatable, Sendable {
    /// The provider's own identifier (Google calendar id, Graph calendar id,
    /// CalDAV collection href).
    let id: String
    let title: String
    /// `#RRGGBB`, nil when the provider gives none.
    let colorHex: String?
    /// The account may add, edit and delete events in it.
    let isWritable: Bool
    /// The account's main calendar, where new events land by default.
    let isPrimary: Bool
}

/// One event, or one occurrence of a recurring event, as the provider
/// describes it. Identifiers are the provider's own; the online source
/// qualifies them.
struct RemoteEvent: Equatable, Sendable {
    /// Identifies this occurrence for edit and delete. Opaque to everything
    /// but the client that made it (a CalDAV client may pack the resource
    /// href and the recurrence id into it).
    let id: String
    let calendarID: String
    let title: String
    let start: Date
    /// For an all-day event: midnight after the last day, local time.
    let end: Date
    let isAllDay: Bool
    let location: String?
    let notes: String?
    /// The event's own link field, if the provider has one.
    let url: URL?
    /// Meeting link: structured conference data (Meet, Teams) first, else a
    /// link found in the location or notes.
    let joinURL: URL?
    let attendees: [CalendarEvent.Attendee]
    /// The account organises the event (or nobody does). Someone else's
    /// invite is read-only.
    let isOwn: Bool
    /// The event's page at the provider ("Open in …").
    let pageURL: URL?
}

/// Form values a client writes. Times are absolute; all-day events carry
/// the first day and the last day (inclusive) as local midnights.
struct RemoteEventDraft: Equatable, Sendable {
    var title: String
    var start: Date
    var end: Date
    var isAllDay: Bool
    var location: String?
    var notes: String?
    var url: URL?
    /// Local time zone identifier the times are meant in.
    var timeZone: String = TimeZone.current.identifier
}

enum OnlineCalendarError: Error, Equatable {
    /// No answer, or one that proves nothing (offline, timeout, 5xx, 429,
    /// a body that is not the provider's). Status stays; retried later.
    case unreachable
    /// The key was refused, renewed once, and refused again — or renewal
    /// itself said the access is gone. Only signing in again helps.
    case accessRevoked
    /// The event or calendar is gone at the provider.
    case notFound
    /// The provider refused the request; the text is its own reason, for
    /// the form, or empty when it gave none.
    case rejected(String)
    /// The event changed at the provider since it was read (an ETag
    /// mismatch); reading it again and repeating the change helps.
    case changedElsewhere
}

/// Hands a client an access key for its account. The online source builds
/// it from the sign-in keys; tests pass canned closures.
struct CalendarAccessKey: Sendable {
    /// A key that is valid for a request to finish, renewed first if needed.
    let current: @Sendable () async throws -> String
    /// The provider refused `rejected` (HTTP 401): a fresh key. Throws
    /// `MailSignInError.accessRevoked` when renewal is refused for good,
    /// `MailSignInError.unreachable` when the provider cannot be reached.
    let renewed: @Sendable (_ rejected: String) async throws -> String
}

/// One provider's calendar API over the shared HTTP port
/// (`MailSignInTransport`). Every request carries the access key; a 401 is
/// answered by renewing the key once and retrying the same request once.
/// Errors are always `OnlineCalendarError`. Clients never log keys or event
/// contents.
protocol OnlineCalendarClient: Sendable {
    func calendars() async throws -> [RemoteCalendar]

    /// Events of one calendar overlapping `range`, recurring ones expanded
    /// into occurrences, all pages fetched.
    func events(calendarID: String, in range: DateInterval) async throws -> [RemoteEvent]

    func create(_ draft: RemoteEventDraft, calendarID: String) async throws -> RemoteEvent

    /// Edits this occurrence only.
    func update(eventID: String, calendarID: String, with draft: RemoteEventDraft) async throws -> RemoteEvent

    /// Deletes (cancels) this occurrence only.
    func delete(eventID: String, calendarID: String) async throws
}
