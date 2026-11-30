import Foundation

/// How a calendar source is doing right now.
enum CalendarSourceStatus: Equatable, Sendable {
    /// Calendars and events load.
    case ready
    /// The system calendar permission was not given (EventKit only).
    case needsPermission
    /// The provider will not renew access any more; only signing in again
    /// helps. The last loaded events stay.
    case needsSignInAgain
    /// The provider could not be reached; retried on the next refresh. The
    /// last loaded events stay.
    case unreachable
}

/// Identifiers of calendar sources.
enum CalendarSourceID {
    /// The system calendars read through EventKit. Their calendar and event
    /// identifiers are EventKit's own, unqualified, so the stored visibility
    /// choice from before online accounts keeps working.
    static let eventKit = "eventkit"
    /// The scripted calendars of demo mode.
    static let demo = "demo"

    /// Separator between an online account's id and the provider's own
    /// identifier. EventKit identifiers are UUID-like and never contain it.
    static let separator: Character = "|"

    /// `<accountID>|<providerID>`: a calendar or event identifier of an
    /// online account that can never collide with another source's.
    static func qualified(_ providerID: String, in sourceID: String) -> String {
        "\(sourceID)\(separator)\(providerID)"
    }

    /// The provider's own identifier back from a qualified one, or nil when
    /// `qualifiedID` does not belong to `sourceID`.
    static func providerID(of qualifiedID: String, in sourceID: String) -> String? {
        let prefix = "\(sourceID)\(separator)"
        guard qualifiedID.hasPrefix(prefix) else { return nil }
        return String(qualifiedID.dropFirst(prefix.count))
    }
}

/// One place calendars and events come from: the system calendars
/// (EventKit), or one connected online account. The calendar service merges
/// every source; it never talks to EventKit or a provider directly.
///
/// Calendar and event identifiers a source hands out are unique across all
/// sources (see `CalendarSourceID.qualified`); `CalendarInfo.sourceID` and
/// `CalendarEvent.sourceID` name the source that owns them.
@MainActor
protocol CalendarSource: AnyObject {
    /// `CalendarSourceID.eventKit`, or the online account's id.
    var id: String { get }
    var status: CalendarSourceStatus { get }
    /// The last known calendars; empty until the first `reloadCalendars()`.
    var calendars: [CalendarInfo] { get }
    /// Where new events land unless the person picks another calendar;
    /// nil when the source has no preference.
    var defaultCalendarID: String? { get }
    /// Called when the source's calendars or events changed outside Pocket
    /// (EventKit's store-changed note) or its status changed.
    var onChange: (() -> Void)? { get set }

    /// Fetches the calendar list again. Never throws: a failure only
    /// changes `status`, and the last known calendars stay.
    func reloadCalendars() async

    /// The events of `calendarIDs` (ids from `calendars`) that overlap
    /// `range`, recurring events expanded into occurrences. Never throws:
    /// on a failure `status` changes and the last events loaded for the
    /// range are returned.
    func events(in range: DateInterval, calendarIDs: Set<String>) async -> [CalendarEvent]

    /// Creates (`draft.id == nil`) or edits one occurrence of an event, and
    /// returns it as stored. Throws `CalendarSourceError` with the
    /// provider's reason when refused.
    func save(_ draft: EventDraft) async throws -> CalendarEvent

    /// Removes this occurrence only.
    func delete(_ event: CalendarEvent) async throws

    /// The page that shows `event` in its home app or site: Calendar.app
    /// for EventKit, the provider's web page for an online account.
    func pageURL(for event: CalendarEvent) -> URL?
}

enum CalendarSourceError: LocalizedError, Equatable {
    case eventNotFound
    case noWritableCalendar
    /// The source is not ready (needs sign-in again, unreachable, no
    /// permission).
    case unavailable(CalendarSourceStatus)
    /// The provider refused the change; the text is its own reason, shown
    /// as is in the form, or empty when it gave none.
    case rejected(String)
    /// The event changed at the provider since Pocket read it.
    case changedElsewhere

    // In English; the form shows `message`, in the app's language.
    var errorDescription: String? {
        switch self {
        case .eventNotFound: "The event no longer exists"
        case .noWritableCalendar: "No calendar accepts new events"
        case .unavailable(let status): "The calendar is not available (\(status))"
        case .rejected(let reason) where !reason.isEmpty: reason
        case .rejected: "The provider refused the change"
        case .changedElsewhere: "The event changed elsewhere"
        }
    }

    /// What the form and the detail card show, in the app's language. A
    /// provider's own reason stays in its words.
    @MainActor var message: String {
        switch self {
        case .eventNotFound: L10n.t(.calAccErrorEventGone)
        case .noWritableCalendar: L10n.t(.calAccErrorNoWritableCalendar)
        case .unavailable(.needsSignInAgain): L10n.t(.calAccErrorSignInAgainFirst)
        case .unavailable: L10n.t(.calAccErrorCalendarUnreachable)
        case .rejected(let reason) where !reason.isEmpty: reason
        case .rejected: L10n.t(.calAccErrorRefused)
        case .changedElsewhere: L10n.t(.calAccErrorChangedElsewhere)
        }
    }
}

extension Error {
    /// The text the calendar screens show for a failed save or delete.
    @MainActor var calendarMessage: String {
        (self as? CalendarSourceError)?.message ?? localizedDescription
    }
}
